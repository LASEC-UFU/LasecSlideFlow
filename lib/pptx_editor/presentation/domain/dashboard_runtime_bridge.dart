import 'dart:convert';

import 'dashboard_activity.dart';
import '../infrastructure/dashboard_package.dart';

/// A capability-limited request made by untrusted dashboard JavaScript.
class DashboardBridgeRequest {
  final String sessionId;
  final String requestId;
  final String type;
  final Map<String, Object?> payload;

  const DashboardBridgeRequest({
    required this.sessionId,
    required this.requestId,
    required this.type,
    required this.payload,
  });

  factory DashboardBridgeRequest.parse(Object? value, String expectedSession) {
    if (value is! Map) {
      throw const FormatException('Mensagem do dashboard inválida.');
    }
    final message = Map<String, Object?>.from(value);
    final sessionId = message['sessionId'];
    final requestId = message['requestId'];
    final type = message['type'];
    final rawPayload = message['payload'] ?? const <String, Object?>{};
    if (message['protocol'] != 'lazec-dashboard' ||
        message['version'] != 1 ||
        sessionId != expectedSession ||
        requestId is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(requestId) ||
        type is! String ||
        !_allowedTypes.contains(type) ||
        rawPayload is! Map ||
        jsonSize(rawPayload) > 16 * 1024) {
      throw const FormatException('Mensagem do dashboard não autorizada.');
    }
    return DashboardBridgeRequest(
      sessionId: expectedSession,
      requestId: requestId,
      type: type,
      payload: Map<String, Object?>.from(rawPayload),
    );
  }

  static int jsonSize(Object? value) {
    try {
      return jsonEncode(value).length;
    } catch (_) {
      return 1 << 30;
    }
  }

  static const _allowedTypes = {
    'state.get',
    'state.set',
    'event.emit',
    'parameters.get',
    'parameters.set',
    'telemetry.get',
    'fullscreen.request',
    'fullscreen.exit',
    'simulation.start',
    'simulation.pause',
    'simulation.reset',
    'simulation.step',
    'lab.process',
  };
}

typedef DashboardBridgeHandler = Future<Object?> Function(
    DashboardBridgeRequest request);

/// One isolated provider session. [close] must stop its process and release
/// all per-dashboard credentials/resources when the viewer exits.
class DashboardRuntimeBridgeSession {
  /// Ephemeral bearer token for this provider session. It is never serialized
  /// into a Dashboard package or presentation.
  final String sessionId;
  final DashboardBridgeHandler handle;
  final Future<void> Function() close;

  const DashboardRuntimeBridgeSession(
      {required this.sessionId, required this.handle, required this.close});
}

typedef DashboardRuntimeBridgeFactory = Future<DashboardRuntimeBridgeSession?>
    Function({
  required String activityId,
  required String slideId,
  required DashboardActivity activity,
  required DashboardPackage package,
});

class DashboardPresentationCommand {
  final String action;
  final String activityId;
  final String slideId;

  const DashboardPresentationCommand({
    required this.action,
    required this.activityId,
    required this.slideId,
  });
}

typedef DashboardPresentationCommandHandler = Future<Object?> Function(
    DashboardPresentationCommand command);

/// One-way control plane from the presenter window to the public display.
/// The public window owns the WebView and Core session; the presenter can only
/// request the small, validated action set handled by that window.
class DashboardPresentationCommandBus {
  DashboardPresentationCommandHandler? _handler;

  void register(DashboardPresentationCommandHandler handler) {
    _handler = handler;
  }

  void unregister(DashboardPresentationCommandHandler handler) {
    if (identical(_handler, handler)) _handler = null;
  }

  Future<Object?> dispatch(DashboardPresentationCommand command) async {
    final handler = _handler;
    if (handler == null) {
      throw StateError(
          'A janela pública ainda não está pronta para executar o Dashboard.');
    }
    return handler(command);
  }
}
