import 'dart:convert';

import 'interactive_activity.dart';
import 'dashboard_activity.dart';
import 'python_activity.dart';
import '../../../core/utils/pptx_quiz_definition.dart';

typedef ActivityDataValidator = void Function(Map<String, Object?> data);
typedef ActivityDataMigration = Map<String, Object?> Function(
    Map<String, Object?> data);

InteractiveActivityRegistry createInteractiveActivityRegistry() {
  final registry = InteractiveActivityRegistry();
  registry.register(InteractiveActivityType(
    type: 'quiz',
    currentSchemaVersion: 1,
    validate: validateQuizActivityData,
  ));
  registry.register(InteractiveActivityType(
    type: 'python',
    currentSchemaVersion: 1,
    validate: (data) {
      PythonActivity.fromActivity(InteractiveActivity(
        id: 'validation',
        slideId: 'validation',
        type: 'python',
        schemaVersion: 1,
        data: data,
      ));
    },
  ));
  registry.register(InteractiveActivityType(
    type: 'dashboard',
    currentSchemaVersion: 1,
    validate: (data) {
      DashboardActivity.fromActivity(InteractiveActivity(
        id: 'validation',
        slideId: 'validation',
        type: 'dashboard',
        schemaVersion: 1,
        data: data,
      ));
    },
  ));
  return registry;
}

/// Strict validation of a canonical Quiz record (schema v1). Unknown fields
/// are allowed for forward compatibility, but credentials never are.
void validateQuizActivityData(Map<String, Object?> data) {
  void fail(String message) => throw FormatException('Quiz: $message');

  void checkCredentials(Object? value) {
    if (value is Map) {
      for (final entry in value.entries) {
        if (PptxQuizDefinition.isCredentialKey('${entry.key}')) {
          fail('credentials are not allowed (${entry.key}).');
        }
        checkCredentials(entry.value);
      }
    } else if (value is List) {
      value.forEach(checkCredentials);
    }
  }

  checkCredentials(data);
  final question = data['question'];
  if (question != null && question is! String) fail('question must be text.');
  final choices = data['choices'] ?? data['options'];
  if (choices != null &&
      (choices is! List ||
          choices.length > PptxQuizDefinition.maxChoices ||
          choices.any((choice) => choice is! String))) {
    fail('choices must be a text list.');
  }
  int? integer(String key, int min, int max) {
    final value = data[key];
    if (value == null) return null;
    if (value is! int || value < min || value > max) {
      fail('$key must be an integer in $min..$max.');
    }
    return value as int;
  }

  final correct = integer('correctIndex', 0, PptxQuizDefinition.maxChoices);
  if (correct != null && choices is List && correct >= choices.length) {
    fail('correctIndex must address an existing choice.');
  }
  integer('points', 0, PptxQuizDefinition.maxPoints);
  integer('durationSeconds', 0, PptxQuizDefinition.maxDurationSeconds);
  integer('moodleCourseId', 1, 1 << 31);
  integer('moodleQuizId', 1, 1 << 31);
  final type = data['type'];
  if (type != null &&
      (type is! String || !PptxQuizDefinition.isValidType(type))) {
    fail('invalid question type $type.');
  }
  final mode = data['mode'];
  if (mode != null &&
      (mode is! String || !PptxQuizDefinition.supportedModes.contains(mode))) {
    fail('unsupported mode $mode.');
  }
  for (final key in const [
    'showFeedback',
    'developerMode',
    'startOnFirstResponse'
  ]) {
    if (data[key] != null && data[key] is! bool) fail('$key must be boolean.');
  }
  for (final key in const ['moodleBaseUrl', 'moodleXml', 'legacyElementKey']) {
    if (data[key] != null && data[key] is! String) fail('$key must be text.');
  }
  final url = data['moodleBaseUrl'];
  if (url is String && url.isNotEmpty) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.scheme == 'https' || uri.scheme == 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      fail('moodleBaseUrl must be an http(s) URL without credentials.');
    }
  }
}

/// Registered schema for one activity kind. Migrations are keyed by the
/// source version and must advance exactly one version at a time.
class InteractiveActivityType {
  final String type;
  final int currentSchemaVersion;
  final ActivityDataValidator validate;
  final Map<int, ActivityDataMigration> migrations;

  const InteractiveActivityType({
    required this.type,
    required this.currentSchemaVersion,
    required this.validate,
    this.migrations = const {},
  });
}

/// Registry shared by the Desktop and PowerPoint adapters. Unknown activity
/// types remain in the store for forward-compatible round trips, but cannot be
/// executed until their runtime is registered by the host.
class InteractiveActivityRegistry {
  final Map<String, InteractiveActivityType> _types = {};

  void register(InteractiveActivityType type) {
    if (type.type.trim().isEmpty || type.currentSchemaVersion < 1) {
      throw ArgumentError('Invalid activity type registration.');
    }
    if (_types.containsKey(type.type)) {
      throw StateError('Activity type already registered: ${type.type}');
    }
    _types[type.type] = type;
  }

  InteractiveActivity? normalize(InteractiveActivity activity) {
    final type = _types[activity.type];
    if (type == null) return null;
    if (activity.schemaVersion > type.currentSchemaVersion) {
      throw FormatException('Unsupported ${activity.type} schema version.');
    }
    var version = activity.schemaVersion;
    var data = activity.data;
    while (version < type.currentSchemaVersion) {
      final migrate = type.migrations[version];
      if (migrate == null) {
        throw FormatException(
            'Missing ${activity.type} migration from version $version.');
      }
      data = migrate(data);
      version++;
    }
    type.validate(data);
    return activity.copyWith(schemaVersion: version, data: data);
  }
}

/// Canonical metadata model for a presentation. OPC storage is deliberately
/// kept in the infrastructure adapter; this class only defines and validates
/// the versioned manifest contents.
class PresentationMetadataStore {
  static const int currentSchemaVersion = 1;
  static const int maxManifestBytes = 16 * 1024 * 1024;

  final String presentationId;
  final List<InteractiveActivity> activities;
  final Map<String, Object?> settings;

  PresentationMetadataStore({
    required this.presentationId,
    Iterable<InteractiveActivity> activities = const [],
    Map<String, Object?> settings = const {},
  })  : activities = List.unmodifiable(activities),
        settings = _freezeJson(settings, 'settings') {
    if (presentationId.trim().isEmpty || presentationId.length > 256) {
      throw const FormatException('Invalid presentation id.');
    }
    final activityIds = <String>{};
    for (final activity in this.activities) {
      if (!activityIds.add(activity.id)) {
        throw FormatException('Duplicate activity id: ${activity.id}');
      }
    }
  }

  List<InteractiveActivity> forSlide(String slideId) => List.unmodifiable(
      activities.where((activity) => activity.slideId == slideId));

  PresentationMetadataStore validateForSlides(
    Iterable<String> slideIds, {
    InteractiveActivityRegistry? registry,
  }) {
    final knownSlideIds = slideIds.toSet();
    final normalized = <InteractiveActivity>[];
    for (final activity in activities) {
      if (!knownSlideIds.contains(activity.slideId)) {
        throw FormatException(
            'Activity ${activity.id} refers to missing slide ${activity.slideId}.');
      }
      final migrated = registry?.normalize(activity);
      normalized.add(migrated ?? activity);
    }
    return PresentationMetadataStore(
      presentationId: presentationId,
      activities: normalized,
      settings: settings,
    );
  }

  Map<String, Object?> toJson() => {
        'schemaVersion': currentSchemaVersion,
        'presentationId': presentationId,
        'settings': settings,
        'activities': activities.map((activity) => activity.toJson()).toList(),
      };

  String encode() {
    final text = jsonEncode(toJson());
    if (utf8.encode(text).length > maxManifestBytes) {
      throw const FormatException('Presentation metadata exceeds size limit.');
    }
    return text;
  }

  factory PresentationMetadataStore.decode(String text) {
    if (utf8.encode(text).length > maxManifestBytes) {
      throw const FormatException('Presentation metadata exceeds size limit.');
    }
    final decoded = jsonDecode(text);
    if (decoded is! Map) throw const FormatException('Invalid metadata root.');
    final json = Map<String, Object?>.from(decoded);
    if (json['schemaVersion'] != currentSchemaVersion) {
      throw const FormatException('Unsupported metadata schema version.');
    }
    final rawActivities = json['activities'];
    final rawSettings = json['settings'] ?? const <String, Object?>{};
    if (rawActivities is! List || rawSettings is! Map) {
      throw const FormatException('Invalid metadata structure.');
    }
    return PresentationMetadataStore(
      presentationId: json['presentationId'] is String
          ? json['presentationId'] as String
          : '',
      activities: [
        for (final raw in rawActivities)
          if (raw is Map)
            InteractiveActivity.fromJson(Map<String, Object?>.from(raw))
          else
            throw const FormatException('Invalid activity entry.'),
      ],
      settings: Map<String, Object?>.from(rawSettings),
    );
  }

  static Map<String, Object?> _freezeJson(
      Map<String, Object?> value, String name) {
    try {
      final decoded = jsonDecode(jsonEncode(value));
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
