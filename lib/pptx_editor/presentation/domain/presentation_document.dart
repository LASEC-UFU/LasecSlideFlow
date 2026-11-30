import 'package:flutter/material.dart' show Color;

import '../../models/pptx_models.dart';
import 'animation_cue.dart';

/// Editable layer. Rich imported content stays intact; geometry uses canvas px.
class PresentationLayer {
  final String id;
  final SlideElement content;
  final double x, y, width, height, rotation, opacity;
  final bool visible, locked;

  /// Slide original que contém o nó OOXML usado por uma cópia entre slides.
  final int? nativeSourceSlideIndex;

  const PresentationLayer({
    required this.id,
    required this.content,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.rotation = 0,
    this.opacity = 1,
    this.visible = true,
    this.locked = false,
    this.nativeSourceSlideIndex,
  });

  PresentationLayer copyWith({
    String? id,
    SlideElement? content,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    double? opacity,
    bool? visible,
    bool? locked,
    int? nativeSourceSlideIndex,
  }) =>
      PresentationLayer(
        id: id ?? this.id,
        content: content ?? this.content,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        rotation: rotation ?? this.rotation,
        opacity: opacity ?? this.opacity,
        visible: visible ?? this.visible,
        locked: locked ?? this.locked,
        nativeSourceSlideIndex:
            nativeSourceSlideIndex ?? this.nativeSourceSlideIndex,
      );

  String get text => switch (content) {
        ShapeElement(:final paragraphs) =>
          paragraphs.map((p) => p.runs.map((r) => r.text).join()).join('\n'),
        _ => '',
      };

  String get type => switch (content) {
        ShapeElement() => text.isEmpty ? 'shape' : 'text',
        ImageElement() => 'image',
        TableElement() => 'table',
        ChartElement() => 'chart',
      };
  String get label => switch (content) {
        ShapeElement() => text.isEmpty ? 'Forma' : text,
        ImageElement(:final altText) =>
          altText?.isNotEmpty == true ? altText! : 'Imagem',
        TableElement() => 'Tabela',
        ChartElement() => 'Gráfico',
      };

  Map<String, Object?> describe() => {
        'id': id,
        'type': type,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'rotation': rotation,
        'opacity': opacity,
        'visible': visible,
        'locked': locked,
        'nativeSourceSlideIndex': nativeSourceSlideIndex,
        'groupIds': content.groupIds,
        'text': text,
        'tableRowCount': switch (content) {
          TableElement(:final rows) => rows.length,
          _ => null,
        },
        'tableColumnCount': switch (content) {
          TableElement(:final rows, :final colWidthsEmu) =>
            colWidthsEmu.isNotEmpty
                ? colWidthsEmu.length
                : (rows.isEmpty ? 0 : rows.first.cells.length),
          _ => null,
        },
        'tableCells': switch (content) {
          TableElement(:final rows) => [
              for (var row = 0; row < rows.length; row++)
                for (var cell = 0; cell < rows[row].cells.length; cell++)
                  {
                    'rowIndex': row,
                    'cellIndex': cell,
                    'hMerge': rows[row].cells[cell].hMerge,
                    'vMerge': rows[row].cells[cell].vMerge,
                    'columnSpan': rows[row].cells[cell].gridSpan,
                    'rowSpan': rows[row].cells[cell].rowSpan,
                    'fillColor': switch (rows[row].cells[cell].fill) {
                      SolidFill(:final color) =>
                        '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}',
                      _ => null,
                    },
                    'fillAlpha': switch (rows[row].cells[cell].fill) {
                      SolidFill(:final color) => color.a,
                      _ => null,
                    },
                    'paragraphs': [
                      for (var p = 0;
                          p < rows[row].cells[cell].paragraphs.length;
                          p++)
                        {
                          'index': p,
                          'runs': [
                            for (var r = 0;
                                r <
                                    rows[row]
                                        .cells[cell]
                                        .paragraphs[p]
                                        .runs
                                        .length;
                                r++)
                              {
                                'index': r,
                                'text': rows[row]
                                    .cells[cell]
                                    .paragraphs[p]
                                    .runs[r]
                                    .text,
                                'fontSize': rows[row]
                                    .cells[cell]
                                    .paragraphs[p]
                                    .runs[r]
                                    .props
                                    .fontSizePt,
                                'fontFamily': rows[row]
                                    .cells[cell]
                                    .paragraphs[p]
                                    .runs[r]
                                    .props
                                    .fontFamily,
                                'color': switch (rows[row]
                                    .cells[cell]
                                    .paragraphs[p]
                                    .runs[r]
                                    .props
                                    .color) {
                                  Color color =>
                                    '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}',
                                  _ => null,
                                },
                                'bold': rows[row]
                                    .cells[cell]
                                    .paragraphs[p]
                                    .runs[r]
                                    .props
                                    .bold,
                                'italic': rows[row]
                                    .cells[cell]
                                    .paragraphs[p]
                                    .runs[r]
                                    .props
                                    .italic,
                                'underline': rows[row]
                                    .cells[cell]
                                    .paragraphs[p]
                                    .runs[r]
                                    .props
                                    .underline,
                                'strikethrough': rows[row]
                                    .cells[cell]
                                    .paragraphs[p]
                                    .runs[r]
                                    .props
                                    .strikethrough,
                              },
                          ],
                        },
                    ],
                  },
            ],
          _ => null,
        },
        'paragraphs': switch (content) {
          ShapeElement(:final paragraphs) => [
              for (var p = 0; p < paragraphs.length; p++)
                {
                  'index': p,
                  'alignment': paragraphs[p].props.alignment.name,
                  'spaceBeforePt': paragraphs[p].props.spaceBeforePt,
                  'spaceBeforePct': paragraphs[p].props.spaceBeforePct,
                  'spaceAfterPt': paragraphs[p].props.spaceAfterPt,
                  'spaceAfterPct': paragraphs[p].props.spaceAfterPct,
                  'lineSpacingPt': paragraphs[p].props.lineSpacingPt,
                  'lineSpacingPct': paragraphs[p].props.lineSpacingPct,
                  'leftIndentPt': paragraphs[p].props.marLeftEmu == null
                      ? null
                      : paragraphs[p].props.marLeftEmu! / 12700,
                  'firstLineIndentPt': paragraphs[p].props.indentEmu == null
                      ? null
                      : paragraphs[p].props.indentEmu! / 12700,
                  'level': paragraphs[p].props.level,
                  'bulletStyle': paragraphs[p].props.bullet == null
                      ? 'none'
                      : paragraphs[p].props.bullet!.isAutoNum
                          ? 'number'
                          : 'char',
                  'bulletChar': paragraphs[p].props.bullet?.char,
                  'numberScheme': paragraphs[p].props.bullet?.autoNumScheme,
                  'numberStart': paragraphs[p].props.bullet?.startAt,
                  'runs': [
                    for (var r = 0; r < paragraphs[p].runs.length; r++)
                      {
                        'index': r,
                        'text': paragraphs[p].runs[r].text,
                        'fontSize': paragraphs[p].runs[r].props.fontSizePt,
                        'bold': paragraphs[p].runs[r].props.bold,
                        'italic': paragraphs[p].runs[r].props.italic,
                        'hyperlink': paragraphs[p].runs[r].props.hyperlink,
                        'hyperlinkTarget':
                            paragraphs[p].runs[r].props.hyperlinkTarget,
                      },
                  ],
                },
            ],
          _ => null,
        },
        'textLayout': switch (content) {
          ShapeElement(:final bodyProps) => {
              'vertical': bodyProps.vertAlign.name,
              'orientation': bodyProps.vert,
              'wrap': bodyProps.wordWrap,
              'marginLeftPt': bodyProps.insetLeftEmu / 12700,
              'marginRightPt': bodyProps.insetRightEmu / 12700,
              'marginTopPt': bodyProps.insetTopEmu / 12700,
              'marginBottomPt': bodyProps.insetBottomEmu / 12700,
            },
          _ => null,
        },
        'shapeGeometry': switch (content) {
          ShapeElement(:final presetGeometry) => presetGeometry,
          _ => null,
        },
        'connectorStart': switch (content) {
          ShapeElement(isConnector: true, :final startConnection) =>
            startConnection == null
                ? null
                : {
                    'shapeId': startConnection.shapeId,
                    'layerId': startConnection.layerId,
                    'siteIndex': startConnection.siteIndex,
                  },
          _ => null,
        },
        'connectorEnd': switch (content) {
          ShapeElement(isConnector: true, :final endConnection) =>
            endConnection == null
                ? null
                : {
                    'shapeId': endConnection.shapeId,
                    'layerId': endConnection.layerId,
                    'siteIndex': endConnection.siteIndex,
                  },
          _ => null,
        },
        'fillColor': switch (content) {
          ShapeElement(fill: SolidFill(:final color)) =>
            '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}',
          _ => null,
        },
        'fillAlpha': switch (content) {
          ShapeElement(fill: SolidFill(:final color)) => color.a,
          _ => null,
        },
        'fillGradient': switch (content) {
          ShapeElement(fill: GradientFill gradient) => {
              'kind': gradient.kind,
              'angleDeg': gradient.angleDeg,
              'stops': [
                for (final stop in gradient.stops)
                  {
                    'position': stop.position,
                    'color':
                        '#${(stop.color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}',
                    'alpha': stop.color.a,
                  },
              ],
            },
          _ => null,
        },
        'outerShadow': switch (content.effects?.outerShadow) {
          ShadowEffect shadow => {
              'color':
                  '#${(shadow.color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}',
              'alpha': shadow.color.a,
              'blurPt': shadow.blurEmu / 12700,
              'distancePt': shadow.distEmu / 12700,
              'angleDeg': shadow.dirDeg,
            },
          _ => null,
        },
        'outlineColor': switch (content) {
          ShapeElement(outline: ShapeLine(color: final color?)) =>
            '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}',
          ImageElement(outline: ShapeLine(color: final color?)) =>
            '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}',
          _ => null,
        },
        'outlineWidthPt': switch (content) {
          ShapeElement(outline: ShapeLine(:final widthPt)) => widthPt,
          ImageElement(outline: ShapeLine(:final widthPt)) => widthPt,
          _ => null,
        },
        'imageAlpha': switch (content) {
          ImageElement(:final adjustments) => adjustments?.alpha ?? 1,
          _ => null,
        },
        'altText': switch (content) {
          ShapeElement(:final altText) => altText,
          ImageElement(:final altText) => altText,
          _ => null,
        },
        'imageCrop': switch (content) {
          ImageElement(crop: final crop?) => {
              'left': crop.left,
              'top': crop.top,
              'right': crop.right,
              'bottom': crop.bottom,
            },
          ImageElement() => {
              'left': 0.0,
              'top': 0.0,
              'right': 0.0,
              'bottom': 0.0,
            },
          _ => null,
        },
      };
}

class PresentationSlide {
  final String id;
  final SlideData source;
  final List<PresentationLayer> layers;
  final String notes;
  final List<AnimationCue> animations;

  /// Rotação nativa pendente de grupos criados neste editor (IDs negativos).
  final Map<int, double> groupRotations;
  PresentationSlide({
    required this.id,
    required this.source,
    required Iterable<PresentationLayer> layers,
    String? notes,
    Iterable<AnimationCue> animations = const [],
    Map<int, double> groupRotations = const {},
  })  : layers = List.unmodifiable(layers),
        notes = notes ?? source.notes ?? '',
        animations = List.unmodifiable(animations),
        groupRotations = Map.unmodifiable(groupRotations);

  PresentationSlide copyWith({
    String? id,
    SlideData? source,
    Iterable<PresentationLayer>? layers,
    String? notes,
    Iterable<AnimationCue>? animations,
    Map<int, double>? groupRotations,
  }) =>
      PresentationSlide(
        id: id ?? this.id,
        source: source ?? this.source,
        layers: layers ?? this.layers,
        notes: notes ?? this.notes,
        animations: animations ?? this.animations,
        groupRotations: groupRotations ?? this.groupRotations,
      );

  Map<String, Object?> describe() => {
        'id': id,
        'notes': notes,
        'hidden': source.hidden,
        'backgroundColor': switch (source.background?.fill) {
          SolidFill(:final color) =>
            '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}',
          _ => null,
        },
        'transition': {
          'type': source.transitionType,
          'durationMs': source.transitionMs,
          'advanceOnClick': source.advanceOnClick,
          'advanceAfterMs': source.advanceAfterMs,
        },
        'layers': layers.map((e) => e.describe()).toList(),
        'importedAnimationSteps': source.animSteps,
        'animations': animations.map((a) => a.toJson()).toList(),
        'groupRotations':
            groupRotations.map((id, rotation) => MapEntry('$id', rotation)),
      };
}

class PresentationDocument {
  final PresentationData source;
  final List<PresentationSlide> slides;
  PresentationDocument({
    required this.source,
    required Iterable<PresentationSlide> slides,
  }) : slides = List.unmodifiable(slides);

  factory PresentationDocument.fromPresentation(PresentationData source) {
    if (!source.slideWidthEmu.isFinite ||
        source.slideWidthEmu <= 0 ||
        !source.slideHeightEmu.isFinite ||
        source.slideHeightEmu <= 0) {
      throw ArgumentError('Dimensões da apresentação inválidas.');
    }
    return PresentationDocument(
      source: source,
      slides: [
        for (var s = 0; s < source.slides.length; s++)
          PresentationSlide(
            id: 'slide-$s',
            source: source.slides[s],
            animations: _importAnimations(source.slides[s], s),
            layers: [
              for (var e = 0; e < source.slides[s].elements.length; e++)
                _importLayer(source, source.slides[s].elements[e], s, e),
            ]..sort((a, b) => a.content.zOrder.compareTo(b.content.zOrder)),
          ),
      ],
    );
  }

  static PresentationLayer _importLayer(
    PresentationData p,
    SlideElement e,
    int slide,
    int ordinal,
  ) =>
      PresentationLayer(
        id: 'slide-$slide-shape-${e.shapeId}-$ordinal',
        content: e,
        x: p.emuToPx(e.xEmu),
        y: p.emuToPx(e.yEmu),
        width: p.emuToPx(e.cxEmu),
        height: p.emuToPx(e.cyEmu),
        rotation: e.rotationDeg ?? 0,
        visible: !e.hidden,
      );

  static List<AnimationCue> _importAnimations(SlideData slide, int slideIndex) {
    final cues = <AnimationCue>[];
    final recognizedShapeIds = <int>{};
    for (final native in slide.nativeAnimations) {
      final index = slide.elements.indexWhere((element) =>
          (element.shapeId == native.shapeId ||
              element.groupIds.contains(native.shapeId)) &&
          native.shapeId > 0);
      if (index < 0) continue;
      final element = slide.elements[index];
      if (element is ShapeElement &&
          {
            'title',
            'ctrTitle',
            'subTitle',
            'hdr',
            'ftr',
            'dt',
            'sldNum',
          }.contains(element.placeholderType)) {
        continue;
      }
      cues.add(AnimationCue(
        id: 'slide-$slideIndex-cue-${cues.length}',
        elementId: 'slide-$slideIndex-shape-${element.shapeId}-$index',
        timingId: native.timingId,
        targetGroupId:
            element.shapeId == native.shapeId ? null : native.shapeId,
        effect: AnimationEffect.values.byName(native.effect),
        trigger: AnimationTrigger.values.byName(native.trigger),
        duration: native.duration,
        delay: native.delay,
        value: native.value,
      ));
      recognizedShapeIds.add(native.shapeId);
    }
    for (var step = 0; step < slide.animSteps.length; step++) {
      var first = true;
      for (var i = 0; i < slide.elements.length; i++) {
        final element = slide.elements[i];
        if (element.shapeId == 0 ||
            recognizedShapeIds.contains(element.shapeId) ||
            element.groupIds.any(recognizedShapeIds.contains) ||
            !slide.animSteps[step].contains(element.shapeId) &&
                !element.groupIds.any(slide.animSteps[step].contains)) {
          continue;
        }
        if (element is ShapeElement &&
            {
              'title',
              'ctrTitle',
              'subTitle',
              'hdr',
              'ftr',
              'dt',
              'sldNum',
            }.contains(element.placeholderType)) {
          continue;
        }
        cues.add(
          AnimationCue(
            id: 'slide-$slideIndex-cue-${cues.length}',
            elementId: 'slide-$slideIndex-shape-${element.shapeId}-$i',
            effect: AnimationEffect.appear,
            trigger: first
                ? AnimationTrigger.onClick
                : AnimationTrigger.withPrevious,
            duration: 0,
          ),
        );
        first = false;
      }
    }
    return cues;
  }

  PresentationDocument withSlides(Iterable<PresentationSlide> value) =>
      PresentationDocument(source: source, slides: value);

  Map<String, Object?> describe() => {
        'width': source.canvasWidth,
        'height': source.canvasHeight,
        'slides': slides.map((s) => s.describe()).toList(),
      };
}
