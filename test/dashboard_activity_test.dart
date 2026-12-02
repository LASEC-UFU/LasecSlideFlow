import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/dashboard_activity.dart';

void main() {
  test('dashboard activity validates and round trips package reference', () {
    const hash =
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
    final activity = DashboardActivity(
      packageId: 'dashboard-1',
      sha256: hash,
      displayMode: 'fullscreen',
      initialState: const {'temperature': 22},
    ).toActivity(id: 'activity-1', slideId: 'slide-1');
    final decoded = DashboardActivity.fromActivity(activity);

    expect(decoded.packageId, 'dashboard-1');
    expect(decoded.sha256, hash);
    expect(decoded.displayMode, 'fullscreen');
    expect(decoded.initialState['temperature'], 22);
  });

  test('dashboard activity rejects invalid hash and display mode', () {
    expect(
      () => DashboardActivity(packageId: 'dashboard-1', sha256: 'abc'),
      throwsFormatException,
    );
    expect(
      () => DashboardActivity(
        packageId: 'dashboard-1',
        sha256: List.filled(64, 'a').join(),
        displayMode: 'edit',
      ),
      throwsFormatException,
    );
  });
}
