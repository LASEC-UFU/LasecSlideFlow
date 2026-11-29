import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';
import 'dart:convert';

import '../domain/presentation_session.dart';

/// Mirrors [PresentationSession] between the presenter and public windows.
/// Both engines use the same named bidirectional native channel.
class PresentationWindowBridge {
  PresentationWindowBridge(this.session,
      {this.channelName = 'lasec.slideflow.presentation'})
      : _channel = WindowMethodChannel(channelName);

  final PresentationSession session;
  final String channelName;
  final WindowMethodChannel _channel;

  Future<void> attach() async {
    await _channel.setMethodCallHandler(_handle);
    session.addListener(_broadcast);
  }

  Future<void> detach() async {
    session.removeListener(_broadcast);
    await _channel.setMethodCallHandler(null);
  }

  Future<dynamic> _handle(MethodCall call) async {
    if (call.method == 'presentation.state' && call.arguments is Map) {
      session.applyWireState(Map<Object?, Object?>.from(call.arguments as Map));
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
  }) async {
    final controller = await WindowController.create(
      WindowConfiguration(
        arguments: jsonEncode({
          'role': 'publicPresentation',
          'presentationId': presentationId,
        }),
        hiddenAtLaunch: true,
      ),
    );
    await controller.show();
    return controller;
  }
}
