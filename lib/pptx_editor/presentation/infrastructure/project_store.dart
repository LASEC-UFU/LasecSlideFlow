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
  final PresentationProjectStore store;
  final codec = PresentationPackage();
  Timer? _timer;
  Future<void> _pending = Future.value();
  PresentationDocument? _observed;
  String? error;
  bool saving = false;
  bool _disposed = false;
  PresentationAutosave(this.bus, this.store) {
    _observed = bus.document;
    bus.addListener(_changed);
  }
  void _changed() {
    if (identical(bus.document, _observed)) return;
    _observed = bus.document;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 500), flush);
  }

  Future<void> flush() {
    _timer?.cancel();
    final document = bus.document;
    _pending = _pending.then((_) async {
      saving = true;
      if (!_disposed) notifyListeners();
      try {
        await store.write(base64Encode(codec.encode(document)));
        error = null;
      } catch (e) {
        error = 'Falha no autosave: $e';
      }
      saving = false;
      if (!_disposed) notifyListeners();
    });
    return _pending;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    bus.removeListener(_changed);
    super.dispose();
  }
}
