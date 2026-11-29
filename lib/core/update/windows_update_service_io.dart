import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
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

/// Consulta releases oficiais do LasecSlideFlow e instala atualizações MSI.
///
/// A checagem só roda para uma cópia instalada em Program Files. Builds de
/// desenvolvimento e as versões Web não fazem chamadas nem exibem diálogos.
class WindowsUpdateService {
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

  Future<WindowsUpdateRelease?> findUpdate() async {
    if (!isInstalledWindowsApp) return null;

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

      final release = jsonDecode(response.body) as Map<String, dynamic>;
      if (release['draft'] == true || release['prerelease'] == true) {
        return null;
      }
      final latestVersion = _normalizedVersion('${release['tag_name'] ?? ''}');
      if (latestVersion == null ||
          _compareVersions(latestVersion, packageInfo.version) <= 0) {
        return null;
      }

      final assets = (release['assets'] as List? ?? const <dynamic>[])
          .whereType<Map>()
          .map((asset) => Map<String, dynamic>.from(asset))
          .toList();
      final installer = assets.cast<Map<String, dynamic>?>().firstWhere(
            (asset) =>
                asset != null &&
                '${asset['name']}'.toLowerCase().endsWith('.msi') &&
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
      return WindowsUpdateRelease(
        tag: '${release['tag_name']}',
        version: latestVersion,
        assetName: '${installer['name']}',
        downloadUri: download,
        notes: '${release['body'] ?? ''}'.trim(),
        sha256Uri: sha256Uri,
      );
    } on Object {
      // Atualização não pode impedir o uso normal do aplicativo offline.
      return null;
    }
  }

  Future<void> downloadAndInstall(
    WindowsUpdateRelease release, {
    void Function(int received, int total)? onProgress,
  }) async {
    if (!isInstalledWindowsApp) {
      throw StateError(
          'A atualização automática requer o aplicativo instalado.');
    }
    final updatesDirectory = Directory(
      p.join((await getApplicationSupportDirectory()).path, 'updates'),
    );
    await updatesDirectory.create(recursive: true);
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
    }
    await _startInstallerAfterExit(destination, release.version);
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
    await helper.writeAsString(_updaterScript());
    final powershell = p.join(
      Platform.environment['SystemRoot'] ?? r'C:\Windows',
      'System32',
      'WindowsPowerShell',
      'v1.0',
      'powershell.exe',
    );
    await Process.start(
      powershell,
      [
        '-NoProfile',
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
      ],
      mode: ProcessStartMode.detached,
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
  [string]$LogPath
)

function Write-UpdateLog([string]$Message) {
  Add-Content -LiteralPath $LogPath -Value "$(Get-Date -Format o) $Message" -Encoding UTF8
}

try {
  Write-UpdateLog "Aguardando o aplicativo encerrar."
  Wait-Process -Id $ProcessId -ErrorAction SilentlyContinue
  if (-not (Test-Path -LiteralPath $MsiPath)) { throw "MSI não encontrado: $MsiPath" }
  $arguments = '/i "' + $MsiPath + '" /passive /norestart /L*V "' + ($LogPath + '.msi.log') + '"'
  $result = Start-Process -FilePath 'msiexec.exe' -ArgumentList $arguments -Verb RunAs -Wait -PassThru
  Write-UpdateLog "Windows Installer encerrou com código $($result.ExitCode)."
  if ($result.ExitCode -ne 0 -and $result.ExitCode -ne 3010) {
    throw "MSI falhou com o código $($result.ExitCode)."
  }
  Start-Process -FilePath $AppPath -WorkingDirectory (Split-Path -Parent $AppPath)
  Remove-Item -LiteralPath $MsiPath -Force -ErrorAction SilentlyContinue
} catch {
  Write-UpdateLog "ERRO: $($_.Exception.Message)"
  Add-Type -AssemblyName PresentationFramework
  [System.Windows.MessageBox]::Show(
    "Não foi possível concluir a atualização do LasecSlideFlow. Consulte $LogPath.",
    'LasecSlideFlow',
    'OK',
    'Error'
  ) | Out-Null
} finally {
  Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue
}
''';
}
