import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_definition.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/quiz_question_editor.dart';
import 'package:lasec_slide_flow/core/utils/quiz_slide_document.dart';

void main() {
  testWidgets('author can create a weighted Moodle Cloze question',
      (tester) async {
    PptxQuizDefinition? saved;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () async {
                      saved = await editQuizQuestion(
                          context, const PptxQuizDefinition());
                    },
                    child: const Text('Editar'))))));
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cloze (lacunas com respostas variadas)').last);
    await tester.pumpAndSettle();
    final prompt = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Enunciado');
    await tester.enterText(prompt,
        'Capital: {1:SHORTANSWER:=Lima}. País: {1:MULTICHOICE:=Peru~Chile}.');
    await tester.tap(find.text('Salvar questão'));
    await tester.pumpAndSettle();
    expect(saved?.type, 'multianswer');
    expect(saved!.moodleXml, contains('SHORTANSWER'));
    final question = QuizSlideDocument.questions(saved!).single;
    expect(question.answerControls, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('author can create a drag-word question using the same editor',
      (tester) async {
    PptxQuizDefinition? saved;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () async {
                      saved = await editQuizQuestion(
                          context, const PptxQuizDefinition());
                    },
                    child: const Text('Editar'))))));
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arrastar palavras no texto').last);
    await tester.pumpAndSettle();
    Finder field(String name) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == name);
    await tester.enterText(field('Enunciado'), 'A unidade de pressão é [[1]].');
    await tester.enterText(field('Resposta 1'), 'pascal');
    await tester.enterText(field('Resposta 2'), 'kelvin');
    await tester.tap(find.text('Salvar questão'));
    await tester.pumpAndSettle();
    expect(saved?.type, 'ddwtos');
    expect(saved!.moodleXml, contains('<dragbox'));
    final question = QuizSlideDocument.questions(saved!).single;
    expect(question.gapInputData?.gapCount, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('informational question saves without requiring alternatives',
      (tester) async {
    PptxQuizDefinition? saved;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () async {
                      saved = await editQuizQuestion(context,
                          const PptxQuizDefinition(type: 'description'));
                    },
                    child: const Text('Editar'))))));
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byWidgetPredicate(
            (w) => w is TextField && w.decoration?.labelText == 'Enunciado'),
        'Instruções da atividade.');
    await tester.tap(find.text('Salvar questão'));
    await tester.pumpAndSettle();
    expect(saved?.type, 'description');
    expect(
        XmlDocument.parse(saved!.moodleXml).findAllElements('answer'), isEmpty);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'editing imported question preserves attachments and answer metadata',
      (tester) async {
    const source = '''<quiz><question type="multichoice">
      <name><text>Importada</text></name><defaultgrade>2.0000000</defaultgrade><single>false</single>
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
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () async {
                      saved = await editQuizQuestion(
                          context, const PptxQuizDefinition(moodleXml: source));
                    },
                    child: const Text('Editar'))))));
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar questão'));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    final q =
        XmlDocument.parse(saved!.moodleXml).rootElement.getElement('question')!;
    expect(q.findAllElements('file').map((f) => f.getAttribute('name')),
        containsAll(['figura.png', 'feedback.png', 'alternativa.png']));
    expect(q.findElements('answer').map((a) => a.getAttribute('fraction')),
        ['75', '25', '-100']);
    expect(q.findElements('answer').first.getElement('feedback')?.innerText,
        'Feedback A');
    expect(q.getElement('penalty')?.innerText, '0.25');
    expect(q.getElement('shuffleanswers')?.innerText, '1');
    expect(saved!.points, 2);
    expect(tester.takeException(), isNull);
  });
}
