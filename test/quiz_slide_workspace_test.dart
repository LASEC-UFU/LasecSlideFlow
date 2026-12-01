import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lasec_slide_flow/core/config/quiz_runtime_config.dart';
import 'package:lasec_slide_flow/core/services/quiz_state_service.dart';
import 'package:lasec_slide_flow/core/theme/app_theme.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_definition.dart';
import 'package:lasec_slide_flow/data/repositories/in_memory_auth_repository.dart';
import 'package:lasec_slide_flow/data/repositories/in_memory_quiz_repository.dart';
import 'package:lasec_slide_flow/domain/services/quiz_sync_server.dart';
import 'package:lasec_slide_flow/presentation/controllers/auth_controller.dart';
import 'package:lasec_slide_flow/presentation/controllers/professor_controller.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/presentation_editor.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/quiz_slide_surface.dart';

void main() {
  testWidgets('editing Quiz stays inside slide workspace with ribbon visible',
      (tester) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    tester.view.resetPhysicalSize();
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const config = QuizRuntimeConfig();
    final auth =
        AuthController(InMemoryAuthRepository(settings: config.settings));
    await auth.init();
    final state = QuizStateService();
    final professor = ProfessorController(
        quizRepo: InMemoryQuizRepository(stateService: state),
        stateService: state,
        server:
            const HostedQuizSyncServer(serverUrl: 'http://192.168.1.2:8080'));
    await professor.init(auth.user!);
    final bus = PresentationCommandBus(PresentationDocument.fromPresentation(
        PresentationData(
            slides: const [SlideData(index: 0, elements: [])],
            slideWidthEmu: 12192000,
            slideHeightEmu: 6858000,
            theme: OOXMLTheme.defaultTheme)));
    final result = PresentationTools(bus).call('quiz.insert', {
      'index': 1,
      'marker': const PptxQuizDefinition(
              question: 'Quanto é 2 + 2?',
              choices: ['3', '4', '5', '6'],
              correctIndex: 1)
          .toMarker(),
    });
    expect(result['ok'], true);
    bus.selectSlide(bus.document.slides[1].id);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: config),
          ChangeNotifierProvider.value(value: auth),
          ChangeNotifierProvider.value(value: professor),
        ],
        child: MaterialApp(
            theme: AppTheme.dark, home: PresentationEditor(bus: bus))));
    await tester.pumpAndSettle();
    expect(find.text('LasecFlow'), findsOneWidget);
    expect(find.byType(QuizSlideSurface), findsOneWidget);
    final surface = tester.getRect(find.byType(QuizSlideSurface));
    expect(surface.left, greaterThan(100));
    expect(surface.top, greaterThan(100));
    expect(surface.right, lessThan(1600));
    expect(surface.bottom, lessThan(1000));
    expect(surface.width / surface.height, closeTo(16 / 9, 0.02));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    professor.dispose();
    state.dispose();
    auth.dispose();
    bus.dispose();
  }, variant: TargetPlatformVariant({TargetPlatform.windows}));
}
