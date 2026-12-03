// Real execution against the Python installed on this Windows machine.
// Skipped when no interpreter is found. Optional: LAZEC_TEST_PY_SITE points
// to a `pip install --target` folder with matplotlib for the PNG test.
@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/platform/python_runtime_local_io.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/python_runtime.dart';

Future<void> main() async {
  late LocalPythonRuntime runtime;
  final probing = LocalPythonRuntime();
  final PythonRuntimeProbe probe = await probing.probe(const []);
  await probing.dispose();

  setUp(() => runtime = LocalPythonRuntime());
  tearDown(() => runtime.dispose());

  String? skip() => probe.available
      ? null
      : 'Python not available: ${probe.problem}';

  Future<PythonExecutionResult> run(String code,
          {int timeout = 20,
          PythonRuntimeLimits limits = const PythonRuntimeLimits()}) =>
      runtime.execute(PythonExecutionRequest.userRequested(
          code: code, timeoutSeconds: timeout, limits: limits));

  test('probe locates a real interpreter and reports dependencies', () async {
    final result = await runtime.probe(const ['pip', 'lazec-nonexistent-pkg']);
    expect(result.available, isTrue, reason: result.problem);
    expect(result.executable!.toLowerCase(), isNot(contains('windowsapps')));
    expect(result.dependencies['pip'], isNotNull);
    expect(result.missingDependencies, ['lazec-nonexistent-pkg']);
    expect(result.canRun, isFalse);
  }, skip: skip());

  test('stdout, stderr and unicode are returned separately', () async {
    final result = await run(
        'import sys\nprint("Olá ✓", 6 * 7)\nprint("aviso", file=sys.stderr)');
    expect(result.status, PythonExecutionStatus.completed, reason: result.error);
    expect(result.stdout, 'Olá ✓ 42\n');
    expect(result.stderr, 'aviso\n');
  }, skip: skip());

  test('exceptions return a traceback of the deck code only', () async {
    final result = await run('x = 1\ny = x / 0\n');
    expect(result.status, PythonExecutionStatus.failed);
    expect(result.error, contains('ZeroDivisionError'));
    expect(result.error, contains('main.py", line 2'));
    expect(result.error, isNot(contains('lazec_host.py')));
  }, skip: skip());

  test('infinite loop is killed at the timeout', () async {
    final watch = Stopwatch()..start();
    final result = await run('while True:\n    pass\n', timeout: 2);
    expect(result.status, PythonExecutionStatus.timedOut);
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
  }, skip: skip());

  test('cancel stops a running loop', () async {
    final running = run('import time\nwhile True:\n    time.sleep(0.01)\n');
    await Future<void>.delayed(const Duration(seconds: 1));
    await runtime.cancel();
    final result = await running.timeout(const Duration(seconds: 10));
    expect(result.status, PythonExecutionStatus.cancelled);
  }, skip: skip());

  test('dispose during execution kills the process and cleans up', () async {
    final before = Directory.systemTemp
        .listSync()
        .where((e) => e.path.contains('lazec-python-'))
        .length;
    final running = run('while True:\n    pass\n', timeout: 60);
    await Future<void>.delayed(const Duration(seconds: 1));
    await runtime.dispose();
    final result = await running.timeout(const Duration(seconds: 10));
    expect(result.status, PythonExecutionStatus.cancelled);
    final after = Directory.systemTemp
        .listSync()
        .where((e) => e.path.contains('lazec-python-'))
        .length;
    expect(after, lessThanOrEqualTo(before));
  }, skip: skip());

  test('child processes are refused by the job object', () async {
    final result = await run(
        'import subprocess\nsubprocess.run(["cmd", "/c", "echo oi"])\n');
    expect(result.status, PythonExecutionStatus.failed);
    expect(result.error, anyOf(contains('WinError'), contains('OSError')));
  }, skip: skip());

  test('memory above the job limit fails inside Python', () async {
    final result = await run('data = bytearray(1024 * 1024 * 1024)\n',
        limits: const PythonRuntimeLimits(memoryBytes: 256 * 1024 * 1024));
    expect(result.status,
        anyOf(PythonExecutionStatus.failed, PythonExecutionStatus.crashed));
    if (result.status == PythonExecutionStatus.failed) {
      expect(result.error, contains('MemoryError'));
    }
  }, skip: skip());

  test('large output is truncated at the stream limit', () async {
    final result = await run('print("a" * 1000000)',
        limits: const PythonRuntimeLimits(maxStreamChars: 1000));
    expect(result.status, PythonExecutionStatus.completed);
    expect(result.stdout.length, 1000);
    expect(result.stdoutTruncated, isTrue);
  }, skip: skip());

  test('raw writes to fd 1 do not corrupt the result protocol', () async {
    final result =
        await run('import os\nos.write(1, b"{not json}")\nprint("ok")');
    expect(result.status, PythonExecutionStatus.completed);
    expect(result.stdout, 'ok\n');
  }, skip: skip());

  test('a forged result file is reported as invalid output', () async {
    final result = await run('import os\n'
        'open(os.path.join("..", "out", "result.json"), "w").write("[1,2]")\n'
        'os._exit(0)\n');
    expect(result.status, PythonExecutionStatus.invalidOutput);
  }, skip: skip());

  test('exit without result is reported as a crash', () async {
    final result = await run('import os\nos._exit(3)\n');
    expect(result.status, PythonExecutionStatus.crashed);
    expect(result.error, contains('3'));
  }, skip: skip());

  test('missing interpreter is reported as unavailable', () async {
    final missing = LocalPythonRuntime(
        pythonExecutable: r'C:\nao-existe\python.exe', discover: false);
    final result = await missing.probe(const []);
    expect(result.available, isFalse);
    expect(result.problem, contains('Nenhum Python'));
    final execution = await missing.execute(
        PythonExecutionRequest.userRequested(code: 'print(1)'));
    expect(execution.status, PythonExecutionStatus.unavailable);
  });

  final site = Platform.environment['LAZEC_TEST_PY_SITE'];
  test('matplotlib figures are returned as PNG', () async {
    final withSite = LocalPythonRuntime(extraSysPathForTesting: [site!]);
    addTearDown(withSite.dispose);
    final result = await withSite.execute(PythonExecutionRequest.userRequested(
        timeoutSeconds: 120,
        code: 'import matplotlib.pyplot as plt\n'
            'plt.plot([1, 2, 3], [1, 4, 9])\nplt.show()\nprint("plot")'));
    expect(result.status, PythonExecutionStatus.completed, reason: result.error);
    expect(result.stdout, 'plot\n');
    expect(result.pngOutputs, hasLength(1));
    expect(result.pngOutputs.single.sublist(1, 4), 'PNG'.codeUnits);
  },
      skip: skip() ??
          (site == null ? 'LAZEC_TEST_PY_SITE not set (matplotlib).' : null));
}
