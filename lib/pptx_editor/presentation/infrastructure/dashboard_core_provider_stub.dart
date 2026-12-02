import '../domain/dashboard_activity.dart';
import '../domain/dashboard_runtime_bridge.dart';
import 'dashboard_package.dart';

class DashboardCoreProvider {
  static bool get isSupportedPlatform => false;
  static Future<bool> isRuntimeAvailable() async => false;

  static Future<DashboardRuntimeBridgeSession?> create({
    required String activityId,
    required String slideId,
    required DashboardActivity activity,
    required DashboardPackage package,
  }) async =>
      null;
}
