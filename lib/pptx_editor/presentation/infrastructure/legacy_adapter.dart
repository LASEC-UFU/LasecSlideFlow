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
  final framed = e.copyWith(
    xEmu: x,
    yEmu: y,
    cxEmu: w,
    cyEmu: h,
    zOrder: z,
    rotationDeg: layer.rotation,
  );
  if (paragraphs != null && framed is ShapeElement) {
    return framed.copyWith(paragraphs: paragraphs);
  }
  return framed;
}

ShapeElement replaceLayerText(
  PresentationLayer layer,
  PresentationData p,
  String text,
) {
  final shape = layer.content;
  if (shape is! ShapeElement) {
    throw ArgumentError('Esta camada não possui texto editável.');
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
