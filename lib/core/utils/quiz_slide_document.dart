import 'dart:convert';
import 'dart:typed_data';
import 'package:xml/xml.dart';
import '../../domain/entities/question_entity.dart';
import 'moodle_xml_quiz_parser.dart';
import 'pptx_quiz_definition.dart';

/// The same embedded document is read by the Desktop, PowerPoint and runtime.
class QuizSlideDocument {
  static PptxQuizDefinition importQuestionnaire(String source,
      {String title = 'Quiz importado'}) {
    final definitions = importXml(source);
    if (definitions.isEmpty) {
      throw const FormatException('O arquivo não contém questões.');
    }
    return definitions.first.copyWith(
        question: title, moodleXml: XmlDocument.parse(source).toXmlString());
  }

  static List<PptxQuizDefinition> importXml(String source) {
    final document = XmlDocument.parse(source);
    if (document.rootElement.name.local != 'quiz') {
      throw const FormatException(
          'Selecione um XML de exportação Moodle com raiz <quiz>.');
    }
    return document.rootElement
        .findElements('question')
        .where((q) => q.getAttribute('type') != 'category')
        .map((q) {
      final xml = '<quiz>${q.toXmlString()}</quiz>';
      final parsed = MoodleXmlQuizParser.parseQuestions(
              Uint8List.fromList(utf8.encode(xml)))
          .single;
      return PptxQuizDefinition(
        question: parsed.text,
        choices: parsed.choices.map((c) => c.text).toList(),
        correctIndex:
            parsed.choices.indexWhere((c) => c.isCorrect).clamp(0, 100000),
        type: parsed.type,
        points:
            (double.tryParse(q.getElement('defaultgrade')?.innerText ?? '') ??
                    1)
                .round(),
        moodleXml: xml,
      );
    }).toList();
  }

  static String toXml(PptxQuizDefinition definition) {
    if (definition.moodleXml.isNotEmpty) return definition.moodleXml;
    final b = XmlBuilder();
    b.element('quiz', nest: () {
      b.element('question', attributes: {
        'type': definition.type == 'match' ? 'matching' : definition.type
      }, nest: () {
        b.element('name',
            nest: () => b.element('text', nest: 'Questão do slide'));
        b.element('questiontext',
            attributes: {'format': 'html'},
            nest: () => b.element('text', nest: definition.question));
        b.element('defaultgrade', nest: '${definition.points}');
        if (definition.type == 'multichoice') b.element('single', nest: 'true');
        for (var i = 0; i < definition.choices.length; i++) {
          if (definition.choices[i].trim().isEmpty) continue;
          b.element('answer',
              attributes: {
                'fraction': i == definition.correctIndex ? '100' : '0',
                'format': 'html'
              },
              nest: () => b.element('text', nest: definition.choices[i]));
        }
      });
    });
    return b.buildDocument().toXmlString();
  }

  static List<QuestionEntity> questions(PptxQuizDefinition definition) {
    if (definition.mode != 'local') {
      throw const FormatException('Esta questão usa autenticação Moodle.');
    }
    return MoodleXmlQuizParser.parseQuestions(
        Uint8List.fromList(utf8.encode(toXml(definition))));
  }
}
