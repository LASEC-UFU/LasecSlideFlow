import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Dados de quiz que acompanham, mas não substituem, uma apresentação PPTX.
class SlideFlowQuizPackage {
  const SlideFlowQuizPackage({
    required this.title,
    required this.moodleXmlByQuizId,
    this.media = const {},
  });

  final String title;

  /// Chave usada em `quiz_id` no texto alternativo do PPTX → XML Moodle.
  final Map<String, String> moodleXmlByQuizId;
  final Map<String, Uint8List> media;
}

/// Formato `.slideflow`: ZIP portátil só para atividades interativas.
///
/// Estrutura:
/// - `manifest.json`
/// - `quiz/<quiz_id>.xml`
/// - `media/...` (quando a questão precisar de imagens/áudio próprios)
class SlideFlowQuizPackageService {
  static const manifestPath = 'manifest.json';
  static const format = 'lasec_slide_flow_quiz';
  static const version = 1;

  Uint8List encode(SlideFlowQuizPackage source) {
    if (source.moodleXmlByQuizId.isEmpty) {
      throw const FormatException('O pacote precisa conter ao menos um quiz.');
    }
    final archive = Archive();
    final quizzes = <Map<String, String>>[];
    for (final entry in source.moodleXmlByQuizId.entries) {
      if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(entry.key)) {
        throw FormatException('quiz_id inválido: ${entry.key}');
      }
      final path = 'quiz/${entry.key}.xml';
      _addText(archive, path, entry.value);
      quizzes.add({'id': entry.key, 'path': path});
    }
    for (final entry in source.media.entries) {
      if (!entry.key.startsWith('media/') || entry.key.contains('..')) {
        throw FormatException('Caminho de mídia inválido: ${entry.key}');
      }
      archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }
    _addText(
        archive,
        manifestPath,
        jsonEncode({
          'format': format,
          'version': version,
          'title': source.title,
          'quizzes': quizzes,
        }));
    return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
  }

  SlideFlowQuizPackage decode(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    final files = <String, ArchiveFile>{
      for (final file in archive.files.where((file) => file.isFile))
        file.name: file,
    };
    final manifestFile = files[manifestPath];
    if (manifestFile == null) {
      throw const FormatException('Pacote sem manifesto.');
    }
    final manifest = jsonDecode(_text(manifestFile));
    if (manifest is! Map ||
        manifest['format'] != format ||
        manifest['version'] != version) {
      throw const FormatException('Arquivo .slideflow não compatível.');
    }
    final quizzes = <String, String>{};
    for (final item in (manifest['quizzes'] as List? ?? const [])) {
      if (item is! Map) {
        throw const FormatException('Entrada de quiz inválida.');
      }
      final id = '${item['id'] ?? ''}';
      final path = '${item['path'] ?? ''}';
      if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id) || path != 'quiz/$id.xml') {
        throw const FormatException('Referência de quiz inválida.');
      }
      final quizFile = files[path];
      if (quizFile == null) {
        throw FormatException('Quiz ausente: $id');
      }
      quizzes[id] = _text(quizFile);
    }
    if (quizzes.isEmpty) {
      throw const FormatException('Pacote sem quizzes.');
    }
    final media = <String, Uint8List>{};
    for (final entry
        in files.entries.where((entry) => entry.key.startsWith('media/'))) {
      media[entry.key] = Uint8List.fromList(entry.value.content as List<int>);
    }
    return SlideFlowQuizPackage(
      title: '${manifest['title'] ?? 'Atividades SlideFlow'}',
      moodleXmlByQuizId: quizzes,
      media: media,
    );
  }

  static void _addText(Archive archive, String path, String value) {
    final bytes = utf8.encode(value);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  static String _text(ArchiveFile file) =>
      utf8.decode(file.content as List<int>);
}
