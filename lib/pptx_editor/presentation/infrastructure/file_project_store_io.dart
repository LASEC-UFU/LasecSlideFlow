import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path_util;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/presentation_document.dart';
import 'presentation_package.dart';
import 'project_store.dart';

/// Versioned, atomic desktop draft store. The previous snapshot remains in
/// `.bak`, and a completed `.tmp` can be recovered after an interrupted rename.
class FilePresentationProjectStore
    implements PresentationProjectStore, BinaryPresentationProjectStore {
  final String key;
  final Directory? directory;

  FilePresentationProjectStore(this.key, {this.directory});

  Future<File> _primary() async {
    final root = directory ??
        Directory(path_util.join(
          (await getApplicationSupportDirectory()).path,
          'presentation_drafts',
        ));
    await root.create(recursive: true);
    return File(path_util.join(
        root.path, '${sha256.convert(utf8.encode(key))}.presentation'));
  }

  Future<List<File>> _existingDrafts() async {
    final primary = await _primary();
    final candidates = [
      primary,
      File('${primary.path}.tmp'),
      File('${primary.path}.bak'),
    ];
    final existing = <File>[];
    for (final file in candidates) {
      if (await file.exists()) existing.add(file);
    }
    existing
        .sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    return existing;
  }

  @override
  Future<PresentationDocument?> readDocument() async {
    final existing = await _existingDrafts();
    Object? lastError;
    for (final file in existing) {
      try {
        return PresentationPackage().decode(await file.readAsBytes());
      } catch (error) {
        lastError = error;
      }
    }
    if (existing.isNotEmpty) {
      throw FormatException(
          'Todos os rascunhos locais estão ilegíveis: $lastError');
    }
    return null;
  }

  @override
  Future<void> writeBytes(Uint8List package) async {
    // Cheap integrity check: the zip opens and has its manifest. Decoding the
    // whole package again would double the memory of every save.
    final archive = ZipDecoder().decodeBytes(package);
    final manifest = archive.findFile(PresentationPackage.manifestPath);
    if (manifest == null || (manifest.readBytes()?.isEmpty ?? true)) {
      throw const FormatException('Pacote de rascunho sem manifesto.');
    }
    final primary = await _primary();
    final temporary = File('${primary.path}.tmp');
    final backup = File('${primary.path}.bak');
    await temporary.writeAsBytes(package, flush: true);
    if (await primary.exists()) {
      if (await backup.exists()) await backup.delete();
      await primary.rename(backup.path);
    }
    await temporary.rename(primary.path);
  }

  /// The original PPTX next to the draft, so exporting after the app is
  /// reopened still uses the deck's own masters and layouts.
  Future<File> _sourceFile() async => File('${(await _primary()).path}.pptx');

  Future<void> writeSource(Uint8List pptx) async {
    final file = await _sourceFile();
    if (await file.exists() && await file.length() == pptx.length) return;
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsBytes(pptx, flush: true);
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  Future<Uint8List?> readSource() async {
    final file = await _sourceFile();
    return await file.exists() ? file.readAsBytes() : null;
  }

  @override
  Future<String?> read() async {
    final primary = await _primary();
    final candidates = [
      primary,
      File('${primary.path}.tmp'),
      File('${primary.path}.bak'),
    ];
    final existing = <File>[];
    for (final file in candidates) {
      if (await file.exists()) existing.add(file);
    }
    existing
        .sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    Object? lastError;
    for (final file in existing) {
      try {
        final bytes = Uint8List.fromList(await file.readAsBytes());
        PresentationPackage().decode(bytes);
        return base64Encode(bytes);
      } catch (error) {
        lastError = error;
      }
    }
    if (existing.isNotEmpty) {
      throw FormatException(
          'Todos os rascunhos locais estão ilegíveis: $lastError');
    }
    // Existing installations stored drafts in SharedPreferences.
    return (await SharedPreferences.getInstance()).getString(key);
  }

  @override
  Future<void> write(String project) async {
    final bytes = base64Decode(project);
    PresentationPackage().decode(Uint8List.fromList(bytes));
    final primary = await _primary();
    final temporary = File('${primary.path}.tmp');
    final backup = File('${primary.path}.bak');
    await temporary.writeAsBytes(bytes, flush: true);
    if (await primary.exists()) {
      if (await backup.exists()) await backup.delete();
      await primary.rename(backup.path);
    }
    await temporary.rename(primary.path);
  }
}
