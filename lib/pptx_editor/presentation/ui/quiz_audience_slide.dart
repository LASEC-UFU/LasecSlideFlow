import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:qr_flutter/qr_flutter.dart';
import '../../../core/utils/pptx_quiz_definition.dart';
import '../../../core/utils/question_serializer.dart';
import '../../../core/utils/quiz_slide_document.dart';
import '../../../domain/entities/question_entity.dart';
import '../../../presentation/widgets/question_engine_widget.dart';

/// The second display observes the host session and never starts a server.
class QuizAudienceSlide extends StatefulWidget {
  final String serverUrl;
  final PptxQuizDefinition definition;
  const QuizAudienceSlide(
      {super.key, required this.serverUrl, required this.definition});
  @override
  State<QuizAudienceSlide> createState() => _QuizAudienceSlideState();
}

class _QuizAudienceSlideState extends State<QuizAudienceSlide> {
  final _client = http.Client();
  Timer? _timer;
  QuestionEntity? _question;
  bool _polling = false;
  String _status = 'Aguardando início';

  /// URL exibida no QR Code; acompanha o IP atual da máquina do professor.
  late String _serverUrl = widget.serverUrl;

  @override
  void initState() {
    super.initState();
    if (widget.definition.mode == 'local') {
      try {
        _question = QuizSlideDocument.questions(widget.definition).firstOrNull;
      } catch (_) {}
    }
    _poll();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
  }

  @override
  void didUpdateWidget(QuizAudienceSlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.serverUrl != widget.serverUrl) _serverUrl = widget.serverUrl;
  }

  /// Consulta o servidor do professor (mesma máquina, via loopback) para
  /// obter a URL atual. Se o IP mudou, o QR Code é gerado novamente.
  Future<void> _refreshAddress() async {
    final initial = Uri.tryParse(widget.serverUrl);
    if (initial == null || !initial.hasPort) return;
    final sources = [
      Uri(scheme: 'http', host: '127.0.0.1', port: initial.port),
      if (Uri.tryParse(_serverUrl) case final current?) current,
    ];
    for (final base in sources) {
      try {
        final response = await _client
            .get(base.replace(path: '/api/address'))
            .timeout(const Duration(seconds: 2));
        if (response.statusCode != 200) continue;
        final url = (jsonDecode(response.body) as Map)['serverUrl'];
        if (url is String && url.isNotEmpty && url != _serverUrl && mounted) {
          setState(() => _serverUrl = url);
        }
        return;
      } catch (_) {}
    }
  }

  Future<void> _poll() async {
    if (_polling || widget.serverUrl.isEmpty) return;
    _polling = true;
    try {
      await _refreshAddress();
      final response = await _client
          .get(Uri.parse('$_serverUrl/api/state'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) throw StateError('Servidor indisponível');
      final state = jsonDecode(response.body) as Map;
      final slot = state['currentSlot'] as int? ?? 0;
      QuestionEntity? question;
      if (slot > 0) {
        final payload = await _client
            .get(Uri.parse('$_serverUrl/api/question/$slot'))
            .timeout(const Duration(seconds: 5));
        if (payload.statusCode == 200) {
          question = QuestionSerializer.fromJson(
              jsonDecode(payload.body) as Map<String, dynamic>);
        }
      }
      if (mounted) {
        setState(() {
          if (question != null) _question = question;
          _status = switch (state['status']) {
            'active' => 'Questão aberta para respostas',
            'closed' => 'Questão encerrada',
            'finished' => 'Quiz finalizado',
            _ => 'Aguardando início',
          };
        });
      }
    } catch (_) {
      if (mounted) setState(() => _status = 'Reconectando à sessão…');
    } finally {
      _polling = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
      color: const Color(0xFF100B29),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ListView(children: [
          Row(children: [
            if (_serverUrl.isNotEmpty)
              Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(8),
                  child: QrImageView(
                      key: ValueKey(_serverUrl),
                      data: _serverUrl,
                      size: 220,
                      backgroundColor: Colors.white)),
            const SizedBox(width: 24),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text('Quiz',
                      style: Theme.of(context).textTheme.headlineLarge),
                  Text(_status, style: Theme.of(context).textTheme.titleLarge),
                  SelectableText(_serverUrl),
                ])),
          ]),
          const SizedBox(height: 24),
          if (widget.definition.unsupportedReason case final reason?)
            Text(reason, style: Theme.of(context).textTheme.titleMedium),
          if (_question != null)
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: QuestionEngineWidget(
                        question: _question!,
                        mode: QuestionEngineMode.preview))),
        ]),
      ));
}
