import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_definition.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_marker.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_output_validator.dart';

List<String> markers(PresentationData source) => [
      for (final slide in source.slides)
        for (final shape in slide.elements.whereType<ShapeElement>())
          if (PptxQuizMarker.parse(shape.altText ?? '') != null) shape.altText!,
    ];

void main() {
  test('Desktop and PowerPoint share the full embedded Quiz contract', () {
    final input = Platform.environment['QUIZ_PPTX_INPUT'];
    final bytes = Uint8List.fromList(
        File(input ?? 'assets/blank_presentation.pptx').readAsBytesSync());
    final parsed = PptxParser().parse(bytes);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(parsed));
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    if (input == null) {
      const xml =
          '''<quiz><question type="multichoice"><name><text>Interoperabilidade</text></name>
        <questiontext format="html"><text><![CDATA[<p>Questão com imagem <img src="@@PLUGINFILE@@/figura.png" /></p>]]></text>
        <file name="figura.png" path="/" encoding="base64">iVBORw0KGgo=</file></questiontext>
        <single>false</single><defaultgrade>3</defaultgrade>
        <answer fraction="50"><text>A</text><feedback><text>Explicação A</text></feedback></answer>
        <answer fraction="50"><text>B</text></answer><answer fraction="0"><text>C</text></answer>
        <answer fraction="0"><text>D</text></answer><answer fraction="0"><text>E</text></answer>
      </question>
      <question type="essay"><name><text>Segunda questão</text></name>
        <questiontext><text>Explique o resultado.</text></questiontext>
        <defaultgrade>2</defaultgrade><responseformat>editor</responseformat>
      </question></quiz>''';
      final definition = const PptxQuizDefinition(
          question: 'Questão com imagem',
          choices: ['A', 'B', 'C', 'D', 'E'],
          correctIndex: 0,
          points: 3,
          moodleXml: xml,
          studentPassword: 'turma-local',
          durationSeconds: 45,
          startOnFirstResponse: true,
          extra: {
            'pluginOption': {'preserve': true}
          });
      expect(
          tools.call('quiz.insert', {
            'index': 0,
            'marker':
                definition.toMarker(existingDescription: 'Descrição acessível')
          })['ok'],
          true);
      expect(
          tools.call('quiz.insert', {
            'index': 1,
            'marker': const PptxQuizDefinition(
                    mode: 'moodle',
                    question: 'Questionário remoto',
                    moodleBaseUrl: 'https://moodle.exemplo.br',
                    moodleCourseId: 17,
                    moodleQuizId: 42,
                    durationSeconds: 60)
                .toMarker()
          })['ok'],
          true);
    } else {
      final imported = markers(parsed);
      expect(imported, isNotEmpty);
      final expectedPath = Platform.environment['QUIZ_EXPECTED_JSON'];
      if (expectedPath != null) {
        final expected =
            (jsonDecode(File(expectedPath).readAsStringSync()) as List)
                .cast<String>();
        expect(imported.map((m) => m.replaceAll('\r\n', '\n')),
            expected.map((m) => m.replaceAll('\r\n', '\n')));
      }
    }
    final before = markers(PptxParser().parse(
        PptxDocumentWriter().write(original: bytes, document: bus.document)));
    // A Desktop edit must preserve imported XML, plugin options and accessibility.
    final slide = bus.document.slides.firstWhere((s) => s.layers.any((l) =>
        l.content is ShapeElement &&
        PptxQuizMarker.parse((l.content as ShapeElement).altText ?? '') !=
            null));
    final shape = slide.layers
        .firstWhere((l) =>
            l.content is ShapeElement &&
            PptxQuizMarker.parse((l.content as ShapeElement).altText ?? '') !=
                null)
        .content as ShapeElement;
    final definition = PptxQuizDefinition.fromMarker(shape.altText);
    final originalPreview = slide.layers
        .where((layer) => layer.content is ImageElement)
        .map((layer) => layer.content as ImageElement)
        .where((image) => image.altText == 'LazecQuizPreview')
        .single;
    expect(originalPreview.imageBytes, isNotNull);
    final updated = definition.copyWith(
      durationSeconds: 90,
      question: '${definition.question} (preview atualizado)',
    );
    expect(
        tools.call('quiz.configure', {
          'slideId': slide.id,
          'marker': updated.toMarker(existingDescription: shape.altText)
        })['ok'],
        true);
    final refreshedPreview = bus.document.slides
        .singleWhere((entry) => entry.id == slide.id)
        .layers
        .where((layer) => layer.content is ImageElement)
        .map((layer) => layer.content as ImageElement)
        .where((image) => image.altText == 'LazecQuizPreview')
        .single;
    expect(refreshedPreview.imageBytes, isNot(originalPreview.imageBytes));
    final output =
        PptxDocumentWriter().write(original: bytes, document: bus.document);
    PptxOutputValidator()
        .validate(output, expectedSlides: bus.document.slides.length);
    final after = markers(PptxParser().parse(output));
    expect(after.length, before.length);
    final reopened = PptxQuizDefinition.fromMarker(after.first);
    expect(reopened.durationSeconds, 90);
    expect(reopened.question, updated.question);
    expect(reopened.moodleXml, definition.moodleXml);
    expect(reopened.choices, definition.choices);
    expect(reopened.extra['pluginOption'], definition.extra['pluginOption']);
    expect(PptxQuizDefinition.removeMarker(after.first),
        PptxQuizDefinition.removeMarker(shape.altText!));
    for (var i = 1; i < after.length; i++) {
      expect(after[i], before[i]);
    }
    final target = Platform.environment['QUIZ_PPTX_OUTPUT'];
    if (target != null) {
      File(target).writeAsBytesSync(output);
      File('$target.markers.json').writeAsStringSync(jsonEncode(after));
    }
  });
}
