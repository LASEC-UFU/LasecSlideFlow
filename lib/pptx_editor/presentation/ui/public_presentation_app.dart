import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../domain/presentation_session.dart';
import '../domain/dashboard_runtime_bridge.dart';
import '../infrastructure/presentation_package.dart';
import '../infrastructure/presentation_window_bridge.dart';
import '../infrastructure/public_display_placement.dart';
import '../infrastructure/project_store.dart';
import 'document_player.dart';

/// Root used by the secondary desktop engine. It deliberately contains only
/// the audience canvas: controls and speaker notes remain in the main window.
class PublicPresentationApp extends StatefulWidget {
  const PublicPresentationApp({
    super.key,
    required this.presentationId,
    required this.displayId,
    required this.displayBounds,
    this.quizServerUrl = '',
    this.onDashboardControllerAvailable,
  });

  final String presentationId;
  final String displayId;
  final Rect displayBounds;
  final String quizServerUrl;
  @visibleForTesting
  final ValueChanged<InAppWebViewController>? onDashboardControllerAvailable;

  @override
  State<PublicPresentationApp> createState() => _PublicPresentationAppState();
}

class _PublicPresentationAppState extends State<PublicPresentationApp>
    with ScreenListener {
  PresentationSession? _session;
  PresentationWindowBridge? _bridge;
  Object? _error;
  bool _recovering = false;
  bool _topologyPending = false;
  String? _activeDisplayId;
  Rect? _activeBounds;
  bool _fullScreen = false;
  bool _closing = false;
  bool _nativeWindowClosing = false;
  final DashboardPresentationCommandBus _dashboardCommands =
      DashboardPresentationCommandBus();

  @override
  void initState() {
    super.initState();
    screenRetriever.addListener(this);
    _load();
  }

  @override
  void onScreenEvent(String eventName) {
    _topologyPending = true;
    _recoverDisplay();
  }

  Future<void> _recoverDisplay() async {
    if (_session == null || _recovering) return;
    _recovering = true;
    try {
      do {
        _topologyPending = false;
        final displays = await screenRetriever.getAllDisplays();
        if (displays.isEmpty) return;
        final primary = await screenRetriever.getPrimaryDisplay();
        final placement =
            choosePublicDisplay(displays, primary, widget.displayId);
        if (_activeDisplayId != placement.displayId ||
            _activeBounds != placement.bounds ||
            _fullScreen != placement.fullScreen) {
          await windowManager.setFullScreen(false);
          await windowManager.setBounds(placement.bounds);
          if (placement.fullScreen) await windowManager.setFullScreen(true);
          await windowManager.show();
          _activeDisplayId = placement.displayId;
          _activeBounds = placement.bounds;
          _fullScreen = placement.fullScreen;
        }
      } while (_topologyPending && mounted);
    } catch (_) {
      // Keep the presentation session alive if the display topology is changing.
    } finally {
      _recovering = false;
    }
  }

  Future<void> _load() async {
    try {
      final encoded =
          await LocalPresentationProjectStore(widget.presentationId).read();
      if (encoded == null) {
        throw StateError(
            'A apresenta\u00e7\u00e3o n\u00e3o est\u00e1 mais dispon\u00edvel.');
      }
      final document = PresentationPackage().decode(base64Decode(encoded));
      final session = PresentationSession(document);
      final bridge = PresentationWindowBridge(
        session,
        onClose: _prepareWindowClose,
        onCloseAfterReply: _closeNativeWindow,
        onDashboardCommand: _dashboardCommands.dispatch,
      );
      await bridge.attach();
      await windowManager.ensureInitialized();
      await windowManager.setBounds(widget.displayBounds);
      await windowManager.setFullScreen(true);
      _activeDisplayId = widget.displayId;
      _activeBounds = widget.displayBounds;
      _fullScreen = true;
      if (!mounted) {
        await bridge.detach();
        session.dispose();
        return;
      }
      setState(() {
        _session = session;
        _bridge = bridge;
      });
      await (await WindowController.fromCurrentEngine()).show();
      await _recoverDisplay();
    } catch (error) {
      if (mounted) setState(() => _error = error);
      await (await WindowController.fromCurrentEngine()).show();
    }
  }

  Future<void> _prepareWindowClose() async {
    if (_closing) return;
    _closing = true;
    final activeSession = _session;
    if (activeSession != null) {
      final slideId = activeSession.slide.id;
      final activity = activeSession.document.metadata.activities
          .where((item) => item.type == 'dashboard' && item.slideId == slideId)
          .firstOrNull;
      if (activity != null) {
        try {
          await _dashboardCommands.dispatch(DashboardPresentationCommand(
            action: 'stop',
            activityId: activity.id,
            slideId: slideId,
          ));
        } catch (_) {
          // Window cleanup must continue even if the runtime stopped earlier.
        }
      }
    }
    // Unmount the player first so WebView2's platform view and texture are
    // released while the Flutter engine and its messenger are still alive.
    if (mounted) {
      setState(() {
        _session = null;
      });
      await WidgetsBinding.instance.endOfFrame;
    }
    await Future<void>.delayed(const Duration(milliseconds: 350));
    activeSession?.dispose();
  }

  Future<void> _closeNativeWindow() async {
    if (_nativeWindowClosing) return;
    _nativeWindowClosing = true;
    await _bridge?.detach();
    _bridge = null;
    await windowManager.close();
  }

  Future<void> _endPresentation() async {
    await _bridge?.closePeer();
    await _prepareWindowClose();
    await _closeNativeWindow();
  }

  @override
  void dispose() {
    screenRetriever.removeListener(this);
    _bridge?.detach();
    _session?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    if (session != null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        home: DocumentPlayer(
          document: session.document,
          quizServerUrl: widget.quizServerUrl,
          session: session,
          audienceMode: true,
          dashboardCommandBus: _dashboardCommands,
          dashboardControllerAvailable: widget.onDashboardControllerAvailable,
          onDashboardCommand: (command) =>
              _bridge!.sendDashboardCommand(command),
          onExit: () => _endPresentation(),
        ),
      );
    }
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator(color: Colors.white)
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'N\u00e3o foi poss\u00edvel abrir a apresenta\u00e7\u00e3o.\n$_error',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
        ),
      ),
    );
  }
}
