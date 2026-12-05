import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/quiz_paste_dialog.dart';
import 'package:lasec_slide_flow/core/utils/quiz_slide_document.dart';

// Question data as copied from a Moodle page (extra fields included).
const _moodleJson = r'''
{
  "v": 3,
  "slot": 1,
  "page": 0,
  "type": "multichoice",
  "html": "<p>Na década de 1950, a automação industrial passou a exigir medições de precisão para variáveis como temperatura e pressão. Sensores dessas grandezas geram sinais elétricos que precisam ser condicionados para serem processados. Qual a principal função de um amplificador operacional no condicionamento de sinais?</p>",
  "input": "q_slide:1_answer",
  "seq": "seq-1",
  "answer_html": "<p>Elevar o nível de sinal para que seja processado por sistemas digitais.</p>",
  "choices": [
    {"v": "a", "h": "<p>Eliminar ruídos de alta frequência em sensores industriais.</p>", "ok": false},
    {"v": "b", "h": "<p>Reduzir a amplitude do sinal para evitar saturação.</p>", "ok": false},
    {"v": "c", "h": "<p>Elevar o nível de sinal para que seja processado por sistemas digitais.</p>", "ok": true},
    {"v": "d", "h": "<p>Armazenar energia do sensor para medições posteriores.</p>", "ok": false},
    {"v": "e", "h": "<p>Garantir que o sensor opere com alta impedância de entrada.</p>", "ok": false}
  ]
}
''';

void main() {
  test('pasted Moodle question JSON becomes one multichoice question', () {
    final questions =
        QuizSlideDocument.importXml(QuizSlideDocument.pastedToXml(_moodleJson));
    expect(questions, hasLength(1));
    final q = questions.single;
    expect(q.type, 'multichoice');
    expect(q.question, contains('amplificador operacional'));
    expect(q.question, isNot(contains('<p>')));
    expect(q.choices, hasLength(5));
    expect(q.choices[2], startsWith('Elevar o nível de sinal'));
    expect(q.correctIndex, 2);
    expect(q.points, 1);
  });

  test('the template in the paste dialog imports', () {
    final q = QuizSlideDocument.importXml(
            QuizSlideDocument.pastedToXml(QuizSlideDocument.pasteTemplate))
        .single;
    expect(q.choices, hasLength(4));
    expect(q.correctIndex, 1);
  });

  test('a list of JSON questions and a bare Moodle <question> both import', () {
    final list = QuizSlideDocument.importXml(QuizSlideDocument.pastedToXml(
        '[$_moodleJson, ${QuizSlideDocument.pasteTemplate}]'));
    expect(list, hasLength(2));
    final xml = QuizSlideDocument.toXml(list.first);
    final single = QuizSlideDocument.importXml(QuizSlideDocument.pastedToXml(
        RegExp(r'<question[\s\S]*</question>').firstMatch(xml)![0]!));
    expect(single.single.correctIndex, 2);
  });

  test('clear errors for text that is not a question', () {
    for (final (text, message) in [
      ('', 'Cole o texto'),
      ('qualquer coisa', 'XML Moodle'),
      ('{"html": "<p>x</p>", "choices": [{"h": "a"}, {"h": "b"}]}', 'correta'),
      ('{"type": "essay", "html": "x"}', 'essay'),
      ('{"html": "x", ', 'JSON inválido'),
      ('<html></html>', 'raiz <quiz>'),
    ]) {
      expect(
          () => QuizSlideDocument.pastedToXml(text),
          throwsA(isA<FormatException>()
              .having((e) => e.message, 'message', contains(message))),
          reason: text);
    }
  });

  testWidgets('the paste dialog creates the question from the pasted JSON',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? result;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () async =>
                    result = await showPasteQuestionDialog(context),
                child: const Text('abrir')))));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    final create = find.widgetWithText(FilledButton, 'Criar questão');
    expect(tester.widget<FilledButton>(create).onPressed, isNull,
        reason: 'nothing to create before pasting');
    await tester.enterText(find.byType(TextField), '{"html": ');
    await tester.pump();
    expect(find.textContaining('JSON inválido'), findsOneWidget);
    await tester.enterText(find.byType(TextField), _moodleJson);
    await tester.pump();
    expect(find.textContaining('1 questão: Na década de 1950'), findsOneWidget);
    await tester.tap(create);
    await tester.pumpAndSettle();
    final q = QuizSlideDocument.importXml(result!).single;
    expect(q.correctIndex, 2);
  });
}
