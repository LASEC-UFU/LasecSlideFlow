import 'project_store.dart';

/// Web fallback; desktop drafts use the atomic file implementation.
class FilePresentationProjectStore extends LocalPresentationProjectStore {
  FilePresentationProjectStore(super.key, {Object? directory});
}
