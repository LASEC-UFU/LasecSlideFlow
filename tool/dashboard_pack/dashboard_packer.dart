// Empacota uma pasta HTML/CSS/JS como `.lazecdashboard` (modo
// `offline-interactive`) e verifica o resultado com o mesmo validador que o
// LasecSlideFlow usa ao importar. Código puro Dart: roda com `dart run`.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';

/// Tipos servidos pelo host. Extensões fora desta lista são recusadas para
/// que nada chegue ao WebView com um tipo adivinhado.
const dashboardMediaTypes = <String, String>{
  'html': 'text/html',
  'htm': 'text/html',
  'js': 'text/javascript',
  'mjs': 'text/javascript',
  'css': 'text/css',
  'json': 'application/json',
  'txt': 'text/plain',
  'svg': 'image/svg+xml',
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'ico': 'image/x-icon',
  'woff': 'font/woff',
  'woff2': 'font/woff2',
  'ttf': 'font/ttf',
  'otf': 'font/otf',
  'mp3': 'audio/mpeg',
  'ogg': 'audio/ogg',
  'wav': 'audio/wav',
  'mp4': 'video/mp4',
  'webm': 'video/webm',
};

/// Capabilities que fazem sentido sem o Core do LasecSimul.
const offlineCapabilities = {'state', 'dashboard-events'};

class DashboardPackIssue {
  final String path;
  final String message;
  final bool blocking;
  const DashboardPackIssue(this.path, this.message, {required this.blocking});
  @override
  String toString() => '${blocking ? 'ERRO' : 'aviso'} $path: $message';
}

class DashboardPackResult {
  final Uint8List? bytes;
  final DashboardPackage? package;
  final List<DashboardPackIssue> issues;
  const DashboardPackResult(this.bytes, this.package, this.issues);
  bool get ok => bytes != null;
  List<DashboardPackIssue> get errors =>
      issues.where((i) => i.blocking).toList();
  List<DashboardPackIssue> get warnings =>
      issues.where((i) => !i.blocking).toList();
}

class DashboardPacker {
  /// Monta o pacote a partir de [files] (caminho relativo com `/` → bytes).
  /// Se faltar `preview.png`, gera uma prévia simples com o nome.
  static DashboardPackResult pack(
    Map<String, List<int>> files, {
    required String packageId,
    required String name,
    String entryPoint = 'index.html',
    List<String> capabilities = const [],
  }) {
    final issues = <DashboardPackIssue>[];
    void error(String path, String message) =>
        issues.add(DashboardPackIssue(path, message, blocking: true));
    void warn(String path, String message) =>
        issues.add(DashboardPackIssue(path, message, blocking: false));

    if (!RegExp(r'^[A-Za-z0-9_.-]{1,128}$').hasMatch(packageId)) {
      error('--id', 'use 1–128 caracteres entre letras, números, _ . -');
    }
    if (name.trim().isEmpty || name.length > 512) {
      error('--name', 'nome vazio ou com mais de 512 caracteres');
    }
    for (final capability in capabilities) {
      if (!offlineCapabilities.contains(capability)) {
        error('--capability',
            '"$capability" não é suportada sem o Core (use: ${offlineCapabilities.join(', ')})');
      }
    }

    final content = <String, Uint8List>{};
    for (final entry in files.entries) {
      final path = entry.key.replaceAll('\\', '/');
      final lower = path.toLowerCase();
      if (lower == 'manifest.json') {
        error(path, 'o manifest é gerado pelo empacotador; remova o arquivo');
        continue;
      }
      if (lower.startsWith('simulation/') || lower.startsWith('modules/')) {
        error(path, 'pasta reservada para pacotes exportados pelo LasecSimul');
        continue;
      }
      final extension = lower.contains('.') ? lower.split('.').last : '';
      if (extension == 'wasm') {
        error(path, 'WASM não é permitido pelo perfil atual do dashboard');
        continue;
      }
      if (!dashboardMediaTypes.containsKey(extension)) {
        error(path, 'extensão ".$extension" não suportada');
        continue;
      }
      if (content.keys.any((p) => p.toLowerCase() == lower)) {
        error(path, 'nome duplicado (maiúsculas/minúsculas)');
        continue;
      }
      content[path] = Uint8List.fromList(entry.value);
    }

    if (!content.containsKey(entryPoint)) {
      error(entryPoint, 'ponto de entrada não encontrado');
    } else if (dashboardMediaTypes[entryPoint.split('.').last.toLowerCase()] !=
        'text/html') {
      error(entryPoint, 'o ponto de entrada deve ser .html');
    }

    final preview = content['preview.png'];
    if (preview == null) {
      content['preview.png'] = _placeholderPreview(name);
      warn('preview.png',
          'não encontrado; gerada uma prévia simples (recomendado: um print da tela)');
    } else if (preview.length < 8 ||
        !const [137, 80, 78, 71, 13, 10, 26, 10]
            .asMap()
            .entries
            .every((e) => preview[e.key] == e.value)) {
      error('preview.png', 'não é um PNG válido');
    }

    for (final entry in content.entries) {
      _lint(entry.key, entry.value, error, warn);
    }

    if (content.length + 1 > DashboardPackage.maxFiles) {
      error('.', 'mais de ${DashboardPackage.maxFiles - 1} arquivos');
    }
    var total = 0;
    for (final entry in content.entries) {
      total += entry.value.length;
      if (entry.value.length > DashboardPackage.maxFileBytes) {
        error(entry.key, 'arquivo acima de 16 MiB');
      }
    }
    if (total > DashboardPackage.maxExpandedBytes - 256 * 1024) {
      error('.', 'conteúdo total acima de 64 MiB');
    }

    if (issues.any((i) => i.blocking)) {
      return DashboardPackResult(null, null, issues);
    }

    final paths = content.keys.toList()..sort();
    final manifest = <String, Object?>{
      'format': DashboardPackage.formatName,
      'formatVersion': DashboardPackage.formatVersion,
      'packageId': packageId,
      'name': name,
      'entryPoint': entryPoint,
      'mode': 'offline-interactive',
      if (capabilities.isNotEmpty) 'capabilities': capabilities,
      'files': [
        for (final path in paths)
          {
            'path': path,
            'sha256': sha256.convert(content[path]!).toString(),
            'size': content[path]!.length,
            'mediaType':
                dashboardMediaTypes[path.split('.').last.toLowerCase()]!,
          }
      ],
    };
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('manifest.json',
          utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest))));
    for (final path in paths) {
      archive.addFile(ArchiveFile.bytes(path, content[path]!));
    }
    final bytes = Uint8List.fromList(ZipEncoder().encode(archive));

    try {
      final package = DashboardPackage.decode(bytes);
      return DashboardPackResult(bytes, package, issues);
    } on FormatException catch (e) {
      error('pacote', 'recusado pelo validador do SlideFlow: ${e.message}');
      return DashboardPackResult(null, null, issues);
    }
  }

  /// Lê todos os arquivos de [directory], ignorando arquivos/pastas ocultos.
  static Map<String, List<int>> readDirectory(Directory directory) {
    final root = directory.absolute.path;
    final files = <String, List<int>>{};
    for (final entity in directory.listSync(recursive: true)) {
      if (entity is! File) continue;
      final relative = entity.absolute.path
          .substring(root.length)
          .replaceAll('\\', '/')
          .replaceFirst(RegExp('^/+'), '');
      if (relative.split('/').any((part) => part.startsWith('.'))) continue;
      files[relative] = entity.readAsBytesSync();
    }
    return files;
  }

  // Checagens estáticas do que o CSP do host vai bloquear. Erros são coisas
  // que certamente não funcionam; avisos são suspeitas (análise heurística).
  static void _lint(String path, Uint8List bytes,
      void Function(String, String) error, void Function(String, String) warn) {
    final extension = path.split('.').last.toLowerCase();
    if (!{'html', 'htm', 'js', 'mjs', 'css'}.contains(extension)) return;
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      error(path, 'texto não está em UTF-8');
      return;
    }
    final remote = RegExp(
        r'''(?:src|href)\s*=\s*["']\s*(?:https?:)?//|@import\s+(?:url\()?\s*["']?(?:https?:)?//|url\(\s*["']?(?:https?:)?//''',
        caseSensitive: false);
    if (remote.hasMatch(text)) {
      error(path,
          'recurso externo (CDN/URL). Copie o arquivo para dentro da pasta');
    }
    if (extension == 'html' || extension == 'htm') {
      final scripts =
          RegExp(r'<script\b([^>]*)>([\s\S]*?)</script>', caseSensitive: false);
      for (final match in scripts.allMatches(text)) {
        final attributes = match.group(1)!;
        final body = match.group(2)!.trim();
        if (!RegExp(r'\bsrc\s*=', caseSensitive: false).hasMatch(attributes) &&
            body.isNotEmpty &&
            !RegExp(r'type\s*=\s*["\x27]application/(?:ld\+)?json',
                    caseSensitive: false)
                .hasMatch(attributes)) {
          error(path,
              '<script> inline é bloqueado pelo CSP. Mova o código para um .js');
          break;
        }
      }
      if (RegExp(r'<[a-z][^>]*\son[a-z]+\s*=', caseSensitive: false)
          .hasMatch(text)) {
        error(path,
            'atributo on...= (ex.: onclick) é bloqueado pelo CSP. Use addEventListener no .js');
      }
      if (RegExp(r'''href\s*=\s*["']\s*javascript:''', caseSensitive: false)
          .hasMatch(text)) {
        error(path, 'links javascript: são bloqueados pelo CSP');
      }
      if (RegExp(r'<(?:iframe|object|embed|form)\b', caseSensitive: false)
          .hasMatch(text)) {
        warn(path, 'iframe/object/embed/form são bloqueados pelo host');
      }
    }
    if (extension == 'js' || extension == 'mjs' || extension == 'html') {
      const suspicious = {
        r'\beval\s*\(': 'eval() é bloqueado pelo CSP',
        r'\bnew\s+Function\s*\(': 'new Function() é bloqueado pelo CSP',
        r'\bfetch\s*\(':
            'fetch() é bloqueado (sem rede, nem para arquivos do pacote). Coloque os dados num .js',
        r'\bXMLHttpRequest\b': 'XMLHttpRequest é bloqueado (sem rede)',
        r'\bnew\s+(?:Shared)?Worker\s*\(': 'workers são bloqueados',
        r'\bWebAssembly\b': 'WebAssembly não é permitido no perfil atual',
        r'\bimport\s*\(': 'import() dinâmico não é permitido',
        r'\bserviceWorker\b': 'service workers são bloqueados',
        r'\bnew\s+WebSocket\s*\(': 'WebSocket é bloqueado (sem rede)',
        r'''\bsetTimeout\s*\(\s*["'`]''':
            'setTimeout com string equivale a eval e é bloqueado',
      };
      for (final rule in suspicious.entries) {
        if (RegExp(rule.key).hasMatch(text)) warn(path, rule.value);
      }
    }
  }

  static Uint8List _placeholderPreview(String name) {
    final image = img.Image(width: 960, height: 540);
    img.fill(image, color: img.ColorRgb8(16, 24, 32));
    img.drawRect(image,
        x1: 24, y1: 24, x2: 935, y2: 515,
        color: img.ColorRgb8(51, 69, 83), thickness: 4);
    final label = name.length > 60 ? '${name.substring(0, 57)}...' : name;
    img.drawString(image, label,
        font: img.arial48, x: 60, y: 230, color: img.ColorRgb8(230, 236, 240));
    return Uint8List.fromList(img.encodePng(image));
  }
}
