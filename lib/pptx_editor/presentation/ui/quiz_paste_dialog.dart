import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/utils/quiz_slide_document.dart';

/// Asks for a question pasted as text (Moodle XML or Moodle question JSON).
///
/// Returns the questions as a Moodle XML `<quiz>` document, already checked
/// by [QuizSlideDocument.importXml], or null when cancelled.
Future<String?> showPasteQuestionDialog(BuildContext context) =>
    showDialog<String>(context: context, builder: (_) => const _PasteDialog());

class _PasteDialog extends StatefulWidget {
  const _PasteDialog();
  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final _text = TextEditingController();
  String? _error;
  String? _summary;

  @override
  void initState() {
    super.initState();
    _text.addListener(_check);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String? _convert() {
    final xml = QuizSlideDocument.pastedToXml(_text.text);
    final questions = QuizSlideDocument.importXml(xml);
    if (questions.isEmpty) {
      throw const FormatException('Nenhuma questão encontrada no texto.');
    }
    _summary = questions.length == 1
        ? '1 questão: ${questions.single.question}'
        : '${questions.length} questões';
    return xml;
  }

  void _check() {
    if (_text.text.trim().isEmpty) {
      setState(() => _error = _summary = null);
      return;
    }
    try {
      _convert();
      setState(() => _error = null);
    } on FormatException catch (error) {
      setState(() {
        _error = error.message;
        _summary = null;
      });
    } catch (error) {
      setState(() {
        _error = '$error';
        _summary = null;
      });
    }
  }

  void _submit() {
    try {
      Navigator.pop(context, _convert());
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    } catch (error) {
      setState(() => _error = '$error');
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null) _text.text = data!.text!;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mono = theme.textTheme.bodySmall?.copyWith(
        fontFamily: 'Consolas', fontFamilyFallback: const ['monospace']);
    return AlertDialog(
      title: const Text('Colar questão'),
      content: SizedBox(
        width: 720,
        height: 460,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            'Cole o XML do Moodle (<quiz> ou <question>) ou o JSON da questão '
            '("type", "html" e "choices" com "h" e "ok"). Outros campos são ignorados.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Expanded(
            child: TextField(
              controller: _text,
              autofocus: true,
              expands: true,
              maxLines: null,
              minLines: null,
              textAlignVertical: TextAlignVertical.top,
              style: mono,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: QuizSlideDocument.pasteTemplate,
              ),
            ),
          ),
          const SizedBox(height: 6),
          if (_error != null)
            Text(_error!, style: TextStyle(color: theme.colorScheme.error))
          else if (_summary != null)
            Text(_summary!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: theme.colorScheme.primary)),
          Wrap(spacing: 4, children: [
            TextButton.icon(
                onPressed: _paste,
                icon: const Icon(Icons.content_paste_rounded),
                label: const Text('Colar da área de transferência')),
            TextButton.icon(
                onPressed: () => _text.text = QuizSlideDocument.pasteTemplate,
                icon: const Icon(Icons.description_outlined),
                label: const Text('Inserir modelo')),
          ]),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        FilledButton(
            onPressed: _summary == null ? null : _submit,
            child: const Text('Criar questão')),
      ],
    );
  }
}
