import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/moodle_xml_quiz_parser.dart';

void main() {
  test(
      'matching distractors become choices without creating empty question rows',
      () {
    final questions =
        MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(utf8.encode('''
      <quiz><question type="matching"><name><text>Associação</text></name>
        <questiontext><text>Associe as grandezas.</text></questiontext>
        <subquestion><text></text><answer><text>Distrator</text></answer></subquestion>
        <subquestion><text>Pressão</text><answer><text>Pascal</text></answer></subquestion>
        <subquestion><text>Temperatura</text><answer><text>Kelvin</text></answer></subquestion>
      </question></quiz>''')));
    final match = questions.single.matchData!;
    expect(match.subQuestions, hasLength(2));
    expect(match.options.map((o) => o.text), contains('Distrator'));
    String answerOf(String stem) {
      final sub = match.subQuestions.firstWhere((s) => s.text == stem);
      return match.options.firstWhere((o) => o.value == sub.correctValue).text;
    }

    expect(answerOf('Pressão'), 'Pascal');
    expect(answerOf('Temperatura'), 'Kelvin');
  });

  test(
      'Cloze XML exposes answer fields and weighted Moodle-style scoring rules',
      () {
    const source = '''<quiz><question type="multianswer">
      <name><text>Cloze misto</text></name>
      <questiontext format="html"><text><![CDATA[<p>
        Nome: {1:SHORTANSWER_C:=Moodle~%50%Moodle LMS}.
        Estado: {2:MULTICHOICE:=correta~errada}.
        Valor: {1:NUMERICAL:=23.8:0.1~%50%23.8:2}.
        Marque: {1:MR:%50%A~%50%B~%0%C}.
      </p>]]></text></questiontext>
    </question></quiz>''';
    final question = MoodleXmlQuizParser.parseQuestions(
      Uint8List.fromList(utf8.encode(source)),
    ).single;

    expect(question.isCloze, isTrue);
    // Like Moodle, the fields are inside the sentence, with no labels.
    expect(question.htmlText, isNot(contains('Lacuna')));
    expect(question.htmlText, contains('<select name='));
    expect(question.htmlText, contains('cloze-multi'));
    expect(question.answerControls.where((c) => c.isSelect), hasLength(1));
    expect(question.answerControls.where((c) => c.isText), hasLength(2));
    expect(
        question.answerControls.where((c) => c.isMultipleChoice), hasLength(3));
    expect(question.grading['clozeParts'], hasLength(4));
    expect(question.answerControls.map((c) => c.name).toSet().length,
        question.answerControls.length);
    expect(question.displayHtml, isNot(contains('type="number"')));
    expect(question.display['clozeLayouts'], isNotEmpty);
  });
  test('embedded Moodle image files resolve offline in prompt and choices', () {
    const image = 'iVBORw0KGgo=';
    final questions =
        MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(utf8.encode('''
      <quiz><question type="multichoice"><name><text>Imagem</text></name>
        <questiontext format="html"><text><![CDATA[<p>Observe <img src="@@PLUGINFILE@@/imagem.png" /></p>]]></text>
          <file name="imagem.png" path="/" encoding="base64">$image</file></questiontext>
        <single>true</single>
        <answer fraction="100" format="html"><text><![CDATA[<img src="@@PLUGINFILE@@/resposta.png" />]]></text>
          <file name="resposta.png" path="/" encoding="base64">$image</file></answer>
        <answer fraction="0"><text>Outra</text></answer>
      </question></quiz>''')));
    expect(questions.single.htmlText, contains('data:image/png;base64,$image'));
    expect(questions.single.choices.first.htmlText,
        contains('data:image/png;base64,$image'));
    expect(questions.single.htmlText, isNot(contains('@@PLUGINFILE@@')));
  });
  test('parses Moodle XML export into the shared question engine model', () {
    final bytes =
        File('questoes_erros_incertezas_moodle.xml').readAsBytesSync();

    final questions = MoodleXmlQuizParser.parseQuestions(bytes);

    expect(questions.length, greaterThan(10));

    final multichoice = questions.firstWhere((q) => q.type == 'multichoice');
    expect(multichoice.choices, hasLength(4));
    expect(multichoice.choices.where((c) => c.isCorrect), hasLength(1));

    final match = questions.firstWhere((q) => q.type == 'match');
    expect(match.matchData?.subQuestions, isNotEmpty);
    final options = {for (final o in match.matchData!.options) o.value};
    expect(
        match.matchData!.subQuestions
            .every((s) => options.contains(s.correctValue)),
        isTrue);

    final ordering = questions.firstWhere((q) => q.type == 'ordering');
    expect(ordering.answerControls.where((c) => c.isSelect), hasLength(8));
    expect(ordering.displayHtml, isNot(contains('<li>')));

    final gapselect = questions.firstWhere((q) => q.type == 'gapselect');
    expect(gapselect.gapInputData?.gapCount, 4);
    expect(gapselect.answerControls.where((c) => c.isSelect), hasLength(4));

    final ddwtos = questions.firstWhere((q) => q.type == 'ddwtos');
    expect(ddwtos.gapInputData?.gapCount, 4);
    expect(ddwtos.answerControls.where((c) => c.isSelect), hasLength(4));
    expect(ddwtos.gapInputData?.options, hasLength(6));
    expect(
      List.generate(
        4,
        (index) => ddwtos.gapInputData!
            .optionsForGap(index + 1)
            .map((o) => o.value)
            .toList(),
      ),
      // Shuffled like Moodle (shuffleanswers), every drag item offered.
      everyElement(unorderedEquals(['1', '2', '3', '4', '5', '6'])),
    );
    expect(
      ddwtos.rightAnswerHtml,
      allOf(
        contains('[1] eliminar erros grosseiros'),
        contains('[4] expandir por k'),
        isNot(contains('[5] aumentar o bias')),
      ),
    );
  });
}
