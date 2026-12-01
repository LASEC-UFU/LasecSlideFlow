import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/question_serializer.dart';
import '../../domain/entities/answer_record_entity.dart';
import '../../domain/entities/app_settings_entity.dart';
import '../../domain/entities/local_quiz_entity.dart';
import '../../domain/entities/local_user_entity.dart';
import '../../domain/entities/question_entity.dart';
import '../../domain/entities/quiz_state_entity.dart';
import '../../domain/entities/score_entity.dart';
import '../../domain/entities/student_entity.dart';

/// Dados locais no formato chave-valor usado pelo Gestor-UFU.
///
/// Tudo fica em um documento versionado e namespaced. Isso remove a
/// dependência de SQLite e permite sincronizar esta chave sem colidir com os
/// módulos do Gestor-UFU.
class LocalDatasource {
  static const storageKey = 'lasec_slide_flow.runtime.v1';
  static const _schemaVersion = 1;

  Future<Map<String, dynamic>> _read() async {
    final raw = (await SharedPreferences.getInstance()).getString(storageKey);
    if (raw == null || raw.isEmpty) return _empty();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['version'] != _schemaVersion) {
        return _empty();
      }
      return Map<String, dynamic>.from(decoded);
    } on Object {
      return _empty();
    }
  }

  Future<void> _write(Map<String, dynamic> document) async {
    await (await SharedPreferences.getInstance()).setString(
      storageKey,
      jsonEncode(document),
    );
  }

  /// Retrato bruto usado apenas pelo cofre de pasta compartilhada.
  Future<String> exportDocument() async =>
      (await SharedPreferences.getInstance()).getString(storageKey) ??
      jsonEncode(_empty());

  /// Substitui o retrato local por outro que já passou pela validação do cofre.
  Future<void> importDocument(String raw) async {
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['version'] != _schemaVersion) {
      throw const FormatException('Banco compartilhado do SlideFlow inválido.');
    }
    await (await SharedPreferences.getInstance()).setString(storageKey, raw);
  }

  Map<String, dynamic> _empty() => {
        'version': _schemaVersion,
        'settings': <String, dynamic>{},
        'students': <dynamic>[],
        'quizzes': <dynamic>[],
        'sessions': <dynamic>[],
        'answers': <dynamic>[],
        'nextIds': {'student': 1, 'quiz': 1, 'session': 1, 'answer': 1},
      };

  Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  List<Map<String, dynamic>> _maps(Object? value) => value is List
      ? value
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList()
      : <Map<String, dynamic>>[];

  int _nextId(Map<String, dynamic> state, String type) {
    final ids = _map(state['nextIds']);
    final id = (ids[type] as num?)?.toInt() ?? 1;
    ids[type] = id + 1;
    state['nextIds'] = ids;
    return id;
  }

  Future<AppSettingsEntity> loadSettings() async {
    final settings = _map((await _read())['settings']);
    final options = (settings['durationOptions'] as List? ?? const [])
        .whereType<num>()
        .map((item) => item.toInt())
        .toList();
    return AppSettingsEntity(
      teacherPassword: _password(settings['teacherPassword'],
          AppSettingsEntity.defaultTeacherPassword),
      studentPassword: _password(settings['studentPassword'],
          AppSettingsEntity.defaultStudentPassword),
      quizTitle: '${settings['quizTitle'] ?? 'Quiz Presencial'}',
      defaultDurationSeconds:
          (settings['defaultDurationSeconds'] as num?)?.toInt() ?? 30,
      durationOptions:
          options.isEmpty ? const [15, 20, 30, 45, 60, 90, 120] : options,
    );
  }

  String _password(Object? value, String fallback) {
    final password = value?.toString().trim() ?? '';
    return password.isEmpty ? fallback : password;
  }

  Future<void> saveSettings(AppSettingsEntity value) async {
    final document = await _read();
    document['settings'] = {
      'teacherPassword': value.teacherPassword,
      'studentPassword': value.studentPassword,
      'quizTitle': value.quizTitle,
      'defaultDurationSeconds': value.defaultDurationSeconds,
      'durationOptions': value.durationOptions,
    };
    await _write(document);
  }

  Future<void> saveSession(LocalUserEntity user) async {
    final document = await _read();
    document['session'] = {
      'id': user.id,
      'name': user.name,
      'isTeacher': user.isTeacher,
    };
    await _write(document);
  }

  Future<LocalUserEntity?> loadSession() async {
    final value = _map((await _read())['session']);
    final id = (value['id'] as num?)?.toInt();
    final name = value['name'] as String?;
    if (id == null || name == null || name.isEmpty) return null;
    return LocalUserEntity(
      id: id,
      name: name,
      isTeacher: value['isTeacher'] == true,
    );
  }

  Future<void> clearSession() async {
    final document = await _read();
    document.remove('session');
    await _write(document);
  }

  Future<List<StudentEntity>> loadStudents() async {
    final students = _maps((await _read())['students'])
        .map(
          (value) => StudentEntity(
            id: (value['id'] as num).toInt(),
            name: '${value['name']}',
          ),
        )
        .toList();
    students.sort((a, b) => a.name.compareTo(b.name));
    return students;
  }

  Future<StudentEntity?> getStudentByName(String name) async {
    final target = name.trim().toLowerCase();
    for (final student in await loadStudents()) {
      if (student.name.trim().toLowerCase() == target) return student;
    }
    return null;
  }

  Future<StudentEntity> getOrCreateStudentByName(String name) async {
    final normalized = name.trim();
    if (normalized.isEmpty) throw ArgumentError.value(name, 'name');
    final existing = await getStudentByName(normalized);
    if (existing != null) return existing;
    final document = await _read();
    final students = _maps(document['students']);
    final student = {
      'id': _nextId(document, 'student'),
      'name': normalized,
    };
    students.add(student);
    document['students'] = students;
    await _write(document);
    return StudentEntity(id: student['id'] as int, name: normalized);
  }

  Future<void> replaceStudentList(List<String> names) async {
    final document = await _read();
    final seen = <String>{};
    final students = <Map<String, dynamic>>[];
    for (final raw in names) {
      final name = raw.trim();
      if (name.isEmpty || !seen.add(name.toLowerCase())) continue;
      students.add({'id': _nextId(document, 'student'), 'name': name});
    }
    document['students'] = students;
    await _write(document);
  }

  Future<List<LocalQuizEntity>> loadQuizzes() async {
    final quizzes = _maps((await _read())['quizzes'])
        .map(
          (value) => LocalQuizEntity(
            id: (value['id'] as num).toInt(),
            name: '${value['name']}',
          ),
        )
        .toList();
    quizzes.sort((a, b) => b.id.compareTo(a.id));
    return quizzes;
  }

  Future<LocalQuizEntity> saveQuiz(
    String name,
    List<QuestionEntity> questions,
  ) async {
    final document = await _read();
    final id = _nextId(document, 'quiz');
    final quizzes = _maps(document['quizzes']);
    quizzes.add({
      'id': id,
      'name': name,
      'questions': questions.map(QuestionSerializer.encode).toList(),
    });
    document['quizzes'] = quizzes;
    await _write(document);
    return LocalQuizEntity(id: id, name: name, questions: questions);
  }

  Future<LocalQuizEntity?> loadQuizWithQuestions(int quizId) async {
    for (final quiz in _maps((await _read())['quizzes'])) {
      if ((quiz['id'] as num?)?.toInt() != quizId) continue;
      final questions = (quiz['questions'] as List? ?? const [])
          .whereType<String>()
          .map(QuestionSerializer.decode)
          .toList();
      return LocalQuizEntity(
        id: quizId,
        name: '${quiz['name']}',
        questions: questions,
      );
    }
    return null;
  }

  Future<void> deleteQuiz(int quizId) async {
    final document = await _read();
    document['quizzes'] = _maps(document['quizzes'])
        .where((value) => (value['id'] as num?)?.toInt() != quizId)
        .toList();
    document['sessions'] = _maps(document['sessions'])
        .where((value) => (value['quizId'] as num?)?.toInt() != quizId)
        .toList();
    await _write(document);
  }

  Future<int> createSession(int quizId, String quizTitle) async {
    final document = await _read();
    final id = _nextId(document, 'session');
    final sessions = _maps(document['sessions']);
    sessions.add({
      'id': id,
      'quizId': quizId,
      'state': _stateToMap(
        QuizStateEntity(
          status: QuizStatus.waiting,
          quizId: quizId,
          quizTitle: quizTitle,
        ),
      ),
    });
    document['sessions'] = sessions;
    await _write(document);
    return id;
  }

  Future<void> updateSession(int sessionId, QuizStateEntity value) async {
    final document = await _read();
    final sessions = _maps(document['sessions']);
    final index = sessions.indexWhere(
      (item) => (item['id'] as num?)?.toInt() == sessionId,
    );
    if (index < 0) return;
    sessions[index]['state'] = _stateToMap(value);
    document['sessions'] = sessions;
    await _write(document);
  }

  Future<QuizStateEntity?> getSessionState(int sessionId) async {
    for (final session in _maps((await _read())['sessions'])) {
      if ((session['id'] as num?)?.toInt() == sessionId) {
        return _stateFromMap(_map(session['state']));
      }
    }
    return null;
  }

  Future<int?> getLatestSessionId(int quizId) async {
    var latest = 0;
    for (final session in _maps((await _read())['sessions'])) {
      if ((session['quizId'] as num?)?.toInt() != quizId) continue;
      latest = latest < (session['id'] as num).toInt()
          ? (session['id'] as num).toInt()
          : latest;
    }
    return latest == 0 ? null : latest;
  }

  Future<QuizStateEntity?> loadLatestSession(int quizId) async {
    final id = await getLatestSessionId(quizId);
    return id == null ? null : getSessionState(id);
  }

  Future<void> saveAnswer(AnswerRecordEntity answer) async {
    final document = await _read();
    final answers = _maps(document['answers']);
    answers.removeWhere(
      (item) =>
          (item['sessionId'] as num?)?.toInt() == answer.sessionId &&
          (item['studentId'] as num?)?.toInt() == answer.studentId &&
          (item['questionSlot'] as num?)?.toInt() == answer.questionSlot &&
          item['roundId'] == answer.roundId,
    );
    answers.add({
      'id': _nextId(document, 'answer'),
      'sessionId': answer.sessionId,
      'studentId': answer.studentId,
      'studentName': answer.studentName,
      'questionSlot': answer.questionSlot,
      'roundId': answer.roundId,
      'answerData': answer.answerData,
      'isCorrect': answer.isCorrect,
      'pendingReview': answer.pendingReview,
      'score': answer.score,
      'answeredAt': answer.answeredAt.toUtc().toIso8601String(),
    });
    document['answers'] = answers;
    await _write(document);
  }

  Future<bool> hasStudentAnswered(
    int sessionId,
    int studentId,
    int questionSlot,
    String roundId,
  ) async {
    return _maps((await _read())['answers']).any(
      (item) =>
          (item['sessionId'] as num?)?.toInt() == sessionId &&
          (item['studentId'] as num?)?.toInt() == studentId &&
          (item['questionSlot'] as num?)?.toInt() == questionSlot &&
          item['roundId'] == roundId,
    );
  }

  Future<List<Map<String, dynamic>>> pendingReviews(int sessionId) async =>
      _maps((await _read())['answers']).where((answer) =>
          answer['sessionId'] == sessionId && answer['pendingReview'] == true).toList();

  Future<void> gradeReview(int sessionId, int answerId, int score) async {
    if (score < 0) throw ArgumentError.value(score);
    final document = await _read();
    final answers = _maps(document['answers']);
    final answer = answers.where((a) => a['sessionId'] == sessionId && a['id'] == answerId).firstOrNull;
    if (answer == null) throw StateError('Resposta não encontrada nesta sessão.');
    answer['score'] = score; answer['isCorrect'] = score > 0; answer['pendingReview'] = false;
    document['answers'] = answers;
    await _write(document);
  }

  Future<List<ScoreEntity>> loadScores(int sessionId) async {
    final totals = <int, Map<String, dynamic>>{};
    for (final answer in _maps((await _read())['answers'])) {
      if ((answer['sessionId'] as num?)?.toInt() != sessionId) continue;
      final studentId = (answer['studentId'] as num?)?.toInt() ?? 0;
      final total = totals.putIfAbsent(
        studentId,
        () => {
          'name': '${answer['studentName'] ?? 'Aluno'}',
          'score': 0,
          'correct': 0,
          'pages': <int>[],
          'rounds': <int, String>{},
        },
      );
      total['score'] =
          (total['score'] as int) + ((answer['score'] as num?)?.toInt() ?? 0);
      total['correct'] =
          (total['correct'] as int) + (answer['isCorrect'] == true ? 1 : 0);
      final page = (answer['questionSlot'] as num?)?.toInt() ?? 0;
      (total['pages'] as List<int>).add(page);
      (total['rounds'] as Map<int, String>)[page] =
          '${answer['roundId'] ?? ''}';
    }
    final entries = totals.entries.toList()
      ..sort((a, b) =>
          (b.value['score'] as int).compareTo(a.value['score'] as int));
    return [
      for (var index = 0; index < entries.length; index++)
        ScoreEntity(
          studentId: '${entries[index].key}',
          studentName: entries[index].value['name'] as String,
          score: entries[index].value['score'] as int,
          correctCount: entries[index].value['correct'] as int,
          totalAnswered: (entries[index].value['pages'] as List<int>).length,
          rank: index + 1,
          answeredPages: entries[index].value['pages'] as List<int>,
          answeredPageRounds:
              entries[index].value['rounds'] as Map<int, String>,
        ),
    ];
  }

  Future<void> deleteSessionAnswers(int sessionId) async {
    final document = await _read();
    document['answers'] = _maps(document['answers'])
        .where((item) => (item['sessionId'] as num?)?.toInt() != sessionId)
        .toList();
    await _write(document);
  }

  Map<String, dynamic> _stateToMap(QuizStateEntity value) => {
        'status': value.status.name,
        'currentPage': value.currentPage,
        'currentSlot': value.currentSlot,
        'totalPages': value.totalPages,
        'quizId': value.quizId,
        'courseId': value.courseId,
        'quizTitle': value.quizTitle,
        'roundId': value.roundId,
        'durationSeconds': value.durationSeconds,
        'startOnFirstResponse': value.startOnFirstResponse,
        'timerStarted': value.timerStarted,
        'startedAt': value.startedAt?.toUtc().toIso8601String(),
        'endsAt': value.endsAt?.toUtc().toIso8601String(),
      };

  QuizStateEntity _stateFromMap(Map<String, dynamic> value) => QuizStateEntity(
        status: switch ('${value['status']}') {
          'active' => QuizStatus.active,
          'closed' => QuizStatus.closed,
          'finished' => QuizStatus.finished,
          _ => QuizStatus.waiting,
        },
        currentPage: (value['currentPage'] as num?)?.toInt() ?? -1,
        currentSlot: (value['currentSlot'] as num?)?.toInt() ?? 0,
        totalPages: (value['totalPages'] as num?)?.toInt() ?? 0,
        quizId: (value['quizId'] as num?)?.toInt() ?? 0,
        courseId: (value['courseId'] as num?)?.toInt() ?? 0,
        quizTitle: '${value['quizTitle'] ?? 'Quiz'}',
        roundId: '${value['roundId'] ?? ''}',
        durationSeconds: (value['durationSeconds'] as num?)?.toInt() ?? 30,
        startOnFirstResponse: value['startOnFirstResponse'] == true,
        timerStarted: value['timerStarted'] == true,
        startedAt: value['startedAt'] is String
            ? DateTime.tryParse(value['startedAt'] as String)
            : null,
        endsAt: value['endsAt'] is String
            ? DateTime.tryParse(value['endsAt'] as String)
            : null,
      );
}
