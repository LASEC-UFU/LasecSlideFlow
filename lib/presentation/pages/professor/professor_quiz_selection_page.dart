import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../../core/config/quiz_runtime_config.dart';
import '../../../core/router/app_router.dart';
import '../../../core/services/file_import_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/responsive.dart';
import '../../../domain/entities/local_quiz_entity.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/professor_controller.dart';

/// Tela de seleção/importação de quiz para o professor.
class ProfessorQuizSelectionPage extends StatefulWidget {
  const ProfessorQuizSelectionPage({super.key});

  @override
  State<ProfessorQuizSelectionPage> createState() =>
      _ProfessorQuizSelectionPageState();
}

class _ProfessorQuizSelectionPageState
    extends State<ProfessorQuizSelectionPage> {
  final FileImportService _fileImportService = createFileImportService();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final user = context.read<AuthController>().user;
      if (user != null) {
        final runtime = context.read<QuizRuntimeConfig>();
        final prof = context.read<ProfessorController>();
        await prof.init(user);
        if (!mounted) return;
        if (runtime.singleQuestionByDependency && prof.quizzes.isNotEmpty) {
          await _selectQuiz(prof, prof.quizzes.first);
        }
      }
    });
  }

  Future<void> _importXml(ProfessorController prof) async {
    final picked = await _fileImportService.pickTextFile(
      allowedExtensions: const ['xml'],
      dialogTitle: 'Importar XML Moodle',
    );
    if (!mounted) return;
    if (picked != null) {
      await _importXmlPayload(
        prof: prof,
        fileName: picked.fileName,
        xmlText: picked.content,
      );
      return;
    }

    final nameCtrl = TextEditingController(text: 'quiz_importado.xml');
    final pathCtrl = TextEditingController();
    final xmlCtrl = TextEditingController();

    final payload = await showDialog<(String, String, String)>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.appColors.bgCard,
        title: Text(
          'Importar XML Moodle',
          style: TextStyle(color: ctx.appColors.textPrimary),
        ),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  final picked = await _fileImportService.pickTextFile(
                    allowedExtensions: const ['xml'],
                    dialogTitle: 'Escolher XML Moodle',
                  );
                  if (picked == null || !ctx.mounted) return;
                  nameCtrl.text = picked.fileName;
                  xmlCtrl.text = picked.content;
                },
                icon: const Icon(Icons.folder_open_rounded),
                label: const Text('Escolher arquivo XML'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameCtrl,
                style: TextStyle(color: ctx.appColors.textPrimary),
                decoration: const InputDecoration(labelText: 'Nome do arquivo'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: pathCtrl,
                style: TextStyle(color: ctx.appColors.textPrimary),
                decoration: const InputDecoration(
                  labelText: 'Caminho do arquivo (opcional no desktop)',
                  hintText: 'Ex.: C:/quizzes/prova.xml',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: xmlCtrl,
                minLines: 10,
                maxLines: 20,
                style: TextStyle(color: ctx.appColors.textPrimary),
                decoration: const InputDecoration(
                  labelText: 'Conteudo XML',
                  hintText: 'Cole aqui o XML exportado do Moodle',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(
              context,
              (nameCtrl.text.trim(), pathCtrl.text.trim(), xmlCtrl.text),
            ),
            child: const Text('Importar'),
          ),
        ],
      ),
    );
    if (payload == null) return;

    final fileName = payload.$1.isEmpty ? 'quiz_importado.xml' : payload.$1;
    final path = payload.$2;
    var xmlText = payload.$3.trim();

    if (xmlText.isEmpty && path.isNotEmpty) {
      final read = await _fileImportService.readTextFileFromPath(path);
      if (read != null) {
        xmlText = read.content;
      }
    }

    await _importXmlPayload(prof: prof, fileName: fileName, xmlText: xmlText);
  }

  Future<void> _importXmlPayload({
    required ProfessorController prof,
    required String fileName,
    required String xmlText,
  }) async {
    final normalized = xmlText.trim();
    if (normalized.isEmpty) return;

    await prof.importFromXml(
      bytes: Uint8List.fromList(utf8.encode(normalized)),
      fileName: fileName,
    );
    if (!mounted) return;
    if (prof.error == null) context.go(AppRouter.professor);
  }

  Future<void> _selectQuiz(
      ProfessorController prof, LocalQuizEntity quiz) async {
    await prof.selectQuiz(quiz);
    if (!mounted) return;
    context.go(AppRouter.professor);
  }

  Future<void> _deleteQuiz(
      ProfessorController prof, LocalQuizEntity quiz) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.appColors.bgCard,
        title: Text('Excluir Quiz',
            style: TextStyle(color: ctx.appColors.textPrimary)),
        content: Text('Excluir "${quiz.name}"?',
            style: TextStyle(color: ctx.appColors.textSecondary)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (ok == true) await prof.deleteQuiz(quiz.id);
  }

  @override
  Widget build(BuildContext context) {
    return Consumer3<ProfessorController, AuthController, QuizRuntimeConfig>(
      builder: (context, prof, auth, runtime, _) {
        final allowXmlImport =
            prof.supportsImport && !runtime.singleQuestionByDependency;
        return Scaffold(
          body: Container(
            decoration: BoxDecoration(gradient: context.appColors.bgGradient),
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Column(
                    children: [
                      // ── AppBar ──────────────────────────────────────────
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                gradient: AppTheme.primaryGradient,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.school_rounded,
                                  color: Colors.white, size: 20),
                            ),
                            const SizedBox(width: 10),
                            const Expanded(
                              child: Text(
                                'Selecionar Quiz',
                                style: TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.slideshow_rounded,
                                  color: AppTheme.textSecondary),
                              tooltip: 'Abrir e editar PowerPoint',
                              onPressed: () =>
                                  context.push(AppRouter.pptxEditor),
                            ),
                            IconButton(
                              icon: const Icon(Icons.settings_outlined,
                                  color: AppTheme.textSecondary),
                              tooltip: 'Configurações',
                              onPressed: () =>
                                  context.push(AppRouter.professorSetup),
                            ),
                            IconButton(
                              icon: const Icon(Icons.logout,
                                  color: AppTheme.textSecondary),
                              tooltip: 'Sair',
                              onPressed: () async {
                                await auth.logout();
                                if (context.mounted) {
                                  context.go(AppRouter.login);
                                }
                              },
                            ),
                          ],
                        ),
                      ),

                      // ── Importar XML ────────────────────────────────────
                      if (allowXmlImport)
                        Padding(
                          padding: Responsive.horizontalPadding(context),
                          child: ElevatedButton.icon(
                            onPressed:
                                prof.isLoading ? null : () => _importXml(prof),
                            icon: prof.isLoading
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        color: Colors.white, strokeWidth: 2))
                                : const Icon(Icons.upload_file_rounded),
                            label: const Text('Importar Quiz (XML Moodle)'),
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size(double.infinity, 52),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                            ),
                          ),
                        ),

                      Padding(
                        padding: Responsive.horizontalPadding(context)
                            .add(const EdgeInsets.only(top: 10)),
                        child: OutlinedButton.icon(
                          onPressed: () => context.push(AppRouter.pptxEditor),
                          icon: const Icon(Icons.slideshow_rounded),
                          label: const Text('Abrir apresentação (.pptx)'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(double.infinity, 52),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),

                      // ── Erro ────────────────────────────────────────────
                      if (prof.error != null)
                        Padding(
                          padding: Responsive.horizontalPadding(context)
                              .add(const EdgeInsets.only(top: 8)),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppTheme.danger.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                  color:
                                      AppTheme.danger.withValues(alpha: 0.4)),
                            ),
                            child: Text(prof.error!,
                                style: const TextStyle(
                                    color: AppTheme.danger, fontSize: 13)),
                          ),
                        ),

                      const SizedBox(height: 16),

                      // ── Lista de quizzes ────────────────────────────────
                      Expanded(
                        child: prof.quizzes.isEmpty
                            ? const Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.quiz_outlined,
                                        color: AppTheme.textSecondary,
                                        size: 64),
                                    SizedBox(height: 16),
                                    Text(
                                      'Nenhum quiz importado.\nImporte um arquivo XML do Moodle.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          color: AppTheme.textSecondary,
                                          fontSize: 14),
                                    ),
                                  ],
                                ),
                              )
                            : ListView.builder(
                                padding: Responsive.horizontalPadding(context)
                                    .add(const EdgeInsets.only(bottom: 24)),
                                itemCount: prof.quizzes.length,
                                itemBuilder: (_, i) {
                                  final quiz = prof.quizzes[i];
                                  return _QuizCard(
                                    quiz: quiz,
                                    onSelect: () => _selectQuiz(prof, quiz),
                                    onDelete: () => _deleteQuiz(prof, quiz),
                                    canDelete: prof.supportsDelete,
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _QuizCard extends StatelessWidget {
  final LocalQuizEntity quiz;
  final VoidCallback onSelect;
  final VoidCallback onDelete;
  final bool canDelete;

  const _QuizCard({
    required this.quiz,
    required this.onSelect,
    required this.onDelete,
    required this.canDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: context.appColors.cardDecoration(),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            gradient: AppTheme.primaryGradient,
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(Icons.quiz_rounded, color: Colors.white, size: 22),
        ),
        title: Text(quiz.name,
            style: TextStyle(
                color: context.appColors.textPrimary,
                fontWeight: FontWeight.w700)),
        subtitle: Text(
          '${quiz.totalQuestions} questão(ões)',
          style:
              TextStyle(color: context.appColors.textSecondary, fontSize: 12),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canDelete)
              IconButton(
                icon: const Icon(Icons.delete_outline,
                    color: AppTheme.danger, size: 20),
                onPressed: onDelete,
                tooltip: 'Excluir',
              ),
            ElevatedButton(
              onPressed: onSelect,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              child: const Text('Usar'),
            ),
          ],
        ),
        onTap: onSelect,
      ),
    );
  }
}
