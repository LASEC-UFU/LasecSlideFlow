import 'package:flutter/material.dart';
import '../application/presentation_agent.dart';
import '../application/presentation_tools.dart';
import '../infrastructure/chat_completions_provider.dart';

class PresentationAgentPanel extends StatefulWidget {
  final PresentationTools tools;
  final Future<String?> Function() preview;
  const PresentationAgentPanel({
    super.key,
    required this.tools,
    required this.preview,
  });
  @override
  State<PresentationAgentPanel> createState() => _PresentationAgentPanelState();
}

class _PresentationAgentPanelState extends State<PresentationAgentPanel> {
  final _prompt = TextEditingController();
  PresentationAgent? _agent;
  String _endpoint = 'https://api.openai.com/v1/chat/completions';
  String _model = '';
  @override
  void dispose() {
    _agent?.dispose();
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _configure() async {
    final endpoint = TextEditingController(text: _endpoint);
    final model = TextEditingController(text: _model);
    final token = TextEditingController();
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Conectar agente'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Use um serviÃ§o compatÃ­vel com OpenAI. No navegador, prefira seu gateway autenticado. A credencial fica somente nesta sessÃ£o.',
                ),
                TextField(
                  controller: endpoint,
                  decoration: const InputDecoration(
                    labelText: 'URL de chat completions',
                  ),
                ),
                TextField(
                  controller: model,
                  decoration: const InputDecoration(
                    labelText: 'Modelo disponÃ­vel na sua conta',
                  ),
                ),
                TextField(
                  controller: token,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Token / chave (opcional para gateway)',
                  ),
                ),
                if (error != null)
                  Text(error!, style: const TextStyle(color: Colors.red)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                try {
                  final provider = ChatCompletionsProvider(
                    endpoint: Uri.parse(endpoint.text.trim()),
                    model: model.text.trim(),
                    token: token.text.trim(),
                  );
                  final previous = _agent;
                  setState(() {
                    _endpoint = endpoint.text.trim();
                    _model = model.text.trim();
                    _agent = PresentationAgent(
                      widget.tools,
                      provider,
                      preview: widget.preview,
                    );
                  });
                  // Existing messages remain useful when changing provider/model.
                  if (previous != null) {
                    _agent!.messages.addAll(previous.messages);
                  }
                  previous?.dispose();
                  Navigator.pop(dialogContext);
                } catch (_) {
                  update(() => error = 'Confira a URL e informe um modelo.');
                }
              },
              child: const Text('Conectar'),
            ),
          ],
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    endpoint.dispose();
    model.dispose();
    token.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final agent = _agent;
    if (agent == null) {
      return Column(
        children: [
          const Text('Agente de apresentaÃ§Ãµes'),
          const Text(
            'Edite slides, camadas, notas e sequÃªncia por linguagem natural.',
          ),
          FilledButton(
            onPressed: _configure,
            child: const Text('Conectar modelo'),
          ),
        ],
      );
    }
    return ListenableBuilder(
      listenable: agent,
      builder: (context, _) => Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Agente Â· $_model',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: 'Configurar agente',
                onPressed: agent.busy ? null : _configure,
                icon: const Icon(Icons.settings),
              ),
            ],
          ),
          SizedBox(
            height: 250,
            child: ListView(
              children: [
                for (final message in agent.messages)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: SelectableText(
                      '${message.role}: ${message.text}',
                      style: TextStyle(
                        color: message.role == 'error'
                            ? Theme.of(context).colorScheme.error
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (agent.busy) const LinearProgressIndicator(),
          TextField(
            controller: _prompt,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(
              hintText: 'O que deseja mudar na apresentaÃ§Ã£o?',
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (agent.busy)
                TextButton(
                  onPressed: agent.cancel,
                  child: const Text('Interromper'),
                ),
              FilledButton(
                onPressed: agent.busy
                    ? null
                    : () {
                        final prompt = _prompt.text;
                        if (prompt.trim().isEmpty) return;
                        _prompt.clear();
                        agent.send(prompt);
                      },
                child: const Text('Enviar'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
