import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';
import '../domain/presentation_document.dart';
import 'project_codec.dart';

/// Native .presentation package: presentation.xml plus content-addressed assets.
/// XML is an interchange format; commands operate on the in-memory document.
class PresentationPackage {
  static const manifestPath = 'presentation.xml';
  final codec = PresentationProjectCodec();

  Uint8List encode(PresentationDocument document) {
    final assets = <String, Uint8List>{};
    final manifest = encodeXml(document, assets);
    final archive = Archive();
    final xml = utf8.encode(manifest);
    archive.addFile(ArchiveFile(manifestPath, xml.length, xml));
    for (final asset in assets.entries) {
      // Imagens e mídias já vêm comprimidas: deflate só gastaria tempo.
      archive.addFile(ArchiveFile(asset.key, asset.value.length, asset.value)
        ..compression = CompressionType.none);
    }
    return ZipEncoder().encodeBytes(archive);
  }

  String encodeXml(
    PresentationDocument document,
    Map<String, Uint8List> assets,
  ) {
    final data = jsonDecode(codec.encode(document));
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    builder.element(
      'presentation',
      attributes: {'schemaVersion': '1'},
      nest: () {
        _write(builder, 'document', data, assets);
      },
    );
    return builder.buildDocument().toXmlString(
          pretty: true,
          preserveWhitespace: (node) =>
              node is XmlElement && node.getAttribute('kind') == 'string',
        );
  }

  void _write(
    XmlBuilder b,
    String name,
    dynamic value,
    Map<String, Uint8List> assets,
  ) {
    if ((name == 'bytes' || name == 'imageBytes') && value is String) {
      final bytes = base64Decode(value);
      final path = 'assets/${sha256.convert(bytes)}.bin';
      assets.putIfAbsent(path, () => bytes);
      b.element(name, attributes: {'kind': 'asset', 'path': path});
    } else if (value is Map) {
      b.element(
        name,
        attributes: {'kind': 'object'},
        nest: () {
          for (final entry in value.entries) {
            // Arbitrary theme keys are data, not XML element names.
            b.element(
              'field',
              attributes: {'name': entry.key as String},
              nest: () => _write(
                b,
                entry.key == 'bytes' || entry.key == 'imageBytes'
                    ? entry.key
                    : 'value',
                entry.value,
                assets,
              ),
            );
          }
        },
      );
    } else if (value is List) {
      b.element(
        name,
        attributes: {'kind': 'list'},
        nest: () {
          for (final item in value) {
            _write(b, 'item', item, assets);
          }
        },
      );
    } else {
      final kind = value == null
          ? 'null'
          : value is bool
              ? 'bool'
              : value is num
                  ? 'number'
                  : 'string';
      b.element(name, attributes: {'kind': kind}, nest: value?.toString());
    }
  }

  PresentationDocument decode(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = <String, Uint8List>{};
    var total = 0;
    for (final entry in archive.files.where((e) => e.isFile)) {
      total += entry.size;
      if (total > 256 * 1024 * 1024) {
        throw const FormatException('Pacote excede 256 MB.');
      }
      if (files.containsKey(entry.name)) {
        throw const FormatException('Parte duplicada no pacote.');
      }
      files[entry.name] = entry.content;
    }
    final manifest = files.remove(manifestPath);
    if (manifest == null) {
      throw const FormatException('presentation.xml não encontrado no pacote.');
    }
    return decodeXml(utf8.decode(manifest), files);
  }

  PresentationDocument decodeXml(String xml, Map<String, Uint8List> assets) {
    final root = XmlDocument.parse(xml).rootElement;
    if (root.name.local != 'presentation' ||
        root.getAttribute('schemaVersion') != '1') {
      throw const FormatException(
        'XML de apresentação nativa incompatível. Use importação PPTX para OOXML.',
      );
    }
    final document = root.getElement('document');
    if (document == null) {
      throw const FormatException('Documento ausente no XML.');
    }
    final data = _read(document, assets, 0);
    return codec.decode(jsonEncode(data));
  }

  dynamic _read(XmlElement e, Map<String, Uint8List> assets, int depth) {
    if (depth > 100) {
      throw const FormatException('XML excessivamente aninhado.');
    }
    switch (e.getAttribute('kind')) {
      case 'object':
        final result = <String, dynamic>{};
        for (final field in e.childElements) {
          final name = field.getAttribute('name');
          if (field.name.local != 'field' ||
              name == null ||
              result.containsKey(name) ||
              field.childElements.length != 1) {
            throw const FormatException('Campo XML inválido ou duplicado.');
          }
          result[name] = _read(field.childElements.single, assets, depth + 1);
        }
        return result;
      case 'list':
        return [
          for (final item in e.childElements) _read(item, assets, depth + 1),
        ];
      case 'null':
        return null;
      case 'string':
        return e.innerText;
      case 'bool':
        if (!{'true', 'false'}.contains(e.innerText)) {
          throw const FormatException('Booleano inválido.');
        }
        return e.innerText == 'true';
      case 'number':
        return num.parse(e.innerText);
      case 'asset':
        final path = e.getAttribute('path') ?? '';
        if (!RegExp(r'^assets/[a-f0-9]{64}\.bin$').hasMatch(path)) {
          throw const FormatException('Referência de asset inválida.');
        }
        final bytes = assets[path];
        if (bytes == null) throw FormatException('Asset ausente: $path');
        if ('assets/${sha256.convert(bytes)}.bin' != path) {
          throw const FormatException('Asset corrompido.');
        }
        return base64Encode(bytes);
      default:
        throw const FormatException('Tipo XML desconhecido.');
    }
  }
}
