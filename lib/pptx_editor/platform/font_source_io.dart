import 'dart:io';
import 'dart:typed_data';

import 'font_registry.dart' show parseFontNameTable;

/// Indexa arquivos de fonte por família (minúsculas → caminhos):
/// fontes de nuvem do Office/usuário e fontes instaladas no sistema.
Future<({Map<String, List<String>> cloud, Map<String, List<String>> system})>
    discoverFonts() async {
  final cloudIndex = <String, List<String>>{};
  final systemIndex = <String, List<String>>{};
  var index = cloudIndex;

  void add(String family, String path) {
    final list = index.putIfAbsent(family.toLowerCase(), () => []);
    if (!list.contains(path)) list.add(path);
  }

  if (Platform.isAndroid) {
    // Fontes do sistema Android (Roboto, Noto e as do fabricante).
    index = systemIndex;
    for (final d in const ['/system/fonts', '/product/fonts']) {
      _indexDirectory(Directory(d), add);
    }
    return (cloud: cloudIndex, system: systemIndex);
  }
  if (!Platform.isWindows) return (cloud: cloudIndex, system: systemIndex);

  // Fontes de nuvem do Office: uma pasta por família.
  final local = Platform.environment['LOCALAPPDATA'];
  if (local != null) {
    final cloud = Directory('$local\\Microsoft\\FontCache\\4\\CloudFonts');
    if (cloud.existsSync()) {
      for (final dir in cloud.listSync().whereType<Directory>()) {
        final family = dir.uri.pathSegments.where((s) => s.isNotEmpty).last;
        for (final f in dir.listSync().whereType<File>()) {
          if (_isFont(f.path)) add(Uri.decodeComponent(family), f.path);
        }
      }
    }
  }

  final windir = Platform.environment['WINDIR'] ?? r'C:\Windows';
  final dirs = <(String, Map<String, List<String>>)>[
    // Fontes instaladas só para o usuário: o mecanismo nem sempre as vê.
    if (local != null) ('$local\\Microsoft\\Windows\\Fonts', cloudIndex),
    ('$windir\\Fonts', systemIndex),
  ];
  for (final (d, target) in dirs) {
    index = target;
    _indexDirectory(Directory(d), add);
  }
  return (cloud: cloudIndex, system: systemIndex);
}

void _indexDirectory(
    Directory dir, void Function(String family, String path) add) {
  try {
    if (!dir.existsSync()) return;
    for (final f in dir.listSync().whereType<File>()) {
      if (!_isFont(f.path)) continue;
      // Coleções (.ttc) têm várias faces (ex.: Cambria + Cambria Math).
      final faces = _familiesOf(f);
      for (var i = 0; i < faces.length; i++) {
        final family = faces[i];
        if (family == null) continue;
        add(family, faces.length > 1 ? '${f.path}#$i' : f.path);
      }
    }
  } catch (_) {
    // Pastas sem permissão de leitura são ignoradas.
  }
}

bool _isFont(String path) {
  final p = path.toLowerCase();
  return p.endsWith('.ttf') || p.endsWith('.otf') || p.endsWith('.ttc');
}

/// Nomes de família de cada face do arquivo.
List<String?> _familiesOf(File f) {
  RandomAccessFile? raf;
  try {
    raf = f.openSync();
    final len = raf.lengthSync();
    final head = raf.readSync(len < 12 ? len : 12);
    if (head.length < 12) return const [];
    final bases = <int>[];
    if (String.fromCharCodes(head.sublist(0, 4)) == 'ttcf') {
      final count = ByteData.sublistView(head).getUint32(8);
      final offs = raf.readSync(4 * count);
      final ov = ByteData.sublistView(offs);
      for (var i = 0; i < count; i++) {
        bases.add(ov.getUint32(i * 4));
      }
    } else {
      bases.add(0);
    }
    return [for (final base in bases) _nameAt(raf, base, len)];
  } catch (_) {
    return const [];
  } finally {
    raf?.closeSync();
  }
}

String? _nameAt(RandomAccessFile raf, int base, int len) {
  raf.setPositionSync(base);
  final dirHead = raf.readSync(12);
  final n = ByteData.sublistView(dirHead).getUint16(4);
  final dir = raf.readSync(n * 16);
  final dv = ByteData.sublistView(dir);
  for (var i = 0; i < n; i++) {
    final tag = String.fromCharCodes(dir.sublist(i * 16, i * 16 + 4));
    if (tag != 'name') continue;
    final off = dv.getUint32(i * 16 + 8);
    final length = dv.getUint32(i * 16 + 12);
    if (off + length > len) return null;
    raf.setPositionSync(off);
    return parseFontNameTable(raf.readSync(length));
  }
  return null;
}

/// Lê uma fonte. `arquivo.ttc#i` extrai a face i da coleção como um
/// arquivo TrueType independente.
Future<ByteData> readFont(String path) async {
  final hash = path.lastIndexOf('#');
  if (hash < 0) return ByteData.sublistView(await File(path).readAsBytes());
  final index = int.tryParse(path.substring(hash + 1)) ?? 0;
  final bytes = await File(path.substring(0, hash)).readAsBytes();
  return ByteData.sublistView(_extractFace(bytes, index));
}

Uint8List _extractFace(Uint8List ttc, int index) {
  final v = ByteData.sublistView(ttc);
  final base = v.getUint32(12 + index * 4);
  final n = v.getUint16(base + 4);
  final headerLen = 12 + n * 16;
  final tables = <(int, int, int)>[];
  var size = headerLen;
  for (var i = 0; i < n; i++) {
    final rec = base + 12 + i * 16;
    final off = v.getUint32(rec + 8);
    final len = v.getUint32(rec + 12);
    tables.add((rec, off, len));
    size += (len + 3) & ~3;
  }
  final out = Uint8List(size);
  final ov = ByteData.sublistView(out);
  out.setRange(0, 12, ttc, base);
  var pos = headerLen;
  for (var i = 0; i < n; i++) {
    final (rec, off, len) = tables[i];
    final dst = 12 + i * 16;
    out.setRange(dst, dst + 16, ttc, rec);
    ov.setUint32(dst + 8, pos);
    out.setRange(pos, pos + len, ttc, off);
    pos += (len + 3) & ~3;
  }
  return out;
}
