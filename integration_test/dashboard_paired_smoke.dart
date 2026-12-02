import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/dashboard_runtime_bridge.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_session.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/presentation_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/presentation_window_bridge.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/project_store.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/public_display_placement.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/document_player.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/public_presentation_app.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

Future<void> _log(String message) async {
  final file = File('build/dashboard-paired-smoke.log');
  await file.parent.create(recursive: true);
  await file.writeAsString(
    '${DateTime.now().toIso8601String()} $message\n',
    mode: FileMode.append,
    flush: true,
  );
}

Future<bool> _hasInstalledCore() async {
  final userProfile = Platform.environment['USERPROFILE'];
  if (userProfile == null) return false;
  final extensions = Directory('$userProfile\\.vscode\\extensions');
  if (!await extensions.exists()) return false;
  await for (final entry in extensions.list(followLinks: false)) {
    if (entry is! Directory ||
        !entry.path.toLowerCase().contains('josuemoraisgh.lasecsimul-')) {
      continue;
    }
    if (await File(
      '${entry.path}\\bundled\\core\\build\\Release\\lasecsimul-core.exe',
    ).exists()) {
      return true;
    }
  }
  return false;
}

Future<void> main([List<String> arguments = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (arguments.isNotEmpty && arguments.first == 'multi_window') {
    DartPluginRegistrant.ensureInitialized();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final config = jsonDecode(arguments[2]) as Map;
    final encoded = await LocalPresentationProjectStore(
      config['presentationId'] as String,
    ).read();
    if (encoded != null) {
      final childDocument = PresentationPackage().decode(base64Decode(encoded));
      await _log(
        'Audience load check: activities=${childDocument.metadata.activities.length} '
        'resources=${childDocument.dashboardPackages.keys.length} '
        'slideIds=${childDocument.slides.map((slide) => slide.id).toList()} '
        'activityIds=${childDocument.metadata.activities.map((item) => item.id).toList()}',
      );
    } else {
      await _log('Audience load check: project key missing');
    }
    runApp(PublicPresentationApp(
      presentationId: config['presentationId'] as String,
      displayId: config['displayId'] as String,
      displayBounds: Rect.fromLTWH(
        (config['bounds'][0] as num).toDouble(),
        (config['bounds'][1] as num).toDouble(),
        (config['bounds'][2] as num).toDouble(),
        (config['bounds'][3] as num).toDouble(),
      ),
      quizServerUrl: '',
      onDashboardControllerAvailable: _captureAudienceWebView,
    ));
    return;
  }

  await windowManager.ensureInitialized();
  if (Platform.environment['LAZEC_SMOKE_NO_CHILD'] == '1') {
    runApp(const MaterialApp(
      home: Scaffold(body: Center(child: Text('Native shutdown baseline'))),
    ));
    await Future<void>.delayed(const Duration(seconds: 3));
    await _log('Closing primary smoke window without a secondary engine');
    await windowManager.close();
    return;
  }
  await _log('Primary engine booting');
  final core = await _hasInstalledCore();
  await _log('Installed Core discovery completed: $core');
  if (!core) {
    await _log('Installed Core fixture not found');
    runApp(const MaterialApp(
      home: Scaffold(
          body: Center(child: Text('Installed LasecSimul Core not found'))),
    ));
    return;
  }

  final displays = await screenRetriever.getAllDisplays();
  await _log('Display discovery completed: ${displays.length}');
  if (displays.length < 2) {
    await _log('Second display not found');
    runApp(const MaterialApp(
      home: Scaffold(body: Center(child: Text('Connect a second display'))),
    ));
    return;
  }
  final primary = await screenRetriever.getPrimaryDisplay();
  await _log('Primary display discovery completed: ${primary.id}');
  final placement = choosePublicDisplay(displays, primary, '');
  final fixturePath = Platform.environment['LAZEC_DASHBOARD_SMOKE_FIXTURE'] ??
      'integration_test/fixtures/lasecsimul-core-dashboard.lazecdashboard';
  final skipDashboard =
      Platform.environment['LAZEC_SMOKE_SKIP_DASHBOARD'] == '1';
  final packageBytes = skipDashboard ? <int>[] : await File(fixturePath).readAsBytes();
  await _log(skipDashboard
      ? 'Dashboard fixture skipped for native window teardown isolation'
      : 'Dashboard fixture read: ${packageBytes.length} bytes');
  final pptxPath = Platform.environment['LAZEC_DASHBOARD_SMOKE_PPTX'] ??
      'assets/blank_presentation.pptx';
  final pptx = await File(pptxPath).readAsBytes();
  final source = PptxParser().parse(pptx);
  final bus = PresentationCommandBus(
    PresentationDocument.fromPresentation(source),
  );
  if (!skipDashboard) {
    final imported = PresentationTools(bus).call('dashboard.import', {
      'slideId': bus.document.slides.single.id,
      'base64': base64Encode(packageBytes),
    });
    if (imported['ok'] != true) {
      throw StateError('Dashboard import failed: $imported');
    }
  }
  bus.execute(PresentationCommand('presentation.createSlide', {}));

  final session = PresentationSession(bus.document);
  final persisted =
      PresentationPackage().decode(PresentationPackage().encode(bus.document));
  await _log(
    'Round-trip check: activities=${persisted.metadata.activities.length} '
    'resources=${persisted.dashboardPackages.keys.length} '
    'slideIds=${persisted.slides.map((slide) => slide.id).toList()} '
    'activityIds=${persisted.metadata.activities.map((item) => item.id).toList()}',
  );
  final presentationId =
      'dashboard-paired-smoke-${DateTime.now().microsecondsSinceEpoch}';
  await LocalPresentationProjectStore(presentationId).write(
    base64Encode(PresentationPackage().encode(bus.document)),
  );
  final commands = DashboardPresentationCommandBus();
  final bridge = PresentationWindowBridge(
    session,
    onClose: () async {},
    onDashboardCommand: commands.dispatch,
  );
  await bridge.attach();
  runApp(MaterialApp(
    home: DocumentPlayer(
      document: bus.document,
      presenterMode: true,
      pairedWindow: true,
      session: session,
      dashboardCommandBus: commands,
      onDashboardCommand: bridge.sendDashboardCommand,
    ),
  ));

  await _log('Opening audience window on ${placement.displayId}');
  await PresentationWindowBridge.openPublicWindow(
    presentationId: presentationId,
    displayId: placement.displayId,
    displayBounds: placement.bounds,
  );

  if (skipDashboard) {
    await _log('Non-Dashboard audience window opened; waiting before close');
    await Future<void>.delayed(const Duration(seconds: 5));
    await bridge.closePeer();
    await _log('Non-Dashboard audience close acknowledged');
    await Future<void>.delayed(const Duration(seconds: 2));
    final remainingWindows = await WindowController.getAll();
    await _log('Native teardown probe windows remaining=${remainingWindows.length}');
    if (remainingWindows.length != 1) {
      throw StateError('Audience engine remained registered after close.');
    }
    await bridge.detach();
    session.dispose();
    await _log('Closing primary smoke window after audience close');
    await windowManager.close();
    return;
  }

  final dashboardActivity = bus.document.metadata.activities
      .firstWhere((activity) => activity.type == 'dashboard');
  final command = DashboardPresentationCommand(
    action: 'start',
    activityId: dashboardActivity.id,
    slideId: dashboardActivity.slideId,
  );
  Object? response;
  Object? lastError;
  for (var attempt = 0; attempt < 60; attempt++) {
    try {
      response = await bridge
          .sendDashboardCommand(command)
          .timeout(const Duration(seconds: 4));
      break;
    } catch (error) {
      lastError = error;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }
  if (response == true) lastError = null;
  await _log('Audience start response=$response error=$lastError');
  if (response != true) {
    throw StateError('Audience Dashboard start failed: $lastError');
  }
  unawaited(_runControlProbe(bridge, command));
}

Future<void> _captureAudienceWebView(InAppWebViewController controller) async {
  await Future<void>.delayed(const Duration(milliseconds: 1400));
  try {
    final screenshot = await controller.takeScreenshot();
    if (screenshot == null || screenshot.isEmpty) {
      await _log('Audience WebView screenshot was empty');
      return;
    }
    final file = File('build/dashboard-paired-webview.png');
    await file.writeAsBytes(screenshot, flush: true);
    await _log(
        'Audience WebView screenshot captured (${screenshot.length} bytes)');
  } catch (error) {
    await _log('Audience WebView screenshot failed: $error');
  }
}

Future<void> _runControlProbe(
  PresentationWindowBridge bridge,
  DashboardPresentationCommand start,
) async {
  await Future<void>.delayed(const Duration(seconds: 10));
  for (final action in ['pause', 'reset', 'stop']) {
    try {
      final result = await bridge.sendDashboardCommand(
        DashboardPresentationCommand(
          action: action,
          activityId: start.activityId,
          slideId: start.slideId,
        ),
      );
      await _log('$action response=$result');
    } catch (error) {
      await _log('$action error=$error');
    }
  }
  bridge.session.jumpTo(1);
  await Future<void>.delayed(const Duration(milliseconds: 500));
  try {
    await bridge.sendDashboardCommand(start);
    await _log('stale slide command unexpectedly succeeded');
  } catch (error) {
    await _log('slide navigation rejected stale Dashboard command: $error');
  }
  bridge.session.jumpTo(0);
  await Future<void>.delayed(const Duration(milliseconds: 500));
  try {
    final restarted = await bridge.sendDashboardCommand(start);
    await _log('restart response=$restarted');
    final stopped = await bridge.sendDashboardCommand(
      DashboardPresentationCommand(
        action: 'stop',
        activityId: start.activityId,
        slideId: start.slideId,
      ),
    );
    await _log('final stop response=$stopped');
  } catch (error) {
    await _log('restart/stop error=$error');
  }
  await _log('Control and slide navigation probe completed');
  await bridge.closePeer();
  await Future<void>.delayed(const Duration(milliseconds: 250));
  final remainingWindows = await WindowController.getAll();
  await _log('Audience engine teardown completed; windows remaining=${remainingWindows.length}');
  if (remainingWindows.length != 1) {
    throw StateError('Audience engine remained registered after close.');
  }
  await bridge.detach();
  bridge.session.dispose();
  await _log('Audience peer closed; closing the primary smoke window');
  await windowManager.close();
}
