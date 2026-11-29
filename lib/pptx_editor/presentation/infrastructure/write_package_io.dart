import 'dart:io';
import 'dart:typed_data';

Future<void> writePackageFile(String? path, Uint8List bytes) async {
  if (path == null) return;
  await File(path).writeAsBytes(bytes, flush: true);
}
