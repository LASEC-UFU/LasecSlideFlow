import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';

import 'file_import_service.dart';

class IoFileImportService implements FileImportService {
  @override
  bool get supportsNativePicker => true;

  @override
  Future<ImportedTextFile?> pickTextFile({
    required List<String> allowedExtensions,
    String? dialogTitle,
  }) async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: allowedExtensions,
      dialogTitle: dialogTitle,
    );
    if (picked == null) return null;
    // Android may hand back a content URI with no file path.
    final content = utf8.decode(await picked.readAsBytes());
    return ImportedTextFile(fileName: picked.name, content: content);
  }

  @override
  Future<ImportedTextFile?> readTextFileFromPath(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return null;

    final file = File(trimmed);
    if (!await file.exists()) return null;

    final content = await file.readAsString();
    final fileName =
        file.uri.pathSegments.isEmpty ? trimmed : file.uri.pathSegments.last;
    return ImportedTextFile(fileName: fileName, content: content);
  }
}

FileImportService createFileImportServiceImpl() => IoFileImportService();
