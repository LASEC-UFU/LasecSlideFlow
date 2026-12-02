import 'dart:convert';

/// Versioned, host-independent payload for content that extends a conventional
/// slide. The payload contains data and references; it is not executable by
/// constructing this object.
class InteractiveActivity {
  final String id;
  final String slideId;
  final String type;
  final int schemaVersion;
  final Map<String, Object?> data;

  InteractiveActivity({
    required this.id,
    required this.slideId,
    required this.type,
    required this.schemaVersion,
    required Map<String, Object?> data,
  }) : data = _jsonObject(data, 'activity data');

  factory InteractiveActivity.fromJson(Map<String, Object?> json) {
    final data = json['data'];
    if (data is! Map) {
      throw const FormatException('Activity data must be an object.');
    }
    return InteractiveActivity(
      id: _requiredString(json['id'], 'activity id'),
      slideId: _requiredString(json['slideId'], 'slide id'),
      type: _requiredString(json['type'], 'activity type'),
      schemaVersion: _positiveInt(json['schemaVersion'], 'schema version'),
      data: Map<String, Object?>.from(data),
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'slideId': slideId,
        'type': type,
        'schemaVersion': schemaVersion,
        'data': data,
      };

  InteractiveActivity copyWith({
    String? id,
    String? slideId,
    String? type,
    int? schemaVersion,
    Map<String, Object?>? data,
  }) =>
      InteractiveActivity(
        id: id ?? this.id,
        slideId: slideId ?? this.slideId,
        type: type ?? this.type,
        schemaVersion: schemaVersion ?? this.schemaVersion,
        data: data ?? this.data,
      );

  static String _requiredString(Object? value, String name) {
    if (value is! String || value.trim().isEmpty || value.length > 256) {
      throw FormatException('Invalid $name.');
    }
    return value;
  }

  static int _positiveInt(Object? value, String name) {
    if (value is! int || value < 1) throw FormatException('Invalid $name.');
    return value;
  }

  static Map<String, Object?> _jsonObject(
      Map<String, Object?> value, String name) {
    try {
      final encoded = jsonEncode(value);
      final decoded = jsonDecode(encoded);
      if (decoded is! Map) throw const FormatException();
      return _freezeMap(Map<String, Object?>.from(decoded));
    } catch (_) {
      throw FormatException('$name must contain JSON-compatible values.');
    }
  }

  static Map<String, Object?> _freezeMap(Map<String, Object?> value) =>
      Map<String, Object?>.unmodifiable({
        for (final entry in value.entries) entry.key: _freeze(entry.value),
      });

  static Object? _freeze(Object? value) {
    if (value is Map) return _freezeMap(Map<String, Object?>.from(value));
    if (value is List) return List<Object?>.unmodifiable(value.map(_freeze));
    return value;
  }
}
