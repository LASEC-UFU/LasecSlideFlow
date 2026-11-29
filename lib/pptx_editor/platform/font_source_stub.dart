import 'dart:typed_data';

/// Na web não há acesso ao sistema de arquivos: só fontes embutidas.
Future<({Map<String, List<String>> cloud, Map<String, List<String>> system})>
    discoverFonts() async =>
        (cloud: <String, List<String>>{}, system: <String, List<String>>{});

Future<ByteData> readFont(String path) async => ByteData(0);
