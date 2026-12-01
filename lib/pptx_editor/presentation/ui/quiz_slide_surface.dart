import 'quiz_slide_runtime.dart';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../../core/utils/pptx_quiz_definition.dart';
import '../../../presentation/controllers/professor_controller.dart';
import '../../../core/utils/quiz_slide_document.dart';
import '../../../presentation/widgets/question_engine_widget.dart';

/// Interactive authoring surface embedded in the slide workspace.
class QuizSlideSurface extends StatefulWidget {
  final PptxQuizDefinition definition;
  final ValueChanged<PptxQuizDefinition> onChanged;
  final VoidCallback onConfigure;
  final VoidCallback onPassword;
  final VoidCallback onMoodle;
  final bool initialLive;
  const QuizSlideSurface(
      {super.key,
      required this.definition,
      required this.onChanged,
      required this.onConfigure,
      required this.onPassword,
      required this.onMoodle,
      this.initialLive = false});

  @override
  State<QuizSlideSurface> createState() => _QuizSlideSurfaceState();
}

class _QuizSlideSurfaceState extends State<QuizSlideSurface> {
  int _previewIndex = 0;
  late bool _live = widget.initialLive;
  PptxQuizDefinition get definition => widget.definition;
  ValueChanged<PptxQuizDefinition> get onChanged => widget.onChanged;
  VoidCallback get onConfigure => widget.onConfigure;
  VoidCallback get onPassword => widget.onPassword;
  VoidCallback get onMoodle => widget.onMoodle;

  Future<void> _importQuestion({bool wholeQuiz = false}) async {
    final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['xml'], withData: true);
    if (picked == null || !mounted) return;
    try {
      final bytes = picked.files.single.bytes;
      if (bytes == null) {
        throw const FormatException('Não foi possível ler o arquivo.');
      }
      final questions = QuizSlideDocument.importXml(utf8.decode(bytes));
      if (wholeQuiz) {
        final imported = QuizSlideDocument.importQuestionnaire(
            utf8.decode(bytes),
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
      if (questions.isEmpty) {
        throw const FormatException('Nenhuma questão encontrada no arquivo.');
      }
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
      if (selected != null && mounted) {
        onChanged(definition.copyWith(
            mode: 'local',
            question: selected.question,
            type: selected.type,
            choices: selected.choices,
            correctIndex: selected.correctIndex,
            moodleXml: selected.moodleXml));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  Widget _preview() {
    if (definition.mode == 'moodle') {
      return ListTile(
          title: Text(definition.question),
          subtitle: Text(definition.moodleBaseUrl),
          leading: const Icon(Icons.cloud_outlined));
    }
    try {
      final questions = QuizSlideDocument.questions(definition);
      if (questions.isEmpty || definition.question.isEmpty) {
        return const Text('Crie uma questão ou importe do Moodle.');
      }
      final index = _previewIndex.clamp(0, questions.length - 1);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          IconButton(
              tooltip: 'Questão anterior',
              onPressed: index == 0
                  ? null
                  : () => setState(() => _previewIndex = index - 1),
              icon: const Icon(Icons.chevron_left)),
          Expanded(
              child: Text('Questão ${index + 1} de ${questions.length}',
                  textAlign: TextAlign.center)),
          IconButton(
              tooltip: 'Próxima questão',
              onPressed: index == questions.length - 1
                  ? null
                  : () => setState(() => _previewIndex = index + 1),
              icon: const Icon(Icons.chevron_right)),
        ]),
        QuestionEngineWidget(
            key: ValueKey(index),
            question: questions[index],
            mode: QuestionEngineMode.preview),
      ]);
    } catch (error) {
      return Text('Verifique a questão: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final server = context.watch<ProfessorController>();
    if (_live) {
      return QuizSlideRuntime(
        definition: definition,
        onChanged: onChanged,
        onConfigure: () => setState(() => _live = false),
      );
    }
    return Theme(
      data: ThemeData.dark(useMaterial3: true).copyWith(
          scaffoldBackgroundColor: const Color(0xFF100B29),
          colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF6655FF), brightness: Brightness.dark)),
      child: Material(
          color: const Color(0xFF100B29),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ListView(children: [
              Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                      onPressed: () => setState(() => _live = true),
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Abrir sessão neste slide'))),
              const SizedBox(height: 12),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                    width: 180,
                    child: Column(children: [
                      if (server.serverRunning && server.serverUrl.isNotEmpty)
                        Container(
                            color: Colors.white,
                            padding: const EdgeInsets.all(8),
                            child: QrImageView(
                                data: server.serverUrl,
                                size: 164,
                                backgroundColor: Colors.white))
                      else
                        const SizedBox(
                            height: 180,
                            child: Center(
                                child: Text('Servidor local indisponível',
                                    textAlign: TextAlign.center))),
                      if (server.serverRunning)
                        SelectableText(server.serverUrl),
                    ])),
                const SizedBox(width: 20),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      const Text('Quiz',
                          style: TextStyle(
                              fontSize: 24, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 12),
                      const Text('Configuração do slide de Quiz'),
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        OutlinedButton.icon(
                            onPressed: () => _importQuestion(),
                            icon: const Icon(Icons.file_open_outlined),
                            label: const Text('Importar questão pronta')),
                        OutlinedButton.icon(
                            onPressed: () => _importQuestion(wholeQuiz: true),
                            icon: const Icon(Icons.playlist_add),
                            label:
                                const Text('Importar questionário completo')),
                        FilledButton.icon(
                            onPressed: onConfigure,
                            icon: const Icon(Icons.edit),
                            label: const Text('Gerenciar questões')),
                        OutlinedButton(
                            onPressed: onPassword,
                            child: const Text('Senha dos alunos')),
                        OutlinedButton(
                            onPressed: () =>
                                onChanged(definition.copyWith(mode: 'local')),
                            child: const Text('Local')),
                        OutlinedButton(
                            onPressed: onMoodle,
                            child: const Text('Abrir Moodle')),
                      ]),
                      const SizedBox(height: 16),
                      const Text('Tempo por questão'),
                      Wrap(spacing: 6, children: [
                        for (final seconds in [0, 15, 20, 30, 45, 60, 90, 120])
                          ChoiceChip(
                              label: Text(
                                  seconds == 0 ? 'Sem limite' : '${seconds}s'),
                              selected: definition.durationSeconds == seconds,
                              onSelected: (_) => onChanged(definition.copyWith(
                                  durationSeconds: seconds)))
                      ]),
                      CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Começar tempo na 1ª resposta'),
                          value: definition.startOnFirstResponse,
                          onChanged: (value) => onChanged(definition.copyWith(
                              startOnFirstResponse: value))),
                    ])),
              ]),
              const SizedBox(height: 16),
              Card(
                  color: const Color(0xFF1A193D),
                  child: Padding(
                      padding: const EdgeInsets.all(20), child: _preview())),
            ]),
          )),
    );
  }
}
