import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:xml/xml.dart' as xml;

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
      final questionText = _formattedText(node, 'questiontext');
      final feedback = _formattedText(node, 'generalfeedback');
      final prompt = _applyFirstDatasetValues(questionText, node);
      final cloze =
          type == 'multianswer' ? _parseClozePrompt(prompt, 'q0:$slot') : null;
      final html = _buildAttemptHtml(
        node,
        type: type,
        slot: slot,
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
          'multiple': _childText(node, 'single') == 'false',
          'points': double.tryParse(_childText(node, 'defaultgrade')) ?? 1,
          'gapAnswers': {
            for (final match
                in RegExp(r'\[\[(\d+)\]\]').allMatches(questionText))
              'q0:${slot}_p${match.group(1)}': match.group(1),
          },
          'answers': [
            for (final answer in node.findElements('answer'))
              {
                'text': _answerText(answer),
                'fraction':
                    double.tryParse(answer.getAttribute('fraction') ?? '') ?? 0,
                'tolerance':
                    double.tryParse(_childText(answer, 'tolerance')) ?? 0,
              }
          ],
          if (cloze != null) 'clozeParts': cloze.parts,
        },
        generalFeedback: feedback,
        rightAnswerHtml: rightAnswerHtml,
        answerControls: parsed.answerControls,
        answerInputName: parsed.answerInputName,
        matchData: _matchDataWithCorrectValues(parsed.matchData, node),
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
    String? clozePrompt,
    String clozeControls = '',
  }) {
    final qName = 'q0:$slot';
    final prompt = _applyFirstDatasetValues(
      _formattedText(question, 'questiontext'),
      question,
    );
    final body = switch (type) {
      'multichoice' ||
      'truefalse' ||
      'calculatedmulti' =>
        _multichoiceHtml(question, qName),
      'match' => _matchHtml(question, qName),
      'gapselect' => _gapSelectHtml(question, qName, prompt, type),
      'ddwtos' => _gapSelectHtml(question, qName, prompt, type),
      'ordering' => _orderingHtml(question, qName),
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
        ? _gapPromptWithSelects(question, qName, prompt, type)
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

  static _ParsedCloze? _parseClozePrompt(String prompt, String qName) {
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

      if (kind == 'select') {
        for (var i = 0; i < answers.length; i++) {
          values.add({...answers[i], 'value': '${i + 1}'});
        }
        final options = values
            .map((answer) =>
                '<option value="${answer['value']}">${_escape('${answer['text']}')}</option>')
            .join();
        replacement =
            '<span class="cloze-field"><span class="prompt">Lacuna $number</span><select name="$input"><option value="0">Selecione...</option>$options</select></span>';
        fields.add(input);
      } else if (kind == 'checkbox') {
        replacement =
            '<span class="cloze-field"><span class="prompt">Lacuna $number — marque as opções indicadas abaixo</span></span>';
        for (var i = 0; i < answers.length; i++) {
          final name = '${input}_choice$i';
          fields.add(name);
          values.add({...answers[i], 'name': name, 'value': '1'});
          final labelId = 'cloze_${qName.replaceAll(':', '_')}_${number}_$i';
          controls.write(
              '<div class="cloze-answer"><span id="${labelId}_label" data-region="answer-label">${_escape('${answers[i]['text']}')}</span><input type="checkbox" name="$name" value="1" aria-labelledby="${labelId}_label" /></div>');
        }
      } else {
        values.addAll(answers);
        replacement =
            '<span class="cloze-field"><span class="prompt">Lacuna $number</span><input type="$kind" name="$input" /></span>';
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

  static String _multichoiceHtml(xml.XmlElement question, String qName) {
    final answers = question.findElements('answer').toList(growable: false);
    final multiple = _childText(question, 'single') == 'false';
    final buffer = StringBuffer('<div class="answer">');
    for (var i = 0; i < answers.length; i++) {
      final id = '${qName.replaceAll(':', '_')}_answer$i';
      buffer.write('''
<div class="r$i">
  <input type="${multiple ? 'checkbox' : 'radio'}" name="${qName}_${multiple ? 'choice$i' : 'answer'}" value="${multiple ? '1' : i}" id="$id" />
  <label for="$id"><span class="answernumber">${_letter(i)}. </span>${_answerText(answers[i])}</label>
</div>
''');
    }
    buffer.write('</div>');
    return buffer.toString();
  }

  static String _matchHtml(xml.XmlElement question, String qName) {
    final subs = question.findElements('subquestion').toList(growable: false);
    final options = subs
        .map((s) => _childText(s, 'answer'))
        .where((s) => s.trim().isNotEmpty)
        .toList(growable: false);
    final buffer = StringBuffer('<table class="answer"><tbody>');
    for (var i = 0; i < subs.length; i++) {
      if (_textElement(subs[i]).trim().isEmpty) continue;
      buffer.write('<tr><td class="text">${_textElement(subs[i])}</td>');
      buffer.write('<td class="control"><select name="${qName}_sub$i">');
      buffer.write('<option value="0"></option>');
      for (var j = 0; j < options.length; j++) {
        buffer
            .write('<option value="${j + 1}">${_escape(options[j])}</option>');
      }
      buffer.write('</select></td></tr>');
    }
    buffer.write('</tbody></table>');
    return buffer.toString();
  }

  static String _gapSelectHtml(
      xml.XmlElement question, String qName, String prompt, String type) {
    return _gapPromptWithSelects(question, qName, prompt, type);
  }

  static String _gapPromptWithSelects(
      xml.XmlElement question, String qName, String prompt, String type) {
    final options = _gapOptions(question);
    return prompt.replaceAllMapped(RegExp(r'\[\[(\d+)\]\]'), (match) {
      final gap = int.tryParse(match.group(1) ?? '') ?? 1;
      final target = options.where((o) => o.index == gap).firstOrNull;
      final groupOptions = type == 'ddwtos'
          ? <_GapOption>[]
          : options.where((o) => o.group == (target?.group ?? gap)).toList();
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

  static String _orderingHtml(xml.XmlElement question, String qName) {
    final answers = question.findElements('answer').toList(growable: false);
    final labels = answers.map(_answerText).toList(growable: false);
    final buffer = StringBuffer('<table class="answer ordering"><tbody>');
    for (var i = 0; i < labels.length; i++) {
      buffer.write('<tr>');
      buffer.write('<td class="text">${labels[i]}</td>');
      buffer.write('<td class="control"><select name="${qName}_answer$i">');
      buffer.write('<option value="0"></option>');
      for (var j = 0; j < labels.length; j++) {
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
      MatchData? data, xml.XmlElement question) {
    if (data == null) return null;
    final subquestions = question.findElements('subquestion').toList();
    final options = subquestions
        .map((s) => _childText(s, 'answer'))
        .where((s) => s.trim().isNotEmpty)
        .toList();
    final visible =
        subquestions.where((s) => _textElement(s).trim().isNotEmpty).toList();
    final updated = <MatchSubQuestion>[];
    for (var i = 0; i < data.subQuestions.length; i++) {
      updated.add(MatchSubQuestion(
        text: data.subQuestions[i].text,
        htmlText: data.subQuestions[i].htmlText,
        inputName: data.subQuestions[i].inputName,
        correctValue: i < visible.length
            ? '${options.indexOf(_childText(visible[i], 'answer')) + 1}'
            : null,
      ));
    }
    return MatchData(subQuestions: updated, options: data.options);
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

  static String _applyFirstDatasetValues(String html, xml.XmlElement question) {
    final values = <String, String>{};
    for (final def in question.findAllElements('dataset_definition')) {
      final name = _childText(def, 'name');
      if (name.isEmpty) continue;
      final value = def
          .findAllElements('dataset_item')
          .map((item) => _childText(item, 'value'))
          .firstWhere((v) => v.isNotEmpty, orElse: () => '');
      if (value.isNotEmpty) values[name] = value;
    }
    var result = html;
    for (final entry in values.entries) {
      result = result.replaceAll('{${entry.key}}', entry.value);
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

  static String _answerText(xml.XmlElement answer) {
    return _applyFirstDatasetValues(_textElement(answer), answer);
  }

  static String _letter(int index) {
    const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    return letters[min(index, letters.length - 1)];
  }

  static String _escape(String value) => const HtmlEscape().convert(value);
}

class _GapOption {
  final int index;
  final int group;
  final String text;

  const _GapOption({
    required this.index,
    required this.group,
    required this.text,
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
