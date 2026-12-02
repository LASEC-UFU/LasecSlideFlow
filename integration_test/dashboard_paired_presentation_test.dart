import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/dashboard_runtime_bridge.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_session.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/presentation_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/presentation_window_bridge.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/public_display_placement.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/project_store.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/dashboard_runtime_view.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/document_player.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

Future<bool> _hasInstalledCore() async {
  final profile = Platform.environment['USERPROFILE'];
  if (profile == null) return false;
  final extensions = Directory('$profile\\.vscode\\extensions');
  if (!await extensions.exists()) return false;
  await for (final entry in extensions.list(followLinks: false)) {
    if (entry is! Directory ||
        !entry.path
            .split(Platform.pathSeparator)
            .last
            .toLowerCase()
            .startsWith('josuemoraisgh.lasecsimul-')) {
      continue;
    }
    for (final relative in [
      'bundled\\core\\build\\Release\\lasecsimul-core.exe',
      'bundled\\core\\build\\RelWithDebInfo\\lasecsimul-core.exe',
      'bundled\\core\\build\\Debug\\lasecsimul-core.exe',
      'bundled\\core\\build\\lasecsimul-core.exe',
    ]) {
      if (await File('${entry.path}\\$relative').exists()) return true;
    }
  }
  return false;
}

Future<void> _runPublicPeer(List<String> arguments) async {
  if (arguments.length < 3 || arguments[0] != 'multi_window') return;
  final config = jsonDecode(arguments[2]);
  if (config is! Map || config['role'] != 'publicPresentation') return;
  WidgetsFlutterBinding.ensureInitialized();
  await Future<void>.delayed(const Duration(milliseconds: 120));
  await windowManager.ensureInitialized();
  final bounds = config['bounds'] as List;
  await windowManager.setBounds(Rect.fromLTWH(
    (bounds[0] as num).toDouble(),
    (bounds[1] as num).toDouble(),
    (bounds[2] as num).toDouble(),
    (bounds[3] as num).toDouble(),
  ));
  await windowManager.setFullScreen(true);

  final presentationId = config['presentationId'] as String;
  final encoded = await LocalPresentationProjectStore(presentationId).read();
  if (encoded == null) throw StateError('Missing paired test presentation.');
  final document = PresentationPackage().decode(base64Decode(encoded));
  final session = PresentationSession(document);
  final commands = DashboardPresentationCommandBus();
  final bridge = PresentationWindowBridge(
    session,
    onClose: () => windowManager.close(),
    onDashboardCommand: commands.dispatch,
  );
  await bridge.attach();
  final playerKey = GlobalKey();
  final controller = await WindowController.fromCurrentEngine();
  await controller.setWindowMethodHandler((call) async {
    if (call.method == 'test.dashboardState') {
      var dashboardWidget = false;
      var presentationMode = false;
      var webViewWidget = false;
      void inspect(Element element) {
        final widget = element.widget;
        if (widget is DashboardRuntimeView) {
          dashboardWidget = true;
          presentationMode = widget.presentationMode;
        }
        if (widget is InAppWebView) webViewWidget = true;
        element.visitChildren(inspect);
      }

      final element = playerKey.currentContext;
      element?.visitChildElements(inspect);
      return {
        'dashboardWidget': dashboardWidget,
        'presentationMode': presentationMode,
        'webViewWidget': webViewWidget,
        'presenterOnPublic': session.presenterOnPublic,
      };
    }
    if (call.method == 'test.presenterCommand' && call.arguments is Map) {
      final args = Map<Object?, Object?>.from(call.arguments as Map);
      return bridge.sendDashboardCommand(DashboardPresentationCommand(
        action: args['action'] as String,
        activityId: args['activityId'] as String,
        slideId: args['slideId'] as String,
      ));
    }
    return null;
  });
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    home: DocumentPlayer(
      key: playerKey,
      document: document,
      audienceMode: true,
      session: session,
      dashboardCommandBus: commands,
      onDashboardCommand: bridge.sendDashboardCommand,
      onExit: () => bridge.closePeer(),
    ),
  ));
  await controller.show();
}

void main([List<String> arguments = const []]) {
  // desktop_multi_window starts a new engine with this test entrypoint. Route
  // that engine into a small peer host using the production presentation
  // bridge/player; the primary engine continues to run the integration test.
  if (arguments.isNotEmpty && arguments.first == 'multi_window') {
    _runPublicPeer(arguments);
    return;
  }

  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'paired presentation runs and unloads a Dashboard across the public display',
    (tester) async {
      if (!Platform.isWindows) {
        markTestSkipped('Requires Windows.');
        return;
      }
      final displays = await screenRetriever.getAllDisplays();
      if (displays.length < 2) {
        markTestSkipped('Requires two active Windows displays.');
        return;
      }
      if (!await _hasInstalledCore()) {
        markTestSkipped('Requires the installed LasecSimul Core.');
        return;
      }

      final primary = await screenRetriever.getPrimaryDisplay();
      final placement = choosePublicDisplay(displays, primary, '');
      final packageBytes = await File(
        'integration_test/fixtures/lasecsimul-core-dashboard.lazecdashboard',
      ).readAsBytes();
      final pptx = await File('assets/blank_presentation.pptx').readAsBytes();
      final presentation =
          PresentationDocument.fromPresentation(PptxParser().parse(pptx));
      final bus = PresentationCommandBus(presentation);
      final imported = PresentationTools(bus).call('dashboard.import', {
        'slideId': bus.document.slides.single.id,
        'base64': base64Encode(packageBytes),
      });
      expect(imported['ok'], isTrue, reason: '$imported');

      final session = PresentationSession(bus.document);
      final presentationId =
          'paired-dashboard-${DateTime.now().microsecondsSinceEpoch}';
      await LocalPresentationProjectStore(presentationId).write(
        base64Encode(PresentationPackage().encode(bus.document)),
      );
      final commands = DashboardPresentationCommandBus();
      final bridge = PresentationWindowBridge(
        session,
        onDashboardCommand: commands.dispatch,
      );
      await bridge.attach();
      WindowController? publicWindow;
      final activityId = bus.document.metadata.activities.single.id;
      final slideId = bus.document.slides.single.id;
      Future<Object?> command(String action) =>
          bridge.sendDashboardCommand(DashboardPresentationCommand(
            action: action,
            activityId: activityId,
            slideId: slideId,
          ));
      try {
        await tester.pumpWidget(MaterialApp(
          home: DocumentPlayer(
            document: bus.document,
            presenterMode: true,
            pairedWindow: true,
            session: session,
            dashboardCommandBus: commands,
            onDashboardCommand: bridge.sendDashboardCommand,
          ),
        ));
        publicWindow = await PresentationWindowBridge.openPublicWindow(
          presentationId: presentationId,
          displayId: placement.displayId,
          displayBounds: placement.bounds,
        );

        Object? peerDiagnostic;
        try {
          peerDiagnostic = await publicWindow
              .invokeMethod<Object?>('test.dashboardState')
              .timeout(const Duration(seconds: 3));
        } catch (error) {
          peerDiagnostic = error;
        }

        Object? result;
        Object? lastCommandError;
        for (var attempt = 0; attempt < 80; attempt++) {
          try {
            result = await command('start').timeout(const Duration(seconds: 3));
            break;
          } catch (error) {
            lastCommandError = error;
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
        }
        expect(result, isTrue,
            reason:
                'The public window did not start Core: $lastCommandError; peer=$peerDiagnostic');
        Map<Object?, Object?> publicState = {};
        for (var attempt = 0; attempt < 80; attempt++) {
          final state = await publicWindow.invokeMethod<Object?>(
            'test.dashboardState',
          );
          if (state is Map) publicState = Map<Object?, Object?>.from(state);
          if (publicState['webViewWidget'] == true) break;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(publicState['dashboardWidget'], isTrue, reason: '$publicState');
        expect(publicState['presentationMode'], isTrue, reason: '$publicState');
        expect(publicState['webViewWidget'], isTrue, reason: '$publicState');
        expect(await command('pause'), isTrue);
        expect(await command('reset'), isTrue);

        // Changing roles closes the public runtime and moves presenter control
        // to the other engine. Ask the public presenter to start again; the
        // command must now start the runtime in the primary audience window.
        session.togglePresenterDisplay();
        Map<Object?, Object?> roleState = {};
        for (var attempt = 0; attempt < 40; attempt++) {
          final state = await publicWindow.invokeMethod<Object?>(
            'test.dashboardState',
          );
          if (state is Map) roleState = Map<Object?, Object?>.from(state);
          if (roleState['presenterOnPublic'] == true) break;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(roleState['presenterOnPublic'], isTrue, reason: '$roleState');
        expect(roleState['dashboardWidget'], isFalse, reason: '$roleState');
        expect(
          await publicWindow.invokeMethod<Object?>('test.presenterCommand', {
            'action': 'start',
            'activityId': activityId,
            'slideId': slideId,
          }),
          isTrue,
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(DashboardRuntimeView), findsOneWidget);
        expect(
          await publicWindow.invokeMethod<Object?>('test.presenterCommand', {
            'action': 'stop',
            'activityId': activityId,
            'slideId': slideId,
          }),
          isTrue,
        );
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byType(DashboardRuntimeView), findsNothing);
      } finally {
        try {
          if (session.presenterOnPublic && publicWindow != null) {
            await publicWindow.invokeMethod<Object?>('test.presenterCommand', {
              'action': 'stop',
              'activityId': activityId,
              'slideId': slideId,
            });
          } else {
            await command('stop');
          }
        } catch (_) {}
        await bridge.closePeer();
        await publicWindow?.hide();
        await bridge.detach();
        await tester.pumpWidget(const SizedBox.shrink());
        session.dispose();
        bus.dispose();
      }
    },
  );
}
