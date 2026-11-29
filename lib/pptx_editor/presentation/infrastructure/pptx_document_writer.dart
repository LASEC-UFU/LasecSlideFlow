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
          }
          continue;
        }
        final node = _shape(xml, id);
        if (node == null) continue;
        _applyGeometry(node, layer, document.source);
        _applyContent(node, layer.content);
      }
      replacements[path] = Uint8List.fromList(
        utf8.encode(xml.toXmlString(pretty: false)),
      );
    }

    final output = Archive();
    for (final file in source.files.where((file) => file.isFile)) {
      final bytes = replacements[file.name] ??
          Uint8List.fromList(file.content as List<int>);
      output.addFile(ArchiveFile(file.name, bytes.length, bytes));
    }
    return Uint8List.fromList(ZipEncoder().encodeBytes(output));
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
