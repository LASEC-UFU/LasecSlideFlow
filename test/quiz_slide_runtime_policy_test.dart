import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:lasec_slide_flow/core/config/quiz_runtime_config.dart';
import 'package:lasec_slide_flow/core/services/quiz_state_service.dart';
import 'package:lasec_slide_flow/core/theme/app_theme.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_definition.dart';
import 'package:lasec_slide_flow/data/repositories/in_memory_auth_repository.dart';
import 'package:lasec_slide_flow/data/repositories/in_memory_quiz_repository.dart';
import 'package:lasec_slide_flow/domain/services/quiz_sync_server.dart';
import 'package:lasec_slide_flow/presentation/controllers/auth_controller.dart';
import 'package:lasec_slide_flow/presentation/controllers/professor_controller.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/quiz_slide_runtime.dart';

String _marker(Map<String, Object?> json) =>
    '{QUIZ}\nquiz_data=${base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '')}';

void main() {
  late AuthController auth;
  late QuizStateService state;
  late ProfessorController professor;

  Future<void> setUpSession() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    const config = QuizRuntimeConfig();
    auth = AuthController(InMemoryAuthRepository(settings: config.settings));
    await auth.init();
    await auth
        .saveSettings(auth.settings.copyWith(studentPassword: 'senha-local'));
    state = QuizStateService();
    professor = ProfessorController(
        quizRepo: InMemoryQuizRepository(stateService: state),
        stateService: state,
        server: const HostedQuizSyncServer(serverUrl: 'http://192.168.1.2:8080'));
    await professor.init(auth.user!);
  }

  // The teacher session only exists on the Desktop host.
  final desktop = TargetPlatformVariant({TargetPlatform.windows});

  Future<void> pump(WidgetTester tester, PptxQuizDefinition definition) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(setUpSession);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: const QuizRuntimeConfig()),
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider.value(value: professor),
        ChangeNotifierProvider.value(value: state),
      ],
      child: MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(body: QuizSlideRuntime(definition: definition))),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('future-version Quiz shows a reason and starts no session',
      (tester) async {
    final future = PptxQuizDefinition.fromMarker(
        _marker({'schemaVersion': 2, 'question': 'x'}));
    await pump(tester, future);
    expect(find.text(future.unsupportedReason!), findsOneWidget);
    expect(find.text('Tentar novamente'), findsNothing);
    expect(professor.questions, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    professor.dispose();
    state.dispose();
    auth.dispose();
    await tester.pump(const Duration(seconds: 1));
  }, variant: desktop);

  testWidgets('a legacy deck password never changes the local setting',
      (tester) async {
    final legacy = PptxQuizDefinition.fromMarker(_marker({
      'schemaVersion': 1,
      'question': 'Quanto é 2 + 2?',
      'choices': ['3', '4', '5', '6'],
      'correctIndex': 1,
      'studentPassword': 'senha-do-deck',
    }));
    expect(legacy.hadLegacyCredentials, isTrue);
    await pump(tester, legacy);
    expect(auth.settings.studentPassword, 'senha-local');
    expect(professor.selectedQuiz, isNotNull,
        reason: 'the local session still starts with the deck questions');
    await tester.pumpWidget(const SizedBox.shrink());
    professor.dispose();
    state.dispose();
    auth.dispose();
    await tester.pump(const Duration(seconds: 1));
  }, variant: desktop);
}
