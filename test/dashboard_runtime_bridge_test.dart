import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/dashboard_runtime_bridge.dart';

void main() {
  test('accepts only versioned bridge messages for the current session', () {
    final request = DashboardBridgeRequest.parse({
      'protocol': 'lazec-dashboard',
      'version': 1,
      'sessionId': 'session-1',
      'requestId': 'r1',
      'type': 'simulation.reset',
      'payload': <String, Object?>{},
    }, 'session-1');

    expect(request.type, 'simulation.reset');
    expect(request.sessionId, 'session-1');
  });

  test('accepts the declared single-step simulation command', () {
    final request = DashboardBridgeRequest.parse({
      'protocol': 'lazec-dashboard',
      'version': 1,
      'sessionId': 'session-1',
      'requestId': 'step-1',
      'type': 'simulation.step',
      'payload': <String, Object?>{},
    }, 'session-1');
    expect(request.type, 'simulation.step');
  });

  test('rejects stale, cross-session, arbitrary, and oversized messages', () {
    Map<String, Object?> message({
      int version = 1,
      String session = 'session-1',
      String type = 'state.get',
      Map<String, Object?> payload = const {},
    }) =>
        {
          'protocol': 'lazec-dashboard',
          'version': version,
          'sessionId': session,
          'requestId': 'r1',
          'type': type,
          'payload': payload,
        };

    expect(() => DashboardBridgeRequest.parse(message(version: 2), 'session-1'),
        throwsFormatException);
    expect(
        () => DashboardBridgeRequest.parse(
            message(session: 'other'), 'session-1'),
        throwsFormatException);
    expect(
        () => DashboardBridgeRequest.parse(
            message(type: 'filesystem.read'), 'session-1'),
        throwsFormatException);
    expect(
      () => DashboardBridgeRequest.parse(
        message(payload: {'large': List.filled(16 * 1024 + 1, 'x').join()}),
        'session-1',
      ),
      throwsFormatException,
    );
  });
}
