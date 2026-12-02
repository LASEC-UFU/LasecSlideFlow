import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/dashboard_activity.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/dashboard_runtime_bridge.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_core_provider.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_core_readout.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/dashboard_runtime_view.dart';

const _channel = MethodChannel('lazec_slide_flow/dashboard_core');

Future<String?> _installedCorePath() async {
  if (!Platform.isWindows) return null;
  final configured = Platform.environment['LASECSIMUL_CORE_PATH'];
  if (configured != null && await File(configured).exists()) {
    return File(configured).absolute.path;
  }
  final user = Platform.environment['USERPROFILE'];
  if (user == null) return null;
  final extensions = Directory('$user\\.vscode\\extensions');
  if (!await extensions.exists()) return null;
  final matches = <({String path, String version})>[];
  await for (final entity in extensions.list(followLinks: false)) {
    if (entity is! Directory ||
        !entity.path
            .split(Platform.pathSeparator)
            .last
            .toLowerCase()
            .startsWith('josuemoraisgh.lasecsimul-')) {
      continue;
    }
    try {
      final metadata =
          jsonDecode(await File('${entity.path}\\package.json').readAsString());
      if (metadata is! Map ||
          metadata['publisher'] != 'josuemoraisgh' ||
          metadata['name'] != 'lasecsimul') {
        continue;
      }
      for (final relative in [
        'bundled\\core\\build\\Release\\lasecsimul-core.exe',
        'bundled\\core\\build\\RelWithDebInfo\\lasecsimul-core.exe',
        'bundled\\core\\build\\Debug\\lasecsimul-core.exe',
        'bundled\\core\\build\\lasecsimul-core.exe',
      ]) {
        final binary = File('${entity.path}\\$relative');
        if (await binary.exists()) {
          matches.add((
            path: binary.path,
            version: metadata['version'] as String? ?? '0'
          ));
          break;
        }
      }
    } on FileSystemException {
      continue;
    } on FormatException {
      continue;
    }
  }
  if (matches.isEmpty) return null;
  matches.sort((a, b) => b.version.compareTo(a.version));
  return matches.first.path;
}

Future<Map<String, Object?>> _captureProcessTreeMetrics() async {
  if (!Platform.isWindows) return const {};
  final script = r'''
$root = __ROOT_PID__
$all = @(Get-CimInstance Win32_Process)
$ids = New-Object 'System.Collections.Generic.HashSet[int]'
[void]$ids.Add([int]$root)
do {
  $added = $false
  foreach ($process in $all) {
    $childId = [int]$process.ProcessId
    if ($ids.Contains([int]$process.ParentProcessId) -and -not $ids.Contains($childId)) {
      [void]$ids.Add($childId)
      $added = $true
    }
  }
} while ($added)
$children = @(Get-Process -Id @($ids) -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -notmatch '^powershell' })
[pscustomobject]@{
  timestampUtc = [DateTime]::UtcNow.ToString('o')
  rootPid = [int]$root
  processCount = $children.Count
  workingSetBytes = [long](($children | Measure-Object WorkingSet64 -Sum).Sum)
  privateBytes = [long](($children | Measure-Object PrivateMemorySize64 -Sum).Sum)
  cpuSeconds = [double](($children | Measure-Object CPU -Sum).Sum)
} | ConvertTo-Json -Depth 4 -Compress
'''
      .replaceAll('__ROOT_PID__', pid.toString());
  final result = await Process.run('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-Command',
    script,
  ]);
  if (result.exitCode != 0 || result.stdout is! String) {
    throw TestFailure(
        'Could not sample Windows process tree: ${result.stderr}');
  }
  final decoded = jsonDecode(result.stdout as String);
  if (decoded is! Map) {
    throw TestFailure('Invalid process tree sample: ${result.stdout}');
  }
  return Map<String, Object?>.from(decoded);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late String? corePath;

  setUpAll(() async {
    corePath = await _installedCorePath();
  });

  testWidgets(
      'native runner starts an isolated installed LasecSimul Core session',
      (tester) async {
    if (corePath == null) {
      markTestSkipped('LasecSimul Core is not installed on this machine.');
      return;
    }
    final executable = corePath!;
    final pipeName =
        'lasec-dashboard-integration-${DateTime.now().microsecondsSinceEpoch}';
    var opened = false;
    var sequence = 0;

    Future<Object?> request(String type, Object payload) async {
      final id = '${++sequence}';
      final line = jsonEncode({
        'id': id,
        'type': type,
        'payload': payload,
        'protocolVersion': 2,
      });
      var response = jsonDecode((await _channel.invokeMethod<String>(
          'exchange', {'sessionId': pipeName, 'line': line}))!);
      while (response is! Map || response['id'] != id) {
        response = jsonDecode((await _channel
            .invokeMethod<String>('read', {'sessionId': pipeName}))!);
      }
      expect(response['ok'], isTrue, reason: response['error']?.toString());
      return response['payload'];
    }

    try {
      final connected = await _channel.invokeMethod<String>('open', {
        'executablePath': executable,
        'pipeName': pipeName,
      });
      expect(connected, pipeName);
      opened = true;
      final hello = await request('hello', {'clientVersion': '0.1.0'}) as Map;
      expect(hello['protocolVersion'], 2);
      await request('setSimulationConfig', const {});
      await request('setModelWorkspace', {'variables': const []});

      Future<Map> addComponent(
        String typeId,
        Map<String, Object?> properties,
        int pinCount,
        String name,
      ) async =>
          await request('addComponent', {
            'typeId': typeId,
            'properties': properties,
            'pins': [
              for (var i = 0; i < pinCount; i++)
                {'id': 'pin-${i + 1}', 'x': 0, 'y': i * 10}
            ],
            'instanceName': name,
            'signalAliases': const [],
          }) as Map;

      final source = await addComponent(
          'sources.dc_voltage', {'voltage': 5}, 2, 'dashboard-source');
      final resistor = await addComponent(
          'passive.resistor', {'resistance': 1000}, 2, 'dashboard-resistor');
      final capacitor = await addComponent(
          'passive.capacitor', {'capacitance': 1e-6}, 2, 'dashboard-capacitor');
      final ground =
          await addComponent('other.ground', const {}, 1, 'dashboard-ground');
      final scope = await addComponent(
          'meters.oscope', {'sampleIntervalNs': 50000}, 5, 'dashboard-scope');
      expect(source['instanceId'], isNotEmpty);
      expect(scope['instanceId'], isNotEmpty);
      Future<void> connect(String a, String aPin, String b, String bPin) async {
        await request('connectWire', {
          'from': {'componentId': a, 'pinId': aPin},
          'to': {'componentId': b, 'pinId': bPin},
        });
      }

      await connect(source['instanceId'] as String, 'pin-1',
          resistor['instanceId'] as String, 'pin-1');
      await connect(resistor['instanceId'] as String, 'pin-2',
          capacitor['instanceId'] as String, 'pin-1');
      await connect(capacitor['instanceId'] as String, 'pin-2',
          ground['instanceId'] as String, 'pin-1');
      await connect(source['instanceId'] as String, 'pin-2',
          ground['instanceId'] as String, 'pin-1');
      await connect(resistor['instanceId'] as String, 'pin-2',
          scope['instanceId'] as String, 'pin-1');
      await request('start', const {});
      await request('step', {'deltaNs': 5000000});
      final readoutRequest = {
        'items': [
          {'key': 'dashboard-scope', 'instanceId': scope['instanceId']}
        ]
      };
      Map readouts = const {};
      Object? lastReadError;
      for (var attempt = 0; attempt < 10; attempt++) {
        try {
          readouts = await request('getComponentStates', readoutRequest) as Map;
          break;
        } catch (error) {
          lastReadError = error;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
      expect(readouts, isNotEmpty,
          reason:
              'published Core telemetry should become available: $lastReadError');
      final states = readouts['states'] as Map;
      final scopeHex = states['dashboard-scope'] as String?;
      expect(scopeHex, isNotNull);
      expect(scopeHex!.length, greaterThanOrEqualTo(64),
          reason:
              'the real Core should return the channel-history readout prefix');
      final scopeBytes = Uint8List.fromList([
        for (var i = 0; i < scopeHex.length; i += 2)
          int.parse(scopeHex.substring(i, i + 2), radix: 16),
      ]);
      final latestVoltage =
          ByteData.sublistView(scopeBytes).getFloat64(0, Endian.little);
      expect(latestVoltage, closeTo(5, 0.2),
          reason: 'the dashboard readout should carry the simulated voltage');
      Future<Map> readHistory(String key, int sinceNs) async =>
          await request('getComponentStates', {
            'items': [
              {
                'key': key,
                'instanceId': scope['instanceId'],
                'history': {
                  'kind': 'channelHistory',
                  'channels': 4,
                  'sinceNs': sinceNs,
                },
              }
            ],
          }) as Map;
      Map fullHistoryResponse = const {};
      Object? lastHistoryError;
      for (var attempt = 0; attempt < 10; attempt++) {
        try {
          fullHistoryResponse = await readHistory('dashboard-scope-history', 0);
          break;
        } catch (error) {
          lastHistoryError = error;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
      expect(fullHistoryResponse, isNotEmpty,
          reason:
              'the full Oscope snapshot should be published: $lastHistoryError');
      final encodedHistory =
          (fullHistoryResponse['states'] as Map)['dashboard-scope-history'];
      if (encodedHistory is String && encodedHistory.length == 4 * 16) {
        final legacySnapshot = DashboardCoreReadout.decodeHexState(
                encodedHistory, const {'kind': 'channelHistory', 'channels': 4})
            as List<double>;
        expect(legacySnapshot.first, closeTo(5, 0.2));
        // Older installed Core builds expose only the latest channel values.
        // The provider has a polling fallback, but these binaries cannot prove
        // timestamped history or its retention counters.
        return;
      }
      final fullHistory =
          DashboardCoreReadout.decodeChannelHistoryHexState(encodedHistory, 4);
      expect(fullHistory.latestNs, isNotNull);
      expect(fullHistory.samples.first.length, greaterThan(10),
          reason:
              'the installed Core should return solver samples, not one polled snapshot');
      final rawHistoryStats =
          (fullHistoryResponse['history'] as Map?)?['dashboard-scope-history'];
      final historyStats = rawHistoryStats is Map
          ? Map<String, Object?>.from(rawHistoryStats)
          : null;
      expect(historyStats, isNotNull,
          reason:
              'Core should publish Oscope counters with the same history snapshot');
      expect(historyStats!['totalRecorded'], isA<int>());
      expect(historyStats['overwritten'], isA<int>());
      expect(historyStats['cleared'], isA<int>());
      expect(historyStats['clockRewinds'], isA<int>());
      expect(historyStats['explicitResets'], isA<int>());
      expect(historyStats['sampleIntervalNs'], isA<int>());
      expect(historyStats['bufferedSamples'], fullHistory.samples.first.length);
      expect(
        historyStats['totalRecorded'],
        (historyStats['overwritten'] as int) +
            (historyStats['cleared'] as int) +
            (historyStats['bufferedSamples'] as int),
        reason:
            'generated samples must equal retained, overwritten, or reset-cleared samples',
      );
      final previousLatestNs = fullHistory.latestNs!;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      Map deltaResponse = const {};
      lastHistoryError = null;
      for (var attempt = 0; attempt < 10; attempt++) {
        try {
          deltaResponse =
              await readHistory('dashboard-scope-delta', previousLatestNs);
          final states = deltaResponse['states'] as Map;
          final delta = DashboardCoreReadout.decodeChannelHistoryHexState(
              states['dashboard-scope-delta'], 4);
          if (delta.samples.first.isNotEmpty) break;
        } catch (error) {
          lastHistoryError = error;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(deltaResponse, isNotEmpty,
          reason: 'the Core should publish an Oscope delta: $lastHistoryError');
      final delta = DashboardCoreReadout.decodeChannelHistoryHexState(
          (deltaResponse['states'] as Map)['dashboard-scope-delta'], 4);
      expect(delta.samples.first, isNotEmpty,
          reason:
              'new solver samples should be returned from the nonblocking snapshot');
      expect(
          delta.samples.first
              .every((sample) => sample.first > previousLatestNs),
          isTrue,
          reason: 'the Core delta must not repeat acknowledged samples');
      await request('stop', const {});
      await request('shutdown', const {});
    } finally {
      if (opened) {
        await _channel.invokeMethod<void>('close', {'sessionId': pipeName});
      }
    }

    final cancelPipe =
        'lasec-dashboard-close-${DateTime.now().microsecondsSinceEpoch}';
    await _channel.invokeMethod<String>('open', {
      'executablePath': executable,
      'pipeName': cancelPipe,
    });
    var readFailed = false;
    final waitingRead = _channel
        .invokeMethod<String>('read', {'sessionId': cancelPipe}).then<String?>(
            (value) => value, onError: (Object _) {
      readFailed = true;
      return null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await _channel.invokeMethod<void>('close', {'sessionId': cancelPipe});
    expect(await waitingRead, isNull);
    expect(readFailed, isTrue);
  });

  testWidgets(
      'SlideFlow DashboardCoreProvider runs a packaged live binding on the installed Core',
      (tester) async {
    if (!Platform.isWindows || corePath == null) {
      markTestSkipped(
          'Windows and the installed LasecSimul Core are required.');
      return;
    }
    final packageBytes = await File(
            'integration_test/fixtures/lasecsimul-core-dashboard.lazecdashboard')
        .readAsBytes();
    final package = DashboardPackage.decode(packageBytes);
    expect(package.manifest['authoringTool'], isA<Map>());
    expect((package.manifest['authoringTool'] as Map)['id'], 'lasecsimul');
    expect(package.readFile('runtime/dashboard-runtime.js'), isNotNull);
    expect(package.readFile('visual/document.json'), isNotNull);
    final activity = DashboardActivity(
      packageId: package.packageId,
      sha256: sha256.convert(packageBytes).toString(),
    ).toActivity(id: 'dashboard-activity', slideId: 'slide-1');
    final bridge = await DashboardCoreProvider.create(
      activityId: activity.id,
      slideId: activity.slideId,
      activity: DashboardActivity.fromActivity(activity),
      package: package,
    );
    expect(bridge, isNotNull);
    if (bridge == null) throw TestFailure('Core provider did not start.');
    try {
      await expectLater(
        bridge.handle(const DashboardBridgeRequest(
          sessionId: 'wrong-session-token',
          requestId: 'unauthorized',
          type: 'telemetry.get',
          payload: {},
        )),
        throwsFormatException,
      );
      Future<Map<String, Object?>> telemetry() async {
        Object? lastError;
        for (var attempt = 0; attempt < 12; attempt++) {
          try {
            final result = await bridge.handle(DashboardBridgeRequest(
              sessionId: bridge.sessionId,
              requestId: 'telemetry1',
              type: 'telemetry.get',
              payload: {},
            ));
            return Map<String, Object?>.from(result as Map);
          } catch (error) {
            lastError = error;
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
        throw TestFailure('Dashboard telemetry was not published: $lastError');
      }

      final initial = await telemetry();
      final bindings = package.manifest['bindings'] as Map;
      final parameterBindings = bindings['parameters'] as Map;
      final outputBindings = bindings['outputs'] as Map;
      expect(parameterBindings, isNotEmpty);
      expect(outputBindings, isNotEmpty);
      final parameterName = parameterBindings.keys.first as String;
      final outputName = outputBindings.keys.first as String;
      final initialChannels = initial[outputName] as List;
      expect((initialChannels.first as num).toDouble(), closeTo(5, 0.2));

      await bridge.handle(DashboardBridgeRequest(
        sessionId: bridge.sessionId,
        requestId: 'parameter1',
        type: 'parameters.set',
        payload: {'name': parameterName, 'value': 8},
      ));
      await expectLater(
        bridge.handle(DashboardBridgeRequest(
          sessionId: bridge.sessionId,
          requestId: 'parameter2',
          type: 'parameters.set',
          payload: {'name': 'unlistedProperty', 'value': 100},
        )),
        throwsFormatException,
      );
      List channels = initialChannels;
      Object? lastValue;
      for (var attempt = 0; attempt < 20; attempt++) {
        channels = (await telemetry())[outputName] as List;
        lastValue = channels.first;
        if (lastValue is num && lastValue > 7.7) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect((lastValue as num).toDouble(), closeTo(8, 0.3),
          reason:
              'declared parameter writes should affect live Core telemetry');

      final coreSamples = <double>[(initialChannels.first as num).toDouble()];
      var sampleParameterId = 3;
      for (final target in [6, 7, 8, 9, 10, 8]) {
        await bridge.handle(DashboardBridgeRequest(
          sessionId: bridge.sessionId,
          requestId: 'parameter${sampleParameterId++}',
          type: 'parameters.set',
          payload: {'name': parameterName, 'value': target},
        ));
        for (var sample = 0; sample < 3; sample++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          final values = (await telemetry())[outputName] as List;
          final value = values.first;
          if (value is num && value.isFinite) coreSamples.add(value.toDouble());
        }
      }
      expect(coreSamples.length, greaterThan(6));
      expect(
          coreSamples.any((value) => (value - coreSamples.first).abs() > 0.2),
          isTrue,
          reason:
              'the installed Core sample series should reflect setpoint changes');
      final seriesFile = File('build/dashboard-core-readout-series.json');
      await seriesFile.parent.create(recursive: true);
      await seriesFile.writeAsString(jsonEncode({
        'source': 'installed-lasecsimul-core',
        'packageId': package.packageId,
        'samplePeriodMs': 100,
        'values': coreSamples,
      }));
    } finally {
      await bridge.close();
      await expectLater(
        bridge.handle(DashboardBridgeRequest(
          sessionId: bridge.sessionId,
          requestId: 'after-close',
          type: 'telemetry.get',
          payload: const {},
        )),
        throwsStateError,
      );
    }
  });

  testWidgets(
      'two activities sharing one package keep independent Core simulation state',
      (tester) async {
    if (!Platform.isWindows || corePath == null) {
      markTestSkipped(
          'Windows and the installed LasecSimul Core are required.');
      return;
    }
    final packageBytes = await File(
            'integration_test/fixtures/lasecsimul-core-dashboard.lazecdashboard')
        .readAsBytes();
    final package = DashboardPackage.decode(packageBytes);
    final firstActivity = DashboardActivity(
      packageId: package.packageId,
      sha256: sha256.convert(packageBytes).toString(),
    ).toActivity(id: 'shared-dashboard-first', slideId: 'slide-first');
    final secondActivity = DashboardActivity(
      packageId: package.packageId,
      sha256: sha256.convert(packageBytes).toString(),
    ).toActivity(id: 'shared-dashboard-second', slideId: 'slide-second');
    final first = await DashboardCoreProvider.create(
      activityId: firstActivity.id,
      slideId: firstActivity.slideId,
      activity: DashboardActivity.fromActivity(firstActivity),
      package: package,
    );
    if (first == null) throw TestFailure('First Core session did not start.');
    DashboardRuntimeBridgeSession? second;
    try {
      second = await DashboardCoreProvider.create(
        activityId: secondActivity.id,
        slideId: secondActivity.slideId,
        activity: DashboardActivity.fromActivity(secondActivity),
        package: package,
      );
      if (second == null) {
        throw TestFailure('Second Core session did not start.');
      }

      final parameters =
          (package.manifest['bindings'] as Map)['parameters'] as Map;
      final numeric = parameters.entries.firstWhere((entry) =>
          (entry.value as Map)['schema'] is Map &&
          ((entry.value as Map)['schema'] as Map)['type'] == 'number');
      final parameterName = numeric.key as String;
      final firstInitial = await first.handle(DashboardBridgeRequest(
        sessionId: first.sessionId,
        requestId: 'first-initial',
        type: 'parameters.get',
        payload: const {},
      )) as Map;
      final secondInitial = await second.handle(DashboardBridgeRequest(
        sessionId: second.sessionId,
        requestId: 'second-initial',
        type: 'parameters.get',
        payload: const {},
      )) as Map;
      expect(firstInitial[parameterName], 5);
      expect(secondInitial[parameterName], firstInitial[parameterName]);

      await first.handle(DashboardBridgeRequest(
        sessionId: first.sessionId,
        requestId: 'first-change',
        type: 'parameters.set',
        payload: {'name': parameterName, 'value': 8},
      ));
      final changedFirst = await first.handle(DashboardBridgeRequest(
        sessionId: first.sessionId,
        requestId: 'first-changed-read',
        type: 'parameters.get',
        payload: const {},
      )) as Map;
      final unchangedSecond = await second.handle(DashboardBridgeRequest(
        sessionId: second.sessionId,
        requestId: 'second-unchanged-read',
        type: 'parameters.get',
        payload: const {},
      )) as Map;
      expect(changedFirst[parameterName], 8);
      expect(unchangedSecond[parameterName], 5,
          reason:
              'the second Activity must keep its own package-default state');
    } finally {
      await second?.close();
      await first.close();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets(
      'DashboardRuntimeView loads the LasecSimul export in WebView2 and polls the Core',
      (tester) async {
    if (!Platform.isWindows || corePath == null) {
      markTestSkipped(
          'Windows, WebView2 and the installed LasecSimul Core are required.');
      return;
    }
    final packageBytes = await File(
            'integration_test/fixtures/lasecsimul-core-dashboard.lazecdashboard')
        .readAsBytes();
    final package = DashboardPackage.decode(packageBytes);
    final parameterBindings =
        (package.manifest['bindings'] as Map)['parameters'] as Map;
    final activity = DashboardActivity(
      packageId: package.packageId,
      sha256: sha256.convert(packageBytes).toString(),
    ).toActivity(id: 'dashboard-webview-activity', slideId: 'slide-webview');
    final coreStartup = Stopwatch()..start();
    final bridge = await DashboardCoreProvider.create(
      activityId: activity.id,
      slideId: activity.slideId,
      activity: DashboardActivity.fromActivity(activity),
      package: package,
    );
    coreStartup.stop();
    expect(bridge, isNotNull);
    if (bridge == null) throw TestFailure('Core provider did not start.');
    var telemetryRequests = 0;
    var telemetrySuccesses = 0;
    var telemetryFailures = 0;
    var telemetryInFlight = 0;
    var maxTelemetryInFlight = 0;
    var parameterWriteRequests = 0;
    final parameterWriteLatencyMs = <int>[];
    final controllerReady = Completer<InAppWebViewController>();
    try {
      await tester.pumpWidget(MaterialApp(
        home: DashboardRuntimeView(
          package: package,
          sessionId: bridge.sessionId,
          onControllerAvailable: (controller) {
            if (!controllerReady.isCompleted) {
              controllerReady.complete(controller);
            }
          },
          onRequest: (request) async {
            final isTelemetry = request.type == 'telemetry.get';
            if (isTelemetry) {
              telemetryRequests++;
              telemetryInFlight++;
              if (telemetryInFlight > maxTelemetryInFlight) {
                maxTelemetryInFlight = telemetryInFlight;
              }
            }
            final isParameterWrite = request.type == 'parameters.set';
            if (isParameterWrite) parameterWriteRequests++;
            final stopwatch = Stopwatch()..start();
            try {
              final result = await bridge.handle(request);
              if (isTelemetry) telemetrySuccesses++;
              return result;
            } catch (_) {
              if (isTelemetry) telemetryFailures++;
              rethrow;
            } finally {
              if (isTelemetry) telemetryInFlight--;
              if (isParameterWrite) {
                stopwatch.stop();
                parameterWriteLatencyMs.add(stopwatch.elapsedMilliseconds);
              }
            }
          },
        ),
      ));
      for (var attempt = 0; attempt < 80 && telemetryRequests == 0; attempt++) {
        await tester.pump(const Duration(milliseconds: 100));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(find.text(package.name), findsOneWidget);
      expect(find.textContaining('Não foi possível abrir este dashboard'),
          findsNothing);
      expect(telemetryRequests, greaterThan(0),
          reason:
              'the exported JavaScript should load and request live Core telemetry');

      final controller = await controllerReady.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () =>
            throw TestFailure('Dashboard WebView controller was not created.'),
      );
      Future<Map<String, Object?>> domSnapshot() async {
        final raw = await controller.evaluateJavascript(source: '''
          JSON.stringify({
            readout: document.querySelector('[data-dashboard-readout="display-voltage"]')?.textContent ?? '',
            trend: document.querySelector('[data-dashboard-trend="trend-voltage"]')?.getAttribute('points') ?? '',
            status: document.querySelector('.dashboard-status')?.textContent ?? ''
          })
        ''');
        if (raw is! String) return const {};
        return Map<String, Object?>.from(jsonDecode(raw) as Map);
      }

      Map<String, Object?> rendered = const {};
      for (var attempt = 0; attempt < 60; attempt++) {
        rendered = await domSnapshot();
        if (rendered['readout'] == '5.00 V' &&
            (rendered['trend'] as String? ?? '').isNotEmpty) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(rendered['readout'], '5.00 V',
          reason: 'WebView DOM should display the live Core value');
      final initialTrend = rendered['trend'] as String;
      expect(initialTrend, isNotEmpty,
          reason: 'WebView DOM should contain a rendered trend point');

      final selectorChanged = await controller.evaluateJavascript(source: '''
        (() => {
          const selector = document.querySelector('select.dashboard-control');
          if (!selector || selector.options.length < 2) return false;
          selector.value = 'Red';
          selector.dispatchEvent(new Event('change', { bubbles: true }));
          return true;
        })()
      ''');
      expect(selectorChanged, isTrue,
          reason: 'the exported enum binding should render as a ComboBox');
      final enumParameter = parameterBindings.entries
          .firstWhere((entry) =>
              (entry.value as Map)['componentId'] == 'mode-indicator')
          .key as String;
      Object? selectedMode;
      for (var attempt = 0; attempt < 20; attempt++) {
        try {
          final parameters = await bridge.handle(DashboardBridgeRequest(
            sessionId: bridge.sessionId,
            requestId: 'enum-read-$attempt',
            type: 'parameters.get',
            payload: const {},
          )) as Map;
          selectedMode = parameters[enumParameter];
        } catch (_) {
          // Core may defer property reads while a simulation step is active.
        }
        if (selectedMode == 'Red') break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(selectedMode, 'Red',
          reason:
              'the ComboBox change should travel through the bridge and update the whitelisted Core enum property');
      await expectLater(
        bridge.handle(DashboardBridgeRequest(
          sessionId: bridge.sessionId,
          requestId: 'enum-denied',
          type: 'parameters.set',
          payload: {'name': enumParameter, 'value': 'UnlistedMode'},
        )),
        throwsFormatException,
      );
      await bridge.handle(DashboardBridgeRequest(
        sessionId: bridge.sessionId,
        requestId: 'enum-reset',
        type: 'simulation.reset',
        payload: {},
      ));
      final resetParameters = await bridge.handle(DashboardBridgeRequest(
        sessionId: bridge.sessionId,
        requestId: 'enum-after-reset',
        type: 'parameters.get',
        payload: {},
      )) as Map;
      expect(resetParameters[enumParameter], 'Yellow',
          reason:
              'reset should discard transient ComboBox changes and restore the package value');

      await bridge.handle(DashboardBridgeRequest(
        sessionId: bridge.sessionId,
        requestId: 'step-authorized',
        type: 'simulation.step',
        payload: const {},
      ));

      final sliderLatencyMs = <int>[];
      var previousTrend = initialTrend;
      Future<int> moveSliderAndMeasure(int target) async {
        final stopwatch = Stopwatch()..start();
        final dispatched = await controller.evaluateJavascript(source: '''
          (() => {
            const slider = document.querySelector('.dashboard-control[type="range"]');
            if (!slider) return false;
            slider.value = '$target';
            slider.dispatchEvent(new Event('input', { bubbles: true }));
            return true;
          })()
        ''');
        expect(dispatched, isTrue,
            reason: 'the packaged dashboard should expose its range control');
        for (var attempt = 0; attempt < 100; attempt++) {
          rendered = await domSnapshot();
          if (rendered['readout'] == '${target.toStringAsFixed(2)} V') break;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        stopwatch.stop();
        expect(rendered['readout'], '${target.toStringAsFixed(2)} V',
            reason:
                'the slider update must reach the Core and appear in the WebView DOM');
        for (var attempt = 0;
            attempt < 100 && rendered['trend'] == previousTrend;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          rendered = await domSnapshot();
        }
        expect(rendered['trend'], isNot(previousTrend),
            reason:
                'the trend polyline must change with each accepted slider value');
        previousTrend = rendered['trend'] as String;
        return stopwatch.elapsedMilliseconds;
      }

      for (final target in [8, 7, 9, 6, 10, 4, 11, 5, 8, 7]) {
        sliderLatencyMs.add(await moveSliderAndMeasure(target));
      }
      final writesBeforeBurst = parameterWriteRequests;
      final burstEvents = await controller.evaluateJavascript(source: '''
        (() => {
          const slider = document.querySelector('.dashboard-control[type="range"]');
          if (!slider) return 0;
          for (let i = 0; i < 60; i++) {
            slider.value = i === 59 ? '9' : String(4 + (i % 7));
            slider.dispatchEvent(new Event('input', { bubbles: true }));
          }
          return 60;
        })()
      ''');
      expect(burstEvents, 60);
      for (var attempt = 0; attempt < 100; attempt++) {
        rendered = await domSnapshot();
        if (rendered['readout'] == '9.00 V') break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(rendered['readout'], '9.00 V',
          reason:
              'the latest input in a burst must reach the live Core and render');
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final burstCoreWrites = parameterWriteRequests - writesBeforeBurst;
      expect(burstCoreWrites, lessThanOrEqualTo(2),
          reason:
              'rapid slider input should coalesce to one in-flight and one latest-value write');

      final sustainedRates = <Map<String, Object?>>[];
      final processTreeSamples = <Map<String, Object?>>[];
      var observedSnapshotFallback = false;
      final configuredSoakDurationMs =
          int.tryParse(Platform.environment['LASEC_DASHBOARD_SOAK_MS'] ?? '');
      for (final rate in [10, 30, 60]) {
        final soakDurationMs =
            configuredSoakDurationMs ?? (rate == 60 ? 60000 : 20000);
        final finalTarget = switch (rate) { 10 => 6, 30 => 8, _ => 9 };
        final writesBeforeRate = parameterWriteRequests;
        final telemetryBeforeRate = telemetryRequests;
        final telemetrySuccessesBeforeRate = telemetrySuccesses;
        final telemetryFailuresBeforeRate = telemetryFailures;
        final latencyIndex = parameterWriteLatencyMs.length;
        final telemetryMetricsBeforeRaw = await controller.evaluateJavascript(
            source: 'JSON.stringify(window.__lazecTelemetryMetrics ?? {})');
        final telemetryMetricsBefore = telemetryMetricsBeforeRaw is String
            ? Map<String, Object?>.from(
                jsonDecode(telemetryMetricsBeforeRaw) as Map)
            : const <String, Object?>{};
        final started = await controller.evaluateJavascript(source: '''
          (() => {
            const slider = document.querySelector('.dashboard-control[type="range"]');
            const root = document.querySelector('#dashboard');
            const readout = document.querySelector('[data-dashboard-readout="display-voltage"]');
            if (!slider || !root || !readout) return false;
            const intervalMs = ${1000 / rate};
            const finalTarget = $finalTarget;
            window.__lazecRateMetrics = { events: 0, visibleChanges: 0, trendMutations: 0 };
            let previousText = readout.textContent;
            const observer = new MutationObserver(() => {
              const current = readout.textContent;
              if (current !== previousText) {
                window.__lazecRateMetrics.visibleChanges++;
                previousText = current;
              }
            });
            observer.observe(root, { subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ['points'] });
            const trendObserver = new MutationObserver(records => {
              window.__lazecRateMetrics.trendMutations += records.filter(record =>
                record.target.closest?.('[data-dashboard-trend-layer]')).length;
            });
            trendObserver.observe(root, { childList: true, subtree: true });
            const endAt = performance.now() + $soakDurationMs;
            const dispatch = value => {
              slider.value = String(value);
              slider.dispatchEvent(new Event('input', { bubbles: true }));
              window.__lazecRateMetrics.events++;
            };
            let index = 0;
            window.__lazecRateTimer = setInterval(() => {
              if (performance.now() >= endAt) {
                clearInterval(window.__lazecRateTimer);
                observer.disconnect();
                trendObserver.disconnect();
                dispatch(finalTarget);
                return;
              }
              dispatch(4 + (index++ % 7));
            }, intervalMs);
            return true;
          })()
        ''');
        expect(started, isTrue,
            reason:
                'the sustained input probe should attach to the real runtime controls');
        final soakClock = Stopwatch()..start();
        final phaseProcessSamples = <Map<String, Object?>>[
          {
            ...await _captureProcessTreeMetrics(),
            'elapsedMs': 0,
          },
        ];
        while (soakClock.elapsedMilliseconds < soakDurationMs) {
          await Future<void>.delayed(Duration(
              milliseconds: soakDurationMs < 10000 ? soakDurationMs : 10000));
          phaseProcessSamples.add({
            ...await _captureProcessTreeMetrics(),
            'elapsedMs': soakClock.elapsedMilliseconds,
          });
        }
        processTreeSamples.addAll(phaseProcessSamples.map((sample) => {
              ...sample,
              'requestedHz': rate,
            }));
        await Future<void>.delayed(const Duration(milliseconds: 500));
        Map<String, Object?> rateDom = const {};
        for (var attempt = 0; attempt < 80; attempt++) {
          rateDom = await domSnapshot();
          if (rateDom['readout'] == '${finalTarget.toStringAsFixed(2)} V') {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(rateDom['readout'], '${finalTarget.toStringAsFixed(2)} V',
            reason: 'the latest value should render after the $rate Hz load');
        final rateEventsRaw = await controller.evaluateJavascript(
            source: 'window.__lazecRateMetrics?.events ?? 0');
        final visibleChangesRaw = await controller.evaluateJavascript(
            source: 'window.__lazecRateMetrics?.visibleChanges ?? 0');
        final trendMutationsRaw = await controller.evaluateJavascript(
            source: 'window.__lazecRateMetrics?.trendMutations ?? 0');
        final telemetryMetricsAfterRaw = await controller.evaluateJavascript(
            source: 'JSON.stringify(window.__lazecTelemetryMetrics ?? {})');
        final telemetryMetricsAfter = telemetryMetricsAfterRaw is String
            ? Map<String, Object?>.from(
                jsonDecode(telemetryMetricsAfterRaw) as Map)
            : const <String, Object?>{};
        final rateEvents = (rateEventsRaw as num).toInt();
        final visibleChanges = (visibleChangesRaw as num).toInt();
        final trendMutations = (trendMutationsRaw as num).toInt();
        final rateWrites = parameterWriteRequests - writesBeforeRate;
        final rateTelemetryRequests = telemetryRequests - telemetryBeforeRate;
        final rateTelemetrySuccesses =
            telemetrySuccesses - telemetrySuccessesBeforeRate;
        final rateTelemetryFailures =
            telemetryFailures - telemetryFailuresBeforeRate;
        final rateLatencies =
            parameterWriteLatencyMs.skip(latencyIndex).toList()..sort();
        final firstProcessSample = phaseProcessSamples.first;
        final lastProcessSample = phaseProcessSamples.last;
        final processElapsedSeconds =
            (lastProcessSample['elapsedMs'] as num).toDouble() / 1000;
        final processCpuDeltaSeconds =
            ((lastProcessSample['cpuSeconds'] as num) -
                    (firstProcessSample['cpuSeconds'] as num))
                .toDouble();
        final processCpuPercentOfOneCore = processElapsedSeconds > 0 &&
                processElapsedSeconds.isFinite &&
                processCpuDeltaSeconds.isFinite
            ? processCpuDeltaSeconds / processElapsedSeconds * 100
            : 0.0;
        final workingSetValues = phaseProcessSamples
            .map((sample) => (sample['workingSetBytes'] as num).toDouble())
            .toList();
        final privateBytesValues = phaseProcessSamples
            .map((sample) => (sample['privateBytes'] as num).toDouble())
            .toList();
        final coreSamplesGenerated =
            ((telemetryMetricsAfter['coreSamplesGenerated'] as num?) ?? 0) -
                ((telemetryMetricsBefore['coreSamplesGenerated'] as num?) ?? 0);
        final coreSamplesEvicted =
            ((telemetryMetricsAfter['coreSamplesEvicted'] as num?) ?? 0) -
                ((telemetryMetricsBefore['coreSamplesEvicted'] as num?) ?? 0);
        final coreSamplesCleared =
            ((telemetryMetricsAfter['coreSamplesCleared'] as num?) ?? 0) -
                ((telemetryMetricsBefore['coreSamplesCleared'] as num?) ?? 0);
        final coreHistoryClockRewinds =
            ((telemetryMetricsAfter['coreHistoryClockRewinds'] as num?) ?? 0) -
                ((telemetryMetricsBefore['coreHistoryClockRewinds'] as num?) ??
                    0);
        final coreHistoryExplicitResets =
            ((telemetryMetricsAfter['coreHistoryExplicitResets'] as num?) ??
                    0) -
                ((telemetryMetricsBefore['coreHistoryExplicitResets']
                        as num?) ??
                    0);
        final coreSamplesReceived =
            ((telemetryMetricsAfter['coreSamplesReceived'] as num?) ?? 0) -
                ((telemetryMetricsBefore['coreSamplesReceived'] as num?) ?? 0);
        final snapshotFallbacks =
            ((telemetryMetricsAfter['snapshotFallbacks'] as num?) ?? 0) -
                ((telemetryMetricsBefore['snapshotFallbacks'] as num?) ?? 0);
        observedSnapshotFallback = observedSnapshotFallback || snapshotFallbacks > 0;
        if (snapshotFallbacks > 0) {
          // The legacy installed Core exposes current channel values but no
          // timestamped samples or retention counters. Validate its live
          // snapshot path and visible chart updates without inventing Core
          // sample metrics that this binary cannot provide.
          expect(trendMutations, greaterThan(0),
              reason: 'legacy snapshots should still update the live trend');
          expect((rateDom['status'] as String? ?? '').contains('snapshots do Core'), isTrue,
              reason: 'legacy telemetry mode should be visible in the Dashboard');
        } else {
          expect(coreSamplesGenerated, greaterThan(0),
              reason:
                  'the Core must publish its actual Oscope generation counter');
          // Ring overwrites and clears describe retention, not stream delivery:
          // an old sample may already have been delivered before the ring evicts
          // it, so adding those counters to received would double-count it.
          expect(
              coreSamplesGenerated, greaterThanOrEqualTo(coreSamplesReceived),
              reason:
                  'Core generation cannot be lower than unique samples delivered: gen=$coreSamplesGenerated rec=$coreSamplesReceived evicted=$coreSamplesEvicted cleared=$coreSamplesCleared');
          expect(
              coreSamplesCleared, greaterThanOrEqualTo(coreHistoryClockRewinds),
              reason:
                  'each recorded simulation clock rewind must clear at least one retained sample');
        }
        sustainedRates.add({
          'requestedHz': rate,
          'durationMs': soakDurationMs,
          'eventsDispatched': rateEvents,
          'coreWrites': rateWrites,
          'coalescedEvents': rateEvents - rateWrites,
          'coreOutputRequests': rateTelemetryRequests,
          'coreOutputSnapshotsDelivered': rateTelemetrySuccesses,
          'coreOutputRequestFailures': rateTelemetryFailures,
          'visibleReadoutChanges': visibleChanges,
          'renderedTrendMutations': trendMutations,
          'coreSamplesGenerated': coreSamplesGenerated,
          'coreSamplesEvicted': coreSamplesEvicted,
          'coreSamplesCleared': coreSamplesCleared,
          'coreHistoryClockRewinds': coreHistoryClockRewinds,
          'coreHistoryExplicitResets': coreHistoryExplicitResets,
          'coreSamplesReceived': coreSamplesReceived,
          'samplesInferredDropped':
              ((telemetryMetricsAfter['samplesInferredDropped'] as num?) ?? 0) -
                  ((telemetryMetricsBefore['samplesInferredDropped'] as num?) ??
                      0),
          'chartSamplesApplied':
              ((telemetryMetricsAfter['chartSamplesApplied'] as num?) ?? 0) -
                  ((telemetryMetricsBefore['chartSamplesApplied'] as num?) ??
                      0),
          'snapshotFallbacks': snapshotFallbacks,
          'maximumConcurrentOutputRequests': maxTelemetryInFlight,
          'processResources': {
            'sampleCount': phaseProcessSamples.length,
            'wallSeconds': processElapsedSeconds,
            'processTreeCpuSeconds': processCpuDeltaSeconds,
            'processTreeCpuPercentOfOneCore': processCpuPercentOfOneCore,
            'workingSetBytesMin':
                workingSetValues.reduce((a, b) => a < b ? a : b),
            'workingSetBytesMax':
                workingSetValues.reduce((a, b) => a > b ? a : b),
            'privateBytesMin':
                privateBytesValues.reduce((a, b) => a < b ? a : b),
            'privateBytesMax':
                privateBytesValues.reduce((a, b) => a > b ? a : b),
          },
          'parameterWriteLatencyMs': {
            'sampleCount': rateLatencies.length,
            'p50': _percentile(rateLatencies, 0.50),
            'p95': _percentile(rateLatencies, 0.95),
            'p99': _percentile(rateLatencies, 0.99),
            'max': rateLatencies.isEmpty ? 0 : rateLatencies.last,
          },
          'finalValueVisible': rateDom['readout'],
        });
      }
      final status = await controller.evaluateJavascript(
          source:
              "document.querySelector('.dashboard-status')?.textContent ?? ''");
      if (observedSnapshotFallback) {
        expect(status, contains('snapshots do Core'),
            reason: 'legacy telemetry warning must remain visible');
      } else {
        expect(status, isEmpty,
            reason:
                'transient Core startup polling must clear after live telemetry resumes');
      }

      final screenshot = await controller.takeScreenshot();
      expect(screenshot, isNotNull,
          reason: 'WebView2 should capture its rendered surface');
      final capture = File('build/dashboard-runtime-webview.png');
      await capture.parent.create(recursive: true);
      await capture.writeAsBytes(screenshot!);
      final orderedLatencies = [...sliderLatencyMs]..sort();
      final metrics = {
        'packageId': package.packageId,
        'authoringToolVersion':
            (package.manifest['authoringTool'] as Map?)?['version'],
        'coreStartupMs': coreStartup.elapsedMilliseconds,
        'sliderUpdateTargets': sliderLatencyMs.length,
        'renderedUpdates': sliderLatencyMs.length,
        'sequentialMissedUpdates': 0,
        'burstInputEvents': burstEvents,
        'burstCoreWrites': burstCoreWrites,
        'burstCoalescedEvents': (burstEvents as num).toInt() - burstCoreWrites,
        'sustainedInputRates': sustainedRates,
        'processTreeSamples': processTreeSamples,
        'processTreeSampling':
            'Windows Get-CimInstance descendants of the SlideFlow process; CPU is cumulative process CPU time, memory is summed working set/private bytes',
        'sliderToVisibleReadoutMs': {
          'samples': sliderLatencyMs,
          'p50': _percentile(orderedLatencies, 0.50),
          'p95': _percentile(orderedLatencies, 0.95),
        },
        'measurement':
            'single local fixture, one Windows machine, WebView DOM readback',
      };
      await File('build/dashboard-runtime-metrics.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(metrics));
    } finally {
      try {
        await tester.pumpWidget(const SizedBox.shrink()).timeout(
              const Duration(seconds: 30),
              onTimeout: () => throw TestFailure(
                  'WebView2 did not finish disposing within 30 seconds.'),
            );
      } finally {
        await bridge.close().timeout(
              const Duration(seconds: 30),
              onTimeout: () => throw TestFailure(
                  'Dashboard Core bridge did not close within 30 seconds.'),
            );
      }
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}

int _percentile(List<int> sortedValues, double percentile) {
  if (sortedValues.isEmpty) return 0;
  final index = (sortedValues.length * percentile).ceil() - 1;
  return sortedValues[index.clamp(0, sortedValues.length - 1)];
}
