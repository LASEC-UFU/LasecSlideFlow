import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../../core/utils/pptx_quiz_definition.dart';
import '../../../data/datasources/moodle_datasource.dart';
import '../../../core/services/moodle_session_memory.dart';

typedef MoodleQuizSelection = ({
  String baseUrl,
  int courseId,
  int quizId,
  String quizName
});
Future<MoodleQuizSelection?> connectQuizMoodle(
        BuildContext context, PptxQuizDefinition previous) =>
    showDialog<MoodleQuizSelection>(
        context: context, builder: (_) => _MoodleDialog(previous: previous));

class _MoodleDialog extends StatefulWidget {
  final PptxQuizDefinition previous;
  const _MoodleDialog({required this.previous});
  @override
  State<_MoodleDialog> createState() => _MoodleDialogState();
}

class _MoodleDialogState extends State<_MoodleDialog> {
  late final _url = TextEditingController(text: widget.previous.moodleBaseUrl);
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _client = http.Client();
  late final _moodle = MoodleDatasource(_client);
  bool _busy = false;
  String _error = '';
  String _token = '';
  String _connectedUrl = '';
  List<Map<String, dynamic>> _courses = [];
  List<Map<String, dynamic>> _quizzes = [];
  int? _courseId;
  int? _quizId;

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = '';
      _courses = [];
      _quizzes = [];
      _courseId = null;
      _quizId = null;
    });
    try {
      final url = _url.text.trim().replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.tryParse(url);
      if (uri == null ||
          !uri.hasAuthority ||
          !const {'http', 'https'}.contains(uri.scheme)) {
        throw const FormatException('Informe o endereço completo do Moodle.');
      }
      final response = await _moodle
          .login(url, _username.text.trim(), _password.text)
          .timeout(const Duration(seconds: 30));
      final token = '${response['token']}';
      final courses = await _moodle
          .getCourses(url, token, (response['userId'] as num).toInt())
          .timeout(const Duration(seconds: 30));
      if (!mounted) return;
      MoodleSessionMemory.remember(url, _username.text.trim(), response);
      _password.clear();
      _token = token;
      _connectedUrl = url;
      _courses = courses;
      if (courses.isEmpty) {
        _error = 'Esta conta não possui cursos disponíveis.';
      } else {
        await _loadQuizzes((courses.first['id'] as num).toInt());
      }
    } catch (error) {
      if (mounted) _error = '$error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadQuizzes(int courseId) async {
    if (mounted) {
      setState(() {
        _busy = true;
        _courseId = courseId;
        _quizId = null;
        _quizzes = [];
        _error = '';
      });
    }
    try {
      final quizzes = await _moodle
          .getQuizzesByCourse(_connectedUrl, _token, courseId)
          .timeout(const Duration(seconds: 30));
      if (!mounted) return;
      _quizzes = quizzes;
      if (quizzes.isNotEmpty) {
        _quizId = (quizzes.first['id'] as num).toInt();
      } else {
        _error =
            'Este curso não possui questionários disponíveis para esta conta.';
      }
    } catch (error) {
      if (mounted) _error = '$error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _select() {
    final quiz = _quizzes.firstWhere((q) => q['id'] == _quizId);
    Navigator.pop(context, (
      baseUrl: _connectedUrl,
      courseId: _courseId!,
      quizId: _quizId!,
      quizName: '${quiz['name'] ?? 'Questionário Moodle'}'
    ));
  }

  @override
  void dispose() {
    _client.close();
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Abrir questionário do Moodle'),
        content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: _url,
                  enabled: !_busy,
                  decoration: const InputDecoration(
                      labelText: 'Endereço do Moodle',
                      hintText: 'https://moodle.exemplo.br')),
              TextField(
                  controller: _username,
                  enabled: !_busy,
                  decoration:
                      const InputDecoration(labelText: 'Usuário Moodle')),
              TextField(
                  controller: _password,
                  enabled: !_busy,
                  obscureText: true,
                  onSubmitted: (_) {
                    if (!_busy) _connect();
                  },
                  decoration: const InputDecoration(labelText: 'Senha Moodle')),
              const SizedBox(height: 12),
              FilledButton.icon(
                  onPressed: _busy ? null : _connect,
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.cloud_sync_outlined),
                  label:
                      Text(_busy ? 'Conectando…' : 'Conectar e listar cursos')),
              if (_courses.isNotEmpty)
                DropdownButtonFormField<int>(
                    key: ValueKey('course-$_courseId'),
                    initialValue: _courseId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Curso'),
                    items: [
                      for (final course in _courses)
                        DropdownMenuItem(
                            value: (course['id'] as num).toInt(),
                            child: Text(
                                '${course['fullname'] ?? course['shortname']}',
                                overflow: TextOverflow.ellipsis))
                    ],
                    onChanged: _busy
                        ? null
                        : (id) {
                            if (id != null) _loadQuizzes(id);
                          }),
              if (_quizzes.isNotEmpty)
                DropdownButtonFormField<int>(
                    key: ValueKey('quiz-$_quizId'),
                    initialValue: _quizId,
                    isExpanded: true,
                    decoration:
                        const InputDecoration(labelText: 'Questionário'),
                    items: [
                      for (final quiz in _quizzes)
                        DropdownMenuItem(
                            value: (quiz['id'] as num).toInt(),
                            child: Text('${quiz['name']}',
                                overflow: TextOverflow.ellipsis))
                    ],
                    onChanged:
                        _busy ? null : (id) => setState(() => _quizId = id)),
              if (_error.isNotEmpty)
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(_error,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error))),
              const SizedBox(height: 12),
              const Text(
                  'Cada aluno usará sua própria conta Moodle. Sua senha e seu token não são gravados na apresentação.'),
            ]))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: !_busy && _courseId != null && _quizId != null
                  ? _select
                  : null,
              child: const Text('Usar este questionário'))
        ],
      );
}
