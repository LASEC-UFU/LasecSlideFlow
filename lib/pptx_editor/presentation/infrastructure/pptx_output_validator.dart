import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as path_util;
import 'package:xml/xml.dart';

/// Checks the generated package before it is offered as a saved PowerPoint.
class PptxOutputValidator {
  void validate(Uint8List bytes, {required int expectedSlides}) {
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    final parts = <String, Uint8List>{};
    for (final entry in archive.files.where((entry) => entry.isFile)) {
      final name = entry.name.replaceAll('\\', '/');
      if (name.startsWith('/') ||
          path_util.posix.normalize(name) != name ||
          parts.containsKey(name)) {
        throw FormatException('Parte PPTX inválida ou duplicada: $name');
      }
      parts[name] = Uint8List.fromList(entry.content as List<int>);
    }

    XmlElement readXml(String name) {
      final part = parts[name];
      if (part == null) throw FormatException('Parte PPTX ausente: $name');
      try {
        return XmlDocument.parse(utf8.decode(part)).rootElement;
      } catch (error) {
        throw FormatException('XML PPTX inválido em $name: $error');
      }
    }

    final types = readXml('[Content_Types].xml');
    if (types.name.local != 'Types') {
      throw const FormatException('Tipos de conteúdo PPTX inválidos.');
    }
    for (final name in parts.keys
        .where((name) => name.endsWith('.xml') || name.endsWith('.rels'))) {
      readXml(name);
    }
    final manifest = readXml('ppt/presentation.xml');
    final relationships = readXml('ppt/_rels/presentation.xml.rels');
    if (manifest.name.local != 'presentation' ||
        relationships.name.local != 'Relationships') {
      throw const FormatException('Manifesto PPTX inválido.');
    }
    final slideIds = manifest.descendants
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'sldId')
        .toList();
    if (slideIds.length != expectedSlides) {
      throw FormatException(
          'PPTX contém ${slideIds.length} slides; esperado: $expectedSlides.');
    }
    final relations = <String, String>{};
    for (final element in relationships.children.whereType<XmlElement>()) {
      if (element.name.local != 'Relationship' ||
          !((element.getAttribute('Type') ?? '').endsWith('/slide'))) {
        continue;
      }
      final id = element.getAttribute('Id');
      final target = element.getAttribute('Target');
      if (id == null || target == null || relations.containsKey(id)) {
        throw const FormatException('Relacionamento de slide inválido.');
      }
      final uri = Uri.parse(target);
      if (uri.hasScheme || uri.hasAuthority || uri.path.isEmpty) {
        throw FormatException('Alvo de slide inválido: $target');
      }
      final part = uri.path.startsWith('/')
          ? uri.path.substring(1)
          : path_util.posix.normalize(path_util.posix.join('ppt', uri.path));
      if (part.startsWith('../') || !part.startsWith('ppt/')) {
        throw FormatException('Alvo de slide fora do pacote: $target');
      }
      relations[id] = part;
    }
    final seen = <String>{};
    for (final element in slideIds) {
      final id = element.attributes
          .where((attribute) =>
              attribute.name.local == 'id' && attribute.name.prefix == 'r')
          .firstOrNull
          ?.value;
      final path = relations[id];
      if (path == null ||
          !seen.add(path) ||
          readXml(path).name.local != 'sld') {
        throw FormatException('Slide PPTX sem parte válida: $id');
      }
    }
  }
}
