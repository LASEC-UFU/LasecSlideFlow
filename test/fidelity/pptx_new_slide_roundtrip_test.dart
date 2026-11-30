import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart' show Color, TextAlign;
import 'package:image/image.dart' as img;
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_output_validator.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/presentation_package.dart';

void main() {
  test('inserts an editable native table into a real PPTX', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final source = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    final slideId = bus.document.slides.first.id;
    expect(
        tools.call('table.create', {
          'slideId': slideId,
          'rows': 3,
          'columns': 2,
          'x': 180,
          'y': 160,
          'width': 400,
          'height': 240,
        })['ok'],
        true);
    final tableLayer = bus.document.slides.first.layers.last;
    expect(
        tools.call('table.fillEmptyCell', {
          'slideId': slideId,
          'elementId': tableLayer.id,
          'rowIndex': 0,
          'cellIndex': 0,
          'text': 'Teste nativo',
        })['ok'],
        true);
    final output =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator()
        .validate(output, expectedSlides: source.slides.length);
    final reopened = PptxParser().parse(output);
    expect(reopened.slides, hasLength(source.slides.length));
    expect(reopened.slides.first.elements.length,
        source.slides.first.elements.length + 1);
    final table = reopened.slides.first.elements.whereType<TableElement>().last;
    expect(table.rows, hasLength(3));
    expect(table.rows.first.cells, hasLength(2));
    expect(table.rows.first.cells.first.paragraphs.first.runs.first.text,
        'Teste nativo');
    final secondBus =
        PresentationCommandBus(PresentationDocument.fromPresentation(reopened));
    addTearDown(secondBus.dispose);
    final secondTools = PresentationTools(secondBus);
    final reopenedLayer = secondBus.document.slides.first.layers
        .lastWhere((layer) => layer.content is TableElement);
    final target = {
      'slideId': secondBus.document.slides.first.id,
      'elementId': reopenedLayer.id,
    };
    expect(secondTools.call('table.insertRow', {...target, 'index': 1})['ok'],
        true);
    expect(
        secondTools.call('table.insertColumn', {...target, 'index': 1})['ok'],
        true);
    expect(
        secondTools.call('table.fillEmptyCell', {
          ...target,
          'rowIndex': 1,
          'cellIndex': 1,
          'text': 'Estrutura',
        })['ok'],
        true);
    expect(
        secondTools.call('table.mergeCells', {
          ...target,
          'rowIndex': 1,
          'cellIndex': 1,
          'rowSpan': 2,
          'columnSpan': 2,
        })['ok'],
        true);
    final secondOutput = PptxDocumentWriter()
        .write(original: output, document: secondBus.document);
    PptxOutputValidator()
        .validate(secondOutput, expectedSlides: source.slides.length);
    final secondReopened = PptxParser().parse(secondOutput);
    expect(secondReopened.slides.first.elements.length,
        source.slides.first.elements.length + 1);
    final editedTable =
        secondReopened.slides.first.elements.whereType<TableElement>().last;
    expect(editedTable.rows, hasLength(4));
    expect(editedTable.rows.first.cells, hasLength(3));
    expect(editedTable.rows[1].cells[1].paragraphs.first.runs.first.text,
        'Estrutura');
    expect(editedTable.rows[1].cells[1].gridSpan, 2);
    expect(editedTable.rows[1].cells[1].rowSpan, 2);
    expect(editedTable.rows[2].cells[2].hMerge, true);
    expect(editedTable.rows[2].cells[2].vMerge, true);
  });

  test('roundtrips an editable image shadow in a real PPTX', () {
    final pptxPath = Platform.environment['PPTX_ANIMATED_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final source = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0));
    final image = slide.layers.firstWhere(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0);
    final tools = PresentationTools(bus);
    expect(
        tools.call('element.setOuterShadow', {
          'slideId': slide.id,
          'elementId': image.id,
          'color': '#203040',
          'alpha': 0.5,
          'blurPt': 6,
          'distancePt': 4,
          'angleDeg': 55,
        })['ok'],
        true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(saved, expectedSlides: source.slides.length);
    final reopened = PptxParser().parse(saved);
    final edited = reopened.slides[slide.source.index].elements
        .whereType<ImageElement>()
        .singleWhere((element) => element.shapeId == image.content.shapeId);
    expect(edited.effects?.outerShadow?.blurEmu, closeTo(6 * 12700, 1));
    expect(edited.effects?.outerShadow?.color.a, closeTo(0.5, 0.001));
    expect(edited.imageBytes, (image.content as ImageElement).imageBytes);
  });

  test('rotates an imported native group in a real PPTX', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final source = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    PresentationSlide? chosenSlide;
    PresentationLayer? chosenLayer;
    for (final slide in bus.document.slides) {
      for (final layer in slide.layers) {
        if (layer.content.groupIds.length != 1 ||
            layer.content.groupIds.single <= 0) {
          continue;
        }
        final members = slide.layers
            .where((candidate) =>
                candidate.content.groupIds.length == 1 &&
                candidate.content.groupIds.single ==
                    layer.content.groupIds.single)
            .toList();
        if (members.length < 2 ||
            members.any((member) => member.content is! ShapeElement)) {
          continue;
        }
        final result = tools.call('element.rotateGroup', {
          'slideId': slide.id,
          'elementId': layer.id,
          'deltaDeg': 30,
        });
        if (result['ok'] == true) {
          chosenSlide = slide;
          chosenLayer = layer;
          break;
        }
      }
      if (chosenSlide != null) break;
    }
    expect(chosenSlide, isNotNull);
    expect(chosenLayer, isNotNull);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(saved, expectedSlides: source.slides.length);
    final reopened = PptxParser().parse(saved);
    final groupId = chosenLayer!.content.groupIds.single;
    final currentMembers = bus.document.slides
        .singleWhere((slide) => slide.id == chosenSlide!.id)
        .layers
        .where((layer) => layer.content.groupIds.contains(groupId))
        .toList();
    final reopenedMembers = reopened.slides[chosenSlide!.source.index].elements
        .where((element) => element.groupIds.contains(groupId))
        .toList();
    expect(reopenedMembers, hasLength(currentMembers.length));
    for (final layer in currentMembers) {
      final element = reopenedMembers.singleWhere(
          (candidate) => candidate.shapeId == layer.content.shapeId);
      expect(source.emuToPx(element.xEmu), closeTo(layer.x, 0.05));
      expect(source.emuToPx(element.yEmu), closeTo(layer.y, 0.05));
      expect(element.rotationDeg ?? 0, closeTo(layer.rotation, 0.05));
    }
  });

  test('roundtrips an editable gradient in a real PPTX', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final source = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) =>
            layer.content is ShapeElement &&
            !(layer.content as ShapeElement).isConnector &&
            layer.content.shapeId > 0));
    final layer = slide.layers.firstWhere((layer) =>
        layer.content is ShapeElement &&
        !(layer.content as ShapeElement).isConnector &&
        layer.content.shapeId > 0);
    final tools = PresentationTools(bus);
    expect(
        tools.call('shape.setGradient', {
          'slideId': slide.id,
          'elementId': layer.id,
          'startColor': '#112233',
          'endColor': '#AABBCC',
          'angleDeg': 35,
        })['ok'],
        true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(saved, expectedSlides: source.slides.length);
    final reopened = PptxParser().parse(saved);
    final shape = reopened.slides[slide.source.index].elements
        .whereType<ShapeElement>()
        .singleWhere((element) => element.shapeId == layer.content.shapeId);
    final gradient = shape.fill as GradientFill;
    expect(gradient.angleDeg, 35);
    expect(gradient.stops, hasLength(2));
    expect(gradient.stops.last.color.toARGB32(),
        const Color(0xFFAABBCC).toARGB32());
  });

  test('roundtrips native paragraph spacing, indent and numbering', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) =>
            layer.content is ShapeElement &&
            layer.content.shapeId > 0 &&
            (layer.content as ShapeElement)
                .paragraphs
                .any((p) => p.runs.isNotEmpty)));
    final layer = slide.layers.firstWhere((layer) =>
        layer.content is ShapeElement &&
        layer.content.shapeId > 0 &&
        (layer.content as ShapeElement)
            .paragraphs
            .any((p) => p.runs.isNotEmpty));
    final paragraphIndex = (layer.content as ShapeElement)
        .paragraphs
        .indexWhere((p) => p.runs.isNotEmpty);
    final originalText = layer.text;
    final tools = PresentationTools(bus);
    expect(
        tools.call('text.setParagraphFormat', {
          'slideId': slide.id,
          'elementId': layer.id,
          'paragraphIndex': paragraphIndex,
          'spaceBeforePt': 8,
          'spaceAfterPt': 6,
          'lineSpacingPt': 24,
          'leftIndentPt': 18,
          'firstLineIndentPt': -9,
          'level': 1,
          'bulletStyle': 'number',
          'numberStart': 3,
        })['ok'],
        true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator()
        .validate(saved, expectedSlides: bus.document.slides.length);
    final reopened = PptxParser().parse(saved);
    final shape = reopened.slides[slide.source.index].elements
        .whereType<ShapeElement>()
        .firstWhere((shape) => shape.shapeId == layer.content.shapeId);
    final props = shape.paragraphs[paragraphIndex].props;
    expect(props.spaceBeforePt, 8);
    expect(props.spaceAfterPt, 6);
    expect(props.lineSpacingPt, 24);
    expect(props.marLeftEmu, 228600);
    expect(props.indentEmu, -114300);
    expect(props.level, 1);
    expect(props.bullet?.isAutoNum, true);
    expect(props.bullet?.startAt, 3);
    expect(
        shape.paragraphs
            .map((p) => p.runs.map((r) => r.text).join())
            .join('\n'),
        originalText);
    bus.dispose();
  });

  test('new text box keeps its native layout after PPTX export', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    final slide = bus.document.slides.first;
    final tools = PresentationTools(bus);
    expect(
        tools.call('text.create', {
          'slideId': slide.id,
          'text': 'Texto editável SlideFlow',
          'x': 100,
          'y': 100,
          'width': 300,
          'height': 100,
        })['ok'],
        true);
    final created = bus.document.slides.first.layers.last;
    expect(
        tools.call('text.setLayout', {
          'slideId': slide.id,
          'elementId': created.id,
          'horizontal': 'center',
          'vertical': 'bottom',
          'marginRightPt': 4,
        })['ok'],
        true);
    expect(
        tools.call('text.setParagraphFormat', {
          'slideId': slide.id,
          'elementId': created.id,
          'paragraphIndex': 0,
          'spaceAfterPt': 5,
          'bulletStyle': 'char',
          'bulletChar': '✓',
        })['ok'],
        true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator()
        .validate(saved, expectedSlides: bus.document.slides.length);
    final reopened = PptxParser().parse(saved);
    final text = reopened.slides.first.elements
        .whereType<ShapeElement>()
        .firstWhere((shape) => shape.paragraphs.any((p) =>
            p.runs.any((run) => run.text == 'Texto editável SlideFlow')));
    expect(text.paragraphs.first.props.alignment, TextAlign.center);
    expect(text.bodyProps.vertAlign, VerticalAlignment.bottom);
    expect(text.bodyProps.insetRightEmu, 50800);
    expect(text.paragraphs.first.props.spaceAfterPt, 5);
    expect(text.paragraphs.first.props.bullet?.char, '✓');
    bus.dispose();
  });

  test('saves text alignment, wrapping and margins in a real PPTX', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) =>
            layer.content is ShapeElement &&
            layer.content.shapeId > 0 &&
            (layer.content as ShapeElement)
                .paragraphs
                .any((p) => p.runs.isNotEmpty)));
    final layer = slide.layers.firstWhere((layer) =>
        layer.content is ShapeElement &&
        layer.content.shapeId > 0 &&
        (layer.content as ShapeElement)
            .paragraphs
            .any((p) => p.runs.isNotEmpty));
    final originalText = layer.text;
    final tools = PresentationTools(bus);
    expect(
        tools.call('text.setLayout', {
          'slideId': slide.id,
          'elementId': layer.id,
          'horizontal': 'right',
          'vertical': 'middle',
          'orientation': 'vert270',
          'wrap': false,
          'marginLeftPt': 3,
          'marginTopPt': 2,
        })['ok'],
        true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator()
        .validate(saved, expectedSlides: bus.document.slides.length);
    final reopened = PptxParser().parse(saved);
    final edited = reopened.slides[slide.source.index].elements
        .whereType<ShapeElement>()
        .firstWhere((shape) => shape.shapeId == layer.content.shapeId);
    expect(edited.paragraphs.every((p) => p.props.alignment == TextAlign.right),
        true);
    expect(edited.bodyProps.vertAlign, VerticalAlignment.middle);
    expect(edited.bodyProps.vert, 'vert270');
    expect(edited.bodyProps.wordWrap, false);
    expect(edited.bodyProps.insetLeftEmu, 38100);
    expect(edited.bodyProps.insetTopEmu, 25400);
    expect(
        edited.paragraphs
            .map((p) => p.runs.map((r) => r.text).join())
            .join('\n'),
        originalText);
    bus.dispose();
  });

  test('pastes native media into a newly created slide', () {
    final pptxPath = Platform.environment['PPTX_ANIMATED_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    final sourceSlide = bus.document.slides.firstWhere((slide) => slide.layers
        .any((layer) =>
            layer.content is ImageElement && layer.content.shapeId > 0));
    final image = sourceSlide.layers.firstWhere(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0);
    final tools = PresentationTools(bus);
    bus.selectSlide(sourceSlide.id);
    expect(tools.call('element.select', {'elementId': image.id})['ok'], true);
    expect(tools.call('element.copySelection', {})['ok'], true);
    expect(tools.call('presentation.createSlide', {})['ok'], true);
    bus.selectSlide(bus.document.slides.last.id);
    expect(tools.call('element.pasteSelection', {})['ok'], true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator()
        .validate(saved, expectedSlides: bus.document.slides.length);
    final reopened = PptxParser().parse(saved);
    expect(
        reopened.slides.last.elements.whereType<ImageElement>().any((item) =>
            item.imageBytes != null &&
            item.imageBytes!.length ==
                (image.content as ImageElement).imageBytes!.length),
        isTrue);
    bus.dispose();
  });

  test('pastes imported editable text across slides with native formatting',
      () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    final sourceSlide = bus.document.slides.firstWhere((slide) => slide.layers
        .any((layer) =>
            layer.content is ShapeElement &&
            layer.content.shapeId > 0 &&
            (layer.content as ShapeElement)
                .paragraphs
                .any((paragraph) => paragraph.runs.isNotEmpty)));
    final targetSlide =
        bus.document.slides.firstWhere((slide) => slide.id != sourceSlide.id);
    final layer = sourceSlide.layers.firstWhere((layer) =>
        layer.content is ShapeElement &&
        layer.content.shapeId > 0 &&
        (layer.content as ShapeElement)
            .paragraphs
            .any((paragraph) => paragraph.runs.isNotEmpty));
    final originalShape = layer.content as ShapeElement;
    final tools = PresentationTools(bus);
    bus.selectSlide(sourceSlide.id);
    expect(tools.call('element.select', {'elementId': layer.id})['ok'], true);
    expect(tools.call('element.copySelection', {})['ok'], true);
    bus.selectSlide(targetSlide.id);
    expect(tools.call('element.pasteSelection', {})['ok'], true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator()
        .validate(saved, expectedSlides: bus.document.slides.length);
    final reopened = PptxParser().parse(saved);
    final originalCount = targetSlide.source.elements
        .whereType<ShapeElement>()
        .where((shape) => shape.shapeId > 0)
        .length;
    final targetShapes = reopened.slides[targetSlide.source.index].elements
        .whereType<ShapeElement>()
        .where((shape) => shape.shapeId > 0)
        .toList();
    expect(targetShapes.length, originalCount + 1);
    final pasted = targetShapes.last;
    expect(
        pasted.paragraphs.map((p) => p.runs.map((r) => r.text).join()).toList(),
        originalShape.paragraphs
            .map((p) => p.runs.map((r) => r.text).join())
            .toList());
    expect(pasted.paragraphs.expand((p) => p.runs).first.props.fontSizePt,
        originalShape.paragraphs.expand((p) => p.runs).first.props.fontSizePt);
    bus.dispose();
  });

  test('moves an imported image to another slide without losing its media', () {
    final pptxPath = Platform.environment['PPTX_ANIMATED_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    final sourceSlide = bus.document.slides.firstWhere((slide) => slide.layers
        .any((layer) =>
            layer.content is ImageElement && layer.content.shapeId > 0));
    final targetSlide =
        bus.document.slides.firstWhere((slide) => slide.id != sourceSlide.id);
    final image = sourceSlide.layers.firstWhere(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0);
    final tools = PresentationTools(bus);
    bus.selectSlide(sourceSlide.id);
    expect(tools.call('element.select', {'elementId': image.id})['ok'], true);
    expect(tools.call('element.cutSelection', {})['ok'], true);
    bus.selectSlide(targetSlide.id);
    expect(tools.call('element.pasteSelection', {})['ok'], true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator()
        .validate(saved, expectedSlides: bus.document.slides.length);
    final reopened = PptxParser().parse(saved);
    expect(
        reopened.slides[sourceSlide.source.index].elements
            .whereType<ImageElement>()
            .any((item) => item.shapeId == image.content.shapeId),
        isFalse);
    expect(
        reopened.slides[targetSlide.source.index].elements
            .whereType<ImageElement>()
            .any((item) =>
                item.imageBytes != null &&
                item.imageBytes!.length ==
                    (image.content as ImageElement).imageBytes!.length),
        isTrue);
    bus.dispose();
  });

  test('pastes an imported image across slides with its native media link', () {
    final pptxPath = Platform.environment['PPTX_ANIMATED_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    final sourceSlide = bus.document.slides.firstWhere((slide) => slide.layers
        .any((layer) =>
            layer.content is ImageElement && layer.content.shapeId > 0));
    final targetSlide =
        bus.document.slides.firstWhere((slide) => slide.id != sourceSlide.id);
    final image = sourceSlide.layers.firstWhere(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0);
    final tools = PresentationTools(bus);
    bus.selectSlide(sourceSlide.id);
    expect(tools.call('element.select', {'elementId': image.id})['ok'], true);
    expect(tools.call('element.copySelection', {})['ok'], true);
    bus.selectSlide(targetSlide.id);
    expect(tools.call('element.pasteSelection', {})['ok'], true);
    final pasted = bus.currentSlide!.layers.last;
    expect(pasted.nativeSourceSlideIndex, sourceSlide.source.index);
    expect(
        tools.call('image.setAlpha', {
          'slideId': targetSlide.id,
          'elementId': pasted.id,
          'alpha': 0.7,
        })['ok'],
        true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator()
        .validate(saved, expectedSlides: bus.document.slides.length);
    final reopened = PptxParser().parse(saved);
    final targetImages = reopened.slides[targetSlide.source.index].elements
        .whereType<ImageElement>()
        .toList();
    expect(
        targetImages.any((item) =>
            item.imageBytes != null &&
            item.imageBytes!.length ==
                (image.content as ImageElement).imageBytes!.length),
        isTrue);
    expect(targetImages.last.imageBytes,
        (image.content as ImageElement).imageBytes);
    expect(targetImages.last.adjustments?.alpha, closeTo(0.7, 0.001));
    bus.dispose();
  });

  test('copies a native image without flattening it in saved PPTX', () {
    final pptxPath = Platform.environment['PPTX_ANIMATED_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0));
    bus.selectSlide(slide.id);
    final image = slide.layers.firstWhere(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0);
    final tools = PresentationTools(bus);
    expect(tools.call('element.select', {'elementId': image.id})['ok'], true);
    expect(tools.call('element.copySelection', {})['ok'], true);
    expect(tools.call('element.pasteSelection', {})['ok'], true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator()
        .validate(saved, expectedSlides: bus.document.slides.length);
    final reopened = PptxParser().parse(saved);
    final copies = reopened.slides[slide.source.index].elements
        .whereType<ImageElement>()
        .where((item) =>
            item.imageBytes != null &&
            item.imageBytes!.length ==
                (image.content as ImageElement).imageBytes!.length)
        .toList();
    expect(copies.length, greaterThanOrEqualTo(2));
    expect(copies.last.shapeId, isNot(image.content.shapeId));
    expect(copies.last.imageBytes, (image.content as ImageElement).imageBytes);
    bus.dispose();
  });

  test('saves native image transparency and border without changing media', () {
    final pptxPath = Platform.environment['PPTX_ANIMATED_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(parsed));
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0));
    final layer = slide.layers.firstWhere(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0);
    final bytes = (layer.content as ImageElement).imageBytes;
    final tools = PresentationTools(bus);
    expect(
        tools.call('image.setAlpha', {
          'slideId': slide.id,
          'elementId': layer.id,
          'alpha': 0.4,
        })['ok'],
        true);
    expect(
        tools.call('image.setBorder', {
          'slideId': slide.id,
          'elementId': layer.id,
          'color': '#123ABC',
          'widthPt': 2.5,
        })['ok'],
        true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator()
        .validate(saved, expectedSlides: bus.document.slides.length);
    final reopened = PptxParser().parse(saved);
    final image = reopened.slides[slide.source.index].elements
        .whereType<ImageElement>()
        .firstWhere((item) => item.shapeId == layer.content.shapeId);
    expect(image.adjustments?.alpha, closeTo(0.4, 0.001));
    expect(image.outline?.color, const Color(0xFF123ABC));
    expect(image.outline?.widthPt, closeTo(2.5, 0.001));
    expect(image.imageBytes, bytes);
    bus.dispose();
  });

  test('keeps connector attachments to newly created shapes in PPTX', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    final slideId = bus.document.slides.first.id;
    final tools = PresentationTools(bus);
    for (final x in [80, 520]) {
      expect(
          tools.call('shape.create', {
            'slideId': slideId,
            'geometry': 'rect',
            'color': '#4472C4',
            'x': x,
            'y': 200,
            'width': 180,
            'height': 110,
          })['ok'],
          true);
    }
    final shapes = bus.document.slides.first.layers;
    final startId = shapes[shapes.length - 2].id;
    final endId = shapes.last.id;
    expect(
        tools.call('connector.create', {
          'slideId': slideId,
          'kind': 'bent',
          'color': '#123ABC',
          'widthPt': 2,
          'dash': 'solid',
          'startArrow': 'none',
          'endArrow': 'triangle',
          'x': 260,
          'y': 255,
          'width': 260,
          'height': 20,
          'startElementId': startId,
          'endElementId': endId,
          'startSiteIndex': 3,
          'endSiteIndex': 1,
        })['ok'],
        true);
    final attachedLayer = bus.document.slides.first.layers.last;
    expect(attachedLayer.x, 260);
    expect(attachedLayer.y, 255);
    expect(attachedLayer.width, 260);
    expect(
        tools.call('element.move', {
          'slideId': slideId,
          'elementId': endId,
          'x': 600,
          'y': 250,
        })['ok'],
        true);
    final following = bus.document.slides.first.layers.last;
    expect(following.x, 260);
    expect(following.y, 255);
    expect(following.width, 340);
    expect(following.height, 50);
    final draft = PresentationPackage()
        .decode(PresentationPackage().encode(bus.document));
    final draftConnector =
        draft.slides.first.layers.last.content as ShapeElement;
    expect(draftConnector.startConnection?.layerId, startId);
    expect(draftConnector.endConnection?.layerId, endId);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    final reopened = PptxParser().parse(saved);
    final created = reopened.slides.first.elements
        .whereType<ShapeElement>()
        .where((shape) => shape.shapeId > 0)
        .toList();
    final connector = created.firstWhere((shape) =>
        shape.isConnector && shape.presetGeometry == 'bentConnector3');
    expect(connector.startConnection?.shapeId,
        created[created.length - 3].shapeId);
    expect(
        connector.endConnection?.shapeId, created[created.length - 2].shapeId);
    expect(connector.startConnection?.siteIndex, 3);
    expect(connector.endConnection?.siteIndex, 1);
    bus.dispose();

    final reopenedBus =
        PresentationCommandBus(PresentationDocument.fromPresentation(reopened));
    final slide = reopenedBus.document.slides.first;
    final layer = slide.layers
        .firstWhere((layer) => layer.content.shapeId == connector.shapeId);
    final startLayerId = slide.layers
        .firstWhere((candidate) =>
            candidate.content.shapeId == connector.startConnection!.shapeId)
        .id;
    final endLayerId = slide.layers
        .firstWhere((candidate) =>
            candidate.content.shapeId == connector.endConnection!.shapeId)
        .id;
    expect(
        PresentationTools(reopenedBus).call('element.move', {
          'slideId': slide.id,
          'elementId': startLayerId,
          'x': 100,
          'y': 220,
        })['ok'],
        true);
    final movedConnector = reopenedBus.document.slides.first.layers
        .firstWhere((candidate) => candidate.id == layer.id);
    expect(movedConnector.x, 280);
    expect(movedConnector.y, 275);
    expect(movedConnector.width, 320);
    expect(movedConnector.height, 30);
    expect(
        PresentationTools(reopenedBus).call('connector.attach', {
          'slideId': slide.id,
          'elementId': layer.id,
          'startElementId': '',
          'endElementId': endLayerId,
          'startSiteIndex': 3,
          'endSiteIndex': 1,
        })['ok'],
        true);
    final edited = PptxDocumentWriter()
        .write(original: saved, document: reopenedBus.document);
    final editedPresentation = PptxParser().parse(edited);
    final detached = editedPresentation.slides.first.elements
        .whereType<ShapeElement>()
        .firstWhere((shape) => shape.shapeId == connector.shapeId);
    expect(detached.startConnection, null);
    expect(detached.endConnection?.shapeId, connector.endConnection?.shapeId);
    expect(editedPresentation.emuToPx(detached.xEmu), closeTo(280, 1));
    expect(editedPresentation.emuToPx(detached.cxEmu), closeTo(320, 1));
    expect(
        PresentationTools(reopenedBus).call('element.delete', {
          'slideId': slide.id,
          'elementId': endLayerId,
        })['ok'],
        true);
    final remaining = reopenedBus.document.slides.first.layers
        .firstWhere((candidate) => candidate.id == layer.id)
        .content as ShapeElement;
    expect(remaining.endConnection, null);
    reopenedBus.dispose();
  });

  test('creates and edits a native curved connector across two PPTX saves', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slideId = bus.document.slides.first.id;
    final tools = PresentationTools(bus);
    expect(
        tools.call('connector.create', {
          'slideId': slideId,
          'kind': 'curved',
          'color': '#123ABC',
          'widthPt': 3,
          'dash': 'dash',
          'startArrow': 'none',
          'endArrow': 'triangle',
          'x': 120,
          'y': 180,
          'width': 300,
          'height': 150,
        })['ok'],
        true);
    final first = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    PptxOutputValidator()
        .validate(first, expectedSlides: bus.document.slides.length);
    final reopened = PptxParser().parse(first);
    final connector = reopened.slides.first.elements
        .whereType<ShapeElement>()
        .firstWhere((shape) =>
            shape.isConnector && shape.presetGeometry == 'curvedConnector3');
    expect(connector.outline?.dash, 'dash');
    expect(connector.outline?.tailEnd?.type, 'triangle');
    expect(connector.outline?.color, const Color(0xFF123ABC));
    bus.dispose();

    final secondBus = PresentationCommandBus(
      PresentationDocument.fromPresentation(reopened),
    );
    final secondSlide = secondBus.document.slides.first;
    final layer = secondSlide.layers
        .firstWhere((layer) => layer.content.shapeId == connector.shapeId);
    expect(
        PresentationTools(secondBus).call('shape.setOutline', {
          'slideId': secondSlide.id,
          'elementId': layer.id,
          'color': '#123ABC',
          'widthPt': 4,
          'dash': 'dot',
          'startArrow': 'diamond',
          'endArrow': 'oval',
        })['ok'],
        true);
    final second = PptxDocumentWriter().write(
      original: first,
      document: secondBus.document,
    );
    final edited = PptxParser()
        .parse(second)
        .slides
        .first
        .elements
        .whereType<ShapeElement>()
        .firstWhere((shape) => shape.shapeId == connector.shapeId);
    expect(edited.isConnector, true);
    expect(edited.outline?.widthPt, 4);
    expect(edited.outline?.dash, 'dot');
    expect(edited.outline?.headEnd?.type, 'diamond');
    expect(edited.outline?.tailEnd?.type, 'oval');
    secondBus.dispose();
  });

  test('replaces native PPTX image media while preserving its shape', () {
    final pptxPath = Platform.environment['PPTX_ANIMATED_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0));
    final layer = slide.layers.firstWhere(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0);
    final replacement = Uint8List.fromList(
      img.encodePng(img.Image(width: 4, height: 3)),
    );
    final tools = PresentationTools(bus);
    expect(
      tools.call('image.replace', {
        'slideId': slide.id,
        'elementId': layer.id,
        'base64': base64Encode(replacement),
        'mimeType': 'image/png',
      })['ok'],
      true,
    );
    expect(
      tools.call('image.replace', {
        'slideId': slide.id,
        'elementId': layer.id,
        'base64': base64Encode(replacement),
        'mimeType': 'image/jpeg',
      })['ok'],
      false,
    );
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    PptxOutputValidator()
        .validate(saved, expectedSlides: bus.document.slides.length);
    final reopened = PptxParser().parse(saved);
    final image = reopened.slides[slide.source.index].elements
        .whereType<ImageElement>()
        .firstWhere((item) => item.shapeId == layer.content.shapeId);
    expect(image.imageBytes, replacement);
    expect(image.mimeType, 'image/png');
    expect(image.crop, (layer.content as ImageElement).crop);
    bus.dispose();
  });

  test('crops a native PPTX image without changing its media bytes', () {
    final pptxPath = Platform.environment['PPTX_ANIMATED_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0));
    final layer = slide.layers.firstWhere(
        (layer) => layer.content is ImageElement && layer.content.shapeId > 0);
    final originalBytes = (layer.content as ImageElement).imageBytes;
    final tools = PresentationTools(bus);
    final input = <String, Object?>{
      'slideId': slide.id,
      'elementId': layer.id,
      'left': 0.1,
      'top': 0.2,
      'right': 0.05,
      'bottom': 0.15,
    };
    expect(tools.call('image.setCrop', input)['ok'], true);
    expect(
      bus.document.slides[slide.source.index].layers
          .firstWhere((item) => item.id == layer.id)
          .describe()['imageCrop'],
      {'left': 0.1, 'top': 0.2, 'right': 0.05, 'bottom': 0.15},
    );
    expect(
      tools.call('image.setCrop', {
        ...input,
        'right': 0.95,
      })['ok'],
      false,
    );
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    final image = reopened.slides[slide.source.index].elements
        .whereType<ImageElement>()
        .firstWhere((item) => item.shapeId == layer.content.shapeId);
    expect(image.crop!.left, 0.1);
    expect(image.crop!.top, 0.2);
    expect(image.crop!.right, 0.05);
    expect(image.crop!.bottom, 0.15);
    expect(image.imageBytes, originalBytes);
    bus.dispose();
  });

  test('agent imports, edits and exports a valid native PPTX', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(PptxParser().parse(original)),
    );
    final tools = PresentationTools(bus);
    expect(tools.call('export.pptx', {})['code'], 'missing_pptx_source');
    expect(tools.call('import.pptx', {'base64': base64Encode(original)})['ok'],
        true);
    final slideId = bus.document.slides.first.id;
    expect(
        tools.call('slide.setHidden', {
          'slideId': slideId,
          'hidden': true,
        })['ok'],
        true);
    final result = tools.call('export.pptx', {});
    expect(result['ok'], true);
    final reopened =
        PptxParser().parse(base64Decode(result['base64'] as String));
    expect(reopened.slides.first.hidden, true);
    bus.dispose();
  });

  test('hides and restores a native layer through two PPTX saves', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) => layer.content is ShapeElement && layer.content.shapeId > 0));
    final layer = slide.layers.firstWhere(
        (layer) => layer.content is ShapeElement && layer.content.shapeId > 0);
    bus.execute(PresentationCommand('element.setVisible', {
      'slideId': slide.id,
      'elementId': layer.id,
      'visible': false,
    }));
    final hiddenPptx = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final hiddenDocument =
        PresentationDocument.fromPresentation(PptxParser().parse(hiddenPptx));
    final hiddenLayer = hiddenDocument.slides[slide.source.index].layers
        .firstWhere((item) => item.content.shapeId == layer.content.shapeId);
    expect(hiddenLayer.visible, false);
    final reopenedBus = PresentationCommandBus(hiddenDocument);
    reopenedBus.execute(PresentationCommand('element.setVisible', {
      'slideId': hiddenDocument.slides[slide.source.index].id,
      'elementId': hiddenLayer.id,
      'visible': true,
    }));
    final visiblePptx = PptxDocumentWriter().write(
      original: hiddenPptx,
      document: reopenedBus.document,
    );
    final visibleDocument =
        PresentationDocument.fromPresentation(PptxParser().parse(visiblePptx));
    final visibleLayer = visibleDocument.slides[slide.source.index].layers
        .firstWhere((item) => item.content.shapeId == layer.content.shapeId);
    expect(visibleLayer.visible, true);
    reopenedBus.dispose();
    bus.dispose();
  });

  test('creates an editable preset arrow and reopens its native geometry', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slide = bus.document.slides.first;
    final priorCount = parsed.slides.first.elements
        .whereType<ShapeElement>()
        .where((shape) => shape.presetGeometry == 'rightArrow')
        .length;
    bus.execute(PresentationCommand('shape.create', {
      'slideId': slide.id,
      'geometry': 'rightArrow',
      'color': '#123ABC',
      'x': 100,
      'y': 120,
      'width': 300,
      'height': 100,
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    final arrows = reopened.slides.first.elements
        .whereType<ShapeElement>()
        .where((shape) => shape.presetGeometry == 'rightArrow')
        .toList();
    expect(arrows, hasLength(priorCount + 1));
    expect(arrows.last.fill, isA<SolidFill>());
    expect((arrows.last.fill as SolidFill).color, const Color(0xFF123ABC));
    bus.dispose();
  });

  test('changes a native shape outline and reopens its color and width', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) => layer.content is ShapeElement && layer.content.shapeId > 0));
    final layer = slide.layers.firstWhere(
        (layer) => layer.content is ShapeElement && layer.content.shapeId > 0);
    bus.execute(PresentationCommand('shape.setOutline', {
      'slideId': slide.id,
      'elementId': layer.id,
      'color': '#123ABC',
      'widthPt': 2.5,
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    final shape = reopened.slides[slide.source.index].elements
        .whereType<ShapeElement>()
        .firstWhere((item) => item.shapeId == layer.content.shapeId);
    expect(shape.outline?.color, const Color(0xFF123ABC));
    expect(shape.outline?.widthPt, closeTo(2.5, 0.01));
    bus.dispose();
  });

  test('edits one native text run and reopens it', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) =>
            layer.content is ShapeElement &&
            layer.content.shapeId > 0 &&
            (layer.content as ShapeElement).paragraphs.any((paragraph) =>
                paragraph.runs.any((run) => run.text.isNotEmpty))));
    final layer = slide.layers.firstWhere((layer) =>
        layer.content is ShapeElement &&
        layer.content.shapeId > 0 &&
        (layer.content as ShapeElement).paragraphs.any(
            (paragraph) => paragraph.runs.any((run) => run.text.isNotEmpty)));
    final shape = layer.content as ShapeElement;
    final paragraphIndex = shape.paragraphs.indexWhere(
        (paragraph) => paragraph.runs.any((run) => run.text.isNotEmpty));
    final runIndex = shape.paragraphs[paragraphIndex].runs
        .indexWhere((run) => run.text.isNotEmpty);
    const replacement = 'Trecho editado pelo SlideFlow';
    bus.execute(PresentationCommand('text.updateRun', {
      'slideId': slide.id,
      'elementId': layer.id,
      'paragraphIndex': paragraphIndex,
      'runIndex': runIndex,
      'text': replacement,
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    final reopenedShape = reopened.slides[slide.source.index].elements
        .whereType<ShapeElement>()
        .firstWhere((item) => item.shapeId == shape.shapeId);
    expect(reopenedShape.paragraphs[paragraphIndex].runs[runIndex].text,
        replacement);
    bus.dispose();
  });

  test('changes text style and reopens it as native rich text', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) =>
            layer.content is ShapeElement &&
            layer.content.shapeId > 0 &&
            (layer.content as ShapeElement).paragraphs.any((paragraph) =>
                paragraph.runs.any((run) => run.text.isNotEmpty))));
    final layer = slide.layers.firstWhere((layer) =>
        layer.content is ShapeElement &&
        layer.content.shapeId > 0 &&
        (layer.content as ShapeElement).paragraphs.any(
            (paragraph) => paragraph.runs.any((run) => run.text.isNotEmpty)));
    bus.execute(PresentationCommand('text.changeStyle', {
      'slideId': slide.id,
      'elementId': layer.id,
      'fontSize': 27,
      'color': '#123ABC',
      'bold': true,
      'italic': true,
      'underline': true,
      'strikethrough': true,
      'fontFamily': 'Aptos',
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    final shape = reopened.slides[slide.source.index].elements
        .whereType<ShapeElement>()
        .firstWhere((shape) => shape.shapeId == layer.content.shapeId);
    final run = shape.paragraphs
        .expand((paragraph) => paragraph.runs)
        .firstWhere((run) => run.text.isNotEmpty);
    expect(run.props.fontSizePt, 27);
    expect(run.props.color, const Color(0xFF123ABC));
    expect(run.props.bold, true);
    expect(run.props.italic, true);
    expect(run.props.underline, true);
    expect(run.props.strikethrough, true);
    expect(run.props.fontFamily, 'Aptos');
    bus.dispose();
  });

  test('recolors a native shape and keeps it editable after reopening', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) => layer.content is ShapeElement && layer.content.shapeId > 0));
    final layer = slide.layers.firstWhere(
        (layer) => layer.content is ShapeElement && layer.content.shapeId > 0);
    bus.execute(PresentationCommand('shape.setFill', {
      'slideId': slide.id,
      'elementId': layer.id,
      'color': '#123ABC',
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    final shape = reopened.slides[slide.source.index].elements
        .whereType<ShapeElement>()
        .firstWhere((shape) => shape.shapeId == layer.content.shapeId);
    expect(shape.fill, isA<SolidFill>());
    expect((shape.fill as SolidFill).color, const Color(0xFF123ABC));
    bus.dispose();
  });

  test('hides a slide in native PPTX and reopens it', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slide = bus.document.slides.first;
    bus.execute(PresentationCommand('slide.setHidden', {
      'slideId': slide.id,
      'hidden': true,
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    expect(reopened.slides[slide.source.index].hidden, true);
    bus.dispose();
  });

  test('changes the slide background and reopens its native color', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slide = bus.document.slides.first;
    bus.execute(PresentationCommand('slide.setBackground', {
      'slideId': slide.id,
      'color': '#123ABC',
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    final fill = reopened.slides[slide.source.index].background?.fill;
    expect(fill, isA<SolidFill>());
    expect((fill as SolidFill).color, const Color(0xFF123ABC));
    bus.dispose();
  });

  test('changes a native transition and reopens its timing', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slide = bus.document.slides.first;
    bus.execute(PresentationCommand('slide.setTransition', {
      'slideId': slide.id,
      'type': 'fade',
      'durationMs': 850,
      'advanceOnClick': false,
      'advanceAfterMs': 4000,
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    final transition = reopened.slides[slide.source.index];
    expect(transition.transitionType, 'fade');
    expect(transition.transitionMs, 850);
    expect(transition.advanceOnClick, false);
    expect(transition.advanceAfterMs, 4000);
    bus.dispose();
  });

  test('edits native PPTX text and finds it after reopening', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) return;
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsed),
    );
    final slide = bus.document.slides.firstWhere((slide) => slide.layers.any(
        (layer) =>
            layer.content is ShapeElement &&
            layer.content.shapeId > 0 &&
            layer.text.isNotEmpty));
    final layer = slide.layers.firstWhere((layer) =>
        layer.content is ShapeElement &&
        layer.content.shapeId > 0 &&
        layer.text.isNotEmpty);
    const replacement = 'Texto editado no LasecSlideFlow';
    bus.execute(PresentationCommand('text.update', {
      'slideId': slide.id,
      'elementId': layer.id,
      'text': replacement,
    }));
    final saved = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PptxParser().parse(saved);
    expect(
      reopened.slides[slide.source.index].elements
          .whereType<ShapeElement>()
          .any((shape) =>
              shape.shapeId == layer.content.shapeId &&
              shape.paragraphs.any((paragraph) =>
                  paragraph.runs.any((run) => run.text.contains(replacement)))),
      true,
    );
    bus.dispose();
  });

  test('adds a native slide to a real PPTX and imports it again', () {
    final pptxPath = Platform.environment['PPTX_PATH'];
    if (pptxPath == null || !File(pptxPath).existsSync()) {
      return;
    }
    final original = Uint8List.fromList(File(pptxPath).readAsBytesSync());
    final parsed = PptxParser().parse(original);
    final document = PresentationDocument.fromPresentation(parsed);
    const text = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 1,
      cyEmu: 1,
      zOrder: 0,
      paragraphs: [
        TextParagraph(
          runs: [
            TextRun(text: 'SlideFlow round-trip', props: RunProperties.empty)
          ],
          props: ParagraphProperties(),
        ),
      ],
      bodyProps: TextBodyProperties(),
    );
    final withSlide = document.withSlides([
      ...document.slides,
      document.slides.first.copyWith(id: 'roundtrip-duplicated-slide'),
      PresentationSlide(
        id: 'roundtrip-created-slide',
        source: const SlideData(index: -1, elements: []),
        layers: const [
          PresentationLayer(
            id: 'roundtrip-text',
            content: text,
            x: 100,
            y: 100,
            width: 400,
            height: 100,
          ),
        ],
      ),
    ]);

    final saved = PptxDocumentWriter().write(
      original: original,
      document: withSlide,
    );
    PptxOutputValidator()
        .validate(saved, expectedSlides: withSlide.slides.length);
    final reopened = PptxParser().parse(saved);
    expect(reopened.slides.length, parsed.slides.length + 2);
    expect(reopened.slides[parsed.slides.length].elements.length,
        parsed.slides.first.elements.length);
    expect(
      reopened.slides.last.elements.whereType<ShapeElement>().any((shape) =>
          shape.paragraphs.any((paragraph) => paragraph.runs
              .any((run) => run.text.contains('SlideFlow round-trip')))),
      true,
    );
  });
}
