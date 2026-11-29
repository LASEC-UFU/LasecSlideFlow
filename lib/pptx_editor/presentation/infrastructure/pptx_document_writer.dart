import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart' show Color;
import 'package:xml/xml.dart';

import '../../models/pptx_models.dart';
import '../domain/presentation_document.dart';

/// Atualiza um PPTX existente sem reconstruir o pacote Office.
///
/// Todas as partes que o editor não altera (temas, layouts, mídia, gráficos,
/// transições e anotações) são preservadas byte a byte. Para cada shape
/// importado, são aplicadas texto, posição, dimensão, rotação e texto
/// alternativo — onde o marcador invisível `{QUIZ}` é guardado.
class PptxDocumentWriter {
  static const _emuPerCanvasPx = 1.0;

  Uint8List write({
    required Uint8List original,
    required PresentationDocument document,
  }) {
    final source = ZipDecoder().decodeBytes(original, verify: true);
    final replacements = <String, Uint8List>{};
    final additions = <String, Uint8List>{};
    for (final slide in document.slides) {
      final slideIndex = slide.source.index + 1;
      final path = 'ppt/slides/slide$slideIndex.xml';
      ArchiveFile? originalSlide;
      for (final file in source.files) {
        if (file.isFile && file.name == path) {
          originalSlide = file;
          break;
        }
      }
      if (originalSlide == null) continue;
      final xml = XmlDocument.parse(
        utf8.decode(originalSlide.content as List<int>, allowMalformed: true),
      );
      final tree = _descendants(xml, 'spTree').firstOrNull;
      var nextShapeId = _nextShapeId(xml);
      final relPath = 'ppt/slides/_rels/slide$slideIndex.xml.rels';
      final relFile =
          source.files.where((f) => f.isFile && f.name == relPath).firstOrNull;
      final rels = relFile == null
          ? XmlDocument.parse(
              '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>')
          : XmlDocument.parse(
              utf8.decode(relFile.content as List<int>, allowMalformed: true));
      var nextRelationId = _nextRelationId(rels);
      for (final layer in slide.layers) {
        final id = layer.content.shapeId;
        if (id <= 0) {
          // New vector/text objects stay native DrawingML objects. They are
          // never rasterised merely because they were created in SlideFlow.
          if (tree != null && layer.content is ShapeElement) {
            tree.children.add(
              _newShape(
                layer,
                layer.content as ShapeElement,
                nextShapeId++,
                document.source,
              ),
            );
          } else if (tree != null && layer.content is ImageElement) {
            final image = layer.content as ImageElement;
            final bytes = image.imageBytes;
            if (bytes != null && bytes.isNotEmpty) {
              final extension = _imageExtension(image.mimeType);
              final mediaPath = _nextMediaPath(source, additions, extension);
              final relationId = 'rId${nextRelationId++}';
              additions[mediaPath] = bytes;
              rels.rootElement.children.add(_relationship(
                  relationId, '../media/${mediaPath.split('/').last}'));
              tree.children.add(_newPicture(
                  layer, image, nextShapeId++, relationId, document.source));
            }
          }
          continue;
        }
        final node = _shape(xml, id);
        if (node == null) continue;
        _applyGeometry(node, layer, document.source);
        _applyContent(node, layer.content);
      }
      if (tree != null) {
        _applyLayerOrder(tree, slide.layers);
      }
      replacements[path] = Uint8List.fromList(
        utf8.encode(xml.toXmlString(pretty: false)),
      );
      replacements[relPath] =
          Uint8List.fromList(utf8.encode(rels.toXmlString(pretty: false)));
      final notesPath = _notesPath(rels, relPath);
      if (notesPath != null) {
        final notesFile = source.files
            .where((file) => file.isFile && file.name == notesPath)
            .firstOrNull;
        if (notesFile != null) {
          final notes = XmlDocument.parse(
            utf8.decode(notesFile.content as List<int>, allowMalformed: true),
          );
          _writeNotes(notes, slide.notes);
          replacements[notesPath] = Uint8List.fromList(
            utf8.encode(notes.toXmlString(pretty: false)),
          );
        }
      }
    }

    if (additions.isNotEmpty) {
      final contentTypes = source.files
          .where((file) => file.isFile && file.name == '[Content_Types].xml')
          .firstOrNull;
      if (contentTypes != null) {
        final xml = XmlDocument.parse(
          utf8.decode(contentTypes.content as List<int>, allowMalformed: true),
        );
        for (final path in additions.keys) {
          _ensureImageContentType(xml, path);
        }
        replacements['[Content_Types].xml'] = Uint8List.fromList(
          utf8.encode(xml.toXmlString(pretty: false)),
        );
      }
    }

    final output = Archive();
    for (final file in source.files.where((file) => file.isFile)) {
      final bytes = replacements[file.name] ??
          Uint8List.fromList(file.content as List<int>);
      output.addFile(ArchiveFile(file.name, bytes.length, bytes));
    }
    for (final entry in replacements.entries) {
      if (source.files.any((file) => file.isFile && file.name == entry.key)) {
        continue;
      }
      output.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }
    for (final entry in additions.entries) {
      output.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }
    return Uint8List.fromList(ZipEncoder().encodeBytes(output));
  }

  int _nextRelationId(XmlDocument rels) {
    var maximum = 0;
    for (final relation in _descendants(rels, 'Relationship')) {
      final id = relation.getAttribute('Id') ?? '';
      maximum = math.max(
          maximum, int.tryParse(id.replaceFirst(RegExp(r'^rId'), '')) ?? 0);
    }
    return maximum + 1;
  }

  String? _notesPath(XmlDocument rels, String relPath) {
    final relation = _descendants(rels, 'Relationship').firstWhere(
      (node) => (node.getAttribute('Type') ?? '').endsWith('/notesSlide'),
      orElse: () => XmlElement(XmlName('missing')),
    );
    final target = relation.getAttribute('Target');
    if (target == null || target.isEmpty) return null;
    final folder = relPath.substring(0, relPath.lastIndexOf('/_rels/'));
    final segments = <String>[...folder.split('/')];
    for (final segment in target.split('/')) {
      if (segment == '..') {
        if (segments.isNotEmpty) segments.removeLast();
      } else if (segment.isNotEmpty && segment != '.') {
        segments.add(segment);
      }
    }
    return segments.join('/');
  }

  void _writeNotes(XmlDocument xml, String text) {
    final nodes = _descendants(xml, 't');
    if (nodes.isEmpty) return;
    nodes.first.innerText = text;
    for (final node in nodes.skip(1)) {
      node.innerText = '';
    }
  }

  String _nextMediaPath(
      Archive source, Map<String, Uint8List> additions, String extension) {
    var n = 1;
    while (source.files.any((f) => f.name == 'ppt/media/image$n.$extension') ||
        additions.containsKey('ppt/media/image$n.$extension')) {
      n++;
    }
    return 'ppt/media/image$n.$extension';
  }

  String _imageExtension(String? mimeType) => switch (mimeType?.toLowerCase()) {
        'image/jpeg' || 'image/jpg' => 'jpeg',
        'image/gif' => 'gif',
        'image/bmp' => 'bmp',
        'image/tiff' => 'tiff',
        _ => 'png',
      };

  void _ensureImageContentType(XmlDocument xml, String path) {
    final extension = path.split('.').last.toLowerCase();
    if (_descendants(xml, 'Default').any(
      (node) => node.getAttribute('Extension')?.toLowerCase() == extension,
    )) {
      return;
    }
    const types = {
      'png': 'image/png',
      'jpeg': 'image/jpeg',
      'gif': 'image/gif',
      'bmp': 'image/bmp',
      'tiff': 'image/tiff',
    };
    final type = types[extension];
    if (type == null) return;
    final fragment = XmlDocument.parse(
      '<Default xmlns="http://schemas.openxmlformats.org/package/2006/content-types" Extension="$extension" ContentType="$type"/>',
    );
    final element = fragment.rootElement;
    element.remove();
    xml.rootElement.children.add(element);
  }

  XmlElement _relationship(String id, String target) {
    final doc = XmlDocument.parse(
        '<Relationship xmlns="http://schemas.openxmlformats.org/package/2006/relationships" Id="$id" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="$target"/>');
    final element = doc.rootElement;
    element.remove();
    return element;
  }

  XmlElement? _shape(XmlDocument document, int id) {
    for (final shape in _descendants(document, 'sp')) {
      final props = _descendants(shape, 'cNvPr');
      if (props.any((prop) => prop.getAttribute('id') == '$id')) return shape;
    }
    for (final picture in _descendants(document, 'pic')) {
      final props = _descendants(picture, 'cNvPr');
      if (props.any((prop) => prop.getAttribute('id') == '$id')) return picture;
    }
    return null;
  }

  void _applyLayerOrder(XmlElement tree, List<PresentationLayer> layers) {
    final wanted = <XmlElement>[];
    for (final layer in layers) {
      final id = layer.content.shapeId;
      if (id <= 0) continue;
      final node = tree.children.whereType<XmlElement>().firstWhere(
            (element) =>
                {'sp', 'pic', 'cxnSp', 'graphicFrame'}
                    .contains(element.name.local) &&
                _descendants(element, 'cNvPr')
                    .any((prop) => prop.getAttribute('id') == '$id'),
            orElse: () => XmlElement(XmlName('missing')),
          );
      if (node.name.local != 'missing') wanted.add(node);
    }
    if (wanted.length < 2) return;
    for (final node in wanted) {
      node.remove();
    }
    for (final node in wanted) {
      tree.children.add(node);
    }
  }

  int _nextShapeId(XmlDocument document) {
    var maximum = 0;
    for (final prop in _descendants(document, 'cNvPr')) {
      maximum =
          math.max(maximum, int.tryParse(prop.getAttribute('id') ?? '') ?? 0);
    }
    return maximum + 1;
  }

  XmlElement _newShape(
    PresentationLayer layer,
    ShapeElement shape,
    int id,
    PresentationData source,
  ) {
    final scale = source.slideWidthEmu / source.canvasWidth * _emuPerCanvasPx;
    final geometry = switch (shape.presetGeometry) {
      'roundRect' => 'roundRect',
      'ellipse' => 'ellipse',
      _ => 'rect',
    };
    final paragraphs = shape.paragraphs.isEmpty
        ? '<a:p/>'
        : shape.paragraphs.map(_paragraphXml).join();
    final fill = shape.fill is SolidFill
        ? '<a:solidFill><a:srgbClr val="${_rgb((shape.fill as SolidFill).color)}"/></a:solidFill>'
        : shape.fill is NoFill
            ? '<a:noFill/>'
            : '';
    final line = shape.outline == null
        ? ''
        : '<a:ln w="${(shape.outline!.widthPt * 12700).round()}">'
            '${shape.outline!.color == null ? '<a:noFill/>' : '<a:solidFill><a:srgbClr val="${_rgb(shape.outline!.color!)}"/></a:solidFill>'}'
            '</a:ln>';
    final rotation = layer.rotation.abs() < 0.001
        ? ''
        : ' rot="${(layer.rotation * 60000).round()}"';
    final xml =
        '''<p:sp xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
<p:nvSpPr><p:cNvPr id="$id" name="SlideFlow shape $id"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>
<p:spPr><a:xfrm$rotation><a:off x="${(layer.x * scale).round()}" y="${(layer.y * scale).round()}"/><a:ext cx="${(layer.width * scale).round()}" cy="${(layer.height * scale).round()}"/></a:xfrm><a:prstGeom prst="$geometry"><a:avLst/></a:prstGeom>$fill$line</p:spPr>
<p:txBody><a:bodyPr/><a:lstStyle/>$paragraphs</p:txBody></p:sp>''';
    final fragment = XmlDocument.parse(xml);
    final element = fragment.rootElement;
    element.remove();
    return element;
  }

  XmlElement _newPicture(
    PresentationLayer layer,
    ImageElement image,
    int id,
    String relationId,
    PresentationData source,
  ) {
    final scale = source.slideWidthEmu / source.canvasWidth * _emuPerCanvasPx;
    final rotation = layer.rotation.abs() < 0.001
        ? ''
        : ' rot="${(layer.rotation * 60000).round()}"';
    final description =
        image.altText == null ? '' : ' descr="${_escape(image.altText!)}"';
    final xml =
        '''<p:pic xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
<p:nvPicPr><p:cNvPr id="$id" name="SlideFlow image $id"$description/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>
<p:blipFill><a:blip r:embed="$relationId"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>
<p:spPr><a:xfrm$rotation><a:off x="${(layer.x * scale).round()}" y="${(layer.y * scale).round()}"/><a:ext cx="${(layer.width * scale).round()}" cy="${(layer.height * scale).round()}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>''';
    final fragment = XmlDocument.parse(xml);
    final element = fragment.rootElement;
    element.remove();
    return element;
  }

  String _paragraphXml(TextParagraph paragraph) {
    final runs = paragraph.runs.map((run) {
      final props = run.props;
      final size = props.fontSizePt == null
          ? ''
          : ' sz="${(props.fontSizePt! * 100).round()}"';
      final bold = props.bold ? ' b="1"' : '';
      final italic = props.italic ? ' i="1"' : '';
      final font = props.fontFamily == null
          ? ''
          : '<a:latin typeface="${_escape(props.fontFamily!)}"/>';
      final color = props.color == null
          ? ''
          : '<a:solidFill><a:srgbClr val="${_rgb(props.color!)}"/></a:solidFill>';
      return '<a:r><a:rPr$size$bold$italic>$font$color</a:rPr><a:t>${_escape(run.text)}</a:t></a:r>';
    }).join();
    return '<a:p>$runs</a:p>';
  }

  String _rgb(Color color) => (color.toARGB32() & 0x00ffffff)
      .toRadixString(16)
      .padLeft(6, '0')
      .toUpperCase();

  String _escape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  void _applyGeometry(
    XmlElement node,
    PresentationLayer layer,
    PresentationData source,
  ) {
    final scale = source.slideWidthEmu / source.canvasWidth * _emuPerCanvasPx;
    final transforms = _descendants(node, 'xfrm');
    final xfrm = transforms.isEmpty ? null : transforms.first;
    final offsets =
        xfrm == null ? const <XmlElement>[] : _descendants(xfrm, 'off');
    final extents =
        xfrm == null ? const <XmlElement>[] : _descendants(xfrm, 'ext');
    final off = offsets.isEmpty ? null : offsets.first;
    final ext = extents.isEmpty ? null : extents.first;
    if (xfrm == null || off == null || ext == null) return;
    off.setAttribute('x', '${(layer.x * scale).round()}');
    off.setAttribute('y', '${(layer.y * scale).round()}');
    ext.setAttribute('cx', '${(layer.width * scale).round()}');
    ext.setAttribute('cy', '${(layer.height * scale).round()}');
    if (layer.rotation.abs() < 0.001) {
      xfrm.removeAttribute('rot');
    } else {
      xfrm.setAttribute('rot', '${(layer.rotation * 60000).round()}');
    }
  }

  void _applyContent(XmlElement node, SlideElement content) {
    final description = switch (content) {
      ShapeElement(:final altText) => altText,
      ImageElement(:final altText) => altText,
      _ => null,
    };
    if (description != null) {
      final descriptions = _descendants(node, 'cNvPr');
      if (descriptions.isNotEmpty) {
        descriptions.first.setAttribute('descr', description);
      }
    }
    if (content is! ShapeElement) return;
    final text = content.paragraphs
        .map((paragraph) => paragraph.runs.map((run) => run.text).join())
        .join('\n');
    final textNodes = _descendants(node, 't');
    if (textNodes.isEmpty) return;
    textNodes.first.innerText = text;
    for (final extra in textNodes.skip(1)) {
      extra.innerText = '';
    }
  }

  List<XmlElement> _descendants(XmlNode node, String localName) =>
      node.descendants
          .whereType<XmlElement>()
          .where((element) => element.name.local == localName)
          .toList(growable: false);
}
