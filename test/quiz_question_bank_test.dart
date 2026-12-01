import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_definition.dart';
import 'package:lasec_slide_flow/core/utils/quiz_slide_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/quiz_question_bank.dart';

const source = '''<quiz>
  <question type="essay"><name><text>Primeira</text></name><defaultgrade>1</defaultgrade>
    <questiontext><text>Explique a primeira.</text></questiontext></question>
  <question type="shortanswer"><name><text>Segunda</text></name><defaultgrade>2</defaultgrade>
    <questiontext><text>Responda a segunda.</text><file name="imagem.png" path="/" encoding="base64">iVBORw0KGgo=</file></questiontext>
    <answer fraction="100"><text>Resposta</text><feedback><text>Detalhe importante</text></feedback></answer></question>
</quiz>''';

void main() {
  testWidgets(
      'editing one question keeps the other questions and embedded files',
      (tester) async {
    PptxQuizDefinition? saved;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () async {
                      saved = await editQuizQuestionBank(
                          context,
                          const PptxQuizDefinition(
                              question: 'Banco', moodleXml: source));
                    },
                    child: const Text('Abrir'))))));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Primeira'), findsOneWidget);
    expect(find.text('Segunda'), findsOneWidget);
    await tester.tap(find.byTooltip('Editar questão').first);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byWidgetPredicate(
            (w) => w is TextField && w.decoration?.labelText == 'Enunciado'),
        'Enunciado atualizado.');
    await tester.tap(find.text('Salvar questão'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar Quiz'));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    final questions = QuizSlideDocument.questions(saved!);
    expect(questions, hasLength(2));
    expect(questions.first.text, contains('atualizado'));
    final originalSecond =
        XmlDocument.parse(source).rootElement.findElements('question').last;
    final savedSecond = XmlDocument.parse(saved!.moodleXml)
        .rootElement
        .findElements('question')
        .last;
    expect(savedSecond.toXmlString(), originalSecond.toXmlString());
    expect(saved!.question, 'Banco');
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelling bank changes keeps the original questionnaire intact',
      (tester) async {
    PptxQuizDefinition? saved;
    const definition = PptxQuizDefinition(question: 'Banco', moodleXml: source);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () async {
                      saved = await editQuizQuestionBank(context, definition);
                    },
                    child: const Text('Abrir'))))));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remover questão').last);
    await tester.pumpAndSettle();
    expect(find.text('Segunda'), findsNothing);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(saved, isNull);
    expect(definition.moodleXml, source);
  });
}
