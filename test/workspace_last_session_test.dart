import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:lasec_slide_flow/core/config/quiz_runtime_config.dart';
import 'package:lasec_slide_flow/core/services/quiz_state_service.dart';
import 'package:lasec_slide_flow/data/repositories/in_memory_auth_repository.dart';
import 'package:lasec_slide_flow/data/repositories/in_memory_quiz_repository.dart';
import 'package:lasec_slide_flow/domain/services/quiz_sync_server.dart';
import 'package:lasec_slide_flow/presentation/controllers/auth_controller.dart';
import 'package:lasec_slide_flow/presentation/controllers/professor_controller.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/file_project_store_io.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/presentation_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/presentation_editor.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/presentation_workspace.dart';

PresentationData _deck(int count) => PresentationData(
      slides: [
        for (var i = 0; i < count; i++)
          SlideData(index: i, elements: const [], persistentId: 'deck-$i'),
      ],
      slideWidthEmu: 12192000,
      slideHeightEmu: 6858000,
      theme: OOXMLTheme.defaultTheme,
    );

Future<(PresentationEditor, PresentationDocument)> _reopen(WidgetTester tester,
    {bool crashedLastTime = false}) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final support = (await tester
      .runAsync(() => Directory.systemTemp.createTemp('last-session')))!;
  addTearDown(() => support.deleteSync(recursive: true));
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async => support.path,
  );

  // What the previous session left behind.
  const key = 'presentation-project-v1-previous';
  final previous = PresentationDocument.fromPresentation(_deck(4));
  await tester.runAsync(() async {
    final store = FilePresentationProjectStore(key);
    await store.writeBytes(PresentationPackage().encode(previous));
    await store.writeSource(Uint8List.fromList([1, 2, 3]));
  });
  SharedPreferences.setMockInitialValues({
    'presentation.lastDraftKey': key,
    'presentation.lastSourceName': 'aula.pptx',
    'presentation.lastSlide.$key': previous.slides[2].id,
    if (crashedLastTime) 'presentation.openingUnstable': true,
  });

  const config = QuizRuntimeConfig();
  final auth =
      AuthController(InMemoryAuthRepository(settings: config.settings));
  await auth.init();
  final state = QuizStateService();
  final professor = ProfessorController(
      quizRepo: InMemoryQuizRepository(stateService: state),
      stateService: state,
      server: const HostedQuizSyncServer(serverUrl: 'http://192.168.1.2:8080'));
  await professor.init(auth.user!);

  await tester.runAsync(() async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: config),
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider.value(value: professor),
      ],
      child: MaterialApp(
        home: PresentationWorkspace(
          initial: _deck(1),
          restoreLastSession: true,
        ),
      ),
    ));
    for (var i = 0;
        i < 100 && find.byType(PresentationEditor).evaluate().isEmpty;
        i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump();
    }
  });
  return (
    tester.widget<PresentationEditor>(find.byType(PresentationEditor)),
    previous,
  );
}

void main() {
  testWidgets('reopening the app returns to the last deck and slide',
      (tester) async {
    final (editor, previous) = await _reopen(tester);
    final PresentationCommandBus bus = editor.bus;
    expect(bus.document.slides, hasLength(4));
    expect(bus.currentSlideId, previous.slides[2].id);
    expect(editor.sourceName, 'aula.pptx');
    expect(editor.originalPptx, [1, 2, 3]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a deck that closed the app is not reopened automatically',
      (tester) async {
    final (editor, _) = await _reopen(tester, crashedLastTime: true);
    expect(editor.bus.document.slides, hasLength(1));
    expect(editor.loadError, contains('aula.pptx'));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('presentation.lastDraftKey'), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
