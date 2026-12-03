import 'package:flutter/foundation.dart';

import '../presentation/domain/python_runtime.dart';
import 'python_runtime_unavailable.dart'
    if (dart.library.io) 'python_runtime_io.dart' as platform;

/// Test hook: replaces the platform runtime used by Python activities.
@visibleForTesting
PythonRuntime Function()? debugPythonRuntimeFactory;

PythonRuntime createPythonRuntime() =>
    debugPythonRuntimeFactory?.call() ?? platform.createPythonRuntime();
