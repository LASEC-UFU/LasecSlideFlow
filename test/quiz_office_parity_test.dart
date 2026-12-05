// Quiz parity per question format between the Desktop writer and PowerPoint.
//
// Always: builds one slide per format, saves/reopens through the Desktop
// writer and grades every question with the local runtime grader.
// QUIZ_PARITY_OUT=<path>      also writes the deck and <path>.expected.json
//                             for tool/quiz_host_probe/Test-QuizOfficeParity.ps1.
// QUIZ_PARITY_OFFICE=<path>   verifies a deck saved by PowerPoint (defaults to
//                             the preserved fixture when it exists).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_definition.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_marker.dart';
import 'package:lasec_slide_flow/core/utils/quiz_slide_document.dart';
import 'package:lasec_slide_flow/data/repositories/local_quiz_repository_impl.dart';
import 'package:lasec_slide_flow/domain/entities/question_entity.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_output_validator.dart';

const officeFixture =
    'integration_test/fixtures/quiz-parity-powerpoint-office-16.0-20527.pptx';

String _xml(String body) => '<quiz>$body</quiz>';

/// One entry per question format. [grade] answers correctly and incorrectly.
final formats = <String, ({String xml, void Function(QuestionEntity) grade})>{
  'multichoice-single': (
    xml: _xml('''<question type="multichoice"><name><text>Simples</text></name>
      <questiontext><text>Capital do Brasil?</text></questiontext><single>true</single>
      <answer fraction="0"><text>Recife</text><feedback><text>Não.</text></feedback></answer>
      <answer fraction="100"><text>Brasília</text><feedback><text>Correto.</text></feedback></answer>
      <answer fraction="0"><text>Manaus</text></answer></question>'''),
    grade: (q) {
      final right = q.choices.firstWhere((c) => c.isCorrect).value;
      final wrong = q.choices.firstWhere((c) => !c.isCorrect).value;
      expect(LocalQuestionGrader.grade(q, {q.inputBaseName: right}), isTrue);
      expect(LocalQuestionGrader.grade(q, {q.inputBaseName: wrong}), isFalse);
    },
  ),
  'multichoice-multiple': (
    xml: _xml('''<question type="multichoice"><name><text>Múltipla</text></name>
      <questiontext><text>Selecione os pares</text></questiontext><single>false</single>
      <answer fraction="50"><text>2</text></answer><answer fraction="50"><text>4</text></answer>
      <answer fraction="-100"><text>3</text></answer></question>'''),
    grade: (q) {
      final f = q.answerControls.where((c) => c.isMultipleChoice).toList();
      expect(LocalQuestionGrader.grade(q, {f[0].name: '1', f[1].name: '1'}),
          isTrue);
      expect(LocalQuestionGrader.grade(q, {f[0].name: '1'}), isFalse);
    },
  ),
  'truefalse': (
    xml: _xml('''<question type="truefalse"><name><text>VF</text></name>
      <questiontext><text>A água ferve a 100 °C ao nível do mar.</text></questiontext>
      <answer fraction="100"><text>true</text></answer>
      <answer fraction="0"><text>false</text></answer></question>'''),
    grade: (q) {
      final right = q.choices.firstWhere((c) => c.isCorrect).value;
      final wrong = q.choices.firstWhere((c) => !c.isCorrect).value;
      expect(LocalQuestionGrader.grade(q, {q.inputBaseName: right}), isTrue);
      expect(LocalQuestionGrader.grade(q, {q.inputBaseName: wrong}), isFalse);
    },
  ),
  'shortanswer': (
    xml: _xml('''<question type="shortanswer"><name><text>Curta</text></name>
      <questiontext><text>Unidade de pressão no SI?</text></questiontext><usecase>0</usecase>
      <answer fraction="100"><text>pascal</text></answer></question>'''),
    grade: (q) {
      final name = q.answerInputName ?? q.inputBaseName;
      expect(LocalQuestionGrader.grade(q, {name: 'Pascal'}), isTrue);
      expect(LocalQuestionGrader.grade(q, {name: 'bar'}), isFalse);
    },
  ),
  'numerical': (
    xml: _xml('''<question type="numerical"><name><text>Numérica</text></name>
      <questiontext><text>g em m/s²?</text></questiontext>
      <answer fraction="100"><text>9.8</text><tolerance>0.1</tolerance></answer></question>'''),
    grade: (q) {
      final name = q.answerInputName ?? q.inputBaseName;
      expect(LocalQuestionGrader.grade(q, {name: '9,85'}), isTrue);
      expect(LocalQuestionGrader.grade(q, {name: '10.5'}), isFalse);
    },
  ),
  'matching': (
    xml: _xml('''<question type="matching"><name><text>Associação</text></name>
      <questiontext><text>Associe</text></questiontext>
      <subquestion><text>H2O</text><answer><text>Água</text></answer></subquestion>
      <subquestion><text>NaCl</text><answer><text>Sal</text></answer></subquestion>
      </question>'''),
    grade: (q) {
      final match = q.matchData!;
      expect(
          LocalQuestionGrader.grade(q, {
            for (final sub in match.subQuestions) sub.inputName: sub.correctValue!
          }),
          isTrue);
      expect(LocalQuestionGrader.grade(q, {match.subQuestions.first.inputName: '999'}),
          isFalse);
    },
  ),
  'essay': (
    xml: _xml('''<question type="essay"><name><text>Dissertativa</text></name>
      <questiontext><text>Explique.</text></questiontext>
      <responseformat>editor</responseformat></question>'''),
    grade: (q) => expect(q.type, 'essay'),
  ),
};

PptxQuizDefinition _definition(String key) {
  final source = formats[key]!.xml;
  return QuizSlideDocument.importQuestionnaire(source, title: key).copyWith(
    durationSeconds: 20 + formats.keys.toList().indexOf(key),
    showFeedback: key != 'essay',
    startOnFirstResponse: key.startsWith('multi'),
  );
}

const remote = PptxQuizDefinition(
  mode: 'moodle',
  question: 'moodle-remote',
  moodleBaseUrl: 'https://moodle.exemplo.br',
  moodleCourseId: 17,
  moodleQuizId: 42,
  durationSeconds: 60,
);

String _futureMarker() {
  final payload = base64Url
      .encode(utf8.encode(jsonEncode(
          {'schemaVersion': 2, 'question': 'future', 'layout': 'grid'})))
      .replaceAll('=', '');
  return '{QUIZ}\nquiz_data=$payload';
}

Uint8List _desktopDeck() {
  final blank = File('assets/blank_presentation.pptx').readAsBytesSync();
  final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(PptxParser().parse(blank)));
  final placeholder = const PptxQuizDefinition(question: 'future-placeholder');
  final markers = [
    for (final key in formats.keys) _definition(key).toMarker(),
    remote.toMarker(),
    placeholder.toMarker(),
  ];
  for (var i = 0; i < markers.length; i++) {
    bus.execute(
        PresentationCommand('quiz.insert', {'marker': markers[i], 'index': i}));
  }
  final written = PptxDocumentWriter()
      .write(original: Uint8List.fromList(blank), document: bus.document);
  bus.dispose();
  // Emulate a deck saved by a newer SlideFlow on the last slide.
  final from = PptxQuizMarker.parse(placeholder.toMarker())!.option(['data'])!;
  final to = PptxQuizMarker.parse(_futureMarker())!.option(['data'])!;
  final input = ZipDecoder().decodeBytes(written);
  final output = Archive();
  for (final file in input.files.where((f) => f.isFile)) {
    var bytes = Uint8List.fromList(file.content as List<int>);
    if (file.name.startsWith('ppt/slides/slide') && file.name.endsWith('.xml')) {
      bytes = Uint8List.fromList(
          utf8.encode(utf8.decode(bytes).replaceAll(from, to)));
    }
    output.addFile(ArchiveFile(file.name, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(output));
}

List<String> _markers(PresentationData data) => [
      for (final slide in data.slides)
        for (final element in slide.elements)
          if (switch (element) {
                ShapeElement(:final altText) => altText,
                ImageElement(:final altText) => altText,
                _ => null,
              }
              case final alt? when PptxQuizMarker.parse(alt) != null)
            alt.replaceAll('\r\n', '\n'),
    ];

/// Verifies every format in [deck], independent of slide order.
void _verify(Uint8List deck, {required String label}) {
  final parsed = PptxParser().parse(deck);
  final markers = _markers(parsed);
  expect(markers, hasLength(formats.length + 2), reason: label);

  final byTitle = <String, PptxQuizDefinition>{};
  var futures = 0;
  for (final marker in markers) {
    final definition = PptxQuizDefinition.fromMarker(marker);
    expect(
        PptxQuizDefinition.isCredentialKey(marker) ||
            marker.toLowerCase().contains('password'),
        isFalse,
        reason: '$label: no credential may reach the deck');
    if (!definition.isSupported) {
      expect(marker, _futureMarker(), reason: '$label: future marker bytes');
      futures++;
      continue;
    }
    byTitle[definition.question] = definition;
  }
  expect(futures, 1, reason: label);

  for (final key in formats.keys) {
    final definition = byTitle[key];
    expect(definition, isNotNull, reason: '$label: $key');
    var expected = PptxQuizDefinition.fromMarker(_definition(key).toMarker());
    if (key == 'truefalse') {
      // Decks imported before v2.2.40 keep the raw "true"/"false" summary;
      // grading reads the embedded Moodle XML either way.
      expect(definition!.choices.where((c) => c.isNotEmpty).toList(),
          anyOf(equals(['Verdadeiro', 'Falso']), equals(['true', 'false'])));
      expected = expected.copyWith(choices: definition.choices);
    }
    expect(jsonEncode(definition!.toJson()), jsonEncode(expected.toJson()),
        reason: '$label: $key definition (timer, feedback, start) changed');
    final questions = QuizSlideDocument.questions(definition);
    expect(questions, hasLength(1), reason: '$label: $key');
    formats[key]!.grade(questions.single);
  }
  final moodle = byTitle['moodle-remote']!;
  expect(moodle.mode, 'moodle');
  expect(moodle.moodleCourseId, 17);
  expect(moodle.moodleQuizId, 42);
  expect(moodle.validate(), isEmpty);

  // Static fallback for PowerPoint/other viewers stays on every Quiz slide.
  final document = PresentationDocument.fromPresentation(parsed);
  for (final slide in document.slides) {
    final hasQuiz = slide.layers.any((layer) => switch (layer.content) {
          ShapeElement(:final altText) ||
          ImageElement(:final altText) =>
            PptxQuizMarker.parse(altText ?? '') != null,
          _ => false,
        });
    if (!hasQuiz) continue;
    final previews = slide.layers.where((layer) =>
        layer.content is ImageElement &&
        (layer.content as ImageElement).altText == 'LazecQuizPreview' &&
        (layer.content as ImageElement).imageBytes != null);
    expect(previews, hasLength(1), reason: '$label: preview on ${slide.id}');
  }
  // Canonical records are derived only for runnable Quizzes.
  expect(document.metadata.activities.where((a) => a.type == 'quiz'),
      hasLength(formats.length + 1),
      reason: label);

  // The Desktop can save the Office output again without losing anything.
  final resaved = PptxDocumentWriter().write(original: deck, document: document);
  PptxOutputValidator().validate(resaved, expectedSlides: document.slides.length);
  expect(_markers(PptxParser().parse(resaved))..sort(),
      (List.of(markers)..sort()),
      reason: '$label: Desktop re-save must be stable');
}

void main() {
  test('Desktop save/close/reopen keeps every Quiz format gradeable', () {
    final deck = _desktopDeck();
    _verify(deck, label: 'desktop');
    final out = Platform.environment['QUIZ_PARITY_OUT'];
    if (out != null) {
      File(out).writeAsBytesSync(deck);
      File('$out.expected.json')
          .writeAsStringSync(jsonEncode(_markers(PptxParser().parse(deck))));
    }
  });

  final officePath = Platform.environment['QUIZ_PARITY_OFFICE'] ??
      (File(officeFixture).existsSync() ? officeFixture : null);
  test('PowerPoint Save As output keeps every Quiz format gradeable', () {
    _verify(File(officePath!).readAsBytesSync(), label: 'powerpoint');
  }, skip: officePath == null ? 'No PowerPoint-saved Quiz deck available.' : false);
}
