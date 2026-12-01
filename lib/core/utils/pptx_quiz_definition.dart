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
  final String mode;
  final String moodleBaseUrl;
  final int? moodleCourseId;
  final int? moodleQuizId;
  final String studentPassword;
  final String moodleXml;
  final Map<String, dynamic> extra;

  const PptxQuizDefinition({
    this.question = '',
    this.choices = const ['', '', '', ''],
    this.correctIndex = 0,
    this.points = 1,
    this.showFeedback = true,
    this.durationSeconds = 30,
    this.type = 'multichoice',
    this.developerMode = false,
    this.startOnFirstResponse = true,
    this.mode = 'local',
    this.moodleBaseUrl = '',
    this.moodleCourseId,
    this.moodleQuizId,
    this.studentPassword = '123456',
    this.moodleXml = '',
    this.extra = const {},
  });

  PptxQuizDefinition copyWith({
    String? question,
    List<String>? choices,
    int? correctIndex,
    int? points,
    bool? showFeedback,
    int? durationSeconds,
    String? type,
    bool? developerMode,
    bool? startOnFirstResponse,
    String? mode,
    String? moodleBaseUrl,
    int? moodleCourseId,
    int? moodleQuizId,
    String? studentPassword,
    String? moodleXml,
  }) =>
      PptxQuizDefinition(
        question: question ?? this.question,
        choices: choices ?? this.choices,
        correctIndex: correctIndex ?? this.correctIndex,
        points: points ?? this.points,
        showFeedback: showFeedback ?? this.showFeedback,
        durationSeconds: durationSeconds ?? this.durationSeconds,
        type: type ?? this.type,
        developerMode: developerMode ?? this.developerMode,
        startOnFirstResponse: startOnFirstResponse ?? this.startOnFirstResponse,
        mode: mode ?? this.mode,
        moodleBaseUrl: moodleBaseUrl ?? this.moodleBaseUrl,
        moodleCourseId: moodleCourseId ?? this.moodleCourseId,
        moodleQuizId: moodleQuizId ?? this.moodleQuizId,
        studentPassword: studentPassword ?? this.studentPassword,
        moodleXml: moodleXml ?? this.moodleXml,
        extra: extra,
      );

  factory PptxQuizDefinition.fromMarker(String? source) {
    final marker = PptxQuizMarker.parse(source ?? '');
    final encoded = marker?.option([markerKey]);
    if (encoded == null) {
      return PptxQuizDefinition(
        durationSeconds: marker?.intOption(['tempo', 'seconds']) ?? 30,
        type: marker?.option(['tipo', 'type']) ?? 'multichoice',
        developerMode: marker?.boolOption(['dev', 'developer_mode']) ?? false,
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
          .toList();
      while (choices.length < 4) {
        choices.add('');
      }
      return PptxQuizDefinition(
        extra: Map<String, dynamic>.unmodifiable(decoded),
        moodleXml: decoded['moodleXml']?.toString() ?? '',
        question: decoded['question']?.toString() ?? '',
        choices: choices,
        correctIndex:
            _boundedInt(decoded['correctIndex'], 0, choices.length - 1, 0),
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
        startOnFirstResponse: decoded['startOnFirstResponse'] != false,
        mode: decoded['mode'] == 'moodle' ? 'moodle' : 'local',
        moodleBaseUrl: decoded['moodleBaseUrl']?.toString() ?? '',
        moodleCourseId: _optionalInt(decoded['moodleCourseId']),
        moodleQuizId: _optionalInt(decoded['moodleQuizId']),
        studentPassword: decoded['studentPassword']?.toString() ?? '123456',
      );
    } on FormatException {
      return const PptxQuizDefinition();
    } catch (_) {
      return const PptxQuizDefinition();
    }
  }

  String toMarker({String? existingDescription}) {
    final payload = base64Url
        .encode(utf8.encode(jsonEncode({
          ...extra,
          'moodleXml': moodleXml,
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
          'mode': mode,
          if (moodleBaseUrl.isNotEmpty) 'moodleBaseUrl': moodleBaseUrl,
          if (moodleCourseId != null) 'moodleCourseId': moodleCourseId,
          if (moodleQuizId != null) 'moodleQuizId': moodleQuizId,
          'studentPassword': studentPassword,
        })))
        .replaceAll('=', '');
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

  static int? _optionalInt(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value');
}
