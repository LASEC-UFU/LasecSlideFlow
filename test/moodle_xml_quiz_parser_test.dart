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
    expect(match.subQuestions.map((s) => s.correctValue), ['2', '3']);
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
    expect(match.matchData?.subQuestions.first.correctValue, '1');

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
      everyElement(['1', '2', '3', '4', '5', '6']),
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
