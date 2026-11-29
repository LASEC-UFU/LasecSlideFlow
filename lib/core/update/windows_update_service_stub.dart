class WindowsUpdateRelease {
  const WindowsUpdateRelease({
    required this.version,
    required this.notes,
  });

  final String version;
  final String notes;
}

class WindowsUpdateService {
  bool get isInstalledWindowsApp => false;

  Future<WindowsUpdateRelease?> findUpdate() async => null;

  Future<void> downloadAndInstall(
    WindowsUpdateRelease release, {
    void Function(int received, int total)? onProgress,
  }) async {}
}
