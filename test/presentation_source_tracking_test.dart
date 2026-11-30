import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/presentation_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/project_codec.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/project_store.dart';

class _MemoryStore implements PresentationProjectStore {
  String? saved;
  @override
  Future<String?> read() async => saved;
  @override
  Future<void> write(String project) async => saved = project;
}

void main() {
  test('project preserves the native source of an object pasted across slides',
      () {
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
        SlideData(index: 0, elements: [shape]),
        SlideData(index: 1, elements: []),
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    final tools = PresentationTools(bus);
    final originalSlide = bus.document.slides.first;
    final otherSlide = bus.document.slides.last;
    bus.selectSlide(originalSlide.id);
    expect(
        tools.call('element.select', {
          'elementId': originalSlide.layers.single.id,
        })['ok'],
        true);
    expect(tools.call('element.copySelection', {})['ok'], true);
    bus.selectSlide(otherSlide.id);
    expect(tools.call('element.pasteSelection', {})['ok'], true);
    final encoded = PresentationProjectCodec().encode(bus.document);
    final decoded = PresentationProjectCodec().decode(encoded);
    expect(decoded.slides.last.layers.single.nativeSourceSlideIndex, 0);
    bus.dispose();
  });

  test('opening a project clears the prior PPTX source only after success', () {
    final source = PresentationData(
      slides: const [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(source),
    );
    var sourceChanges = 0;
    final tools = PresentationTools(bus, onSourceChanged: (_) {
      sourceChanges++;
    });

    final invalid = tools.call('project.open', {'project': '{invalid'});
    expect(invalid['ok'], false);
    expect(sourceChanges, 0);

    final exported = tools.call('project.export', {});
    final opened = tools.call('project.open', {
      'project': exported['project'],
    });
    expect(opened['ok'], true);
    expect(sourceChanges, 1);
    bus.dispose();
  });

  test('autosave keeps prior and newly opened documents in separate stores',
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
    final previous = _MemoryStore();
    final next = _MemoryStore();
    final autosave = PresentationAutosave(bus, previous);
    expect(autosave.dirty, true);
    final originalProject =
        PresentationTools(bus).call('project.export', {})['project'];
    final tools = PresentationTools(
      bus,
      onBeforeSourceChanged: () => autosave.flush(),
      onSourceChanged: (_) => autosave.switchStore(next),
    );

    expect(tools.call('presentation.createSlide', {})['ok'], true);
    expect(autosave.dirty, true);
    expect(
        tools.call('project.open', {'project': originalProject})['ok'], true);
    await autosave.flush();
    expect(autosave.dirty, false);

    final codec = PresentationPackage();
    expect(codec.decode(base64Decode(previous.saved!)).slides.length, 2);
    expect(codec.decode(base64Decode(next.saved!)).slides.length, 1);
    autosave.dispose();
    bus.dispose();
  });
}
