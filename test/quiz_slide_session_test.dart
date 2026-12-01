import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/services/quiz_state_service.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_definition.dart';
import 'package:lasec_slide_flow/data/repositories/in_memory_quiz_repository.dart';
import 'package:lasec_slide_flow/domain/entities/local_user_entity.dart';
import 'package:lasec_slide_flow/domain/services/quiz_sync_server.dart';
import 'package:lasec_slide_flow/presentation/controllers/professor_controller.dart';

void main() {
  for (final firstResponse in [true, false]) {
    test(
        'unlimited local slide has no expiration (first response: $firstResponse)',
        () async {
      final state = QuizStateService();
      final professor = ProfessorController(
          quizRepo: InMemoryQuizRepository(stateService: state),
          stateService: state,
          server: const HostedQuizSyncServer(serverUrl: ''));
      addTearDown(professor.dispose);
      addTearDown(state.dispose);
      await professor.init(
          const LocalUserEntity(id: 1, name: 'Professor', isTeacher: true));
      await professor.activateSlideQuiz(PptxQuizDefinition(
          question: 'Teste sem limite',
          choices: const ['A', 'B'],
          durationSeconds: 0,
          startOnFirstResponse: firstResponse));
      await professor.releaseQuestion(professor.questions.single);
      expect(professor.quizState.isActive, true);
      expect(professor.quizState.durationSeconds, 0);
      expect(professor.quizState.endsAt, isNull);
      expect(professor.quizState.isTimerPending, false);
    });
  }
}
