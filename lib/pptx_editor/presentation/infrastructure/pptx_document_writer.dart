import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../../models/pptx_models.dart';
import '../domain/presentation_document.dart';

/// Atualiza um PPTX existente sem reconstruir o pacote Office.
///
/// Todas as partes que o editor nÃ£o altera (temas, layouts, mÃ­dia, grÃ¡ficos,
/// transiÃ§Ãµes e anotaÃ§Ãµes) sÃ£o preservadas byte a byte. Para cada shape
/// importado, sÃ£o aplicadas texto, posiÃ§Ã£o, dimensÃ£o, rotaÃ§Ã£o e texto
/// alternativo â€” onde o marcador invisÃ­vel `{QUIZ}` Ã© guardado.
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
      for (final layer in slide.layers) {
        final id = layer.content.shapeId;
        if (id <= 0) continue;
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
