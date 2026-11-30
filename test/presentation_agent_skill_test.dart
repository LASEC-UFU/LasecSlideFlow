import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart' show Color;
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_agent.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';

class _RecordingProvider implements PresentationAIProvider {
  List<Map<String, dynamic>>? messages;
  List<Map<String, Object?>>? tools;

  @override
  Future<Map<String, dynamic>> complete(
    List<Map<String, dynamic>> messages,
    List<Map<String, Object?>> tools,
  ) async {
    this.messages = messages;
    this.tools = tools;
    return {'role': 'assistant', 'content': 'Pronto.'};
  }

  @override
  void cancel() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('agent selects and moves multiple objects with one undo', () {
    const shape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 10,
      cyEmu: 10,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [],
      bodyProps: TextBodyProperties(),
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [shape, shape])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(source),
    );
    final tools = PresentationTools(bus);
    final layers = bus.currentSlide!.layers;
    final ids = layers.map((layer) => layer.id).toList();
    final originalX = layers.map((layer) => layer.x).toList();
    expect(
        tools.schemas.singleWhere(
            (schema) => schema['name'] == 'element.selectMany')['parameters'],
        containsPair('type', 'object'));
    expect(tools.call('element.selectMany', {'elementIds': ids})['ok'], true);
    expect(bus.selection, ids.toSet());
    expect(
        tools.call('element.moveSelection', {'dx': 15, 'dy': 20})['ok'], true);
    expect(bus.currentSlide!.layers.map((layer) => layer.x).toList(),
        [for (final x in originalX) x + 15]);
    bus.undo();
    expect(
        bus.currentSlide!.layers.map((layer) => layer.x).toList(), originalX);
    expect(bus.selection, ids.toSet());
    expect(
        tools.call('element.setLocked', {
          'slideId': bus.currentSlideId!,
          'elementId': ids.first,
          'locked': true,
        })['ok'],
        true);
    expect(
        tools.call('element.moveSelection', {'dx': 10, 'dy': 0})['ok'], true);
    expect(bus.currentSlide!.layers.first.x, originalX.first);
    expect(bus.currentSlide!.layers.last.x, originalX.last + 10);
    expect(
        tools.call('element.selectMany', {
          'elementIds': ['absent']
        })['ok'],
        false);
    bus.dispose();
  });

  test('agent copies, cuts and pastes native layers in one history step', () {
    const shape = ShapeElement(
      xEmu: 100,
      yEmu: 100,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [],
      bodyProps: TextBodyProperties(),
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [shape, shape])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(source),
    );
    final tools = PresentationTools(bus);
    final ids = bus.currentSlide!.layers.map((layer) => layer.id).toList();
    expect(tools.call('element.selectMany', {'elementIds': ids})['ok'], true);
    expect(tools.call('element.copySelection', {})['ok'], true);
    expect(tools.call('element.pasteSelection', {})['ok'], true);
    expect(bus.currentSlide!.layers.length, 4);
    expect(bus.selection.length, 2);
    expect(bus.currentSlide!.layers.last.x, 120);
    bus.undo();
    expect(bus.currentSlide!.layers.length, 2);
    expect(tools.call('element.selectMany', {'elementIds': ids})['ok'], true);
    expect(tools.call('element.cutSelection', {})['ok'], true);
    expect(bus.currentSlide!.layers, isEmpty);
    bus.undo();
    expect(bus.currentSlide!.layers.length, 2);
    bus.redo();
    expect(bus.currentSlide!.layers, isEmpty);
    expect(tools.call('element.pasteSelection', {})['ok'], true);
    expect(bus.currentSlide!.layers.length, 2);
    bus.dispose();
  });

  test('pasting a connected group remaps connector targets to copied shapes',
      () {
    final source = PresentationData(
      slides: const [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    final tools = PresentationTools(bus);
    final slideId = bus.currentSlideId!;
    for (final x in [10, 300]) {
      expect(
          tools.call('shape.create', {
            'slideId': slideId,
            'geometry': 'rect',
            'color': '#123ABC',
            'x': x,
            'y': 10,
            'width': 100,
            'height': 100,
          })['ok'],
          true);
    }
    final originalIds =
        bus.currentSlide!.layers.map((layer) => layer.id).toList();
    expect(
        tools.call('connector.create', {
          'slideId': slideId,
          'kind': 'straight',
          'color': '#123ABC',
          'widthPt': 2,
          'dash': 'solid',
          'startArrow': 'none',
          'endArrow': 'triangle',
          'x': 110,
          'y': 60,
          'width': 190,
          'height': 1,
          'startElementId': originalIds.first,
          'endElementId': originalIds.last,
          'startSiteIndex': 3,
          'endSiteIndex': 1,
        })['ok'],
        true);
    expect(
        tools.call('element.selectMany', {
          'elementIds':
              bus.currentSlide!.layers.map((layer) => layer.id).toList(),
        })['ok'],
        true);
    expect(tools.call('element.copySelection', {})['ok'], true);
    expect(tools.call('element.pasteSelection', {})['ok'], true);
    final pasted = bus.currentSlide!.layers.skip(3).toList();
    final connector = pasted.last.content as ShapeElement;
    expect(connector.startConnection?.layerId, pasted.first.id);
    expect(connector.endConnection?.layerId, pasted[1].id);
    bus.dispose();
  });

  test('agent lists the native preset catalog and rejects unknown shapes', () {
    final source = PresentationData(
      slides: const [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(source),
    );
    final tools = PresentationTools(bus);
    final names = tools.call('shape.listPresets', {})['presets'] as List;
    expect(names, containsAll(['rightArrow', 'star5', 'flowChartProcess']));
    final input = <String, Object?>{
      'slideId': bus.currentSlideId!,
      'geometry': 'star5',
      'color': '#123ABC',
      'x': 10,
      'y': 10,
      'width': 120,
      'height': 120,
    };
    expect(tools.call('shape.create', input)['ok'], true);
    expect(
        (bus.currentSlide!.layers.single.content as ShapeElement)
            .presetGeometry,
        'star5');
    expect(
        tools.call('shape.create', {...input, 'geometry': 'inventada'})['ok'],
        false);
    expect(
        tools.call('shape.create', {...input, 'geometry': 'line'})['ok'], true);
    final line = bus.currentSlide!.layers.last.content as ShapeElement;
    expect(line.isConnector, true);
    expect(line.fill, isA<NoFill>());
    bus.dispose();
  });

  test('agent updates one rich text run without changing its neighbors', () {
    const shape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [
        TextParagraph(
          runs: [
            TextRun(text: 'Um', props: RunProperties(bold: true)),
            TextRun(text: 'Dois', props: RunProperties(italic: true)),
          ],
          props: ParagraphProperties(),
        ),
      ],
      bodyProps: TextBodyProperties(),
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [shape])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(source),
    );
    final tools = PresentationTools(bus);
    final slide = bus.document.slides.single;
    final layer = slide.layers.single;
    final description = layer.describe();
    final paragraphs = description['paragraphs'] as List;
    expect((paragraphs.single as Map)['index'], 0);
    expect(
        ((paragraphs.single as Map)['runs'] as List)
            .map((run) => (run as Map)['index']),
        [0, 1]);
    expect(
        tools.call('text.updateRun', {
          'slideId': slide.id,
          'elementId': layer.id,
          'paragraphIndex': 0,
          'runIndex': 1,
          'text': 'Três',
        })['ok'],
        true);
    final runs = (bus.currentSlide!.layers.single.content as ShapeElement)
        .paragraphs
        .single
        .runs;
    expect(runs.map((run) => run.text), ['Um', 'Três']);
    expect(runs.first.props.bold, true);
    expect(runs.last.props.italic, true);
    final schema = tools.schemas
        .singleWhere((schema) => schema['name'] == 'text.changeStyle');
    final parameters = schema['parameters'] as Map;
    expect(parameters['required'], ['slideId', 'elementId']);
    expect((parameters['properties'] as Map).containsKey('underline'), true);
    expect(
        tools.call('text.changeStyle', {
          'slideId': slide.id,
          'elementId': layer.id,
          'underline': true,
          'fontFamily': 'Aptos',
        })['ok'],
        true);
    final styled = (bus.currentSlide!.layers.single.content as ShapeElement)
        .paragraphs
        .single
        .runs;
    expect(
        styled.every(
            (run) => run.props.underline && run.props.fontFamily == 'Aptos'),
        true);
    expect(styled.first.props.bold, true);
    expect(styled.last.props.italic, true);
    bus.dispose();
  });

  test('agent inspection reports editable slide and shape properties', () {
    const shape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      presetGeometry: 'rect',
      paragraphs: [],
      bodyProps: TextBodyProperties(),
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [shape])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(source),
    );
    final tools = PresentationTools(bus);
    final slide = bus.document.slides.single;
    final layer = slide.layers.single;
    expect(
        tools.call('slide.setHidden', {
          'slideId': slide.id,
          'hidden': true,
        })['ok'],
        true);
    expect(
        tools.call('slide.setBackground', {
          'slideId': slide.id,
          'color': '#123ABC',
        })['ok'],
        true);
    expect(
        tools.call('shape.setFill', {
          'slideId': slide.id,
          'elementId': layer.id,
          'color': '#ABC123',
        })['ok'],
        true);
    final description = tools.call('presentation.getCurrentSlide', {})['slide']
        as Map<String, Object?>;
    expect(description['hidden'], true);
    expect(description['backgroundColor'], '#123ABC');
    final layers = description['layers'] as List;
    expect((layers.single as Map)['fillColor'], '#ABC123');
    expect((bus.currentSlide!.source.background!.fill as SolidFill).color,
        const Color(0xFF123ABC));
    bus.dispose();
  });

  test('visual request loads layered skill and advertises quiz marker',
      () async {
    final source = PresentationData(
      slides: const [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(source),
    );
    final provider = _RecordingProvider();
    final agent = PresentationAgent(PresentationTools(bus), provider);

    await agent.send('Crie uma imagem em camadas para este slide.');

    expect(provider.messages, isNotNull,
        reason: agent.messages.map((message) => message.text).join('\n'));
    final instructions = provider.messages!.first['content'] as String;
    expect(instructions, contains('Layered Image Generation'));
    expect(instructions, contains('lasec-slideflow'));
    expect(
      provider.tools!.any((tool) => tool['name'] == 'element.setQuizMarker'),
      isTrue,
    );
    agent.dispose();
    bus.dispose();
  });
}
