import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const _folder = 'audience-presentations';

Future<Directory> _directory() async {
  final directory =
      Directory(p.join((await getTemporaryDirectory()).path, _folder));
  return directory.create(recursive: true);
}

/// Writes the deck the audience engine shows. A file, not shared
/// preferences: decks with images are several megabytes.
Future<String> writePresentationPayload(Uint8List bytes) async {
  final directory = await _directory();
  final file = File(p.join(directory.path,
      'presentation-${DateTime.now().microsecondsSinceEpoch}.lsfp'));
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

Future<Uint8List> readPresentationPayload(String path) async {
  final directory = await _directory();
  final file = File(path);
  // Only files this app wrote for the audience engine.
  if (!p.isWithin(directory.path, file.absolute.path)) {
    throw ArgumentError.value(path, 'path', 'fora da pasta de apresentações');
  }
  return file.readAsBytes();
}

Future<void> deletePresentationPayload(String path) async {
  try {
    final directory = await _directory();
    final file = File(path);
    if (p.isWithin(directory.path, file.absolute.path) && file.existsSync()) {
      await file.delete();
    }
  } catch (_) {
    // The cache folder is cleaned by Android as well.
  }
}
