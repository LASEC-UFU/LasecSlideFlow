import 'interactive_activity.dart';

/// Persistent reference from a slide to an immutable dashboard package.
/// Package contents are resolved by SHA-256 and kept outside this metadata
/// record in the OPC resource part.
class DashboardActivity {
  static const schemaVersion = 1;

  final String packageId;
  final String sha256;
  final String displayMode;
  final Map<String, Object?> initialState;

  DashboardActivity({
    required this.packageId,
    required this.sha256,
    this.displayMode = 'inline',
    Map<String, Object?> initialState = const {},
  }) : initialState = Map.unmodifiable(initialState) {
    if (packageId.isEmpty ||
        packageId.length > 128 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(sha256) ||
        !{'inline', 'fullscreen'}.contains(displayMode)) {
      throw const FormatException('Invalid dashboard activity.');
    }
  }

  InteractiveActivity toActivity({
    required String id,
    required String slideId,
  }) =>
      InteractiveActivity(
        id: id,
        slideId: slideId,
        type: 'dashboard',
        schemaVersion: schemaVersion,
        data: {
          'packageId': packageId,
          'sha256': sha256,
          'displayMode': displayMode,
          'initialState': initialState,
        },
      );

  factory DashboardActivity.fromActivity(InteractiveActivity activity) {
    if (activity.type != 'dashboard' ||
        activity.schemaVersion != schemaVersion) {
      throw const FormatException('Unsupported dashboard activity schema.');
    }
    final packageId = activity.data['packageId'];
    final hash = activity.data['sha256'];
    final displayMode = activity.data['displayMode'] ?? 'inline';
    final state = activity.data['initialState'] ?? const <String, Object?>{};
    if (packageId is! String ||
        hash is! String ||
        displayMode is! String ||
        state is! Map) {
      throw const FormatException('Malformed dashboard activity data.');
    }
    return DashboardActivity(
      packageId: packageId,
      sha256: hash,
      displayMode: displayMode,
      initialState: Map<String, Object?>.from(state),
    );
  }
}
