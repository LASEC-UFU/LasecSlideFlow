/// Marcador de quiz usado dentro do texto alternativo de um objeto no PPTX.
///
/// Exemplo no painel "Texto Alternativo" do PowerPoint:
/// ```text
/// {QUIZ}
/// quiz_tempo=30
/// quiz_tipo=multichoice
/// ```
/// O PowerPoint ignora esse metadado; o SlideFlow usa-o para transformar o
/// slide em uma atividade interativa.
class PptxQuizMarker {
  const PptxQuizMarker({required this.source, this.options = const {}});

  final String source;
  final Map<String, String> options;

  String? option(List<String> keys) {
    for (final key in keys) {
      final value = options[_normalizeKey(key)];
      if (value != null && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  int? intOption(List<String> keys) => int.tryParse(option(keys) ?? '');

  bool? boolOption(List<String> keys) {
    return switch ((option(keys) ?? '').toLowerCase()) {
      '1' || 'true' || 'yes' || 'sim' || 'on' => true,
      '0' || 'false' || 'no' || 'nao' || 'não' || 'off' => false,
      _ => null,
    };
  }

  static PptxQuizMarker? parse(String source) {
    final trimmed = source.trim();
    if (trimmed.isEmpty) return null;
    final options = <String, String>{};
    var markerFound = false;
    for (final match in RegExp(r'\{([^{}]+)\}').allMatches(trimmed)) {
      final content = match.group(1)?.trim() ?? '';
      final command = RegExp(
        r'^(quiz)(?:\s*[:;|]\s*|\s+)?(.*)$',
        caseSensitive: false,
      ).firstMatch(content);
      if (command == null) continue;
      markerFound = true;
      final arguments = (command.group(2) ?? '').trim();
      if (arguments.isNotEmpty) options.addAll(_pairs(arguments));
    }
    if (!markerFound) return null;
    options.addAll(_prefixedOptions(trimmed));
    return PptxQuizMarker(source: trimmed, options: options);
  }

  static Map<String, String> _prefixedOptions(String source) {
    final result = <String, String>{};
    final matches = RegExp(
      r'''(?:^|[\s,;|])quiz[._:](?<key>[a-zA-Z0-9_\-.]+)\s*=\s*(?<value>"[^"]*"|'[^']*'|[^,;|\n\r]+)''',
      caseSensitive: false,
    ).allMatches(source);
    for (final match in matches) {
      final key = match.namedGroup('key');
      final value = match.namedGroup('value');
      if (key != null && value != null) {
        result[_normalizeKey(key)] = _value(value);
      }
    }
    return result;
  }

  static Map<String, String> _pairs(String source) {
    final result = <String, String>{};
    for (final match in RegExp(
      r'''(?<key>[a-zA-Z0-9_\-.]+)\s*=\s*(?<value>"[^"]*"|'[^']*'|[^,;|]+)''',
    ).allMatches(source)) {
      final key = match.namedGroup('key');
      final value = match.namedGroup('value');
      if (key != null && value != null) {
        result[_normalizeKey(key)] = _value(value);
      }
    }
    return result;
  }

  static String _normalizeKey(String key) =>
      key.trim().toLowerCase().replaceAll('-', '_').replaceAll('.', '_');

  static String _value(String value) {
    final trimmed = value.trim();
    if ((trimmed.startsWith('"') && trimmed.endsWith('"')) ||
        (trimmed.startsWith("'") && trimmed.endsWith("'"))) {
      return trimmed.substring(1, trimmed.length - 1).trim();
    }
    return trimmed;
  }
}
