import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/bootstrap/embedded_dashboard_host_io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PowerPoint consent stays visible in a small slide viewport',
      (tester) async {
    final packageBytes = File(
            'integration_test/fixtures/calculus-lab-tank-process.lazecdashboard')
        .readAsBytesSync();
    final digest = sha256.convert(packageBytes).toString();
    final stateFile = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}dashboard-host-layout-$pid.json');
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

    final app = await tester.runAsync(() => buildEmbeddedDashboardHost([
          '--dashboard-state',
          stateFile.path,
        ]));
    expect(app, isNotNull);
    await tester.pumpWidget(app!);
    await tester.pump(const Duration(milliseconds: 100));

    final action = find.text('Executar no PowerPoint');
    expect(action, findsOneWidget);
    final actionRect = tester.getRect(action);
    expect(actionRect.overlaps(const Rect.fromLTWH(0, 0, 320, 180)), isTrue);
    expect(actionRect.bottom, lessThanOrEqualTo(180));
  });
}
