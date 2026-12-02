import '../presentation/domain/python_runtime.dart';

PythonRuntime createPythonRuntime() => _UnavailablePythonRuntime();

class _UnavailablePythonRuntime implements PythonRuntime {
  @override
  String get id => 'unavailable';

  @override
  Future<bool> initialize() async => false;

  @override
  Future<PythonExecutionResult> execute(PythonExecutionRequest request) async =>
      PythonExecutionResult(error: 'Nenhum runtime Python está disponível.');

  @override
  Future<void> dispose() async {}
}
