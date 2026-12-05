// Grading of every Moodle core question type, imported from a Moodle XML
// export, must give the same fraction Moodle gives for the same response.
// Expected values follow the Moodle question type code (question/type/*):
// partial credit, negative fractions, "*" wildcards, units, dataset
// formulas, equivalent drag items and the ordering grading types.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/moodle_xml_quiz_parser.dart';
import 'package:lasec_slide_flow/data/repositories/local_quiz_repository_impl.dart';
import 'package:lasec_slide_flow/domain/entities/question_entity.dart';

late final List<QuestionEntity> _questions;

QuestionEntity _q(String type, [int nth = 0]) =>
    _questions.where((q) => q.type == type).elementAt(nth);

double _grade(QuestionEntity q, Map<String, String> answers) =>
    LocalQuestionGrader.gradeFraction(q, answers);

String _plain(String html) =>
    html.replaceAll(RegExp(r'<[^>]*>'), '').replaceAll('&nbsp;', ' ').trim();

/// Single-choice response picking the choice whose text is [text].
Map<String, String> _pick(QuestionEntity q, String text) {
  final choice = q.choices.firstWhere((c) => _plain(c.text) == text,
      orElse: () => throw StateError(
          'sem "$text" em ${q.choices.map((c) => c.text).toList()}'));
  return {q.inputBaseName: choice.value};
}

/// Multiple-choice response ticking the choices whose text is in [texts].
Map<String, String> _tick(QuestionEntity q, Set<String> texts) {
  final controls = q.answerControls.where((c) => c.isMultipleChoice).toList();
  return {
    for (final c in controls)
      if (texts.contains(_plain(c.label))) c.name: '1',
  };
}

Map<String, String> _type(QuestionEntity q, String typed) =>
    {q.answerInputName ?? q.inputBaseName: typed};

/// Matching response: [answers] maps each stem text to the chosen answer.
Map<String, String> _match(QuestionEntity q, Map<String, String> answers) {
  final data = q.matchData!;
  return {
    for (final sub in data.subQuestions)
      sub.inputName: data.options
          .firstWhere((o) => _plain(o.text) == answers[_plain(sub.text)])
          .value,
  };
}

Map<String, String> _gaps(QuestionEntity q, List<String> words) {
  final gap = q.gapInputData!;
  return {
    for (var i = 0; i < words.length; i++)
      gap.inputName(i + 1): gap
          .optionsForGap(i + 1)
          .firstWhere((o) => _plain(o.text) == words[i])
          .value,
  };
}

/// Ordering response: [order] lists the item texts top to bottom.
Map<String, String> _order(QuestionEntity q, List<String> order) {
  final controls = q.answerControls.where((c) => c.isSelect).toList();
  return {
    for (final c in controls)
      c.name: '${order.indexOf(_plain(c.label)) + 1}',
  };
}

void main() {
  setUpAll(() {
    final bytes = File('test/fixtures/moodle_all_types.xml').readAsBytesSync();
    _questions = MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(bytes));
  });

  test('every exported type is recognised', () {
    expect(_questions.map((q) => q.type).toList(), [
      'multichoice',
      'multichoice',
      'truefalse',
      'shortanswer',
      'numerical',
      'calculated',
      'calculatedmulti',
      'match',
      'gapselect',
      'ddwtos',
      'ordering',
      'multianswer',
      'essay',
      'description',
    ]);
  });

  test('multichoice, one answer: the chosen answer fraction (can be negative)',
      () {
    final q = _q('multichoice');
    expect(_grade(q, _pick(q, 'Brasília')), 1);
    expect(_grade(q, _pick(q, 'Rio de Janeiro')), 0.5);
    expect(_grade(q, _pick(q, 'São Paulo')), 0);
    expect(_grade(q, _pick(q, 'Buenos Aires')), closeTo(-1 / 3, 1e-6));
    expect(_grade(q, const {}), 0);
  });

  test('multichoice, several answers: sum of ticked fractions in [0, 1]', () {
    final q = _q('multichoice', 1);
    expect(_grade(q, _tick(q, {'2', '3'})), 1);
    expect(_grade(q, _tick(q, {'2'})), 0.5);
    expect(_grade(q, _tick(q, {'2', '3', '4'})), 0);
    expect(_grade(q, _tick(q, {'2', '3', '4', '9'})), 0);
  });

  test('true/false shows Verdadeiro and Falso, True first, like Moodle', () {
    final q = _q('truefalse');
    expect(q.choices.map((c) => _plain(c.text)).toList(),
        ['Verdadeiro', 'Falso']);
    expect(_grade(q, _pick(q, 'Falso')), 1);
    expect(_grade(q, _pick(q, 'Verdadeiro')), 0);
  });

  test('short answer: first matching answer in order, wildcard and case', () {
    final q = _q('shortanswer');
    expect(_grade(q, _type(q, 'brasília')), 1);
    expect(_grade(q, _type(q, '  Brasília  ')), 1);
    expect(_grade(q, _type(q, 'Brasilia')), 0.5);
    expect(_grade(q, _type(q, 'Brasil')), 0.25);
    expect(_grade(q, _type(q, 'Lima')), 0);
  });

  test('numerical: tolerance, decimal comma and units with multipliers', () {
    final q = _q('numerical');
    expect(_grade(q, _type(q, '9.81')), 1);
    expect(_grade(q, _type(q, '9,815')), 1);
    expect(_grade(q, _type(q, '9.81 m/s^2')), 1);
    expect(_grade(q, _type(q, '981 cm/s^2')), 1);
    expect(_grade(q, _type(q, '10.3')), 0.5);
    expect(_grade(q, _type(q, '12')), 0);
    expect(_grade(q, _type(q, 'abc')), 0);
  });

  test('calculated: the formula with the dataset values, relative tolerance',
      () {
    final q = _q('calculated');
    expect(_plain(q.htmlText), 'Quanto é 3.2 + 4.8?');
    expect(_grade(q, _type(q, '8')), 1);
    expect(_grade(q, _type(q, '8.05')), 1);
    expect(_grade(q, _type(q, '8.1')), 0);
  });

  test('calculated multichoice: choices show the evaluated formulas', () {
    final q = _q('calculatedmulti');
    expect(q.choices.map((c) => _plain(c.text)).toSet(), {'9', '12'});
    expect(_plain(q.htmlText), 'Área do quadrado de lado 3?');
    expect(_grade(q, _pick(q, '9')), 1);
    expect(_grade(q, _pick(q, '12')), 0);
  });

  test('matching: one share per sub-question; distractor is an option', () {
    final q = _q('match');
    expect(q.matchData!.subQuestions, hasLength(3));
    expect(q.matchData!.options.map((o) => _plain(o.text)).toSet(),
        {'Brasília', 'Buenos Aires', 'Montevidéu', 'Lima'});
    expect(
        _grade(
            q,
            _match(q, {
              'Brasil': 'Brasília',
              'Argentina': 'Buenos Aires',
              'Uruguai': 'Montevidéu'
            })),
        1);
    expect(
        _grade(
            q,
            _match(q, {
              'Brasil': 'Brasília',
              'Argentina': 'Lima',
              'Uruguai': 'Montevidéu'
            })),
        closeTo(2 / 3, 1e-9));
  });

  test('gapselect: one share per gap; equal words of a group are equivalent',
      () {
    final q = _q('gapselect');
    expect(_grade(q, _gaps(q, ['céu', 'grama', 'céu'])), 1);
    expect(_grade(q, _gaps(q, ['céu', 'grama', 'mar'])), closeTo(2 / 3, 1e-9));
  });

  test('ddwtos: one share per gap; repeated drag items are equivalent', () {
    final q = _q('ddwtos');
    expect(_grade(q, _gaps(q, ['2', '2', '4'])), 1);
    expect(_grade(q, _gaps(q, ['2', '4', '4'])), closeTo(2 / 3, 1e-9));
  });

  test('ordering (absolute position): share of items in the right place', () {
    final q = _q('ordering');
    expect(_grade(q, _order(q, ['um', 'dois', 'três', 'quatro'])), 1);
    expect(_grade(q, _order(q, ['dois', 'um', 'três', 'quatro'])), 0.5);
    expect(_grade(q, _order(q, ['quatro', 'três', 'dois', 'um'])), 0);
  });

  test('ordering never shows the items already in the right order', () {
    final q = _q('ordering');
    final shown = q.answerControls
        .where((c) => c.isSelect)
        .map((c) => _plain(c.label))
        .toList();
    expect(shown.toSet(), {'um', 'dois', 'três', 'quatro'});
    expect(shown, isNot(['um', 'dois', 'três', 'quatro']));
  });

  test('cloze (exported as type="cloze"): weighted parts', () {
    final q = _q('multianswer');
    final parts = (q.grading['clozeParts'] as List).cast<Map>();
    final names = [for (final p in parts) (p['names'] as List).first as String];
    final azul = (parts[2]['answers'] as List)
        .cast<Map>()
        .firstWhere((a) => a['text'] == 'azul')['value'] as String;
    expect(
        _grade(q, {names[0]: 'Brasília', names[1]: '4', names[2]: azul}), 1);
    expect(_grade(q, {names[0]: 'Brasilia', names[1]: '4', names[2]: azul}),
        0.75);
  });

  test('essay waits for the teacher; description has no answer', () {
    expect(_grade(_q('essay'), {'x': 'texto'}), 0);
    expect(_q('essay').isEssay, isTrue);
    expect(_q('description').isInteractive, isFalse);
  });
}
