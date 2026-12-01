import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/moodle_xml_quiz_parser.dart';
import 'package:lasec_slide_flow/core/utils/question_serializer.dart';
import 'package:lasec_slide_flow/data/repositories/local_quiz_repository_impl.dart';

void main() {
  test('numerical grading preserves tolerance after serialization', () {
    final q = MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(utf8.encode('''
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
    final q = MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(utf8.encode('''
      <quiz><question type="shortanswer"><name><text>Nome</text></name>
        <questiontext><text>Qual o nome?</text></questiontext><usecase>0</usecase>
        <answer fraction="100"><text>pressão*</text></answer>
      </question></quiz>'''))).single;
    final name = q.answerInputName ?? q.inputBaseName;
    expect(LocalQuestionGrader.grade(q, {name: 'PRESSÃO absoluta'}), true);
    expect(LocalQuestionGrader.grade(q, {name: 'temperatura'}), false);
  });

  test('multiple response questions require all correct alternatives only', () {
    final q = MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(utf8.encode('''
      <quiz><question type="multichoice"><name><text>Múltiplas</text></name>
        <questiontext><text>Selecione duas</text></questiontext><single>false</single>
        <answer fraction="50"><text>A</text></answer><answer fraction="50"><text>B</text></answer>
        <answer fraction="-100"><text>C</text></answer>
      </question></quiz>'''))).single;
    final fields = q.answerControls.where((c) => c.isMultipleChoice).toList();
    expect(fields, hasLength(3));
    expect(LocalQuestionGrader.grade(q, {fields[0].name: '1'}), false);
    expect(LocalQuestionGrader.grade(q, {fields[0].name: '1', fields[1].name: '1'}), true);
    expect(LocalQuestionGrader.grade(q, {for (final f in fields) f.name: '1'}), false);
  });
}
