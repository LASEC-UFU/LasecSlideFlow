import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/python_activity.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_metadata_store.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/project_codec.dart';
import 'package:lasec_slide_flow/pptx_editor/widgets/slide_renderer.dart';

void main() {
  test('Python source round trips as versioned presentation activity', () {
    final activity = PythonActivity(
      code: 'print("Olá")',
      runtimePreference: 'pyodide',
      dependencies: const ['numpy', 'matplotlib'],
      timeoutSeconds: 45,
    ).toActivity(id: 'python-1', slideId: 'slide-1');

    final decoded = PythonActivity.fromActivity(activity);
    expect(decoded.code, 'print("Olá")');
    expect(decoded.runtimePreference, 'pyodide');
    expect(decoded.dependencies, ['numpy', 'matplotlib']);
    expect(decoded.timeoutSeconds, 45);
  });

  test('Python metadata validation requires source code', () {
    final registry = createInteractiveActivityRegistry();
    final activity = PythonActivity(code: 'print(1)')
        .toActivity(id: 'python-1', slideId: 'slide-1');
    expect(
      PresentationMetadataStore(presentationId: 'p', activities: [activity])
          .validateForSlides(['slide-1'], registry: registry)
          .activities
          .single
          .data['code'],
      'print(1)',
    );
    expect(
      () => registry.normalize(activity.copyWith(data: const {})),
      throwsFormatException,
    );
  });

  test('activity policy rejects invalid runtime and unbounded timeout', () {
    expect(() => PythonActivity(code: '', runtimePreference: 'shell'),
        throwsFormatException);
    expect(() => PythonActivity(code: '', timeoutSeconds: 301),
        throwsFormatException);
    expect(
      () => PythonActivity(code: '', dependencies: const ['../outside']),
      throwsFormatException,
    );
  });

  test('presentation API upserts Python activity into native project data', () {
    final source = PresentationData(
      slides: const [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(source),
    );
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    final slideId = bus.document.slides.single.id;

    final result = tools.call('activity.upsert', {
      'slideId': slideId,
      'type': 'python',
      'schemaVersion': 1,
      'data': {'code': 'print(42)', 'runtimePreference': 'auto'},
    });

    expect(result['ok'], isTrue, reason: '$result');
    final activity = bus.document.metadata.activities.single;
    expect(activity.type, 'python');
    expect(PythonActivity.fromActivity(activity).code, 'print(42)');
    final encoded = PresentationProjectCodec().encode(bus.document);
    final decoded = PresentationProjectCodec().decode(encoded);
    expect(PythonActivity.fromActivity(decoded.metadata.activities.single).code,
        'print(42)');
  });

  testWidgets('metadata activity renders and persists editor changes',
      (tester) async {
    final activity = PythonActivity(code: 'print(1)')
        .toActivity(id: 'python-activity', slideId: 'slide-1');
    final metadata = PresentationMetadataStore(
      presentationId: 'presentation-1',
      activities: [activity],
    );
    final source = PresentationData(
      slides: const [],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
      lazecMetadata: {'metadataStore': metadata.toJson()},
    );
    final changes = <(String, String, String)>[];

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SlideRenderer(
          presentation: source,
          slide: const SlideData(
            index: 0,
            persistentId: 'slide-1',
            elements: [],
          ),
          onPythonActivityChanged: (activityId, slideId, code) =>
              changes.add((activityId, slideId, code)),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final codeEditor = find.byType(TextField).first;
    expect(tester.widget<TextField>(codeEditor).readOnly, isFalse);
    await tester.enterText(codeEditor, 'print(2)');
    await tester.pump(const Duration(milliseconds: 600));

    expect(changes, [('python-activity', 'slide-1', 'print(2)')]);
  });
}
