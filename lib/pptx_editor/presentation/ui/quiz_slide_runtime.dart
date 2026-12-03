import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/utils/pptx_quiz_definition.dart';
import '../../../presentation/controllers/auth_controller.dart';
import '../../../presentation/controllers/professor_controller.dart';
import '../../../presentation/pages/professor/professor_home_page.dart';
import 'remote_quiz_slide.dart';

/// Raised when a Quiz cannot run in this host (unsupported or corrupt data).
class QuizUnavailableException implements Exception {
  final String message;
  const QuizUnavailableException(this.message);
  @override
  String toString() => message;
}

/// Executes a Quiz in the slide rectangle using the existing live session UI.
class QuizSlideRuntime extends StatefulWidget {
  final PptxQuizDefinition definition;
  final VoidCallback? onConfigure;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback? onExit;
  final ValueChanged<PptxQuizDefinition>? onChanged;

  /// Slide configuration controls shown in the header (editor and slideshow).
  final Widget? toolbar;
  const QuizSlideRuntime(
      {super.key,
      required this.definition,
      this.toolbar,
      this.onConfigure,
      this.onPrevious,
      this.onNext,
      this.onExit,
      this.onChanged});
  @override
  State<QuizSlideRuntime> createState() => _QuizSlideRuntimeState();
}

class _QuizSlideRuntimeState extends State<QuizSlideRuntime> {
  late Future<void> _loading;
  ProfessorController? _prof;
  @override
  void initState() {
    super.initState();
    _loading = _activate();
  }

  Future<void> _activate() async {
    final unsupported = widget.definition.unsupportedReason;
    if (unsupported != null) throw QuizUnavailableException(unsupported);
    final auth = context.read<AuthController>();
    final prof = context.read<ProfessorController>();
    final user = auth.user;
    if (user == null) {
      throw StateError('O servidor do professor ainda não iniciou.');
    }
    await prof.init(user);
    if (widget.definition.mode != 'local') {
      return;
    }
    // A senha dos alunos vem da configuração local do professor. Um deck
    // aberto nunca altera essa configuração.
    await prof.activateSlideQuiz(widget.definition);
    if (mounted && _prof == null) {
      _prof = prof;
      prof.addListener(_onSessionSettings);
    }
  }

  void _onSessionSettings() {
    final prof = _prof;
    if (!mounted || prof == null || widget.onChanged == null) return;
    if (prof.selectedDuration == widget.definition.durationSeconds &&
        prof.startTimerOnFirstResponse ==
            widget.definition.startOnFirstResponse) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onChanged?.call(widget.definition.copyWith(
            durationSeconds: prof.selectedDuration,
            startOnFirstResponse: prof.startTimerOnFirstResponse));
      }
    });
  }

  @override
  void dispose() {
    _prof?.removeListener(_onSessionSettings);
    super.dispose();
  }

  @override
  void didUpdateWidget(QuizSlideRuntime oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.definition.toMarker() != widget.definition.toMarker()) {
      _loading = _activate();
    }
  }

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xFF100B29),
        child: Column(children: [
          Row(children: [
            if (widget.onPrevious != null)
              IconButton(
                  onPressed: widget.onPrevious,
                  icon: const Icon(Icons.chevron_left),
                  tooltip: 'Slide anterior'),
            if (widget.toolbar != null)
              Expanded(
                  child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                      child: widget.toolbar!))
            else ...[
              if (widget.onConfigure != null)
                TextButton.icon(
                    onPressed: widget.onConfigure,
                    icon: const Icon(Icons.tune),
                    label: const Text('Gerenciar questões')),
              const Spacer(),
            ],
            if (widget.onNext != null)
              TextButton.icon(
                  onPressed: widget.onNext,
                  icon: const Icon(Icons.chevron_right),
                  label: const Text('Próximo slide')),
            if (widget.onExit != null)
              IconButton(
                  onPressed: widget.onExit,
                  icon: const Icon(Icons.close),
                  tooltip: 'Encerrar apresentação'),
          ]),
          Expanded(
              child: FutureBuilder<void>(
                  future: _loading,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return Center(
                          child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text('${snapshot.error}',
                                        textAlign: TextAlign.center),
                                    if (snapshot.error
                                        is! QuizUnavailableException) ...[
                                      const SizedBox(height: 16),
                                      FilledButton(
                                        onPressed: () => setState(
                                            () => _loading = _activate()),
                                        child: const Text('Tentar novamente')),
                                    ],
                                  ])));
                    }
                    return widget.definition.mode == 'moodle'
                        ? RemoteQuizSlide(
                            definition: widget.definition,
                            onChanged: widget.onChanged)
                        : const ProfessorHomePage(embedded: true);
                  })),
        ]),
      );
}
