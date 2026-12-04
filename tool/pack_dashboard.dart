// Gera um .lazecdashboard a partir de uma pasta com index.html.
//
// Uso:
//   dart run tool/pack_dashboard.dart <pasta> [opções]
//
// Opções:
//   -o, --output <arquivo>   saída (padrão: <pasta>.lazecdashboard)
//       --id <id>            packageId (padrão: nome da pasta)
//       --name <nome>        nome exibido no slide (padrão: <title> do HTML)
//       --entry <arquivo>    ponto de entrada (padrão: index.html)
//       --capability <cap>   state | dashboard-events (pode repetir)
//       --flutter            pasta é um `flutter build web --wasm` (detectado
//                            automaticamente quando há flutter_bootstrap.js)
//       --flutter-keep-all   inclui também fallback JS, CanvasKit e .symbols
//       --preview <png>      imagem do slide antes de executar (preview.png)
//
// Coloque um preview.png (print da tela) na pasta; sem ele é gerada uma
// prévia simples. Veja docs/dashboard-html-package.md.
import 'dart:convert';
import 'dart:io';

import 'dashboard_pack/dashboard_packer.dart';

void main(List<String> arguments) {
  String? folder;
  String? output;
  String? id;
  String? name;
  var entry = 'index.html';
  final capabilities = <String>[];
  var flutter = false;
  var keepAll = false;
  String? preview;
  for (var i = 0; i < arguments.length; i++) {
    final argument = arguments[i];
    String value() {
      if (i + 1 >= arguments.length) _usage('faltou valor para $argument');
      return arguments[++i];
    }

    switch (argument) {
      case '-o':
      case '--output':
        output = value();
      case '--id':
        id = value();
      case '--name':
        name = value();
      case '--entry':
        entry = value();
      case '--capability':
        capabilities.add(value());
      case '--flutter':
        flutter = true;
      case '--flutter-keep-all':
        flutter = true;
        keepAll = true;
      case '--preview':
        preview = value();
      case '-h':
      case '--help':
        _usage(null);
      default:
        if (argument.startsWith('-') || folder != null) {
          _usage('argumento inesperado: $argument');
        }
        folder = argument;
    }
  }
  if (folder == null) _usage('informe a pasta');

  final directory = Directory(folder);
  if (!directory.existsSync()) _usage('pasta não encontrada: $folder');
  final folderName = directory.absolute.uri.pathSegments
      .lastWhere((s) => s.isNotEmpty, orElse: () => 'dashboard');
  final files = DashboardPacker.readDirectory(directory);
  if (!flutter && files.containsKey('flutter_bootstrap.js')) {
    flutter = true;
    stdout.writeln('Build Flutter Web detectado: perfil WebAssembly.');
  }
  if (preview != null) {
    final file = File(preview);
    if (!file.existsSync()) _usage('preview não encontrado: $preview');
    files['preview.png'] = file.readAsBytesSync();
  }
  name ??= _htmlTitle(files[entry]) ?? folderName;
  id ??= folderName.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '-');
  output ??= '${directory.absolute.path.replaceAll(RegExp(r'[\\/]+$'), '')}.lazecdashboard';

  final result = DashboardPacker.pack(files,
      packageId: id,
      name: name,
      entryPoint: entry,
      capabilities: capabilities,
      flutter: flutter,
      flutterKeepAll: keepAll);
  for (final issue in result.issues) {
    stderr.writeln(issue);
  }
  if (!result.ok) {
    stderr.writeln('Pacote não gerado (${result.errors.length} erro(s)).');
    exit(1);
  }
  File(output).writeAsBytesSync(result.bytes!);
  stdout.writeln('OK: $output');
  stdout.writeln('  id: $id | nome: $name | '
      '${result.package!.files.length} arquivo(s) | '
      '${(result.bytes!.length / 1024).toStringAsFixed(1)} KiB');
}

String? _htmlTitle(List<int>? html) {
  if (html == null) return null;
  final match = RegExp(r'<title>\s*([^<]*?)\s*</title>', caseSensitive: false)
      .firstMatch(utf8.decode(html, allowMalformed: true));
  final title = match?.group(1);
  return title == null || title.isEmpty ? null : title;
}

Never _usage(String? problem) {
  if (problem != null) stderr.writeln('Erro: $problem\n');
  stderr.writeln('Uso: dart run tool/pack_dashboard.dart <pasta> '
      '[-o saida.lazecdashboard] [--id id] [--name nome] '
      '[--entry index.html] [--capability state] [--flutter] [--preview p.png]');
  exit(problem == null ? 0 : 64);
}
