import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/data/datasources/local_datasource.dart';
import 'package:lasec_slide_flow/domain/entities/answer_record_entity.dart';
import 'package:lasec_slide_flow/domain/entities/app_settings_entity.dart';
import 'package:lasec_slide_flow/domain/entities/question_entity.dart';
import 'package:lasec_slide_flow/domain/entities/quiz_state_entity.dart';
import 'package:lasec_slide_flow/core/utils/moodle_html_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('essay answers remain pending until the professor assigns points',
      () async {
    final store = LocalDatasource();
    final quiz = await store.saveQuiz('Dissertativa', const []);
    final session = await store.createSession(quiz.id, quiz.name);
    await store.saveAnswer(AnswerRecordEntity(
        id: 0,
        sessionId: session,
        studentId: 7,
        studentName: 'Ana',
        questionSlot: 1,
        roundId: 'r1',
        answerData: const {'q0:1_answer': 'Minha resposta'},
        isCorrect: false,
        score: 0,
        answeredAt: DateTime.now(),
        pendingReview: true));
    final pending = await store.pendingReviews(session);
    expect(pending, hasLength(1));
    expect((await store.loadScores(session)).single.score, 0);
    await store.gradeReview(session, (pending.single['id'] as num).toInt(), 3);
    expect(await store.pendingReviews(session), isEmpty);
    expect((await store.loadScores(session)).single.score, 3);
  });

  test('uses the documented default passwords when settings are absent',
      () async {
    final settings = await LocalDatasource().loadSettings();
    expect(settings.teacherPassword, AppSettingsEntity.defaultTeacherPassword);
    expect(settings.studentPassword, AppSettingsEntity.defaultStudentPassword);
  });

  test('persists quiz data in the namespaced Gestor-compatible key-value store',
      () async {
    final store = LocalDatasource();
    await store.saveSettings(
      const AppSettingsEntity(
        teacherPassword: 'teacher',
        studentPassword: 'student',
        quizTitle: 'Arquitetura',
        defaultDurationSeconds: 45,
      ),
    );
    await store.replaceStudentList(['Ana', 'Bruno', 'Ana']);
    final quiz = await store.saveQuiz(
      'Aula 1',
      const [
        QuestionEntity(
          slot: 1,
          page: 0,
          text: 'Pergunta',
          choices: [ParsedChoice(value: 'a', text: 'A', isCorrect: true)],
          inputBaseName: 'q1:1_answer',
          seqCheck: 'sequence-check',
        ),
      ],
    );

    final sessionId = await store.createSession(quiz.id, quiz.name);
    await store.updateSession(
      sessionId,
      QuizStateEntity(
        status: QuizStatus.active,
        quizId: quiz.id,
        quizTitle: quiz.name,
        currentSlot: 1,
        roundId: 'round-1',
      ),
    );
    await store.saveAnswer(
      AnswerRecordEntity(
        id: 0,
        sessionId: sessionId,
        studentId: 1,
        studentName: 'Ana',
        questionSlot: 1,
        roundId: 'round-1',
        answerData: const {'answer': 'a'},
        isCorrect: true,
        score: 100,
        answeredAt: DateTime.utc(2026),
      ),
    );

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(LocalDatasource.storageKey), isNotNull);
    expect((await store.loadSettings()).quizTitle, 'Arquitetura');
    expect((await store.loadStudents()).map((student) => student.name),
        ['Ana', 'Bruno']);
    expect((await store.loadQuizWithQuestions(quiz.id))!.questions.single.text,
        'Pergunta');
    expect((await store.getSessionState(sessionId))!.currentSlot, 1);
    expect((await store.loadScores(sessionId)).single.score, 100);
  });
}
