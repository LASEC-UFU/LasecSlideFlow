import 'package:flutter/foundation.dart';

/// Which product this build is.
///
/// The full desktop edition edits decks and configures quizzes. The player
/// edition only opens a PPTX and presents it (slides, quiz, web and Python
/// slides), with no editing or configuration screens. Android always runs
/// the player; desktop builds can opt in with
/// `--dart-define=LASEC_EDITION=player`.
class AppEdition {
  const AppEdition._();

  static const _requested = String.fromEnvironment('LASEC_EDITION');

  static bool get isPlayer =>
      _requested == 'player' ||
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  /// This device is the presenter host: it runs the local quiz server and
  /// students connect to it, instead of logging in as a client.
  static bool get isLocalHost =>
      !kIsWeb &&
      const {
        TargetPlatform.windows,
        TargetPlatform.macOS,
        TargetPlatform.linux,
        TargetPlatform.android,
      }.contains(defaultTargetPlatform);
}
