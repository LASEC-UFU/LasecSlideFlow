import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';
import 'dart:async' show unawaited;
import 'dart:convert';

import '../domain/presentation_session.dart';
import '../domain/dashboard_runtime_bridge.dart';
import 'presentation_peer_channel.dart';

/// Mirrors [PresentationSession] between the presenter and public windows.
/// Both engines use the same named bidirectional native channel
/// (desktop_multi_window on desktop, the MainActivity relay on Android).
class PresentationWindowBridge {
  PresentationWindowBridge(this.session,
      {this.channelName = 'lasec.slideflow.presentation',
      this.onClose,
      this.onCloseAfterReply,
      this.onDashboardCommand})
      : _channel = PresentationPeerChannel(channelName);

  final PresentationSession session;
  final String channelName;
  final Future<void> Function()? onClose;
  final Future<void> Function()? onCloseAfterReply;
  final DashboardPresentationCommandHandler? onDashboardCommand;
  final PresentationPeerChannel _channel;

  Future<void> attach() async {
    try {
      await _channel.setMethodCallHandler(_handle);
    } catch (_) {
      // No multi-window support here (web, a phone): present without a peer.
      return;
    }
    session.addListener(_broadcast);
    // The public window can be created after the presenter is already on a
    // slide. Ask for the authoritative state instead of waiting for the next
    // key press.
    try {
      final state = await _channel.invokeMethod<Map<Object?, Object?>>(
        'presentation.requestState',
      );
      if (state != null) session.applyWireState(state);
    } catch (_) {
      // There is no peer while the first window is starting.
    }
  }

  Future<void> detach() async {
    session.removeListener(_broadcast);
    try {
      await _channel.setMethodCallHandler(null);
    } catch (_) {
      // Nothing was registered on a platform without multi-window support.
    }
  }

  Future<dynamic> _handle(MethodCall call) async {
    if (call.method == 'presentation.state' && call.arguments is Map) {
      session.applyWireState(Map<Object?, Object?>.from(call.arguments as Map));
    } else if (call.method == 'presentation.requestState') {
      return session.toWireState();
    } else if (call.method == 'presentation.close') {
      final close = onClose;
      if (close != null) {
        // Tear down the audience content before acknowledging. The presenter
        // waits for this result before disposing its paired session.
        await close();
      }
      final closeAfterReply = onCloseAfterReply;
      if (closeAfterReply != null) {
        // Destroying this Flutter engine inside its own method handler can
        // tear down the messenger before the response is delivered.
        unawaited(Future<void>.delayed(const Duration(milliseconds: 120))
            .then((_) => closeAfterReply())
            .catchError((Object _) {}));
      }
      return true;
    } else if (call.method == 'dashboard.command' &&
        call.arguments is Map &&
        onDashboardCommand != null) {
      final arguments = Map<Object?, Object?>.from(call.arguments as Map);
      final action = arguments['action'];
      final activityId = arguments['activityId'];
      final slideId = arguments['slideId'];
      if (action is! String ||
          !{'start', 'resume', 'pause', 'reset', 'stop'}.contains(action) ||
          activityId is! String ||
          slideId is! String) {
        throw const FormatException('Invalid Dashboard presentation command.');
      }
      return onDashboardCommand!(DashboardPresentationCommand(
        action: action,
        activityId: activityId,
        slideId: slideId,
      ));
    }
  }

  Future<Object?> sendDashboardCommand(
      DashboardPresentationCommand command) async {
    return _channel.invokeMethod<Object?>('dashboard.command', {
      'action': command.action,
      'activityId': command.activityId,
      'slideId': command.slideId,
    });
  }

  Future<void> closePeer() async {
    try {
      await _channel.invokeMethod<void>('presentation.close');
    } catch (_) {
      // The display may already have been closed by the operating system.
    }
  }

  void _broadcast() {
    _channel
        .invokeMethod<void>('presentation.state', session.toWireState())
        .catchError((_) {
      // The peer may not be ready yet; the next state change will retry.
    });
  }

  /// Creates the public-display engine. The bootstrap can use these arguments
  /// to route the secondary engine directly to a slideshow-only shell.
  static Future<WindowController> openPublicWindow({
    required String presentationId,
    required String displayId,
    required Rect displayBounds,
    String quizServerUrl = '',
  }) async {
    final controller = await WindowController.create(
      WindowConfiguration(
        arguments: jsonEncode({
          'role': 'publicPresentation',
          'presentationId': presentationId,
          'quizServerUrl': quizServerUrl,
          'displayId': displayId,
          'bounds': [
            displayBounds.left,
            displayBounds.top,
            displayBounds.width,
            displayBounds.height,
          ],
        }),
        hiddenAtLaunch: true,
      ),
    );
    return controller;
  }
}
