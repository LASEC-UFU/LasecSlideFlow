// End-to-end in the Windows Desktop app: real SlideRenderer, real local
// Python runtime, explicit confirmation, output display and timeout.
// Run: flutter test -d windows integration_test/python_local_execution_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_metadata_store.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/python_activity.dart';
import 'package:lasec_slide_flow/pptx_editor/widgets/slide_renderer.dart';

Widget _deck(PythonActivity activity) => MaterialApp(
      home: Scaffold(
        body: SlideRenderer(
          presentation: PresentationData(
            slides: const [],
            slideWidthEmu: 1280,
            slideHeightEmu: 720,
            theme: OOXMLTheme.defaultTheme,
            lazecMetadata: {
              'metadataStore': PresentationMetadataStore(
                presentationId: 'p',
                activities: [activity.toActivity(id: 'py', slideId: 's1')],
              ).toJson()
            },
          ),
          slide: const SlideData(index: 0, persistentId: 's1', elements: []),
          onPythonActivityChanged: (_, __, ___) {},
        ),
      ),
    );

Future<void> _runAndWait(WidgetTester tester, Finder until) async {
  await tester.tap(find.text('Executar'));
  for (var i = 0; i < 300 && find.text('Executar agora').evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(find.text('Executar código Python?'), findsOneWidget);
  await tester.tap(find.text('Executar agora'));
  for (var i = 0; i < 600 && until.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('runs installed Python after confirmation and shows output',
      (tester) async {
    await tester.pumpWidget(_deck(PythonActivity(
        code: 'import sys\nprint("soma", 2 + 3)\nprint("w", file=sys.stderr)')));
    await tester.pump(const Duration(seconds: 1));
    await _runAndWait(tester, find.textContaining('soma 5'));
    expect(find.textContaining('soma 5'), findsOneWidget);
    expect(find.textContaining('--- stderr ---'), findsOneWidget);
  });

  testWidgets('a looping activity stops at its declared timeout',
      (tester) async {
    await tester.pumpWidget(_deck(PythonActivity(
        code: 'while True:\n    pass\n', timeoutSeconds: 2)));
    await tester.pump(const Duration(seconds: 1));
    await _runAndWait(tester, find.textContaining('excedido'));
    expect(find.textContaining('Tempo limite de 2 s'), findsOneWidget);
  });
}
