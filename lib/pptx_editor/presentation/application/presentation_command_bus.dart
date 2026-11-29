import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color;
import 'dart:convert';
import 'package:image/image.dart' as img;
import '../../models/pptx_models.dart';
import '../domain/presentation_document.dart';
import '../domain/animation_cue.dart';
import '../infrastructure/legacy_adapter.dart';
import '../infrastructure/native_codec.dart';

enum CommandOrigin { ui, agent }

class PresentationCommand {
  final String name;
  final Map<String, Object?> input;
  PresentationCommand(this.name, Map<String, Object?> input)
      : input = Map.unmodifiable(input);
}

class CommandFailure implements Exception {
  final String code, message;
  const CommandFailure(this.code, this.message);
  @override
  String toString() => message;
}

class PresentationHistoryEntry {
  final PresentationDocument before, after;
  final CommandOrigin origin;
  final List<String> commands;
  PresentationHistoryEntry(
    this.before,
    this.after,
    this.origin,
    Iterable<String> commands,
  ) : commands = List.unmodifiable(commands);
}

/// Shared entrypoint for UI and tools. Batches commit once or not at all.
class PresentationCommandBus extends ChangeNotifier {
  PresentationDocument _document;
  final int historyLimit;
  final _undo = <PresentationHistoryEntry>[];
  final _redo = <PresentationHistoryEntry>[];
  int _serial = 0;
  String? _currentSlideId;
  Set<String> _selection = {};

  PresentationCommandBus(this._document, {this.historyLimit = 100}) {
    if (historyLimit < 1) throw ArgumentError.value(historyLimit);
    _currentSlideId = _document.slides.firstOrNull?.id;
  }
  PresentationDocument get document => _document;
  String? get currentSlideId => _currentSlideId;
  Set<String> get selection => Set.unmodifiable(_selection);
  PresentationSlide? get currentSlide =>
      _document.slides.where((s) => s.id == _currentSlideId).firstOrNull;
  List<PresentationHistoryEntry> get history => List.unmodifiable(_undo);
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void selectSlide(String id) {
    if (!_document.slides.any((s) => s.id == id)) {
      throw const CommandFailure('not_found', 'Slide nÃ£o encontrado.');
    }
    _currentSlideId = id;
    _selection = {};
    notifyListeners();
  }

  void selectElements(Iterable<String> ids) {
    final selected = ids.toSet();
    final allowed = currentSlide?.layers.map((e) => e.id).toSet() ?? {};
    if (!allowed.containsAll(selected)) {
      throw const CommandFailure('not_found', 'Camada fora do slide atual.');
    }
    _selection = selected;
    notifyListeners();
  }

  void execute(
    PresentationCommand command, {
    CommandOrigin origin = CommandOrigin.ui,
  }) =>
      executeBatch([command], origin: origin);

  void executeBatch(
    List<PresentationCommand> commands, {
    CommandOrigin origin = CommandOrigin.ui,
  }) {
    if (commands.isEmpty) return;
    if (commands.length > 200) {
      throw const CommandFailure('batch_limit', 'MÃ¡ximo de 200 comandos.');
    }
    final before = _document;
    var after = before;
    for (final command in commands) {
      after = _apply(after, command);
    }
    _undo.add(
      PresentationHistoryEntry(
        before,
        after,
        origin,
        commands.map((c) => c.name),
      ),
    );
    if (_undo.length > historyLimit) _undo.removeAt(0);
    _redo.clear();
    _document = after;
    _reconcileSelection();
    notifyListeners();
  }

  void undo() {
    if (!canUndo) return;
    final entry = _undo.removeLast();
    _redo.add(entry);
    _document = entry.before;
    _reconcileSelection();
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    final entry = _redo.removeLast();
    _undo.add(entry);
    _document = entry.after;
    _reconcileSelection();
    notifyListeners();
  }

  void _reconcileSelection() {
    if (currentSlide == null) {
      _currentSlideId = _document.slides.firstOrNull?.id;
    }
    final ids = currentSlide?.layers.map((e) => e.id).toSet() ?? {};
    _selection = _selection.intersection(ids);
  }

  void replaceDocument(
    PresentationDocument value, {
    CommandOrigin origin = CommandOrigin.ui,
  }) {
    _undo.add(
      PresentationHistoryEntry(_document, value, origin, ['project.open']),
    );
    if (_undo.length > historyLimit) _undo.removeAt(0);
    _redo.clear();
    _document = value;
    _reconcileSelection();
    notifyListeners();
  }

  String _id(PresentationDocument d) {
    final used = {
      for (final s in d.slides) s.id,
      for (final s in d.slides) ...s.layers.map((e) => e.id),
      for (final s in d.slides) ...s.animations.map((e) => e.id),
    };
    String next;
    do {
      next = 'edit-${++_serial}';
    } while (used.contains(next));
    return next;
  }

  PresentationDocument _apply(PresentationDocument d, PresentationCommand c) {
    final a = c.input;
    final slides = [...d.slides];
    if (c.name == 'presentation.createSlide') {
      slides.add(
        PresentationSlide(
          id: _id(d),
          source: SlideData(index: slides.length, elements: const []),
          layers: [],
        ),
      );
      return d.withSlides(slides);
    }
    final slideId = _string(a, 'slideId');
    final si = slides.indexWhere((s) => s.id == slideId);
    if (si < 0) {
      throw const CommandFailure('not_found', 'Slide nÃ£o encontrado.');
    }
    final slide = slides[si];
    if (c.name == 'slide.setBackground') {
      final color = _color(a, 'color');
      final old = slide.source;
      slides[si] = slide.copyWith(
        source: SlideData(
          index: old.index,
          elements: old.elements,
          background: SlideBackground(fill: SolidFill(color)),
          animSteps: old.animSteps,
          transitionMs: old.transitionMs,
          notes: old.notes,
        ),
      );
      return d.withSlides(slides);
    }
    if (c.name.startsWith('animation.')) {
      final cues = [...slide.animations];
      if (c.name == 'animation.add' || c.name == 'animation.update') {
        final elementId = _string(a, 'elementId');
        final layer = slide.layers.where((e) => e.id == elementId).firstOrNull;
        if (layer == null) {
          throw const CommandFailure('not_found', 'Camada nÃ£o encontrada.');
        }
        if (layer.locked) {
          throw const CommandFailure('locked', 'Camada bloqueada.');
        }
        try {
          final cue = AnimationCue.fromJson({
            ...a,
            'id':
                c.name == 'animation.add' ? _id(d) : _string(a, 'animationId'),
          });
          if (c.name == 'animation.add') {
            cues.add(cue);
          } else {
            final index = cues.indexWhere((a) => a.id == cue.id);
            if (index < 0) {
              throw const CommandFailure(
                'not_found',
                'AnimaÃ§Ã£o nÃ£o encontrada.',
              );
            }
            cues[index] = cue;
          }
        } on ArgumentError {
          throw const CommandFailure(
            'invalid_input',
            'Efeito ou trigger invÃ¡lido.',
          );
        } on FormatException {
          throw const CommandFailure(
            'invalid_input',
            'Tempo ou valor de animaÃ§Ã£o invÃ¡lido.',
          );
        } on TypeError {
          throw const CommandFailure(
            'invalid_input',
            'Campos de animaÃ§Ã£o incompletos.',
          );
        }
      } else {
        final index = cues.indexWhere(
          (cue) => cue.id == _string(a, 'animationId'),
        );
        if (index < 0) {
          throw const CommandFailure(
              'not_found', 'AnimaÃ§Ã£o nÃ£o encontrada.');
        }
        if (slide.layers.any(
          (e) => e.id == cues[index].elementId && e.locked,
        )) {
          throw const CommandFailure('locked', 'Camada bloqueada.');
        }
        if (c.name == 'animation.remove') {
          cues.removeAt(index);
        } else if (c.name == 'animation.reorder') {
          final dest = a['index'];
          if (dest is! int || dest < 0 || dest >= cues.length) {
            throw const CommandFailure(
              'invalid_input',
              'PosiÃ§Ã£o de animaÃ§Ã£o invÃ¡lida.',
            );
          }
          cues.insert(dest, cues.removeAt(index));
        } else {
          throw const CommandFailure(
            'unknown_command',
            'Comando desconhecido.',
          );
        }
      }
      slides[si] = slide.copyWith(animations: cues);
      return d.withSlides(slides);
    }
    if (c.name == 'notes.set') {
      slides[si] = slide.copyWith(notes: _string(a, 'text', allowEmpty: true));
      return d.withSlides(slides);
    }
    if (c.name == 'presentation.reorderSlide') {
      final index = a['index'];
      if (index is! int || index < 0 || index >= slides.length) {
        throw const CommandFailure(
          'invalid_input',
          'Ãndice de slide invÃ¡lido.',
        );
      }
      slides.removeAt(si);
      slides.insert(index, slide);
      return d.withSlides(slides);
    }
    if (c.name == 'presentation.deleteSlide') {
      slides.removeAt(si);
      return d.withSlides(slides);
    }
    if (c.name == 'presentation.duplicateSlide') {
      final id = _id(d);
      slides.insert(
        si + 1,
        slide.copyWith(
          id: id,
          animations: [
            for (var i = 0; i < slide.animations.length; i++)
              AnimationCue.fromJson({
                ...slide.animations[i].toJson(),
                'id': '$id-animation-$i',
                'elementId':
                    '$id-layer-${slide.layers.indexWhere((e) => e.id == slide.animations[i].elementId)}',
              }),
          ],
          layers: [
            for (var i = 0; i < slide.layers.length; i++)
              slide.layers[i].copyWith(id: '$id-layer-$i'),
          ],
        ),
      );
      return d.withSlides(slides);
    }
    final layers = [...slide.layers];
    if (c.name == 'shape.create' || c.name == 'image.create') {
      final x = _number(a, 'x'), y = _number(a, 'y');
      final width = _number(a, 'width', min: 1),
          height = _number(a, 'height', min: 1);
      final SlideElement content;
      if (c.name == 'shape.create') {
        final geometry = _string(a, 'geometry');
        if (!{'rect', 'roundRect', 'ellipse'}.contains(geometry)) {
          throw const CommandFailure('invalid_input', 'Forma nÃ£o suportada.');
        }
        content = ShapeElement(
          xEmu: 0,
          yEmu: 0,
          cxEmu: 1,
          cyEmu: 1,
          zOrder: layers.length,
          presetGeometry: geometry,
          fill: SolidFill(_color(a, 'color')),
          paragraphs: const [],
          bodyProps: const TextBodyProperties(),
        );
      } else {
        try {
          final bytes = base64Decode(_string(a, 'base64'));
          if (bytes.length > 25 * 1024 * 1024 ||
              img.decodeImage(bytes) == null) {
            throw const FormatException('Imagem invÃ¡lida ou maior que 25 MB.');
          }
          content = ImageElement(
            xEmu: 0,
            yEmu: 0,
            cxEmu: 1,
            cyEmu: 1,
            zOrder: layers.length,
            imageBytes: bytes.asUnmodifiableView(),
            mimeType: _string(a, 'mimeType'),
            altText: _string(a, 'description', allowEmpty: true),
          );
        } on FormatException {
          throw const CommandFailure(
            'invalid_input',
            'Imagem invÃ¡lida ou maior que 25 MB.',
          );
        }
      }
      layers.add(
        PresentationLayer(
          id: _id(d),
          content: content,
          x: x,
          y: y,
          width: width,
          height: height,
        ),
      );
    } else if (c.name == 'text.create') {
      final text = _string(a, 'text', allowEmpty: true);
      final x = _number(a, 'x'), y = _number(a, 'y');
      final w = _number(a, 'width', min: 1), h = _number(a, 'height', min: 1);
      final size =
          a.containsKey('fontSize') ? _number(a, 'fontSize', min: 1) : 32.0;
      layers.add(
        PresentationLayer(
          id: _id(d),
          x: x,
          y: y,
          width: w,
          height: h,
          content: ShapeElement(
            xEmu: 0,
            yEmu: 0,
            cxEmu: 1,
            cyEmu: 1,
            zOrder: layers.length,
            bodyProps: const TextBodyProperties(),
            paragraphs: [
              TextParagraph(
                runs: [
                  TextRun(
                    text: text,
                    props: RunProperties(fontSizePt: size),
                  ),
                ],
                props: const ParagraphProperties(),
              ),
            ],
          ),
        ),
      );
    } else {
      final id = _string(a, 'elementId');
      final ei = layers.indexWhere((e) => e.id == id);
      if (ei < 0) {
        throw const CommandFailure('not_found', 'Camada nÃ£o encontrada.');
      }
      var e = layers[ei];
      if (e.locked && c.name != 'element.setLocked') {
        throw const CommandFailure('locked', 'Desbloqueie a camada primeiro.');
      }
      switch (c.name) {
        case 'text.changeStyle':
          if (e.content is! ShapeElement) {
            throw const CommandFailure('wrong_type', 'Selecione texto.');
          }
          final size = _number(a, 'fontSize', min: 1, max: 400);
          final color = _color(a, 'color');
          final bold = _bool(a, 'bold');
          final map = Map<String, dynamic>.from(encodeNative(e.content) as Map);
          for (final paragraph in map['paragraphs'] as List) {
            for (final run in paragraph['runs'] as List) {
              (run['props'] as Map).addAll(<String, Object?>{
                'fontSizePt': size,
                'color': color.toARGB32(),
                'bold': bold,
              });
            }
          }
          e = e.copyWith(content: decodeNative(map) as ShapeElement);
        case 'element.move':
          e = e.copyWith(x: _number(a, 'x'), y: _number(a, 'y'));
        case 'element.resize':
          e = e.copyWith(
            width: _number(a, 'width', min: 1),
            height: _number(a, 'height', min: 1),
          );
        case 'element.rotate':
          if (e.content is TableElement) {
            throw const CommandFailure(
              'unsupported',
              'RotaÃ§Ã£o de tabelas ainda nÃ£o suportada.',
            );
          }
          e = e.copyWith(rotation: _number(a, 'rotation'));
        case 'element.changeOpacity':
          e = e.copyWith(opacity: _number(a, 'opacity', min: 0, max: 1));
        case 'element.setVisible':
          e = e.copyWith(visible: _bool(a, 'visible'));
        case 'element.setLocked':
          e = e.copyWith(locked: _bool(a, 'locked'));
        case 'text.update':
          if (e.content is! ShapeElement) {
            throw const CommandFailure(
              'wrong_type',
              'Selecione uma camada de texto.',
            );
          }
          e = e.copyWith(
            content: replaceLayerText(
              e,
              d.source,
              _string(a, 'text', allowEmpty: true),
            ),
          );
        case 'element.setQuizMarker':
          final marker = _string(a, 'marker', allowEmpty: true);
          e = e.copyWith(content: _withAltText(e.content, marker));
        case 'element.delete':
          layers.removeAt(ei);
        case 'element.duplicate':
          layers.insert(
            ei + 1,
            e.copyWith(id: _id(d), x: e.x + 20, y: e.y + 20),
          );
        case 'element.changeLayer':
          final index = a['index'];
          if (index is! int || index < 0 || index >= layers.length) {
            throw const CommandFailure(
              'invalid_input',
              'Ãndice de camada invÃ¡lido.',
            );
          }
          layers.removeAt(ei);
          layers.insert(index, e);
        default:
          throw CommandFailure(
            'unknown_command',
            'Comando desconhecido: ${c.name}',
          );
      }
      if (!{
        'element.delete',
        'element.duplicate',
        'element.changeLayer',
      }.contains(c.name)) {
        layers[ei] = e;
      }
    }
    slides[si] = slide.copyWith(
      layers: layers,
      animations: slide.animations.where(
        (a) => layers.any((e) => e.id == a.elementId),
      ),
    );
    return d.withSlides(slides);
  }

  SlideElement _withAltText(SlideElement content, String marker) {
    return switch (content) {
      ShapeElement() => ShapeElement(
          xEmu: content.xEmu,
          yEmu: content.yEmu,
          cxEmu: content.cxEmu,
          cyEmu: content.cyEmu,
          zOrder: content.zOrder,
          rotationDeg: content.rotationDeg,
          shapeId: content.shapeId,
          commandText: content.commandText,
          presetGeometry: content.presetGeometry,
          fill: content.fill,
          outline: content.outline,
          paragraphs: content.paragraphs,
          bodyProps: content.bodyProps,
          adjValue: content.adjValue,
          altText: marker,
          placeholderType: content.placeholderType,
        ),
      ImageElement() => ImageElement(
          xEmu: content.xEmu,
          yEmu: content.yEmu,
          cxEmu: content.cxEmu,
          cyEmu: content.cyEmu,
          zOrder: content.zOrder,
          rotationDeg: content.rotationDeg,
          shapeId: content.shapeId,
          commandText: content.commandText,
          imageBytes: content.imageBytes,
          mimeType: content.mimeType,
          altText: marker,
        ),
      _ =>
        throw const CommandFailure('wrong_type', 'Selecione texto ou imagem.'),
    };
  }

  Color _color(Map<String, Object?> input, String key) {
    final value = input[key];
    if (value is! String || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
      throw const CommandFailure(
        'invalid_input',
        'Use uma cor hexadecimal #RRGGBB.',
      );
    }
    return Color(0xff000000 | int.parse(value.substring(1), radix: 16));
  }

  String _string(
    Map<String, Object?> a,
    String key, {
    bool allowEmpty = false,
  }) {
    final v = a[key];
    if (v is! String || (!allowEmpty && v.trim().isEmpty)) {
      throw CommandFailure('invalid_input', 'Campo $key invÃ¡lido.');
    }
    return v;
  }

  double _number(
    Map<String, Object?> a,
    String key, {
    double? min,
    double? max,
  }) {
    final v = a[key];
    if (v is! num ||
        !v.isFinite ||
        (min != null && v < min) ||
        (max != null && v > max)) {
      throw CommandFailure('invalid_input', 'Valor $key invÃ¡lido.');
    }
    return v.toDouble();
  }

  bool _bool(Map<String, Object?> a, String key) {
    final v = a[key];
    if (v is! bool) {
      throw CommandFailure('invalid_input', 'Campo $key invÃ¡lido.');
    }
    return v;
  }
}
