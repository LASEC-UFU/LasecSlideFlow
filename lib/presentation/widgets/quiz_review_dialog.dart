import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../controllers/professor_controller.dart';

Future<void> showQuizReviewDialog(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) =>
        _ReviewDialog(professor: context.read<ProfessorController>()));

class _ReviewDialog extends StatefulWidget {
  final ProfessorController professor;
  const _ReviewDialog({required this.professor});
  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  late Future<List<Map<String, dynamic>>> _pending =
      widget.professor.pendingReviews();
  final _scores = <int, TextEditingController>{};
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    for (final c in _scores.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _grade(Map<String, dynamic> answer) async {
    final id = (answer['id'] as num).toInt();
    final score = int.tryParse(_scores[id]!.text);
    if (score == null || score < 0) {
      setState(() =>
          _error = 'Digite uma pontuação inteira, maior ou igual a zero.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.professor.gradeReview(id, score);
      if (mounted) setState(() => _pending = widget.professor.pendingReviews());
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Corrigir respostas dissertativas'),
        content: SizedBox(
            width: 650,
            height: 450,
            child: FutureBuilder<List<Map<String, dynamic>>>(
                future: _pending,
                builder: (context, snapshot) {
                  if (snapshot.hasError) return Text('${snapshot.error}');
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.data!.isEmpty) {
                    return const Center(
                        child: Text('Nenhuma resposta aguardando correção.'));
                  }
                  return ListView(children: [
                    if (_error != null) Text(_error!),
                    for (final answer in snapshot.data!)
                      Card(
                          child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                        '${answer['studentName']} — questão ${answer['questionSlot']}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium),
                                    SelectableText((answer['answerData'] as Map)
                                        .values
                                        .join('\n')),
                                    Row(children: [
                                      Expanded(
                                          child: TextField(
                                              controller: _scores.putIfAbsent(
                                                  (answer['id'] as num).toInt(),
                                                  () => TextEditingController(
                                                      text: '0')),
                                              keyboardType:
                                                  TextInputType.number,
                                              decoration: const InputDecoration(
                                                  labelText:
                                                      'Pontos atribuídos'))),
                                      FilledButton(
                                          onPressed: _saving
                                              ? null
                                              : () => _grade(answer),
                                          child: const Text('Registrar nota'))
                                    ]),
                                  ]))),
                  ]);
                })),
        actions: [
          TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: const Text('Fechar'))
        ],
      );
}
