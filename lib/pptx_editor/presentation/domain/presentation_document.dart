import '../../models/pptx_models.dart';
import 'animation_cue.dart';

/// Editable layer. Rich imported content stays intact; geometry uses canvas px.
class PresentationLayer {
  final String id;
  final SlideElement content;
  final double x, y, width, height, rotation, opacity;
  final bool visible, locked;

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
        'text': text,
      };
}

class PresentationSlide {
  final String id;
  final SlideData source;
  final List<PresentationLayer> layers;
  final String notes;
  final List<AnimationCue> animations;
  PresentationSlide({
    required this.id,
    required this.source,
    required Iterable<PresentationLayer> layers,
    String? notes,
    Iterable<AnimationCue> animations = const [],
  })  : layers = List.unmodifiable(layers),
        notes = notes ?? source.notes ?? '',
        animations = List.unmodifiable(animations);

  PresentationSlide copyWith({
    String? id,
    SlideData? source,
    Iterable<PresentationLayer>? layers,
    String? notes,
    Iterable<AnimationCue>? animations,
  }) =>
      PresentationSlide(
        id: id ?? this.id,
        source: source ?? this.source,
        layers: layers ?? this.layers,
        notes: notes ?? this.notes,
        animations: animations ?? this.animations,
      );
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
      );

  static List<AnimationCue> _importAnimations(SlideData slide, int slideIndex) {
    final cues = <AnimationCue>[];
    for (var step = 0; step < slide.animSteps.length; step++) {
      var first = true;
      for (var i = 0; i < slide.elements.length; i++) {
        final element = slide.elements[i];
        if (element.shapeId == 0 ||
            !slide.animSteps[step].contains(element.shapeId)) {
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
        'slides': [
          for (final s in slides)
            {
              'id': s.id,
              'notes': s.notes,
              'layers': s.layers.map((e) => e.describe()).toList(),
              'importedAnimationSteps': s.source.animSteps,
              'animations': s.animations.map((a) => a.toJson()).toList(),
            },
        ],
      };
}
