import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/bootstrap/embedded_dashboard_host_io.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/dashboard_runtime_bridge.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/dashboard_runtime_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final coreAvailable in [false, true]) {
    testWidgets(
        'PowerPoint consent stays visible at 320x180 with Core '
        '${coreAvailable ? 'available' : 'missing'}', (tester) async {
      final packageBytes = File(
              'integration_test/fixtures/calculus-lab-tank-process.lazecdashboard')
          .readAsBytesSync();
      final digest = sha256.convert(packageBytes).toString();
      final stateFile = File(
          '${Directory.systemTemp.path}${Platform.pathSeparator}dashboard-host-layout-$pid-$coreAvailable.json');
      stateFile.writeAsStringSync(jsonEncode({
        'packageBase64': base64Encode(packageBytes),
        'packageSha256': digest,
        'activityId': 'layout-test-activity',
        'slideId': 'layout-test-slide',
      }));

      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        if (stateFile.existsSync()) stateFile.deleteSync();
      });
      tester.view.physicalSize = const Size(320, 180);
      tester.view.devicePixelRatio = 1;

      final app = await tester.runAsync(() => buildEmbeddedDashboardHost(
            ['--dashboard-state', stateFile.path],
            runtimeAvailability: () async => coreAvailable,
          ));
      expect(app, isNotNull);
      await tester.pumpWidget(app!);
      await tester.pumpAndSettle();

      final runAction = find.text('Executar no PowerPoint');
      final retryAction = find.text('Verificar Core novamente');
      final action = coreAvailable ? runAction : retryAction;
      expect(action, findsOneWidget);
      if (!coreAvailable) {
        expect(runAction, findsNothing);
        expect(find.textContaining('não encontrado ou incompatível'),
            findsOneWidget);
      }

      final actionRect = tester.getRect(action);
      expect(actionRect.overlaps(const Rect.fromLTWH(0, 0, 320, 180)), isTrue);
      expect(actionRect.bottom, lessThanOrEqualTo(180));
    });
  }

  testWidgets(
      'embedded PowerPoint runtime fills the host slide without native fullscreen',
      (tester) async {
    final packageBytes = File(
            'integration_test/fixtures/calculus-lab-tank-process.lazecdashboard')
        .readAsBytesSync();
    final stateFile = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}dashboard-host-embed-$pid.json');
    stateFile.writeAsStringSync(jsonEncode({
      'packageBase64': base64Encode(packageBytes),
      'packageSha256': sha256.convert(packageBytes).toString(),
      'activityId': 'embedded-host-test',
      'slideId': 'embedded-slide-test',
    }));
    var sessionClosed = false;
    addTearDown(() {
      if (stateFile.existsSync()) stateFile.deleteSync();
    });

    final app = await tester.runAsync(() => buildEmbeddedDashboardHost(
          ['--dashboard-state', stateFile.path],
          runtimeAvailability: () async => true,
          runtimeFactory: ({
            required activityId,
            required slideId,
            required activity,
            required package,
          }) async =>
              DashboardRuntimeBridgeSession(
            sessionId: 'embedded-host-test-session',
            handle: (_) async => null,
            close: () async => sessionClosed = true,
          ),
        ));
    await tester.pumpWidget(app!);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Executar no PowerPoint'));
    await tester.pumpAndSettle();

    final viewer = tester.widget<DashboardRuntimeView>(
      find.byType(DashboardRuntimeView),
    );
    expect(viewer.presentationMode, isTrue);
    expect(viewer.fullScreen, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(sessionClosed, isTrue);
  });
}
