/// The Core/runtime combinations exercised by the Dashboard integration suite.
/// Add a version only after running the cross-repository conformance tests.
class DashboardCoreCompatibility {
  DashboardCoreCompatibility._();

  static const protocolVersion = 2;
  static const supportedCoreVersions = <String>{'0.1.0'};

  static bool supports({required int protocol, required String coreVersion}) =>
      protocol == protocolVersion && supportedCoreVersions.contains(coreVersion);
}
