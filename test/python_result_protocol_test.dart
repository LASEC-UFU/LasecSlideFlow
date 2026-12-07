import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/python_activity.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/python_result_protocol.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/python_runtime.dart';

const limits = PythonRuntimeLimits(
    maxStreamChars: 100, maxImages: 2, maxImageBytes: 64);
const png = [137, 80, 78, 71, 13, 10, 26, 10, 0, 0];

List<int> encode(Map<String, Object?> overrides) => utf8.encode(jsonEncode({
      'protocol': 'lazec-python',
      'version': 1,
      'kind': 'run',
      'status': 'completed',
      'error': null,
      'stdout': 'ok',
      'stderr': '',
      'stdoutTruncated': false,
      'stderrTruncated': false,
      'images': [base64Encode(png)],
      ...overrides,
    }));

void main() {
  test('accepts a well-formed result', () {
    final result = PythonResultProtocol.decodeRun(encode({}), limits);
    expect(result.status, PythonExecutionStatus.completed);
    expect(result.stdout, 'ok');
    expect(result.pngOutputs.single, png);
  });

  test('failed status requires a message', () {
    expect(
        PythonResultProtocol.decodeRun(
                encode({'status': 'failed', 'error': 'Traceback'}), limits)
            .status,
        PythonExecutionStatus.failed);
    expect(
        PythonResultProtocol.decodeRun(encode({'status': 'failed'}), limits)
            .status,
        PythonExecutionStatus.invalidOutput);
  });

  test('rejects every malformed or oversized result', () {
    final cases = <String, List<int>>{
      'not json': utf8.encode('{nope'),
      'not utf8': [0xff, 0xfe, 0xfd],
      'array': utf8.encode('[1,2]'),
      'wrong protocol': encode({'protocol': 'other'}),
      'future version': encode({'version': 2}),
      'check kind': encode({'kind': 'check'}),
      'unknown status': encode({'status': 'weird'}),
      'stdout type': encode({'stdout': 3}),
      'flag type': encode({'stdoutTruncated': 'no'}),
      'stdout too long': encode({'stdout': 'a' * 101}),
      'too many images': encode({
        'images': List.filled(3, base64Encode(png))
      }),
      'image not base64': encode({
        'images': ['***']
      }),
      'image not png': encode({
        'images': [base64Encode(utf8.encode('GIF89a....'))]
      }),
      'image too big': encode({
        'images': [base64Encode([...png, ...List.filled(100, 0)])]
      }),
      'huge file': List.filled(
          PythonResultProtocol.maxResultBytes(limits) + 1, 0x20),
    };
    for (final entry in cases.entries) {
      expect(PythonResultProtocol.decodeRun(entry.value, limits).status,
          PythonExecutionStatus.invalidOutput,
          reason: entry.key);
    }
  });

  test('dependency check decoding is strict', () {
    List<int> check(Map<String, Object?> packages) => utf8.encode(jsonEncode({
          'protocol': 'lazec-python',
          'version': 1,
          'kind': 'check',
          'python': '3.12.5',
          'executable': r'C:\Python\python.exe',
          'packages': packages,
        }));
    final probe =
        PythonResultProtocol.decodeCheck(check({'pip': '24.0', 'x': null}), ['pip', 'x']);
    expect(probe!.missingDependencies, ['x']);
    expect(PythonResultProtocol.decodeCheck(check({'pip': 1}), ['pip']), isNull);
    expect(PythonResultProtocol.decodeCheck(utf8.encode('{}'), []), isNull);
  });

  test('runtime preference policy', () {
    String? refusal(String preference, String runtime) =>
        PythonExecutionPolicy.refusalFor(
            PythonActivity(code: '', runtimePreference: preference),
            runtimeId: runtime);
    expect(refusal('auto', 'local'), isNull);
    expect(refusal('local', 'local'), isNull);
    expect(refusal('pyodide', 'local'), contains('Pyodide'));
    expect(refusal('auto', 'unavailable'), contains('Windows'));
    expect(refusal('auto', 'pyodide'), isNull);
    expect(refusal('pyodide', 'pyodide'), isNull);
    expect(refusal('local', 'pyodide'), contains('Python instalado'));
  });
}
