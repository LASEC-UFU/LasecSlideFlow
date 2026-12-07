import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/bootstrap/embedded_dashboard_host_io.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/lasecsimul_simulation_gate.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/dashboard_runtime_view.dart';

File _stateFile(String fixture, String tag) {
  final packageBytes =
      File('integration_test/fixtures/$fixture.lazecdashboard')
          .readAsBytesSync();
  final file = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}dashboard-host-$tag-$pid.json');
  file.writeAsStringSync(jsonEncode({
    'packageBase64': base64Encode(packageBytes),
    'packageSha256': sha256.convert(packageBytes).toString(),
    'activityId': '$tag-activity',
    'slideId': '$tag-slide',
  }));
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'a web package runs directly in the PowerPoint slide area '
      '(edit and slide show), without native fullscreen', (tester) async {
    // The PowerPoint host is Windows (flutter_test defaults to Android, where
    // the system WebView would be used).
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final stateFile = _stateFile('parabola-wasm', 'web');
    addTearDown(() {
      if (stateFile.existsSync()) stateFile.deleteSync();
    });
    var coreProbed = false;
    final app = await tester.runAsync(() => buildEmbeddedDashboardHost(
          ['--dashboard-state', stateFile.path],
          runtimeAvailability: () async => coreProbed = true,
        ));
    await tester.pumpWidget(app!);
    await tester.pump();

    final viewer = tester.widget<DashboardRuntimeView>(
      find.byType(DashboardRuntimeView),
    );
    expect(viewer.package.allowsWebAssembly, isTrue);
    expect(viewer.presentationMode, isTrue);
    expect(viewer.fullScreen, isFalse);
    expect(coreProbed, isFalse, reason: 'web packages never need the Core');
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  for (final fixture in [
    'lasecsimul-core-dashboard',
    'calculus-lab-tank-process',
  ]) {
    testWidgets('LasecSimul simulation stays suspended in PowerPoint: $fixture',
        (tester) async {
      final stateFile = _stateFile(fixture, 'suspended');
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        if (stateFile.existsSync()) stateFile.deleteSync();
      });
      tester.view.physicalSize = const Size(640, 360);
      tester.view.devicePixelRatio = 1;
      var coreProbed = false;
      final app = await tester.runAsync(() => buildEmbeddedDashboardHost(
            ['--dashboard-state', stateFile.path],
            runtimeAvailability: () async => coreProbed = true,
          ));
      await tester.pumpWidget(app!);
      await tester.pumpAndSettle();

      expect(find.text(LasecSimulSimulationGate.message), findsOneWidget);
      expect(find.byType(DashboardRuntimeView), findsNothing);
      expect(find.text('Executar no PowerPoint'), findsNothing);
      expect(find.byType(Image), findsOneWidget, reason: 'native preview');
      expect(coreProbed, isFalse, reason: 'the Core is never searched');
    });
  }
}
