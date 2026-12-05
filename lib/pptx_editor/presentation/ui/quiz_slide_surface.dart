import 'quiz_slide_runtime.dart';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/pptx_quiz_definition.dart';
import '../../../core/utils/quiz_slide_document.dart';
import 'quiz_paste_dialog.dart';

/// Quiz slide shown in the editor and in the presentation.
///
/// The live professor panel (QR Code, timer, release controls) is always
/// visible, so the slide looks the same while editing and presenting. Slide
/// configuration (questions, import, password, Local/Moodle) lives in a
/// toolbar at the top of that same panel.
class QuizSlideSurface extends StatefulWidget {
  final PptxQuizDefinition definition;
  final ValueChanged<PptxQuizDefinition> onChanged;
  final VoidCallback onConfigure;
  final VoidCallback onPassword;
  final VoidCallback onMoodle;
  const QuizSlideSurface(
      {super.key,
      required this.definition,
      required this.onChanged,
      required this.onConfigure,
      required this.onPassword,
      required this.onMoodle});

  @override
  State<QuizSlideSurface> createState() => _QuizSlideSurfaceState();
}

class _QuizSlideSurfaceState extends State<QuizSlideSurface> {
  PptxQuizDefinition get definition => widget.definition;
  ValueChanged<PptxQuizDefinition> get onChanged => widget.onChanged;

  Future<void> _pasteQuestion() async {
    final xml = await showPasteQuestionDialog(context);
    if (xml == null || !mounted) return;
    final questions = QuizSlideDocument.importXml(xml);
    if (questions.length > 1) {
      await _chooseQuestion(questions);
      return;
    }
    _useQuestion(questions.single);
  }

  void _useQuestion(PptxQuizDefinition selected) {
    onChanged(definition.copyWith(
        mode: 'local',
        question: selected.question,
        type: selected.type,
        choices: selected.choices,
        correctIndex: selected.correctIndex,
        points: selected.points,
        moodleXml: selected.moodleXml));
  }

  Future<void> _chooseQuestion(List<PptxQuizDefinition> questions) async {
    final selected = await showDialog<PptxQuizDefinition>(
        context: context,
        builder: (context) => SimpleDialog(
              title: const Text('Escolha a questão deste slide'),
              children: [
                for (var i = 0; i < questions.length; i++)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, questions[i]),
                    child: Text('${i + 1}. ${questions[i].question}'),
                  )
              ],
            ));
    if (selected != null && mounted) _useQuestion(selected);
  }

  Future<void> _importQuestion({bool wholeQuiz = false}) async {
    final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['xml'], withData: true);
    if (picked == null || !mounted) return;
    try {
      final bytes = picked.files.single.bytes;
      if (bytes == null) {
        throw const FormatException('Não foi possível ler o arquivo.');
      }
      final source = utf8.decode(bytes);
      if (wholeQuiz) {
        final imported = QuizSlideDocument.importQuestionnaire(source,
            title: picked.files.single.name);
        onChanged(definition.copyWith(
            mode: 'local',
            question: imported.question,
            choices: imported.choices,
            correctIndex: imported.correctIndex,
            type: imported.type,
            moodleXml: imported.moodleXml,
            points: imported.points));
        return;
      }
      final questions = QuizSlideDocument.importXml(source);
      if (questions.isEmpty) {
        throw const FormatException('Nenhuma questão encontrada no arquivo.');
      }
      await _chooseQuestion(questions);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return QuizSlideRuntime(
      definition: definition,
      onChanged: onChanged,
      toolbar: _QuizConfigToolbar(
        mode: definition.mode,
        onQuestions: widget.onConfigure,
        onImportQuestion: () => _importQuestion(),
        onImportQuestionnaire: () => _importQuestion(wholeQuiz: true),
        onPasteQuestion: _pasteQuestion,
        onPassword: widget.onPassword,
        onLocal: () => onChanged(definition.copyWith(mode: 'local')),
        onMoodle: widget.onMoodle,
      ),
    );
  }
}

enum _ImportKind { questionnaire, question, paste }

/// Compact configuration bar shown above the live professor panel.
class _QuizConfigToolbar extends StatelessWidget {
  final String mode;
  final VoidCallback onQuestions;
  final VoidCallback onImportQuestion;
  final VoidCallback onImportQuestionnaire;
  final VoidCallback onPasteQuestion;
  final VoidCallback onPassword;
  final VoidCallback onLocal;
  final VoidCallback onMoodle;

  const _QuizConfigToolbar({
    required this.mode,
    required this.onQuestions,
    required this.onImportQuestion,
    required this.onImportQuestionnaire,
    required this.onPasteQuestion,
    required this.onPassword,
    required this.onLocal,
    required this.onMoodle,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final local = mode != 'moodle';
    final buttonStyle = TextButton.styleFrom(
      foregroundColor: AppTheme.primary,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      minimumSize: const Size(0, 34),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    );
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (local)
          TextButton.icon(
            style: buttonStyle,
            onPressed: onQuestions,
            icon: const Icon(Icons.edit_note_rounded, size: 18),
            label: const Text('Gerenciar questões'),
          ),
        PopupMenuButton<_ImportKind>(
          tooltip: 'Importar questões do Moodle (XML ou texto colado)',
          onSelected: (kind) => switch (kind) {
            _ImportKind.questionnaire => onImportQuestionnaire(),
            _ImportKind.question => onImportQuestion(),
            _ImportKind.paste => onPasteQuestion(),
          },
          itemBuilder: (_) => const [
            PopupMenuItem(
                value: _ImportKind.questionnaire,
                child: ListTile(
                    leading: Icon(Icons.playlist_add),
                    title: Text('Questionário completo'),
                    subtitle: Text('Todas as questões neste slide'))),
            PopupMenuItem(
                value: _ImportKind.question,
                child: ListTile(
                    leading: Icon(Icons.file_open_outlined),
                    title: Text('Uma questão'),
                    subtitle: Text('Escolher uma questão do arquivo'))),
            PopupMenuItem(
                value: _ImportKind.paste,
                child: ListTile(
                    leading: Icon(Icons.content_paste_rounded),
                    title: Text('Colar questão'),
                    subtitle: Text('Texto XML ou JSON do Moodle'))),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: const [
              Icon(Icons.upload_file_rounded,
                  size: 18, color: AppTheme.primary),
              SizedBox(width: 6),
              Text('Importar XML',
                  style: TextStyle(
                      color: AppTheme.primary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
              Icon(Icons.arrow_drop_down, color: AppTheme.primary),
            ]),
          ),
        ),
        if (local)
          TextButton.icon(
            style: buttonStyle,
            onPressed: onPassword,
            icon: const Icon(Icons.key_rounded, size: 18),
            label: const Text('Senha dos alunos'),
          )
        else
          TextButton.icon(
            style: buttonStyle,
            onPressed: onMoodle,
            icon: const Icon(Icons.swap_horiz_rounded, size: 18),
            label: const Text('Trocar questionário Moodle'),
          ),
        const SizedBox(width: 6),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            foregroundColor: colors.textSecondary,
            selectedForegroundColor: Colors.white,
            selectedBackgroundColor: AppTheme.primary,
            side: BorderSide(color: colors.bgCardAlt),
            textStyle:
                const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          segments: const [
            ButtonSegment(
                value: true,
                icon: Icon(Icons.wifi_rounded, size: 16),
                label: Text('Local')),
            ButtonSegment(
                value: false,
                icon: Icon(Icons.cloud_outlined, size: 16),
                label: Text('Moodle')),
          ],
          selected: {local},
          onSelectionChanged: (value) => value.first ? onLocal() : onMoodle(),
        ),
      ],
    );
  }
}
