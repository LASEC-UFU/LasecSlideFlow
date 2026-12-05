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

  /// Example shown to people who paste a question as text.
  static const pasteTemplate = '''{
  "type": "multichoice",
  "html": "<p>Enunciado da questão?</p>",
  "choices": [
    {"h": "<p>Alternativa A</p>", "ok": false},
    {"h": "<p>Alternativa B</p>", "ok": true},
    {"h": "<p>Alternativa C</p>", "ok": false},
    {"h": "<p>Alternativa D</p>", "ok": false}
  ]
}''';

  /// Turns pasted text into a Moodle XML `<quiz>` document.
  ///
  /// Accepts Moodle XML (a whole `<quiz>` or a single `<question>`) and the
  /// JSON question data Moodle pages carry (`type`, `html`, `choices` with
  /// `h` and `ok`): one object, a list of objects, or `{"questions": [...]}`.
  /// Fields the slide does not use (`slot`, `page`, `input`, `seq`,
  /// `answer_html`, ...) are ignored.
  static String pastedToXml(String text) {
    final source = text.trim().replaceFirst('﻿', '');
    if (source.isEmpty) {
      throw const FormatException('Cole o texto da questão.');
    }
    if (source.startsWith('<')) {
      final XmlDocument document;
      try {
        document = XmlDocument.parse(source);
      } on XmlException catch (error) {
        throw FormatException('XML inválido: ${error.message}');
      }
      final root = document.rootElement.name.local;
      if (root == 'quiz') return document.toXmlString();
      if (root == 'question') {
        return '<quiz>${document.rootElement.toXmlString()}</quiz>';
      }
      throw const FormatException(
          'O XML deve ter raiz <quiz> ou <question> (exportação Moodle).');
    }
    if (!source.startsWith('{') && !source.startsWith('[')) {
      throw const FormatException(
          'Cole um XML Moodle (<quiz> ou <question>) ou o JSON da questão.');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      throw FormatException('JSON inválido: ${error.message}');
    }
    final items = switch (decoded) {
      {'questions': final List<dynamic> list} => list,
      final List<dynamic> list => list,
      final Map<String, dynamic> one => [one],
      _ => throw const FormatException('JSON sem questões.'),
    };
    if (items.isEmpty) throw const FormatException('JSON sem questões.');
    final b = XmlBuilder();
    b.element('quiz', nest: () {
      for (var i = 0; i < items.length; i++) {
        _jsonQuestion(b, items[i], i + 1);
      }
    });
    return b.buildDocument().toXmlString();
  }

  static void _jsonQuestion(XmlBuilder b, Object? item, int number) {
    final where = 'Questão $number';
    if (item is! Map<String, dynamic>) {
      throw FormatException('$where: esperado um objeto JSON.');
    }
    final type = (item['type'] as String? ?? 'multichoice').trim();
    if (type != 'multichoice' && type != 'truefalse') {
      throw FormatException(
          '$where: tipo "$type" não é aceito colado em JSON; use o XML do Moodle.');
    }
    final html = (item['html'] ?? item['questiontext'] ?? '').toString().trim();
    if (html.isEmpty) {
      throw FormatException('$where: falta "html" (o enunciado).');
    }
    final rawChoices = item['choices'];
    if (rawChoices is! List || rawChoices.length < 2) {
      throw FormatException(
          '$where: "choices" precisa de ao menos 2 alternativas.');
    }
    final choices = <(String, bool)>[];
    for (final choice in rawChoices) {
      if (choice is! Map<String, dynamic>) {
        throw FormatException(
            '$where: cada alternativa é um objeto com "h" e "ok".');
      }
      final text = (choice['h'] ?? choice['html'] ?? choice['text'] ?? '')
          .toString()
          .trim();
      if (text.isEmpty) {
        throw FormatException('$where: alternativa sem texto ("h").');
      }
      choices.add((text, choice['ok'] == true));
    }
    final correct = choices.where((c) => c.$2).length;
    if (correct == 0) {
      throw FormatException(
          '$where: marque a alternativa correta com "ok": true.');
    }
    if (type == 'truefalse' && (choices.length != 2 || correct != 1)) {
      throw FormatException(
          '$where: verdadeiro/falso tem 2 alternativas e 1 correta.');
    }
    final plain = html
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&amp;', '&');
    final name = (item['name'] as String?)?.trim().isNotEmpty == true
        ? (item['name'] as String).trim()
        : _shortName(plain, number);
    final points = item['points'] ?? item['defaultgrade'];
    b.element('question', attributes: {'type': type}, nest: () {
      b.element('name', nest: () => b.element('text', nest: name));
      b.element('questiontext',
          attributes: {'format': 'html'},
          nest: () => b.element('text', nest: html));
      b.element('defaultgrade', nest: '${points is num ? points : 1}');
      if (type == 'multichoice') {
        b.element('single', nest: correct == 1 ? 'true' : 'false');
        b.element('shuffleanswers', nest: '0');
      }
      for (final (text, ok) in choices) {
        final fraction = !ok ? '0' : _fraction(100 / correct);
        b.element('answer',
            attributes: {'fraction': fraction, 'format': 'html'},
            nest: () => b.element('text', nest: text));
      }
    });
  }

  static String _fraction(double value) => value == value.roundToDouble()
      ? '${value.round()}'
      : value.toStringAsFixed(5);

  static String _shortName(String plain, int number) {
    final words = plain.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (words.isEmpty) return 'Questão $number';
    return words.length <= 60 ? words : '${words.substring(0, 57)}...';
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
