import 'dart:convert';
import 'package:http/http.dart' as http;
import '../application/presentation_agent.dart';

/// OpenAI-compatible endpoint; on web prefer an authenticated same-origin gateway.
class ChatCompletionsProvider implements PresentationAIProvider {
  final Uri endpoint;
  final String model;
  final String token;
  final http.Client Function() clientFactory;
  http.Client? _client;
  ChatCompletionsProvider({
    required this.endpoint,
    required this.model,
    this.token = '',
    http.Client Function()? clientFactory,
  }) : clientFactory = clientFactory ?? http.Client.new {
    if (!{'https', 'http'}.contains(endpoint.scheme) ||
        endpoint.host.isEmpty ||
        model.trim().isEmpty) {
      throw ArgumentError('Informe endpoint HTTP(S) e modelo.');
    }
  }
  @override
  Future<Map<String, dynamic>> complete(
    List<Map<String, dynamic>> messages,
    List<Map<String, Object?>> tools,
  ) async {
    final client = _client = clientFactory();
    try {
      final response = await client
          .post(
            endpoint,
            headers: {
              'content-type': 'application/json',
              if (token.isNotEmpty) 'authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'model': model,
              'messages': messages,
              'tools': [
                for (final tool in tools)
                  {
                    'type': 'function',
                    'function': {
                      ...tool,
                      'name': (tool['name'] as String).replaceAll('.', '__'),
                    },
                  },
              ],
            }),
          )
          .timeout(const Duration(minutes: 2));
      if (response.statusCode != 200) {
        // Do not echo provider response bodies: proxies may include credentials.
        throw StateError(
          'Provider HTTP ${response.statusCode}. Verifique endpoint, modelo e autenticaÃ§Ã£o.',
        );
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      return Map<String, dynamic>.from(
        (data['choices'] as List).first['message'] as Map,
      );
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
    }
  }

  @override
  void cancel() {
    _client?.close();
    _client = null;
  }
}
