import 'dart:typed_data';
import 'dart:math' as math;

import 'package:html/parser.dart' as html_parser;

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
      score: _marks(score * fraction),
      answeredAt: DateTime.now(),
      pendingReview: question.isEssay,
    ));
    return correct;
  }

  /// Persiste resposta de aluno remoto (chegou via Wi-Fi → POST /api/score).
  @override
  Future<Map<String, dynamic>?> saveRemoteAnswer(Map<String, dynamic> body) async {
    final sid = _sessionId;
    if (sid == null) return null;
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
    final score = _marks(points * fraction);
    final result = {
      'fraction': fraction,
      'feedback': LocalQuestionGrader.feedbackFor(question, answers),
    };
    if (await _db.hasStudentAnswered(sid, studentId, slot, roundId)) {
      return result;
    }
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
    return result;
  }

  /// Moodle keeps marks to 7 decimal places.
  static double _marks(double value) => (value * 1e7).round() / 1e7;
}

/// Grades local Quiz responses with the rules of each Moodle question type
/// (question/type/* in Moodle), so a slide gives the same mark Moodle would.
///
/// [gradeFraction] is Moodle's question fraction: usually 0..1, negative
/// when a single-choice answer has a negative grade (Moodle's penalty for
/// guessing). Essays wait for the teacher and grade 0 here.
class LocalQuestionGrader {
  const LocalQuestionGrader._();

  static bool grade(QuestionEntity q, Map<String, String> answers) =>
      gradeFraction(q, answers) >= 1 - 1e-9;

  static double gradeFraction(QuestionEntity q, Map<String, String> answers) {
    if (q.isEssay || answers.isEmpty) return 0;
    if (q.isCloze) return _cloze(q, answers);
    if (q.isMultiChoice) return _multichoice(q, answers);
    if (q.isMatch) return _match(q, answers);
    if (q.isGapSelect || q.isDdwtos) return _gaps(q, answers);
    if (q.isNumerical) return _numerical(q, answers);
    if (q.isShortAnswer) return _shortAnswer(q, answers);
    if (q.isOrdering) return _ordering(q, answers);
    if (q.grading['ddDrops'] is Map) return _ddImage(q, answers);
    if (q.grading['ddZones'] is List) return _ddMarker(q, answers);
    return 0;
  }

  /// What Moodle shows a student after answering ("immediate feedback"),
  /// without the right answer: the feedback of each answer the response
  /// matched, then the combined feedback for a correct, partially correct
  /// or incorrect response.
  static List<String> feedbackFor(
      QuestionEntity q, Map<String, String> answers) {
    final out = <String>[];
    void add(Object? feedback) {
      final text = '${feedback ?? ''}'.trim();
      if (text.isNotEmpty && !out.contains(text)) out.add(text);
    }

    if (q.isEssay || answers.isEmpty) return out;
    final rules = _rules(q);
    if (q.isCloze) {
      for (final part in _clozeParts(q)) {
        for (final rule in _clozePart(part, answers).matched) {
          add(rule['feedback']);
        }
      }
    } else if (q.isMultiChoice) {
      for (final index in _chosenIndices(q, answers)) {
        if (index < rules.length) add(rules[index]['feedback']);
      }
    } else if (q.isShortAnswer) {
      add(_shortAnswerRule(q, answers)?['feedback']);
    } else if (q.isNumerical) {
      add(_numericalMatch(q, answers)?.rule['feedback']);
    }
    final combined = q.grading['combinedFeedback'];
    if (combined is Map) {
      final fraction = gradeFraction(q, answers);
      add(fraction >= 1 - 1e-9
          ? combined['correct']
          : fraction > 0
              ? combined['partial']
              : combined['incorrect']);
    }
    return out;
  }

  /// Answers (XML order) chosen in a multichoice response.
  static List<int> _chosenIndices(
      QuestionEntity q, Map<String, String> answers) {
    if (q.grading['multiple'] == true) {
      return [
        for (final control in q.answerControls.where((c) => c.isMultipleChoice))
          if (answers[control.name] == '1')
            if (int.tryParse(RegExp(r'_choice(\d+)$')
                        .firstMatch(control.name)
                        ?.group(1) ??
                    '')
                case final index?)
              index,
      ];
    }
    final index = int.tryParse(answers[q.inputBaseName] ?? '');
    return index == null || index < 0 ? const [] : [index];
  }

  static List<Map> _rules(QuestionEntity q) =>
      (q.grading['answers'] as List? ?? const []).whereType<Map>().toList();

  static double _fraction(Map rule) =>
      (rule['fraction'] as num?)?.toDouble() ?? 0;

  static String _plain(Object? html) =>
      (html_parser.parseFragment('${html ?? ''}').text ?? '');

  // ── Multiple choice / true-false / calculated multichoice ─────────────────

  static double _multichoice(QuestionEntity q, Map<String, String> answers) {
    final rules = _rules(q);
    if (q.grading['multiple'] == true) {
      // qtype_multichoice_multi: sum of the ticked answers, within [0, 1].
      var total = 0.0;
      final controls =
          q.answerControls.where((c) => c.isMultipleChoice).toList();
      for (final control in controls) {
        if (answers[control.name] != '1') continue;
        final index = int.tryParse(
            RegExp(r'_choice(\d+)$').firstMatch(control.name)?.group(1) ?? '');
        if (index != null && index < rules.length) {
          total += _fraction(rules[index]);
        }
      }
      return total.clamp(0, 1).toDouble();
    }
    final selected = answers[q.inputBaseName];
    if (selected == null) return 0;
    final index = int.tryParse(selected);
    if (rules.isNotEmpty &&
        index != null &&
        index >= 0 &&
        index < rules.length) {
      return _fraction(rules[index]).clamp(-1, 1).toDouble();
    }
    // Questions rendered from a live Moodle page carry no fractions.
    final choice = q.choices.where((c) => c.value == selected).firstOrNull;
    return choice?.isCorrect == true ? 1 : 0;
  }

  // ── Short answer ─────────────────────────────────────────────────────────

  /// qtype_shortanswer: the first answer, in order, that matches wins.
  static double _shortAnswer(QuestionEntity q, Map<String, String> answers) {
    final typed = (answers[q.answerInputName ?? q.inputBaseName] ?? '').trim();
    if (typed.isEmpty) return 0;
    final rule = _shortAnswerRule(q, answers);
    if (rule != null) return _fraction(rule);
    if (_rules(q).isNotEmpty) return 0;
    return q.choices.any((c) =>
            c.isCorrect && c.text.trim().toLowerCase() == typed.toLowerCase())
        ? 1
        : 0;
  }

  static Map? _shortAnswerRule(QuestionEntity q, Map<String, String> answers) {
    final typed = (answers[q.answerInputName ?? q.inputBaseName] ?? '').trim();
    if (typed.isEmpty) return null;
    final caseSensitive = q.grading['caseSensitive'] == true;
    for (final rule in _rules(q)) {
      if (matchesWildcard(typed, _plain(rule['text']), caseSensitive)) {
        return rule;
      }
    }
    return null;
  }

  /// Moodle's compare_string_with_wildcard: runs of unescaped `*` match
  /// anything, `\*` is a literal star, the response is trimmed.
  static bool matchesWildcard(
      String response, String pattern, bool caseSensitive) {
    final bits = pattern.split(RegExp(r'(?<!\\)\*+'));
    final expression =
        bits.map((bit) => RegExp.escape(bit.replaceAll(r'\*', '*'))).join('.*');
    return RegExp('^$expression\$', caseSensitive: caseSensitive, unicode: true)
        .hasMatch(response.trim());
  }

  // ── Numerical and calculated ─────────────────────────────────────────────

  static double _numerical(QuestionEntity q, Map<String, String> answers) {
    final match = _numericalMatch(q, answers);
    if (match == null) return 0;
    return _unitPenalty(q, _fraction(match.rule), match.unitIsRight);
  }

  /// The first answer within tolerance. The unit is typed with the number
  /// or, with "showunits" radio/menu, comes from its own control.
  static ({Map rule, bool unitIsRight})? _numericalMatch(
      QuestionEntity q, Map<String, String> answers) {
    var typed = (answers[q.answerInputName ?? q.inputBaseName] ?? '').trim();
    final unitInput = q.grading['unitInput'];
    if (unitInput is String && typed.isNotEmpty) {
      final chosen = (answers[unitInput] ?? '').trim();
      if (chosen.isNotEmpty) {
        typed = q.grading['unitsLeft'] == true
            ? '$chosen $typed'
            : '$typed $chosen';
      }
    }
    final units = (q.grading['units'] as List? ?? const [])
        .whereType<Map>()
        .map((u) => (
              name: '${u['name'] ?? ''}'.trim(),
              multiplier: (u['multiplier'] as num?)?.toDouble() ?? 1,
            ))
        .where((u) => u.name.isNotEmpty)
        .toList();
    final parsed = parseNumber(typed, units.map((u) => u.name).toList());
    if (parsed == null) return null;
    final unit = units.where((u) => u.name == parsed.unit).firstOrNull;
    final value = parsed.value / (unit?.multiplier ?? 1);
    final unitIsRight = units.isEmpty || unit != null;
    for (final rule in _rules(q)) {
      final text = _plain(rule['text']).trim();
      final target = (rule['value'] as num?)?.toDouble() ??
          (text == '*' ? null : double.tryParse(text.replaceAll(',', '.')));
      if (text != '*' && target == null) continue;
      if (target != null &&
          !_withinTolerance(
              value,
              target,
              (rule['tolerance'] as num?)?.toDouble() ?? 0,
              (rule['toleranceType'] as num?)?.toInt() ?? 2)) {
        continue;
      }
      return (rule: rule, unitIsRight: unitIsRight);
    }
    return null;
  }

  /// tolerancetype: 1 relative, 2 nominal (numerical uses nominal),
  /// 3 geometric, as in qtype_numerical_answer::get_tolerance_interval.
  static bool _withinTolerance(
      double value, double target, double tolerance, int type) {
    tolerance = tolerance.abs();
    late double min, max;
    switch (type) {
      case 1:
        min = target - (tolerance * target).abs();
        max = target + (tolerance * target).abs();
      case 3:
        final quotient = 1 + tolerance;
        min = target / quotient;
        max = target * quotient;
        if (min > max) (min, max) = (max, min);
      default:
        min = target - tolerance;
        max = target + tolerance;
    }
    final epsilon = 1e-9 * (target.abs() > 1 ? target.abs() : 1);
    return value >= min - epsilon && value <= max + epsilon;
  }

  static double _unitPenalty(
      QuestionEntity q, double fraction, bool unitIsRight) {
    if (unitIsRight) return fraction;
    final penalty = (q.grading['unitPenalty'] as num?)?.toDouble() ?? 0;
    final type = (q.grading['unitGradingType'] as num?)?.toInt() ?? 0;
    if (type == 1) fraction -= penalty * fraction; // fraction of response grade
    if (type == 2) fraction -= penalty; // fraction of question grade
    return fraction < 0 ? 0 : fraction;
  }

  /// A number as Moodle's answer processor reads it: decimal point or comma,
  /// exponent (`1.2e3`, `1.2x10^3`) and an optional unit after it.
  static ({double value, String unit})? parseNumber(
      String text, List<String> units) {
    final match = RegExp(
            r'^([+-]?(?:\d+(?:[.,]\d*)?|[.,]\d+))(?:\s*(?:[eE]|[x×*]\s*10\s*\^)\s*([+-]?\d+))?\s*(.*)$')
        .firstMatch(text.trim());
    if (match == null) {
      // Units written before the number ("R\$ 10").
      for (final unit in units) {
        if (text.trim().startsWith(unit)) {
          final rest =
              parseNumber(text.trim().substring(unit.length), const []);
          if (rest != null && rest.unit.isEmpty) {
            return (value: rest.value, unit: unit);
          }
        }
      }
      return null;
    }
    var value = double.tryParse(match[1]!.replaceAll(',', '.'));
    if (value == null) return null;
    if (match[2] != null) value *= math.pow(10, int.parse(match[2]!));
    return (value: value, unit: match[3]!.trim());
  }

  // ── Matching ─────────────────────────────────────────────────────────────

  /// qtype_match: one share per stem.
  static double _match(QuestionEntity q, Map<String, String> answers) {
    final right = (q.grading['matchRight'] as Map?)
            ?.map((key, value) => MapEntry('$key', '$value')) ??
        {
          for (final sub in q.matchData?.subQuestions ?? const [])
            if (sub.correctValue != null) sub.inputName: sub.correctValue!,
        };
    if (right.isEmpty) return 0;
    final correct =
        right.entries.where((e) => answers[e.key] == e.value).length;
    return correct / right.length;
  }

  // ── Select missing words / drag and drop into text ────────────────────────

  /// qtype_gapselect and qtype_ddwtos: one share per gap; a choice with the
  /// same text and group as the right one is equally right.
  static double _gaps(QuestionEntity q, Map<String, String> answers) {
    final expected = (q.grading['gapAnswers'] as Map? ?? const {})
        .map((key, value) => MapEntry('$key', '$value'));
    final choices = (q.grading['gapChoices'] as Map? ?? const {})
        .map((key, value) => MapEntry('$key', value as Map));
    if (expected.isNotEmpty) {
      var correct = 0;
      for (final entry in expected.entries) {
        final selected = answers[entry.key];
        if (selected == null) continue;
        if (selected == entry.value) {
          correct++;
          continue;
        }
        final want = choices[entry.value];
        final got = choices[selected];
        if (want != null &&
            got != null &&
            want['group'] == got['group'] &&
            '${want['text']}' == '${got['text']}') {
          correct++;
        }
      }
      return correct / expected.length;
    }
    final gap = q.gapInputData;
    if (gap == null || gap.gapCount == 0) return 0;
    var correct = 0;
    for (var i = 1; i <= gap.gapCount; i++) {
      final selected = answers[gap.inputName(i)];
      final options = gap.optionsForGap(i);
      final index = (int.tryParse(selected ?? '') ?? 0) - 1;
      if (index >= 0 && index < options.length && options[index].isCorrect) {
        correct++;
      }
    }
    return correct / gap.gapCount;
  }

  // ── Ordering ─────────────────────────────────────────────────────────────

  static double _ordering(QuestionEntity q, Map<String, String> answers) {
    final controls = q.answerControls.where((c) => c.isSelect).toList();
    if (controls.isEmpty) return 0;
    // Item i (its index in the right order) placed at answers[...] position.
    final placed = <int, int>{};
    for (final control in controls) {
      final item = int.tryParse(
          RegExp(r'_answer(\d+)$').firstMatch(control.name)?.group(1) ?? '');
      final position = int.tryParse(answers[control.name] ?? '');
      if (item == null || position == null || position < 1) return 0;
      placed[item] = position;
    }
    // With a subset of the items (Moodle "selecttype"), item numbers are
    // XML positions: their order among the shown items is the right order.
    final rank = {
      for (final (index, item) in (placed.keys.toList()..sort()).indexed)
        item: index,
    };
    final response = placed.keys.toList()
      ..sort((a, b) => placed[a]!.compareTo(placed[b]!));
    return orderingFraction([for (final item in response) rank[item]!],
        '${q.grading['orderingGrading'] ?? ''}');
  }

  /// [response] lists item indices (0 = first item of the right order) in
  /// the order the student gave. Same formulas as qtype_ordering.
  static double orderingFraction(List<int> response, String gradingType) {
    final n = response.length;
    if (n == 0) return 0;
    final correct = List<int>.generate(n, (i) => i);
    var countCorrect = 0;
    var countAnswers = 0;
    switch (gradingType) {
      case 'ALL_OR_NOTHING':
        return response.indexed.every((e) => e.$1 == e.$2) ? 1 : 0;
      case 'RELATIVE_NEXT_EXCLUDE_LAST':
      case 'RELATIVE_NEXT_INCLUDE_LAST':
        final includeLast = gradingType == 'RELATIVE_NEXT_INCLUDE_LAST';
        for (var i = 0; i < n; i++) {
          final item = response[i];
          final isLast = i == n - 1;
          if (isLast && !includeLast) continue;
          countAnswers++;
          final next = isLast ? null : response[i + 1];
          final rightNext = item == n - 1 ? null : item + 1;
          if (next == rightNext) countCorrect++;
        }
      case 'RELATIVE_ONE_PREVIOUS_AND_NEXT':
        for (var i = 0; i < n; i++) {
          final item = response[i];
          final mine = {
            if (i > 0) 'p${response[i - 1]}',
            if (i < n - 1) 'n${response[i + 1]}',
          };
          final right = {
            if (item > 0) 'p${item - 1}',
            if (item < n - 1) 'n${item + 1}',
          };
          countCorrect += mine.intersection(right).length;
          countAnswers += right.length;
        }
      case 'RELATIVE_ALL_PREVIOUS_AND_NEXT':
        for (var i = 0; i < n; i++) {
          final item = response[i];
          final mine = {
            for (final other in response.sublist(0, i)) 'p$other',
            for (final other in response.sublist(i + 1)) 'n$other',
          };
          final right = {
            for (var other = 0; other < item; other++) 'p$other',
            for (var other = item + 1; other < n; other++) 'n$other',
          };
          countCorrect += mine.intersection(right).length;
          countAnswers += right.length;
        }
      case 'LONGEST_ORDERED_SUBSET':
      case 'LONGEST_CONTIGUOUS_SUBSET':
        final contiguous = gradingType == 'LONGEST_CONTIGUOUS_SUBSET';
        var best = 0;
        if (contiguous) {
          var run = 1;
          best = 1;
          for (var i = 1; i < n; i++) {
            run = response[i] == response[i - 1] + 1 ? run + 1 : 1;
            if (run > best) best = run;
          }
        } else {
          final lengths = List<int>.filled(n, 1);
          for (var i = 0; i < n; i++) {
            for (var j = 0; j < i; j++) {
              if (response[j] < response[i] && lengths[j] + 1 > lengths[i]) {
                lengths[i] = lengths[j] + 1;
              }
            }
            if (lengths[i] > best) best = lengths[i];
          }
        }
        countCorrect = best > 1 ? best : 0;
        countAnswers = n;
      case 'RELATIVE_TO_CORRECT':
        final count = n - 1;
        for (var position = 0; position < n; position++) {
          final score = count - (correct[response[position]] - position).abs();
          if (score > 0) countCorrect += score;
          countAnswers += count;
        }
      default: // ABSOLUTE_POSITION
        for (var i = 0; i < n; i++) {
          if (response[i] == correct[i]) countCorrect++;
        }
        countAnswers = n;
    }
    return countAnswers == 0 ? 0 : countCorrect / countAnswers;
  }

  // ── Embedded answers (Cloze) ─────────────────────────────────────────────

  static List<Map> _clozeParts(QuestionEntity q) =>
      (q.grading['clozeParts'] as List? ?? const []).whereType<Map>().toList();

  static double _cloze(QuestionEntity q, Map<String, String> answers) {
    var possible = 0.0;
    var earned = 0.0;
    for (final part in _clozeParts(q)) {
      final weight = (part['weight'] as num?)?.toDouble() ?? 1;
      if (weight <= 0) continue;
      possible += weight;
      earned += weight * _clozePart(part, answers).fraction.clamp(0, 1);
    }
    return possible == 0 ? 0 : (earned / possible).clamp(0, 1).toDouble();
  }

  /// One embedded answer: its fraction and the answers the response matched.
  static ({double fraction, List<Map> matched}) _clozePart(
      Map part, Map<String, String> answers) {
    final kind = part['kind']?.toString() ?? '';
    final names =
        (part['names'] as List? ?? const []).map((name) => '$name').toList();
    final rules = (part['answers'] as List? ?? const [])
        .whereType<Map>()
        .toList(growable: false);
    final matched = <Map>[];
    if (kind == 'checkbox') {
      for (final rule in rules) {
        final name = rule['name']?.toString() ?? '';
        if (name.isNotEmpty && answers[name] == '1') matched.add(rule);
      }
      return (
        fraction: matched.fold<double>(0, (sum, rule) => sum + _fraction(rule)),
        matched: matched,
      );
    }
    final value = names.isEmpty ? '' : (answers[names.first] ?? '').trim();
    if (value.isEmpty) return (fraction: 0, matched: matched);
    Map? hit;
    if (kind == 'select') {
      hit =
          rules.where((rule) => rule['value']?.toString() == value).firstOrNull;
    } else if (kind == 'number') {
      final parsed = parseNumber(value, const []);
      if (parsed != null && parsed.unit.isEmpty) {
        hit = rules.where((rule) {
          final text = '${rule['text'] ?? ''}'.trim();
          final target = double.tryParse(text.replaceAll(',', '.'));
          return text == '*' ||
              (target != null &&
                  _withinTolerance(parsed.value, target,
                      (rule['tolerance'] as num?)?.toDouble() ?? 0, 2));
        }).firstOrNull;
      }
    } else if (kind == 'text') {
      final caseSensitive = part['caseSensitive'] == true;
      hit = rules
          .where((rule) =>
              matchesWildcard(value, _plain(rule['text']), caseSensitive))
          .firstOrNull;
    }
    if (hit == null) return (fraction: 0, matched: matched);
    return (fraction: _fraction(hit), matched: [hit]);
  }

  // ── Drag and drop onto image / drag markers ──────────────────────────────

  /// qtype_ddimageortext: one share per drop zone with its right item.
  static double _ddImage(QuestionEntity q, Map<String, String> answers) {
    final right = (q.grading['ddDrops'] as Map).cast<String, Object?>();
    if (right.isEmpty) return 0;
    var hits = 0;
    right.forEach((name, choice) {
      if ((answers[name] ?? '') == '$choice') hits++;
    });
    return hits / right.length;
  }

  /// qtype_ddmarker: each drop zone is hit by at most one marker of its
  /// item, each marker counts once; the divisor is the larger of the number
  /// of zones and of markers placed, so extra markers lower the grade.
  static double _ddMarker(QuestionEntity q, Map<String, String> answers) {
    final zones = (q.grading['ddZones'] as List).whereType<Map>().toList();
    final names = (q.grading['ddMarkers'] as Map? ?? const {})
        .map((no, name) => MapEntry('$no', '$name'));
    final placed = <String, List<math.Point<double>>>{
      for (final entry in names.entries)
        entry.key: ddMarkerPoints(answers[entry.value] ?? ''),
    };
    final total = placed.values.fold<int>(0, (sum, list) => sum + list.length);
    final used = <String, Set<int>>{};
    var hits = 0;
    for (final zone in zones) {
      final choice = '${zone['choice']}';
      final points = placed[choice] ?? const [];
      for (var i = 0; i < points.length; i++) {
        if (used[choice]?.contains(i) == true) continue;
        if (ddShapeContains(
            '${zone['shape']}', '${zone['coords']}', points[i])) {
          (used[choice] ??= {}).add(i);
          hits++;
          break;
        }
      }
    }
    final divisor = math.max(zones.length, total);
    return divisor == 0 ? 0 : hits / divisor;
  }

  /// Marker positions as Moodle posts them: "x,y;x,y" in image pixels.
  static List<math.Point<double>> ddMarkerPoints(String value) => [
        for (final pair in value.split(';'))
          if (pair.split(',') case [final x, final y])
            if ((double.tryParse(x.trim()), double.tryParse(y.trim()))
                case (final px?, final py?))
              math.Point(px, py),
      ];

  /// Moodle drop zone shapes: circle "x,y;r", rectangle "x,y;w,h" and
  /// polygon "x1,y1;x2,y2;...".
  static bool ddShapeContains(
      String shape, String coords, math.Point<double> point) {
    final parts = coords.split(';').map((p) => p.trim()).toList();
    List<double> numbers(String text) =>
        text.split(',').map((n) => double.tryParse(n.trim()) ?? 0).toList();
    switch (shape) {
      case 'circle':
        if (parts.length < 2) return false;
        final centre = numbers(parts[0]);
        final radius = double.tryParse(parts[1]) ?? 0;
        if (centre.length < 2) return false;
        final dx = point.x - centre[0], dy = point.y - centre[1];
        return dx * dx + dy * dy <= radius * radius;
      case 'rectangle':
        if (parts.length < 2) return false;
        final corner = numbers(parts[0]), size = numbers(parts[1]);
        if (corner.length < 2 || size.length < 2) return false;
        return point.x >= corner[0] &&
            point.x <= corner[0] + size[0] &&
            point.y >= corner[1] &&
            point.y <= corner[1] + size[1];
      case 'polygon':
        final vertices = [
          for (final part in parts)
            if (numbers(part) case [final x, final y, ...]) math.Point(x, y),
        ];
        var inside = false;
        for (var i = 0, j = vertices.length - 1; i < vertices.length; j = i++) {
          final a = vertices[i], b = vertices[j];
          if ((a.y > point.y) != (b.y > point.y) &&
              point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x) {
            inside = !inside;
          }
        }
        return inside;
    }
    return false;
  }
}
