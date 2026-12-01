import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';

PresentationCommandBus _bus() => PresentationCommandBus(
    PresentationDocument.fromPresentation(PresentationData(
        slides: const [SlideData(index: 0, elements: [])],
        slideWidthEmu: 12192000,
        slideHeightEmu: 6858000,
        theme: OOXMLTheme.defaultTheme)));

void main() {
  test('agent sees host flows only when the host provides execution', () {
    final bus = _bus();
    addTearDown(bus.dispose);
    final names = PresentationTools(bus).schemas.map((s) => s['name']);
    expect(names, isNot(contains('presentation.saveFile')));
    expect(names, isNot(contains('quiz.connectMoodle')));
    final host = PresentationTools(bus,
        onRuntimeCommand: (name, input) async => {'ok': true});
    expect(
        host.schemas.map((s) => s['name']),
        containsAll([
          'presentation.openFile',
          'presentation.saveFile',
          'presentation.startShow',
          'presentation.chooseAudienceDisplay',
          'quiz.connectMoodle',
          'quiz.importXmlFile',
          'quiz.editQuestion',
        ]));
  });

  test(
      'cancelled save remains cancelled and invalid arguments never reach host',
      () async {
    final bus = _bus();
    addTearDown(bus.dispose);
    var calls = 0;
    final tools = PresentationTools(bus, onRuntimeCommand: (name, input) async {
      calls++;
      return {'ok': false, 'cancelled': true};
    });
    expect(await tools.invoke('presentation.saveFile', {}),
        {'ok': false, 'cancelled': true});
    expect(calls, 1);
    final invalid = await tools.invoke(
        'presentation.startShow', {'fromStart': 'yes', 'presenter': true});
    expect(invalid['ok'], false);
    expect(calls, 1);
    expect(bus.canUndo, false);
  });
}
