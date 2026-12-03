import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';

void main() {
  test('reads the LasecSimul offline Calculus Lab package profile', () {
    final bytes =
        File('integration_test/fixtures/calculus-lab-static.lazecdashboard')
            .readAsBytesSync();
    final package = DashboardPackage.decode(Uint8List.fromList(bytes));

    expect(package.mode, 'offline-interactive');
    expect(package.name, 'Laboratório de Cálculo');
    expect(package.manifest['source'],
        containsPair('exportProfile', 'calculus-lab-static-v1'));
    expect(package.resolvedCoreModel, isNull);
    expect(package.readFile('runtime/lab-embed.js'), isNotNull);

    final runtime =
        utf8.decode(package.readFile('runtime/dashboard-runtime.js')!);
    expect(runtime, contains("__labRequire('ui/main')"));
    expect(runtime, contains('labInit'));
    expect(package.preview, isNotNull);
  });

  test('reads the self-contained Core-backed tank process package', () {
    final bytes = File(
            'integration_test/fixtures/calculus-lab-tank-process.lazecdashboard')
        .readAsBytesSync();
    final package = DashboardPackage.decode(Uint8List.fromList(bytes));
    final extensions = package.manifest['extensions'] as Map;
    final lab = extensions['lasecsimul.calculus-lab.v1'] as Map;

    expect(package.mode, 'lasecsimul-core');
    expect(package.manifest['capabilities'], contains('lab-process'));
    expect(lab['schemaVersion'], 1);
    expect((lab['processes'] as List), hasLength(3));
    expect(
      (lab['processes'] as List).map((process) => (process as Map)['kind']),
      containsAll(['tank', 'firstOrder', 'sensor']),
    );
    expect(package.resolvedCoreModel, isNotNull);
    expect(package.readFile('runtime/lab-embed.js'), isNotNull);
    expect(package.preview, isNotNull);
  });
}
