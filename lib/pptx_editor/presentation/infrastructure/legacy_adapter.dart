import '../../models/pptx_models.dart';
import '../domain/presentation_document.dart';

/// Rebuilds only edited values; retains all imported rich formatting.
SlideElement materializeLayer(
  PresentationLayer layer,
  PresentationData p,
  int z, {
  List<TextParagraph>? paragraphs,
}) {
  final e = layer.content;
  final scale = p.slideWidthEmu / p.canvasWidth;
  final x = layer.x * scale, y = layer.y * scale;
  final w = layer.width * scale, h = layer.height * scale;
  return switch (e) {
    ShapeElement() => ShapeElement(
        xEmu: x,
        yEmu: y,
        cxEmu: w,
        cyEmu: h,
        zOrder: z,
        rotationDeg: layer.rotation,
        shapeId: e.shapeId,
        commandText: e.commandText,
        presetGeometry: e.presetGeometry,
        fill: e.fill,
        outline: e.outline,
        paragraphs: paragraphs ?? e.paragraphs,
        bodyProps: e.bodyProps,
        adjValue: e.adjValue,
        altText: e.altText,
        placeholderType: e.placeholderType,
      ),
    ImageElement() => ImageElement(
        xEmu: x,
        yEmu: y,
        cxEmu: w,
        cyEmu: h,
        zOrder: z,
        rotationDeg: layer.rotation,
        shapeId: e.shapeId,
        commandText: e.commandText,
        imageBytes: e.imageBytes,
        mimeType: e.mimeType,
        altText: e.altText,
      ),
    TableElement() => TableElement(
        xEmu: x,
        yEmu: y,
        cxEmu: w,
        cyEmu: h,
        zOrder: z,
        shapeId: e.shapeId,
        commandText: e.commandText,
        rows: e.rows,
        colWidthsEmu: e.colWidthsEmu,
      ),
  };
}

ShapeElement replaceLayerText(
  PresentationLayer layer,
  PresentationData p,
  String text,
) {
  final shape = layer.content;
  if (shape is! ShapeElement) {
    throw ArgumentError('Esta camada nÃ£o possui texto editÃ¡vel.');
  }
  final first = shape.paragraphs.firstOrNull;
  final style = first?.runs.firstOrNull?.props ?? RunProperties.empty;
  return materializeLayer(
    layer,
    p,
    shape.zOrder,
    paragraphs: [
      for (final line in text.split('\n'))
        TextParagraph(
          runs: [TextRun(text: line, props: style)],
          props: first?.props ?? const ParagraphProperties(),
          endProps: first?.endProps,
        ),
    ],
  ) as ShapeElement;
}
