import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/animation_cue.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/project_codec.dart';

void main() {
  test('removes the final effect from a shared native click group', () {
    final path = Platform.environment['PPTX_ANIMATED_PATH'];
    if (path == null || !File(path).existsSync()) return;
    final original = _pptxWithSecondEffect(
      Uint8List.fromList(File(path).readAsBytesSync()),
    );
    final parsed = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(parsed));
    final slide =
        bus.document.slides.firstWhere((slide) => slide.animations.length >= 2);
    final cues = slide.animations.where((cue) => cue.timingId != null).toList();
    expect(cues.length, 2);
    bus.execute(PresentationCommand('animation.remove', {
      'slideId': slide.id,
      'animationId': cues.last.id,
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final remaining =
        PptxParser().parse(saved).slides[slide.source.index].nativeAnimations;
    expect(remaining.map((cue) => cue.timingId), [cues.first.timingId]);
    bus.dispose();

    final firstBus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    firstBus.execute(PresentationCommand('animation.remove', {
      'slideId': slide.id,
      'animationId': cues.first.id,
    }));
    expect(
      () => PptxDocumentWriter().write(
        original: original,
        document: firstBus.document,
      ),
      throwsA(isA<UnsupportedError>()),
    );
    firstBus.dispose();
  });

  test('reorders two imported native click groups', () {
    final path = Platform.environment['PPTX_PATH'];
    if (path == null || !File(path).existsSync()) return;
    final original = Uint8List.fromList(File(path).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(parsed));
    final slide = bus.document.slides.firstWhere((slide) =>
        slide.layers.where((layer) => layer.content.shapeId > 0).length >= 2);
    final layers = slide.layers
        .where((layer) => layer.content.shapeId > 0)
        .take(2)
        .toList();
    for (final layer in layers) {
      bus.execute(PresentationCommand('animation.add', {
        'slideId': slide.id,
        'elementId': layer.id,
        'effect': 'fadeIn',
        'trigger': 'onClick',
        'duration': 0.5,
        'delay': 0,
        'value': 100,
      }));
    }
    final firstSave = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final firstParsed = PptxParser().parse(firstSave);
    final importedBus = PresentationCommandBus(
      PresentationDocument.fromPresentation(firstParsed),
    );
    final importedSlide = importedBus.document.slides[slide.source.index];
    final originalOrder = importedSlide.animations
        .where((cue) => cue.timingId != null)
        .map((cue) => cue.timingId)
        .toList();
    expect(originalOrder.length, 2);
    importedBus.execute(PresentationCommand('animation.reorder', {
      'slideId': importedSlide.id,
      'animationId': importedSlide.animations.last.id,
      'index': 0,
    }));
    final secondSave = PptxDocumentWriter().write(
      original: firstSave,
      document: importedBus.document,
    );
    final reordered = PptxParser()
        .parse(secondSave)
        .slides[slide.source.index]
        .nativeAnimations
        .map((cue) => cue.timingId)
        .toList();
    expect(reordered, originalOrder.reversed.toList());
    importedBus.dispose();
    bus.dispose();
  });

  test('changes the delay of an imported native animation', () {
    final path = Platform.environment['PPTX_ANIMATED_PATH'];
    if (path == null || !File(path).existsSync()) return;
    final original = Uint8List.fromList(File(path).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(parsed));
    final slide = bus.document.slides.firstWhere(
        (slide) => slide.animations.any((cue) => cue.timingId != null));
    final cue = slide.animations.firstWhere((cue) => cue.timingId != null);
    bus.execute(PresentationCommand('animation.update', {
      'slideId': slide.id,
      'animationId': cue.id,
      'elementId': cue.elementId,
      'effect': cue.effect.name,
      'trigger': cue.trigger.name,
      'duration': cue.duration,
      'delay': 0.4,
      'value': cue.value,
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    expect(
      reopened.slides[slide.source.index].nativeAnimations
          .firstWhere((item) => item.timingId == cue.timingId)
          .delay,
      0.4,
    );
    bus.dispose();
  });

  test('removes an imported native animation from the timing tree', () {
    final path = Platform.environment['PPTX_ANIMATED_PATH'];
    if (path == null || !File(path).existsSync()) return;
    final original = Uint8List.fromList(File(path).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(parsed));
    final slide = bus.document.slides.firstWhere(
        (slide) => slide.animations.any((cue) => cue.timingId != null));
    final cue = slide.animations.firstWhere((cue) => cue.timingId != null);
    final before = parsed.slides[slide.source.index].nativeAnimations.length;
    bus.execute(PresentationCommand('animation.remove', {
      'slideId': slide.id,
      'animationId': cue.id,
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    expect(reopened.slides[slide.source.index].nativeAnimations.length,
        before - 1);
    bus.dispose();
  });

  test('appends an animation while preserving imported timing effects', () {
    final path = Platform.environment['PPTX_ANIMATED_PATH'];
    if (path == null || !File(path).existsSync()) return;
    final original = Uint8List.fromList(File(path).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final animatedIndex =
        parsed.slides.indexWhere((slide) => slide.nativeAnimations.isNotEmpty);
    expect(animatedIndex, greaterThanOrEqualTo(0));
    final before = parsed.slides[animatedIndex].nativeAnimations;
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(parsed));
    final slide = bus.document.slides[animatedIndex];
    final layer = slide.layers.firstWhere((layer) => layer.content.shapeId > 0);
    bus.execute(PresentationCommand('animation.add', {
      'slideId': slide.id,
      'elementId': layer.id,
      'effect': 'appear',
      'trigger': 'onClick',
      'duration': 0,
      'delay': 0,
      'value': 100,
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final after =
        PptxParser().parse(saved).slides[animatedIndex].nativeAnimations;
    expect(after.length, before.length + 1);
    for (final imported in before) {
      expect(
          after.any((cue) =>
              cue.shapeId == imported.shapeId && cue.effect == imported.effect),
          true);
    }
    final addedCue = bus.document.slides[animatedIndex].animations.last;
    bus.execute(PresentationCommand('animation.reorder', {
      'slideId': slide.id,
      'animationId': addedCue.id,
      'index': 0,
    }));
    final reordered = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reorderedCues =
        PptxParser().parse(reordered).slides[animatedIndex].nativeAnimations;
    expect(reorderedCues.length, before.length + 1);
    expect(reorderedCues.first.timingId, isNot(before.first.timingId));
    bus.dispose();
  });

  test('adds a native fade animation and reads its effect after reopening', () {
    final path = Platform.environment['PPTX_PATH'];
    if (path == null || !File(path).existsSync()) return;
    final original = Uint8List.fromList(File(path).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(parsed));
    final slide = bus.document.slides.firstWhere(
        (slide) => slide.layers.any((layer) => layer.content.shapeId > 0));
    final layer = slide.layers.firstWhere((layer) => layer.content.shapeId > 0);
    bus.execute(PresentationCommand('animation.add', {
      'slideId': slide.id,
      'elementId': layer.id,
      'effect': 'fadeIn',
      'trigger': 'onClick',
      'duration': 0.75,
      'delay': 0.25,
      'value': 100,
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    final newCues = reopened.slides[slide.source.index].nativeAnimations
        .where((cue) => cue.shapeId == layer.content.shapeId)
        .toList();
    expect(
        newCues.any((cue) =>
            cue.effect == 'fadeIn' &&
            cue.trigger == 'onClick' &&
            cue.duration == 0.75 &&
            cue.delay == 0.25),
        true);
    final reopenedBus = PresentationCommandBus(
      PresentationDocument.fromPresentation(reopened),
    );
    final importedCue = reopenedBus
        .document.slides[slide.source.index].animations
        .firstWhere((cue) =>
            cue.elementId == layer.id && cue.effect == AnimationEffect.fadeIn);
    reopenedBus.execute(PresentationCommand('animation.update', {
      'slideId': reopenedBus.document.slides[slide.source.index].id,
      'animationId': importedCue.id,
      'elementId': importedCue.elementId,
      'effect': importedCue.effect.name,
      'trigger': importedCue.trigger.name,
      'duration': 1.2,
      'delay': 0.3,
      'value': importedCue.value,
    }));
    final secondSave = PptxDocumentWriter().write(
      original: saved,
      document: reopenedBus.document,
    );
    final twiceReopened = PptxParser().parse(secondSave);
    final twiceSavedCues = twiceReopened
        .slides[slide.source.index].nativeAnimations
        .where((cue) =>
            cue.shapeId == layer.content.shapeId && cue.effect == 'fadeIn')
        .toList();
    expect(twiceSavedCues.length, 1);
    expect(twiceSavedCues.single.duration, 1.2);
    expect(twiceSavedCues.single.delay, 0.3);
    reopenedBus.dispose();
    bus.dispose();
  });

  test('imports an existing native click animation with its shape target', () {
    final path = Platform.environment['PPTX_ANIMATED_PATH'];
    if (path == null || !File(path).existsSync()) return;
    final original = Uint8List.fromList(File(path).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final animated = parsed.slides
        .where((slide) =>
            slide.nativeAnimations.any((cue) => cue.effect == 'appear'))
        .toList();
    expect(animated, isNotEmpty);
    expect(animated.first.nativeAnimations.first.shapeId, greaterThan(0));
    final document = PresentationDocument.fromPresentation(parsed);
    final importedCues = document.slides
        .expand((slide) => slide.animations)
        .where((cue) => cue.effect == AnimationEffect.appear)
        .toList();
    expect(importedCues, isNotEmpty);
    final project = PresentationProjectCodec().encode(document);
    final reopened = PresentationProjectCodec().decode(project);
    expect(
        reopened.source.slides
            .expand((slide) => slide.nativeAnimations)
            .where((cue) => cue.effect == 'appear'),
        isNotEmpty);
  });
}

Uint8List _pptxWithSecondEffect(Uint8List original) {
  final source = ZipDecoder().decodeBytes(original);
  final result = Archive();
  var changed = false;
  for (final file in source.files) {
    if (!file.isFile) continue;
    var bytes = Uint8List.fromList(file.content as List<int>);
    if (!changed &&
        file.name.startsWith('ppt/slides/slide') &&
        file.name.endsWith('.xml')) {
      final xml = XmlDocument.parse(utf8.decode(bytes));
      final effect = xml.descendants
          .whereType<XmlElement>()
          .where((node) =>
              node.localName == 'cTn' &&
              node.getAttribute('nodeType') == 'clickEffect')
          .firstOrNull;
      if (effect != null) {
        final wrapper = effect.parentElement!;
        final cloned = XmlDocument.parse(wrapper.toXmlString()).rootElement;
        cloned.remove();
        final ids = xml.descendants
            .whereType<XmlElement>()
            .where((node) => node.localName == 'cTn')
            .map((node) => int.tryParse(node.getAttribute('id') ?? '') ?? 0);
        var nextId = ids.reduce((a, b) => a > b ? a : b) + 1;
        for (final node in <XmlElement>[
          cloned,
          ...cloned.descendants.whereType<XmlElement>(),
        ].where((node) => node.localName == 'cTn')) {
          node.setAttribute('id', '${nextId++}');
          if (node.getAttribute('nodeType') == 'clickEffect') {
            node.setAttribute('nodeType', 'withEffect');
          }
        }
        wrapper.parentElement!.children.add(cloned);
        bytes = Uint8List.fromList(utf8.encode(xml.toXmlString()));
        changed = true;
      }
    }
    result.addFile(ArchiveFile(file.name, bytes.length, bytes));
  }
  if (!changed) throw StateError('PPTX de teste sem efeito de clique.');
  return Uint8List.fromList(ZipEncoder().encodeBytes(result));
}
