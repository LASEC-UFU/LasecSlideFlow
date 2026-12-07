import 'dart:typed_data';

import 'python_activity.dart';

/// Resource limits the host enforces at its isolation boundary.
class PythonRuntimeLimits {
  /// Committed memory for the whole process tree.
  final int memoryBytes;

  /// Characters kept from each of stdout and stderr.
  final int maxStreamChars;
  final int maxImages;
  final int maxImageBytes;

  const PythonRuntimeLimits({
    this.memoryBytes = 1024 * 1024 * 1024,
    this.maxStreamChars = 256 * 1024,
    this.maxImages = 8,
    this.maxImageBytes = 4 * 1024 * 1024,
  });
}

/// User-triggered execution request. Constructed by the execution UI after a
/// deliberate Run action and an explicit confirmation; loading an activity
/// must never construct one.
class PythonExecutionRequest {
  final String code;
  final int timeoutSeconds;
  final List<String> dependencies;
  final PythonRuntimeLimits limits;

  PythonExecutionRequest.userRequested({
    required this.code,
    this.timeoutSeconds = 30,
    Iterable<String> dependencies = const [],
    this.limits = const PythonRuntimeLimits(),
  }) : dependencies = List.unmodifiable(dependencies) {
    if (timeoutSeconds < 1 || timeoutSeconds > 300) {
      throw ArgumentError.value(timeoutSeconds, 'timeoutSeconds');
    }
  }
}

/// Outcome category, so the UI never has to guess from text.
enum PythonExecutionStatus {
  /// Code finished without an uncaught exception.
  completed,

  /// Code raised an exception (traceback in [PythonExecutionResult.error]).
  failed,
  timedOut,
  cancelled,

  /// No runtime/interpreter is available on this host.
  unavailable,

  /// The request was refused before running (policy, missing dependency).
  rejected,

  /// The runtime produced output that violates the result protocol.
  invalidOutput,

  /// The interpreter ended abnormally (crash, resource limit).
  crashed,
}

class PythonMimeBundle {
  final Map<String, Object> values;

  PythonMimeBundle(Map<String, Object> values)
      : values = Map.unmodifiable(values);
}

class PythonExecutionResult {
  final PythonExecutionStatus status;
  final String stdout;
  final String stderr;
  final bool stdoutTruncated;
  final bool stderrTruncated;
  final List<PythonMimeBundle> outputs;
  final String? error;
  final Duration duration;

  PythonExecutionResult({
    this.status = PythonExecutionStatus.completed,
    this.stdout = '',
    this.stderr = '',
    this.stdoutTruncated = false,
    this.stderrTruncated = false,
    Iterable<PythonMimeBundle> outputs = const [],
    this.error,
    this.duration = Duration.zero,
  }) : outputs = List.unmodifiable(outputs);

  factory PythonExecutionResult.failure(
    PythonExecutionStatus status,
    String message, {
    String stdout = '',
    String stderr = '',
    Duration duration = Duration.zero,
  }) =>
      PythonExecutionResult(
        status: status,
        error: message,
        stdout: stdout,
        stderr: stderr,
        duration: duration,
      );

  bool get succeeded => status == PythonExecutionStatus.completed;

  List<Uint8List> get pngOutputs => [
        for (final output in outputs)
          if (output.values['image/png'] case final Uint8List bytes) bytes,
      ];
}

/// What the host found before asking for consent. Probing runs only the
/// host's own helper, never deck code, and installs nothing.
class PythonRuntimeProbe {
  final bool available;
  final String? executable;
  final String? version;

  /// Declared dependency -> installed version, or null when missing.
  final Map<String, String?> dependencies;
  final String? problem;

  const PythonRuntimeProbe({
    required this.available,
    this.executable,
    this.version,
    this.dependencies = const {},
    this.problem,
  });

  const PythonRuntimeProbe.unavailable(String this.problem)
      : available = false,
        executable = null,
        version = null,
        dependencies = const {};

  List<String> get missingDependencies => [
        for (final entry in dependencies.entries)
          if (entry.value == null) entry.key,
      ];

  bool get canRun => available && missingDependencies.isEmpty;
}

/// Host abstraction. Implementations must enforce time and resource limits
/// at their isolation boundary, and [cancel]/[dispose] must stop every
/// process or worker they started.
abstract interface class PythonRuntime {
  String get id;

  /// Locates the interpreter and checks declared dependencies. Called only
  /// after the user pressed Run, before the confirmation dialog.
  Future<PythonRuntimeProbe> probe(List<String> dependencies);

  Future<PythonExecutionResult> execute(PythonExecutionRequest request);

  /// Stops the running execution, if any.
  Future<void> cancel();

  Future<void> dispose();
}

/// A runtime that installs declared dependencies, only when the user asks.
/// Probing and opening a deck never install anything.
abstract interface class PythonDependencyInstaller {
  /// Where packages are downloaded from, shown before the user agrees.
  String get packageSource;

  /// Downloads and installs [dependencies], then probes again.
  Future<PythonRuntimeProbe> installDependencies(List<String> dependencies);
}

/// Maps an activity's declared preference to what this build supports.
class PythonExecutionPolicy {
  const PythonExecutionPolicy._();

  /// Returns a refusal message, or null when [activity] may run on a host
  /// whose runtime id is [runtimeId].
  static String? refusalFor(PythonActivity activity, {required String runtimeId}) {
    switch (activity.runtimePreference) {
      case 'pyodide':
        if (runtimeId == 'pyodide') return null;
        return 'Esta atividade pede o runtime Pyodide, que só é usado no '
            'SlideFlow para Android. Altere a preferência para "auto" ou '
            '"local" para usar o Python instalado no computador.';
      case 'auto':
        if (runtimeId == 'local' || runtimeId == 'pyodide') return null;
        return 'Python não está disponível neste ambiente. A execução é '
            'suportada no SlideFlow Desktop para Windows e no SlideFlow para '
            'Android.';
      case 'local':
        if (runtimeId == 'local') return null;
        if (runtimeId == 'pyodide') {
          return 'Esta atividade exige o Python instalado no computador '
              '(preferência "local") e não roda no Pyodide do Android. '
              'Altere a preferência para "auto" se o código funcionar no '
              'Pyodide.';
        }
        return 'Python local não está disponível neste ambiente. A execução '
            'é suportada somente no SlideFlow Desktop para Windows.';
      default:
        return 'Preferência de runtime desconhecida: '
            '${activity.runtimePreference}.';
    }
  }
}
