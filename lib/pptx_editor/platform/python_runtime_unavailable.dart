import '../presentation/domain/python_runtime.dart';

PythonRuntime createPythonRuntime() => UnavailablePythonRuntime();

/// Used where no interpreter can be started (Web build, macOS, Linux).
/// Python runs on Windows (installed interpreter) and Android (Pyodide).
class UnavailablePythonRuntime implements PythonRuntime {
  static const reason =
      'A execução Python está disponível no SlideFlow Desktop para Windows, '
      'com o Python instalado no computador, e no SlideFlow para Android.';

  @override
  String get id => 'unavailable';

  @override
  Future<PythonRuntimeProbe> probe(List<String> dependencies) async =>
      const PythonRuntimeProbe.unavailable(reason);

  @override
  Future<PythonExecutionResult> execute(PythonExecutionRequest request) async =>
      PythonExecutionResult.failure(PythonExecutionStatus.unavailable, reason);

  @override
  Future<void> cancel() async {}

  @override
  Future<void> dispose() async {}
}
