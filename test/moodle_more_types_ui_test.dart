// The student UI of the Moodle features in moodle_more_types.xml, as the
// Moodle app shows them: drag onto image and drag markers are "tap to
// select, then tap to drop", numerical units are a separate radio list or
// menu, ordering items carry Moodle's numbering. Every widget is built from
// what a student's device receives (no grading data).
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

QuestionEntity _q(String type, [int nth = 0]) =>
    _questions.where((q) => q.type == type).elementAt(nth);

QuestionEntity _asStudent(QuestionEntity q) {
  final json = QuestionSerializer.toJson(q)
    ..remove('grading')
    ..remove('answer_html');
  return QuestionSerializer.fromJson(jsonDecode(jsonEncode(json)));
}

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

const _hint = 'Toque para selecionar e depois toque para soltar.';

bool _canSubmit(WidgetTester tester) => tester
    .widget<ButtonStyleButton>(find.ancestor(
        of: find.text('Confirmar resposta'),
        matching: find.bySubtype<ButtonStyleButton>()))
    .enabled;

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    final bytes = File('test/fixtures/moodle_more_types.xml').readAsBytesSync();
    _questions = MoodleXmlQuizParser.parseQuestions(Uint8List.fromList(bytes));
  });

  testWidgets('ddimageortext: tap an item, then tap its drop zone',
      (tester) async {
    final full = _q('ddimageortext');
    final selected = await _pump(tester, _asStudent(full));
    expect(find.text(_hint), findsOneWidget);
    final drops = [
      for (final d in (full.display['dd'] as Map)['drops'] as List)
        {'name': '${d['name']}', 'x': d['x'], 'y': d['y']}
    ];
    String zoneAt(int x, int y) =>
        drops.firstWhere((d) => d['x'] == x && d['y'] == y)['name'] as String;

    Future<void> place(String text, String zone) async {
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('dd-drop-$zone')));
      await tester.pumpAndSettle();
    }

    await place('Norte', zoneAt(150, 10));
    await place('Sul', zoneAt(150, 150));
    expect(_canSubmit(tester), isFalse,
        reason: 'every zone must be filled first');
    await place('Leste', zoneAt(320, 80));
    expect(LocalQuestionGrader.gradeFraction(full, selected), 1);
    expect(_canSubmit(tester), isTrue);
  });

  testWidgets('ddmarker: tap a marker, then tap the image', (tester) async {
    final full = _q('ddmarker');
    final selected = await _pump(tester, _asStudent(full));
    expect(find.text(_hint), findsOneWidget);
    final image = find.byType(Image).first;
    final origin = tester.getTopLeft(image);
    final scale = tester.getSize(image).width / 400;

    Future<void> drop(String marker, Offset at) async {
      await tester.tap(find.text(marker).last);
      await tester.pumpAndSettle();
      await tester.tapAt(origin + at * scale);
      await tester.pumpAndSettle();
    }

    await drop('C', const Offset(55, 45));
    await drop('R', const Offset(230, 120));
    await drop('T', const Offset(340, 40));
    expect(LocalQuestionGrader.gradeFraction(full, selected), 1);
    expect(_canSubmit(tester), isTrue);
  });

  testWidgets('numerical: the unit is a radio list apart from the number',
      (tester) async {
    final full = _q('numerical');
    final selected = await _pump(tester, _asStudent(full));
    expect(find.text('Resposta:'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '981');
    await tester.pumpAndSettle();
    expect(_canSubmit(tester), isFalse, reason: 'a unit must be chosen');
    await tester.tap(find.text('cm/s^2'));
    await tester.pumpAndSettle();
    expect(LocalQuestionGrader.gradeFraction(full, selected), 1);
    expect(_canSubmit(tester), isTrue);
  });

  testWidgets('numerical: unit menu before the number', (tester) async {
    final full = _q('numerical', 1);
    await _pump(tester, _asStudent(full));
    final menu = tester.getTopLeft(find.text('Unidade'));
    final field = tester.getTopLeft(find.byType(TextField).first);
    expect(menu.dx, lessThan(field.dx));
  });

  testWidgets('ordering: subset items numbered a., b., c.', (tester) async {
    await _pump(tester, _asStudent(_q('ordering')));
    for (final label in ['a.', 'b.', 'c.']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('d.'), findsNothing);
  });
}
