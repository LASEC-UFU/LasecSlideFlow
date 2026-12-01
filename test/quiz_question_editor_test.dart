import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_definition.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/quiz_question_editor.dart';

void main() {
  testWidgets('editing imported question preserves attachments and answer metadata', (tester) async {
    const source = '''<quiz><question type="multichoice">
      <name><text>Importada</text></name><defaultgrade>2</defaultgrade><single>false</single>
      <questiontext format="html"><text><![CDATA[Observe <img src="@@PLUGINFILE@@/figura.png" />]]></text>
        <file name="figura.png" path="/" encoding="base64">iVBORw0KGgo=</file></questiontext>
      <generalfeedback format="html"><text>Feedback geral</text>
        <file name="feedback.png" path="/" encoding="base64">iVBORw0KGgo=</file></generalfeedback>
      <answer fraction="75" format="html"><text>Resposta A</text><feedback><text>Feedback A</text></feedback>
        <file name="alternativa.png" path="/" encoding="base64">iVBORw0KGgo=</file></answer>
      <answer fraction="25"><text>Resposta B</text><feedback><text>Feedback B</text></feedback></answer>
      <answer fraction="-100"><text>Resposta C</text></answer>
      <shuffleanswers>1</shuffleanswers><penalty>0.25</penalty>
    </question></quiz>''';
    PptxQuizDefinition? saved;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) => TextButton(
      onPressed: () async { saved = await editQuizQuestion(context, const PptxQuizDefinition(moodleXml: source)); }, child: const Text('Editar'))))));
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar questão'));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    final q = XmlDocument.parse(saved!.moodleXml).rootElement.getElement('question')!;
    expect(q.findAllElements('file').map((f) => f.getAttribute('name')), containsAll(['figura.png','feedback.png','alternativa.png']));
    expect(q.findElements('answer').map((a) => a.getAttribute('fraction')), ['75','25','-100']);
    expect(q.findElements('answer').first.getElement('feedback')?.innerText, 'Feedback A');
    expect(q.getElement('penalty')?.innerText, '0.25');
    expect(q.getElement('shuffleanswers')?.innerText, '1');
    expect(saved!.points, 2);
    expect(tester.takeException(), isNull);
  });
}
