import 'dart:typed_data';
import 'package:flutter/material.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Apresentação
// ─────────────────────────────────────────────────────────────────────────────

class PresentationData {
  final List<SlideData> slides;
  final double slideWidthEmu;
  final double slideHeightEmu;
  final OOXMLTheme theme;
  final List<EmbeddedFontFace> embeddedFonts;

  /// Raw Lazec OPC metadata envelope. The presentation domain decodes it into
  /// [PresentationMetadataStore]; the parser model keeps the OPC layer neutral.
  final Map<String, Object?>? lazecMetadata;

  /// Prevents a save from replacing a corrupt Lazec part with an empty store.
  final String? lazecMetadataError;

  /// Verified dashboard package bytes, keyed by their SHA-256 hex digest.
  final Map<String, Uint8List> lazecResources;

  const PresentationData({
    required this.slides,
    required this.slideWidthEmu,
    required this.slideHeightEmu,
    required this.theme,
    this.embeddedFonts = const [],
    this.lazecMetadata,
    this.lazecMetadataError,
    this.lazecResources = const {},
  });

  // Largura de canvas normalizada para 1280 px
  double get canvasWidth => 1280.0;

  double get canvasHeight => slideWidthEmu > 0
      ? canvasWidth * slideHeightEmu / slideWidthEmu
      : canvasWidth * 9 / 16;

  double emuToPx(double emu) =>
      slideWidthEmu > 0 ? emu * canvasWidth / slideWidthEmu : 0;

  /// Converte pontos tipográficos em pixels do canvas (respeita o tamanho
  /// real do slide: 4:3, 16:9, A4…).
  double ptToPx(double pt) => emuToPx(pt * 12700.0);
}

class EmbeddedFontFace {
  final String family;
  final bool bold;
  final bool italic;
  final Uint8List bytes;

  const EmbeddedFontFace({
    required this.family,
    required this.bold,
    required this.italic,
    required this.bytes,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// Tema OOXML
// ─────────────────────────────────────────────────────────────────────────────

class OOXMLTheme {
  final Map<String, Color> colorScheme;
  final String majorFontLatin;
  final String minorFontLatin;
  final String majorFontEa;
  final String minorFontEa;

  const OOXMLTheme({
    required this.colorScheme,
    this.majorFontLatin = 'Calibri',
    this.minorFontLatin = 'Calibri',
    this.majorFontEa = '',
    this.minorFontEa = '',
  });

  Color resolveSchemeColor(String token) {
    return colorScheme[token] ?? const Color(0xFF000000);
  }

  static OOXMLTheme get defaultTheme => OOXMLTheme(
        colorScheme: {
          'dk1': const Color(0xFF000000),
          'lt1': const Color(0xFFFFFFFF),
          'dk2': const Color(0xFF44546A),
          'lt2': const Color(0xFFE7E6E6),
          'accent1': const Color(0xFF4472C4),
          'accent2': const Color(0xFFED7D31),
          'accent3': const Color(0xFFA5A5A5),
          'accent4': const Color(0xFFFFC000),
          'accent5': const Color(0xFF5B9BD5),
          'accent6': const Color(0xFF70AD47),
          'hlink': const Color(0xFF0563C1),
          'folHlink': const Color(0xFF954F72),
        },
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Slide
// ─────────────────────────────────────────────────────────────────────────────

class SlideData {
  final int index;

  /// Stable SlideFlow identity loaded from the Lazec OPC metadata part.
  final String? persistentId;
  final List<SlideElement> elements;
  final SlideBackground? background;

  /// Cada item é um conjunto de shapeIds que aparecem no mesmo clique.
  /// Índice 0 = elementos sempre visíveis (sem animação ou autoStart).
  final List<List<int>> animSteps;

  /// Animações nativas reconhecidas no p:timing, sem descartar o XML original.
  final List<SlideAnimationData> nativeAnimations;

  /// Duração da transição de entrada em ms (0 = sem transição).
  final int transitionMs;
  final String transitionType;
  final bool advanceOnClick;
  final int advanceAfterMs;

  /// Anotações do apresentador extraídas do notesSlide.
  final String? notes;

  /// Slide oculto na apresentação (p:sld/@show="0").
  final bool hidden;

  const SlideData({
    required this.index,
    required this.elements,
    this.persistentId,
    this.background,
    this.animSteps = const [],
    this.nativeAnimations = const [],
    this.transitionMs = 500,
    this.transitionType = 'none',
    this.advanceOnClick = true,
    this.advanceAfterMs = 0,
    this.notes,
    this.hidden = false,
  });

  SlideData copyWith({
    String? persistentId,
    SlideBackground? background,
    int? transitionMs,
    String? transitionType,
    bool? advanceOnClick,
    int? advanceAfterMs,
    bool? hidden,
  }) =>
      SlideData(
        index: index,
        persistentId: persistentId ?? this.persistentId,
        elements: elements,
        background: background ?? this.background,
        animSteps: animSteps,
        nativeAnimations: nativeAnimations,
        transitionMs: transitionMs ?? this.transitionMs,
        transitionType: transitionType ?? this.transitionType,
        advanceOnClick: advanceOnClick ?? this.advanceOnClick,
        advanceAfterMs: advanceAfterMs ?? this.advanceAfterMs,
        notes: notes,
        hidden: hidden ?? this.hidden,
      );
}

class SlideAnimationData {
  final int shapeId;
  final int? timingId;
  final String effect;
  final String trigger;
  final double duration;
  final double delay;
  final double value;

  const SlideAnimationData({
    required this.shapeId,
    this.timingId,
    required this.effect,
    required this.trigger,
    required this.duration,
    required this.delay,
    this.value = 100,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// Fundo do slide
// ─────────────────────────────────────────────────────────────────────────────

class SlideBackground {
  final ShapeFill? fill;
  final Uint8List? imageBytes;

  const SlideBackground({this.fill, this.imageBytes});
}

// ─────────────────────────────────────────────────────────────────────────────
// Elementos do slide (sealed class)
// ─────────────────────────────────────────────────────────────────────────────

sealed class SlideElement {
  final double xEmu;
  final double yEmu;
  final double cxEmu;
  final double cyEmu;
  final int zOrder;
  final double? rotationDeg;

  /// Espelhamento horizontal/vertical (a:xfrm/@flipH, @flipV).
  final bool flipH;
  final bool flipV;

  /// ID do shape no OOXML (cNvPr/@id). Usado para mapeamento de animações.
  final int shapeId;

  /// IDs dos grupos OOXML ancestrais, do mais interno para o mais externo.
  final List<int> groupIds;
  final bool hidden;
  final String? commandText;

  /// Efeitos visuais (sombra, brilho, bordas suaves, reflexo).
  final ShapeEffects? effects;

  const SlideElement({
    required this.xEmu,
    required this.yEmu,
    required this.cxEmu,
    required this.cyEmu,
    required this.zOrder,
    this.rotationDeg,
    this.flipH = false,
    this.flipV = false,
    this.shapeId = 0,
    this.groupIds = const [],
    this.hidden = false,
    this.commandText,
    this.effects,
  });

  /// Cópia com moldura/ordem/identificação alteradas, preservando todos os
  /// demais atributos (inclusive os que venham a ser acrescentados).
  SlideElement copyWith({
    double? xEmu,
    double? yEmu,
    double? cxEmu,
    double? cyEmu,
    int? zOrder,
    double? rotationDeg,
    bool clearRotation = false,
    bool? flipH,
    bool? flipV,
    int? shapeId,
    List<int>? groupIds,
    bool? hidden,
    String? commandText,
    bool clearCommandText = false,
  });
}

/// Native DrawingML connection to a shape's indexed connection site.
class ConnectorAttachment {
  final int? shapeId;
  final String? layerId;
  final int siteIndex;

  const ConnectorAttachment(
      {this.shapeId, this.layerId, required this.siteIndex});
}

/// Shape com ou sem texto (retângulo, elipse, conector, forma livre…)
class ShapeElement extends SlideElement {
  final String? presetGeometry;
  final ShapeFill? fill;
  final ShapeLine? outline;
  final List<TextParagraph> paragraphs;
  final TextBodyProperties bodyProps;

  /// Valor adj para geometrias como roundRect (em unidades 1/100 000).
  final double? adjValue;

  /// Todos os ajustes da geometria (a:avLst): adj, adj1, adj2…
  final Map<String, double> adjustValues;

  /// Geometria personalizada (a:custGeom) — formas livres, ícones, etc.
  final CustomGeometry? customGeometry;

  /// Texto alternativo (cNvPr/@descr). Usado para controle de bordas seletivas.
  final String? altText;

  /// Tipo do placeholder OOXML (p:ph/@type): "title", "ctrTitle", "subTitle",
  /// "body", "dt", "ftr", "sldNum", etc. null = não é placeholder.
  final String? placeholderType;

  /// Verdadeiro para conectores (p:cxnSp) e linhas.
  final bool isConnector;
  final ConnectorAttachment? startConnection;
  final ConnectorAttachment? endConnection;

  const ShapeElement({
    required super.xEmu,
    required super.yEmu,
    required super.cxEmu,
    required super.cyEmu,
    required super.zOrder,
    super.rotationDeg,
    super.flipH,
    super.flipV,
    super.shapeId,
    super.groupIds,
    super.hidden,
    super.commandText,
    super.effects,
    this.presetGeometry,
    this.fill,
    this.outline,
    required this.paragraphs,
    required this.bodyProps,
    this.adjValue,
    this.adjustValues = const {},
    this.customGeometry,
    this.altText,
    this.placeholderType,
    this.isConnector = false,
    this.startConnection,
    this.endConnection,
  });

  @override
  ShapeElement copyWith({
    double? xEmu,
    double? yEmu,
    double? cxEmu,
    double? cyEmu,
    int? zOrder,
    double? rotationDeg,
    bool clearRotation = false,
    bool? flipH,
    bool? flipV,
    int? shapeId,
    List<int>? groupIds,
    bool? hidden,
    String? commandText,
    bool clearCommandText = false,
    ShapeFill? fill,
    ShapeLine? outline,
    List<TextParagraph>? paragraphs,
    TextBodyProperties? bodyProps,
    String? altText,
    String? presetGeometry,
    ShapeEffects? effects,
    ConnectorAttachment? startConnection,
    ConnectorAttachment? endConnection,
    bool clearStartConnection = false,
    bool clearEndConnection = false,
  }) =>
      ShapeElement(
        xEmu: xEmu ?? this.xEmu,
        yEmu: yEmu ?? this.yEmu,
        cxEmu: cxEmu ?? this.cxEmu,
        cyEmu: cyEmu ?? this.cyEmu,
        zOrder: zOrder ?? this.zOrder,
        rotationDeg: clearRotation ? null : (rotationDeg ?? this.rotationDeg),
        flipH: flipH ?? this.flipH,
        flipV: flipV ?? this.flipV,
        shapeId: shapeId ?? this.shapeId,
        groupIds: groupIds ?? this.groupIds,
        hidden: hidden ?? this.hidden,
        commandText:
            clearCommandText ? null : (commandText ?? this.commandText),
        effects: effects ?? this.effects,
        presetGeometry: presetGeometry ?? this.presetGeometry,
        fill: fill ?? this.fill,
        outline: outline ?? this.outline,
        paragraphs: paragraphs ?? this.paragraphs,
        bodyProps: bodyProps ?? this.bodyProps,
        adjValue: adjValue,
        adjustValues: adjustValues,
        customGeometry: customGeometry,
        altText: altText ?? this.altText,
        placeholderType: placeholderType,
        isConnector: isConnector,
        startConnection: clearStartConnection
            ? null
            : (startConnection ?? this.startConnection),
        endConnection:
            clearEndConnection ? null : (endConnection ?? this.endConnection),
      );
}

/// Imagem (p:pic)
class ImageElement extends SlideElement {
  final Uint8List? imageBytes;
  final String? mimeType;
  final String? altText;

  /// Recorte da imagem de origem (a:srcRect) em frações 0..1.
  final RelativeRect? crop;

  /// Forma de recorte (p:spPr/a:prstGeom) — ex.: "ellipse", "roundRect".
  final String? presetGeometry;
  final Map<String, double> adjustValues;
  final CustomGeometry? customGeometry;

  /// Contorno da imagem (p:spPr/a:ln).
  final ShapeLine? outline;

  /// Ajustes de cor (transparência, escala de cinza, brilho/contraste…).
  final ImageAdjustments? adjustments;

  /// Preenchimento atrás da imagem (p:spPr/fill), útil em PNG transparente.
  final ShapeFill? fill;

  const ImageElement({
    required super.xEmu,
    required super.yEmu,
    required super.cxEmu,
    required super.cyEmu,
    required super.zOrder,
    super.rotationDeg,
    super.flipH,
    super.flipV,
    super.shapeId,
    super.groupIds,
    super.hidden,
    super.commandText,
    super.effects,
    this.imageBytes,
    this.mimeType,
    this.altText,
    this.crop,
    this.presetGeometry,
    this.adjustValues = const {},
    this.customGeometry,
    this.outline,
    this.adjustments,
    this.fill,
  });

  @override
  ImageElement copyWith({
    double? xEmu,
    double? yEmu,
    double? cxEmu,
    double? cyEmu,
    int? zOrder,
    double? rotationDeg,
    bool clearRotation = false,
    bool? flipH,
    bool? flipV,
    int? shapeId,
    List<int>? groupIds,
    bool? hidden,
    String? commandText,
    bool clearCommandText = false,
    String? altText,
    Uint8List? imageBytes,
    String? mimeType,
    RelativeRect? crop,
    bool clearCrop = false,
    ShapeLine? outline,
    ImageAdjustments? adjustments,
    ShapeEffects? effects,
  }) =>
      ImageElement(
        xEmu: xEmu ?? this.xEmu,
        yEmu: yEmu ?? this.yEmu,
        cxEmu: cxEmu ?? this.cxEmu,
        cyEmu: cyEmu ?? this.cyEmu,
        zOrder: zOrder ?? this.zOrder,
        rotationDeg: clearRotation ? null : (rotationDeg ?? this.rotationDeg),
        flipH: flipH ?? this.flipH,
        flipV: flipV ?? this.flipV,
        shapeId: shapeId ?? this.shapeId,
        groupIds: groupIds ?? this.groupIds,
        hidden: hidden ?? this.hidden,
        commandText:
            clearCommandText ? null : (commandText ?? this.commandText),
        effects: effects ?? this.effects,
        imageBytes: imageBytes ?? this.imageBytes,
        mimeType: mimeType ?? this.mimeType,
        altText: altText ?? this.altText,
        crop: clearCrop ? null : (crop ?? this.crop),
        presetGeometry: presetGeometry,
        adjustValues: adjustValues,
        customGeometry: customGeometry,
        outline: outline ?? this.outline,
        adjustments: adjustments ?? this.adjustments,
        fill: fill,
      );
}

/// Tabela (p:graphicFrame com tbl)
class TableElement extends SlideElement {
  final List<SlideTableRow> rows;
  final List<double> colWidthsEmu;
  final List<TableStructureEdit> structureEdits;

  const TableElement({
    required super.xEmu,
    required super.yEmu,
    required super.cxEmu,
    required super.cyEmu,
    required super.zOrder,
    super.rotationDeg,
    super.shapeId,
    super.groupIds,
    super.hidden,
    super.commandText,
    super.effects,
    required this.rows,
    this.colWidthsEmu = const [],
    this.structureEdits = const [],
  });

  @override
  TableElement copyWith({
    double? xEmu,
    double? yEmu,
    double? cxEmu,
    double? cyEmu,
    int? zOrder,
    double? rotationDeg,
    bool clearRotation = false,
    bool? flipH,
    bool? flipV,
    int? shapeId,
    List<int>? groupIds,
    bool? hidden,
    String? commandText,
    bool clearCommandText = false,
    List<SlideTableRow>? rows,
    List<double>? colWidthsEmu,
    List<TableStructureEdit>? structureEdits,
  }) =>
      TableElement(
        xEmu: xEmu ?? this.xEmu,
        yEmu: yEmu ?? this.yEmu,
        cxEmu: cxEmu ?? this.cxEmu,
        cyEmu: cyEmu ?? this.cyEmu,
        zOrder: zOrder ?? this.zOrder,
        rotationDeg: clearRotation ? null : (rotationDeg ?? this.rotationDeg),
        shapeId: shapeId ?? this.shapeId,
        groupIds: groupIds ?? this.groupIds,
        hidden: hidden ?? this.hidden,
        commandText:
            clearCommandText ? null : (commandText ?? this.commandText),
        effects: effects,
        rows: rows ?? this.rows,
        colWidthsEmu: colWidthsEmu ?? this.colWidthsEmu,
        structureEdits: structureEdits ?? this.structureEdits,
      );
}

/// Ordered native table changes, relative to the table at the last PPTX open.
class TableStructureEdit {
  final String kind;
  final int index;

  const TableStructureEdit(this.kind, this.index);

  List<SlideTableRow> applyToRows(List<SlideTableRow> source) {
    final rows = [...source];
    if (kind == 'insertRow') {
      if (rows.isEmpty || index < 0 || index > rows.length) {
        throw const FormatException('Índice de inserção de linha inválido.');
      }
      final template = rows[index == 0 ? 0 : index - 1];
      rows.insert(
        index,
        SlideTableRow(
          heightEmu: template.heightEmu,
          cells: [
            for (final cell in template.cells) _blankCell(cell),
          ],
        ),
      );
    } else if (kind == 'deleteRow') {
      if (rows.length <= 1 || index < 0 || index >= rows.length) {
        throw const FormatException('Índice de remoção de linha inválido.');
      }
      rows.removeAt(index);
    } else if (kind == 'insertColumn' || kind == 'deleteColumn') {
      if (rows.isEmpty || rows.any((row) => row.cells.isEmpty)) {
        throw const FormatException('Tabela sem células editáveis.');
      }
      final count = rows.first.cells.length;
      if (rows.any((row) => row.cells.length != count)) {
        throw const FormatException('Grade da tabela irregular.');
      }
      if (kind == 'insertColumn' && (index < 0 || index > count)) {
        throw const FormatException('Índice de inserção de coluna inválido.');
      }
      if (kind == 'deleteColumn' &&
          (count <= 1 || index < 0 || index >= count)) {
        throw const FormatException('Índice de remoção de coluna inválido.');
      }
      for (var row = 0; row < rows.length; row++) {
        final cells = [...rows[row].cells];
        if (kind == 'insertColumn') {
          final template = cells[index == 0 ? 0 : index - 1];
          cells.insert(index, _blankCell(template));
        } else {
          cells.removeAt(index);
        }
        rows[row] = SlideTableRow(cells: cells, heightEmu: rows[row].heightEmu);
      }
    } else {
      throw FormatException('Operação de tabela desconhecida: $kind');
    }
    return rows;
  }

  SlideTableCell _blankCell(SlideTableCell source) {
    final paragraph = source.paragraphs.isEmpty
        ? const TextParagraph(runs: [], props: ParagraphProperties())
        : source.paragraphs.first;
    return source.copyWith(paragraphs: [
      TextParagraph(
        runs: const [],
        props: paragraph.props,
        endProps: paragraph.endProps,
      ),
    ]);
  }

  List<double> applyToColumns(List<double> source) {
    final widths = [...source];
    if (kind == 'insertColumn') {
      if (widths.isEmpty || index < 0 || index > widths.length) {
        throw const FormatException('Grade de colunas inválida.');
      }
      widths.insert(index, widths[index == 0 ? 0 : index - 1]);
    } else if (kind == 'deleteColumn') {
      if (widths.length <= 1 || index < 0 || index >= widths.length) {
        throw const FormatException('Grade de colunas inválida.');
      }
      widths.removeAt(index);
    }
    return widths;
  }
}

class SlideTableRow {
  final List<SlideTableCell> cells;
  final double heightEmu;
  const SlideTableRow({required this.cells, required this.heightEmu});
}

class SlideTableCell {
  final List<TextParagraph> paragraphs;
  final ShapeFill? fill;
  final int gridSpan;

  /// Mesclagem: quantas linhas esta célula ocupa.
  final int rowSpan;

  /// Célula coberta por mesclagem horizontal/vertical (não desenha conteúdo).
  final bool hMerge;
  final bool vMerge;

  /// Bordas resolvidas (célula + estilo de tabela).
  final ShapeLine? borderLeft;
  final ShapeLine? borderRight;
  final ShapeLine? borderTop;
  final ShapeLine? borderBottom;
  final ShapeLine? borderDiagDown;
  final ShapeLine? borderDiagUp;

  /// Margens internas (EMU) e alinhamento vertical.
  final double marginLeftEmu;
  final double marginRightEmu;
  final double marginTopEmu;
  final double marginBottomEmu;
  final VerticalAlignment anchor;
  final String? vert;

  const SlideTableCell({
    required this.paragraphs,
    this.fill,
    this.gridSpan = 1,
    this.rowSpan = 1,
    this.hMerge = false,
    this.vMerge = false,
    this.borderLeft,
    this.borderRight,
    this.borderTop,
    this.borderBottom,
    this.borderDiagDown,
    this.borderDiagUp,
    this.marginLeftEmu = 91440,
    this.marginRightEmu = 91440,
    this.marginTopEmu = 45720,
    this.marginBottomEmu = 45720,
    this.anchor = VerticalAlignment.top,
    this.vert,
  });

  SlideTableCell copyWith({
    List<TextParagraph>? paragraphs,
    ShapeFill? fill,
    int? gridSpan,
    int? rowSpan,
    bool? hMerge,
    bool? vMerge,
  }) =>
      SlideTableCell(
        paragraphs: paragraphs ?? this.paragraphs,
        fill: fill ?? this.fill,
        gridSpan: gridSpan ?? this.gridSpan,
        rowSpan: rowSpan ?? this.rowSpan,
        hMerge: hMerge ?? this.hMerge,
        vMerge: vMerge ?? this.vMerge,
        borderLeft: borderLeft,
        borderRight: borderRight,
        borderTop: borderTop,
        borderBottom: borderBottom,
        borderDiagDown: borderDiagDown,
        borderDiagUp: borderDiagUp,
        marginLeftEmu: marginLeftEmu,
        marginRightEmu: marginRightEmu,
        marginTopEmu: marginTopEmu,
        marginBottomEmu: marginBottomEmu,
        anchor: anchor,
        vert: vert,
      );
}

/// Gráfico (p:graphicFrame com c:chart)
class ChartElement extends SlideElement {
  final ChartSpec chart;

  const ChartElement({
    required super.xEmu,
    required super.yEmu,
    required super.cxEmu,
    required super.cyEmu,
    required super.zOrder,
    super.rotationDeg,
    super.shapeId,
    super.groupIds,
    super.hidden,
    super.commandText,
    super.effects,
    required this.chart,
  });

  @override
  ChartElement copyWith({
    double? xEmu,
    double? yEmu,
    double? cxEmu,
    double? cyEmu,
    int? zOrder,
    double? rotationDeg,
    bool clearRotation = false,
    bool? flipH,
    bool? flipV,
    int? shapeId,
    List<int>? groupIds,
    bool? hidden,
    String? commandText,
    bool clearCommandText = false,
  }) =>
      ChartElement(
        xEmu: xEmu ?? this.xEmu,
        yEmu: yEmu ?? this.yEmu,
        cxEmu: cxEmu ?? this.cxEmu,
        cyEmu: cyEmu ?? this.cyEmu,
        zOrder: zOrder ?? this.zOrder,
        rotationDeg: clearRotation ? null : (rotationDeg ?? this.rotationDeg),
        shapeId: shapeId ?? this.shapeId,
        groupIds: groupIds ?? this.groupIds,
        hidden: hidden ?? this.hidden,
        commandText:
            clearCommandText ? null : (commandText ?? this.commandText),
        effects: effects,
        chart: chart,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Geometria personalizada (a:custGeom)
// ─────────────────────────────────────────────────────────────────────────────

/// Geometria no formato DrawingML: guias (fórmulas) + caminhos.
/// Mantida como XML para ser avaliada pelo mesmo motor das formas
/// predefinidas.
class CustomGeometry {
  final String xml;
  const CustomGeometry(this.xml);
}

// ─────────────────────────────────────────────────────────────────────────────
// Efeitos
// ─────────────────────────────────────────────────────────────────────────────

class ShadowEffect {
  final Color color;
  final double blurEmu;
  final double distEmu;
  final double dirDeg;
  final double scaleX;
  final double scaleY;
  final bool inner;

  const ShadowEffect({
    required this.color,
    this.blurEmu = 0,
    this.distEmu = 0,
    this.dirDeg = 0,
    this.scaleX = 1,
    this.scaleY = 1,
    this.inner = false,
  });
}

class GlowEffect {
  final Color color;
  final double radiusEmu;
  const GlowEffect({required this.color, required this.radiusEmu});
}

class ReflectionEffect {
  final double blurEmu;
  final double startAlpha;
  final double endAlpha;
  final double endPos;
  final double distEmu;
  const ReflectionEffect({
    this.blurEmu = 0,
    this.startAlpha = 0.5,
    this.endAlpha = 0,
    this.endPos = 0.9,
    this.distEmu = 0,
  });
}

class ShapeEffects {
  final ShadowEffect? outerShadow;
  final ShadowEffect? innerShadow;
  final GlowEffect? glow;
  final double softEdgeEmu;
  final ReflectionEffect? reflection;

  const ShapeEffects({
    this.outerShadow,
    this.innerShadow,
    this.glow,
    this.softEdgeEmu = 0,
    this.reflection,
  });

  bool get isEmpty =>
      outerShadow == null &&
      innerShadow == null &&
      glow == null &&
      softEdgeEmu <= 0 &&
      reflection == null;
}

/// Ajustes de cor de imagem (a:blip/*).
class ImageAdjustments {
  /// Opacidade 0..1 (a:alphaModFix).
  final double alpha;
  final bool grayscale;

  /// Limite de preto e branco (a:biLevel/@thresh) 0..1.
  final double? biLevelThreshold;

  /// Brilho e contraste -1..1 (a:lum/@bright, @contrast).
  final double brightness;
  final double contrast;

  /// Duotone (a:duotone) — duas cores.
  final Color? duotoneDark;
  final Color? duotoneLight;

  /// Cor tornada transparente (a:clrChange).
  final Color? transparentColor;

  /// Recolorir (a:clrRepl / a:grayscl + tint).
  final Color? replaceColor;

  const ImageAdjustments({
    this.alpha = 1,
    this.grayscale = false,
    this.biLevelThreshold,
    this.brightness = 0,
    this.contrast = 0,
    this.duotoneDark,
    this.duotoneLight,
    this.transparentColor,
    this.replaceColor,
  });

  ImageAdjustments copyWith({double? alpha}) => ImageAdjustments(
        alpha: alpha ?? this.alpha,
        grayscale: grayscale,
        biLevelThreshold: biLevelThreshold,
        brightness: brightness,
        contrast: contrast,
        duotoneDark: duotoneDark,
        duotoneLight: duotoneLight,
        transparentColor: transparentColor,
        replaceColor: replaceColor,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Gráficos
// ─────────────────────────────────────────────────────────────────────────────

class ChartSpec {
  final String? title;
  final RunProperties? titleStyle;
  final List<ChartPlot> plots;
  final ChartLegend? legend;
  final List<ChartAxis> axes;
  final ShapeFill? chartFill;
  final ShapeLine? chartLine;
  final ShapeFill? plotFill;
  final RunProperties? textStyle;
  final bool roundedCorners;

  const ChartSpec({
    this.title,
    this.titleStyle,
    this.plots = const [],
    this.legend,
    this.axes = const [],
    this.chartFill,
    this.chartLine,
    this.plotFill,
    this.textStyle,
    this.roundedCorners = false,
  });
}

class ChartPlot {
  /// bar, line, pie, pie3D, doughnut, area, scatter, radar, bubble, ofPie.
  final String type;
  final String barDir;
  final String grouping;
  final double gapWidth;
  final double overlap;
  final double holeSize;
  final double firstSliceAngle;
  final bool varyColors;
  final String? scatterStyle;
  final String? radarStyle;
  final List<ChartSeries> series;
  final ChartDataLabels? labels;
  final List<String> axisIds;

  const ChartPlot({
    required this.type,
    this.barDir = 'col',
    this.grouping = 'clustered',
    this.gapWidth = 150,
    this.overlap = 0,
    this.holeSize = 50,
    this.firstSliceAngle = 0,
    this.varyColors = false,
    this.scatterStyle,
    this.radarStyle,
    this.series = const [],
    this.labels,
    this.axisIds = const [],
  });
}

class ChartSeries {
  final String name;
  final List<String> categories;
  final List<double?> values;
  final List<double?>? xValues;
  final List<double?>? bubbleSizes;
  final ShapeFill? fill;
  final ShapeLine? line;
  final ChartMarker? marker;
  final Map<int, ShapeFill> pointFills;
  final Map<int, ShapeLine> pointLines;
  final bool smooth;
  final double explosion;
  final ChartDataLabels? labels;
  final String? numFmt;

  const ChartSeries({
    this.name = '',
    this.categories = const [],
    this.values = const [],
    this.xValues,
    this.bubbleSizes,
    this.fill,
    this.line,
    this.marker,
    this.pointFills = const {},
    this.pointLines = const {},
    this.smooth = false,
    this.explosion = 0,
    this.labels,
    this.numFmt,
  });
}

class ChartMarker {
  /// circle, square, diamond, triangle, x, star, dash, dot, plus, none, auto.
  final String symbol;
  final double size;
  final ShapeFill? fill;
  final ShapeLine? line;
  const ChartMarker({
    this.symbol = 'auto',
    this.size = 5,
    this.fill,
    this.line,
  });
}

class ChartAxis {
  final String id;
  final String kind; // cat, val, date, ser
  final String pos; // b, l, t, r
  final bool deleted;
  final bool reversed;
  final double? min;
  final double? max;
  final double? majorUnit;
  final String? numFmt;
  final ShapeLine? majorGridline;
  final ShapeLine? minorGridline;
  final ShapeLine? line;
  final RunProperties? textStyle;
  final String tickLabelPos;
  final String? title;
  final RunProperties? titleStyle;
  final String? crossAxisId;
  final String crosses;
  final double? crossesAt;
  final String majorTickMark;

  const ChartAxis({
    required this.id,
    required this.kind,
    this.pos = 'b',
    this.deleted = false,
    this.reversed = false,
    this.min,
    this.max,
    this.majorUnit,
    this.numFmt,
    this.majorGridline,
    this.minorGridline,
    this.line,
    this.textStyle,
    this.tickLabelPos = 'nextTo',
    this.title,
    this.titleStyle,
    this.crossAxisId,
    this.crosses = 'autoZero',
    this.crossesAt,
    this.majorTickMark = 'out',
  });
}

class ChartLegend {
  final String pos; // r, l, t, b, tr
  final bool overlay;
  final RunProperties? textStyle;
  const ChartLegend({this.pos = 'r', this.overlay = false, this.textStyle});
}

class ChartDataLabels {
  final bool showVal;
  final bool showPercent;
  final bool showCatName;
  final bool showSerName;
  final String? pos;
  final String? numFmt;
  final RunProperties? textStyle;
  final String separator;
  const ChartDataLabels({
    this.showVal = false,
    this.showPercent = false,
    this.showCatName = false,
    this.showSerName = false,
    this.pos,
    this.numFmt,
    this.textStyle,
    this.separator = ', ',
  });

  bool get any => showVal || showPercent || showCatName || showSerName;
}

// ─────────────────────────────────────────────────────────────────────────────
// Modelos de texto
// ─────────────────────────────────────────────────────────────────────────────

class TextParagraph {
  final List<TextRun> runs;
  final ParagraphProperties props;

  final RunProperties? endProps; // Props do endParaRPr para parágrafos vazios

  const TextParagraph({required this.runs, required this.props, this.endProps});
}

class TextRun {
  final String text;
  final RunProperties props;

  const TextRun({required this.text, required this.props});
}

class ParagraphProperties {
  final TextAlign alignment;
  final double? spaceBeforePt;
  final double? spaceBeforePct; // percentual: 100 = 100% da linha
  final double? spaceAfterPt;
  final double? spaceAfterPct; // percentual: 100 = 100% da linha
  final double? lineSpacingPct; // percentual: 100 = normal
  final double? lineSpacingPt; // espaçamento absoluto em pt
  final double? marLeftEmu;
  final int level; // para listas (0-8)
  final BulletSpec? bullet;

  /// Recuo da primeira linha (a:pPr/@indent); negativo = deslocamento.
  final double? indentEmu;

  /// Paradas de tabulação (EMU) e tabulação padrão.
  final List<double> tabStopsEmu;
  final double? defaultTabEmu;

  /// Alinhamento "distribuído" (a:pPr/@algn="dist").
  final bool distributed;
  final bool rtl;

  const ParagraphProperties({
    this.alignment = TextAlign.left,
    this.spaceBeforePt,
    this.spaceBeforePct,
    this.spaceAfterPt,
    this.spaceAfterPct,
    this.lineSpacingPct,
    this.lineSpacingPt,
    this.marLeftEmu,
    this.level = 0,
    this.bullet,
    this.indentEmu,
    this.tabStopsEmu = const [],
    this.defaultTabEmu,
    this.distributed = false,
    this.rtl = false,
  });
}

class RunProperties {
  final double? fontSizePt;
  final double? letterSpacingPt;
  final double? baselinePct;
  final double? kerningPt;
  final String? capsType; // OOXML: none, small, all
  final bool bold;
  final bool italic;
  final bool underline;
  final String? underlineStyle; // OOXML token de rPr@u
  final Color? underlineColor;
  final bool strikethrough;
  final bool doubleStrikethrough;
  final Color? color;
  final String? fontFamily;
  final bool isPlaceholder; // run sem formatação herdará do layout/master

  /// Realce (a:highlight).
  final Color? highlight;

  /// Contorno do texto (a:rPr/a:ln).
  final ShapeLine? outline;

  /// Preenchimento em gradiente do texto (a:rPr/a:gradFill).
  final GradientFill? gradientFill;

  /// Texto sem preenchimento (a:rPr/a:noFill) — só contorno.
  final bool noFill;

  /// Sombra/brilho do texto (a:rPr/a:effectLst).
  final ShadowEffect? shadow;
  final GlowEffect? glow;

  /// Fontes para leste asiático, scripts complexos e símbolos.
  final String? eastAsianFont;
  final String? complexFont;
  final String? symbolFont;

  /// Hiperlink (a:hlinkClick).
  final bool hyperlink;

  /// Destino externo do hiperlink, quando conhecido.
  final String? hyperlinkTarget;

  const RunProperties({
    this.fontSizePt,
    this.letterSpacingPt,
    this.baselinePct,
    this.kerningPt,
    this.capsType,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.underlineStyle,
    this.underlineColor,
    this.strikethrough = false,
    this.doubleStrikethrough = false,
    this.color,
    this.fontFamily,
    this.isPlaceholder = false,
    this.highlight,
    this.outline,
    this.gradientFill,
    this.noFill = false,
    this.shadow,
    this.glow,
    this.eastAsianFont,
    this.complexFont,
    this.symbolFont,
    this.hyperlink = false,
    this.hyperlinkTarget,
  });

  static const RunProperties empty = RunProperties();

  RunProperties copyWith({
    double? fontSizePt,
    Color? color,
    bool? bold,
    bool? italic,
    String? fontFamily,
    bool? underline,
    bool? hyperlink,
    String? hyperlinkTarget,
    bool clearHyperlinkTarget = false,
  }) =>
      RunProperties(
        fontSizePt: fontSizePt ?? this.fontSizePt,
        letterSpacingPt: letterSpacingPt,
        baselinePct: baselinePct,
        kerningPt: kerningPt,
        capsType: capsType,
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
        underline: underline ?? this.underline,
        underlineStyle: underlineStyle,
        underlineColor: underlineColor,
        strikethrough: strikethrough,
        doubleStrikethrough: doubleStrikethrough,
        color: color ?? this.color,
        fontFamily: fontFamily ?? this.fontFamily,
        isPlaceholder: isPlaceholder,
        highlight: highlight,
        outline: outline,
        gradientFill: gradientFill,
        noFill: noFill,
        shadow: shadow,
        glow: glow,
        eastAsianFont: eastAsianFont,
        complexFont: complexFont,
        symbolFont: symbolFont,
        hyperlink: hyperlink ?? this.hyperlink,
        hyperlinkTarget: clearHyperlinkTarget
            ? null
            : hyperlinkTarget ?? this.hyperlinkTarget,
      );
}

class BulletSpec {
  final String? char;
  final bool isAutoNum;
  final Color? color;
  final double? sizePct;

  /// Esquema de numeração (a:buAutoNum/@type) e início.
  final String? autoNumScheme;
  final int startAt;

  /// Fonte do marcador (a:buFont) e tamanho absoluto (a:buSzPts).
  final String? fontFamily;
  final double? sizePts;

  /// Marcador de imagem (a:buBlip).
  final Uint8List? imageBytes;

  const BulletSpec({
    this.char,
    this.isAutoNum = false,
    this.color,
    this.sizePct,
    this.autoNumScheme,
    this.startAt = 1,
    this.fontFamily,
    this.sizePts,
    this.imageBytes,
  });
}

class TextBodyProperties {
  final VerticalAlignment vertAlign;
  final bool wordWrap;
  final double insetLeftEmu;
  final double insetRightEmu;
  final double insetTopEmu;
  final double insetBottomEmu;

  /// Escala aplicada à fonte (OOXML normAutofit/@fontScale, 1.0 = sem escala).
  final double fontScale;

  /// Redução de espaçamento entre linhas (OOXML normAutofit/@lnSpcReduction, 0.0 = sem redução).
  final double lineSpaceReduction;

  /// Direção do texto (a:bodyPr/@vert): horz, vert, vert270, eaVert,
  /// wordArtVert, mongolianVert, wordArtVertRtl.
  final String vert;

  /// Colunas de texto.
  final int columns;
  final double columnSpacingEmu;

  /// Rotação adicional do texto (a:bodyPr/@rot) em graus.
  final double rotationDeg;

  /// Centraliza horizontalmente o bloco de texto (a:bodyPr/@anchorCtr).
  final bool anchorCenter;

  /// Texto mantém-se de pé quando a forma gira (a:bodyPr/@upright).
  final bool upright;

  /// none, norm (encolher texto), shape (redimensionar forma).
  final String autoFit;

  /// Transformação WordArt (a:prstTxWarp/@prst).
  final String? warp;

  const TextBodyProperties({
    this.vertAlign = VerticalAlignment.top,
    this.wordWrap = true,
    this.insetLeftEmu = 91440,
    this.insetRightEmu = 91440,
    this.insetTopEmu = 45720,
    this.insetBottomEmu = 45720,
    this.fontScale = 1.0,
    this.lineSpaceReduction = 0.0,
    this.vert = 'horz',
    this.columns = 1,
    this.columnSpacingEmu = 0,
    this.rotationDeg = 0,
    this.anchorCenter = false,
    this.upright = false,
    this.autoFit = 'none',
    this.warp,
  });

  static const TextBodyProperties defaults = TextBodyProperties();
}

enum VerticalAlignment { top, middle, bottom }

// ─────────────────────────────────────────────────────────────────────────────
// Modelos de preenchimento e linha
// ─────────────────────────────────────────────────────────────────────────────

sealed class ShapeFill {}

class SolidFill extends ShapeFill {
  final Color color;
  SolidFill(this.color);
}

class GradientFill extends ShapeFill {
  final List<GradientStop> stops;
  final double angleDeg;

  /// linear, circle, rect, shape.
  final String kind;

  /// Retângulo de foco (a:path/a:fillToRect) em frações l,t,r,b.
  final RelativeRect? fillToRect;

  /// a:lin/@scaled — o ângulo acompanha a proporção da forma.
  final bool scaled;

  /// a:gradFill/@rotWithShape.
  final bool rotateWithShape;

  GradientFill({
    required this.stops,
    this.angleDeg = 0,
    this.kind = 'linear',
    this.fillToRect,
    this.scaled = false,
    this.rotateWithShape = true,
  });
}

class GradientStop {
  final Color color;
  final double position; // 0.0 – 1.0
  const GradientStop({required this.color, required this.position});
}

class PatternFill extends ShapeFill {
  final Color foreground;
  final Color background;

  /// Padrão predefinido (a:pattFill/@prst): pct5, dkHorz, cross, …
  final String preset;
  PatternFill({
    required this.foreground,
    required this.background,
    this.preset = 'pct50',
  });
}

/// Preenchimento com imagem (a:blipFill em formas e fundos).
class ImageFill extends ShapeFill {
  final Uint8List bytes;
  final String? mimeType;
  final RelativeRect? crop;

  /// Lado a lado (a:tile) — escala e deslocamento.
  final bool tile;
  final double tileScaleX;
  final double tileScaleY;
  final double tileOffsetXEmu;
  final double tileOffsetYEmu;

  /// Retângulo de esticamento (a:stretch/a:fillRect) em frações.
  final RelativeRect? stretchRect;
  final double alpha;

  ImageFill({
    required this.bytes,
    this.mimeType,
    this.crop,
    this.tile = false,
    this.tileScaleX = 1,
    this.tileScaleY = 1,
    this.tileOffsetXEmu = 0,
    this.tileOffsetYEmu = 0,
    this.stretchRect,
    this.alpha = 1,
  });
}

class NoFill extends ShapeFill {}

class LineEnd {
  /// none, triangle, stealth, diamond, oval, arrow.
  final String type;

  /// sm, med, lg.
  final String width;
  final String length;
  const LineEnd({this.type = 'none', this.width = 'med', this.length = 'med'});
}

class ShapeLine {
  final Color? color;
  final double widthPt;

  /// Traço predefinido (a:prstDash): solid, dot, dash, lgDash, dashDot,
  /// lgDashDot, lgDashDotDot, sysDash, sysDot, sysDashDot, sysDashDotDot.
  final String dash;

  /// Traço personalizado (a:custDash) em múltiplos da espessura.
  final List<double> customDash;

  /// flat, rnd, sq.
  final String cap;

  /// round, bevel, miter.
  final String join;

  /// sng, dbl, thickThin, thinThick, tri.
  final String compound;
  final LineEnd? headEnd;
  final LineEnd? tailEnd;

  /// Linha com gradiente (cores desenhadas ao longo do traço).
  final GradientFill? gradient;

  const ShapeLine({
    this.color,
    this.widthPt = 1.0,
    this.dash = 'solid',
    this.customDash = const [],
    this.cap = 'flat',
    this.join = 'round',
    this.compound = 'sng',
    this.headEnd,
    this.tailEnd,
    this.gradient,
  });

  ShapeLine copyWith({
    Color? color,
    double? widthPt,
    String? dash,
    LineEnd? headEnd,
    LineEnd? tailEnd,
  }) =>
      ShapeLine(
        color: color ?? this.color,
        widthPt: widthPt ?? this.widthPt,
        dash: dash ?? this.dash,
        customDash: customDash,
        cap: cap,
        join: join,
        compound: compound,
        headEnd: headEnd ?? this.headEnd,
        tailEnd: tailEnd ?? this.tailEnd,
        gradient: gradient,
      );
}
