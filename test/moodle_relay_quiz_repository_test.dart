import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/config/quiz_runtime_config.dart';
import 'package:lasec_slide_flow/data/datasources/moodle_datasource.dart';
import 'package:lasec_slide_flow/data/repositories/moodle_relay_quiz_repository.dart';
import 'package:lasec_slide_flow/domain/entities/local_user_entity.dart';
import 'package:lasec_slide_flow/domain/entities/moodle_course.dart';
import 'package:lasec_slide_flow/domain/entities/question_entity.dart';
import 'package:lasec_slide_flow/domain/entities/quiz_state_entity.dart';
import 'package:lasec_slide_flow/domain/entities/user_entity.dart';
import 'package:lasec_slide_flow/domain/repositories/i_quiz_repository.dart';

class _Datasource implements IMoodleDatasource {
  @override
  Future<Map<String, dynamic>> login(
          String baseUrl, String username, String password) async =>
      {
        'userId': username == 'ana' ? 11 : 12,
        'token': 'token-$username',
        'fullname': username,
        'functions': <String>[],
      };
  @override
  Future<List<Map<String, dynamic>>> getCourses(
          String baseUrl, String token, int userId) async =>
      [
        {'id': 7}
      ];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Api implements IQuizRepository {
  QuizStateEntity state = QuizStateEntity.empty();
  int releases = 0;
  int timerStarts = 0;
  final submissions =
      <({int user, int attempt, Map<String, String> answers})>[];
  @override
  Future<List<MoodleCourse>> getCourses(UserEntity user) async =>
      [const MoodleCourse(id: 7, shortname: 'Aula', fullname: 'Aula')];
  @override
  Future<int> startAttempt(UserEntity user, int quizId,
          {void Function(String)? onLog}) async =>
      user.id * 10;
  @override
  Future<QuestionEntity> getQuestion(
          UserEntity user, int attemptId, int slot) async =>
      QuestionEntity(
          slot: slot,
          page: 0,
          text: 'Questão',
          choices: const [],
          inputBaseName: 'q$attemptId:${slot}_answer',
          seqCheck: '1');
  @override
  Future<bool> submitPage(UserEntity user, int attemptId,
      QuestionEntity question, Map<String, String> answers) async {
    submissions.add((user: user.id, attempt: attemptId, answers: answers));
    return true;
  }

  @override
  Future<void> submitScore(
      {required UserEntity user,
      required int courseId,
      required int score,
      required bool correct,
      required int page}) async {}
  @override
  Future<void> releaseQuestion(
      {required UserEntity user,
      required int courseId,
      required int page,
      required int slot,
      required int duration,
      required bool startOnFirstResponse,
      required int totalPages,
      required String quizName,
      required int quizId}) async {
    releases++;
    state = QuizStateEntity(
        status: QuizStatus.active,
        currentPage: page,
        currentSlot: slot,
        totalPages: totalPages,
        courseId: courseId,
        quizId: quizId,
        roundId: 'moodle-round-$releases',
        durationSeconds: duration,
        startOnFirstResponse: startOnFirstResponse,
        timerStarted: !startOnFirstResponse);
  }

  @override
  Future<void> closeQuestion(UserEntity user, int courseId) async {
    state = const QuizStateEntity(status: QuizStatus.closed);
  }

  @override
  Future<QuizStateEntity> getQuizState(UserEntity user, int courseId) async =>
      state;
  @override
  Future<QuizStateEntity> startQuestionTimerIfNeeded(
      UserEntity user, int courseId) async {
    timerStarts++;
    final now = DateTime.now();
    state = QuizStateEntity(
        status: state.status,
        currentPage: state.currentPage,
        currentSlot: state.currentSlot,
        quizId: state.quizId,
        courseId: state.courseId,
        roundId: state.roundId,
        durationSeconds: state.durationSeconds,
        startOnFirstResponse: true,
        timerStarted: true,
        startedAt: now,
        endsAt: now.add(Duration(seconds: state.durationSeconds)));
    return state;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('each authenticated student submits to their own Moodle attempt',
      () async {
    final api = _Api();
    final relay = MoodleRelayQuizRepository(
        datasource: _Datasource(),
        api: api,
        config: QuizRuntimeConfig.online(
            moodleBaseUrl: 'https://moodle.example', courseId: 7));
    await relay.initialize(const LocalUserEntity(
        id: 1,
        name: 'Professor',
        isTeacher: true,
        token: 'teacher-token',
        baseUrl: 'https://moodle.example'));
    await relay.authenticate('ana', 'example');
    await relay.authenticate('bruno', 'example');
    await relay.updateState(const QuizStateEntity(
        status: QuizStatus.active,
        currentSlot: 1,
        currentPage: 0,
        quizId: 42,
        courseId: 7,
        roundId: 'round-1',
        durationSeconds: 30));
    Map<String, dynamic> answer(int id) => {
          'studentId': id,
          'questionSlot': 1,
          'roundId': 'moodle-round-1',
          'answers': {'q99:1_answer': '2'}
        };
    await relay.saveRemoteAnswer(answer(11));
    await relay.saveRemoteAnswer(answer(12));
    await relay.saveRemoteAnswer(answer(11));
    expect(api.submissions, hasLength(2));
    expect(api.submissions[0].user, 11);
    expect(api.submissions[0].attempt, 110);
    expect(api.submissions[0].answers, {'q110:1_answer': '2'});
    expect(api.submissions[1].answers, {'q120:1_answer': '2'});
    expect(await relay.loadStudents(), hasLength(2));
    await expectLater(relay.saveRemoteAnswer(answer(99)), throwsStateError);
    await relay.updateState(const QuizStateEntity(
        status: QuizStatus.closed, currentSlot: 1, roundId: 'round-1'));
    await expectLater(relay.saveRemoteAnswer(answer(12)), throwsStateError);
  });

  test(
      'starting a remote timer preserves Moodle round and does not release again',
      () async {
    final api = _Api();
    final relay = MoodleRelayQuizRepository(
        datasource: _Datasource(),
        api: api,
        config: QuizRuntimeConfig.online(
            moodleBaseUrl: 'https://moodle.example', courseId: 7));
    await relay.initialize(const LocalUserEntity(
        id: 1,
        name: 'Professor',
        isTeacher: true,
        token: 'teacher-token',
        baseUrl: 'https://moodle.example'));
    await relay.updateState(const QuizStateEntity(
        status: QuizStatus.active,
        currentSlot: 1,
        quizId: 42,
        roundId: 'local-round',
        durationSeconds: 30,
        startOnFirstResponse: true));
    expect((await relay.getLiveState()).roundId, 'moodle-round-1');
    final started = await relay.startTimerIfNeeded();
    expect(started.roundId, 'moodle-round-1');
    expect(started.timerStarted, true);
    expect(started.endsAt, isNotNull);
    expect(api.releases, 1);
    expect(api.timerStarts, 1);
  });
}
