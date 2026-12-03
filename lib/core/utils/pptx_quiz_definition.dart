import 'dart:convert';

import 'pptx_quiz_marker.dart';

/// Resultado da leitura de um marcador `{QUIZ}`.
enum QuizDefinitionStatus {
  /// `quiz_data` v1 decodificado.
  valid,

  /// Marcador legado sem `quiz_data` (somente opções `quiz_tempo`, ...).
  /// É migrado para v1 na próxima gravação.
  legacyOptions,

  /// `quiz_data` com `schemaVersion` diferente da suportada. O marcador
  /// original é preservado byte a byte e o Quiz não pode ser executado.
  unsupportedVersion,

  /// `quiz_data` corrompido (Base64/JSON inválido). Também é preservado e
  /// não executa.
  malformed,
}

/// Definicao de Quiz embutida no texto alternativo do proprio objeto PPTX.
///
/// O valor `quiz_data` usa Base64 URL-safe para que texto, acentos e sinais do
/// JSON nao sejam confundidos com a sintaxe de opcoes do marcador `{QUIZ}`.
/// Esta estrutura e compartilhada pelo Editor Desktop e pelo add-in Office.js.
///
/// Credenciais nunca são gravadas: a senha dos alunos é configuração local do
/// professor. `studentPassword` de decks antigos é lida apenas para sinalizar
/// sua presença ([hadLegacyCredentials]) e é descartada na próxima gravação.
class PptxQuizDefinition {
  static const schemaVersion = 1;
  static const markerKey = 'data';

  static const maxPoints = 1000000;
  static const maxDurationSeconds = 86400;
  static const maxChoices = 64;

  /// Tipos de questão Moodle conhecidos pelo editor/runtime. Outros tipos
  /// Moodle com identificador válido são preservados (banco importado).
  static const supportedTypes = {
    'calculated',
    'multichoice',
    'truefalse',
    'shortanswer',
    'numerical',
    'essay',
    'match',
    'matching',
    'ordering',
    'gapselect',
    'ddwtos',
    'multianswer',
    'description',
    'calculatedmulti',
    'calculatedsimple',
  };

  static const supportedModes = {'local', 'moodle'};

  static final _typePattern = RegExp(r'^[a-z][a-z0-9_]{0,63}$');

  /// Identificador de tipo de questão estruturalmente válido.
  static bool isValidType(String type) => _typePattern.hasMatch(type);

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
  final String moodleXml;

  /// Campos desconhecidos preservados para compatibilidade futura. Nunca
  /// contém chaves de credencial (ver [isCredentialKey]).
  final Map<String, dynamic> extra;

  final QuizDefinitionStatus status;

  /// Marcador original de uma versão não suportada ou corrompida. Quando
  /// presente, [toMarker] o devolve sem alteração.
  final String? preservedMarker;

  /// O marcador lido continha senha/token; ele não será regravado.
  final bool hadLegacyCredentials;

  /// Problemas encontrados ao decodificar (valores fora do intervalo,
  /// tipos inválidos). Valores corrigidos são informados aqui.
  final List<String> decodeIssues;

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
    this.moodleXml = '',
    this.extra = const {},
    this.status = QuizDefinitionStatus.valid,
    this.preservedMarker,
    this.hadLegacyCredentials = false,
    this.decodeIssues = const [],
  });

  /// Pode ser apresentado e executado por este SlideFlow.
  bool get isSupported =>
      status == QuizDefinitionStatus.valid ||
      status == QuizDefinitionStatus.legacyOptions;

  /// Mensagem para o usuário quando [isSupported] é falso.
  String? get unsupportedReason => switch (status) {
        QuizDefinitionStatus.unsupportedVersion =>
          'Este Quiz foi criado por uma versão mais nova do SlideFlow e não '
              'pode ser executado ou editado aqui. A configuração original '
              'foi preservada.',
        QuizDefinitionStatus.malformed =>
          'A configuração deste Quiz está corrompida e não pode ser '
              'executada. O texto original foi preservado.',
        _ => null,
      };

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
        moodleXml: moodleXml ?? this.moodleXml,
        extra: extra,
        // Uma definição não suportada continua preservada mesmo se alguém
        // tentar editá-la; a UI bloqueia a edição antes disso.
        status: status,
        preservedMarker: preservedMarker,
        hadLegacyCredentials: hadLegacyCredentials,
      );

  factory PptxQuizDefinition.fromMarker(String? source) {
    final marker = PptxQuizMarker.parse(source ?? '');
    final encoded = marker?.option([markerKey]);
    if (encoded == null) {
      // Marcador legado só com opções; schema "v0".
      return PptxQuizDefinition(
        status: QuizDefinitionStatus.legacyOptions,
        durationSeconds: _boundedInt(
            marker?.intOption(['tempo', 'seconds']), 0, maxDurationSeconds, 30),
        type: _knownType(marker?.option(['tipo', 'type'])) ?? 'multichoice',
        developerMode: marker?.boolOption(['dev', 'developer_mode']) ?? false,
        startOnFirstResponse: marker?.boolOption([
              'start_first',
              'start_on_first_response',
            ]) ??
            false,
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(encoded))));
    } catch (_) {
      return PptxQuizDefinition(
        status: QuizDefinitionStatus.malformed,
        preservedMarker: source,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      return PptxQuizDefinition(
        status: QuizDefinitionStatus.malformed,
        preservedMarker: source,
      );
    }
    if (decoded['schemaVersion'] != schemaVersion) {
      return PptxQuizDefinition(
        status: QuizDefinitionStatus.unsupportedVersion,
        preservedMarker: source,
      );
    }
    return _fromV1(decoded);
  }

  static PptxQuizDefinition _fromV1(Map<String, dynamic> decoded) {
    final issues = <String>[];
    final rawChoices = decoded['choices'];
    if (rawChoices != null && rawChoices is! List) {
      issues.add('choices não é uma lista');
    }
    final choices = (rawChoices is List ? rawChoices : const [])
        .take(maxChoices)
        .map((value) => value?.toString() ?? '')
        .toList();
    while (choices.length < 4) {
      choices.add('');
    }

    int bounded(String key, int min, int max, int fallback) {
      final value = decoded[key];
      if (value == null) return fallback;
      final parsed = value is num ? value.toInt() : int.tryParse('$value');
      if (parsed == null) {
        issues.add('$key inválido');
        return fallback;
      }
      if (parsed < min || parsed > max) {
        issues.add('$key fora do intervalo $min..$max');
      }
      return parsed.clamp(min, max).toInt();
    }

    final rawType = decoded['type']?.toString() ?? 'multichoice';
    final type = _knownType(rawType);
    if (type == null) issues.add('tipo de questão inválido: $rawType');
    final rawMode = decoded['mode']?.toString() ?? 'local';
    if (!supportedModes.contains(rawMode)) {
      issues.add('modo desconhecido: $rawMode');
    }

    final extra = <String, dynamic>{};
    var hadCredentials = false;
    for (final entry in decoded.entries) {
      if (isCredentialKey(entry.key)) {
        hadCredentials = true;
        continue;
      }
      if (_knownKeys.contains(entry.key)) continue;
      final (value, nestedCredentials) = _withoutCredentials(entry.value);
      hadCredentials |= nestedCredentials;
      extra[entry.key] = value;
    }

    return PptxQuizDefinition(
      extra: Map<String, dynamic>.unmodifiable(extra),
      moodleXml: decoded['moodleXml']?.toString() ?? '',
      question: decoded['question']?.toString() ?? '',
      choices: choices,
      correctIndex: bounded('correctIndex', 0, choices.length - 1, 0),
      points: bounded('points', 0, maxPoints, 1),
      showFeedback: decoded['showFeedback'] != false,
      durationSeconds: bounded('durationSeconds', 0, maxDurationSeconds, 30),
      type: type ?? 'multichoice',
      developerMode: decoded['developerMode'] == true,
      startOnFirstResponse: decoded['startOnFirstResponse'] != false,
      mode: rawMode == 'moodle' ? 'moodle' : 'local',
      moodleBaseUrl: decoded['moodleBaseUrl']?.toString() ?? '',
      moodleCourseId: _optionalInt(decoded['moodleCourseId']),
      moodleQuizId: _optionalInt(decoded['moodleQuizId']),
      hadLegacyCredentials: hadCredentials,
      decodeIssues: List.unmodifiable(issues),
    );
  }

  /// Validação estrutural estrita, usada antes de gravar um marcador.
  ///
  /// Rascunhos (pergunta vazia, alternativas vazias) são válidos; só valores
  /// que o runtime não sabe interpretar ou que vazariam credenciais são
  /// rejeitados.
  List<String> validate() {
    if (!isSupported) return [unsupportedReason!];
    final issues = <String>[...decodeIssues];
    if (!isValidType(type)) issues.add('tipo de questão inválido: $type');
    if (!supportedModes.contains(mode)) issues.add('modo desconhecido: $mode');
    if (choices.length > maxChoices) {
      issues.add('mais de $maxChoices alternativas');
    }
    if (correctIndex < 0 || correctIndex >= choices.length) {
      issues.add('correctIndex não corresponde a uma alternativa');
    }
    if (points < 0 || points > maxPoints) issues.add('points fora do intervalo');
    if (durationSeconds < 0 || durationSeconds > maxDurationSeconds) {
      issues.add('durationSeconds fora do intervalo');
    }
    if (mode == 'moodle') {
      final uri = Uri.tryParse(moodleBaseUrl);
      if (moodleBaseUrl.isNotEmpty &&
          (uri == null ||
              !(uri.scheme == 'https' || uri.scheme == 'http') ||
              uri.host.isEmpty ||
              uri.userInfo.isNotEmpty ||
              uri.queryParameters.keys.any(isCredentialKey))) {
        issues.add('moodleBaseUrl inválida ou contém credenciais');
      }
      if ((moodleCourseId ?? 1) <= 0 || (moodleQuizId ?? 1) <= 0) {
        issues.add('IDs Moodle devem ser positivos');
      }
    }
    if (extra.keys.any(isCredentialKey)) {
      issues.add('campos de credencial não podem ser gravados no deck');
    }
    return issues;
  }

  /// Representação JSON v1 (sem credenciais) gravada em `quiz_data`.
  Map<String, Object?> toJson() => {
        ...(_withoutCredentials(extra).$1 as Map<String, dynamic>),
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
      };

  String toMarker({String? existingDescription}) {
    final preserved = preservedMarker;
    if (preserved != null) return preserved;
    final payload = base64Url
        .encode(utf8.encode(jsonEncode(toJson())))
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

  /// Chaves que indicam segredo e nunca vão para o PPTX.
  static bool isCredentialKey(String key) {
    final normalized = key.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    return const [
      'password',
      'passwd',
      'senha',
      'token',
      'secret',
      'apikey',
      'sesskey',
      'cookie',
      'authorization',
      'credential',
    ].any(normalized.contains);
  }

  static const _knownKeys = {
    'schemaVersion',
    'moodleXml',
    'type',
    'question',
    'choices',
    'correctIndex',
    'points',
    'showFeedback',
    'durationSeconds',
    'developerMode',
    'startOnFirstResponse',
    'mode',
    'moodleBaseUrl',
    'moodleCourseId',
    'moodleQuizId',
  };

  static (Object?, bool) _withoutCredentials(Object? value) {
    if (value is Map) {
      var found = false;
      final result = <String, dynamic>{};
      for (final entry in value.entries) {
        final key = '${entry.key}';
        if (isCredentialKey(key)) {
          found = true;
          continue;
        }
        final (child, nested) = _withoutCredentials(entry.value);
        found |= nested;
        result[key] = child;
      }
      return (result, found);
    }
    if (value is List) {
      var found = false;
      final result = [
        for (final item in value)
          () {
            final (child, nested) = _withoutCredentials(item);
            found |= nested;
            return child;
          }()
      ];
      return (result, found);
    }
    return (value, false);
  }

  static String? _knownType(String? value) {
    if (value == null) return null;
    final normalized = value.trim().toLowerCase();
    return isValidType(normalized) ? normalized : null;
  }

  static int _boundedInt(Object? value, int min, int max, int fallback) {
    final parsed = value is num ? value.toInt() : int.tryParse('$value');
    if (parsed == null) return fallback;
    return parsed.clamp(min, max).toInt();
  }

  static int? _optionalInt(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value');
}
