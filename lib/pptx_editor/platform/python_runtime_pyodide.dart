import 'dart:async';
import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../presentation/domain/python_activity.dart';
import '../presentation/domain/python_result_protocol.dart';
import '../presentation/domain/python_runtime.dart';
import 'python_host_script.dart';

/// Runs deck Python on Android with Pyodide (CPython compiled to
/// WebAssembly) inside a WebView that has no user interface.
///
/// Isolation boundary: the code runs in a Web Worker of a page that is not
/// shown. It cannot read the tablet's files or call the app; it can reach
/// the network. Every execution starts a new worker, terminated on timeout,
/// cancel or dispose, and the WebView is destroyed afterwards.
///
/// Nothing is downloaded when a deck is opened or probed. Pyodide itself is
/// fetched from the CDN on the first confirmed run, and declared libraries
/// only after the user presses "Instalar bibliotecas".
class PyodidePythonRuntime implements PythonRuntime, PythonDependencyInstaller {
  PyodidePythonRuntime({this.loadTimeout = const Duration(minutes: 3)});

  static const pyodideVersion = '0.29.5';
  static const pythonVersion = '3.13';
  static const indexUrl =
      'https://cdn.jsdelivr.net/pyodide/v$pyodideVersion/full/';
  static const _installedKey = 'python.pyodide.$pyodideVersion.packages';

  /// Covers downloading Pyodide and the libraries; the activity's own
  /// timeout starts only when the code starts.
  final Duration loadTimeout;

  _Session? _session;
  bool _disposed = false;

  @override
  String get id => 'pyodide';

  @override
  String get packageSource =>
      'repositório do Pyodide $pyodideVersion (cdn.jsdelivr.net) e PyPI '
      '(pypi.org), para pacotes só em Python';

  static String get description =>
      'Pyodide $pyodideVersion (Python $pythonVersion) no WebView';

  @override
  Future<PythonRuntimeProbe> probe(List<String> dependencies) async {
    if (_disposed) {
      return const PythonRuntimeProbe.unavailable('Runtime descartado.');
    }
    if (!_validDependencies(dependencies)) {
      return const PythonRuntimeProbe.unavailable(
          'Lista de dependências inválida.');
    }
    final installed = await _installed();
    return PythonRuntimeProbe(
      available: true,
      executable: description,
      version: pythonVersion,
      dependencies: {
        for (final name in dependencies) name: installed[_key(name)],
      },
    );
  }

  @override
  Future<PythonRuntimeProbe> installDependencies(
      List<String> dependencies) async {
    if (!_validDependencies(dependencies)) {
      return const PythonRuntimeProbe.unavailable(
          'Lista de dependências inválida.');
    }
    if (_session != null) {
      return const PythonRuntimeProbe.unavailable(
          'Já existe uma execução em andamento.');
    }
    final session = _Session();
    _session = session;
    try {
      final reply = await _runInWorker(session, {
        'kind': 'check',
        'host': pythonHostScript,
        'dependencies': dependencies,
        'options': jsonEncode({'mode': 'check', 'dependencies': dependencies}),
      }, codeTimeout: loadTimeout);
      if (reply.timedOut) {
        return PythonRuntimeProbe.unavailable(
            'A instalação não terminou em ${loadTimeout.inSeconds} s. '
            'Verifique a conexão e tente de novo.');
      }
      if (reply.problem != null) {
        return PythonRuntimeProbe.unavailable(reply.problem!);
      }
      final probe = PythonResultProtocol.decodeCheck(
          utf8.encode(reply.result ?? ''), dependencies);
      if (probe == null) {
        return const PythonRuntimeProbe.unavailable(
            'O Pyodide devolveu uma verificação inválida.');
      }
      final installed = await _installed();
      for (final entry in probe.dependencies.entries) {
        if (entry.value != null) installed[_key(entry.key)] = entry.value!;
      }
      await (await SharedPreferences.getInstance())
          .setString(_installedKey, jsonEncode(installed));
      return PythonRuntimeProbe(
        available: true,
        executable: description,
        version: probe.version,
        dependencies: probe.dependencies,
      );
    } finally {
      _session = null;
    }
  }

  @override
  Future<PythonExecutionResult> execute(PythonExecutionRequest request) async {
    if (_disposed) {
      return PythonExecutionResult.failure(
          PythonExecutionStatus.unavailable, 'Runtime descartado.');
    }
    if (_session != null) {
      return PythonExecutionResult.failure(PythonExecutionStatus.rejected,
          'Já existe uma execução em andamento.');
    }
    final session = _Session();
    _session = session;
    final started = DateTime.now();
    Duration elapsed() => DateTime.now().difference(started);
    try {
      final limits = request.limits;
      final reply = await _runInWorker(session, {
        'kind': 'run',
        'host': pythonHostScript,
        'code': request.code,
        'dependencies': request.dependencies,
        'options': jsonEncode({
          'mode': 'run',
          'maxStreamChars': limits.maxStreamChars,
          'maxImages': limits.maxImages,
          'maxImageBytes': limits.maxImageBytes,
        }),
      }, codeTimeout: Duration(seconds: request.timeoutSeconds));
      if (session.cancelled) {
        return PythonExecutionResult.failure(
            PythonExecutionStatus.cancelled, 'Execução cancelada.',
            duration: elapsed());
      }
      if (reply.timedOut) {
        return PythonExecutionResult.failure(
            PythonExecutionStatus.timedOut,
            reply.codeStarted
                ? 'Tempo limite de ${request.timeoutSeconds} s excedido; a '
                    'execução foi encerrada.'
                : 'O Pyodide ou as bibliotecas não carregaram em '
                    '${loadTimeout.inSeconds} s. Verifique a conexão.',
            duration: elapsed());
      }
      if (reply.problem != null) {
        return PythonExecutionResult.failure(
            reply.codeStarted
                ? PythonExecutionStatus.crashed
                : PythonExecutionStatus.unavailable,
            reply.problem!,
            duration: elapsed());
      }
      final bytes = utf8.encode(reply.result ?? '');
      if (bytes.length > PythonResultProtocol.maxResultBytes(limits)) {
        return PythonExecutionResult.failure(PythonExecutionStatus.invalidOutput,
            'O runtime Python devolveu um resultado grande demais.',
            duration: elapsed());
      }
      return PythonResultProtocol.decodeRun(bytes, limits,
          duration: elapsed());
    } finally {
      _session = null;
    }
  }

  /// Starts a hidden page, runs [message] in a fresh worker and destroys
  /// the page. [codeTimeout] starts when the worker reports that Pyodide and
  /// the libraries are loaded; loading has [loadTimeout].
  Future<_Reply> _runInWorker(_Session session, Map<String, Object?> message,
      {required Duration codeTimeout}) async {
    final pageReady = Completer<void>();
    final reply = _Reply();
    Timer? timer;
    void stop() {
      final controller = session.controller;
      if (controller == null) return;
      unawaited(controller
          .evaluateJavascript(source: 'window.lazecStop && window.lazecStop();')
          .catchError((Object _) => null));
    }

    final webView = HeadlessInAppWebView(
      initialData: InAppWebViewInitialData(
        data: _page,
        baseUrl: WebUri('https://slideflow-python.invalid/'),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        allowFileAccess: false,
        allowContentAccess: false,
        cacheEnabled: true,
        mediaPlaybackRequiresUserGesture: true,
      ),
      onWebViewCreated: (controller) {
        session.controller = controller;
        controller.addJavaScriptHandler(
          handlerName: 'lazecCodeStarted',
          callback: (_) {
            reply.codeStarted = true;
            timer?.cancel();
            timer = Timer(codeTimeout, () {
              reply.timedOut = true;
              stop();
            });
            return null;
          },
        );
      },
      onLoadStop: (_, __) {
        if (!pageReady.isCompleted) pageReady.complete();
      },
      onReceivedError: (_, request, error) {
        if (request.isForMainFrame == true && !pageReady.isCompleted) {
          pageReady.completeError(StateError(error.description));
        }
      },
    );
    session.webView = webView;
    session.onCancel = stop;
    try {
      await webView.run();
      await pageReady.future.timeout(const Duration(seconds: 30));
      // Loading (download) has its own limit until the code starts.
      timer = Timer(loadTimeout, () {
        if (reply.codeStarted) return;
        reply.timedOut = true;
        stop();
      });
      if (session.cancelled) return reply..problem = 'Execução cancelada.';
      final result = await session.controller!.callAsyncJavaScript(
        functionBody: 'return await window.lazecRun(message);',
        arguments: {'message': message},
      );
      final value = result?.value;
      if (result?.error != null) {
        reply.problem = 'Falha no WebView: ${result!.error}';
      } else if (value is Map && value['ok'] == true && value['result'] is String) {
        reply.result = value['result'] as String;
      } else if (value is Map && value['stopped'] == true) {
        reply.problem ??= 'Execução interrompida.';
      } else if (value is Map && value['error'] is String) {
        reply.problem = _friendly(value['error'] as String);
      } else {
        reply.problem = 'O Pyodide terminou sem resultado.';
      }
      return reply;
    } catch (error) {
      return reply..problem = 'Não foi possível iniciar o Pyodide: $error';
    } finally {
      timer?.cancel();
      session.controller = null;
      session.webView = null;
      await webView.dispose();
    }
  }

  static String _friendly(String error) {
    if (error.contains('Failed to fetch') ||
        error.contains('NetworkError') ||
        error.contains('importScripts')) {
      return 'Não foi possível baixar o Pyodide ou as bibliotecas. Conecte o '
          'tablet à internet e tente de novo.\n\n$error';
    }
    if (error.contains("Can't find a pure Python 3 wheel") ||
        error.contains('ValueError: Can\'t find')) {
      return 'Uma das bibliotecas não existe para o Pyodide (só pacotes do '
          'repositório do Pyodide ou escritos só em Python).\n\n$error';
    }
    return error;
  }

  static bool _validDependencies(List<String> dependencies) =>
      dependencies.length <= PythonActivity.maxDependencies &&
      dependencies.every((name) =>
          name.length <= 128 &&
          RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$').hasMatch(name));

  static String _key(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[-_.]+'), '-');

  Future<Map<String, String>> _installed() async {
    try {
      final raw =
          (await SharedPreferences.getInstance()).getString(_installedKey);
      final decoded = raw == null ? null : jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> cancel() async {
    final session = _session;
    if (session == null) return;
    session.cancelled = true;
    session.onCancel?.call();
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await cancel();
  }
}

class _Session {
  HeadlessInAppWebView? webView;
  InAppWebViewController? controller;
  bool cancelled = false;
  void Function()? onCancel;
}

class _Reply {
  String? result;
  String? problem;
  bool codeStarted = false;
  bool timedOut = false;
}

/// The hidden page. It accepts one message from Dart, runs it in a new
/// worker and returns the worker's single reply. The worker has no access to
/// `window.flutter_inappwebview`, so deck code cannot call the app.
const _page = '''
<!DOCTYPE html>
<html><head><meta charset="utf-8"></head><body><script>
const INDEX = "${PyodidePythonRuntime.indexUrl}";
const WORKER = "const INDEX = " + JSON.stringify(INDEX) + ";" + `
importScripts(INDEX + "pyodide.js");
self.onmessage = async (event) => {
  const m = event.data;
  try {
    const py = await loadPyodide({ indexURL: INDEX });
    if (m.dependencies.length) {
      await py.loadPackage("micropip");
      await py.pyimport("micropip").install(py.toPy(m.dependencies));
    }
    py.FS.mkdirTree("/lazec/work");
    py.FS.mkdirTree("/lazec/out");
    py.FS.writeFile("/lazec/lazec_host.py", m.host);
    if (m.kind === "run") py.FS.writeFile("/lazec/work/main.py", m.code);
    py.globals.set("LAZEC_OPTIONS", m.options);
    py.globals.set("LAZEC_CODE", m.kind === "run" ? "/lazec/work/main.py" : "");
    self.postMessage({ started: true });
    py.runPython([
      "import io, os, runpy, sys",
      "os.chdir('/lazec/work')",
      "os.environ['MPLBACKEND'] = 'Agg'",
      "sys.stdin = io.StringIO('go' + chr(10))",
      "sys.argv = ['/lazec/lazec_host.py', '/lazec/out/result.json', LAZEC_CODE, LAZEC_OPTIONS]",
      "runpy.run_path('/lazec/lazec_host.py', run_name='__main__')",
    ].join("\\\\n"));
    const result = py.FS.readFile("/lazec/out/result.json", { encoding: "utf8" });
    self.postMessage({ ok: true, result });
  } catch (error) {
    self.postMessage({ error: String(error && error.message || error) });
  }
};
`;
let stopCurrent = null;
window.lazecStop = () => { if (stopCurrent) stopCurrent(); };
window.lazecRun = (message) => new Promise((resolve) => {
  const url = URL.createObjectURL(new Blob([WORKER], { type: "text/javascript" }));
  const worker = new Worker(url);
  let done = false;
  const finish = (value) => {
    if (done) return;
    done = true;
    stopCurrent = null;
    worker.terminate();
    URL.revokeObjectURL(url);
    resolve(value);
  };
  stopCurrent = () => finish({ stopped: true });
  worker.onmessage = (event) => {
    const data = event.data || {};
    if (data.started === true) {
      window.flutter_inappwebview.callHandler("lazecCodeStarted");
      return;
    }
    if (data.ok === true && typeof data.result === "string") {
      finish({ ok: true, result: data.result });
    } else {
      finish({ error: typeof data.error === "string" ? data.error : "Resposta inválida do worker." });
    }
  };
  worker.onerror = (event) => finish({ error: String(event.message || "Falha no worker.") });
  worker.postMessage(message);
});
</script></body></html>
''';
