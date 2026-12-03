import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/quiz_runtime_config.dart';
import '../services/quiz_state_service.dart';
import '../theme/app_theme.dart';
import '../utils/pptx_quiz_definition.dart';
import '../../presentation/controllers/auth_controller.dart';
import '../../presentation/controllers/professor_controller.dart';
import '../../pptx_editor/presentation/ui/quiz_slide_surface.dart';
import '../../pptx_editor/presentation/ui/quiz_question_bank.dart';
import '../../pptx_editor/presentation/ui/quiz_moodle_connection.dart';
import 'default_app_factory_io.dart';

Future<Widget?> buildEmbeddedQuizHost(List<String> arguments) async {
  final flag = arguments.indexOf('--quiz-state');
  if (flag < 0) return null;
  if (flag + 1 >= arguments.length) {
    throw const FormatException('Arquivo de estado ausente.');
  }
  final path = arguments[flag + 1];
  // A dedicated port keeps the PowerPoint session independent of another
  // Desktop process already running on 8080. The QR shows the actual port.
  final portIndex = arguments.indexOf('--quiz-port');
  final port = portIndex >= 0 && portIndex + 1 < arguments.length
      ? int.parse(arguments[portIndex + 1])
      : 8080;
  final core = await buildCoreFromConfig(
      QuizRuntimeConfig.offline(localServerPort: port));
  final auth = AuthController(core.createAuthRepository());
  await auth.init();
  final state = QuizStateService();
  final prof = ProfessorController(
    quizRepo: core.createQuizRepository(state),
    stateService: state,
    server: core.createSyncServer(),
    navigationMode: QuestionNavigationMode.single,
    onStudentLogin: auth.authenticateStudentForServer,
  );
  await prof.init(auth.user!);
  return MultiProvider(
      providers: [
        Provider.value(value: core.baseConfig),
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider.value(value: prof),
        ChangeNotifierProvider.value(value: state),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark,
        home: _EmbeddedQuizFileHost(file: File(path)),
      ));
}

class _EmbeddedQuizFileHost extends StatefulWidget {
  final File file;
  const _EmbeddedQuizFileHost({required this.file});
  @override
  State<_EmbeddedQuizFileHost> createState() => _EmbeddedQuizFileHostState();
}

class _EmbeddedQuizFileHostState extends State<_EmbeddedQuizFileHost> {
  Timer? _watch;
  String _last = '';
  String _slide = '';
  String _originalMarker = '';
  PptxQuizDefinition? _definition;
  String? _error;
  bool _reading = false;
  int _actionId = 0;
  Future<void> _pendingSave = Future<void>.value();
  @override
  void initState() {
    super.initState();
    _read();
    _watch = Timer.periodic(const Duration(milliseconds: 350), (_) => _read());
  }

  Future<void> _read() async {
    if (_reading) return;
    _reading = true;
    try {
      final source = await widget.file.readAsString();
      if (source == _last || !mounted) return;
      final data = jsonDecode(source) as Map<String, dynamic>;
      final definition =
          PptxQuizDefinition.fromMarker(data['marker'] as String);
      setState(() {
        _last = source;
        _slide = data['slide'] as String;
        _originalMarker = data['marker'] as String;
        _definition = definition;
        _error = null;
      });
      final actionId = (data['actionId'] as num?)?.toInt() ?? 0;
      if (actionId > _actionId) {
        _actionId = actionId;
        if (data['action'] == 'moodle') {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _connectMoodle();
          });
        }
      }
    } catch (error) {
      if (mounted && _definition == null) setState(() => _error = '$error');
    } finally {
      _reading = false;
    }
  }

  Future<void> _save(PptxQuizDefinition value) async {
    // Nunca regrava um Quiz de versão futura ou corrompido: o marcador
    // original permanece intacto no PowerPoint.
    if (!value.isSupported) return;
    final slide = _slide;
    final marker = value.toMarker(existingDescription: _originalMarker);
    _pendingSave = _pendingSave.then((_) async {
      final result = File('${widget.file.path}.result-$slide');
      final temporary = File('${result.path}.tmp');
      await temporary.writeAsString(
          jsonEncode({'slide': slide, 'marker': marker}),
          flush: true);
      await temporary.rename(result.path);
      if (mounted && _slide == slide) setState(() => _definition = value);
    }).catchError((Object error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Não foi possível salvar no PowerPoint: $error')));
      }
    });
    await _pendingSave;
  }

  @override
  void dispose() {
    _watch?.cancel();
    super.dispose();
  }

  Future<void> _editQuestion() async {
    final value = await editQuizQuestionBank(context, _definition!);
    if (value != null && mounted) await _save(value);
  }

  Future<void> _editPassword() async {
    // A senha é configuração local deste computador, não do deck.
    final auth = context.read<AuthController>();
    final controller =
        TextEditingController(text: auth.settings.studentPassword);
    final value = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Senha dos alunos'),
              content: TextField(
                  controller: controller,
                  obscureText: true,
                  decoration: const InputDecoration(
                      labelText: 'Senha compartilhada para o Quiz local',
                      helperText:
                          'Salva somente neste computador, não no PPTX.')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar')),
                FilledButton(
                    onPressed: () {
                      if (controller.text.trim().isNotEmpty) {
                        Navigator.pop(context, controller.text.trim());
                      }
                    },
                    child: const Text('Salvar'))
              ],
            ));
    controller.dispose();
    if (value != null && mounted) {
      await auth.saveSettings(auth.settings.copyWith(studentPassword: value));
    }
  }

  Future<void> _connectMoodle() async {
    final result = await connectQuizMoodle(context, _definition!);
    if (result == null || !mounted) return;
    await _save(_definition!.copyWith(
        mode: 'moodle',
        moodleBaseUrl: result.baseUrl,
        moodleCourseId: result.courseId,
        moodleQuizId: result.quizId,
        question: result.quizName));
  }

  @override
  Widget build(BuildContext context) {
    final definition = _definition;
    if (definition == null) {
      return Scaffold(body: Center(child: Text(_error ?? 'Carregando Quiz…')));
    }
    return Scaffold(
        body: QuizSlideSurface(
      // Same live panel while editing and presenting; keep the session
      // widget alive when PowerPoint switches between the two.
      key: ValueKey(_slide),
      definition: definition,
      onChanged: _save,
      onConfigure: _editQuestion,
      onPassword: _editPassword,
      onMoodle: _connectMoodle,
    ));
  }
}
