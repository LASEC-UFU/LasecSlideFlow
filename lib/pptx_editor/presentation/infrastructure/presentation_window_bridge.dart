import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';
import 'dart:convert';

import '../domain/presentation_session.dart';

/// Mirrors [PresentationSession] between the presenter and public windows.
/// Both engines use the same named bidirectional native channel.
class PresentationWindowBridge {
  PresentationWindowBridge(this.session,
      {this.channelName = 'lasec.slideflow.presentation', this.onClose})
      : _channel = WindowMethodChannel(channelName);

  final PresentationSession session;
  final String channelName;
  final Future<void> Function()? onClose;
  final WindowMethodChannel _channel;

  Future<void> attach() async {
    await _channel.setMethodCallHandler(_handle);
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
    await _channel.setMethodCallHandler(null);
  }

  Future<dynamic> _handle(MethodCall call) async {
    if (call.method == 'presentation.state' && call.arguments is Map) {
      session.applyWireState(Map<Object?, Object?>.from(call.arguments as Map));
    } else if (call.method == 'presentation.requestState') {
      return session.toWireState();
    } else if (call.method == 'presentation.close') {
      await onClose?.call();
    }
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
