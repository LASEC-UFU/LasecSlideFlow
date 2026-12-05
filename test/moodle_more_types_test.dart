// Moodle question features beyond the basic types, from a Moodle XML
// export: drag and drop onto image, drag markers, numerical units chosen
// apart from the number, ordering subsets, cloze MULTIRESPONSE and the
// feedback a student gets right after answering. Grading follows the
// Moodle question type code; what a student's device receives must not
// contain the answers.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/moodle_xml_quiz_parser.dart';
import 'package:lasec_slide_flow/core/utils/question_serializer.dart';
import 'package:lasec_slide_flow/data/repositories/local_quiz_repository_impl.dart';
import 'package:lasec_slide_flow/domain/entities/question_entity.dart';

late final List<QuestionEntity> _questions;

QuestionEntity _q(String type, [int nth = 0]) =>
    _questions.where((q) => q.type == type).elementAt(nth);

double _grade(QuestionEntity q, Map<String, String> answers) =>
    LocalQuestionGrader.gradeFraction(q, answers);

/// What the local server sends to a student (grading removed).
String _studentPayload(QuestionEntity q) {
  final json = QuestionSerializer.toJson(q)
    ..remove('grading')
    ..remove('answer_html');
  return jsonEncode(json);
}

void main() {
  setUpAll(() {
    final bytes = File('test/fixtures/moodle_more_types.xml').readAsBytesSync();
    _questions = MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(bytes));
  });

  test('every question is recognised', () {
    expect(_questions.map((q) => q.type), [
      'ddimageortext',
      'ddmarker',
      'numerical',
      'numerical',
      'ordering',
      'multianswer',
      'multichoice',
    ]);
    expect(_questions.where((q) => q.isDdImage).every((q) => q.isInteractive),
        isTrue);
  });

  group('ddimageortext', () {
    test('background, items and drop zones are shown', () {
      final dd = _q('ddimageortext').display['dd'] as Map;
      expect(dd['kind'], 'image');
      expect([dd['width'], dd['height']], [400, 200]);
      expect('${dd['background']}', startsWith('data:image/png;base64,'));
      expect((dd['drags'] as List).map((d) => d['text']).toSet(),
          {'Norte', 'Sul', 'Leste'});
      expect((dd['drops'] as List).map((d) => [d['x'], d['y'], d['group']]),
          containsAll([
            [150, 10, 1],
            [150, 150, 1],
            [320, 80, 2],
          ]));
    });

    test('one share per drop zone with its item', () {
      final q = _q('ddimageortext');
      final names = [
        for (final d in (q.display['dd'] as Map)['drops'] as List) '${d['name']}'
      ];
      expect(_grade(q, {names[0]: '1', names[1]: '2', names[2]: '3'}), 1);
      expect(_grade(q, {names[0]: '2', names[1]: '1', names[2]: '3'}),
          closeTo(1 / 3, 1e-9));
    });

    test('a student does not receive which item goes where', () {
      final payload = _studentPayload(_q('ddimageortext'));
      expect(payload, isNot(contains('choice')));
      expect(payload, isNot(contains('ddDrops')));
    });
  });

  group('ddmarker', () {
    late QuestionEntity q;
    late Map<String, String> names;
    setUp(() {
      q = _q('ddmarker');
      names = {
        for (final m in (q.display['dd'] as Map)['markers'] as List)
          '${m['text']}': '${m['name']}',
      };
    });

    test('markers inside circle, rectangle and polygon', () {
      expect(
          _grade(q, {
            names['C']!: '55,45',
            names['R']!: '230,120',
            names['T']!: '340,40',
          }),
          1);
    });

    test('a marker outside its zone, and extra markers, lower the grade', () {
      expect(
          _grade(q, {
            names['C']!: '120,120',
            names['R']!: '230,120',
            names['T']!: '340,40',
          }),
          closeTo(2 / 3, 1e-9));
      // Four markers for three zones: divided by 4, as Moodle does.
      expect(
          _grade(q, {
            names['C']!: '55,45',
            names['R']!: '230,120',
            names['T']!: '340,40;10,190',
          }),
          closeTo(3 / 4, 1e-9));
    });

    test('a student does not receive the zones', () {
      final payload = _studentPayload(q);
      expect(payload, isNot(contains('50,50;20')));
      expect(payload, isNot(contains('rectangle')));
      expect(payload, contains('"markers"'));
    });
  });

  test('numerical units as radio buttons: value and unit apart', () {
    final q = _q('numerical');
    final units = q.display['units'] as Map;
    expect(units['style'], 'radio');
    expect(units['options'], ['m/s^2', 'cm/s^2']);
    final number = q.answerInputName ?? q.inputBaseName;
    final unit = '${units['name']}';
    expect(_grade(q, {number: '9.81', unit: 'm/s^2'}), 1);
    expect(_grade(q, {number: '981', unit: 'cm/s^2'}), 1);
    expect(_grade(q, {number: '9.81', unit: 'cm/s^2'}), 0);
  });

  test('numerical unit menu on the left', () {
    final q = _q('numerical', 1);
    final units = q.display['units'] as Map;
    expect([units['style'], units['left']], ['select', true]);
    final number = q.answerInputName ?? q.inputBaseName;
    expect(_grade(q, {number: '10', '${units['name']}': r'R$'}), 1);
  });

  test('ordering shows a random subset and grades its XML order', () {
    final q = _q('ordering');
    final controls = q.answerControls.where((c) => c.isSelect).toList();
    expect(controls, hasLength(3));
    expect(controls.first.options.where((o) => o.value != '0'), hasLength(3));
    final indices = [
      for (final c in controls)
        int.parse(RegExp(r'_answer(\d+)$').firstMatch(c.name)!.group(1)!),
    ]..sort();
    final right = {
      for (final (rank, item) in indices.indexed)
        'q0:${q.slot}_answer$item': '${rank + 1}',
    };
    expect(_grade(q, right), 1);
    expect((q.display['ordering'] as Map)['numbering'], 'abc');
  });

  test('cloze MULTIRESPONSE sits in the sentence, one box per line', () {
    final q = _q('multianswer');
    expect(q.htmlText, contains('cloze-multi'));
    final layouts = (q.display['clozeLayouts'] as Map).values.toSet();
    expect(layouts, containsAll(['vertical', 'horizontal']));
  });

  test('feedback after answering: the chosen answer, then combined', () {
    final q = _q('multichoice');
    final wrong = q.choices.firstWhere((c) => c.text.contains('5')).value;
    expect(LocalQuestionGrader.feedbackFor(q, {q.inputBaseName: wrong}), [
      contains('5 é 2 + 3'),
      contains('incorreta'),
    ]);
    final right = q.choices.firstWhere((c) => c.text.contains('4')).value;
    expect(LocalQuestionGrader.feedbackFor(q, {q.inputBaseName: right}),
        [contains('2 + 2 = 4'), contains('correta')]);
  });

  test('numerical feedback of the matched answer', () {
    final q = _q('numerical');
    final number = q.answerInputName ?? q.inputBaseName;
    final unit = '${(q.display['units'] as Map)['name']}';
    expect(
        LocalQuestionGrader.feedbackFor(q, {number: '9.81', unit: 'm/s^2'}),
        ['Isso, 9,81.']);
  });

  test('cloze feedback per part', () {
    final q = _q('multianswer');
    final parts = (q.grading['clozeParts'] as List).cast<Map>();
    final boxes = (parts[0]['answers'] as List).cast<Map>();
    final two = boxes.firstWhere((a) => a['text'] == '2')['name'] as String;
    final feedback = LocalQuestionGrader.feedbackFor(q, {two: '1'});
    expect(feedback, contains('par'));
  });
}
