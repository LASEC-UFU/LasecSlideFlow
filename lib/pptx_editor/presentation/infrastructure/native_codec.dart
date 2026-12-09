import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import '../../models/pptx_models.dart';

/// Explicit, versioned-project codec for rich legacy payloads. No reflection.
///
/// Campos acrescentados depois da primeira versão são opcionais na leitura,
/// para que projetos salvos anteriormente continuem abrindo.
bool _deferBytes = false;

/// Bytes deixados para o codificador JSON converter um de cada vez.
class _DeferredBytes {
  final Uint8List bytes;
  const _DeferredBytes(this.bytes);
}

/// SHA-256 de `utf8.encode(jsonEncode(encodeNative(value)))` sem montar essa
/// string: imagens grandes viram base64 uma de cada vez e vão direto para o
/// hash. O resultado é idêntico ao cálculo antigo (rascunhos continuam
/// abrindo), mas sem multiplicar o tamanho do arquivo na memória.
Digest nativeContentHash(Object? value) {
  final Object? tree;
  _deferBytes = true;
  try {
    tree = encodeNative(value);
  } finally {
    _deferBytes = false;
  }
  late Digest digest;
  final output = ChunkedConversionSink<Digest>.withCallback(
    (digests) => digest = digests.single,
  );
  final hashInput = sha256.startChunkedConversion(output);
  final encoder = JsonUtf8Encoder(
    null,
    (Object? item) => item is _DeferredBytes
        ? base64Encode(item.bytes)
        : throw JsonUnsupportedObjectError(item),
    64 * 1024,
  );
  final json = encoder.startChunkedConversion(hashInput);
  json.add(tree);
  json.close();
  return digest;
}

Object? encodeNative(Object? value) {
  if (value == null || value is String || value is num || value is bool) {
    return value;
  }
  if (value is Uint8List) {
    return _deferBytes ? _DeferredBytes(value) : base64Encode(value);
  }
  if (value is Color) return value.toARGB32();
  if (value is Enum) return value.name;
  if (value is RelativeRect) {
    return [value.left, value.top, value.right, value.bottom];
  }
  if (value is List) return value.map(encodeNative).toList();
  if (value is Map) {
    return value.map((k, v) => MapEntry(k.toString(), encodeNative(v)));
  }
  final Map<String, Object?> m = switch (value) {
    PresentationData() => {
        'type': 'PresentationData',
        'slides': value.slides,
        'lazecMetadata': value.lazecMetadata,
        'lazecMetadataError': value.lazecMetadataError,
        'lazecResources': value.lazecResources,
        'slideWidthEmu': value.slideWidthEmu,
        'slideHeightEmu': value.slideHeightEmu,
        'theme': value.theme,
        'embeddedFonts': value.embeddedFonts,
      },
    EmbeddedFontFace() => {
        'type': 'EmbeddedFontFace',
        'family': value.family,
        'bold': value.bold,
        'italic': value.italic,
        'bytes': value.bytes,
      },
    OOXMLTheme() => {
        'type': 'OOXMLTheme',
        'colorScheme': value.colorScheme,
        'majorFontLatin': value.majorFontLatin,
        'minorFontLatin': value.minorFontLatin,
        'majorFontEa': value.majorFontEa,
        'minorFontEa': value.minorFontEa,
      },
    SlideData() => {
        'type': 'SlideData',
        'index': value.index,
        'persistentId': value.persistentId,
        'elements': value.elements,
        'background': value.background,
        'animSteps': value.animSteps,
        'nativeAnimations': value.nativeAnimations,
        'transitionMs': value.transitionMs,
        'transitionType': value.transitionType,
        'advanceOnClick': value.advanceOnClick,
        'advanceAfterMs': value.advanceAfterMs,
        'notes': value.notes,
        'hidden': value.hidden,
      },
    SlideBackground() => {
        'type': 'SlideBackground',
        'fill': value.fill,
        'imageBytes': value.imageBytes,
      },
    SlideAnimationData() => {
        'type': 'SlideAnimationData',
        'shapeId': value.shapeId,
        'timingId': value.timingId,
        'effect': value.effect,
        'trigger': value.trigger,
        'duration': value.duration,
        'delay': value.delay,
        'value': value.value,
      },
    ShapeElement() => {
        'type': 'ShapeElement',
        ..._frame(value),
        'presetGeometry': value.presetGeometry,
        'fill': value.fill,
        'outline': value.outline,
        'paragraphs': value.paragraphs,
        'bodyProps': value.bodyProps,
        'adjValue': value.adjValue,
        'adjustValues': value.adjustValues,
        'customGeometry': value.customGeometry?.xml,
        'altText': value.altText,
        'placeholderType': value.placeholderType,
        'isConnector': value.isConnector,
        'startConnection': value.startConnection,
        'endConnection': value.endConnection,
      },
    ConnectorAttachment() => {
        'type': 'ConnectorAttachment',
        'shapeId': value.shapeId,
        'layerId': value.layerId,
        'siteIndex': value.siteIndex,
      },
    ImageElement() => {
        'type': 'ImageElement',
        ..._frame(value),
        'imageBytes': value.imageBytes,
        'mimeType': value.mimeType,
        'altText': value.altText,
        'crop': value.crop,
        'presetGeometry': value.presetGeometry,
        'adjustValues': value.adjustValues,
        'customGeometry': value.customGeometry?.xml,
        'outline': value.outline,
        'adjustments': value.adjustments,
        'fill': value.fill,
      },
    TableElement() => {
        'type': 'TableElement',
        ..._frame(value),
        'rows': value.rows,
        'colWidthsEmu': value.colWidthsEmu,
        'structureEdits': value.structureEdits,
      },
    TableStructureEdit() => {
        'type': 'TableStructureEdit',
        'kind': value.kind,
        'index': value.index,
      },
    ChartElement() => {
        'type': 'ChartElement',
        ..._frame(value),
        'chart': value.chart,
      },
    SlideTableRow() => {
        'type': 'SlideTableRow',
        'cells': value.cells,
        'heightEmu': value.heightEmu,
      },
    SlideTableCell() => {
        'type': 'SlideTableCell',
        'paragraphs': value.paragraphs,
        'fill': value.fill,
        'gridSpan': value.gridSpan,
        'rowSpan': value.rowSpan,
        'hMerge': value.hMerge,
        'vMerge': value.vMerge,
        'borderLeft': value.borderLeft,
        'borderRight': value.borderRight,
        'borderTop': value.borderTop,
        'borderBottom': value.borderBottom,
        'borderDiagDown': value.borderDiagDown,
        'borderDiagUp': value.borderDiagUp,
        'marginLeftEmu': value.marginLeftEmu,
        'marginRightEmu': value.marginRightEmu,
        'marginTopEmu': value.marginTopEmu,
        'marginBottomEmu': value.marginBottomEmu,
        'anchor': value.anchor,
        'vert': value.vert,
      },
    TextParagraph() => {
        'type': 'TextParagraph',
        'runs': value.runs,
        'props': value.props,
        'endProps': value.endProps,
      },
    TextRun() => {'type': 'TextRun', 'text': value.text, 'props': value.props},
    ParagraphProperties() => {
        'type': 'ParagraphProperties',
        'alignment': value.alignment,
        'spaceBeforePt': value.spaceBeforePt,
        'spaceBeforePct': value.spaceBeforePct,
        'spaceAfterPt': value.spaceAfterPt,
        'spaceAfterPct': value.spaceAfterPct,
        'lineSpacingPct': value.lineSpacingPct,
        'lineSpacingPt': value.lineSpacingPt,
        'marLeftEmu': value.marLeftEmu,
        'level': value.level,
        'bullet': value.bullet,
        'indentEmu': value.indentEmu,
        'tabStopsEmu': value.tabStopsEmu,
        'defaultTabEmu': value.defaultTabEmu,
        'distributed': value.distributed,
        'rtl': value.rtl,
      },
    RunProperties() => {
        'type': 'RunProperties',
        'fontSizePt': value.fontSizePt,
        'letterSpacingPt': value.letterSpacingPt,
        'baselinePct': value.baselinePct,
        'kerningPt': value.kerningPt,
        'capsType': value.capsType,
        'bold': value.bold,
        'italic': value.italic,
        'underline': value.underline,
        'underlineStyle': value.underlineStyle,
        'underlineColor': value.underlineColor,
        'strikethrough': value.strikethrough,
        'doubleStrikethrough': value.doubleStrikethrough,
        'color': value.color,
        'fontFamily': value.fontFamily,
        'isPlaceholder': value.isPlaceholder,
        'highlight': value.highlight,
        'outline': value.outline,
        'gradientFill': value.gradientFill,
        'noFill': value.noFill,
        'shadow': value.shadow,
        'glow': value.glow,
        'eastAsianFont': value.eastAsianFont,
        'complexFont': value.complexFont,
        'symbolFont': value.symbolFont,
        'hyperlink': value.hyperlink,
        'hyperlinkTarget': value.hyperlinkTarget,
      },
    BulletSpec() => {
        'type': 'BulletSpec',
        'char': value.char,
        'isAutoNum': value.isAutoNum,
        'color': value.color,
        'sizePct': value.sizePct,
        'autoNumScheme': value.autoNumScheme,
        'startAt': value.startAt,
        'fontFamily': value.fontFamily,
        'sizePts': value.sizePts,
        'imageBytes': value.imageBytes,
      },
    TextBodyProperties() => {
        'type': 'TextBodyProperties',
        'vertAlign': value.vertAlign,
        'wordWrap': value.wordWrap,
        'insetLeftEmu': value.insetLeftEmu,
        'insetRightEmu': value.insetRightEmu,
        'insetTopEmu': value.insetTopEmu,
        'insetBottomEmu': value.insetBottomEmu,
        'fontScale': value.fontScale,
        'lineSpaceReduction': value.lineSpaceReduction,
        'vert': value.vert,
        'columns': value.columns,
        'columnSpacingEmu': value.columnSpacingEmu,
        'rotationDeg': value.rotationDeg,
        'anchorCenter': value.anchorCenter,
        'upright': value.upright,
        'autoFit': value.autoFit,
        'warp': value.warp,
      },
    SolidFill() => {'type': 'SolidFill', 'color': value.color},
    GradientFill() => {
        'type': 'GradientFill',
        'stops': value.stops,
        'angleDeg': value.angleDeg,
        'kind': value.kind,
        'fillToRect': value.fillToRect,
        'scaled': value.scaled,
        'rotateWithShape': value.rotateWithShape,
      },
    GradientStop() => {
        'type': 'GradientStop',
        'color': value.color,
        'position': value.position,
      },
    PatternFill() => {
        'type': 'PatternFill',
        'foreground': value.foreground,
        'background': value.background,
        'preset': value.preset,
      },
    ImageFill() => {
        'type': 'ImageFill',
        'bytes': value.bytes,
        'mimeType': value.mimeType,
        'crop': value.crop,
        'tile': value.tile,
        'tileScaleX': value.tileScaleX,
        'tileScaleY': value.tileScaleY,
        'tileOffsetXEmu': value.tileOffsetXEmu,
        'tileOffsetYEmu': value.tileOffsetYEmu,
        'stretchRect': value.stretchRect,
        'alpha': value.alpha,
      },
    NoFill() => {'type': 'NoFill'},
    LineEnd() => {
        'type': 'LineEnd',
        'kind': value.type,
        'width': value.width,
        'length': value.length,
      },
    ShapeLine() => {
        'type': 'ShapeLine',
        'color': value.color,
        'widthPt': value.widthPt,
        'dash': value.dash,
        'customDash': value.customDash,
        'cap': value.cap,
        'join': value.join,
        'compound': value.compound,
        'headEnd': value.headEnd,
        'tailEnd': value.tailEnd,
        'gradient': value.gradient,
      },
    ShadowEffect() => {
        'type': 'ShadowEffect',
        'color': value.color,
        'blurEmu': value.blurEmu,
        'distEmu': value.distEmu,
        'dirDeg': value.dirDeg,
        'scaleX': value.scaleX,
        'scaleY': value.scaleY,
        'inner': value.inner,
      },
    GlowEffect() => {
        'type': 'GlowEffect',
        'color': value.color,
        'radiusEmu': value.radiusEmu,
      },
    ReflectionEffect() => {
        'type': 'ReflectionEffect',
        'blurEmu': value.blurEmu,
        'startAlpha': value.startAlpha,
        'endAlpha': value.endAlpha,
        'endPos': value.endPos,
        'distEmu': value.distEmu,
      },
    ShapeEffects() => {
        'type': 'ShapeEffects',
        'outerShadow': value.outerShadow,
        'innerShadow': value.innerShadow,
        'glow': value.glow,
        'softEdgeEmu': value.softEdgeEmu,
        'reflection': value.reflection,
      },
    ImageAdjustments() => {
        'type': 'ImageAdjustments',
        'alpha': value.alpha,
        'grayscale': value.grayscale,
        'biLevelThreshold': value.biLevelThreshold,
        'brightness': value.brightness,
        'contrast': value.contrast,
        'duotoneDark': value.duotoneDark,
        'duotoneLight': value.duotoneLight,
        'transparentColor': value.transparentColor,
        'replaceColor': value.replaceColor,
      },
    ChartSpec() => {
        'type': 'ChartSpec',
        'title': value.title,
        'titleStyle': value.titleStyle,
        'plots': value.plots,
        'legend': value.legend,
        'axes': value.axes,
        'chartFill': value.chartFill,
        'chartLine': value.chartLine,
        'plotFill': value.plotFill,
        'textStyle': value.textStyle,
        'roundedCorners': value.roundedCorners,
      },
    ChartPlot() => {
        'type': 'ChartPlot',
        'kind': value.type,
        'barDir': value.barDir,
        'grouping': value.grouping,
        'gapWidth': value.gapWidth,
        'overlap': value.overlap,
        'holeSize': value.holeSize,
        'firstSliceAngle': value.firstSliceAngle,
        'varyColors': value.varyColors,
        'scatterStyle': value.scatterStyle,
        'radarStyle': value.radarStyle,
        'series': value.series,
        'labels': value.labels,
        'axisIds': value.axisIds,
      },
    ChartSeries() => {
        'type': 'ChartSeries',
        'name': value.name,
        'categories': value.categories,
        'values': value.values,
        'xValues': value.xValues,
        'bubbleSizes': value.bubbleSizes,
        'fill': value.fill,
        'line': value.line,
        'marker': value.marker,
        'pointFills': value.pointFills,
        'pointLines': value.pointLines,
        'smooth': value.smooth,
        'explosion': value.explosion,
        'labels': value.labels,
        'numFmt': value.numFmt,
      },
    ChartMarker() => {
        'type': 'ChartMarker',
        'symbol': value.symbol,
        'size': value.size,
        'fill': value.fill,
        'line': value.line,
      },
    ChartAxis() => {
        'type': 'ChartAxis',
        'id': value.id,
        'kind': value.kind,
        'pos': value.pos,
        'deleted': value.deleted,
        'reversed': value.reversed,
        'min': value.min,
        'max': value.max,
        'majorUnit': value.majorUnit,
        'numFmt': value.numFmt,
        'majorGridline': value.majorGridline,
        'minorGridline': value.minorGridline,
        'line': value.line,
        'textStyle': value.textStyle,
        'tickLabelPos': value.tickLabelPos,
        'title': value.title,
        'titleStyle': value.titleStyle,
        'crossAxisId': value.crossAxisId,
        'crosses': value.crosses,
        'crossesAt': value.crossesAt,
        'majorTickMark': value.majorTickMark,
      },
    ChartLegend() => {
        'type': 'ChartLegend',
        'pos': value.pos,
        'overlay': value.overlay,
        'textStyle': value.textStyle,
      },
    ChartDataLabels() => {
        'type': 'ChartDataLabels',
        'showVal': value.showVal,
        'showPercent': value.showPercent,
        'showCatName': value.showCatName,
        'showSerName': value.showSerName,
        'pos': value.pos,
        'numFmt': value.numFmt,
        'textStyle': value.textStyle,
        'separator': value.separator,
      },
    _ => throw FormatException('Unsupported payload: ${value.runtimeType}'),
  };
  return m.map((k, v) => MapEntry(k, k == 'type' ? v : encodeNative(v)));
}

Map<String, Object?> _frame(SlideElement e) => {
      'xEmu': e.xEmu,
      'yEmu': e.yEmu,
      'cxEmu': e.cxEmu,
      'cyEmu': e.cyEmu,
      'zOrder': e.zOrder,
      'rotationDeg': e.rotationDeg,
      'flipH': e.flipH,
      'flipV': e.flipV,
      'shapeId': e.shapeId,
      'groupIds': e.groupIds,
      'hidden': e.hidden,
      'commandText': e.commandText,
      'effects': e.effects,
    };

// ── Leitura ──────────────────────────────────────────────────────────────────

double? _dn(Object? v) => v == null ? null : (v as num).toDouble();
double _d(Object? v, double fallback) => v == null ? fallback : _dn(v)!;
bool _b(Object? v, [bool fallback = false]) => v == null ? fallback : v as bool;
int _i(Object? v, int fallback) => v == null ? fallback : (v as num).toInt();
String? _s(Object? v) => v as String?;
Color? _c(Object? v) => v == null ? null : Color(v as int);
Uint8List? _bytes(Object? v) =>
    v == null ? null : base64Decode(v as String).asUnmodifiableView();
Map<String, Uint8List> _bytesMap(Object? v) => v is Map
    ? Map.unmodifiable({
        for (final entry in v.entries)
          entry.key as String: _bytes(entry.value)!,
      })
    : const {};
RelativeRect? _rect(Object? v) {
  if (v == null) return null;
  final l = (v as List).map((e) => (e as num).toDouble()).toList();
  return RelativeRect.fromLTRB(l[0], l[1], l[2], l[3]);
}

T? _o<T>(Object? v) => v == null ? null : decodeNative(v) as T;
List<T> _list<T>(Object? v) => v == null
    ? List<T>.unmodifiable(const [])
    : List<T>.unmodifiable((v as List).map((e) => decodeNative(e) as T));
List<double> _doubles(Object? v) => v == null
    ? const []
    : List<double>.unmodifiable(
        (v as List).map((e) => (e as num).toDouble()),
      );
List<int> _ints(Object? v) => v == null
    ? const []
    : List<int>.unmodifiable((v as List).map((e) => (e as num).toInt()));
List<double?> _nDoubles(Object? v) =>
    v == null ? const [] : List<double?>.unmodifiable((v as List).map(_dn));
Map<String, double> _adj(Object? v) => v == null
    ? const {}
    : Map<String, double>.unmodifiable(
        (v as Map).map((k, x) => MapEntry(k as String, (x as num).toDouble())),
      );
Map<int, T> _intMap<T>(Object? v) => v == null
    ? const {}
    : Map<int, T>.unmodifiable(
        (v as Map).map(
          (k, x) => MapEntry(int.parse(k as String), decodeNative(x) as T),
        ),
      );
CustomGeometry? _geom(Object? v) =>
    v == null ? null : CustomGeometry(v as String);

Object decodeNative(Object? value) {
  final m = value as Map<String, dynamic>;
  return switch (m['type']) {
    'PresentationData' => PresentationData(
        slides: _list<SlideData>(m['slides']),
        lazecMetadata: m['lazecMetadata'] is Map
            ? Map<String, Object?>.from(m['lazecMetadata'] as Map)
            : null,
        lazecMetadataError: _s(m['lazecMetadataError']),
        lazecResources: _bytesMap(m['lazecResources']),
        slideWidthEmu: _d(m['slideWidthEmu'], 9144000),
        slideHeightEmu: _d(m['slideHeightEmu'], 6858000),
        theme: decodeNative(m['theme']) as OOXMLTheme,
        embeddedFonts: _list<EmbeddedFontFace>(m['embeddedFonts']),
      ),
    'EmbeddedFontFace' => EmbeddedFontFace(
        family: m['family'] as String,
        bold: _b(m['bold']),
        italic: _b(m['italic']),
        bytes: _bytes(m['bytes'])!,
      ),
    'OOXMLTheme' => OOXMLTheme(
        colorScheme: Map<String, Color>.unmodifiable(
          (m['colorScheme'] as Map<String, dynamic>).map(
            (key, value) => MapEntry(key, Color(value as int)),
          ),
        ),
        majorFontLatin: m['majorFontLatin'] as String,
        minorFontLatin: m['minorFontLatin'] as String,
        majorFontEa: _s(m['majorFontEa']) ?? '',
        minorFontEa: _s(m['minorFontEa']) ?? '',
      ),
    'SlideData' => SlideData(
        index: _i(m['index'], 0),
        persistentId: _s(m['persistentId']),
        elements: _list<SlideElement>(m['elements']),
        background: _o<SlideBackground>(m['background']),
        animSteps: List<List<int>>.unmodifiable(
          ((m['animSteps'] as List?) ?? const []).map(
            (row) => List<int>.unmodifiable((row as List).cast<int>()),
          ),
        ),
        nativeAnimations: _list<SlideAnimationData>(m['nativeAnimations']),
        transitionMs: _i(m['transitionMs'], 500),
        transitionType: _s(m['transitionType']) ?? 'none',
        advanceOnClick: _b(m['advanceOnClick'], true),
        advanceAfterMs: _i(m['advanceAfterMs'], 0),
        notes: _s(m['notes']),
        hidden: _b(m['hidden']),
      ),
    'SlideBackground' => SlideBackground(
        fill: _o<ShapeFill>(m['fill']),
        imageBytes: _bytes(m['imageBytes']),
      ),
    'SlideAnimationData' => SlideAnimationData(
        shapeId: _i(m['shapeId'], 0),
        timingId: m['timingId'] == null ? null : _i(m['timingId'], 0),
        effect: _s(m['effect']) ?? 'appear',
        trigger: _s(m['trigger']) ?? 'onClick',
        duration: _d(m['duration'], 0),
        delay: _d(m['delay'], 0),
        value: _d(m['value'], 100),
      ),
    'ShapeElement' => ShapeElement(
        xEmu: _d(m['xEmu'], 0),
        yEmu: _d(m['yEmu'], 0),
        cxEmu: _d(m['cxEmu'], 0),
        cyEmu: _d(m['cyEmu'], 0),
        zOrder: _i(m['zOrder'], 0),
        rotationDeg: _dn(m['rotationDeg']),
        flipH: _b(m['flipH']),
        flipV: _b(m['flipV']),
        shapeId: _i(m['shapeId'], 0),
        groupIds: _ints(m['groupIds']),
        hidden: _b(m['hidden']),
        commandText: _s(m['commandText']),
        effects: _o<ShapeEffects>(m['effects']),
        presetGeometry: _s(m['presetGeometry']),
        fill: _o<ShapeFill>(m['fill']),
        outline: _o<ShapeLine>(m['outline']),
        paragraphs: _list<TextParagraph>(m['paragraphs']),
        bodyProps: _o<TextBodyProperties>(m['bodyProps']) ??
            TextBodyProperties.defaults,
        adjValue: _dn(m['adjValue']),
        adjustValues: _adj(m['adjustValues']),
        customGeometry: _geom(m['customGeometry']),
        altText: _s(m['altText']),
        placeholderType: _s(m['placeholderType']),
        isConnector: _b(m['isConnector']),
        startConnection: _o<ConnectorAttachment>(m['startConnection']),
        endConnection: _o<ConnectorAttachment>(m['endConnection']),
      ),
    'ConnectorAttachment' => ConnectorAttachment(
        shapeId: m['shapeId'] == null ? null : _i(m['shapeId'], 0),
        layerId: _s(m['layerId']),
        siteIndex: _i(m['siteIndex'], 0),
      ),
    'ImageElement' => ImageElement(
        xEmu: _d(m['xEmu'], 0),
        yEmu: _d(m['yEmu'], 0),
        cxEmu: _d(m['cxEmu'], 0),
        cyEmu: _d(m['cyEmu'], 0),
        zOrder: _i(m['zOrder'], 0),
        rotationDeg: _dn(m['rotationDeg']),
        flipH: _b(m['flipH']),
        flipV: _b(m['flipV']),
        shapeId: _i(m['shapeId'], 0),
        groupIds: _ints(m['groupIds']),
        hidden: _b(m['hidden']),
        commandText: _s(m['commandText']),
        effects: _o<ShapeEffects>(m['effects']),
        imageBytes: _bytes(m['imageBytes']),
        mimeType: _s(m['mimeType']),
        altText: _s(m['altText']),
        crop: _rect(m['crop']),
        presetGeometry: _s(m['presetGeometry']),
        adjustValues: _adj(m['adjustValues']),
        customGeometry: _geom(m['customGeometry']),
        outline: _o<ShapeLine>(m['outline']),
        adjustments: _o<ImageAdjustments>(m['adjustments']),
        fill: _o<ShapeFill>(m['fill']),
      ),
    'TableElement' => TableElement(
        xEmu: _d(m['xEmu'], 0),
        yEmu: _d(m['yEmu'], 0),
        cxEmu: _d(m['cxEmu'], 0),
        cyEmu: _d(m['cyEmu'], 0),
        zOrder: _i(m['zOrder'], 0),
        rotationDeg: _dn(m['rotationDeg']),
        shapeId: _i(m['shapeId'], 0),
        groupIds: _ints(m['groupIds']),
        hidden: _b(m['hidden']),
        commandText: _s(m['commandText']),
        effects: _o<ShapeEffects>(m['effects']),
        rows: _list<SlideTableRow>(m['rows']),
        colWidthsEmu: _doubles(m['colWidthsEmu']),
        structureEdits: _list<TableStructureEdit>(m['structureEdits']),
      ),
    'TableStructureEdit' => TableStructureEdit(
        m['kind'] as String,
        _i(m['index'], 0),
      ),
    'ChartElement' => ChartElement(
        xEmu: _d(m['xEmu'], 0),
        yEmu: _d(m['yEmu'], 0),
        cxEmu: _d(m['cxEmu'], 0),
        cyEmu: _d(m['cyEmu'], 0),
        zOrder: _i(m['zOrder'], 0),
        rotationDeg: _dn(m['rotationDeg']),
        shapeId: _i(m['shapeId'], 0),
        groupIds: _ints(m['groupIds']),
        hidden: _b(m['hidden']),
        commandText: _s(m['commandText']),
        effects: _o<ShapeEffects>(m['effects']),
        chart: decodeNative(m['chart']) as ChartSpec,
      ),
    'SlideTableRow' => SlideTableRow(
        cells: _list<SlideTableCell>(m['cells']),
        heightEmu: _d(m['heightEmu'], 0),
      ),
    'SlideTableCell' => SlideTableCell(
        paragraphs: _list<TextParagraph>(m['paragraphs']),
        fill: _o<ShapeFill>(m['fill']),
        gridSpan: _i(m['gridSpan'], 1),
        rowSpan: _i(m['rowSpan'], 1),
        hMerge: _b(m['hMerge']),
        vMerge: _b(m['vMerge']),
        borderLeft: _o<ShapeLine>(m['borderLeft']),
        borderRight: _o<ShapeLine>(m['borderRight']),
        borderTop: _o<ShapeLine>(m['borderTop']),
        borderBottom: _o<ShapeLine>(m['borderBottom']),
        borderDiagDown: _o<ShapeLine>(m['borderDiagDown']),
        borderDiagUp: _o<ShapeLine>(m['borderDiagUp']),
        marginLeftEmu: _d(m['marginLeftEmu'], 91440),
        marginRightEmu: _d(m['marginRightEmu'], 91440),
        marginTopEmu: _d(m['marginTopEmu'], 45720),
        marginBottomEmu: _d(m['marginBottomEmu'], 45720),
        anchor: m['anchor'] == null
            ? VerticalAlignment.top
            : VerticalAlignment.values.byName(m['anchor'] as String),
        vert: _s(m['vert']),
      ),
    'TextParagraph' => TextParagraph(
        runs: _list<TextRun>(m['runs']),
        props: decodeNative(m['props']) as ParagraphProperties,
        endProps: _o<RunProperties>(m['endProps']),
      ),
    'TextRun' => TextRun(
        text: m['text'] as String,
        props: decodeNative(m['props']) as RunProperties,
      ),
    'ParagraphProperties' => ParagraphProperties(
        alignment: TextAlign.values.byName(m['alignment'] as String),
        spaceBeforePt: _dn(m['spaceBeforePt']),
        spaceBeforePct: _dn(m['spaceBeforePct']),
        spaceAfterPt: _dn(m['spaceAfterPt']),
        spaceAfterPct: _dn(m['spaceAfterPct']),
        lineSpacingPct: _dn(m['lineSpacingPct']),
        lineSpacingPt: _dn(m['lineSpacingPt']),
        marLeftEmu: _dn(m['marLeftEmu']),
        level: _i(m['level'], 0),
        bullet: _o<BulletSpec>(m['bullet']),
        indentEmu: _dn(m['indentEmu']),
        tabStopsEmu: _doubles(m['tabStopsEmu']),
        defaultTabEmu: _dn(m['defaultTabEmu']),
        distributed: _b(m['distributed']),
        rtl: _b(m['rtl']),
      ),
    'RunProperties' => RunProperties(
        fontSizePt: _dn(m['fontSizePt']),
        letterSpacingPt: _dn(m['letterSpacingPt']),
        baselinePct: _dn(m['baselinePct']),
        kerningPt: _dn(m['kerningPt']),
        capsType: _s(m['capsType']),
        bold: _b(m['bold']),
        italic: _b(m['italic']),
        underline: _b(m['underline']),
        underlineStyle: _s(m['underlineStyle']),
        underlineColor: _c(m['underlineColor']),
        strikethrough: _b(m['strikethrough']),
        doubleStrikethrough: _b(m['doubleStrikethrough']),
        color: _c(m['color']),
        fontFamily: _s(m['fontFamily']),
        isPlaceholder: _b(m['isPlaceholder']),
        highlight: _c(m['highlight']),
        outline: _o<ShapeLine>(m['outline']),
        gradientFill: _o<GradientFill>(m['gradientFill']),
        noFill: _b(m['noFill']),
        shadow: _o<ShadowEffect>(m['shadow']),
        glow: _o<GlowEffect>(m['glow']),
        eastAsianFont: _s(m['eastAsianFont']),
        complexFont: _s(m['complexFont']),
        symbolFont: _s(m['symbolFont']),
        hyperlink: _b(m['hyperlink']),
        hyperlinkTarget: _s(m['hyperlinkTarget']),
      ),
    'BulletSpec' => BulletSpec(
        char: _s(m['char']),
        isAutoNum: _b(m['isAutoNum']),
        color: _c(m['color']),
        sizePct: _dn(m['sizePct']),
        autoNumScheme: _s(m['autoNumScheme']),
        startAt: _i(m['startAt'], 1),
        fontFamily: _s(m['fontFamily']),
        sizePts: _dn(m['sizePts']),
        imageBytes: _bytes(m['imageBytes']),
      ),
    'TextBodyProperties' => TextBodyProperties(
        vertAlign: VerticalAlignment.values.byName(m['vertAlign'] as String),
        wordWrap: _b(m['wordWrap'], true),
        insetLeftEmu: _d(m['insetLeftEmu'], 91440),
        insetRightEmu: _d(m['insetRightEmu'], 91440),
        insetTopEmu: _d(m['insetTopEmu'], 45720),
        insetBottomEmu: _d(m['insetBottomEmu'], 45720),
        fontScale: _d(m['fontScale'], 1),
        lineSpaceReduction: _d(m['lineSpaceReduction'], 0),
        vert: _s(m['vert']) ?? 'horz',
        columns: _i(m['columns'], 1),
        columnSpacingEmu: _d(m['columnSpacingEmu'], 0),
        rotationDeg: _d(m['rotationDeg'], 0),
        anchorCenter: _b(m['anchorCenter']),
        upright: _b(m['upright']),
        autoFit: _s(m['autoFit']) ?? 'none',
        warp: _s(m['warp']),
      ),
    'SolidFill' => SolidFill(Color(m['color'] as int)),
    'GradientFill' => GradientFill(
        stops: _list<GradientStop>(m['stops']),
        angleDeg: _d(m['angleDeg'], 0),
        kind: _s(m['kind']) ?? 'linear',
        fillToRect: _rect(m['fillToRect']),
        scaled: _b(m['scaled']),
        rotateWithShape: _b(m['rotateWithShape'], true),
      ),
    'GradientStop' => GradientStop(
        color: Color(m['color'] as int),
        position: _d(m['position'], 0),
      ),
    'PatternFill' => PatternFill(
        foreground: Color(m['foreground'] as int),
        background: Color(m['background'] as int),
        preset: _s(m['preset']) ?? 'pct50',
      ),
    'ImageFill' => ImageFill(
        bytes: _bytes(m['bytes'])!,
        mimeType: _s(m['mimeType']),
        crop: _rect(m['crop']),
        tile: _b(m['tile']),
        tileScaleX: _d(m['tileScaleX'], 1),
        tileScaleY: _d(m['tileScaleY'], 1),
        tileOffsetXEmu: _d(m['tileOffsetXEmu'], 0),
        tileOffsetYEmu: _d(m['tileOffsetYEmu'], 0),
        stretchRect: _rect(m['stretchRect']),
        alpha: _d(m['alpha'], 1),
      ),
    'NoFill' => NoFill(),
    'LineEnd' => LineEnd(
        type: _s(m['kind']) ?? 'none',
        width: _s(m['width']) ?? 'med',
        length: _s(m['length']) ?? 'med',
      ),
    'ShapeLine' => ShapeLine(
        color: _c(m['color']),
        widthPt: _d(m['widthPt'], 1),
        dash: _s(m['dash']) ?? 'solid',
        customDash: _doubles(m['customDash']),
        cap: _s(m['cap']) ?? 'flat',
        join: _s(m['join']) ?? 'round',
        compound: _s(m['compound']) ?? 'sng',
        headEnd: _o<LineEnd>(m['headEnd']),
        tailEnd: _o<LineEnd>(m['tailEnd']),
        gradient: _o<GradientFill>(m['gradient']),
      ),
    'ShadowEffect' => ShadowEffect(
        color: Color(m['color'] as int),
        blurEmu: _d(m['blurEmu'], 0),
        distEmu: _d(m['distEmu'], 0),
        dirDeg: _d(m['dirDeg'], 0),
        scaleX: _d(m['scaleX'], 1),
        scaleY: _d(m['scaleY'], 1),
        inner: _b(m['inner']),
      ),
    'GlowEffect' => GlowEffect(
        color: Color(m['color'] as int),
        radiusEmu: _d(m['radiusEmu'], 0),
      ),
    'ReflectionEffect' => ReflectionEffect(
        blurEmu: _d(m['blurEmu'], 0),
        startAlpha: _d(m['startAlpha'], 0.5),
        endAlpha: _d(m['endAlpha'], 0),
        endPos: _d(m['endPos'], 0.9),
        distEmu: _d(m['distEmu'], 0),
      ),
    'ShapeEffects' => ShapeEffects(
        outerShadow: _o<ShadowEffect>(m['outerShadow']),
        innerShadow: _o<ShadowEffect>(m['innerShadow']),
        glow: _o<GlowEffect>(m['glow']),
        softEdgeEmu: _d(m['softEdgeEmu'], 0),
        reflection: _o<ReflectionEffect>(m['reflection']),
      ),
    'ImageAdjustments' => ImageAdjustments(
        alpha: _d(m['alpha'], 1),
        grayscale: _b(m['grayscale']),
        biLevelThreshold: _dn(m['biLevelThreshold']),
        brightness: _d(m['brightness'], 0),
        contrast: _d(m['contrast'], 0),
        duotoneDark: _c(m['duotoneDark']),
        duotoneLight: _c(m['duotoneLight']),
        transparentColor: _c(m['transparentColor']),
        replaceColor: _c(m['replaceColor']),
      ),
    'ChartSpec' => ChartSpec(
        title: _s(m['title']),
        titleStyle: _o<RunProperties>(m['titleStyle']),
        plots: _list<ChartPlot>(m['plots']),
        legend: _o<ChartLegend>(m['legend']),
        axes: _list<ChartAxis>(m['axes']),
        chartFill: _o<ShapeFill>(m['chartFill']),
        chartLine: _o<ShapeLine>(m['chartLine']),
        plotFill: _o<ShapeFill>(m['plotFill']),
        textStyle: _o<RunProperties>(m['textStyle']),
        roundedCorners: _b(m['roundedCorners']),
      ),
    'ChartPlot' => ChartPlot(
        type: m['kind'] as String,
        barDir: _s(m['barDir']) ?? 'col',
        grouping: _s(m['grouping']) ?? 'clustered',
        gapWidth: _d(m['gapWidth'], 150),
        overlap: _d(m['overlap'], 0),
        holeSize: _d(m['holeSize'], 50),
        firstSliceAngle: _d(m['firstSliceAngle'], 0),
        varyColors: _b(m['varyColors']),
        scatterStyle: _s(m['scatterStyle']),
        radarStyle: _s(m['radarStyle']),
        series: _list<ChartSeries>(m['series']),
        labels: _o<ChartDataLabels>(m['labels']),
        axisIds: List<String>.unmodifiable(
          ((m['axisIds'] as List?) ?? const []).cast<String>(),
        ),
      ),
    'ChartSeries' => ChartSeries(
        name: _s(m['name']) ?? '',
        categories: List<String>.unmodifiable(
          ((m['categories'] as List?) ?? const []).cast<String>(),
        ),
        values: _nDoubles(m['values']),
        xValues: m['xValues'] == null ? null : _nDoubles(m['xValues']),
        bubbleSizes:
            m['bubbleSizes'] == null ? null : _nDoubles(m['bubbleSizes']),
        fill: _o<ShapeFill>(m['fill']),
        line: _o<ShapeLine>(m['line']),
        marker: _o<ChartMarker>(m['marker']),
        pointFills: _intMap<ShapeFill>(m['pointFills']),
        pointLines: _intMap<ShapeLine>(m['pointLines']),
        smooth: _b(m['smooth']),
        explosion: _d(m['explosion'], 0),
        labels: _o<ChartDataLabels>(m['labels']),
        numFmt: _s(m['numFmt']),
      ),
    'ChartMarker' => ChartMarker(
        symbol: _s(m['symbol']) ?? 'auto',
        size: _d(m['size'], 5),
        fill: _o<ShapeFill>(m['fill']),
        line: _o<ShapeLine>(m['line']),
      ),
    'ChartAxis' => ChartAxis(
        id: m['id'] as String,
        kind: m['kind'] as String,
        pos: _s(m['pos']) ?? 'b',
        deleted: _b(m['deleted']),
        reversed: _b(m['reversed']),
        min: _dn(m['min']),
        max: _dn(m['max']),
        majorUnit: _dn(m['majorUnit']),
        numFmt: _s(m['numFmt']),
        majorGridline: _o<ShapeLine>(m['majorGridline']),
        minorGridline: _o<ShapeLine>(m['minorGridline']),
        line: _o<ShapeLine>(m['line']),
        textStyle: _o<RunProperties>(m['textStyle']),
        tickLabelPos: _s(m['tickLabelPos']) ?? 'nextTo',
        title: _s(m['title']),
        titleStyle: _o<RunProperties>(m['titleStyle']),
        crossAxisId: _s(m['crossAxisId']),
        crosses: _s(m['crosses']) ?? 'autoZero',
        crossesAt: _dn(m['crossesAt']),
        majorTickMark: _s(m['majorTickMark']) ?? 'out',
      ),
    'ChartLegend' => ChartLegend(
        pos: _s(m['pos']) ?? 'r',
        overlay: _b(m['overlay']),
        textStyle: _o<RunProperties>(m['textStyle']),
      ),
    'ChartDataLabels' => ChartDataLabels(
        showVal: _b(m['showVal']),
        showPercent: _b(m['showPercent']),
        showCatName: _b(m['showCatName']),
        showSerName: _b(m['showSerName']),
        pos: _s(m['pos']),
        numFmt: _s(m['numFmt']),
        textStyle: _o<RunProperties>(m['textStyle']),
        separator: _s(m['separator']) ?? ', ',
      ),
    _ => throw FormatException('Unknown payload type: ${m['type']}'),
  };
}
