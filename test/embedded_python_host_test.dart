import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/bootstrap/embedded_python_host_io.dart';
import 'package:lasec_slide_flow/pptx_editor/widgets/slide_renderer.dart';

Map<String, Object?> _state({Object? data}) => {
      'slide': '257',
      'activityId': 'ppt-python-abc',
      'slideId': 'ppt-slide-abc',
      'activity': {
        'type': 'python',
        'schemaVersion': 1,
        'data': data ?? {'code': 'print(6 * 7)', 'timeoutSeconds': 30},
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parses the state written by the PowerPoint add-in', () {
    final state = EmbeddedPythonState.parse(_state());
    expect(state.nativeSlide, '257');
    expect(state.activityId, 'ppt-python-abc');
    expect(state.slideId, 'ppt-slide-abc');
    expect(state.activity.code, 'print(6 * 7)');
  });

  test('refuses malformed or non-Python state', () {
    expect(() => EmbeddedPythonState.parse('x'), throwsFormatException);
    expect(() => EmbeddedPythonState.parse({..._state(), 'slide': 1}),
        throwsFormatException);
    expect(
        () => EmbeddedPythonState.parse(
            {..._state(), 'activity': {'type': 'quiz', 'schemaVersion': 1, 'data': {}}}),
        throwsFormatException);
    expect(
        () => EmbeddedPythonState.parse(
            _state(data: {'code': 'x', 'runtimePreference': 'shell'})),
        throwsFormatException);
  });

  testWidgets(
      'renders the slide Activity with editor and Run, never runs on open, '
      'and writes code edits back for the PPTX', (tester) async {
    final dir = Directory.systemTemp.createTempSync('python-host-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final stateFile = File('${dir.path}${Platform.pathSeparator}slide.json')
      ..writeAsStringSync(jsonEncode(_state()));
    final app = await tester.runAsync(() => buildEmbeddedPythonHost(
        ['--python-state', stateFile.path]));
    expect(app, isNotNull);
    await tester.pumpWidget(app!);
    await tester.pump();

    expect(find.byType(SlideRenderer), findsOneWidget);
    expect(find.text('Executar'), findsWidgets);
    expect(find.text('Executar código Python?'), findsNothing,
        reason: 'opening the slide never asks to run code');
    final editor = find.byType(TextField).first;
    expect(tester.widget<TextField>(editor).controller!.text, 'print(6 * 7)');

    await tester.enterText(editor, 'print("editado no PowerPoint")');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();

    final results = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.contains('slide.json.python-result-') &&
            !f.path.endsWith('.tmp'))
        .toList();
    expect(results, hasLength(1));
    expect(jsonDecode(results.single.readAsStringSync()), {
      'slide': '257',
      'activityId': 'ppt-python-abc',
      'code': 'print("editado no PowerPoint")',
    });
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in const [Size(1045, 588), Size(1920, 1080)]) {
    testWidgets(
        'the slide canvas fills the window PowerPoint gives it: $size '
        '(edit pane and slide show)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('python-host-size-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final stateFile = File('${dir.path}${Platform.pathSeparator}slide.json')
        ..writeAsStringSync(jsonEncode(_state()));
      final app = await tester.runAsync(() => buildEmbeddedPythonHost(
          ['--python-state', stateFile.path]));
      await tester.pumpWidget(app!);
      await tester.pump();
      final rect = tester.getRect(find.byType(SlideRenderer));
      expect(rect.width, closeTo(size.width, 1));
      expect(rect.height, closeTo(size.width * 9 / 16, 1));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('without the flag it does not take over startup', (tester) async {
    expect(await buildEmbeddedPythonHost(const ['--other']), isNull);
  });
}
