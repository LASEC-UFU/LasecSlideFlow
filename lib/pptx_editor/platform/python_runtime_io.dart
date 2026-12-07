import 'dart:io';

import '../presentation/domain/python_runtime.dart';
import 'python_runtime_local_io.dart';
import 'python_runtime_pyodide.dart';
import 'python_runtime_unavailable.dart';

PythonRuntime createPythonRuntime() {
  if (Platform.isWindows) return LocalPythonRuntime();
  if (Platform.isAndroid) return PyodidePythonRuntime();
  return UnavailablePythonRuntime();
}
