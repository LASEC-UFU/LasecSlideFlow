import 'dart:convert';

import 'interactive_activity.dart';
import 'dashboard_activity.dart';
import 'python_activity.dart';

typedef ActivityDataValidator = void Function(Map<String, Object?> data);
typedef ActivityDataMigration = Map<String, Object?> Function(
    Map<String, Object?> data);

InteractiveActivityRegistry createInteractiveActivityRegistry() {
  final registry = InteractiveActivityRegistry();
  registry.register(InteractiveActivityType(
    type: 'quiz',
    currentSchemaVersion: 1,
    validate: (data) {
      if (data['question'] != null && data['question'] is! String) {
        throw const FormatException('Quiz question must be text.');
      }
      final choices = data['choices'] ?? data['options'];
      if (choices != null &&
          (choices is! List || choices.any((choice) => choice is! String))) {
        throw const FormatException('Quiz choices must be a text list.');
      }
      if (data['correctIndex'] != null && data['correctIndex'] is! int) {
        throw const FormatException('Quiz correctIndex must be an integer.');
      }
    },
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
