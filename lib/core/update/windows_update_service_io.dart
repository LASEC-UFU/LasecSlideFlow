import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kReleaseMode, visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class WindowsUpdateRelease {
  const WindowsUpdateRelease({
    required this.tag,
    required this.version,
    required this.assetName,
    required this.downloadUri,
    required this.notes,
    this.sha256Uri,
  });

  final String tag;
  final String version;
  final String assetName;
  final Uri downloadUri;
  final String notes;
  final Uri? sha256Uri;
}

/// What happened after the update was downloaded.
enum UpdateInstallOutcome {
  /// Windows: the MSI runs after this app exits; the caller exits now.
  restartForInstall,

  /// Android: the system installer is open and asks the user to confirm.
  installerOpened,

  /// Android: "Instalar apps desconhecidos" must be allowed first; the
  /// settings screen is open.
  needsInstallPermission,
}

/// Consulta releases oficiais do LasecSlideFlow e instala atualizações: o MSI
/// no Windows e o APK da arquitetura do aparelho no Android.
///
/// A checagem só roda para uma cópia instalada em Program Files ou para um
/// APK de release no Android. Builds de desenvolvimento e as versões Web não
/// fazem chamadas nem exibem diálogos.
class WindowsUpdateService {
  static const _installer = MethodChannel('lasec.slideflow/updates');

  static final _latestReleaseUri = Uri.https(
    'api.github.com',
    '/repos/LASEC-UFU/LasecSlideFlow/releases/latest',
  );
  static const _clientName = 'LasecSlideFlow-Windows-Updater';

  bool get isInstalledWindowsApp {
    if (!Platform.isWindows) return false;
    final executable =
        p.normalize(p.absolute(Platform.resolvedExecutable)).toLowerCase();
    final roots = <String?>[
      Platform.environment['ProgramFiles'],
      Platform.environment['ProgramFiles(x86)'],
    ].whereType<String>().where((value) => value.trim().isNotEmpty);
    return roots.any((root) {
      final installFolder = p.join(root, 'LasecSlideFlow').toLowerCase();
      return executable.startsWith('$installFolder${p.separator}');
    });
  }

  bool get isReleaseAndroidApp =>
      Platform.isAndroid && kReleaseMode && _androidAssetSuffix != null;

  /// Whether this copy updates itself.
  bool get canUpdate => isInstalledWindowsApp || isReleaseAndroidApp;

  /// The release APK built for this device (see android.yml).
  static String? get _androidAssetSuffix => switch (Abi.current()) {
        Abi.androidArm64 => '-android-arm64.apk',
        Abi.androidX64 => '-android-x64.apk',
        _ => null,
      };

  Future<WindowsUpdateRelease?> findUpdate() async {
    if (!canUpdate) return null;
    final suffix = Platform.isAndroid ? _androidAssetSuffix! : '.msi';

    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final response = await http.get(
        _latestReleaseUri,
        headers: const {
          'Accept': 'application/vnd.github+json',
          'User-Agent': _clientName,
          'X-GitHub-Api-Version': '2022-11-28',
        },
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode != HttpStatus.ok) return null;

      return releaseFrom(
        jsonDecode(response.body) as Map<String, dynamic>,
        currentVersion: packageInfo.version,
        assetSuffix: suffix,
        requireChecksum: Platform.isAndroid,
      );
    } on Object {
      // Atualização não pode impedir o uso normal do aplicativo offline.
      return null;
    }
  }

  /// Picks the newer release's installer for this platform, or null.
  @visibleForTesting
  static WindowsUpdateRelease? releaseFrom(
    Map<String, dynamic> release, {
    required String currentVersion,
    required String assetSuffix,
    required bool requireChecksum,
  }) {
    if (release['draft'] == true || release['prerelease'] == true) {
      return null;
    }
    final latestVersion = _normalizedVersion('${release['tag_name'] ?? ''}');
    if (latestVersion == null ||
        _compareVersions(latestVersion, currentVersion) <= 0) {
      return null;
    }

    final assets = (release['assets'] as List? ?? const <dynamic>[])
        .whereType<Map>()
        .map((asset) => Map<String, dynamic>.from(asset))
        .toList();
    final installer = assets.cast<Map<String, dynamic>?>().firstWhere(
          (asset) =>
              asset != null &&
              '${asset['name']}'.toLowerCase().endsWith(assetSuffix) &&
              '${asset['name']}'.startsWith('LasecSlideFlow-'),
          orElse: () => null,
        );
    if (installer == null) return null;
    final download =
        Uri.tryParse('${installer['browser_download_url'] ?? ''}');
    if (download == null || download.scheme != 'https') return null;

    Uri? sha256Uri;
    for (final asset in assets) {
      if ('${asset['name']}' == '${installer['name']}.sha256') {
        final candidate =
            Uri.tryParse('${asset['browser_download_url'] ?? ''}');
        if (candidate?.scheme == 'https') sha256Uri = candidate;
        break;
      }
    }
    // An APK is only installed after its checksum matches.
    if (requireChecksum && sha256Uri == null) return null;
    return WindowsUpdateRelease(
      tag: '${release['tag_name']}',
      version: latestVersion,
      assetName: '${installer['name']}',
      downloadUri: download,
      notes: '${release['body'] ?? ''}'.trim(),
      sha256Uri: sha256Uri,
    );
  }

  Future<UpdateInstallOutcome> downloadAndInstall(
    WindowsUpdateRelease release, {
    void Function(int received, int total)? onProgress,
  }) async {
    if (!canUpdate) {
      throw StateError(
          'A atualização automática requer o aplicativo instalado.');
    }
    // Android shares only cache/updates with the installer (update_paths.xml).
    final updatesDirectory = Directory(p.join(
        (Platform.isAndroid
                ? await getTemporaryDirectory()
                : await getApplicationSupportDirectory())
            .path,
        'updates'));
    await updatesDirectory.create(recursive: true);
    if (Platform.isAndroid) {
      for (final old in updatesDirectory.listSync().whereType<File>()) {
        try {
          old.deleteSync();
        } on Object {
          // A previous download still open by the installer.
        }
      }
    }
    final destination = File(p.join(updatesDirectory.path, release.assetName));
    final request = http.Request('GET', release.downloadUri)
      ..headers['User-Agent'] = _clientName;
    final response = await request.send().timeout(const Duration(minutes: 3));
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
          'Falha ao baixar o instalador (${response.statusCode}).');
    }
    if (response.request?.url.scheme != 'https') {
      throw const HttpException('O download da atualização não usa HTTPS.');
    }

    final sink = destination.openWrite();
    var received = 0;
    final total = response.contentLength ?? 0;
    try {
      await for (final bytes in response.stream) {
        received += bytes.length;
        sink.add(bytes);
        onProgress?.call(received, total);
      }
    } finally {
      await sink.close();
    }
    if (received == 0) {
      throw const HttpException('O instalador baixado está vazio.');
    }
    if (release.sha256Uri != null) {
      await _verifyChecksum(destination, release.sha256Uri!);
    } else if (Platform.isAndroid) {
      throw const FormatException('A atualização não tem checksum.');
    }
    if (Platform.isAndroid) {
      final started = await _installer
          .invokeMethod<String>('install', {'path': destination.path});
      return started == 'permission'
          ? UpdateInstallOutcome.needsInstallPermission
          : UpdateInstallOutcome.installerOpened;
    }
    await _startInstallerAfterExit(destination, release.version);
    return UpdateInstallOutcome.restartForInstall;
  }

  Future<void> _verifyChecksum(File installer, Uri checksumUri) async {
    final response = await http.get(checksumUri, headers: const {
      'User-Agent': _clientName
    }).timeout(const Duration(seconds: 30));
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
          'Não foi possível conferir a integridade do instalador.');
    }
    final expected =
        RegExp(r'\b[a-fA-F0-9]{64}\b').firstMatch(response.body)?.group(0);
    if (expected == null) {
      throw const FormatException('Checksum de atualização inválido.');
    }
    final digest = await sha256.bind(installer.openRead()).first;
    if (digest.toString().toLowerCase() != expected.toLowerCase()) {
      throw const FormatException('A integridade do instalador não confere.');
    }
  }

  Future<void> _startInstallerAfterExit(File installer, String version) async {
    final appPath = Platform.resolvedExecutable;
    final logPath = p.join(installer.parent.path, 'update-$version.log');
    final helper = File(
      p.join(installer.parent.path,
          'lasec_slide_flow_update_${DateTime.now().microsecondsSinceEpoch}.ps1'),
    );
    final ready = File(
      p.join(installer.parent.path,
          'lasec_slide_flow_update_${DateTime.now().microsecondsSinceEpoch}.ready'),
    );
    await helper.writeAsBytes([
      0xef,
      0xbb,
      0xbf,
      ...utf8.encode(_updaterScript()),
    ], flush: true);
    final powershell = p.join(
      Platform.environment['SystemRoot'] ?? r'C:\Windows',
      'System32',
      'WindowsPowerShell',
      'v1.0',
      'powershell.exe',
    );
    final process = await Process.start(
      powershell,
      [
        '-NoLogo',
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        helper.path,
        '-ProcessId',
        '$pid',
        '-MsiPath',
        installer.path,
        '-AppPath',
        appPath,
        '-LogPath',
        logPath,
        '-ReadyPath',
        ready.path,
      ],
      mode: ProcessStartMode.normal,
    );
    process.stdout.listen((_) {});
    process.stderr.listen((_) {});
    final deadline = DateTime.now().add(const Duration(seconds: 45));
    while (DateTime.now().isBefore(deadline)) {
      if (await ready.exists()) {
        await ready.delete();
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    try {
      Process.killPid(process.pid);
    } on Object {
      // O script pode ter encerrado durante a checagem.
    }
    throw FileSystemException(
      'O Windows não confirmou o início da atualização. O aplicativo continuará aberto. Consulte $logPath.',
      helper.path,
    );
  }

  static String? _normalizedVersion(String value) {
    final match = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)$', caseSensitive: false)
        .firstMatch(value.trim());
    if (match == null) return null;
    return '${match.group(1)}.${match.group(2)}.${match.group(3)}';
  }

  static int _compareVersions(String latest, String current) {
    final a = latest.split('.').map(int.parse).toList();
    final b = (_normalizedVersion(current) ?? '0.0.0')
        .split('.')
        .map(int.parse)
        .toList();
    for (var i = 0; i < 3; i++) {
      final comparison = a[i].compareTo(b[i]);
      if (comparison != 0) return comparison;
    }
    return 0;
  }

  static String _updaterScript() => r'''
param(
  [int]$ProcessId,
  [string]$MsiPath,
  [string]$AppPath,
  [string]$LogPath,
  [string]$ReadyPath
)
$ErrorActionPreference = 'Stop'
$installSucceeded = $false
function Write-UpdateLog([string]$Message) {
  Add-Content -LiteralPath $LogPath -Value "$(Get-Date -Format o) $Message" -Encoding UTF8
}
function Show-UpdateError([string]$Message) {
  try {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show(
      "$Message`r`n`r`nLog: $LogPath",
      'Atualiza??o do LasecSlideFlow',
      [System.Windows.Forms.MessageBoxButtons]::OK,
      [System.Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
  } catch { }
}
try {
  [System.IO.File]::WriteAllText($ReadyPath, [DateTime]::UtcNow.ToString('o'))
  Write-UpdateLog 'Auxiliar iniciado; aguardando o LasecSlideFlow encerrar.'
  if (-not (Test-Path -LiteralPath $MsiPath)) { throw "MSI n?o encontrado: $MsiPath" }
  while (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue) {
    Start-Sleep -Milliseconds 400
  }
  Write-UpdateLog 'Aplicativo encerrado; iniciando Windows Installer.'
  $msiLog = [System.IO.Path]::ChangeExtension($LogPath, 'msi.log')
  $arguments = '/i "' + $MsiPath + '" /passive /norestart /L*V "' + $msiLog + '"'
  $result = Start-Process -FilePath 'msiexec.exe' -ArgumentList $arguments -Verb RunAs -Wait -PassThru
  Write-UpdateLog "Windows Installer terminou com c?digo $($result.ExitCode). Log MSI: $msiLog"
  if ($result.ExitCode -ne 0 -and $result.ExitCode -ne 3010) {
    throw "MSI falhou com o c?digo $($result.ExitCode)."
  }
  if (-not (Test-Path -LiteralPath $AppPath)) { throw "Execut?vel n?o encontrado ap?s atualizar: $AppPath" }
  Write-UpdateLog 'Instala??o confirmada; reabrindo LasecSlideFlow.'
  Start-Process -FilePath $AppPath -WorkingDirectory (Split-Path -Parent $AppPath)
  $installSucceeded = $true
} catch {
  $message = $_.Exception.Message
  try { Write-UpdateLog "ERRO: $message`r`n$($_ | Out-String)" } catch { }
  Show-UpdateError "N?o foi poss?vel concluir a atualiza??o. $message"
  if (Test-Path -LiteralPath $AppPath) {
    Start-Process -FilePath $AppPath -WorkingDirectory (Split-Path -Parent $AppPath)
  }
} finally {
  if ($installSucceeded) {
    Remove-Item -LiteralPath $MsiPath -Force -ErrorAction SilentlyContinue
  }
  Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue
}
''';
}
