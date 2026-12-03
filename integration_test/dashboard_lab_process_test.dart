import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/dashboard_activity.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/dashboard_runtime_bridge.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_core_provider.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/dashboard_runtime_view.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'PowerPoint Calculus Lab runs Tank, First order and Sensor on installed Core',
      (tester) async {
    if (!Platform.isWindows) {
      markTestSkipped('The native LasecSimul Core bridge is Windows-only.');
      return;
    }
    expect(await DashboardCoreProvider.isRuntimeAvailable(), isTrue,
        reason: 'PowerPoint should enable Run only for a compatible Core.');
    final packageBytes = await File(
            'integration_test/fixtures/calculus-lab-tank-process.lazecdashboard')
        .readAsBytes();
    final package = DashboardPackage.decode(Uint8List.fromList(packageBytes));
    final process = ((package.manifest['extensions']
        as Map)['lasecsimul.calculus-lab.v1'] as Map)['processes'] as List;
    final bindings = process.cast<Map>();
    Map binding(String kind) =>
        bindings.firstWhere((item) => item['kind'] == kind);
    final activity = DashboardActivity(
      packageId: package.packageId,
      sha256: sha256.convert(packageBytes).toString(),
      displayMode: 'fullscreen',
    ).toActivity(id: 'lab-tank-process', slideId: 'slide-lab-tank');
    final bridge = await DashboardCoreProvider.create(
      activityId: activity.id,
      slideId: activity.slideId,
      activity: DashboardActivity.fromActivity(activity),
      package: package,
    );
    expect(bridge, isNotNull);
    if (bridge == null) {
      throw TestFailure('Dashboard Core provider did not start.');
    }

    DashboardBridgeRequest request(
            String id, String operation, Map processBinding,
            [Map<String, Object?> extra = const {}]) =>
        DashboardBridgeRequest(
          sessionId: bridge.sessionId,
          requestId: id,
          type: 'lab.process',
          payload: {
            'operation': operation,
            'activityId': processBinding['activityId'],
            ...extra,
          },
        );

    Future<Map<String, Object?>> drain(String id, Map processBinding) async {
      Object? lastError;
      for (var attempt = 0; attempt < 20; attempt++) {
        try {
          return Map<String, Object?>.from(
              await bridge.handle(request(id, 'drain', processBinding)) as Map);
        } catch (error) {
          lastError = error;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
      throw TestFailure(
          'Core process series did not become available: $lastError');
    }

    try {
      final tank = binding('tank');
      final firstOrder = binding('firstOrder');
      final sensor = binding('sensor');
      expect(bindings, hasLength(3));

      final run = await bridge.handle(request('run-tank', 'run', tank)) as Map;
      expect(run['status'], 'running');
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final first = await drain('drain-tank', tank);
      expect(first['reset'], isTrue);
      expect(first['columns'], contains('V'));
      final volumeColumn = (first['columns'] as List).indexOf('V');
      final volumes = (first['values'] as List)[volumeColumn] as List;
      expect(volumes, isNotEmpty);
      expect(volumes.last, greaterThan(20));

      final parameter = await bridge.handle(request(
        'set-qin',
        'setParameter',
        tank,
        {'id': 'qIn', 'value': 1.5},
      )) as Map;
      expect(parameter['accepted'], isTrue);
      expect(parameter['appliedAtNs'], isA<num>());
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final next = await drain('drain-tank-next', tank);
      expect(next['events'], isA<List>());
      expect(
        (next['events'] as List).any((event) =>
            event is Map &&
            event['kind'] == 'parameter' &&
            event['tS'] == (parameter['appliedAtNs'] as num).toDouble() * 1e-9),
        isTrue,
        reason:
            'the official Lab view needs the exact Core parameter event time',
      );

      final pause =
          await bridge.handle(request('pause-tank', 'pause', tank)) as Map;
      expect(pause['status'], 'paused');
      await expectLater(
        bridge
            .handle(request('reject-tank-stop-required', 'setParameter', tank, {
          'id': 'hMax',
          'value': 1.2,
        })),
        throwsFormatException,
      );
      final restart = await bridge.handle(request(
        'restart-tank',
        'restart',
        tank,
        {'parameters': Map<String, Object?>.from(tank['initialValues'] as Map)},
      )) as Map;
      expect(restart['status'], 'stopped');
      final allowedWhileStopped = await bridge.handle(request(
        'set-hmax',
        'setParameter',
        tank,
        {'id': 'hMax', 'value': 1.2},
      )) as Map;
      expect(allowedWhileStopped['accepted'], isTrue);

      await bridge.handle(request('run-first-order', 'run', firstOrder));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final firstOrderDelta = await drain('drain-first-order', firstOrder);
      expect(firstOrderDelta['columns'], contains('y'));
      final yColumn = (firstOrderDelta['columns'] as List).indexOf('y');
      final yValues = (firstOrderDelta['values'] as List)[yColumn] as List;
      expect(yValues.last, greaterThan(0));
      await expectLater(
        bridge.handle(request('reject-gain-live', 'setParameter', firstOrder,
            {'id': 'K', 'value': 3})),
        throwsFormatException,
      );
      await bridge.handle(request('pause-first-order', 'pause', firstOrder));
      await bridge.handle(request(
          'restart-first-order', 'restart', firstOrder, {
        'parameters':
            Map<String, Object?>.from(firstOrder['initialValues'] as Map)
      }));
      final gain = await bridge.handle(request('set-gain-stopped',
          'setParameter', firstOrder, {'id': 'K', 'value': 3})) as Map;
      expect(gain['accepted'], isTrue);

      await bridge.handle(request('run-sensor', 'run', sensor));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final sensorDelta = await drain('drain-sensor', sensor);
      expect(sensorDelta['columns'], contains('i'));
      final currentColumn = (sensorDelta['columns'] as List).indexOf('i');
      final currentValues =
          (sensorDelta['values'] as List)[currentColumn] as List;
      expect(currentValues.last, closeTo(12, 0.1));
      await expectLater(
        bridge.handle(request('reject-pmin-live', 'setParameter', sensor,
            {'id': 'pmin', 'value': 10})),
        throwsFormatException,
      );
      await bridge.handle(request('pause-sensor', 'pause', sensor));
      await bridge.handle(request('restart-sensor', 'restart', sensor, {
        'parameters': Map<String, Object?>.from(sensor['initialValues'] as Map)
      }));
      await expectLater(
        bridge.handle(request('reject-pmin-cross-range', 'setParameter', sensor,
            {'id': 'pmin', 'value': 250})),
        throwsFormatException,
      );
      final validPmin = await bridge.handle(request('set-pmin-stopped',
          'setParameter', sensor, {'id': 'pmin', 'value': 100})) as Map;
      expect(validPmin['accepted'], isTrue);
    } finally {
      await bridge.close();
    }
  });

  testWidgets(
      'PowerPoint read-only Lab view runs the Core-backed tank activity',
      (tester) async {
    if (!Platform.isWindows) {
      markTestSkipped('The Windows WebView2 and Core bridges are required.');
      return;
    }
    final packageBytes = await File(
            'integration_test/fixtures/calculus-lab-tank-process.lazecdashboard')
        .readAsBytes();
    final package = DashboardPackage.decode(Uint8List.fromList(packageBytes));
    final activity = DashboardActivity(
      packageId: package.packageId,
      sha256: sha256.convert(packageBytes).toString(),
      displayMode: 'fullscreen',
    ).toActivity(id: 'lab-webview-tank', slideId: 'slide-lab-webview');
    final bridge = await DashboardCoreProvider.create(
      activityId: activity.id,
      slideId: activity.slideId,
      activity: DashboardActivity.fromActivity(activity),
      package: package,
    );
    if (bridge == null) {
      throw TestFailure('Dashboard Core provider did not start.');
    }
    final controllerReady = Completer<InAppWebViewController>();
    final operations = <String>[];
    try {
      await tester.pumpWidget(MaterialApp(
        home: DashboardRuntimeView(
          package: package,
          sessionId: bridge.sessionId,
          presentationMode: true,
          onControllerAvailable: (controller) {
            if (!controllerReady.isCompleted) {
              controllerReady.complete(controller);
            }
          },
          onRequest: (request) async {
            if (request.type == 'lab.process') {
              operations.add(request.payload['operation']?.toString() ?? '');
            }
            return bridge.handle(request);
          },
        ),
      ));
      for (var attempt = 0;
          attempt < 100 && !controllerReady.isCompleted;
          attempt++) {
        await tester.pump(const Duration(milliseconds: 100));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      if (!controllerReady.isCompleted) {
        throw TestFailure('Lab WebView did not initialize.');
      }
      final controller = await controllerReady.future;
      Future<String> snapshot(String selector) async {
        final value = await controller.evaluateJavascript(
            source: "document.querySelector('$selector')?.textContent ?? ''");
        return value?.toString() ?? '';
      }

      var tabs = 0;
      for (var attempt = 0; attempt < 100; attempt++) {
        final result = await controller.evaluateJavascript(
            source: "document.querySelectorAll('#labTabs button').length");
        tabs = int.tryParse(result.toString()) ?? 0;
        if (tabs == 3) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(tabs, 3,
          reason:
              'the official Lab bundle should render all three process activities');
      await controller.evaluateJavascript(
          source:
              "document.querySelector('#labTabs button[data-kind=\\\"tank\\\"]')?.click()");
      for (var attempt = 0; attempt < 40; attempt++) {
        if (await snapshot('#tkPlant')
            .then((text) => text.contains('Processo ligado'))) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(await snapshot('#tkPlant'), contains('Processo ligado'));
      await controller.evaluateJavascript(
          source: "document.querySelector('#tkRun')?.click()");
      var runStatus = await snapshot('#tkStatus');
      for (var attempt = 0;
          attempt < 30 && !runStatus.contains('Executando');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        runStatus = await snapshot('#tkStatus');
      }
      expect(operations, contains('run'));
      expect(runStatus, contains('Executando'));
      await controller.evaluateJavascript(
          source:
              "(() => { const e=document.querySelector('#tk_qIn'); e.value='1.5'; e.dispatchEvent(new Event('input',{bubbles:true})); return true; })()");
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(operations, contains('setParameter'));
      expect(await snapshot('#tkOut_qIn'), contains('1,5'));
      expect(await snapshot('#tkTankCaption'), isNotEmpty,
          reason: 'Core series should update the official tank view');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await bridge.close();
    }
  });
}
