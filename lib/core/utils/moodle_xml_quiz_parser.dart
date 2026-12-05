import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:xml/xml.dart' as xml;

import 'moodle_formula.dart';

import '../../domain/entities/question_entity.dart';
import 'moodle_html_parser.dart'
    show MoodleHtmlParser, ParsedChoice, MatchData, MatchSubQuestion;

class MoodleXmlQuizParser {
  static List<QuestionEntity> parseQuestions(
    Uint8List bytes, {
    String token = '',
    String baseUrl = '',
    void Function(String)? onLog,
  }) {
    final source = _decode(bytes);
    final document = xml.XmlDocument.parse(source);
    final questions = document
        .findAllElements('question')
        .where((q) => q.getAttribute('type') != 'category')
        .toList(growable: false);

    final result = <QuestionEntity>[];
    for (var i = 0; i < questions.length; i++) {
      final node = questions[i];
      final slot = i + 1;
      final xmlType = node.getAttribute('type')?.trim() ?? 'unknown';
      final type = _normalizeType(xmlType);
      final questionName = _childText(node, 'name');
      final dataset = _datasetValues(node);
      final questionText =
          _substitute(_formattedText(node, 'questiontext'), dataset);
      final feedback =
          _substitute(_formattedText(node, 'generalfeedback'), dataset);
      final prompt = questionText;
      final random = Random(_seed(node));
      final cloze = type == 'multianswer'
          ? _parseClozePrompt(prompt, 'q0:$slot', random)
          : null;
      final units = _unitsDisplay(node, type, slot);
      final dd = type == 'ddimageortext' || type == 'ddmarker'
          ? _DdImage.parse(node, type, 'q0:$slot', random)
          : null;
      final html = _buildAttemptHtml(
        node,
        type: type,
        slot: slot,
        dataset: dataset,
        random: random,
        clozePrompt: cloze?.prompt,
        clozeControls: cloze?.controls ?? '',
      );

      final parsed = MoodleHtmlParser.parse(
        html: html,
        attemptId: 0,
        slot: slot,
        token: token,
        baseUrl: baseUrl,
      );

      final rightAnswerHtml =
          cloze?.rightAnswerHtml ?? _rightAnswerHtml(node, type);
      var question = QuestionEntity(
        slot: parsed.slot,
        page: i,
        text: parsed.text.isNotEmpty ? parsed.text : questionName,
        htmlText: parsed.htmlText.isNotEmpty ? parsed.htmlText : questionText,
        displayHtml:
            parsed.displayHtml.isNotEmpty ? parsed.displayHtml : questionText,
        choices: _markCorrectChoices(parsed.choices, node, type),
        imageUrls: parsed.imageUrls,
        inputBaseName: parsed.inputBaseName,
        seqCheck: parsed.seqCheck,
        type: type,
        grading: {
          'caseSensitive': _childText(node, 'usecase') == '1',
          'multiple': _isMultiple(node, type),
          'points': double.tryParse(_childText(node, 'defaultgrade')) ?? 1,
          'gapAnswers': {
            for (final match
                in RegExp(r'\[\[(\d+)\]\]').allMatches(questionText))
              'q0:${slot}_p${match.group(1)}': match.group(1),
          },
          'answers': [
            for (final answer in node.findElements('answer'))
              _gradingAnswer(answer, type, dataset),
          ],
          if (type == 'numerical' ||
              type == 'calculated' ||
              type == 'calculatedsimple') ...{
            'units': [
              for (final unit in node.findAllElements('unit'))
                {
                  'name': _childText(unit, 'unit_name'),
                  'multiplier':
                      double.tryParse(_childText(unit, 'multiplier')) ?? 1,
                }
            ],
            'unitGradingType':
                int.tryParse(_childText(node, 'unitgradingtype')) ?? 0,
            'unitPenalty':
                double.tryParse(_childText(node, 'unitpenalty')) ?? 0,
          },
          if (type == 'gapselect' || type == 'ddwtos')
            'gapChoices': _dragItems(node),
          if (type == 'match') 'matchRight': _matchRight(node, slot),
          if (_combinedFeedback(node, dataset).isNotEmpty)
            'combinedFeedback': _combinedFeedback(node, dataset),
          if (units != null) ...{
            'unitInput': units['name'],
            'unitsLeft': units['left'],
          },
          if (dd != null) ...dd.grading,
          if (type == 'ordering') 'orderingGrading': _orderingGradingType(node),
          if (cloze != null) 'clozeParts': cloze.parts,
        },
        display: {
          if (type == 'ddwtos') 'dragItems': _dragItems(node),
          if (cloze != null)
            'clozeLayouts': {
              for (final part in cloze.parts)
                for (final name in part['names'] as List)
                  '$name': part['layout'],
            },
          if (units != null) 'units': units,
          if (type == 'ordering') 'ordering': _orderingDisplay(node),
          if (dd != null) 'dd': dd.display,
        },
        generalFeedback: feedback,
        rightAnswerHtml: rightAnswerHtml,
        answerControls: parsed.answerControls,
        answerInputName: parsed.answerInputName,
        matchData: _matchDataWithCorrectValues(parsed.matchData, node, slot),
        gapInputData: parsed.gapInputData,
        ddMarkerData: parsed.ddMarkerData,
      );

      onLog?.call(
        '  -> XML slot=$slot tipo=$type "${questionName.isEmpty ? question.text : questionName}"',
      );
      result.add(question);
    }
    return result;
  }

  static String _decode(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3));
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  static String _normalizeType(String type) {
    return switch (type) {
      'matching' => 'match',
      // Moodle XML export writes multianswer (embedded answers) as "cloze".
      'cloze' => 'multianswer',
      'truefalse' => 'truefalse',
      'calculatedmulti' => 'calculatedmulti',
      'calculatedsimple' => 'calculatedsimple',
      _ => type,
    };
  }

  static String _buildAttemptHtml(
    xml.XmlElement question, {
    required String type,
    required int slot,
    required Map<String, double> dataset,
    required Random random,
    String? clozePrompt,
    String clozeControls = '',
  }) {
    final qName = 'q0:$slot';
    final prompt =
        _substitute(_formattedText(question, 'questiontext'), dataset);
    final body = switch (type) {
      'multichoice' ||
      'truefalse' ||
      'calculatedmulti' =>
        _multichoiceHtml(question, qName, type, dataset, random),
      'match' => _matchHtml(question, qName, random),
      'gapselect' => '',
      'ddwtos' => '',
      'ordering' => _orderingHtml(question, qName, random),
      'description' => '',
      'essay' => '<textarea name="${qName}_answer"></textarea>',
      'multianswer' => clozeControls,
      'shortanswer' => '<input type="text" name="${qName}_answer" />',
      'numerical' ||
      'calculated' ||
      'calculatedsimple' =>
        '<input type="number" name="${qName}_answer" />',
      _ => _genericAnswerHtml(question, qName),
    };

    final qtext = (type == 'gapselect' || type == 'ddwtos')
        ? _gapPromptWithSelects(question, qName, prompt, type, random)
        : clozePrompt ?? prompt;
    return '''
<div class="que $type immediatefeedback notyetanswered">
  <div class="formulation">
    <input type="hidden" name="$qName:sequencecheck" value="1" />
    <div class="qtext">$qtext</div>
    <div class="ablock">$body</div>
  </div>
</div>
''';
  }

  static _ParsedCloze? _parseClozePrompt(
      String prompt, String qName, Random random) {
    final parts = <Map<String, dynamic>>[];
    final controls = StringBuffer();
    final solutions = <String>[];
    var answerIndex = 0;
    var recognized = 0;
    final transformed = prompt.replaceAllMapped(RegExp(r'\{([^{}]*)\}'), (m) {
      final source = m.group(1) ?? '';
      final firstColon = source.indexOf(':');
      if (firstColon < 0) return m.group(0)!;
      final remaining = source.substring(firstColon + 1);
      final secondColon = remaining.indexOf(':');
      if (secondColon < 0) return m.group(0)!;
      final weight =
          double.tryParse(source.substring(0, firstColon).trim()) ?? 1;
      final rawType = remaining.substring(0, secondColon).trim().toUpperCase();
      final rawAnswers = remaining.substring(secondColon + 1);
      final kind = switch (rawType) {
        'MULTICHOICE' ||
        'MC' ||
        'MULTICHOICE_S' ||
        'MCS' ||
        'MULTICHOICE_V' ||
        'MCV' ||
        'MULTICHOICE_H' ||
        'MCH' ||
        'MULTICHOICE_VS' ||
        'MCVS' ||
        'MULTICHOICE_HS' ||
        'MCHS' =>
          'select',
        'MULTIRESPONSE' ||
        'MR' ||
        'MULTIRESPONSE_S' ||
        'MRS' ||
        'MULTIRESPONSE_H' ||
        'MRH' ||
        'MULTIRESPONSE_HS' ||
        'MRHS' =>
          'checkbox',
        'SHORTANSWER' || 'SA' || 'SHORTANSWER_C' || 'SAC' => 'text',
        'NUMERICAL' || 'NM' => 'number',
        _ => null,
      };
      // Keep unsupported/plugin subtypes visible in the original Moodle syntax.
      if (kind == null) {
        answerIndex++;
        return m.group(0)!;
      }

      recognized++;
      answerIndex++;
      final number = answerIndex;
      final weightValue = weight > 0 ? weight : 1.0;
      final answers = _parseClozeAnswers(rawAnswers, kind);
      if (answers.isEmpty) return m.group(0)!;
      final input = '${qName}_sub$number';
      final fields = <String>[];
      final values = <Map<String, dynamic>>[];
      String replacement;

      // MULTICHOICE_S, MULTIRESPONSE_HS etc.: answers in random order.
      final shuffled =
          rawType.endsWith('S') && (kind == 'select' || kind == 'checkbox');
      List<int> order() {
        final list = List<int>.generate(answers.length, (i) => i);
        if (shuffled) list.shuffle(random);
        return list;
      }

      if (kind == 'select') {
        for (var i = 0; i < answers.length; i++) {
          values.add({...answers[i], 'value': '${i + 1}'});
        }
        final options = [for (final i in order()) values[i]]
            .map((answer) =>
                '<option value="${answer['value']}">${_escape('${answer['text']}')}</option>')
            .join();
        replacement =
            '<select name="$input"><option value="0"></option>$options</select>';
        fields.add(input);
      } else if (kind == 'checkbox') {
        // MULTIRESPONSE: the check boxes sit where the part is in the text.
        final boxes = StringBuffer();
        for (final i in order()) {
          final name = '${input}_choice$i';
          fields.add(name);
          values.add({...answers[i], 'name': name, 'value': '1'});
          final labelId = 'cloze_${qName.replaceAll(':', '_')}_${number}_$i';
          boxes.write(
              '<span class="cloze-answer"><span id="${labelId}_label" data-region="answer-label">${_escape('${answers[i]['text']}')}</span><input type="checkbox" name="$name" value="1" aria-labelledby="${labelId}_label" /></span>');
        }
        replacement = '<span class="cloze-multi">$boxes</span>';
      } else {
        values.addAll(answers);
        replacement = '<input type="$kind" name="$input" />';
        fields.add(input);
      }

      final correctAnswers = values
          .where(
              (answer) => ((answer['fraction'] as num?)?.toDouble() ?? 0) > 0)
          .map((answer) => '${answer['text']}')
          .where((answer) => answer.trim().isNotEmpty)
          .toList();
      if (correctAnswers.isNotEmpty) {
        solutions.add(
            '<li><strong>$number.</strong> ${correctAnswers.map(_escape).join(' / ')}</li>');
      }

      parts.add({
        'kind': kind,
        'weight': weightValue,
        'names': fields,
        'answers': values,
        'caseSensitive': rawType == 'SHORTANSWER_C' || rawType == 'SAC',
        // MULTICHOICE_V/_H: radio buttons, one per line or side by side
        // (plain MULTICHOICE is a drop-down menu).
        // MULTIRESPONSE is one box per line, _H side by side.
        'layout': switch (rawType) {
          'MULTICHOICE_V' || 'MCV' || 'MULTICHOICE_VS' || 'MCVS' => 'vertical',
          'MULTICHOICE_H' ||
          'MCH' ||
          'MULTICHOICE_HS' ||
          'MCHS' =>
            'horizontal',
          'MULTIRESPONSE_H' ||
          'MRH' ||
          'MULTIRESPONSE_HS' ||
          'MRHS' =>
            'horizontal',
          'MULTIRESPONSE' || 'MR' || 'MULTIRESPONSE_S' || 'MRS' => 'vertical',
          _ => kind == 'select' ? 'dropdown' : 'inline',
        },
      });
      return replacement;
    });
    if (recognized == 0) return null;
    final answerHtml = solutions.isEmpty
        ? ''
        : '<div class="rightanswer">${solutions.join()}</div>';
    return _ParsedCloze(transformed, controls.toString(), parts, answerHtml);
  }

  static List<Map<String, dynamic>> _parseClozeAnswers(
      String source, String kind) {
    final result = <Map<String, dynamic>>[];
    for (final raw in _splitCloze(source, '~')) {
      final feedbackAt = _firstUnescaped(raw, '#');
      var answer = (feedbackAt < 0 ? raw : raw.substring(0, feedbackAt)).trim();
      final feedback =
          feedbackAt < 0 ? '' : _unescapeCloze(raw.substring(feedbackAt + 1));
      var fraction = 0.0;
      if (answer.startsWith('=')) {
        fraction = 1;
        answer = answer.substring(1);
      } else {
        final percent = RegExp(r'^%(-?\d+(?:\.\d+)?)%').firstMatch(answer);
        if (percent != null) {
          fraction = (double.tryParse(percent.group(1) ?? '') ?? 0) / 100;
          answer = answer.substring(percent.end);
        } else if (answer.startsWith('*')) {
          answer = '*';
        }
      }
      answer = _unescapeCloze(answer.trim());
      var tolerance = 0.0;
      if (kind == 'number') {
        final separator = answer.lastIndexOf(':');
        if (separator >= 0) {
          tolerance = double.tryParse(answer.substring(separator + 1)) ?? 0;
          answer = answer.substring(0, separator).trim();
        }
      }
      if (answer.isEmpty) continue;
      result.add({
        'text': answer,
        'fraction': fraction,
        if (kind == 'number') 'tolerance': tolerance,
        if (feedback.trim().isNotEmpty) 'feedback': feedback.trim(),
      });
    }
    return result;
  }

  static List<String> _splitCloze(String source, String separator) {
    final result = <String>[];
    final buffer = StringBuffer();
    var escaped = false;
    for (final char in source.split('')) {
      if (escaped) {
        buffer.write('\\$char');
        escaped = false;
      } else if (char == r'\') {
        escaped = true;
      } else if (char == separator) {
        result.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(char);
      }
    }
    if (escaped) buffer.write(r'\');
    result.add(buffer.toString());
    return result;
  }

  static int _firstUnescaped(String source, String target) {
    var escaped = false;
    for (var i = 0; i < source.length; i++) {
      if (escaped) {
        escaped = false;
      } else if (source[i] == r'\') {
        escaped = true;
      } else if (source[i] == target) {
        return i;
      }
    }
    return -1;
  }

  static String _unescapeCloze(String source) =>
      source.replaceAllMapped(RegExp(r'\\([{}~#:\\])'), (m) => m.group(1)!);

  /// Choices keep their XML index as value (grading uses it); only the
  /// display order changes when the question asks for shuffling.
  static String _multichoiceHtml(xml.XmlElement question, String qName,
      String type, Map<String, double> dataset, Random random) {
    final answers = question.findElements('answer').toList(growable: false);
    final multiple = _isMultiple(question, type);
    final order = List<int>.generate(answers.length, (i) => i);
    if (type == 'truefalse') {
      // Moodle always shows True, then False.
      order.sort((a, b) =>
          _trueFalseRank(answers[a]).compareTo(_trueFalseRank(answers[b])));
    } else if (_flag(question, 'shuffleanswers')) {
      order.shuffle(random);
    }
    final numbering = type == 'truefalse'
        ? 'none'
        : _childText(question, 'answernumbering').isEmpty
            ? 'abc'
            : _childText(question, 'answernumbering');
    final buffer = StringBuffer('<div class="answer">');
    for (var position = 0; position < order.length; position++) {
      final i = order[position];
      final id = '${qName.replaceAll(':', '_')}_answer$i';
      final number = _answerNumber(numbering, position);
      final label = type == 'truefalse'
          ? _trueFalseLabel(answers[i])
          : _substitute(_textElement(answers[i]), dataset);
      buffer.write('''
<div class="r$position">
  <input type="${multiple ? 'checkbox' : 'radio'}" name="${qName}_${multiple ? 'choice$i' : 'answer'}" value="${multiple ? '1' : i}" id="$id" />
  <label for="$id">${number.isEmpty ? '' : '<span class="answernumber">$number </span>'}$label</label>
</div>
''');
    }
    buffer.write('</div>');
    return buffer.toString();
  }

  static bool _isMultiple(xml.XmlElement question, String type) {
    if (type == 'truefalse') return false;
    final single = _childText(question, 'single').toLowerCase();
    // calculatedmulti writes 0/1, multichoice writes true/false.
    return single == 'false' || (type == 'calculatedmulti' && single == '0');
  }

  static bool _flag(xml.XmlElement question, String name) {
    final value = _childText(question, name).toLowerCase();
    return value == '1' || value == 'true';
  }

  static int _trueFalseRank(xml.XmlElement answer) =>
      _textElement(answer).trim().toLowerCase() == 'false' ? 1 : 0;

  static String _trueFalseLabel(xml.XmlElement answer) {
    final text = _textElement(answer).trim();
    return switch (text.toLowerCase()) {
      'true' => 'Verdadeiro',
      'false' => 'Falso',
      _ => text,
    };
  }

  /// Moodle's answernumbering styles: abc, ABCD, 123, iii, IIII, none.
  static String _answerNumber(String style, int index) => switch (style) {
        'none' => '',
        'ABCD' => '${_letter(index)}.',
        '123' => '${index + 1}.',
        'iii' => '${_roman(index + 1).toLowerCase()}.',
        'IIII' => '${_roman(index + 1)}.',
        _ => '${_letter(index).toLowerCase()}.',
      };

  static String _roman(int value) {
    const numerals = [
      (1000, 'M'),
      (900, 'CM'),
      (500, 'D'),
      (400, 'CD'),
      (100, 'C'),
      (90, 'XC'),
      (50, 'L'),
      (40, 'XL'),
      (10, 'X'),
      (9, 'IX'),
      (5, 'V'),
      (4, 'IV'),
      (1, 'I'),
    ];
    var rest = value;
    final buffer = StringBuffer();
    for (final (amount, numeral) in numerals) {
      while (rest >= amount) {
        buffer.write(numeral);
        rest -= amount;
      }
    }
    return buffer.toString();
  }

  static String _matchHtml(
      xml.XmlElement question, String qName, Random random) {
    final subs = question.findElements('subquestion').toList(growable: false);
    final options = _matchOptions(question);
    final stems = [
      for (var i = 0; i < subs.length; i++)
        if (_textElement(subs[i]).trim().isNotEmpty) i
    ];
    if (_flag(question, 'shuffleanswers')) stems.shuffle(random);
    final buffer = StringBuffer('<table class="answer"><tbody>');
    for (final i in stems) {
      buffer.write('<tr><td class="text">${_textElement(subs[i])}</td>');
      buffer.write('<td class="control"><select name="${qName}_sub$i">');
      buffer.write('<option value="0">Escolher...</option>');
      for (var j = 0; j < options.length; j++) {
        buffer
            .write('<option value="${j + 1}">${_escape(options[j])}</option>');
      }
      buffer.write('</select></td></tr>');
    }
    buffer.write('</tbody></table>');
    return buffer.toString();
  }

  /// Distinct answers (Moodle merges identical ones), in a fixed
  /// alphabetical order so the list never mirrors the stem order.
  static List<String> _matchOptions(xml.XmlElement question) {
    final options = <String>[];
    for (final sub in question.findElements('subquestion')) {
      final answer = _childText(sub, 'answer').trim();
      if (answer.isNotEmpty && !options.contains(answer)) options.add(answer);
    }
    options.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return options;
  }

  static Map<String, String> _matchRight(xml.XmlElement question, int slot) {
    final options = _matchOptions(question);
    final subs = question.findElements('subquestion').toList();
    return {
      for (var i = 0; i < subs.length; i++)
        if (_textElement(subs[i]).trim().isNotEmpty)
          'q0:${slot}_sub$i':
              '${options.indexOf(_childText(subs[i], 'answer').trim()) + 1}',
    };
  }

  /// Each gap offers the choices of its group, like Moodle. Equal texts in
  /// a group are shown once (Moodle treats them as the same answer), and
  /// the order is shuffled when the question asks for it.
  static String _gapPromptWithSelects(xml.XmlElement question, String qName,
      String prompt, String type, Random random) {
    final options = _gapOptions(question);
    final shuffle = _flag(question, 'shuffleanswers');
    final byGroup = <int, List<_GapOption>>{};
    for (final option in options) {
      final group = byGroup.putIfAbsent(option.group, () => []);
      if (!group.any((o) => o.text == option.text)) group.add(option);
    }
    if (shuffle) {
      for (final group in byGroup.values) {
        group.shuffle(random);
      }
    }
    return prompt.replaceAllMapped(RegExp(r'\[\[(\d+)\]\]'), (match) {
      final gap = int.tryParse(match.group(1) ?? '') ?? 1;
      final target = options.where((o) => o.index == gap).firstOrNull;
      final groupOptions = byGroup[target?.group ?? 1] ?? const <_GapOption>[];
      final visibleOptions = groupOptions.isEmpty ? options : groupOptions;
      final buffer = StringBuffer('<select name="${qName}_p$gap">');
      buffer.write('<option value="0"></option>');
      for (final option in visibleOptions) {
        buffer.write(
          '<option value="${option.index}">${_escape(option.text)}</option>',
        );
      }
      buffer.write('</select>');
      return buffer.toString();
    });
  }

  /// Items are listed in a shuffled order that is never the right one; the
  /// control of item i (its XML position) holds the position it is given.
  static String _orderingHtml(
      xml.XmlElement question, String qName, Random random) {
    final answers = question.findElements('answer').toList(growable: false);
    final labels = answers.map(_answerText).toList(growable: false);
    final order = _orderingSubset(question, labels.length, random)
      ..shuffle(random);
    if (order.length > 1 &&
        order.indexed.every((entry) => entry.$1 == entry.$2)) {
      order.add(order.removeAt(0));
    }
    final buffer = StringBuffer('<table class="answer ordering"><tbody>');
    for (final i in order) {
      buffer.write('<tr>');
      buffer.write('<td class="text">${labels[i]}</td>');
      buffer.write('<td class="control"><select name="${qName}_answer$i">');
      buffer.write('<option value="0"></option>');
      for (var j = 0; j < order.length; j++) {
        buffer.write('<option value="${j + 1}">${j + 1}</option>');
      }
      buffer.write('</select></td>');
      buffer.write('</tr>');
    }
    buffer.write('</tbody></table>');
    return buffer.toString();
  }

  static String _genericAnswerHtml(xml.XmlElement question, String qName) {
    if (question.findElements('answer').isEmpty) return '';
    return '<input type="text" name="${qName}_answer" />';
  }

  static List<ParsedChoice> _markCorrectChoices(
    List<ParsedChoice> choices,
    xml.XmlElement question,
    String type,
  ) {
    if (!(type == 'multichoice' ||
        type == 'truefalse' ||
        type == 'calculatedmulti')) {
      return choices;
    }
    final answers = question.findElements('answer').toList(growable: false);
    return choices.map((choice) {
      final index = int.tryParse(choice.value);
      final correct = index != null &&
          index >= 0 &&
          index < answers.length &&
          ((double.tryParse(answers[index].getAttribute('fraction') ?? '') ??
                  0) >
              0);
      return ParsedChoice(
        value: choice.value,
        text: choice.text,
        htmlText: choice.htmlText,
        isCorrect: correct,
      );
    }).toList(growable: false);
  }

  static MatchData? _matchDataWithCorrectValues(
      MatchData? data, xml.XmlElement question, int slot) {
    if (data == null) return null;
    final right = _matchRight(question, slot);
    return MatchData(subQuestions: [
      for (final sub in data.subQuestions)
        MatchSubQuestion(
          text: sub.text,
          htmlText: sub.htmlText,
          inputName: sub.inputName,
          correctValue: right[sub.inputName],
        )
    ], options: data.options);
  }

  static Map<String, dynamic> _gradingAnswer(
      xml.XmlElement answer, String type, Map<String, double> dataset) {
    final text = _textElement(answer);
    final calculated = type == 'calculated' || type == 'calculatedsimple';
    double? value;
    if (calculated) {
      try {
        value = MoodleFormula.evaluate(
            text.replaceAll(RegExp(r'<[^>]*>'), ''), dataset);
      } on FormatException {
        value = null;
      }
    }
    return {
      'text': calculated
          ? (value == null ? text : MoodleFormula.format(value))
          : _substitute(text, dataset),
      // Moodle XML writes answer grades as percentages (100, 50, -33.333).
      'fraction': type == 'ordering'
          ? 0.0
          : (double.tryParse(answer.getAttribute('fraction') ?? '') ?? 0) / 100,
      'tolerance': double.tryParse(_childText(answer, 'tolerance')) ?? 0,
      if (_formattedText(answer, 'feedback').isNotEmpty)
        'feedback': _substitute(_formattedText(answer, 'feedback'), dataset),
      if (calculated)
        'toleranceType': int.tryParse(_childText(answer, 'tolerancetype')) ?? 1,
      if (value != null) 'value': value,
    };
  }

  /// Moodle ordering grading types, from the XML text constant or the older
  /// numeric code.
  static String _orderingGradingType(xml.XmlElement question) {
    final raw = _childText(question, 'gradingtype').trim().toUpperCase();
    return switch (raw) {
      '-1' || 'ALL_OR_NOTHING' => 'ALL_OR_NOTHING',
      '0' || 'ABSOLUTE_POSITION' => 'ABSOLUTE_POSITION',
      '1' || 'RELATIVE_NEXT_EXCLUDE_LAST' => 'RELATIVE_NEXT_EXCLUDE_LAST',
      '2' || 'RELATIVE_NEXT_INCLUDE_LAST' => 'RELATIVE_NEXT_INCLUDE_LAST',
      '3' ||
      'RELATIVE_ONE_PREVIOUS_AND_NEXT' =>
        'RELATIVE_ONE_PREVIOUS_AND_NEXT',
      '4' ||
      'RELATIVE_ALL_PREVIOUS_AND_NEXT' =>
        'RELATIVE_ALL_PREVIOUS_AND_NEXT',
      '5' || 'LONGEST_ORDERED_SUBSET' => 'LONGEST_ORDERED_SUBSET',
      '6' || 'LONGEST_CONTIGUOUS_SUBSET' => 'LONGEST_CONTIGUOUS_SUBSET',
      '7' || 'RELATIVE_TO_CORRECT' => 'RELATIVE_TO_CORRECT',
      _ => 'ABSOLUTE_POSITION',
    };
  }

  /// Stable per question, so every device shows the same shuffled order.
  static int _seed(xml.XmlElement question) {
    var hash = 0x811C9DC5;
    for (final unit in question.toXmlString().codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0x7FFFFFFF;
    }
    return hash;
  }

  static String _rightAnswerHtml(xml.XmlElement question, String type) {
    final pieces = <String>[];
    if (type == 'match') {
      for (final sub in question.findElements('subquestion')) {
        final left = _textElement(sub);
        final right = _childText(sub, 'answer');
        if (left.trim().isNotEmpty && right.trim().isNotEmpty) {
          pieces.add('$left &rarr; ${_escape(right)}');
        }
      }
    } else if (type == 'gapselect' || type == 'ddwtos') {
      final options = _gapOptions(question);
      final gapCount = _gapCount(question);
      for (var i = 1; i <= gapCount; i++) {
        final option = options.firstWhere(
          (o) => o.index == i,
          orElse: () => _GapOption(index: 0, group: 0, text: ''),
        );
        if (option.text.isNotEmpty) pieces.add('[$i] ${_escape(option.text)}');
      }
    } else if (type == 'ordering') {
      pieces.addAll(question.findElements('answer').map(_answerText));
    } else {
      pieces.addAll(question.findElements('answer').where((answer) {
        return (double.tryParse(answer.getAttribute('fraction') ?? '') ?? 0) >
            0;
      }).map(_answerText));
    }
    if (pieces.isEmpty) return '';
    return '<div class="rightanswer">${pieces.join('<br />')}</div>';
  }

  static List<_GapOption> _gapOptions(xml.XmlElement question) {
    final raw = <xml.XmlElement>[
      ...question.findElements('selectoption'),
      ...question.findElements('dragbox'),
    ];
    final result = <_GapOption>[];
    for (var i = 0; i < raw.length; i++) {
      final group = int.tryParse(_childText(raw[i], 'group')) ?? 1;
      final no = int.tryParse(_childText(raw[i], 'no')) ?? (i + 1);
      result.add(_GapOption(
        index: no,
        group: group,
        text: _textElement(raw[i]),
        infinite: raw[i].findElements('infinite').isNotEmpty,
      ));
    }
    return result;
  }

  static int _gapCount(xml.XmlElement question) {
    final prompt = _formattedText(question, 'questiontext');
    final matches = RegExp(r'\[\[(\d+)\]\]').allMatches(prompt).toList();
    if (matches.isEmpty) return 0;
    return matches
        .map((m) => int.tryParse(m.group(1) ?? '') ?? 0)
        .fold<int>(0, max);
  }

  /// Values of dataset item 1 for every variable of a calculated question
  /// (the live quiz shows one variant to the whole class).
  static Map<String, double> _datasetValues(xml.XmlElement question) {
    final values = <String, double>{};
    for (final def in question.findAllElements('dataset_definition')) {
      final name = _childText(def, 'name');
      if (name.isEmpty) continue;
      final items = def.findAllElements('dataset_item').toList()
        ..sort((a, b) => (int.tryParse(_childText(a, 'number')) ?? 0)
            .compareTo(int.tryParse(_childText(b, 'number')) ?? 0));
      for (final item in items) {
        final value =
            double.tryParse(_childText(item, 'value').replaceAll(',', '.'));
        if (value != null) {
          values[name] = value;
          break;
        }
      }
    }
    return values;
  }

  /// Replaces `{name}` with dataset values and evaluates `{=formula}`.
  static String _substitute(String html, Map<String, double> values) {
    if (values.isEmpty || !html.contains('{')) return html;
    var result = html.replaceAllMapped(
        RegExp(r'\{=([^{}]*(?:\{[^{}]*\}[^{}]*)*)\}'), (match) {
      try {
        return MoodleFormula.format(MoodleFormula.evaluate(
            match[1]!.replaceAll(RegExp(r'<[^>]*>'), ''), values));
      } on FormatException {
        return match[0]!;
      }
    });
    for (final entry in values.entries) {
      result = result.replaceAll(
          '{${entry.key}}', MoodleFormula.format(entry.value));
    }
    return result;
  }

  static String _formattedText(xml.XmlElement parent, String childName) {
    final child = parent.findElements(childName).firstOrNull;
    if (child == null) return '';
    return _textElement(child);
  }

  static String _textElement(xml.XmlElement parent) {
    final text = parent.findElements('text').firstOrNull;
    if (text == null) return '';
    var html = text.innerText.trim();
    for (final file in parent.findElements('file')) {
      final name = file.getAttribute('name');
      if (name == null || file.getAttribute('encoding') != 'base64') continue;
      final extension = name.split('.').last.toLowerCase();
      final mime = switch (extension) {
        'png' => 'image/png',
        'jpg' || 'jpeg' => 'image/jpeg',
        'gif' => 'image/gif',
        'webp' => 'image/webp',
        'svg' => 'image/svg+xml',
        _ => 'application/octet-stream',
      };
      final payload = file.innerText.replaceAll(RegExp(r'\s'), '');
      try {
        base64Decode(payload);
      } on FormatException {
        continue;
      }
      final path = file.getAttribute('path') ?? '/';
      final relative =
          '${path.startsWith('/') ? path.substring(1) : path}$name';
      final uri = 'data:$mime;base64,$payload';
      html = html
          .replaceAll('@@PLUGINFILE@@/${Uri.encodeFull(relative)}', uri)
          .replaceAll('@@PLUGINFILE@@/$relative', uri);
    }
    return html;
  }

  static String _childText(xml.XmlElement parent, String childName) {
    final child = parent.findElements(childName).firstOrNull;
    if (child == null) return '';
    return _textElement(child).isNotEmpty
        ? _textElement(child)
        : child.innerText.trim();
  }

  static String _answerText(xml.XmlElement answer) => _textElement(answer);

  static String _letter(int index) {
    const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    return letters[min(index, letters.length - 1)];
  }

  /// Items the student orders. Moodle's "Item selection type": all items,
  /// a random subset or a contiguous run, of "selectcount" items (at least
  /// 2). The right order of a subset is the items' order in the XML.
  static List<int> _orderingSubset(
      xml.XmlElement question, int total, Random random) {
    final all = List<int>.generate(total, (i) => i);
    final type = _childText(question, 'selecttype').toUpperCase();
    final count = int.tryParse(_childText(question, 'selectcount')) ?? 0;
    if (count < 2 || count >= total) return all;
    if (type == 'RANDOM' || type == '1' || type == 'SELECT_RANDOM') {
      return (List.of(all)..shuffle(random)).take(count).toList()..sort();
    }
    if (type == 'CONTIGUOUS' || type == '2' || type == 'SELECT_CONTIGUOUS') {
      final start = random.nextInt(total - count + 1);
      return all.sublist(start, start + count);
    }
    return all;
  }

  static Map<String, dynamic> _orderingDisplay(xml.XmlElement question) => {
        'numbering': _childText(question, 'numberingstyle').isEmpty
            ? 'none'
            : _childText(question, 'numberingstyle'),
        'layout':
            _childText(question, 'layouttype').toUpperCase() == 'HORIZONTAL'
                ? 'horizontal'
                : 'vertical',
      };

  /// Drag items of ddwtos/gapselect by number: text, group and "infinite".
  /// Not secret: Moodle shows all of them to the student.
  static Map<String, dynamic> _dragItems(xml.XmlElement question) => {
        for (final option in _gapOptions(question))
          '${option.index}': {
            'text': option.text,
            'group': option.group,
            if (option.infinite) 'infinite': true,
          },
      };

  /// Combined feedback (multichoice, match, gaps, ordering, dd...): shown
  /// for a correct, partially correct or incorrect response.
  static Map<String, String> _combinedFeedback(
      xml.XmlElement question, Map<String, double> dataset) {
    final result = <String, String>{};
    for (final (key, element) in const [
      ('correct', 'correctfeedback'),
      ('partial', 'partiallycorrectfeedback'),
      ('incorrect', 'incorrectfeedback'),
    ]) {
      final text = _substitute(_formattedText(question, element), dataset);
      if (text.replaceAll(RegExp(r'<[^>]*>'), '').trim().isNotEmpty) {
        result[key] = text;
      }
    }
    return result;
  }

  /// Numerical units chosen from radio buttons (showunits 1) or a menu (2),
  /// left or right of the number (unitsleft). With 0 the unit is typed with
  /// the number; with 3 there is no unit. Moodle's qtype_numerical.
  static Map<String, dynamic>? _unitsDisplay(
      xml.XmlElement question, String type, int slot) {
    if (type != 'numerical' &&
        type != 'calculated' &&
        type != 'calculatedsimple') {
      return null;
    }
    final names = [
      for (final unit in question.findAllElements('unit'))
        if (_childText(unit, 'unit_name').trim().isNotEmpty)
          _childText(unit, 'unit_name').trim(),
    ];
    final style = switch (int.tryParse(_childText(question, 'showunits'))) {
      1 => 'radio',
      2 => 'select',
      _ => null,
    };
    if (names.isEmpty || style == null) return null;
    return {
      'style': style,
      'left': _childText(question, 'unitsleft') == '1',
      'name': 'q0:${slot}_unit',
      'options': names,
    };
  }

  static String _escape(String value) => const HtmlEscape().convert(value);
}

class _GapOption {
  final int index;
  final int group;
  final String text;

  /// ddwtos: the item can be placed any number of times.
  final bool infinite;

  const _GapOption({
    required this.index,
    required this.group,
    required this.text,
    this.infinite = false,
  });
}

class _ParsedCloze {
  final String prompt;
  final String controls;
  final List<Map<String, dynamic>> parts;
  final String rightAnswerHtml;

  const _ParsedCloze(
      this.prompt, this.controls, this.parts, this.rightAnswerHtml);
}

/// Drag and drop onto image (ddimageortext) and drag markers (ddmarker).
///
/// [display] goes to the students: background image, drag items and, for
/// ddimageortext, where the drop zones are. [grading] stays with the
/// teacher: which item belongs in each zone, and the ddmarker zone shapes.
class _DdImage {
  final Map<String, dynamic> display;
  final Map<String, dynamic> grading;

  const _DdImage(this.display, this.grading);

  static _DdImage? parse(
      xml.XmlElement question, String type, String qName, Random random) {
    final background = _imageFile(question.findElements('file').firstOrNull);
    if (background == null) return null;
    final shuffle = MoodleXmlQuizParser._flag(question, 'shuffleanswers');
    final drags = question.findElements('drag').toList();
    final drops = question.findElements('drop').toList();
    int number(xml.XmlElement e, String name, int fallback) =>
        int.tryParse(MoodleXmlQuizParser._childText(e, name)) ?? fallback;
    String text(xml.XmlElement e) =>
        MoodleXmlQuizParser._childText(e, 'text').trim();
    final base = {
      'background': background.uri,
      'width': background.width,
      'height': background.height,
    };

    if (type == 'ddimageortext') {
      final items = [
        for (var i = 0; i < drags.length; i++)
          {
            'no': number(drags[i], 'no', i + 1),
            'text': text(drags[i]),
            'group': number(drags[i], 'draggroup', 1),
            if (drags[i].findElements('infinite').isNotEmpty) 'infinite': true,
            if (_imageFile(drags[i].findElements('file').firstOrNull)
                case final image?) ...{
              'image': image.uri,
              'w': image.width,
              'h': image.height,
            },
          },
      ];
      final groupOf = {for (final d in items) d['no']: d['group']};
      final zones = <Map<String, dynamic>>[];
      final right = <String, String>{};
      for (var i = 0; i < drops.length; i++) {
        final no = number(drops[i], 'no', i + 1);
        final choice = number(drops[i], 'choice', 0);
        final name = '${qName}_p$no';
        zones.add({
          'no': no,
          'name': name,
          'x': number(drops[i], 'xleft', 0),
          'y': number(drops[i], 'ytop', 0),
          'group': groupOf[choice] ?? 1,
          if (text(drops[i]).isNotEmpty) 'label': text(drops[i]),
        });
        right[name] = '$choice';
      }
      if (shuffle) items.shuffle(random);
      return _DdImage(
        {...base, 'kind': 'image', 'drags': items, 'drops': zones},
        {'ddDrops': right},
      );
    }

    final markers = [
      for (var i = 0; i < drags.length; i++)
        {
          'no': number(drags[i], 'no', i + 1),
          'name': '${qName}_c${number(drags[i], 'no', i + 1)}',
          'text': text(drags[i]),
          if (drags[i].findElements('infinite').isNotEmpty) 'infinite': true,
          'count': number(drags[i], 'noofdrags', 1),
        },
    ];
    final zones = [
      for (final drop in drops)
        {
          'shape': MoodleXmlQuizParser._childText(drop, 'shape').toLowerCase(),
          'coords': MoodleXmlQuizParser._childText(drop, 'coords'),
          'choice': number(drop, 'choice', 0),
        },
    ];
    return _DdImage(
      {...base, 'kind': 'marker', 'markers': markers},
      {
        'ddZones': zones,
        'ddMarkers': {for (final m in markers) '${m['no']}': m['name']},
      },
    );
  }

  /// An embedded image as a data URI, with its size in pixels.
  static ({String uri, int width, int height})? _imageFile(
      xml.XmlElement? file) {
    if (file == null || file.getAttribute('encoding') != 'base64') return null;
    final payload = file.innerText.replaceAll(RegExp(r'\s'), '');
    final Uint8List bytes;
    try {
      bytes = base64Decode(payload);
    } on FormatException {
      return null;
    }
    final decoder = img.findDecoderForData(bytes);
    final info = decoder?.startDecode(bytes);
    if (decoder == null || info == null) return null;
    final name = (file.getAttribute('name') ?? '').toLowerCase();
    final mime = name.endsWith('.png')
        ? 'image/png'
        : name.endsWith('.gif')
            ? 'image/gif'
            : name.endsWith('.webp')
                ? 'image/webp'
                : 'image/jpeg';
    return (
      uri: 'data:$mime;base64,$payload',
      width: info.width,
      height: info.height,
    );
  }
}
