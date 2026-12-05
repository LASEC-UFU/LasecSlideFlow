// Empacota uma pasta HTML/CSS/JS como `.lazecdashboard` (modo
// `offline-interactive`) e verifica o resultado com o mesmo validador que o
// LasecSlideFlow usa ao importar. Usado pelo app ("Inserir projeto web"),
// pelo add-in do PowerPoint (via `LasecSlideFlow.exe --pack-dashboard`) e
// por `dart run tool/pack_dashboard.dart`. Sem dart:io: a leitura de pastas
// fica em dashboard_project_io.dart.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

import 'dashboard_package.dart';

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
  // Somente no perfil `webassembly` (builds Flutter Web --wasm).
  'wasm': 'application/wasm',
  'bin': 'application/octet-stream',
  'frag': 'application/octet-stream',
  'symbols': 'text/plain',
};

/// Arquivos sem extensão aceitos (gerados pelo Flutter).
const dashboardExtensionlessFiles = {'notices': 'text/plain'};

String? dashboardMediaTypeFor(String path) {
  final name = path.split('/').last.toLowerCase();
  if (!name.contains('.')) return dashboardExtensionlessFiles[name];
  return dashboardMediaTypes[name.split('.').last];
}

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
  /// The .lazecdashboard (zip), null when refused.
  final Uint8List? bytes;
  final String? packageId;
  final String? name;
  final String? mode;
  final int fileCount;

  /// The slide's native preview (preview.png of the package).
  final Uint8List? preview;
  final List<DashboardPackIssue> issues;
  const DashboardPackResult(this.bytes, this.issues,
      {this.packageId, this.name, this.mode, this.fileCount = 0, this.preview});
  const DashboardPackResult.refused(this.issues)
      : bytes = null,
        packageId = null,
        name = null,
        mode = null,
        fileCount = 0,
        preview = null;
  bool get ok => bytes != null;
  List<DashboardPackIssue> get errors =>
      issues.where((i) => i.blocking).toList();
  List<DashboardPackIssue> get warnings =>
      issues.where((i) => !i.blocking).toList();
}

class DashboardPacker {
  /// Empacota um projeto sem nenhuma opção: o que `pack_dashboard.dart`
  /// deduz da pasta. Build Flutter Web quando há `flutter_bootstrap.js`;
  /// nome do `<title>` do index.html (ou [folderName]); id do nome da
  /// pasta; `preview.png` da pasta, se houver.
  static DashboardPackResult packProject(
    Map<String, List<int>> files, {
    required String folderName,
    String? name,
    String? packageId,
    String entryPoint = 'index.html',
    List<String> capabilities = const [],
    bool? flutter,
    bool flutterKeepAll = false,
  }) {
    final isFlutter = flutter ?? files.containsKey('flutter_bootstrap.js');
    final id = packageId ??
        (folderName.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '-').isEmpty
            ? 'projeto-web'
            : folderName.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '-'));
    return pack(files,
        packageId: id.length > 128 ? id.substring(0, 128) : id,
        name: name ?? htmlTitle(files[entryPoint]) ?? folderName,
        entryPoint: entryPoint,
        capabilities: capabilities,
        flutter: isFlutter || flutterKeepAll,
        flutterKeepAll: flutterKeepAll);
  }

  /// Um .lazecdashboard pronto (de fora, então não confiável), conferido
  /// pelo validador do SlideFlow.
  static DashboardPackResult validatePackage(List<int> bytes) {
    final data = Uint8List.fromList(bytes);
    try {
      final package = DashboardPackage.decode(data);
      return DashboardPackResult(data, const [],
          packageId: package.packageId,
          name: package.name,
          mode: package.mode,
          fileCount: package.files.length,
          preview: package.files['preview.png']);
    } on FormatException catch (e) {
      return DashboardPackResult.refused([
        DashboardPackIssue('pacote', 'recusado pelo validador: ${e.message}',
            blocking: true),
      ]);
    }
  }

  /// `<title>` de um HTML, ou null.
  static String? htmlTitle(List<int>? html) {
    if (html == null) return null;
    final match = RegExp(r'<title>\s*([^<]*?)\s*</title>', caseSensitive: false)
        .firstMatch(utf8.decode(html, allowMalformed: true));
    final title = match?.group(1)?.trim();
    return title == null || title.isEmpty ? null : title;
  }

  /// Arquivos de um .zip com o projeto. Se o index.html estiver numa única
  /// pasta dentro do zip (o normal ao compactar a pasta), essa pasta vira a
  /// raiz. Retorna também o nome dessa pasta (ou null).
  static ({Map<String, List<int>> files, String? folder}) filesFromZip(
      List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final all = <String, List<int>>{};
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final path = file.name.replaceAll(r'\', '/');
      if (path.split('/').any((p) => p.startsWith('.') || p == '__MACOSX')) {
        continue;
      }
      all[path] = file.content;
    }
    if (all.containsKey('index.html')) return (files: all, folder: null);
    final roots = all.keys.map((p) => p.split('/').first).toSet();
    if (roots.length == 1 && all.containsKey('${roots.first}/index.html')) {
      final prefix = '${roots.first}/';
      return (
        files: {
          for (final e in all.entries)
            if (e.key.startsWith(prefix))
              e.key.substring(prefix.length): e.value
        },
        folder: roots.first,
      );
    }
    return (files: all, folder: null);
  }

  /// Monta o pacote a partir de [files] (caminho relativo com `/` → bytes).
  /// Se faltar `preview.png`, gera uma prévia simples com o nome.
  static DashboardPackResult pack(
    Map<String, List<int>> files, {
    required String packageId,
    required String name,
    String entryPoint = 'index.html',
    List<String> capabilities = const [],
    bool flutter = false,
    bool flutterKeepAll = false,
  }) {
    if (flutter) files = prepareFlutterBuild(files, keepAll: flutterKeepAll);
    final sandbox = flutter
        ? DashboardPackage.webAssemblySandbox
        : DashboardPackage.strictSandbox;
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
      if (extension == 'wasm' && !flutter) {
        error(path, 'WASM só é aceito em build Flutter Web (use --flutter)');
        continue;
      }
      if (dashboardMediaTypeFor(path) == null) {
        error(
            path,
            extension.isEmpty
                ? 'arquivo sem extensão não suportado'
                : 'extensão ".$extension" não suportada');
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
    } else if (dashboardMediaTypeFor(entryPoint) != 'text/html') {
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

    if (flutter) {
      for (final required in const [
        'flutter_bootstrap.js',
        'main.dart.wasm',
        'main.dart.mjs',
        'canvaskit/skwasm.js',
        'canvaskit/skwasm.wasm',
      ]) {
        if (!content.containsKey(required)) {
          error(required,
              'não é um build Flutter Web WASM (rode: flutter build web --wasm --no-web-resources-cdn)');
        }
      }
      final bootstrap = content['flutter_bootstrap.js'];
      if (bootstrap != null &&
          !utf8
              .decode(bootstrap, allowMalformed: true)
              .contains('"useLocalCanvasKit":true')) {
        error('flutter_bootstrap.js',
            'o build usa a CDN do Google para o renderer; recompile com --no-web-resources-cdn');
      }
    }
    for (final entry in content.entries) {
      // O JavaScript gerado pelo Flutter não é código do autor; o CSP é que
      // garante o sandbox. Só o HTML de entrada é verificado nesse caso.
      if (flutter && !entry.key.toLowerCase().endsWith('.html')) continue;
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
      return DashboardPackResult.refused(issues);
    }

    final paths = content.keys.toList()..sort();
    final manifest = <String, Object?>{
      'format': DashboardPackage.formatName,
      'formatVersion': DashboardPackage.formatVersion,
      'packageId': packageId,
      'name': name,
      'entryPoint': entryPoint,
      'mode': 'offline-interactive',
      if (flutter) 'sandbox': sandbox,
      if (capabilities.isNotEmpty) 'capabilities': capabilities,
      'files': [
        for (final path in paths)
          {
            'path': path,
            'sha256': sha256.convert(content[path]!).toString(),
            'size': content[path]!.length,
            'mediaType': dashboardMediaTypeFor(path)!,
          }
      ],
    };
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('manifest.json',
          utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest))));
    for (final path in paths) {
      archive.addFile(ArchiveFile.bytes(path, content[path]!));
    }
    // Zipped once and not opened again here: every place that loads a
    // package (insert, viewer, presentation) runs DashboardPackage.decode,
    // which is the security boundary. The checks above already cover its
    // rules for what this packer writes.
    return DashboardPackResult(
        Uint8List.fromList(ZipEncoder().encode(archive)), issues,
        packageId: packageId,
        name: name,
        mode: 'offline-interactive',
        fileCount: content.length + 1,
        preview: content['preview.png']);
  }

  /// Ajusta a saída de `flutter build web` para o sandbox do host:
  /// - remove o manifest PWA, o service worker (descontinuado e bloqueado
  ///   pelo host) e o version.json;
  /// - remove `<base href>` e `<link rel="manifest">` do index.html: o app é
  ///   servido num caminho com token, e os caminhos relativos já resolvem.
  /// - sem [keepAll], remove o que o host (WebView2, Chromium com WasmGC)
  ///   nunca carrega: o fallback dart2js (`main.dart.js` + CanvasKit), as
  ///   variantes `skwasm_heavy` (navegadores sem os codecs do Chromium) e
  ///   `wimp` (só com `enableWimp`), e os `.symbols` de depuração.
  /// O que fica (bootstrap, `main.dart.wasm`/`.mjs`, `skwasm`, assets,
  /// fontes, `NOTICES`) vai sem alteração.
  static Map<String, List<int>> prepareFlutterBuild(
      Map<String, List<int>> files,
      {bool keepAll = false}) {
    const dropped = {
      'manifest.json',
      'flutter_service_worker.js',
      'version.json',
    };
    bool unusedByHost(String path) {
      if (keepAll) return false;
      final lower = path.toLowerCase();
      if (lower.endsWith('.symbols') || lower == 'main.dart.js') return true;
      if (!lower.startsWith('canvaskit/')) return false;
      final rest = lower.substring('canvaskit/'.length);
      return rest != 'skwasm.js' && rest != 'skwasm.wasm';
    }

    final result = <String, List<int>>{};
    for (final entry in files.entries) {
      final path = entry.key.replaceAll(r'\', '/');
      if (dropped.contains(path.toLowerCase()) || unusedByHost(path)) continue;
      if (path.toLowerCase() == 'index.html') {
        final html = utf8
            .decode(entry.value, allowMalformed: true)
            .replaceAll(RegExp(r'<base\b[^>]*>\s*', caseSensitive: false), '')
            .replaceAll(
                RegExp(r'''<link\b[^>]*rel\s*=\s*["']manifest["'][^>]*>\s*''',
                    caseSensitive: false),
                '');
        result[path] = utf8.encode(html);
        continue;
      }
      result[path] = entry.value;
    }
    return result;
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
        x1: 24,
        y1: 24,
        x2: 935,
        y2: 515,
        color: img.ColorRgb8(51, 69, 83),
        thickness: 4);
    final label = name.length > 60 ? '${name.substring(0, 57)}...' : name;
    img.drawString(image, label,
        font: img.arial48, x: 60, y: 230, color: img.ColorRgb8(230, 236, 240));
    return Uint8List.fromList(img.encodePng(image));
  }
}
