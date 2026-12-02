import '../presentation/domain/python_runtime.dart';
import 'browser_runtime.dart' as browser;

PythonRuntime createPythonRuntime() => _BrowserPyodideRuntime();

class _BrowserPyodideRuntime implements PythonRuntime {
  bool _ready = false;

  @override
  String get id => 'pyodide';

  @override
  Future<bool> initialize() async =>
      _ready = await browser.ensurePyodideReady();

  @override
  Future<PythonExecutionResult> execute(PythonExecutionRequest request) async {
    if (!_ready) {
      return PythonExecutionResult(error: 'Pyodide ainda não está pronto.');
    }
    final started = DateTime.now();
    final raw = await browser.runPythonCode(request.code);
    const marker = '__PLOT_DATA__\n';
    final splitAt = raw.indexOf(marker);
    final text = splitAt < 0 ? raw : raw.substring(0, splitAt).trim();
    final encodedPlots = splitAt < 0
        ? const <String>[]
        : raw
            .substring(splitAt + marker.length)
            .split('|||')
            .where((value) => value.trim().isNotEmpty)
            .toList();
    final outputs = <PythonMimeBundle>[];
    for (final encoded in encodedPlots) {
      try {
        outputs.add(PythonMimeBundle({
          'image/png':
              UriData.parse('data:image/png;base64,$encoded').contentAsBytes(),
        }));
      } catch (_) {
        // Ignore malformed legacy plot output and retain the textual result.
      }
    }
    final error = text.contains('[Exceção Python]') ||
            text.contains('Erro interno:') ||
            text.contains('Erro ao executar Python:')
        ? text
        : null;
    return PythonExecutionResult(
      stdout: text,
      outputs: outputs,
      error: error,
      duration: DateTime.now().difference(started),
    );
  }

  @override
  Future<void> dispose() async {
    _ready = false;
  }
}
