import 'dart:typed_data';
import 'package:html/parser.dart' as html;

import '../../core/config/quiz_runtime_config.dart';
import '../../core/services/quiz_state_service.dart';
import '../../core/utils/moodle_xml_quiz_parser.dart';
import '../../data/datasources/local_datasource.dart';
import '../../domain/entities/answer_record_entity.dart';
import '../../domain/entities/local_quiz_entity.dart';
import '../../domain/entities/local_user_entity.dart';
import '../../domain/entities/question_entity.dart';
import '../../domain/entities/quiz_state_entity.dart';
import '../../domain/entities/score_entity.dart';
import '../../domain/entities/student_entity.dart';
import '../../domain/repositories/i_quiz_runtime_repository.dart';

/// Repositório local de quiz – SharedPreferences como fonte de verdade,
/// compatível com o modelo de banco do Gestor-UFU.
/// Usado pelo [ProfessorController] e pelo [StudentController].
class LocalQuizRepository
    implements IQuizRuntimeRepository, IManualQuizReviewRepository {
  @override
  Future<List<Map<String, dynamic>>> pendingReviews() async =>
      _sessionId == null ? [] : _db.pendingReviews(_sessionId!);
  @override
  Future<void> gradeReview(int answerId, int score) async {
    if (_sessionId == null) throw StateError('Nenhuma sessão aberta.');
    await _db.gradeReview(_sessionId!, answerId, score);
  }

  final LocalDatasource _db;
  final QuizStateService _stateService;

  int? _sessionId;
  Map<String, int> _prevRanks = {};

  LocalQuizRepository(this._db, this._stateService);

  int? get currentSessionId => _sessionId;

  @override
  QuizOperationMode get operationMode => QuizOperationMode.offline;

  @override
  bool get supportsImport => true;

  @override
  bool get supportsDelete => true;

  @override
  Future<void> initialize(LocalUserEntity user) async {}

  // ── Quizzes ────────────────────────────────────────────────────────────────

  @override
  Future<List<LocalQuizEntity>> loadQuizzes() => _db.loadQuizzes();

  @override
  Future<List<StudentEntity>> loadStudents() => _db.loadStudents();

  @override
  Future<LocalQuizEntity> saveQuiz(
          String name, List<QuestionEntity> questions) =>
      _db.saveQuiz(name, questions);

  @override
  Future<LocalQuizEntity?> loadQuizWithQuestions(int quizId) =>
      _db.loadQuizWithQuestions(quizId);

  @override
  Future<void> deleteQuiz(int quizId) => _db.deleteQuiz(quizId);

  @override
  Future<LocalQuizEntity> importFromXml(
      Uint8List bytes, String fileName) async {
    final questions =
        MoodleXmlQuizParser.parseQuestions(bytes, token: '', baseUrl: '');
    return _db.saveQuiz(fileName, questions);
  }

  // ── Sessão ─────────────────────────────────────────────────────────────────

  @override
  Future<QuizStateEntity> openSession(LocalQuizEntity quiz) async {
    _sessionId = await _db.getLatestSessionId(quiz.id);
    _sessionId ??= await _db.createSession(quiz.id, quiz.name);
    final state = await _db.getSessionState(_sessionId!);
    return state ?? QuizStateEntity.empty();
  }

  @override
  Future<void> updateState(QuizStateEntity state) async {
    if (_sessionId == null) return;
    await _db.updateSession(_sessionId!, state);
  }

  @override
  Future<QuizStateEntity> resetSession(int quizId, String quizTitle) async {
    if (_sessionId != null) await _db.deleteSessionAnswers(_sessionId!);
    _sessionId = await _db.createSession(quizId, quizTitle);
    _prevRanks = {};
    return QuizStateEntity.empty();
  }

  // ── Pontuações ─────────────────────────────────────────────────────────────

  @override
  Future<QuizStateEntity> getLiveState() async => _stateService.quizState;

  @override
  Future<QuestionEntity?> getLiveQuestion(int slot) async {
    final current = _stateService.currentQuestion;
    if (current?.slot == slot) return current;
    return null;
  }

  @override
  Future<List<ScoreEntity>> loadScores() async {
    final id = _sessionId;
    if (id == null) return [];
    final raw = await _db.loadScores(id);
    final withRanks = raw.asMap().entries.map((e) {
      final prev = _prevRanks[e.value.studentId];
      return ScoreEntity(
        studentId: e.value.studentId,
        studentName: e.value.studentName,
        score: e.value.score,
        correctCount: e.value.correctCount,
        totalAnswered: e.value.totalAnswered,
        rank: e.key + 1,
        answeredPages: e.value.answeredPages,
        answeredPageRounds: e.value.answeredPageRounds,
        previousRank: prev,
      );
    }).toList();
    _prevRanks = {for (final s in withRanks) s.studentId: s.rank};
    _stateService.updateScores(withRanks);
    return withRanks;
  }

  // ── Resposta (modo local – mesmo dispositivo) ──────────────────────────────

  @override
  Future<bool> submitAnswer({
    required LocalUserEntity user,
    required QuestionEntity question,
    required Map<String, String> answers,
    required String roundId,
    required int score,
  }) async {
    final sid = _sessionId;
    if (sid == null) return false;
    if (await _db.hasStudentAnswered(sid, user.id, question.slot, roundId)) {
      return false;
    }
    final fraction = LocalQuestionGrader.gradeFraction(question, answers);
    final correct = fraction >= 1 - 1e-9;
    await _db.saveAnswer(AnswerRecordEntity(
      id: 0,
      sessionId: sid,
      studentId: user.id,
      studentName: user.name,
      questionSlot: question.slot,
      roundId: roundId,
      answerData: answers,
      isCorrect: correct,
      score: fraction <= 0 ? 0 : (score * fraction).round(),
      answeredAt: DateTime.now(),
      pendingReview: question.isEssay,
    ));
    return correct;
  }

  /// Persiste resposta de aluno remoto (chegou via Wi-Fi → POST /api/score).
  @override
  Future<void> saveRemoteAnswer(Map<String, dynamic> body) async {
    final sid = _sessionId;
    if (sid == null) return;
    final studentId = int.tryParse(body['studentId']?.toString() ?? '0') ?? 0;
    final studentName = body['studentName'] as String? ?? 'Desconhecido';
    final slot = (body['questionSlot'] as num?)?.toInt() ?? 0;
    final roundId = body['roundId'] as String? ?? '';
    final rawA = (body['answers'] as Map?) ?? {};
    final answers = rawA.map((k, v) => MapEntry(k.toString(), v.toString()));
    final state = _stateService.quizState;
    final question = _stateService.currentQuestion;
    if (state.status != QuizStatus.active ||
        state.roundId != roundId ||
        question == null ||
        question.slot != slot ||
        (state.endsAt != null && DateTime.now().isAfter(state.endsAt!))) {
      throw StateError('A questão não está aberta para respostas.');
    }
    final fraction = LocalQuestionGrader.gradeFraction(question, answers);
    final isCorrect = fraction >= 1 - 1e-9;
    final points = (question.grading['points'] as num?)?.toDouble() ?? 1;
    final score = fraction <= 0 ? 0 : (points * fraction).round();
    if (await _db.hasStudentAnswered(sid, studentId, slot, roundId)) return;
    await _db.saveAnswer(AnswerRecordEntity(
      id: 0,
      sessionId: sid,
      studentId: studentId,
      studentName: studentName,
      questionSlot: slot,
      roundId: roundId,
      answerData: answers,
      isCorrect: isCorrect,
      score: score,
      answeredAt: DateTime.now(),
      pendingReview: question.isEssay,
    ));
  }

  // ── Avaliação local ────────────────────────────────────────────────────────
}

class LocalQuestionGrader {
  const LocalQuestionGrader._();

  static bool grade(QuestionEntity q, Map<String, String> answers) {
    if (q.isCloze) return gradeFraction(q, answers) >= 1 - 1e-9;
    if (answers.isEmpty) return false;

    if (q.isMultiChoice) {
      if (q.grading['multiple'] == true) {
        final rules = (q.grading['answers'] as List? ?? []).cast<Map>();
        if (rules.isEmpty) return false;
        final controls =
            q.answerControls.where((c) => c.isMultipleChoice).toList();
        for (var i = 0; i < rules.length; i++) {
          final name = i < controls.length
              ? controls[i].name
              : q.inputBaseName
                  .replaceFirst(RegExp(r'_(answer|choice\d+)$'), '_choice$i');
          final selected = answers[name] == '1';
          if (selected != ((rules[i]['fraction'] as num? ?? 0) > 0)) {
            return false;
          }
        }
        return true;
      }
      final selected = answers[q.inputBaseName];
      if (selected == null) return false;
      try {
        return q.choices.firstWhere((c) => c.value == selected).isCorrect;
      } catch (_) {
        return false;
      }
    }

    if (q.isMatch) {
      final match = q.matchData;
      if (match == null) return false;
      return match.subQuestions.every((sub) =>
          answers[sub.inputName] != null &&
          answers[sub.inputName] == sub.correctValue);
    }

    if (q.isGapSelect || q.isDdwtos) {
      final expected = q.grading['gapAnswers'] as Map?;
      if (expected != null && expected.isNotEmpty) {
        return expected.entries
            .every((entry) => answers[entry.key] == entry.value);
      }
      final gap = q.gapInputData;
      if (gap == null) return false;
      for (var i = 1; i <= gap.gapCount; i++) {
        final selected = answers[gap.inputName(i)];
        if (selected == null || selected == '0' || selected.isEmpty) {
          return false;
        }
        final opts = gap.optionsForGap(i);
        final idx = (int.tryParse(selected) ?? 0) - 1;
        if (idx < 0 || idx >= opts.length || !opts[idx].isCorrect) {
          return false;
        }
      }
      return true;
    }

    if (q.isNumerical || q.isShortAnswer) {
      final inputName = q.answerInputName ?? q.inputBaseName;
      final typed = (answers[inputName] ?? '').trim();
      if (typed.isEmpty) return false;
      final rules = (q.grading['answers'] as List? ?? []).cast<Map>();
      for (final rule in rules) {
        if ((rule['fraction'] as num? ?? 0) <= 0) continue;
        final expected = html.parseFragment('${rule['text'] ?? ''}').text ?? '';
        if (q.isNumerical) {
          final actual = double.tryParse(typed.replaceAll(',', '.'));
          final target = double.tryParse(expected.trim().replaceAll(',', '.'));
          final tolerance = (rule['tolerance'] as num?)?.toDouble() ?? 0;
          if (actual != null &&
              target != null &&
              (actual - target).abs() <= tolerance + 1e-12) {
            return true;
          }
        } else {
          final pattern =
              '^${expected.split('*').map(RegExp.escape).join('.*')}\$';
          if (RegExp(pattern, caseSensitive: q.grading['caseSensitive'] == true)
              .hasMatch(typed)) {
            return true;
          }
        }
      }
      if (rules.isNotEmpty) return false;
      return q.choices.any((c) =>
          c.isCorrect && c.text.trim().toLowerCase() == typed.toLowerCase());
    }

    if (q.isOrdering) {
      final controls = q.answerControls.where((c) => c.isSelect).toList();
      return controls.isNotEmpty &&
          controls.indexed
              .every((entry) => answers[entry.$2.name] == '${entry.$1 + 1}');
    }

    if (q.isEssay) {
      return false; // A teacher assigns the score during manual review.
    }

    return false;
  }

  /// Returns the normalized credit for a response. Most question types in the
  /// local quiz are binary; Moodle Cloze items can award partial credit.
  static double gradeFraction(QuestionEntity q, Map<String, String> answers) {
    if (!q.isCloze) return grade(q, answers) ? 1 : 0;
    if (answers.isEmpty) return 0;
    final parts = (q.grading['clozeParts'] as List? ?? const [])
        .whereType<Map>()
        .toList(growable: false);
    if (parts.isEmpty) return 0;
    var possible = 0.0;
    var earned = 0.0;
    for (final part in parts) {
      final weight = (part['weight'] as num?)?.toDouble() ?? 1;
      if (weight <= 0) continue;
      possible += weight;
      final kind = part['kind']?.toString() ?? '';
      final names =
          (part['names'] as List? ?? const []).map((name) => '$name').toList();
      final rules = (part['answers'] as List? ?? const [])
          .whereType<Map>()
          .toList(growable: false);
      var fraction = 0.0;
      if (kind == 'checkbox') {
        for (final rule in rules) {
          final name = rule['name']?.toString() ?? '';
          if (name.isNotEmpty && answers[name] == '1') {
            fraction += (rule['fraction'] as num?)?.toDouble() ?? 0;
          }
        }
      } else if (names.isNotEmpty) {
        final value = (answers[names.first] ?? '').trim();
        if (value.isNotEmpty && kind == 'select') {
          final selected = rules
              .where((rule) => rule['value']?.toString() == value)
              .firstOrNull;
          fraction = (selected?['fraction'] as num?)?.toDouble() ?? 0;
        } else if (value.isNotEmpty && kind == 'number') {
          final actual = double.tryParse(value.replaceAll(',', '.'));
          if (actual != null) {
            for (final rule in rules) {
              if ((rule['fraction'] as num?)?.toDouble() == 0) continue;
              final target = double.tryParse(
                  '${rule['text'] ?? ''}'.trim().replaceAll(',', '.'));
              final tolerance = (rule['tolerance'] as num?)?.toDouble() ?? 0;
              if (target != null &&
                  (actual - target).abs() <= tolerance + 1e-12) {
                fraction = (rule['fraction'] as num?)?.toDouble() ?? 0;
                break;
              }
            }
          }
        } else if (value.isNotEmpty && kind == 'text') {
          final caseSensitive = part['caseSensitive'] == true;
          for (final rule in rules) {
            final expected =
                html.parseFragment('${rule['text'] ?? ''}').text ?? '';
            final pattern =
                '^${expected.split('*').map(RegExp.escape).join('.*')}\$';
            if (RegExp(pattern, caseSensitive: caseSensitive).hasMatch(value)) {
              fraction = (rule['fraction'] as num?)?.toDouble() ?? 0;
              break;
            }
          }
        }
      }
      earned += weight * fraction.clamp(0, 1);
    }
    return possible == 0 ? 0 : (earned / possible).clamp(0, 1).toDouble();
  }
}
