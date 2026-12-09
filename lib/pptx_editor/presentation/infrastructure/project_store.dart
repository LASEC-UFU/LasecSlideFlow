import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../application/presentation_command_bus.dart';
import '../domain/presentation_document.dart';
import 'presentation_package.dart';

abstract class PresentationProjectStore {
  Future<String?> read();
  Future<void> write(String project);
}

/// Store that keeps the package as raw bytes. Avoids base64 copies of the
/// whole project, which run phones out of memory on large presentations.
abstract interface class BinaryPresentationProjectStore {
  /// The newest readable draft, or null when there is none in this format.
  Future<PresentationDocument?> readDocument();
  Future<void> writeBytes(Uint8List package);
}

class LocalPresentationProjectStore implements PresentationProjectStore {
  final String key;
  LocalPresentationProjectStore(this.key);
  @override
  Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(key);
  @override
  Future<void> write(String project) async {
    final saved = await (await SharedPreferences.getInstance()).setString(
      key,
      project,
    );
    if (!saved) throw StateError('Armazenamento local recusou o projeto.');
  }
}

/// Serialized writes prevent older saves from overwriting newer edits.
class PresentationAutosave extends ChangeNotifier {
  final PresentationCommandBus bus;
  PresentationProjectStore store;
  final codec = PresentationPackage();
  Timer? _timer;
  Future<void> _pending = Future.value();
  PresentationDocument? _observed;
  String? error;
  bool saving = false;
  bool dirty;
  bool _disposed = false;
  PresentationAutosave(this.bus, this.store, {bool restored = false})
      : dirty = !restored {
    _observed = bus.document;
    bus.addListener(_changed);
  }
  void _changed() {
    // A presentation still being drawn slide by slide is not saved until it
    // is complete; the first save after loading writes the whole deck.
    if (bus.isLoading) return;
    if (identical(bus.document, _observed)) return;
    _observed = bus.document;
    dirty = true;
    if (!_disposed) notifyListeners();
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 500), flush);
  }

  Future<void> flush() {
    _timer?.cancel();
    final document = bus.document;
    final destination = store;
    _pending = _pending.then((_) async {
      saving = true;
      if (!_disposed) notifyListeners();
      try {
        if (destination is BinaryPresentationProjectStore) {
          await (destination as BinaryPresentationProjectStore)
              .writeBytes(codec.encode(document));
        } else {
          await destination.write(base64Encode(codec.encode(document)));
        }
        error = null;
        if (identical(bus.document, document) &&
            identical(store, destination)) {
          dirty = false;
        }
      } catch (e) {
        error = 'Falha no autosave: $e';
      }
      saving = false;
      if (!_disposed) notifyListeners();
    });
    return _pending;
  }

  /// Saves already queued snapshots to their original destination, then
  /// writes the newly opened presentation under its own project key.
  Future<void> switchStore(PresentationProjectStore next) {
    _timer?.cancel();
    store = next;
    dirty = true;
    if (!_disposed) notifyListeners();
    return flush();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    bus.removeListener(_changed);
    super.dispose();
  }
}
