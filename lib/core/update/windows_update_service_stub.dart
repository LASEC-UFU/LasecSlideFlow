class WindowsUpdateRelease {
  const WindowsUpdateRelease({
    required this.version,
    required this.notes,
  });

  final String version;
  final String notes;
}

enum UpdateInstallOutcome {
  restartForInstall,
  installerOpened,
  needsInstallPermission,
}

class WindowsUpdateService {
  bool get isInstalledWindowsApp => false;

  bool get canUpdate => false;

  Future<WindowsUpdateRelease?> findUpdate() async => null;

  Future<UpdateInstallOutcome> downloadAndInstall(
    WindowsUpdateRelease release, {
    void Function(int received, int total)? onProgress,
  }) async =>
      throw UnsupportedError('Sem atualização automática nesta plataforma.');
}
