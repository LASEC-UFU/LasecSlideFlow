import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import '../../pptx_editor/presentation/infrastructure/dashboard_project_io.dart';

/// `LasecSlideFlow.exe --pack-dashboard PROJETO --pack-output ARQUIVO
/// --pack-report RELATORIO.json`
///
/// Used by the PowerPoint add-in's "Inserir projeto web": packs the project
/// (folder, its index.html, a .zip or a ready .lazecdashboard) with the same
/// packer and validator as the app, writes the package when it is valid and
/// always writes a JSON report with the errors and warnings. Only reads
/// files; no project code runs. The package's preview goes next to it as
/// `ARQUIVO.preview.png`. Exits before the first frame, so no window
/// is shown. Exit code: 0 packed, 1 refused, 64 bad arguments.
Future<bool> runDashboardPackCommand(List<String> arguments) async {
  final at = arguments.indexOf('--pack-dashboard');
  if (at < 0) return false;
  String? option(String name) {
    final i = arguments.indexOf(name);
    return i >= 0 && i + 1 < arguments.length ? arguments[i + 1] : null;
  }

  final input = at + 1 < arguments.length ? arguments[at + 1] : null;
  final output = option('--pack-output');
  final reportPath = option('--pack-report');
  if (input == null || output == null || reportPath == null) _terminate(64);

  Map<String, Object?> report;
  var code = 1;
  try {
    final result = packDashboardProject(input);
    List<Map<String, String>> listOf(bool blocking) => [
          for (final issue in result.issues)
            if (issue.blocking == blocking)
              {'path': issue.path, 'message': issue.message},
        ];
    if (result.ok) {
      File(output).writeAsBytesSync(result.bytes!, flush: true);
      // The add-in puts this image on the slide; it never opens the zip.
      File('$output.preview.png')
          .writeAsBytesSync(result.preview!, flush: true);
      code = 0;
    }
    report = {
      'ok': result.ok,
      if (result.ok) ...{
        'name': result.name,
        'packageId': result.packageId,
        'mode': result.mode,
        'files': result.fileCount,
      },
      if (result.bytes != null) 'bytes': result.bytes!.length,
      'errors': listOf(true),
      'warnings': listOf(false),
    };
  } catch (error) {
    report = {
      'ok': false,
      'errors': [
        {'path': input, 'message': '$error'},
      ],
      'warnings': const [],
    };
  }
  File(reportPath).writeAsStringSync(jsonEncode(report), flush: true);
  _terminate(code);
}

/// dart:io `exit` with the Flutter engine running crashes or hangs in the
/// engine's shutdown on Windows. Everything is on disk (flushed), so the
/// process just ends here.
Never _terminate(int code) {
  if (Platform.isWindows) {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final current = kernel32
        .lookupFunction<IntPtr Function(), int Function()>('GetCurrentProcess');
    final terminate = kernel32.lookupFunction<Int32 Function(IntPtr, Uint32),
        int Function(int, int)>('TerminateProcess');
    terminate(current(), code);
  }
  exit(code);
}
