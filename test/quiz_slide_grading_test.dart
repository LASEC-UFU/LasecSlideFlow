import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/moodle_xml_quiz_parser.dart';
import 'package:lasec_slide_flow/core/utils/question_serializer.dart';
import 'package:lasec_slide_flow/data/repositories/local_quiz_repository_impl.dart';

void main() {
  test('numerical grading preserves tolerance after serialization', () {
    final q =
        MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(utf8.encode('''
      <quiz><question type="numerical"><name><text>Medição</text></name>
        <questiontext><text>Qual o valor?</text></questiontext>
        <answer fraction="100"><text>10</text><tolerance>0.1</tolerance></answer>
      </question></quiz>'''))).single;
    final restored = QuestionSerializer.decode(QuestionSerializer.encode(q));
    final name = restored.answerInputName ?? restored.inputBaseName;
    expect(LocalQuestionGrader.grade(restored, {name: '10,09'}), true);
    expect(LocalQuestionGrader.grade(restored, {name: '10.2'}), false);
  });

  test('short answers honor case sensitivity and wildcard rules', () {
    final q =
        MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(utf8.encode('''
      <quiz><question type="shortanswer"><name><text>Nome</text></name>
        <questiontext><text>Qual o nome?</text></questiontext><usecase>0</usecase>
        <answer fraction="100"><text>pressão*</text></answer>
      </question></quiz>'''))).single;
    final name = q.answerInputName ?? q.inputBaseName;
    expect(LocalQuestionGrader.grade(q, {name: 'PRESSÃO absoluta'}), true);
    expect(LocalQuestionGrader.grade(q, {name: 'temperatura'}), false);
  });

  test('multiple response questions require all correct alternatives only', () {
    final q =
        MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(utf8.encode('''
      <quiz><question type="multichoice"><name><text>Múltiplas</text></name>
        <questiontext><text>Selecione duas</text></questiontext><single>false</single>
        <answer fraction="50"><text>A</text></answer><answer fraction="50"><text>B</text></answer>
        <answer fraction="-100"><text>C</text></answer>
      </question></quiz>'''))).single;
    final fields = q.answerControls.where((c) => c.isMultipleChoice).toList();
    expect(fields, hasLength(3));
    expect(LocalQuestionGrader.grade(q, {fields[0].name: '1'}), false);
    expect(
        LocalQuestionGrader.grade(
            q, {fields[0].name: '1', fields[1].name: '1'}),
        true);
    expect(LocalQuestionGrader.grade(q, {for (final f in fields) f.name: '1'}),
        false);
  });

  test('Cloze grading applies case, tolerance, weights and partial credit', () {
    final q =
        MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(utf8.encode('''
      <quiz><question type="multianswer"><name><text>Cloze</text></name>
        <questiontext format="html"><text><![CDATA[
          {1:SHORTANSWER_C:=Moodle~%50%Moodle LMS}
          {2:MULTICHOICE:=correta~errada}
          {1:NUMERICAL:=23.8:0.1~%50%23.8:2}
          {1:MR:%50%A~%50%B~%0%C}
        ]]></text></questiontext>
      </question></quiz>'''))).single;
    final restored = QuestionSerializer.decode(QuestionSerializer.encode(q));
    final parts = (restored.grading['clozeParts'] as List).cast<Map>();
    final response = <String, String>{};
    response[parts[0]['names'][0] as String] = 'Moodle';
    response[parts[1]['names'][0] as String] = '1';
    response[parts[2]['names'][0] as String] = '23,85';
    response[parts[3]['names'][0] as String] = '1';
    response[parts[3]['names'][1] as String] = '1';

    expect(LocalQuestionGrader.grade(restored, response), isTrue);
    expect(LocalQuestionGrader.gradeFraction(restored, response), 1);

    response[parts[0]['names'][0] as String] = 'Moodle LMS';
    response[parts[1]['names'][0] as String] = '2';
    expect(LocalQuestionGrader.grade(restored, response), isFalse);
    expect(LocalQuestionGrader.gradeFraction(restored, response), 0.5);

    response[parts[0]['names'][0] as String] = 'moodle';
    expect(LocalQuestionGrader.gradeFraction(restored, response), 0.4);
  });
}
