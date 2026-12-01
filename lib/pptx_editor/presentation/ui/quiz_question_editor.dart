import 'package:flutter/material.dart';
import 'package:xml/xml.dart';
import '../../../core/utils/pptx_quiz_definition.dart';
import '../../../core/utils/quiz_slide_document.dart';

Future<PptxQuizDefinition?> editQuizQuestion(
        BuildContext context, PptxQuizDefinition definition) =>
    showDialog<PptxQuizDefinition>(
        context: context,
        builder: (_) => _QuestionEditor(definition: definition));

class _QuestionEditor extends StatefulWidget {
  final PptxQuizDefinition definition;
  const _QuestionEditor({required this.definition});
  @override
  State<_QuestionEditor> createState() => _QuestionEditorState();
}

class _QuestionEditorState extends State<_QuestionEditor> {
  static const types = {
    'multichoice': 'Múltipla escolha',
    'truefalse': 'Verdadeiro ou falso',
    'shortanswer': 'Resposta curta',
    'numerical': 'Resposta numérica',
    'essay': 'Dissertativa',
    'matching': 'Associação',
    'ordering': 'Ordenação',
    'gapselect': 'Selecionar palavras que faltam',
    'ddwtos': 'Arrastar palavras no texto',
    'multianswer': 'Cloze (lacunas com respostas variadas)',
    'description': 'Texto informativo (sem resposta)',
  };
  late XmlElement _question;
  late String _type;
  late TextEditingController _prompt;
  late TextEditingController _feedback;
  late TextEditingController _tolerance;
  late TextEditingController _points;
  late TextEditingController _name;
  late String _initialPrompt;
  final _answers = <TextEditingController>[];
  final _premises = <TextEditingController>[];
  final _correct = <bool>[];
  final _originalAnswers = <XmlElement?>[];
  bool _single = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _question = XmlDocument.parse(QuizSlideDocument.toXml(widget.definition))
        .rootElement
        .findElements('question')
        .first;
    _type = _question.getAttribute('type') ?? 'multichoice';
    final originalName =
        _question.getElement('name')?.getElement('text')?.innerText ?? '';
    _name = TextEditingController(
        text: originalName == 'Questão do slide' ? '' : originalName);
    final originalPoints = _question.getElement('defaultgrade')?.innerText;
    final numericPoints = double.tryParse(originalPoints ?? '');
    _points = TextEditingController(
        text: numericPoints != null &&
                numericPoints == numericPoints.roundToDouble()
            ? '${numericPoints.toInt()}'
            : originalPoints ?? '${widget.definition.points}');
    _prompt = TextEditingController(
        text: _question
                .getElement('questiontext')
                ?.getElement('text')
                ?.innerText ??
            widget.definition.question);
    _initialPrompt = _prompt.text;
    _feedback = TextEditingController(
        text: _question
                .getElement('generalfeedback')
                ?.getElement('text')
                ?.innerText ??
            '');
    _tolerance = TextEditingController(
        text: _question
                .findElements('answer')
                .firstOrNull
                ?.getElement('tolerance')
                ?.innerText ??
            '0');
    _single = _question.getElement('single')?.innerText != 'false';
    if (_type == 'matching') {
      for (final pair in _question.findElements('subquestion')) {
        _add(pair.getElement('answer')?.getElement('text')?.innerText ?? '',
            false, pair.getElement('text')?.innerText ?? '');
        _originalAnswers[_originalAnswers.length - 1] = pair.copy();
      }
    } else {
      for (final answer in _question.findElements(_type == 'gapselect'
          ? 'selectoption'
          : _type == 'ddwtos'
              ? 'dragbox'
              : 'answer')) {
        _add(answer.getElement('text')?.innerText ?? '',
            (double.tryParse(answer.getAttribute('fraction') ?? '') ?? 0) > 0);
        _originalAnswers[_originalAnswers.length - 1] = answer.copy();
      }
    }
    if (_answers.isEmpty &&
        !const {'essay', 'description', 'multianswer'}.contains(_type)) {
      if (_type == 'truefalse') {
        _add('true', true);
        _add('false', false);
      } else {
        _add('', true);
        _add('', false);
      }
    }
  }

  void _add(String value, bool correct, [String premise = '']) {
    _answers.add(TextEditingController(text: value));
    _premises.add(TextEditingController(text: premise));
    _correct.add(correct);
    _originalAnswers.add(null);
  }

  void _replaceText(XmlElement parent, String name, String text,
      {bool formatted = false}) {
    final element = parent.getElement(name) ?? XmlElement(XmlName(name));
    if (element.parent == null) parent.children.add(element);
    if (formatted) {
      element.setAttribute('format', 'html');
      final textElement =
          element.getElement('text') ?? XmlElement(XmlName('text'));
      if (textElement.parent == null) element.children.insert(0, textElement);
      textElement.children.clear();
      textElement.children.add(XmlText(text));
    } else {
      element.children.clear();
      element.children.add(XmlText(text));
    }
  }

  void _save() {
    try {
      final points = int.tryParse(_points.text);
      if (points == null || points < 0 || points > 1000000) {
        throw const FormatException(
            'Use uma pontuação inteira entre 0 e 1000000.');
      }
      if (_prompt.text.trim().isEmpty) {
        throw const FormatException('Escreva o enunciado.');
      }
      final q = _question.copy();
      q.setAttribute('type', _type);
      final generatedName =
          _prompt.text.replaceAll(RegExp(r'<[^>]+>'), ' ').trim();
      final nameNode = q.getElement('name') ?? XmlElement(XmlName('name'));
      if (nameNode.parent == null) q.children.insert(0, nameNode);
      _replaceText(nameNode, 'text',
          _name.text.trim().isEmpty ? generatedName : _name.text.trim());
      _replaceText(q, 'defaultgrade', '$points');
      _replaceText(q, 'questiontext', _prompt.text, formatted: true);
      _replaceText(q, 'generalfeedback', _feedback.text, formatted: true);
      if (types.containsKey(_type)) {
        q.children.removeWhere((node) =>
            node is XmlElement &&
            const {'answer', 'subquestion', 'selectoption', 'dragbox'}
                .contains(node.name.local));
        if (_type == 'multichoice') _replaceText(q, 'single', '$_single');
        final filled = [
          for (var i = 0; i < _answers.length; i++)
            if (_answers[i].text.trim().isNotEmpty) i
        ];
        if (!const {'essay', 'description', 'multianswer'}.contains(_type) &&
            filled.isEmpty) {
          throw const FormatException('Adicione as respostas.');
        }
        if ((_type == 'multichoice' || _type == 'truefalse') &&
            filled.length < 2) {
          throw const FormatException('Preencha ao menos duas alternativas.');
        }
        final correctCount = filled.where((i) => _correct[i]).length;
        if (const {'multichoice', 'truefalse', 'shortanswer', 'numerical'}
                .contains(_type) &&
            correctCount == 0) {
          throw const FormatException('Marque ao menos uma resposta correta.');
        }
        for (final i
            in const {'essay', 'description', 'multianswer'}.contains(_type)
                ? <int>[]
                : filled) {
          final answer = _originalAnswers[i]?.copy() ??
              XmlElement(XmlName(_type == 'matching'
                  ? 'subquestion'
                  : _type == 'gapselect'
                      ? 'selectoption'
                      : _type == 'ddwtos'
                          ? 'dragbox'
                          : 'answer'));
          if (_type == 'matching') {
            _replaceText(answer, 'text', _premises[i].text);
            final value =
                answer.getElement('answer') ?? XmlElement(XmlName('answer'));
            _replaceText(value, 'text', _answers[i].text);
            if (value.parent == null) answer.children.add(value);
          } else {
            final originalCorrect =
                (double.tryParse(answer.getAttribute('fraction') ?? '') ?? 0) >
                    0;
            if (_originalAnswers[i] == null || originalCorrect != _correct[i]) {
              answer.setAttribute(
                  'fraction',
                  _correct[i]
                      ? '${_single || _type != 'multichoice' ? 100 : 100 / correctCount}'
                      : '0');
            }
            _replaceText(answer, 'text', _answers[i].text);
            if (_type == 'numerical') {
              if (double.tryParse(_answers[i].text.replaceAll(',', '.')) ==
                  null) {
                throw const FormatException(
                    'Use números nas respostas numéricas.');
              }
              final tolerance =
                  double.tryParse(_tolerance.text.replaceAll(',', '.'));
              if (tolerance == null || tolerance < 0) {
                throw const FormatException(
                    'A tolerância deve ser um número positivo ou zero.');
              }
              final originalTolerance = _question
                      .findElements('answer')
                      .firstOrNull
                      ?.getElement('tolerance')
                      ?.innerText ??
                  '0';
              if (_originalAnswers[i] == null ||
                  _tolerance.text != originalTolerance) {
                _replaceText(answer, 'tolerance', '$tolerance');
              }
            }
            if (const {'gapselect', 'ddwtos'}.contains(_type) &&
                answer.getElement('group') == null) {
              _replaceText(answer, 'group', '1');
            }
          }
          q.children.add(answer);
        }
      }
      final xml = '<quiz>${q.toXmlString()}</quiz>';
      final result = QuizSlideDocument.importXml(xml).single;
      if (_type == 'multianswer') {
        final parts = QuizSlideDocument.questions(result)
                .single
                .grading['clozeParts'] as List? ??
            const [];
        final importedUnchanged = widget.definition.moodleXml.isNotEmpty &&
            _prompt.text == _initialPrompt;
        if (parts.isEmpty && !importedUnchanged) {
          throw const FormatException(
              'Adicione ao menos uma lacuna Cloze válida (múltipla escolha, resposta curta ou numérica).');
        }
      }
      Navigator.pop(
          context,
          widget.definition.copyWith(
            question: result.question,
            choices: result.choices,
            correctIndex: result.correctIndex,
            type: result.type,
            moodleXml: xml,
            points: points,
          ));
    } catch (error) {
      setState(() => _error = '$error');
    }
  }

  @override
  void dispose() {
    _prompt.dispose();
    _feedback.dispose();
    _tolerance.dispose();
    _points.dispose();
    _name.dispose();
    for (final c in [..._answers, ..._premises]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Editar questão local'),
        content: SizedBox(
            width: 680,
            child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: _name,
                  decoration: const InputDecoration(
                      labelText: 'Nome da questão',
                      helperText: 'Se ficar vazio, será usado o enunciado.')),
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Tipo de questão'),
                items: [
                  for (final entry in types.entries)
                    DropdownMenuItem(
                        value: entry.key, child: Text(entry.value)),
                  if (!types.containsKey(_type))
                    DropdownMenuItem(
                        value: _type, child: Text('Tipo importado: $_type'))
                ],
                onChanged: widget.definition.moodleXml.isNotEmpty
                    ? null
                    : (type) => setState(() => _type = type!),
              ),
              TextField(
                  controller: _prompt,
                  maxLines: 5,
                  decoration: const InputDecoration(
                      labelText: 'Enunciado',
                      helperText: 'Texto e HTML do Moodle são preservados.')),
              if (_type == 'multichoice')
                SwitchListTile(
                    title: const Text('Uma única resposta correta'),
                    value: _single,
                    onChanged: (v) => setState(() => _single = v)),
              if (const {'gapselect', 'ddwtos'}.contains(_type))
                const Text(
                    'Use [[1]], [[2]]… no enunciado. As primeiras opções correspondem às lacunas, na mesma ordem.'),
              if (_type == 'multianswer')
                const Text(
                    'Use a sintaxe Cloze do Moodle no enunciado. Exemplos: {1:SHORTANSWER:=resposta}, {1:MULTICHOICE:=correta~errada} e {1:NUMERICAL:=3.14:0.01}. O peso aceita crédito parcial, como %50%. Os campos compatíveis são resposta curta, múltipla escolha e numérica.'),
              if (types.containsKey(_type) &&
                  !const {'essay', 'description'}.contains(_type)) ...[
                for (var i = 0; i < _answers.length; i++)
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (const {
                      'multichoice',
                      'truefalse',
                      'shortanswer',
                      'numerical'
                    }.contains(_type))
                      Checkbox(
                          value: _correct[i],
                          onChanged: (v) => setState(() {
                                if (_single &&
                                    (_type == 'multichoice' ||
                                        _type == 'truefalse')) {
                                  for (var j = 0; j < _correct.length; j++) {
                                    _correct[j] = false;
                                  }
                                }
                                _correct[i] = v ?? false;
                              })),
                    if (_type == 'matching')
                      Expanded(
                          child: TextField(
                              controller: _premises[i],
                              decoration: InputDecoration(
                                  labelText: 'Premissa ${i + 1}'))),
                    Expanded(
                        child: TextField(
                            controller: _answers[i],
                            decoration: InputDecoration(
                                labelText: _type == 'matching'
                                    ? 'Correspondência'
                                    : 'Resposta ${i + 1}'))),
                    IconButton(
                        tooltip: 'Remover resposta',
                        onPressed: () => setState(() {
                              _answers.removeAt(i).dispose();
                              _premises.removeAt(i).dispose();
                              _correct.removeAt(i);
                              _originalAnswers.removeAt(i);
                            }),
                        icon: const Icon(Icons.remove_circle_outline)),
                  ]),
                TextButton.icon(
                    onPressed: () => setState(() => _add('', false)),
                    icon: const Icon(Icons.add),
                    label: const Text('Adicionar resposta')),
              ],
              if (_type == 'numerical')
                TextField(
                    controller: _tolerance,
                    decoration: const InputDecoration(
                        labelText: 'Tolerância numérica (±)')),
              if (!types.containsKey(_type))
                const Text(
                    'As opções específicas deste tipo importado são preservadas. Edite essas opções no Moodle e importe novamente.'),
              TextField(
                  controller: _points,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'Pontos da questão')),
              TextField(
                  controller: _feedback,
                  maxLines: 3,
                  decoration:
                      const InputDecoration(labelText: 'Feedback geral')),
              if (_error != null)
                Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
            ]))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar')),
          FilledButton(onPressed: _save, child: const Text('Salvar questão'))
        ],
      );
}
