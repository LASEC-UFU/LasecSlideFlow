import 'dart:typed_data';

/// User-triggered execution request. Constructed by the execution UI after a
/// deliberate Run action; loading an activity must never construct one.
class PythonExecutionRequest {
  final String code;
  final int timeoutSeconds;

  PythonExecutionRequest.userRequested({
    required this.code,
    this.timeoutSeconds = 30,
  }) {
    if (timeoutSeconds < 1 || timeoutSeconds > 300) {
      throw ArgumentError.value(timeoutSeconds, 'timeoutSeconds');
    }
  }
}

class PythonMimeBundle {
  final Map<String, Object> values;

  PythonMimeBundle(Map<String, Object> values)
      : values = Map.unmodifiable(values);
}

class PythonExecutionResult {
  final String stdout;
  final String stderr;
  final List<PythonMimeBundle> outputs;
  final String? error;
  final Duration duration;

  PythonExecutionResult({
    this.stdout = '',
    this.stderr = '',
    Iterable<PythonMimeBundle> outputs = const [],
    this.error,
    this.duration = Duration.zero,
  }) : outputs = List.unmodifiable(outputs);

  List<Uint8List> get pngOutputs => [
        for (final output in outputs)
          if (output.values['image/png'] case final Uint8List bytes) bytes,
      ];
}

/// Host abstraction. Implementations must enforce time and resource limits
/// appropriate to their isolation boundary.
abstract interface class PythonRuntime {
  String get id;
  Future<bool> initialize();
  Future<PythonExecutionResult> execute(PythonExecutionRequest request);
  Future<void> dispose();
}
