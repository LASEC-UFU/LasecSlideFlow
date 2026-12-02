import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_definition.dart';
import 'package:lasec_slide_flow/core/utils/quiz_slide_document.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/project_codec.dart';

void main() {
  test('default XML import keeps a complete questionnaire in one slide', () {
    final source =
        File('questoes_erros_incertezas_moodle.xml').readAsStringSync();
    final expected = QuizSlideDocument.importXml(source);
    final bus = PresentationCommandBus(PresentationDocument.fromPresentation(
        PresentationData(
            slides: const [SlideData(index: 0, elements: [])],
            slideWidthEmu: 12192000,
            slideHeightEmu: 6858000,
            theme: OOXMLTheme.defaultTheme)));
    addTearDown(bus.dispose);
    final result = PresentationTools(bus)
        .call('quiz.importXml', {'xml': source, 'index': 1});
    expect(result['ok'], true);
    expect(bus.document.slides, hasLength(2));
    final shape = bus.document.slides[1].layers
        .map((layer) => layer.content)
        .whereType<ShapeElement>()
        .firstWhere((shape) =>
            PptxQuizDefinition.fromMarker(shape.altText).question.isNotEmpty);
    final definition = PptxQuizDefinition.fromMarker(shape.altText);
    expect(QuizSlideDocument.questions(definition), hasLength(expected.length));
    bus.undo();
    expect(bus.document.slides, hasLength(1));
  });
  test('embedded metadata preserves XML, fifth answer and extension fields',
      () {
    const definition = PptxQuizDefinition(
        question: 'Questão com acentos',
        choices: ['A', 'B', 'C', 'D', 'E', 'F'],
        correctIndex: 5,
        moodleXml:
            '<quiz><question type="essay"><name><text>Redação</text></name></question></quiz>',
        extra: {
          'futureOption': {'enabled': true}
        });
    final decoded = PptxQuizDefinition.fromMarker(definition.toMarker());
    expect(decoded.choices, definition.choices);
    expect(decoded.correctIndex, 5);
    expect(decoded.moodleXml, definition.moodleXml);
    final updated = PptxQuizDefinition.fromMarker(
        decoded.copyWith(durationSeconds: 60).toMarker());
    expect(updated.extra['futureOption'], {'enabled': true});
    expect(updated.moodleXml, definition.moodleXml);
  });

  test('question XML embedded in slide executes through the shared parser', () {
    const source = PptxQuizDefinition(
        question: 'Quanto é 2 + 2?',
        choices: ['3', '4', '5', '6', '7'],
        correctIndex: 1);
    final parsed = QuizSlideDocument.questions(source).single;
    expect(parsed.choices, hasLength(5));
    expect(parsed.choices[1].isCorrect, isTrue);
    expect(parsed.text, contains('2 + 2'));
  });

  test(
      'XML import creates ordered slides as one undoable operation and persists',
      () {
    final bus = PresentationCommandBus(PresentationDocument.fromPresentation(
        PresentationData(
            slides: const [SlideData(index: 0, elements: [])],
            slideWidthEmu: 12192000,
            slideHeightEmu: 6858000,
            theme: OOXMLTheme.defaultTheme)));
    final tools = PresentationTools(bus);
    final source =
        File('questoes_erros_incertezas_moodle.xml').readAsStringSync();
    final definitions = QuizSlideDocument.importXml(source);
    final result = tools.call('quiz.importXml',
        {'xml': source, 'index': 1, 'layout': 'questionSlides'});
    expect(result['ok'], true, reason: '$result');
    expect(bus.document.slides, hasLength(definitions.length + 1));
    final decoded = PresentationProjectCodec()
        .decode(PresentationProjectCodec().encode(bus.document));
    for (var i = 0; i < definitions.length; i++) {
      final shape = decoded.slides[i + 1].layers
          .map((layer) => layer.content)
          .whereType<ShapeElement>()
          .firstWhere((shape) =>
              PptxQuizDefinition.fromMarker(shape.altText).question ==
              definitions[i].question);
      expect(PptxQuizDefinition.fromMarker(shape.altText).moodleXml,
          definitions[i].moodleXml);
    }
    bus.undo();
    expect(bus.document.slides, hasLength(1));
    bus.redo();
    expect(bus.document.slides, hasLength(definitions.length + 1));
    bus.dispose();
  });

  test('invalid insertion does not leave a partial slide', () {
    final bus = PresentationCommandBus(PresentationDocument.fromPresentation(
        PresentationData(
            slides: const [SlideData(index: 0, elements: [])],
            slideWidthEmu: 12192000,
            slideHeightEmu: 6858000,
            theme: OOXMLTheme.defaultTheme)));
    final result = PresentationTools(bus)
        .call('quiz.insert', {'marker': 'not a quiz', 'index': 1});
    expect(result['ok'], false);
    expect(bus.document.slides, hasLength(1));
    expect(bus.canUndo, false);
    bus.dispose();
  });
}
