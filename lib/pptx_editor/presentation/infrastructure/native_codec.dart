import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../models/pptx_models.dart';

/// Explicit, versioned-project codec for rich legacy payloads. No reflection.
Object? encodeNative(Object? value) {
  if (value == null || value is String || value is num || value is bool) {
    return value;
  }
  if (value is Uint8List) return base64Encode(value);
  if (value is Color) return value.toARGB32();
  if (value is Enum) return value.name;
  if (value is List) return value.map(encodeNative).toList();
  if (value is Map) {
    return value.map((k, v) => MapEntry(k.toString(), encodeNative(v)));
  }
  return switch (value) {
    PresentationData() => {
        'type': 'PresentationData',
        'slides': encodeNative(value.slides),
        'slideWidthEmu': encodeNative(value.slideWidthEmu),
        'slideHeightEmu': encodeNative(value.slideHeightEmu),
        'theme': encodeNative(value.theme),
        'embeddedFonts': encodeNative(value.embeddedFonts),
      },
    EmbeddedFontFace() => {
        'type': 'EmbeddedFontFace',
        'family': encodeNative(value.family),
        'bold': encodeNative(value.bold),
        'italic': encodeNative(value.italic),
        'bytes': encodeNative(value.bytes),
      },
    OOXMLTheme() => {
        'type': 'OOXMLTheme',
        'colorScheme': encodeNative(value.colorScheme),
        'majorFontLatin': encodeNative(value.majorFontLatin),
        'minorFontLatin': encodeNative(value.minorFontLatin),
      },
    SlideData() => {
        'type': 'SlideData',
        'index': encodeNative(value.index),
        'elements': encodeNative(value.elements),
        'background': encodeNative(value.background),
        'animSteps': encodeNative(value.animSteps),
        'transitionMs': encodeNative(value.transitionMs),
        'notes': encodeNative(value.notes),
      },
    SlideBackground() => {
        'type': 'SlideBackground',
        'fill': encodeNative(value.fill),
        'imageBytes': encodeNative(value.imageBytes),
      },
    ShapeElement() => {
        'type': 'ShapeElement',
        'xEmu': encodeNative(value.xEmu),
        'yEmu': encodeNative(value.yEmu),
        'cxEmu': encodeNative(value.cxEmu),
        'cyEmu': encodeNative(value.cyEmu),
        'zOrder': encodeNative(value.zOrder),
        'rotationDeg': encodeNative(value.rotationDeg),
        'shapeId': encodeNative(value.shapeId),
        'commandText': encodeNative(value.commandText),
        'presetGeometry': encodeNative(value.presetGeometry),
        'fill': encodeNative(value.fill),
        'outline': encodeNative(value.outline),
        'paragraphs': encodeNative(value.paragraphs),
        'bodyProps': encodeNative(value.bodyProps),
        'adjValue': encodeNative(value.adjValue),
        'altText': encodeNative(value.altText),
        'placeholderType': encodeNative(value.placeholderType),
      },
    ImageElement() => {
        'type': 'ImageElement',
        'xEmu': encodeNative(value.xEmu),
        'yEmu': encodeNative(value.yEmu),
        'cxEmu': encodeNative(value.cxEmu),
        'cyEmu': encodeNative(value.cyEmu),
        'zOrder': encodeNative(value.zOrder),
        'rotationDeg': encodeNative(value.rotationDeg),
        'shapeId': encodeNative(value.shapeId),
        'commandText': encodeNative(value.commandText),
        'imageBytes': encodeNative(value.imageBytes),
        'mimeType': encodeNative(value.mimeType),
        'altText': encodeNative(value.altText),
      },
    TableElement() => {
        'type': 'TableElement',
        'xEmu': encodeNative(value.xEmu),
        'yEmu': encodeNative(value.yEmu),
        'cxEmu': encodeNative(value.cxEmu),
        'cyEmu': encodeNative(value.cyEmu),
        'zOrder': encodeNative(value.zOrder),
        'shapeId': encodeNative(value.shapeId),
        'commandText': encodeNative(value.commandText),
        'rows': encodeNative(value.rows),
        'colWidthsEmu': encodeNative(value.colWidthsEmu),
      },
    SlideTableRow() => {
        'type': 'SlideTableRow',
        'cells': encodeNative(value.cells),
        'heightEmu': encodeNative(value.heightEmu),
      },
    SlideTableCell() => {
        'type': 'SlideTableCell',
        'paragraphs': encodeNative(value.paragraphs),
        'fill': encodeNative(value.fill),
        'gridSpan': encodeNative(value.gridSpan),
      },
    TextParagraph() => {
        'type': 'TextParagraph',
        'runs': encodeNative(value.runs),
        'props': encodeNative(value.props),
        'endProps': encodeNative(value.endProps),
      },
    TextRun() => {
        'type': 'TextRun',
        'text': encodeNative(value.text),
        'props': encodeNative(value.props),
      },
    ParagraphProperties() => {
        'type': 'ParagraphProperties',
        'alignment': encodeNative(value.alignment),
        'spaceBeforePt': encodeNative(value.spaceBeforePt),
        'spaceBeforePct': encodeNative(value.spaceBeforePct),
        'spaceAfterPt': encodeNative(value.spaceAfterPt),
        'spaceAfterPct': encodeNative(value.spaceAfterPct),
        'lineSpacingPct': encodeNative(value.lineSpacingPct),
        'lineSpacingPt': encodeNative(value.lineSpacingPt),
        'marLeftEmu': encodeNative(value.marLeftEmu),
        'level': encodeNative(value.level),
        'bullet': encodeNative(value.bullet),
      },
    RunProperties() => {
        'type': 'RunProperties',
        'fontSizePt': encodeNative(value.fontSizePt),
        'letterSpacingPt': encodeNative(value.letterSpacingPt),
        'baselinePct': encodeNative(value.baselinePct),
        'kerningPt': encodeNative(value.kerningPt),
        'capsType': encodeNative(value.capsType),
        'bold': encodeNative(value.bold),
        'italic': encodeNative(value.italic),
        'underline': encodeNative(value.underline),
        'underlineStyle': encodeNative(value.underlineStyle),
        'underlineColor': encodeNative(value.underlineColor),
        'strikethrough': encodeNative(value.strikethrough),
        'doubleStrikethrough': encodeNative(value.doubleStrikethrough),
        'color': encodeNative(value.color),
        'fontFamily': encodeNative(value.fontFamily),
        'isPlaceholder': encodeNative(value.isPlaceholder),
      },
    BulletSpec() => {
        'type': 'BulletSpec',
        'char': encodeNative(value.char),
        'isAutoNum': encodeNative(value.isAutoNum),
        'color': encodeNative(value.color),
        'sizePct': encodeNative(value.sizePct),
      },
    TextBodyProperties() => {
        'type': 'TextBodyProperties',
        'vertAlign': encodeNative(value.vertAlign),
        'wordWrap': encodeNative(value.wordWrap),
        'insetLeftEmu': encodeNative(value.insetLeftEmu),
        'insetRightEmu': encodeNative(value.insetRightEmu),
        'insetTopEmu': encodeNative(value.insetTopEmu),
        'insetBottomEmu': encodeNative(value.insetBottomEmu),
        'fontScale': encodeNative(value.fontScale),
        'lineSpaceReduction': encodeNative(value.lineSpaceReduction),
      },
    SolidFill() => {'type': 'SolidFill', 'color': encodeNative(value.color)},
    GradientFill() => {
        'type': 'GradientFill',
        'stops': encodeNative(value.stops),
        'angleDeg': encodeNative(value.angleDeg),
      },
    GradientStop() => {
        'type': 'GradientStop',
        'color': encodeNative(value.color),
        'position': encodeNative(value.position),
      },
    PatternFill() => {
        'type': 'PatternFill',
        'foreground': encodeNative(value.foreground),
        'background': encodeNative(value.background),
      },
    NoFill() => {'type': 'NoFill'},
    ShapeLine() => {
        'type': 'ShapeLine',
        'color': encodeNative(value.color),
        'widthPt': encodeNative(value.widthPt),
      },
    _ => throw FormatException('Unsupported payload: ${value.runtimeType}'),
  };
}

Object decodeNative(Object? value) {
  final m = value as Map<String, dynamic>;
  return switch (m['type']) {
    'PresentationData' => PresentationData(
        slides: List<SlideData>.unmodifiable(
          (m['slides'] as List).map((item) => decodeNative(item) as SlideData),
        ),
        slideWidthEmu: (m['slideWidthEmu'] as num).toDouble(),
        slideHeightEmu: (m['slideHeightEmu'] as num).toDouble(),
        theme: decodeNative(m['theme']) as OOXMLTheme,
        embeddedFonts: List<EmbeddedFontFace>.unmodifiable(
          (m['embeddedFonts'] as List).map(
            (item) => decodeNative(item) as EmbeddedFontFace,
          ),
        ),
      ),
    'EmbeddedFontFace' => EmbeddedFontFace(
        family: m['family'] as String,
        bold: m['bold'] as bool,
        italic: m['italic'] as bool,
        bytes: base64Decode(m['bytes'] as String).asUnmodifiableView(),
      ),
    'OOXMLTheme' => OOXMLTheme(
        colorScheme: Map<String, Color>.unmodifiable(
          (m['colorScheme'] as Map<String, dynamic>).map(
            (key, value) => MapEntry(key, Color(value as int)),
          ),
        ),
        majorFontLatin: m['majorFontLatin'] as String,
        minorFontLatin: m['minorFontLatin'] as String,
      ),
    'SlideData' => SlideData(
        index: m['index'] as int,
        elements: List<SlideElement>.unmodifiable(
          (m['elements'] as List).map(
            (item) => decodeNative(item) as SlideElement,
          ),
        ),
        background: m['background'] == null
            ? null
            : decodeNative(m['background']) as SlideBackground,
        animSteps: List<List<int>>.unmodifiable(
          (m['animSteps'] as List).map(
            (row) => List<int>.unmodifiable((row as List).cast<int>()),
          ),
        ),
        transitionMs: m['transitionMs'] as int,
        notes: m['notes'] == null ? null : m['notes'] as String,
      ),
    'SlideBackground' => SlideBackground(
        fill: m['fill'] == null ? null : decodeNative(m['fill']) as ShapeFill,
        imageBytes: m['imageBytes'] == null
            ? null
            : base64Decode(m['imageBytes'] as String).asUnmodifiableView(),
      ),
    'ShapeElement' => ShapeElement(
        xEmu: (m['xEmu'] as num).toDouble(),
        yEmu: (m['yEmu'] as num).toDouble(),
        cxEmu: (m['cxEmu'] as num).toDouble(),
        cyEmu: (m['cyEmu'] as num).toDouble(),
        zOrder: m['zOrder'] as int,
        rotationDeg: m['rotationDeg'] == null
            ? null
            : (m['rotationDeg'] as num).toDouble(),
        shapeId: m['shapeId'] as int,
        commandText:
            m['commandText'] == null ? null : m['commandText'] as String,
        presetGeometry:
            m['presetGeometry'] == null ? null : m['presetGeometry'] as String,
        fill: m['fill'] == null ? null : decodeNative(m['fill']) as ShapeFill,
        outline: m['outline'] == null
            ? null
            : decodeNative(m['outline']) as ShapeLine,
        paragraphs: List<TextParagraph>.unmodifiable(
          (m['paragraphs'] as List).map(
            (item) => decodeNative(item) as TextParagraph,
          ),
        ),
        bodyProps: decodeNative(m['bodyProps']) as TextBodyProperties,
        adjValue:
            m['adjValue'] == null ? null : (m['adjValue'] as num).toDouble(),
        altText: m['altText'] == null ? null : m['altText'] as String,
        placeholderType: m['placeholderType'] == null
            ? null
            : m['placeholderType'] as String,
      ),
    'ImageElement' => ImageElement(
        xEmu: (m['xEmu'] as num).toDouble(),
        yEmu: (m['yEmu'] as num).toDouble(),
        cxEmu: (m['cxEmu'] as num).toDouble(),
        cyEmu: (m['cyEmu'] as num).toDouble(),
        zOrder: m['zOrder'] as int,
        rotationDeg: m['rotationDeg'] == null
            ? null
            : (m['rotationDeg'] as num).toDouble(),
        shapeId: m['shapeId'] as int,
        commandText:
            m['commandText'] == null ? null : m['commandText'] as String,
        imageBytes: m['imageBytes'] == null
            ? null
            : base64Decode(m['imageBytes'] as String).asUnmodifiableView(),
        mimeType: m['mimeType'] == null ? null : m['mimeType'] as String,
        altText: m['altText'] == null ? null : m['altText'] as String,
      ),
    'TableElement' => TableElement(
        xEmu: (m['xEmu'] as num).toDouble(),
        yEmu: (m['yEmu'] as num).toDouble(),
        cxEmu: (m['cxEmu'] as num).toDouble(),
        cyEmu: (m['cyEmu'] as num).toDouble(),
        zOrder: m['zOrder'] as int,
        shapeId: m['shapeId'] as int,
        commandText:
            m['commandText'] == null ? null : m['commandText'] as String,
        rows: List<SlideTableRow>.unmodifiable(
          (m['rows'] as List)
              .map((item) => decodeNative(item) as SlideTableRow),
        ),
        colWidthsEmu: List<double>.unmodifiable(
          (m['colWidthsEmu'] as List).map((item) => (item as num).toDouble()),
        ),
      ),
    'SlideTableRow' => SlideTableRow(
        cells: List<SlideTableCell>.unmodifiable(
          (m['cells'] as List).map(
            (item) => decodeNative(item) as SlideTableCell,
          ),
        ),
        heightEmu: (m['heightEmu'] as num).toDouble(),
      ),
    'SlideTableCell' => SlideTableCell(
        paragraphs: List<TextParagraph>.unmodifiable(
          (m['paragraphs'] as List).map(
            (item) => decodeNative(item) as TextParagraph,
          ),
        ),
        fill: m['fill'] == null ? null : decodeNative(m['fill']) as ShapeFill,
        gridSpan: m['gridSpan'] as int,
      ),
    'TextParagraph' => TextParagraph(
        runs: List<TextRun>.unmodifiable(
          (m['runs'] as List).map((item) => decodeNative(item) as TextRun),
        ),
        props: decodeNative(m['props']) as ParagraphProperties,
        endProps: m['endProps'] == null
            ? null
            : decodeNative(m['endProps']) as RunProperties,
      ),
    'TextRun' => TextRun(
        text: m['text'] as String,
        props: decodeNative(m['props']) as RunProperties,
      ),
    'ParagraphProperties' => ParagraphProperties(
        alignment: TextAlign.values.byName(m['alignment'] as String),
        spaceBeforePt: m['spaceBeforePt'] == null
            ? null
            : (m['spaceBeforePt'] as num).toDouble(),
        spaceBeforePct: m['spaceBeforePct'] == null
            ? null
            : (m['spaceBeforePct'] as num).toDouble(),
        spaceAfterPt: m['spaceAfterPt'] == null
            ? null
            : (m['spaceAfterPt'] as num).toDouble(),
        spaceAfterPct: m['spaceAfterPct'] == null
            ? null
            : (m['spaceAfterPct'] as num).toDouble(),
        lineSpacingPct: m['lineSpacingPct'] == null
            ? null
            : (m['lineSpacingPct'] as num).toDouble(),
        lineSpacingPt: m['lineSpacingPt'] == null
            ? null
            : (m['lineSpacingPt'] as num).toDouble(),
        marLeftEmu: m['marLeftEmu'] == null
            ? null
            : (m['marLeftEmu'] as num).toDouble(),
        level: m['level'] as int,
        bullet: m['bullet'] == null
            ? null
            : decodeNative(m['bullet']) as BulletSpec,
      ),
    'RunProperties' => RunProperties(
        fontSizePt: m['fontSizePt'] == null
            ? null
            : (m['fontSizePt'] as num).toDouble(),
        letterSpacingPt: m['letterSpacingPt'] == null
            ? null
            : (m['letterSpacingPt'] as num).toDouble(),
        baselinePct: m['baselinePct'] == null
            ? null
            : (m['baselinePct'] as num).toDouble(),
        kerningPt:
            m['kerningPt'] == null ? null : (m['kerningPt'] as num).toDouble(),
        capsType: m['capsType'] == null ? null : m['capsType'] as String,
        bold: m['bold'] as bool,
        italic: m['italic'] as bool,
        underline: m['underline'] as bool,
        underlineStyle:
            m['underlineStyle'] == null ? null : m['underlineStyle'] as String,
        underlineColor: m['underlineColor'] == null
            ? null
            : Color(m['underlineColor'] as int),
        strikethrough: m['strikethrough'] as bool,
        doubleStrikethrough: m['doubleStrikethrough'] as bool,
        color: m['color'] == null ? null : Color(m['color'] as int),
        fontFamily: m['fontFamily'] == null ? null : m['fontFamily'] as String,
        isPlaceholder: m['isPlaceholder'] as bool,
      ),
    'BulletSpec' => BulletSpec(
        char: m['char'] == null ? null : m['char'] as String,
        isAutoNum: m['isAutoNum'] as bool,
        color: m['color'] == null ? null : Color(m['color'] as int),
        sizePct: m['sizePct'] == null ? null : (m['sizePct'] as num).toDouble(),
      ),
    'TextBodyProperties' => TextBodyProperties(
        vertAlign: VerticalAlignment.values.byName(m['vertAlign'] as String),
        wordWrap: m['wordWrap'] as bool,
        insetLeftEmu: (m['insetLeftEmu'] as num).toDouble(),
        insetRightEmu: (m['insetRightEmu'] as num).toDouble(),
        insetTopEmu: (m['insetTopEmu'] as num).toDouble(),
        insetBottomEmu: (m['insetBottomEmu'] as num).toDouble(),
        fontScale: (m['fontScale'] as num).toDouble(),
        lineSpaceReduction: (m['lineSpaceReduction'] as num).toDouble(),
      ),
    'SolidFill' => SolidFill(Color(m['color'] as int)),
    'GradientFill' => GradientFill(
        stops: List<GradientStop>.unmodifiable(
          (m['stops'] as List)
              .map((item) => decodeNative(item) as GradientStop),
        ),
        angleDeg: (m['angleDeg'] as num).toDouble(),
      ),
    'GradientStop' => GradientStop(
        color: Color(m['color'] as int),
        position: (m['position'] as num).toDouble(),
      ),
    'PatternFill' => PatternFill(
        foreground: Color(m['foreground'] as int),
        background: Color(m['background'] as int),
      ),
    'NoFill' => NoFill(),
    'ShapeLine' => ShapeLine(
        color: m['color'] == null ? null : Color(m['color'] as int),
        widthPt: (m['widthPt'] as num).toDouble(),
      ),
    _ => throw FormatException('Unknown payload type: ${m['type']}'),
  };
}
