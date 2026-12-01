import '../../domain/entities/local_user_entity.dart';

/// Transient credentials shared by Moodle selection and slide execution.
/// This store is never serialized into the PPTX or preferences.
class MoodleSessionMemory {
  static final _sessions = <String, LocalUserEntity>{};

  static String _key(String url) => url.trim().replaceAll(RegExp(r'/+$'), '');

  static void remember(
      String url, String username, Map<String, dynamic> response) {
    _sessions[_key(url)] = LocalUserEntity(
      id: (response['userId'] as num).toInt(),
      name: '${response['fullname'] ?? username}',
      isTeacher: true,
      username: username,
      token: '${response['token']}',
      baseUrl: _key(url),
      availableFunctions:
          Set<String>.from(response['functions'] as List? ?? []),
    );
  }

  static LocalUserEntity? get(String url) => _sessions[_key(url)];
  static void forget(String url) => _sessions.remove(_key(url));
}
