import 'dart:typed_data';

/// Hands a deck to the Android audience engine. Not available on the web.
Future<String> writePresentationPayload(Uint8List bytes) =>
    throw UnsupportedError('Sem arquivos locais nesta plataforma.');

Future<Uint8List> readPresentationPayload(String path) =>
    throw UnsupportedError('Sem arquivos locais nesta plataforma.');

Future<void> deletePresentationPayload(String path) async {}
