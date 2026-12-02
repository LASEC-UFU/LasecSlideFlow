import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'pptx_quiz_definition.dart';

/// Builds a static, answer-safe PNG representation of a Quiz slide.
///
/// The image is embedded in the PPTX so Office and other PPTX viewers can show
/// a useful slide even when the SlideFlow runtime is unavailable. It contains
/// the prompt and choices, but never the correct answer, credentials, or Moodle
/// connection details.
class QuizPreviewRenderer {
  static const width = 1280;
  static const height = 720;

  static Uint8List render(PptxQuizDefinition definition) {
    final canvas = img.Image(width: width, height: height);
    final background = img.ColorRgb8(16, 11, 41);
    img.fill(canvas, color: background);

    // A simple inset panel leaves a dark frame, like the live Quiz surface.
    img.fillRect(canvas,
        x1: 34,
        y1: 30,
        x2: width - 35,
        y2: height - 31,
        color: img.ColorRgb8(27, 21, 59));
    img.fillRect(canvas,
        x1: 34,
        y1: 30,
        x2: width - 35,
        y2: 42,
        color: img.ColorRgb8(111, 92, 246));

    img.drawString(canvas, 'LASEC FLOW  /  QUIZ',
        font: img.arial24, x: 76, y: 76, color: img.ColorRgb8(184, 173, 255));

    final question = definition.question.trim().isEmpty
        ? 'Configure as questoes do Quiz no SlideFlow.'
        : definition.question.trim();
    final questionLines = _wrap(_ascii(question), 48, maxLines: 3);
    var y = 145;
    for (final line in questionLines) {
      img.drawString(canvas, line,
          font: img.arial48, x: 76, y: y, color: img.ColorRgb8(255, 255, 255));
      y += 62;
    }

    final choices = definition.choices.take(6).toList();
    final choiceCount = choices.length < 4 ? 4 : choices.length;
    while (choices.length < choiceCount) {
      choices.add('Alternativa ${String.fromCharCode(65 + choices.length)}');
    }
    final cardTop = 390;
    const cardWidth = 520;
    const cardHeight = 74;
    for (var i = 0; i < choiceCount; i++) {
      final x = 76 + (i % 2) * 548;
      final rowY = cardTop + (i ~/ 2) * 90;
      img.fillRect(canvas,
          x1: x,
          y1: rowY,
          x2: x + cardWidth,
          y2: rowY + cardHeight,
          color: img.ColorRgb8(43, 36, 82));
      img.drawRect(canvas,
          x1: x,
          y1: rowY,
          x2: x + cardWidth,
          y2: rowY + cardHeight,
          color: img.ColorRgb8(91, 80, 143),
          thickness: 2);
      final letter = String.fromCharCode(65 + i);
      img.fillCircle(canvas,
          x: x + 38,
          y: rowY + 37,
          radius: 18,
          color: img.ColorRgb8(111, 92, 246));
      img.drawString(canvas, letter,
          font: img.arial24,
          x: x + 31,
          y: rowY + 27,
          color: img.ColorRgb8(255, 255, 255));
      final choice = _wrap(
          _ascii(choices[i].trim().isEmpty ? '—' : choices[i].trim()), 31,
          maxLines: 2);
      for (var line = 0; line < choice.length; line++) {
        img.drawString(canvas, choice[line],
            font: img.arial24,
            x: x + 68,
            y: rowY + 10 + line * 30,
            color: img.ColorRgb8(245, 243, 255));
      }
    }

    return Uint8List.fromList(img.encodePng(canvas, level: 6));
  }

  static List<String> _wrap(String input, int maxCharacters,
      {required int maxLines}) {
    final words = input.split(RegExp(r'\s+')).where((word) => word.isNotEmpty);
    final lines = <String>[];
    var current = '';
    for (final word in words) {
      final candidate = current.isEmpty ? word : '$current $word';
      if (candidate.length > maxCharacters && current.isNotEmpty) {
        lines.add(current);
        current = word;
      } else {
        current = candidate;
      }
      if (lines.length == maxLines) break;
    }
    if (lines.length < maxLines && current.isNotEmpty) lines.add(current);
    if (lines.length == maxLines && input.length > lines.join(' ').length) {
      final last = lines.last;
      lines[lines.length - 1] = last.length > 3
          ? '${last.substring(0, last.length - 3)}...'
          : '$last...';
    }
    return lines;
  }

  static String _ascii(String value) => value
      .replaceAll(RegExp('[áàãâä]'), 'a')
      .replaceAll(RegExp('[ÁÀÃÂÄ]'), 'A')
      .replaceAll(RegExp('[éèêë]'), 'e')
      .replaceAll(RegExp('[ÉÈÊË]'), 'E')
      .replaceAll(RegExp('[íìîï]'), 'i')
      .replaceAll(RegExp('[ÍÌÎÏ]'), 'I')
      .replaceAll(RegExp('[óòõôö]'), 'o')
      .replaceAll(RegExp('[ÓÒÕÔÖ]'), 'O')
      .replaceAll(RegExp('[úùûü]'), 'u')
      .replaceAll(RegExp('[ÚÙÛÜ]'), 'U')
      .replaceAll('ç', 'c')
      .replaceAll('Ç', 'C')
      .replaceAll('—', '-')
      .replaceAll('–', '-')
      .replaceAll('“', '"')
      .replaceAll('”', '"')
      .replaceAll('’', "'");
}
