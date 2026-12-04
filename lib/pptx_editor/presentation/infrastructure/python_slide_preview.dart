import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Native fallback image for a Python slide: what PowerPoint (or any viewer
/// without LasecSlideFlow) shows. It is regenerated from the code; the
/// Activity in the PPTX metadata stays the source of truth.
abstract final class PythonSlidePreview {
  static const altTextPrefix = 'LazecPythonPreview:';
  static const width = 1280;
  static const height = 720;

  static String altText(String activityId, {String title = 'Python'}) =>
      '$altTextPrefix$activityId:$title';

  /// Activity id referenced by a fallback image's alternative text.
  static String? activityIdFromAltText(String? altText) {
    if (altText == null || !altText.startsWith(altTextPrefix)) return null;
    final rest = altText.substring(altTextPrefix.length);
    final end = rest.indexOf(':');
    final id = end < 0 ? rest : rest.substring(0, end);
    return id.isEmpty ? null : id;
  }

  static Uint8List render(String code) {
    final image = img.Image(width: width, height: height);
    img.fill(image, color: img.ColorRgb8(15, 26, 36));
    // Header.
    img.fillRect(image,
        x1: 0, y1: 0, x2: width, y2: 84, color: img.ColorRgb8(23, 38, 52));
    img.drawString(image, 'Python interativo',
        font: img.arial48, x: 40, y: 18, color: img.ColorRgb8(255, 212, 59));
    // Code panel.
    img.fillRect(image,
        x1: 40,
        y1: 112,
        x2: width - 40,
        y2: height - 92,
        color: img.ColorRgb8(11, 18, 26));
    img.drawRect(image,
        x1: 40,
        y1: 112,
        x2: width - 40,
        y2: height - 92,
        color: img.ColorRgb8(45, 67, 86),
        thickness: 2);
    final lines = code.replaceAll('\r\n', '\n').split('\n');
    const maxLines = 17;
    for (var i = 0; i < lines.length && i < maxLines; i++) {
      var line = lines[i].replaceAll('\t', '    ');
      if (line.length > 88) line = '${line.substring(0, 85)}...';
      img.drawString(image, i == maxLines - 1 && lines.length > maxLines
          ? '...'
          : _ascii(line),
          font: img.arial24,
          x: 64,
          y: 128 + i * 28,
          color: img.ColorRgb8(230, 237, 242));
    }
    img.drawString(
        image, 'Abra no LasecSlideFlow para editar e executar este codigo.',
        font: img.arial24,
        x: 40,
        y: height - 64,
        color: img.ColorRgb8(159, 179, 195));
    return Uint8List.fromList(img.encodePng(image));
  }

  // The bitmap fonts only cover ASCII; accents are folded so text stays legible.
  static String _ascii(String text) {
    const from = 'áàâãäéèêëíìîïóòôõöúùûüçÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ';
    const to = 'aaaaaeeeeiiiiooooouuuucAAAAAEEEEIIIIOOOOOUUUUC';
    final buffer = StringBuffer();
    for (final rune in text.runes) {
      final char = String.fromCharCode(rune);
      final index = from.indexOf(char);
      if (index >= 0) {
        buffer.write(to[index]);
      } else if (rune >= 32 && rune < 127) {
        buffer.write(char);
      } else {
        buffer.write('?');
      }
    }
    return buffer.toString();
  }
}
