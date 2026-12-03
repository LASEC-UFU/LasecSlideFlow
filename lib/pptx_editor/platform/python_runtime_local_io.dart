import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../presentation/domain/python_activity.dart';
import '../presentation/domain/python_result_protocol.dart';
import '../presentation/domain/python_runtime.dart';
import 'python_host_script.dart';
import 'windows_job_object.dart';

/// Runs deck Python with the interpreter installed on this Windows machine.
///
/// Isolation boundary: a separate process inside a Windows Job Object that
/// allows one process (no subprocesses), caps committed memory and CPU time,
/// and is killed as a whole on timeout, cancel or dispose. This is NOT a
/// sandbox: after the user confirms, the code runs with the user's file and
/// network permissions.
class LocalPythonRuntime implements PythonRuntime {
  LocalPythonRuntime({
    String? pythonExecutable,
    bool discover = true,
    List<String> extraSysPathForTesting = const [],
  })  : _explicitExecutable =
            pythonExecutable ?? Platform.environment['LAZEC_PYTHON'],
        _discover = discover,
        _extraSysPath = List.unmodifiable(extraSysPathForTesting);

  static const minimumVersion = (3, 9);

  final String? _explicitExecutable;
  final bool _discover;
  final List<String> _extraSysPath;

  String? _executable;
  _Session? _session;
  bool _disposed = false;

  @override
  String get id => 'local';

  @override
  Future<PythonRuntimeProbe> probe(List<String> dependencies) async {
    if (_disposed) return const PythonRuntimeProbe.unavailable('Runtime descartado.');
    if (!Platform.isWindows) {
      return const PythonRuntimeProbe.unavailable(
          'A execução Python local é suportada somente no Windows.');
    }
    final invalid = dependencies.where((name) =>
        name.length > 128 ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$').hasMatch(name));
    if (invalid.isNotEmpty ||
        dependencies.length > PythonActivity.maxDependencies) {
      return const PythonRuntimeProbe.unavailable(
          'Lista de dependências inválida.');
    }
    final candidates = await _candidates();
    if (candidates.isEmpty) {
      return const PythonRuntimeProbe.unavailable(
          'Nenhum Python encontrado. Instale o Python 3.9 ou superior '
          '(python.org) ou defina LAZEC_PYTHON com o caminho do python.exe.');
    }
    String? lastProblem;
    for (final candidate in candidates) {
      final probe = await _check(candidate, dependencies);
      if (probe == null) {
        lastProblem = 'O interpretador $candidate não respondeu à verificação.';
        continue;
      }
      if (probe.problem != null) {
        lastProblem = probe.problem;
        continue;
      }
      _executable = candidate;
      return probe;
    }
    return PythonRuntimeProbe.unavailable(
        lastProblem ?? 'Nenhum Python utilizável encontrado.');
  }

  Future<List<String>> _candidates() async {
    final result = <String>[];
    void add(String? path) {
      if (path == null || path.trim().isEmpty) return;
      final normalized = p.normalize(path.trim());
      // The Microsoft Store alias opens the Store instead of running Python.
      if (normalized.toLowerCase().contains(r'\microsoft\windowsapps\')) return;
      if (!File(normalized).existsSync()) return;
      if (!result.any((e) => e.toLowerCase() == normalized.toLowerCase())) {
        result.add(normalized);
      }
    }

    final explicit = _explicitExecutable;
    if (explicit != null && explicit.isNotEmpty) {
      add(explicit);
      return result; // An explicit choice is never silently replaced.
    }
    if (!_discover) return result;
    try {
      final launcher = await Process.run(
              'py', ['-3', '-E', '-c', 'import sys;print(sys.executable)'])
          .timeout(const Duration(seconds: 10));
      if (launcher.exitCode == 0) add('${launcher.stdout}'.trim());
    } catch (_) {}
    try {
      final where = await Process.run('where', ['python'])
          .timeout(const Duration(seconds: 10));
      if (where.exitCode == 0) {
        for (final line in const LineSplitter().convert('${where.stdout}')) {
          add(line);
        }
      }
    } catch (_) {}
    return result;
  }

  Future<PythonRuntimeProbe?> _check(
      String executable, List<String> dependencies) async {
    final directory = await Directory.systemTemp.createTemp('lazec-python-check-');
    try {
      final host = File(p.join(directory.path, 'lazec_host.py'));
      await host.writeAsString(pythonHostScript, flush: true);
      final resultPath = p.join(directory.path, 'check.json');
      final options = jsonEncode({
        'mode': 'check',
        'dependencies': dependencies,
        'extraSysPath': _extraSysPath,
      });
      final run = await Process.run(
        executable,
        ['-E', '-B', '-X', 'utf8', host.path, resultPath, '', options],
        workingDirectory: directory.path,
        environment: _environment(executable, directory.path),
        includeParentEnvironment: false,
      ).timeout(const Duration(seconds: 20));
      final file = File(resultPath);
      if (run.exitCode != 0 || !file.existsSync()) return null;
      final probe = PythonResultProtocol.decodeCheck(
          await file.readAsBytes(), dependencies);
      if (probe == null) return null;
      final parts = (probe.version ?? '').split('.').map(int.tryParse).toList();
      final major = parts.isNotEmpty ? parts[0] ?? 0 : 0;
      final minor = parts.length > 1 ? parts[1] ?? 0 : 0;
      if (major < minimumVersion.$1 ||
          (major == minimumVersion.$1 && minor < minimumVersion.$2)) {
        return PythonRuntimeProbe(
            available: false,
            executable: executable,
            version: probe.version,
            problem: 'Python ${probe.version} é antigo; use 3.9 ou superior.');
      }
      final json = jsonDecode(await file.readAsString()) as Map;
      final base = json['baseExecutable'];
      if (base is String &&
          p.normalize(base).toLowerCase() !=
              p.normalize(probe.executable!).toLowerCase()) {
        // Windows venv launchers start a second process, which the job
        // forbids. Point LAZEC_PYTHON at the base interpreter instead.
        return PythonRuntimeProbe(
            available: false,
            executable: executable,
            version: probe.version,
            problem: 'O Python em $executable é um ambiente virtual (venv), '
                'que não é suportado. Use o interpretador base: $base.');
      }
      return probe;
    } catch (_) {
      return null;
    } finally {
      await _deleteQuietly(directory);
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
    // Register first so cancel/dispose during probing is honoured.
    final session = _Session();
    _session = session;
    try {
      var executable = _executable;
      if (executable == null) {
        final probe = await this.probe(request.dependencies);
        if (!probe.available) {
          return PythonExecutionResult.failure(
              PythonExecutionStatus.unavailable, probe.problem ?? 'Sem Python.');
        }
        executable = _executable!;
      }
      if (session.cancelled) {
        return PythonExecutionResult.failure(
            PythonExecutionStatus.cancelled, 'Execução cancelada.');
      }
      return await _run(executable, request, session);
    } finally {
      _session = null;
      session.job?.close();
      await _deleteQuietly(session.directory);
    }
  }

  Future<PythonExecutionResult> _run(String executable,
      PythonExecutionRequest request, _Session session) async {
    final started = DateTime.now();
    Duration elapsed() => DateTime.now().difference(started);
    final limits = request.limits;

    final root = await Directory.systemTemp.createTemp('lazec-python-');
    session.directory = root;
    final work = await Directory(p.join(root.path, 'work')).create();
    final out = await Directory(p.join(root.path, 'out')).create();
    final host = File(p.join(root.path, 'lazec_host.py'));
    await host.writeAsString(pythonHostScript, flush: true);
    final code = File(p.join(work.path, 'main.py'));
    await code.writeAsString(request.code, flush: true);
    final resultPath = p.join(out.path, 'result.json');
    final options = jsonEncode({
      'mode': 'run',
      'maxStreamChars': limits.maxStreamChars,
      'maxImages': limits.maxImages,
      'maxImageBytes': limits.maxImageBytes,
      'extraSysPath': _extraSysPath,
    });

    final WindowsJobObject job;
    try {
      job = WindowsJobObject.create(
        memoryBytes: limits.memoryBytes,
        cpuTime: Duration(seconds: request.timeoutSeconds + 5),
      );
    } catch (error) {
      return PythonExecutionResult.failure(PythonExecutionStatus.unavailable,
          'Não foi possível criar o limite de recursos do Windows: $error');
    }
    session.job = job;

    final Process process;
    try {
      process = await Process.start(
        executable,
        ['-E', '-B', '-X', 'utf8', host.path, resultPath, code.path, options],
        workingDirectory: work.path,
        environment: _environment(executable, work.path),
        includeParentEnvironment: false,
      );
    } catch (error) {
      return PythonExecutionResult.failure(PythonExecutionStatus.unavailable,
          'Não foi possível iniciar o Python: $error');
    }
    // The helper blocks on stdin, so no deck code runs before this point.
    try {
      job.assign(process.pid);
    } catch (error) {
      process.kill();
      return PythonExecutionResult.failure(PythonExecutionStatus.unavailable,
          'Não foi possível isolar o processo Python: $error');
    }

    final rawStderr = _BoundedSink(64 * 1024);
    final rawStdout = _BoundedSink(64 * 1024);
    final drains = [
      process.stdout.listen(rawStdout.add).asFuture<void>(),
      process.stderr.listen(rawStderr.add).asFuture<void>(),
    ];
    if (session.cancelled) {
      job.terminate();
    } else {
      process.stdin.writeln('go');
    }
    unawaited(process.stdin.close().catchError((_) {}));

    final timeout = Timer(Duration(seconds: request.timeoutSeconds), () {
      session.timedOut = true;
      job.terminate();
    });
    session.onCancel = () => job.terminate();
    final exitCode = await process.exitCode;
    timeout.cancel();
    await Future.wait(drains).timeout(const Duration(seconds: 2),
        onTimeout: () => const []);

    if (session.cancelled) {
      return PythonExecutionResult.failure(
          PythonExecutionStatus.cancelled, 'Execução cancelada.',
          duration: elapsed());
    }
    if (session.timedOut) {
      return PythonExecutionResult.failure(PythonExecutionStatus.timedOut,
          'Tempo limite de ${request.timeoutSeconds} s excedido; o processo foi encerrado.',
          duration: elapsed());
    }
    final result = File(resultPath);
    if (result.existsSync()) {
      final size = await result.length();
      if (size > PythonResultProtocol.maxResultBytes(limits)) {
        return PythonExecutionResult.failure(PythonExecutionStatus.invalidOutput,
            'O runtime Python devolveu um resultado grande demais.',
            duration: elapsed());
      }
      return PythonResultProtocol.decodeRun(await result.readAsBytes(), limits,
          duration: elapsed());
    }
    final peak = job.peakMemoryBytes;
    final nearMemoryLimit = peak != null && peak >= limits.memoryBytes * 0.9;
    return PythonExecutionResult.failure(
      PythonExecutionStatus.crashed,
      nearMemoryLimit
          ? 'O Python foi encerrado ao atingir o limite de memória '
              '(${limits.memoryBytes ~/ (1024 * 1024)} MiB).'
          : 'O Python terminou sem resultado (código $exitCode).',
      stderr: rawStderr.text,
      stdout: rawStdout.text,
      duration: elapsed(),
    );
  }

  Map<String, String> _environment(String executable, String workDirectory) {
    final systemRoot = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final pythonHome = p.dirname(executable);
    return {
      'SystemRoot': systemRoot,
      'windir': systemRoot,
      'PATH': [
        pythonHome,
        p.join(pythonHome, 'DLLs'),
        p.join(systemRoot, 'System32'),
      ].join(';'),
      'TEMP': workDirectory,
      'TMP': workDirectory,
      // pip --user installs stay visible (user site-packages lives here).
      if (Platform.environment['APPDATA'] case final appData?)
        'APPDATA': appData,
      if (Platform.environment['USERPROFILE'] case final profile?)
        'USERPROFILE': profile,
      'PYTHONIOENCODING': 'utf-8',
      'PYTHONUTF8': '1',
      'MPLBACKEND': 'Agg',
      'MPLCONFIGDIR': p.join(workDirectory, '.matplotlib'),
    };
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

  static Future<void> _deleteQuietly(Directory? directory) async {
    if (directory == null) return;
    for (var attempt = 0; attempt < 5; attempt++) {
      try {
        if (directory.existsSync()) await directory.delete(recursive: true);
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  }
}

class _Session {
  Directory? directory;
  WindowsJobObject? job;
  bool cancelled = false;
  bool timedOut = false;
  void Function()? onCancel;
}

class _BoundedSink {
  _BoundedSink(this.limit);
  final int limit;
  final _bytes = BytesBuilder(copy: false);

  void add(List<int> data) {
    final room = limit - _bytes.length;
    if (room > 0) _bytes.add(data.length <= room ? data : data.sublist(0, room));
  }

  String get text => utf8.decode(_bytes.toBytes(), allowMalformed: true);
}
