import 'dart:convert';
import 'dart:typed_data';

import 'python_runtime.dart';

/// Strict decoder for the JSON written by the local Python helper. Anything
/// outside the schema or the limits is reported as invalid output instead of
/// being shown to the user.
class PythonResultProtocol {
  const PythonResultProtocol._();

  static const protocol = 'lazec-python';
  static const version = 1;

  /// Upper bound on the raw result file read from disk.
  static int maxResultBytes(PythonRuntimeLimits limits) =>
      4 * limits.maxStreamChars * 2 +
      (limits.maxImages * limits.maxImageBytes * 4 ~/ 3) +
      64 * 1024;

  static final _pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];

  static PythonExecutionResult decodeRun(
    List<int> bytes,
    PythonRuntimeLimits limits, {
    Duration duration = Duration.zero,
  }) {
    PythonExecutionResult invalid(String why) => PythonExecutionResult.failure(
        PythonExecutionStatus.invalidOutput,
        'O runtime Python devolveu um resultado inválido ($why).',
        duration: duration);

    if (bytes.length > maxResultBytes(limits)) {
      return invalid('resultado grande demais');
    }
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      return invalid('JSON ilegível');
    }
    if (json is! Map ||
        json['protocol'] != protocol ||
        json['version'] != version ||
        json['kind'] != 'run') {
      return invalid('protocolo desconhecido');
    }
    final status = json['status'];
    final error = json['error'];
    final stdout = json['stdout'];
    final stderr = json['stderr'];
    final stdoutTruncated = json['stdoutTruncated'];
    final stderrTruncated = json['stderrTruncated'];
    final images = json['images'];
    if ((status != 'completed' && status != 'failed') ||
        (error != null && error is! String) ||
        stdout is! String ||
        stderr is! String ||
        stdoutTruncated is! bool ||
        stderrTruncated is! bool ||
        images is! List) {
      return invalid('campos ausentes ou de tipo errado');
    }
    if (stdout.length > limits.maxStreamChars ||
        stderr.length > limits.maxStreamChars ||
        (error is String && error.length > 32 * 1024)) {
      return invalid('texto acima do limite');
    }
    if (images.length > limits.maxImages) {
      return invalid('imagens acima do limite');
    }
    final outputs = <PythonMimeBundle>[];
    for (final image in images) {
      if (image is! String) return invalid('imagem não textual');
      final Uint8List png;
      try {
        png = base64Decode(image);
      } catch (_) {
        return invalid('imagem não é Base64');
      }
      if (png.length > limits.maxImageBytes ||
          png.length < _pngSignature.length ||
          !_matchesSignature(png)) {
        return invalid('imagem não é PNG válido');
      }
      outputs.add(PythonMimeBundle({'image/png': png}));
    }
    final failed = status == 'failed';
    if (failed && (error is! String || error.isEmpty)) {
      return invalid('falha sem mensagem');
    }
    return PythonExecutionResult(
      status:
          failed ? PythonExecutionStatus.failed : PythonExecutionStatus.completed,
      stdout: stdout,
      stderr: stderr,
      stdoutTruncated: stdoutTruncated,
      stderrTruncated: stderrTruncated,
      outputs: outputs,
      error: failed ? error as String : null,
      duration: duration,
    );
  }

  /// Decodes the dependency check. Returns null when malformed.
  static PythonRuntimeProbe? decodeCheck(
      List<int> bytes, List<String> requested) {
    if (bytes.length > 256 * 1024) return null;
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      return null;
    }
    if (json is! Map ||
        json['protocol'] != protocol ||
        json['version'] != version ||
        json['kind'] != 'check' ||
        json['python'] is! String ||
        json['executable'] is! String ||
        json['packages'] is! Map) {
      return null;
    }
    final packages = json['packages'] as Map;
    final dependencies = <String, String?>{};
    for (final name in requested) {
      final value = packages[name];
      if (value != null && value is! String) return null;
      dependencies[name] = value as String?;
    }
    return PythonRuntimeProbe(
      available: true,
      executable: json['executable'] as String,
      version: json['python'] as String,
      dependencies: dependencies,
    );
  }

  static bool _matchesSignature(Uint8List bytes) {
    for (var i = 0; i < _pngSignature.length; i++) {
      if (bytes[i] != _pngSignature[i]) return false;
    }
    return true;
  }
}
