import 'dart:convert';

import 'interactive_activity.dart';

/// Portable source and execution policy for a Python activity.
///
/// The model never runs code. Runtime selection and user approval happen in
/// the host at execution time; package names are declarations only and are
/// never installed automatically when a presentation is opened.
class PythonActivity {
  static const schemaVersion = 1;

  /// Code of a newly inserted Python slide.
  static const starterCode =
      '# Python interativo: edite o código e clique em Executar.\n'
      'import math\n'
      '\n'
      'for n in range(1, 6):\n'
      '    print(n, math.factorial(n))\n';
  static const maxCodeBytes = 1024 * 1024;
  static const maxDependencies = 64;

  final String code;
  final String runtimePreference;
  final List<String> dependencies;
  final int timeoutSeconds;

  PythonActivity({
    required this.code,
    this.runtimePreference = 'auto',
    Iterable<String> dependencies = const [],
    this.timeoutSeconds = 30,
  }) : dependencies = List.unmodifiable(dependencies) {
    if (utf8.encode(code).length > maxCodeBytes ||
        !{'auto', 'local', 'pyodide'}.contains(runtimePreference) ||
        timeoutSeconds < 1 ||
        timeoutSeconds > 300 ||
        this.dependencies.length > maxDependencies ||
        this.dependencies.any((name) =>
            name.length > 128 ||
            !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$').hasMatch(name))) {
      throw const FormatException('Invalid Python activity.');
    }
  }

  InteractiveActivity toActivity({
    required String id,
    required String slideId,
  }) =>
      InteractiveActivity(
        id: id,
        slideId: slideId,
        type: 'python',
        schemaVersion: schemaVersion,
        data: {
          'code': code,
          'runtimePreference': runtimePreference,
          'dependencies': dependencies,
          'timeoutSeconds': timeoutSeconds,
        },
      );

  factory PythonActivity.fromActivity(InteractiveActivity activity) {
    if (activity.type != 'python' || activity.schemaVersion != schemaVersion) {
      throw const FormatException('Unsupported Python activity schema.');
    }
    final data = activity.data;
    final code = data['code'];
    final runtime = data['runtimePreference'] ?? 'auto';
    final dependencies = data['dependencies'] ?? const <Object?>[];
    final timeout = data['timeoutSeconds'] ?? 30;
    if (code is! String ||
        runtime is! String ||
        dependencies is! List ||
        dependencies.any((item) => item is! String) ||
        timeout is! int) {
      throw const FormatException('Malformed Python activity data.');
    }
    return PythonActivity(
      code: code,
      runtimePreference: runtime,
      dependencies: dependencies.cast<String>(),
      timeoutSeconds: timeout,
    );
  }
}
