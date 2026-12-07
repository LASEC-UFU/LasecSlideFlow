import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/platform/python_runtime.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_metadata_store.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/python_activity.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/python_runtime.dart';
import 'package:lasec_slide_flow/pptx_editor/widgets/slide_renderer.dart';

class FakeRuntime implements PythonRuntime {
  FakeRuntime({this.missing = const [], this.available = true});
  final List<String> missing;
  final bool available;
  final probes = <List<String>>[];
  final requests = <PythonExecutionRequest>[];
  int cancels = 0;
  int disposals = 0;
  Completer<PythonExecutionResult>? pending;

  @override
  String get id => 'local';

  @override
  Future<PythonRuntimeProbe> probe(List<String> dependencies) async {
    probes.add(dependencies);
    if (!available) {
      return const PythonRuntimeProbe.unavailable('Nenhum Python encontrado.');
    }
    return PythonRuntimeProbe(
      available: true,
      executable: r'C:\Python\python.exe',
      version: '3.12.5',
      dependencies: {
        for (final name in dependencies)
          name: missing.contains(name) ? null : '1.0'
      },
    );
  }

  @override
  Future<PythonExecutionResult> execute(PythonExecutionRequest request) {
    requests.add(request);
    final next = pending;
    if (next != null) return next.future;
    return Future.value(PythonExecutionResult(
        stdout: 'resultado\n', stderr: 'aviso\n'));
  }

  @override
  Future<void> cancel() async {
    cancels++;
    pending?.complete(PythonExecutionResult.failure(
        PythonExecutionStatus.cancelled, 'Execução cancelada.'));
    pending = null;
  }

  @override
  Future<void> dispose() async => disposals++;
}

/// Like Pyodide on Android: installs declared libraries only on request.
class FakeInstallerRuntime extends FakeRuntime
    implements PythonDependencyInstaller {
  FakeInstallerRuntime() : super(missing: ['numpy']);
  final installs = <List<String>>[];
  bool installed = false;

  @override
  String get id => 'pyodide';

  @override
  String get packageSource => 'repositório de teste';

  @override
  Future<PythonRuntimeProbe> probe(List<String> dependencies) async {
    probes.add(dependencies);
    return PythonRuntimeProbe(
      available: true,
      executable: 'Pyodide',
      version: '3.13',
      dependencies: {for (final n in dependencies) n: installed ? '2.2' : null},
    );
  }

  @override
  Future<PythonRuntimeProbe> installDependencies(
      List<String> dependencies) async {
    installs.add(dependencies);
    installed = true;
    return probe(dependencies);
  }
}

Widget _slide(PythonActivity activity) {
  final metadata = PresentationMetadataStore(
    presentationId: 'p',
    activities: [activity.toActivity(id: 'py', slideId: 'slide-1')],
  );
  return MaterialApp(
    home: Scaffold(
      body: SlideRenderer(
        presentation: PresentationData(
          slides: const [],
          slideWidthEmu: 1280,
          slideHeightEmu: 720,
          theme: OOXMLTheme.defaultTheme,
          lazecMetadata: {'metadataStore': metadata.toJson()},
        ),
        slide: const SlideData(index: 0, persistentId: 'slide-1', elements: []),
        onPythonActivityChanged: (_, __, ___) {},
      ),
    ),
  );
}

void main() {
  late FakeRuntime runtime;
  setUp(() {
    runtime = FakeRuntime();
    debugPythonRuntimeFactory = () => runtime;
  });
  tearDown(() => debugPythonRuntimeFactory = null);

  Future<void> open(WidgetTester tester, PythonActivity activity) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_slide(activity));
    await tester.pumpAndSettle();
  }

  final activity = PythonActivity(
    code: 'print(1)',
    dependencies: const ['numpy'],
    timeoutSeconds: 45,
  );

  testWidgets('opening and reopening a deck never touches the runtime',
      (tester) async {
    await open(tester, activity);
    expect(runtime.probes, isEmpty);
    expect(runtime.requests, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await open(tester, activity);
    expect(runtime.probes, isEmpty);
    expect(runtime.requests, isEmpty);
    expect(runtime.disposals, 1, reason: 'closing the slide disposes it');
  });

  testWidgets('every run needs confirmation and uses the activity policy',
      (tester) async {
    await open(tester, activity);

    await tester.tap(find.text('Executar'));
    await tester.pumpAndSettle();
    expect(runtime.probes, [
      ['numpy']
    ]);
    expect(find.text('Executar código Python?'), findsOneWidget);
    expect(find.textContaining('Tempo limite: 45 s'), findsOneWidget);
    expect(find.textContaining('numpy 1.0'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(runtime.requests, isEmpty, reason: 'declined: nothing runs');

    await tester.tap(find.text('Executar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Executar agora'));
    await tester.pumpAndSettle();
    expect(runtime.requests, hasLength(1));
    expect(runtime.requests.single.timeoutSeconds, 45);
    expect(runtime.requests.single.dependencies, ['numpy']);
    expect(find.textContaining('resultado'), findsOneWidget);
    expect(find.textContaining('--- stderr ---'), findsOneWidget);

    // Same code again: still asks.
    await tester.tap(find.text('Executar'));
    await tester.pumpAndSettle();
    expect(find.text('Executar código Python?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(runtime.requests, hasLength(1));
  });

  testWidgets('running execution can be cancelled', (tester) async {
    runtime.pending = Completer();
    await open(tester, activity);
    await tester.tap(find.text('Executar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Executar agora'));
    // The progress indicator animates while running; do not settle.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Executar código Python?'), findsNothing);
    expect(find.text('Cancelar'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(runtime.cancels, 1);
    expect(find.textContaining('Execução cancelada.'), findsOneWidget);
  });

  testWidgets('Pyodide preference is refused before probing', (tester) async {
    await open(tester,
        PythonActivity(code: 'print(1)', runtimePreference: 'pyodide'));
    await tester.tap(find.text('Executar'));
    await tester.pumpAndSettle();
    expect(runtime.probes, isEmpty);
    expect(find.textContaining('Pyodide'), findsOneWidget);
    expect(find.text('Executar código Python?'), findsNothing);
  });

  testWidgets('missing dependency is reported and nothing is installed',
      (tester) async {
    runtime = FakeRuntime(missing: const ['numpy']);
    await open(tester, activity);
    await tester.tap(find.text('Executar'));
    await tester.pumpAndSettle();
    expect(find.text('Executar código Python?'), findsNothing);
    expect(find.textContaining('Dependências ausentes'), findsOneWidget);
    expect(find.textContaining('não instala pacotes'), findsOneWidget);
    expect(runtime.requests, isEmpty);
  });

  testWidgets('absent interpreter is reported without a dialog',
      (tester) async {
    runtime = FakeRuntime(available: false);
    await open(tester, activity);
    await tester.tap(find.text('Executar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nenhum Python encontrado'), findsOneWidget);
    expect(find.text('SAÍDA (INDISPONÍVEL)'), findsOneWidget);
    expect(runtime.requests, isEmpty);
  });

  testWidgets('an installer runtime asks before installing libraries',
      (tester) async {
    final installer = FakeInstallerRuntime();
    runtime = installer;
    await open(tester, activity);
    await tester.tap(find.text('Executar'));
    await tester.pumpAndSettle();
    expect(find.text('Instalar bibliotecas Python?'), findsOneWidget);
    expect(find.textContaining('repositório de teste'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(installer.installs, isEmpty, reason: 'declined: nothing installed');
    expect(installer.requests, isEmpty);

    await tester.tap(find.text('Executar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Instalar bibliotecas'));
    await tester.pumpAndSettle();
    expect(installer.installs, [
      ['numpy']
    ]);
    // Installing is not consent to run: the run is still confirmed.
    expect(find.text('Executar código Python?'), findsOneWidget);
    expect(find.textContaining('Pyodide'), findsWidgets);
    expect(installer.requests, isEmpty);
    await tester.tap(find.text('Executar agora'));
    await tester.pumpAndSettle();
    expect(installer.requests, hasLength(1));
  });
}
