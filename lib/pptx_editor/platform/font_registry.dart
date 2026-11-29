import 'package:flutter/services.dart';

import '../models/pptx_models.dart';
import 'font_source_stub.dart' if (dart.library.io) 'font_source_io.dart'
    as source;

/// Garante que as fontes usadas pela apresentação estejam registradas no
/// mecanismo de texto do Flutter antes de renderizar.
///
/// Ordem de busca (igual à do PowerPoint):
/// 1. fontes embutidas no próprio .pptx;
/// 2. fontes de nuvem do Office já baixadas (Aptos, Montserrat, Raleway…),
///    que o PowerPoint usa mas não ficam instaladas no sistema;
/// 3. fontes do sistema (apenas quando [includeSystemFonts] — no Windows
///    desktop o próprio Flutter já resolve fontes instaladas pelo nome).
class PresentationFonts {
  PresentationFonts._();

  static final Set<String> _loaded = {};
  static ({
    Map<String, List<String>> cloud,
    Map<String, List<String>> system
  })? _index;

  /// Fontes que o PowerPoint não encontra são trocadas pela fonte padrão.
  static const _fallbackChain = ['Calibri', 'Arial', 'Segoe UI'];

  /// Famílias extras usadas como fallback de glifos (símbolos, CJK…).
  static const glyphFallbacks = [
    'Segoe UI Symbol',
    'Segoe UI Emoji',
    'Cambria Math',
    'Microsoft YaHei',
    'Malgun Gothic',
  ];

  /// Indica se a família pode ser usada (carregada, de nuvem ou do sistema).
  /// Na web (sem índice) assume que sim.
  static bool isAvailable(String family) {
    final key = family.toLowerCase();
    final index = _index;
    if (_loaded.contains(key)) return true;
    if (index == null || (index.cloud.isEmpty && index.system.isEmpty)) {
      return true;
    }
    return index.system.containsKey(key) || index.cloud.containsKey(key);
  }

  /// Família efetiva: a pedida, ou a substituta do PowerPoint (Calibri).
  static String resolve(String family) {
    if (isAvailable(family)) return family;
    for (final f in _fallbackChain) {
      if (isAvailable(f)) return f;
    }
    return family;
  }

  static Set<String> familiesOf(PresentationData data) {
    final families = <String>{
      data.theme.majorFontLatin,
      data.theme.minorFontLatin,
    };
    void addRun(RunProperties? p) {
      final f = p?.fontFamily;
      if (f != null && f.isNotEmpty && !f.startsWith('+')) families.add(f);
    }

    void addParagraphs(Iterable<TextParagraph> paragraphs) {
      for (final para in paragraphs) {
        addRun(para.endProps);
        final bulletFont = para.props.bullet?.fontFamily;
        if (bulletFont != null) families.add(bulletFont);
        for (final run in para.runs) {
          addRun(run.props);
        }
      }
    }

    void addElement(SlideElement e) {
      switch (e) {
        case ShapeElement():
          addParagraphs(e.paragraphs);
        case TableElement():
          for (final row in e.rows) {
            for (final cell in row.cells) {
              addParagraphs(cell.paragraphs);
            }
          }
        case ChartElement():
          break;
        case ImageElement():
          break;
      }
    }

    for (final slide in data.slides) {
      slide.elements.forEach(addElement);
    }
    families.removeWhere((f) => f.trim().isEmpty);
    return families;
  }

  static Future<void> ensureLoaded(
    PresentationData data, {
    bool includeSystemFonts = false,
  }) async {
    // 1. Embutidas.
    final embeddedByFamily = <String, List<Uint8List>>{};
    for (final face in data.embeddedFonts) {
      embeddedByFamily.putIfAbsent(face.family, () => []).add(face.bytes);
    }
    for (final entry in embeddedByFamily.entries) {
      final key = entry.key.toLowerCase();
      if (_loaded.contains(key)) continue;
      final loader = FontLoader(entry.key);
      for (final bytes in entry.value) {
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      try {
        await loader.load();
        _loaded.add(key);
      } catch (_) {}
    }

    // 2/3. Office cloud fonts e sistema.
    final wanted = familiesOf(data)
      ..addAll(const [
        'Calibri',
        'Calibri Light',
        'Arial',
        'Segoe UI',
        'Symbol',
        'Wingdings',
        'Consolas',
        'Courier New',
        'Times New Roman',
        'Cambria',
        'Georgia',
      ])
      ..addAll(glyphFallbacks);
    _index ??= await source.discoverFonts();
    final index = _index!;
    for (final family in wanted) {
      final key = family.toLowerCase();
      if (_loaded.contains(key)) continue;
      // Fontes do sistema só precisam ser carregadas quando o mecanismo não
      // as enxerga sozinho (testes); as de nuvem sempre.
      final files =
          index.cloud[key] ?? (includeSystemFonts ? index.system[key] : null);
      if (files == null || files.isEmpty) continue;
      final loader = FontLoader(family);
      for (final file in files) {
        loader.addFont(source.readFont(file));
      }
      try {
        await loader.load();
        _loaded.add(key);
      } catch (_) {}
    }
  }

  /// Uso em testes: força a reindexação.
  static void resetForTests() {
    _loaded.clear();
    _index = null;
  }
}

/// Lê o nome da família de um arquivo TrueType/OpenType (tabela `name`).
/// Prefere a família tipográfica (ID 16) e cai para a família (ID 1).
/// Para coleções (.ttc) usa a primeira fonte.
String? readFontFamilyName(Uint8List bytes) {
  try {
    final data = ByteData.sublistView(bytes);
    var base = 0;
    if (bytes.length >= 12 &&
        bytes[0] == 0x74 &&
        bytes[1] == 0x74 &&
        bytes[2] == 0x63 &&
        bytes[3] == 0x66) {
      base = data.getUint32(12);
    }
    final numTables = data.getUint16(base + 4);
    for (var i = 0; i < numTables; i++) {
      final rec = base + 12 + i * 16;
      final tag = String.fromCharCodes(bytes.sublist(rec, rec + 4));
      if (tag != 'name') continue;
      final off = data.getUint32(rec + 8);
      final len = data.getUint32(rec + 12);
      return parseFontNameTable(
        Uint8List.sublistView(bytes, off, off + len),
      );
    }
  } catch (_) {}
  return null;
}

/// Analisa uma tabela `name` isolada.
String? parseFontNameTable(Uint8List table) {
  try {
    final data = ByteData.sublistView(table);
    final bytes = table;
    const off = 0;
    final count = data.getUint16(off + 2);
    final strOff = off + data.getUint16(off + 4);
    String? best;
    var bestScore = -1;
    for (var j = 0; j < count; j++) {
      final r = off + 6 + j * 12;
      final platform = data.getUint16(r);
      final lang = data.getUint16(r + 4);
      final nameId = data.getUint16(r + 6);
      final len = data.getUint16(r + 8);
      final so = strOff + data.getUint16(r + 10);
      if (nameId != 1 && nameId != 16) continue;
      if (so + len > bytes.length) continue;
      String value;
      if (platform == 3 || platform == 0) {
        final codes = <int>[];
        for (var k = 0; k + 1 < len; k += 2) {
          codes.add(data.getUint16(so + k));
        }
        value = String.fromCharCodes(codes);
      } else {
        value = String.fromCharCodes(bytes.sublist(so, so + len));
      }
      var score = nameId == 1 ? 10 : 0;
      if (platform == 3) score += 2;
      if (lang == 0x0409 || lang == 0) score += 1;
      if (score > bestScore && value.trim().isNotEmpty) {
        bestScore = score;
        best = value.trim();
      }
    }
    return best;
  } catch (_) {}
  return null;
}
