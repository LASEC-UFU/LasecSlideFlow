import 'dart:io';

import 'dashboard_packer.dart';

/// Lê todos os arquivos de [directory] (caminho relativo com `/` → bytes),
/// ignorando arquivos e pastas ocultos.
Map<String, List<int>> readDashboardDirectory(Directory directory) {
  final root = directory.absolute.path;
  final files = <String, List<int>>{};
  for (final entity in directory.listSync(recursive: true)) {
    if (entity is! File) continue;
    final relative = entity.absolute.path
        .substring(root.length)
        .replaceAll(r'\', '/')
        .replaceFirst(RegExp('^/+'), '');
    if (relative.split('/').any((part) => part.startsWith('.'))) continue;
    files[relative] = entity.readAsBytesSync();
  }
  return files;
}

/// Empacota o projeto de [path]: a pasta do projeto, o index.html dentro
/// dela, um .zip com o projeto ou um .lazecdashboard pronto (validado e
/// devolvido como está). Só lê arquivos: nada do projeto é executado.
DashboardPackResult packDashboardProject(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.lazecdashboard')) {
    return DashboardPacker.validatePackage(File(path).readAsBytesSync());
  }
  if (lower.endsWith('.zip')) {
    final zip = DashboardPacker.filesFromZip(File(path).readAsBytesSync());
    return DashboardPacker.packProject(zip.files,
        folderName: zip.folder ?? _baseName(path, stripExtension: true));
  }
  final directory = FileSystemEntity.isDirectorySync(path)
      ? Directory(path)
      : File(path).parent;
  return DashboardPacker.packProject(readDashboardDirectory(directory),
      folderName: _baseName(directory.absolute.path));
}

String _baseName(String path, {bool stripExtension = false}) {
  final name = path
      .replaceAll(r'\', '/')
      .split('/')
      .lastWhere((s) => s.isNotEmpty, orElse: () => 'projeto-web');
  if (!stripExtension || !name.contains('.')) return name;
  return name.substring(0, name.lastIndexOf('.'));
}
