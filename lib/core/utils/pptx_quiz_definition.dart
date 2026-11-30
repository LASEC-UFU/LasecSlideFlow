import 'dart:convert';

import 'pptx_quiz_marker.dart';

/// Definicao de Quiz embutida no texto alternativo do proprio objeto PPTX.
///
/// O valor `quiz_data` usa Base64 URL-safe para que texto, acentos e sinais do
/// JSON nao sejam confundidos com a sintaxe de opcoes do marcador `{QUIZ}`.
/// Esta estrutura e compartilhada pelo Editor Desktop e pelo add-in Office.js.
class PptxQuizDefinition {
  static const schemaVersion = 1;
  static const markerKey = 'data';

  final String question;
  final List<String> choices;
  final int correctIndex;
  final int points;
  final bool showFeedback;
  final int durationSeconds;
  final String type;
  final bool developerMode;
  final bool startOnFirstResponse;

  const PptxQuizDefinition({
    this.question = '',
    this.choices = const ['', '', '', ''],
    this.correctIndex = 0,
    this.points = 1,
    this.showFeedback = true,
    this.durationSeconds = 30,
    this.type = 'multichoice',
    this.developerMode = false,
    this.startOnFirstResponse = false,
  });

  factory PptxQuizDefinition.fromMarker(String? source) {
    final marker = PptxQuizMarker.parse(source ?? '');
    final encoded = marker?.option([markerKey]);
    if (encoded == null) {
      return PptxQuizDefinition(
        durationSeconds: marker?.intOption(['tempo', 'seconds']) ?? 30,
        type: marker?.option(['tipo', 'type']) ?? 'multichoice',
        developerMode:
            marker?.boolOption(['dev', 'developer_mode']) ?? false,
        startOnFirstResponse: marker?.boolOption([
              'start_first',
              'start_on_first_response',
            ]) ??
            false,
      );
    }
    try {
      final normalized = base64Url.normalize(encoded);
      final decoded = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (decoded is! Map<String, dynamic> ||
          decoded['schemaVersion'] != schemaVersion) {
        return const PptxQuizDefinition();
      }
      final choices = (decoded['choices'] as List? ?? const [])
          .map((value) => value.toString())
          .take(4)
          .toList();
      while (choices.length < 4) {
        choices.add('');
      }
      return PptxQuizDefinition(
        question: decoded['question']?.toString() ?? '',
        choices: choices,
        correctIndex: _boundedInt(decoded['correctIndex'], 0, 3, 0),
        points: _boundedInt(decoded['points'], 0, 1000000, 1),
        showFeedback: decoded['showFeedback'] != false,
        durationSeconds: _boundedInt(
          decoded['durationSeconds'],
          0,
          86400,
          30,
        ),
        type: decoded['type']?.toString() ?? 'multichoice',
        developerMode: decoded['developerMode'] == true,
        startOnFirstResponse: decoded['startOnFirstResponse'] == true,
      );
    } on FormatException {
      return const PptxQuizDefinition();
    } catch (_) {
      return const PptxQuizDefinition();
    }
  }

  String toMarker({String? existingDescription}) {
    final payload = base64Url.encode(utf8.encode(jsonEncode({
          'schemaVersion': schemaVersion,
          'type': type,
          'question': question,
          'choices': choices,
          'correctIndex': correctIndex,
          'points': points,
          'showFeedback': showFeedback,
          'durationSeconds': durationSeconds,
          'developerMode': developerMode,
          'startOnFirstResponse': startOnFirstResponse,
        }))).replaceAll('=', '');
    final accessibleText = removeMarker(existingDescription ?? '');
    final marker = '{QUIZ}\nquiz_data=$payload';
    return accessibleText.isEmpty ? marker : '$accessibleText\n$marker';
  }

  static String removeMarker(String source) {
    final marker = PptxQuizMarker.parse(source);
    if (marker == null) return source.trim();
    final lines = source.split(RegExp(r'\r?\n'));
    final remaining = lines.where((line) {
      final trimmed = line.trim();
      return !RegExp(r'^\{\s*QUIZ(?:\s*[:;|][^{}]*)?\s*\}$',
              caseSensitive: false)
          .hasMatch(trimmed) &&
          !RegExp(r'^quiz_[a-zA-Z0-9_.-]+\s*=', caseSensitive: false)
              .hasMatch(trimmed);
    }).join('\n');
    return remaining.trim();
  }

  static int _boundedInt(Object? value, int min, int max, int fallback) {
    final parsed = value is num ? value.toInt() : int.tryParse('$value');
    if (parsed == null) return fallback;
    return parsed.clamp(min, max).toInt();
  }
}
