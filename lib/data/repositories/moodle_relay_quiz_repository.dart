import '../../core/config/quiz_runtime_config.dart';
import '../../domain/entities/local_user_entity.dart';
import '../../domain/entities/student_entity.dart';
import '../../domain/entities/user_entity.dart';
import '../../domain/entities/quiz_state_entity.dart';
import '../../domain/repositories/i_quiz_repository.dart';
import '../datasources/moodle_datasource.dart';
import 'moodle_runtime_quiz_repository.dart';

/// Bridges authenticated browser participants to their own Moodle attempts.
class MoodleRelayQuizRepository extends MoodleRuntimeQuizRepository {
  final IMoodleDatasource datasource;
  final IQuizRepository api;
  final QuizRuntimeConfig config;
  final _participants = <int, LocalUserEntity>{};
  final _attempts = <int, int>{};
  final _submitted = <String>{};
  final _submitting = <String>{};
  QuizStateEntity? _hostState;

  @override
  Future<void> updateState(QuizStateEntity state) async {
    await super.updateState(state);
    _hostState = state;
  }

  @override
  Future<QuizStateEntity> getLiveState() async =>
      _hostState ?? await super.getLiveState();

  @override
  Future<QuizStateEntity> resetSession(int quizId, String quizTitle) async {
    final state = await super.resetSession(quizId, quizTitle);
    _hostState = state;
    _submitted.clear();
    return state;
  }

  MoodleRelayQuizRepository(
      {required this.datasource, required this.api, required this.config})
      : super(moodleQuiz: api, config: config);

  Future<Map<String, dynamic>?> authenticate(
      String username, String password) async {
    final response =
        await datasource.login(config.moodleBaseUrl, username, password);
    final id = (response['userId'] as num).toInt();
    final token = '${response['token']}';
    final courses =
        await datasource.getCourses(config.moodleBaseUrl, token, id);
    if (!courses.any((c) => c['id'] == config.courseId)) return null;
    final user = LocalUserEntity(
        id: id,
        name: '${response['fullname'] ?? username}',
        isTeacher: false,
        username: username,
        token: token,
        baseUrl: config.moodleBaseUrl,
        courseId: config.courseId,
        availableFunctions:
            Set<String>.from(response['functions'] as List? ?? []));
    _participants[id] = user;
    return {'name': user.name, 'studentId': id, 'role': 'student'};
  }

  @override
  Future<List<StudentEntity>> loadStudents() async => [
        for (final user in _participants.values)
          StudentEntity(id: user.id, name: user.name),
      ];

  @override
  Future<void> saveRemoteAnswer(Map<String, dynamic> body) async {
    final id = (body['studentId'] as num?)?.toInt();
    final user = _participants[id];
    if (user == null) {
      throw StateError('Entre com sua conta Moodle antes de responder.');
    }
    final state = await getLiveState();
    if (!state.isActive ||
        '${body['roundId']}' != state.roundId ||
        body['questionSlot'] != state.currentSlot ||
        (state.endsAt != null && DateTime.now().isAfter(state.endsAt!))) {
      throw StateError('A questão não está aberta para respostas.');
    }
    final key = '$id:${state.roundId}:${state.currentSlot}';
    if (_submitted.contains(key) || !_submitting.add(key)) return;
    try {
      final moodleUser = UserEntity(
          id: user.id,
          fullname: user.name,
          username: user.username,
          token: user.token,
          baseUrl: user.baseUrl,
          isTeacher: false,
          availableFunctions: user.availableFunctions);
      final attempt = _attempts[user.id] ??=
          await api.startAttempt(moodleUser, state.quizId);
      final question =
          await api.getQuestion(moodleUser, attempt, state.currentSlot);
      final prefix =
          RegExp(r'^q\d+:\d+').firstMatch(question.inputBaseName)?.group(0);
      final raw = body['answers'] as Map? ?? {};
      final answers = <String, String>{
        for (final entry in raw.entries)
          (prefix == null
                  ? '${entry.key}'
                  : '${entry.key}'.replaceFirst(RegExp(r'^q\d+:\d+'), prefix)):
              '${entry.value}',
      };
      final correct =
          await api.submitPage(moodleUser, attempt, question, answers);
      await api.submitScore(
          user: moodleUser,
          courseId: config.courseId,
          score: correct ? 1 : 0,
          correct: correct,
          page: question.page);
      _submitted.add(key);
    } finally {
      _submitting.remove(key);
    }
  }
}
