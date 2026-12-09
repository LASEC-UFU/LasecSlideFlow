import 'dart:typed_data';

import 'project_store.dart';

/// Web fallback; desktop drafts use the atomic file implementation.
class FilePresentationProjectStore extends LocalPresentationProjectStore {
  FilePresentationProjectStore(super.key, {Object? directory});

  /// The web keeps no copy of the original PPTX between sessions.
  Future<void> writeSource(Uint8List pptx) async {}
  Future<Uint8List?> readSource() async => null;
}
