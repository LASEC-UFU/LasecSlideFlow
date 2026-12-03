import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart' show Color;
import 'package:crypto/crypto.dart';

import '../../../core/utils/pptx_quiz_definition.dart';
import '../../../core/utils/pptx_quiz_marker.dart';
import '../../../core/utils/quiz_preview_renderer.dart';
import '../../models/pptx_models.dart';
import 'animation_cue.dart';
import 'interactive_activity.dart';
import 'presentation_metadata_store.dart';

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
  final PresentationMetadataStore metadata;
  final Map<String, Uint8List> dashboardPackages;
  PresentationDocument({
    required this.source,
    required Iterable<PresentationSlide> slides,
    PresentationMetadataStore? metadata,
    Map<String, Uint8List> dashboardPackages = const {},
  })  : slides = List.unmodifiable(slides),
        metadata = metadata ??
            PresentationMetadataStore(presentationId: _newPresentationId()),
        dashboardPackages = Map.unmodifiable({
          for (final entry in dashboardPackages.entries)
            entry.key: Uint8List.fromList(entry.value),
        });

  /// Slides copied between PowerPoint files keep the ordinary PNG fallback, but
  /// presentation-level Lazec custom XML and package bytes do not travel with a
  /// pure PowerPoint paste. Keep those slides discoverable so the UI can explain
  /// that execution requires reimporting the original .lazecdashboard package.
  Set<String> get orphanDashboardPreviewSlideIds {
    const markerPrefix = 'LazecDashboardPreview:';
    final dashboardSlides = metadata.activities
        .where((activity) => activity.type == 'dashboard')
        .map((activity) => activity.slideId)
        .toSet();
    return {
      for (final slide in slides)
        if (!dashboardSlides.contains(slide.id) &&
            slide.layers.any((layer) =>
                layer.content is ImageElement &&
                (layer.content as ImageElement)
                        .altText
                        ?.startsWith(markerPrefix) ==
                    true))
          slide.id,
    };
  }

  /// Presentation model for renderers and host adapters, synchronized with the
  /// document's current activity metadata and resource package set.
  PresentationData get presentationData => PresentationData(
        slides: source.slides,
        slideWidthEmu: source.slideWidthEmu,
        slideHeightEmu: source.slideHeightEmu,
        theme: source.theme,
        embeddedFonts: source.embeddedFonts,
        lazecMetadata: {
          ...?source.lazecMetadata,
          'metadataStore': metadata.toJson(),
        },
        lazecMetadataError: source.lazecMetadataError,
        lazecResources: dashboardPackages,
      );

  factory PresentationDocument.fromPresentation(PresentationData source) {
    if (!source.slideWidthEmu.isFinite ||
        source.slideWidthEmu <= 0 ||
        !source.slideHeightEmu.isFinite ||
        source.slideHeightEmu <= 0) {
      throw ArgumentError('Dimensões da apresentação inválidas.');
    }
    final envelope = source.lazecMetadata;
    final rawStore = envelope?['metadataStore'];
    final metadata = rawStore is Map
        ? PresentationMetadataStore.decode(jsonEncode(rawStore))
        : null;
    final slides = [
      for (var s = 0; s < source.slides.length; s++)
        PresentationSlide(
          id: source.slides[s].persistentId ?? 'slide-$s',
          source: source.slides[s],
          animations: _importAnimations(source.slides[s], s),
          layers: [
            for (var e = 0; e < source.slides[s].elements.length; e++)
              _importLayer(source, source.slides[s].elements[e], s, e),
          ]..sort((a, b) => a.content.zOrder.compareTo(b.content.zOrder)),
        ),
    ];
    final slidesWithQuizPreviews = _ensureQuizPreviews(
      slides,
      canvasWidth: source.canvasWidth,
      canvasHeight: source.canvasHeight,
    );
    final migratedMetadata = _migrateLegacyQuizMetadata(
      metadata ??
          PresentationMetadataStore(presentationId: _newPresentationId()),
      slidesWithQuizPreviews,
    );
    final reconciled = _reconcileDashboardMetadata(
      migratedMetadata,
      slidesWithQuizPreviews,
      source.lazecResources,
    );
    return PresentationDocument(
      source: source,
      metadata: reconciled.metadata,
      dashboardPackages: source.lazecResources,
      slides: reconciled.slides,
    );
  }

  static List<PresentationSlide> _ensureQuizPreviews(
    List<PresentationSlide> slides, {
    required double canvasWidth,
    required double canvasHeight,
  }) {
    return [
      for (final slide in slides)
        _quizPreviewForSlide(slide, canvasWidth, canvasHeight),
    ];
  }

  static PresentationSlide _quizPreviewForSlide(
    PresentationSlide originalSlide,
    double canvasWidth,
    double canvasHeight,
  ) {
    var slide = originalSlide;
    final markerLayer = slide.layers.where((layer) {
      final altText = switch (layer.content) {
        ShapeElement(:final altText) => altText,
        ImageElement(:final altText) => altText,
        _ => null,
      };
      return PptxQuizMarker.parse(altText ?? '') != null;
    }).firstOrNull;
    if (markerLayer == null) return slide;
    final altText = switch (markerLayer.content) {
      ShapeElement(:final altText) => altText,
      ImageElement(:final altText) => altText,
      _ => null,
    };
    final decoded = PptxQuizDefinition.fromMarker(altText ?? '');
    if (decoded.hadLegacyCredentials) {
      // Legacy decks stored the student password in AltText. Drop it so the
      // next save never propagates it; every other field is preserved.
      final scrubbed = decoded.toMarker(existingDescription: altText);
      final content = switch (markerLayer.content) {
        ShapeElement() && final shape => shape.copyWith(altText: scrubbed),
        ImageElement() && final image => image.copyWith(altText: scrubbed),
        final other => other,
      };
      slide = slide.copyWith(layers: [
        for (final layer in slide.layers)
          identical(layer, markerLayer) ? layer.copyWith(content: content) : layer,
      ]);
    }
    // A newer/corrupt Quiz keeps the preview written by the tool that
    // understood it; only a missing preview gets a neutral placeholder.
    final definition = decoded.isSupported
        ? decoded
        : const PptxQuizDefinition(
            question: 'Quiz interativo (versão não suportada)',
            choices: ['', '', '', '']);
    final nextZ = slide.layers
            .map((layer) => layer.content.zOrder)
            .fold<int>(0, (a, b) => a > b ? a : b) +
        1;
    final existingIndex = slide.layers.indexWhere((layer) =>
        layer.content is ImageElement &&
        (layer.content as ImageElement).altText == 'LazecQuizPreview');
    if (existingIndex >= 0) {
      if (!decoded.isSupported) return slide;
      final current = slide.layers[existingIndex];
      final image = current.content as ImageElement;
      final refreshed = current.copyWith(
        x: 0,
        y: 0,
        width: canvasWidth,
        height: canvasHeight,
        content: image.copyWith(
          imageBytes: QuizPreviewRenderer.render(definition),
        ),
      );
      final layers = [...slide.layers]..[existingIndex] = refreshed;
      return slide.copyWith(layers: layers);
    }
    final preview = PresentationLayer(
      id: '${slide.id}-quiz-preview',
      x: 0,
      y: 0,
      width: canvasWidth,
      height: canvasHeight,
      locked: true,
      content: ImageElement(
        xEmu: 0,
        yEmu: 0,
        cxEmu: 1,
        cyEmu: 1,
        zOrder: nextZ,
        imageBytes: QuizPreviewRenderer.render(definition),
        mimeType: 'image/png',
        altText: 'LazecQuizPreview',
      ),
    );
    return slide.copyWith(layers: [...slide.layers, preview]);
  }

  /// PowerPoint copies a slide's ordinary preview picture but does not update
  /// presentation-level Lazec metadata. Reconcile those edits on reopen: keep
  /// the original activity on its slide, create a new activity for copied
  /// previews, and reattach the original activity if only a moved/copied slide
  /// remains after the source slide was deleted.
  static ({
    PresentationMetadataStore metadata,
    List<PresentationSlide> slides,
  }) _reconcileDashboardMetadata(
    PresentationMetadataStore metadata,
    List<PresentationSlide> slides,
    Map<String, Uint8List> packages,
  ) {
    const markerPrefix = 'LazecDashboardPreview:';

    String? markerActivityId(String? marker) {
      if (marker == null || !marker.startsWith(markerPrefix)) return null;
      final separator = marker.indexOf(':', markerPrefix.length);
      if (separator <= markerPrefix.length) return null;
      return marker.substring(markerPrefix.length, separator);
    }

    var activities = metadata.activities.toList();
    final slideIds = slides.map((slide) => slide.id).toSet();
    for (var index = 0; index < activities.length; index++) {
      final activity = activities[index];
      if (activity.type != 'dashboard' || slideIds.contains(activity.slideId)) {
        continue;
      }
      final fallbackSlides = slides
          .where((slide) => slide.layers.any((layer) =>
              layer.content is ImageElement &&
              markerActivityId((layer.content as ImageElement).altText) ==
                  activity.id))
          .toList();
      if (fallbackSlides.isEmpty) {
        activities.removeAt(index--);
      } else {
        activities[index] = activity.copyWith(slideId: fallbackSlides.first.id);
      }
    }

    final occupiedSlides = activities
        .where((activity) => activity.type == 'dashboard')
        .map((activity) => activity.slideId)
        .toSet();
    final activitiesById = {
      for (final activity in activities)
        if (activity.type == 'dashboard') activity.id: activity,
    };
    final usedIds = activities.map((activity) => activity.id).toSet();
    final reconciledSlides = <PresentationSlide>[];

    for (final slide in slides) {
      final layers = <PresentationLayer>[];
      for (final layer in slide.layers) {
        final image = layer.content;
        if (image is! ImageElement) {
          layers.add(layer);
          continue;
        }
        final markerId = markerActivityId(image.altText);
        final activity = markerId == null ? null : activitiesById[markerId];
        if (activity == null ||
            activity.slideId == slide.id ||
            occupiedSlides.contains(slide.id)) {
          layers.add(layer);
          continue;
        }
        final hash = activity.data['sha256'];
        final packageId = activity.data['packageId'];
        final packageBytes = hash is String ? packages[hash] : null;
        if (hash is! String ||
            packageId is! String ||
            packageBytes == null ||
            sha256.convert(packageBytes).toString() != hash) {
          layers.add(layer);
          continue;
        }
        var newId =
            'dashboard-${sha256.convert(utf8.encode('${activity.id}/${slide.id}'))}';
        if (usedIds.contains(newId)) {
          layers.add(layer);
          continue;
        }
        usedIds.add(newId);
        final duplicate = activity.copyWith(id: newId, slideId: slide.id);
        activities.add(duplicate);
        activitiesById[newId] = duplicate;
        occupiedSlides.add(slide.id);
        final prefix = '$markerPrefix$markerId:';
        final markerName = image.altText!.substring(prefix.length);
        layers.add(layer.copyWith(
          content: image.copyWith(altText: '$markerPrefix$newId:$markerName'),
        ));
      }
      reconciledSlides.add(slide.copyWith(layers: layers));
    }

    return (
      metadata: PresentationMetadataStore(
        presentationId: metadata.presentationId,
        activities: activities,
        settings: metadata.settings,
      ),
      slides: reconciledSlides,
    );
  }

  static PresentationMetadataStore _migrateLegacyQuizMetadata(
    PresentationMetadataStore metadata,
    List<PresentationSlide> slides,
  ) {
    final found = <String, InteractiveActivity>{};
    // Keys whose marker is a future/corrupt version: their existing canonical
    // record (if any) is kept untouched and no new record is derived.
    final preserved = <String>{};
    for (final slide in slides) {
      for (var index = 0; index < slide.source.elements.length; index++) {
        final element = slide.source.elements[index];
        final description = switch (element) {
          ShapeElement(:final altText) => altText,
          ImageElement(:final altText) => altText,
          _ => null,
        };
        if (PptxQuizMarker.parse(description ?? '') == null) continue;
        final key =
            '${slide.id}:${element.shapeId > 0 ? element.shapeId : 'index-$index'}';
        final id = 'quiz-${sha256.convert(utf8.encode('${slide.id}/$key'))}';
        final definition = PptxQuizDefinition.fromMarker(description);
        if (!definition.isSupported) {
          preserved.add(key);
          continue;
        }
        final activity = InteractiveActivity(
          id: id,
          slideId: slide.id,
          type: 'quiz',
          schemaVersion: PptxQuizDefinition.schemaVersion,
          data: {
            'legacyElementKey': key,
            'sourceShapeId': element.shapeId,
            'question': definition.question,
            'choices': definition.choices,
            'correctIndex': definition.correctIndex,
            'points': definition.points,
            'showFeedback': definition.showFeedback,
            'durationSeconds': definition.durationSeconds,
            'type': definition.type,
            'developerMode': definition.developerMode,
            'startOnFirstResponse': definition.startOnFirstResponse,
            'mode': definition.mode,
            'moodleBaseUrl': definition.moodleBaseUrl,
            if (definition.moodleCourseId != null)
              'moodleCourseId': definition.moodleCourseId,
            if (definition.moodleQuizId != null)
              'moodleQuizId': definition.moodleQuizId,
            'moodleXml': definition.moodleXml,
          },
        );
        try {
          validateQuizActivityData(activity.data);
        } on FormatException {
          // The AltText marker stays authoritative; an invalid legacy value
          // must not produce a canonical record that would block saving.
          preserved.add(key);
          continue;
        }
        found[key] = activity;
      }
    }
    final activities = <InteractiveActivity>[
      for (final activity in metadata.activities)
        if (activity.type != 'quiz' ||
            activity.data['legacyElementKey'] is! String ||
            preserved.contains(activity.data['legacyElementKey']) ||
            found.containsKey(activity.data['legacyElementKey']))
          activity.data['legacyElementKey'] is String
              ? found.remove(activity.data['legacyElementKey']) ?? activity
              : activity,
      ...found.values,
    ];
    return PresentationMetadataStore(
      presentationId: metadata.presentationId,
      activities: activities,
      settings: metadata.settings,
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
      PresentationDocument(
        source: source,
        slides: value,
        metadata: metadata,
        dashboardPackages: dashboardPackages,
      );

  PresentationDocument withMetadata(PresentationMetadataStore value) =>
      PresentationDocument(
        source: source,
        slides: slides,
        metadata: value,
        dashboardPackages: dashboardPackages,
      );

  PresentationDocument withDashboardPackage(String sha256, Uint8List bytes) =>
      PresentationDocument(
        source: source,
        slides: slides,
        metadata: metadata,
        dashboardPackages: {...dashboardPackages, sha256: bytes},
      );

  PresentationDocument withDashboardPackages(Map<String, Uint8List> packages) =>
      PresentationDocument(
        source: source,
        slides: slides,
        metadata: metadata,
        dashboardPackages: packages,
      );

  Map<String, Object?> describe() => {
        'width': source.canvasWidth,
        'height': source.canvasHeight,
        'slides': slides.map((s) => s.describe()).toList(),
      };
}

String _newPresentationId() {
  final random = math.Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex =
      bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
