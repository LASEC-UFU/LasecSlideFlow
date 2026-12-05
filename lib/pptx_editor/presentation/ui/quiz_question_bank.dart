import 'package:flutter/material.dart';
import 'package:xml/xml.dart';
import '../../../core/utils/pptx_quiz_definition.dart';
import '../../../core/utils/quiz_slide_document.dart';
import 'quiz_paste_dialog.dart';
import 'quiz_question_editor.dart';

Future<PptxQuizDefinition?> editQuizQuestionBank(
        BuildContext context, PptxQuizDefinition definition) =>
    showDialog<PptxQuizDefinition>(
        context: context,
        builder: (_) => _QuestionBank(definition: definition));

class _QuestionBank extends StatefulWidget {
  final PptxQuizDefinition definition;
  const _QuestionBank({required this.definition});
  @override
  State<_QuestionBank> createState() => _QuestionBankState();
}

class _QuestionBankState extends State<_QuestionBank> {
  late final XmlDocument _document;
  late final List<XmlElement> _questions;
  late final TextEditingController _title;
  String? _error;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _document = XmlDocument.parse(QuizSlideDocument.toXml(widget.definition));
    _questions = _document.rootElement
        .findElements('question')
        .where((q) => q.getAttribute('type') != 'category')
        .map((q) => q.copy())
        .toList();
    if (widget.definition.moodleXml.isEmpty &&
        widget.definition.question.isEmpty) {
      _questions.clear();
    }
    _title = TextEditingController(
        text: widget.definition.question.isEmpty
            ? 'Quiz'
            : widget.definition.question);
  }

  Future<void> _edit([int? index]) async {
    setState(() => _editing = true);
    final definition = index == null
        ? const PptxQuizDefinition()
        : QuizSlideDocument.importXml(
                '<quiz>${_questions[index].toXmlString()}</quiz>')
            .single;
    final result = await editQuizQuestion(context, definition);
    if (!mounted) return;
    setState(() {
      _editing = false;
      if (result == null) return;
      final node = XmlDocument.parse(result.moodleXml)
          .rootElement
          .getElement('question')!
          .copy();
      if (index == null) {
        _questions.add(node);
      } else {
        _questions[index] = node;
      }
      _error = null;
    });
  }

  Future<void> _paste() async {
    setState(() => _editing = true);
    final xml = await showPasteQuestionDialog(context);
    if (!mounted) return;
    setState(() {
      _editing = false;
      if (xml == null) return;
      _questions.addAll(XmlDocument.parse(xml)
          .rootElement
          .findElements('question')
          .where((q) => q.getAttribute('type') != 'category')
          .map((q) => q.copy()));
      _error = null;
    });
  }

  void _save() {
    if (_questions.isEmpty) {
      setState(() => _error = 'Adicione ao menos uma questão.');
      return;
    }
    if (_title.text.trim().isEmpty) {
      setState(() => _error = 'Informe o título do Quiz.');
      return;
    }
    _document.rootElement.children.removeWhere((node) =>
        node is XmlElement &&
        node.name.local == 'question' &&
        node.getAttribute('type') != 'category');
    _document.rootElement.children.addAll(_questions.map((q) => q.copy()));
    final xml = _document.toXmlString();
    final first = QuizSlideDocument.importXml(xml).first;
    Navigator.pop(
        context,
        widget.definition.copyWith(
          question: _title.text.trim(),
          moodleXml: xml,
          choices: first.choices,
          type: first.type,
          correctIndex: first.correctIndex,
          points: first.points,
        ));
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Questões deste slide de Quiz'),
        content: SizedBox(
            width: 700,
            height: 440,
            child: Column(children: [
              TextField(
                  controller: _title,
                  decoration:
                      const InputDecoration(labelText: 'Título do Quiz')),
              const SizedBox(height: 12),
              Expanded(
                  child: _questions.isEmpty
                      ? const Center(
                          child: Text(
                              'Adicione questões ou importe um XML Moodle.'))
                      : ReorderableListView.builder(
                          itemCount: _questions.length,
                          buildDefaultDragHandles: false,
                          onReorderItem: _editing
                              ? (_, __) {}
                              : (oldIndex, target) => setState(() {
                                    _questions.insert(
                                        target, _questions.removeAt(oldIndex));
                                  }),
                          itemBuilder: (context, index) {
                            final q = _questions[index];
                            final name = q
                                    .getElement('name')
                                    ?.getElement('text')
                                    ?.innerText ??
                                'Questão';
                            return ListTile(
                                key: ObjectKey(q),
                                leading: Text('${index + 1}'),
                                title: Text(name),
                                subtitle: Text(q.getAttribute('type') ?? ''),
                                onTap: _editing ? null : () => _edit(index),
                                trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                          tooltip: 'Editar questão',
                                          onPressed: _editing
                                              ? null
                                              : () => _edit(index),
                                          icon:
                                              const Icon(Icons.edit_outlined)),
                                      IconButton(
                                          tooltip: 'Remover questão',
                                          onPressed: _editing
                                              ? null
                                              : () => setState(() =>
                                                  _questions.removeAt(index)),
                                          icon:
                                              const Icon(Icons.delete_outline)),
                                      ReorderableDragStartListener(
                                          index: index,
                                          enabled: !_editing,
                                          child: const Icon(Icons.drag_handle)),
                                    ]));
                          })),
              if (_error != null)
                Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              Wrap(alignment: WrapAlignment.center, children: [
                TextButton.icon(
                    onPressed: _editing ? null : () => _edit(),
                    icon: const Icon(Icons.add),
                    label: const Text('Adicionar questão')),
                TextButton.icon(
                    onPressed: _editing ? null : _paste,
                    icon: const Icon(Icons.content_paste_rounded),
                    label: const Text('Colar questão (XML ou JSON)')),
              ]),
            ])),
        actions: [
          TextButton(
              onPressed: _editing ? null : () => Navigator.pop(context),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: _editing ? null : _save,
              child: const Text('Salvar Quiz'))
        ],
      );
}
