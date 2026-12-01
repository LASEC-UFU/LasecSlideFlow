import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/config/quiz_runtime_config.dart';
import '../../../core/services/moodle_session_memory.dart';
import '../../../core/services/quiz_state_service.dart';
import '../../../core/utils/pptx_quiz_definition.dart';
import '../../../data/datasources/moodle_datasource.dart';
import '../../../data/datasources/moodle_state_datasource.dart';
import '../../../data/repositories/moodle_relay_quiz_repository.dart';
import '../../../data/repositories/quiz_repository_impl.dart';
import '../../../domain/entities/local_quiz_entity.dart';
import '../../../presentation/controllers/professor_controller.dart';
import '../../../presentation/pages/professor/professor_home_page.dart';
import 'quiz_moodle_connection.dart';

class RemoteQuizSlide extends StatefulWidget {
  final PptxQuizDefinition definition;
  final ValueChanged<PptxQuizDefinition>? onChanged;
  const RemoteQuizSlide({super.key, required this.definition, this.onChanged});
  @override
  State<RemoteQuizSlide> createState() => _RemoteQuizSlideState();
}

class _RemoteQuizSlideState extends State<RemoteQuizSlide> {
  ProfessorController? _parent;
  ProfessorController? _remote;
  QuizStateService? _state;
  bool _busy = false;
  String? _error;
  late QuizRuntimeConfig _config;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (MoodleSessionMemory.get(widget.definition.moodleBaseUrl) != null) {
        _connect();
      }
    });
  }

  Future<void> _connect() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      var definition = widget.definition;
      if (MoodleSessionMemory.get(definition.moodleBaseUrl) == null) {
        final selected = await connectQuizMoodle(context, definition);
        if (selected == null || !mounted) return;
        definition = definition.copyWith(
            mode: 'moodle',
            moodleBaseUrl: selected.baseUrl,
            moodleCourseId: selected.courseId,
            moodleQuizId: selected.quizId,
            question: selected.quizName);
        widget.onChanged?.call(definition);
      }
      if (!mounted) return;
      final user = MoodleSessionMemory.get(definition.moodleBaseUrl)!;
      final parent = context.read<ProfessorController>();
      _parent = parent;
      _config = QuizRuntimeConfig.online(
          moodleBaseUrl: definition.moodleBaseUrl,
          courseId: definition.moodleCourseId ?? 0,
          quizTitle: definition.question,
          navigationMode: QuestionNavigationMode.single);
      final datasource = MoodleDatasource();
      final api =
          QuizRepositoryImpl(MoodleStateDatasource(datasource), datasource);
      final repository = MoodleRelayQuizRepository(
          datasource: datasource, api: api, config: _config);
      final state = QuizStateService();
      final remote = ProfessorController(
          quizRepo: repository,
          stateService: state,
          server: parent.syncServer,
          navigationMode: QuestionNavigationMode.single,
          onStudentLogin: repository.authenticate);
      _remote?.removeListener(_saveSettings);
      _remote?.dispose();
      _state?.dispose();
      _remote = remote;
      _state = state;
      await remote.init(user);
      if (remote.error != null) throw StateError(remote.error!);
      await remote.selectQuiz(LocalQuizEntity(
          id: definition.moodleQuizId!, name: definition.question));
      if (remote.error != null) throw StateError(remote.error!);
      remote.setDuration(definition.durationSeconds);
      remote.setStartTimerOnFirstResponse(definition.startOnFirstResponse);
      remote.addListener(_saveSettings);
    } catch (error) {
      _error = '$error';
      _remote?.removeListener(_saveSettings);
      _remote?.dispose();
      _remote = null;
      _parent?.restoreServerCallbacks();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _remote?.removeListener(_saveSettings);
    _remote?.dispose();
    _state?.dispose();
    _parent?.restoreServerCallbacks();
    super.dispose();
  }

  void _saveSettings() {
    final remote = _remote;
    if (!mounted || remote == null || widget.onChanged == null) return;
    if (remote.selectedDuration == widget.definition.durationSeconds &&
        remote.startTimerOnFirstResponse ==
            widget.definition.startOnFirstResponse) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onChanged?.call(widget.definition.copyWith(
          durationSeconds: remote.selectedDuration,
          startOnFirstResponse: remote.startTimerOnFirstResponse,
        ));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_busy) return const Center(child: CircularProgressIndicator());
    final remote = _remote;
    if (remote == null) {
      return Center(
          child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(widget.definition.question,
                    style: Theme.of(context).textTheme.titleLarge),
                Text(widget.definition.moodleBaseUrl),
                const Text(
                    'Conecte ao Moodle para apresentar. Os alunos usarão suas próprias contas pelo QR Code.'),
                if (_error != null)
                  Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                FilledButton.icon(
                    onPressed: _connect,
                    icon: const Icon(Icons.cloud_outlined),
                    label: const Text('Conectar ao Moodle')),
              ])));
    }
    return MultiProvider(providers: [
      Provider.value(value: _config),
      ChangeNotifierProvider.value(value: remote),
      ChangeNotifierProvider.value(value: _state!),
    ], child: const ProfessorHomePage(embedded: true));
  }
}
