import 'dashboard_package.dart';

/// Platform fallback for targets without the local loopback web server API.
class DashboardWebContentServer {
  DashboardWebContentServer(DashboardPackage package);

  String get origin =>
      throw UnsupportedError('Dashboard WebView is unavailable.');
  String get entryUri =>
      throw UnsupportedError('Dashboard WebView is unavailable.');
  bool isAllowedUrl(Uri url) => false;

  Future<void> start() async => throw UnsupportedError(
      'Dashboard WebView is available on Windows Desktop.');

  Future<void> close() async {}
}
