// The student UI of Moodle question types behaves like Moodle's: ordering is
// dragged and its shown order is already a response, ddwtos items are
// dragged from a box into the gaps (and leave the box unless infinite),
// cloze MULTICHOICE_V shows radio buttons and description has no answer.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lasec_slide_flow/core/utils/moodle_xml_quiz_parser.dart';
import 'package:lasec_slide_flow/core/utils/question_serializer.dart';
import 'package:lasec_slide_flow/data/repositories/local_quiz_repository_impl.dart';
import 'package:lasec_slide_flow/domain/entities/question_entity.dart';
import 'package:lasec_slide_flow/presentation/widgets/question_engine_widget.dart';

late final List<QuestionEntity> _questions;

QuestionEntity _q(String type) => _questions.firstWhere((q) => q.type == type);

Future<Map<String, String>> _pump(
    WidgetTester tester, QuestionEntity question) async {
  tester.view.physicalSize = const Size(1200, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final selected = <String, String>{};
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (context, setState) => QuestionEngineWidget(
              question: question,
              mode: QuestionEngineMode.answer,
              selectedAnswers: Map.of(selected),
              onSelectAnswer: (name, value) =>
                  setState(() => selected[name] = value),
              onSubmit: () {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return selected;
}

/// The question as the local server sends it to a student's device.
QuestionEntity _asStudent(QuestionEntity q) {
  final json = QuestionSerializer.toJson(q)
    ..remove('grading')
    ..remove('answer_html');
  return QuestionSerializer.fromJson(jsonDecode(jsonEncode(json)));
}

Finder _inBox(String text) => find.descendant(
    of: find.byType(Wrap), matching: find.text(text, findRichText: true));

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    final bytes = File('test/fixtures/moodle_all_types.xml').readAsBytesSync();
    _questions = MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(bytes));
  });

  testWidgets('ordering: the order shown is the response, before any move',
      (tester) async {
    final q = _q('ordering');
    final selected = await _pump(tester, q);
    final controls = q.answerControls.where((c) => c.isSelect).toList();
    expect(controls.every((c) => (selected[c.name] ?? '').isNotEmpty), isTrue);
    // Never shown in the right order, so the untouched answer is not 100%.
    expect(LocalQuestionGrader.gradeFraction(q, selected), lessThan(1));
    expect(find.text('Confirmar resposta'), findsOneWidget);
  });

  testWidgets('ordering: dragging the handle moves the item', (tester) async {
    final q = _q('ordering');
    final selected = await _pump(tester, q);
    final first = q.answerControls
        .where((c) => c.isSelect)
        .firstWhere((c) => selected[c.name] == '1');
    final handle = find.byIcon(Icons.drag_handle_rounded).first;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(selected[first.name], isNot('1'));
  });

  testWidgets('ddwtos, as in the Moodle app: tap an item, then tap a gap',
      (tester) async {
    final q = _q('ddwtos');
    // What a student's device gets: no answers, no grading rules.
    final selected = await _pump(tester, _asStudent(q));
    final gap = q.gapInputData!;
    Finder gapBox(int n) => find.byKey(ValueKey('ddwtos-gap-$n'));
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    expect(find.text('Toque para selecionar e depois toque para soltar.'),
        findsOneWidget);
    await tap(_inBox('4'));
    await tap(gapBox(3));
    final four = gap.optionsForGap(3).firstWhere((o) => o.text == '4').value;
    expect(selected[gap.inputName(3)], four);
    expect(_inBox('4'), findsNothing, reason: '4 has one copy');

    // "2" has an infinite copy: it stays in the box after being placed.
    await tap(_inBox('2'));
    await tap(gapBox(1));
    expect(_inBox('2'), findsOneWidget);
    await tap(_inBox('2'));
    await tap(gapBox(2));
    expect(LocalQuestionGrader.gradeFraction(q, selected), closeTo(1, 1e-9));

    // Tap a placed item, then the box: it goes back.
    await tap(find.descendant(of: gapBox(3), matching: find.text('4')));
    await tap(find.byType(Wrap).last);
    expect(selected[gap.inputName(3)], isEmpty);
    expect(_inBox('4'), findsOneWidget);
  });

  testWidgets('ddwtos: dragging still works', (tester) async {
    final q = _q('ddwtos');
    final selected = await _pump(tester, _asStudent(q));
    final gap = q.gapInputData!;
    final gesture = await tester.startGesture(tester.getCenter(_inBox('5')));
    await tester.pump();
    await gesture.moveTo(
        tester.getCenter(find.byKey(const ValueKey('ddwtos-gap-1'))));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    final five = gap.optionsForGap(1).firstWhere((o) => o.text == '5').value;
    expect(selected[gap.inputName(1)], five);
  });

  testWidgets('cloze MULTICHOICE_V: radio buttons, not a drop-down',
      (tester) async {
    final q = _q('multianswer');
    final selected = await _pump(tester, _asStudent(q));
    expect(find.byIcon(Icons.radio_button_unchecked_rounded), findsNWidgets(2));
    await tester.tap(find.text('azul'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.radio_button_checked_rounded), findsOneWidget);
    final parts = (q.grading['clozeParts'] as List).cast<Map>();
    final name = (parts[2]['names'] as List).first as String;
    expect(selected[name], isNotEmpty);
  });

  testWidgets('description: text only, nothing to submit', (tester) async {
    await _pump(tester, _q('description'));
    expect(find.text('Confirmar resposta'), findsNothing);
    expect(find.text('Informação'), findsOneWidget);
  });
}
