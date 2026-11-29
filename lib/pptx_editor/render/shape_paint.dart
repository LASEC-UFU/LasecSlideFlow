import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/pptx_models.dart';
import 'image_cache.dart';

/// Rotinas de pintura DrawingML compartilhadas (formas, imagens, tabelas,
/// gráficos).
class DrawingPaint {
  DrawingPaint._();

  // ── Preenchimentos ────────────────────────────────────────────────────────

  /// Pinta [fill] dentro de [path]. [bounds] é a caixa da forma e
  /// [rotationDeg] a rotação aplicada (para gradientes que não giram com a
  /// forma). [pxPerEmu] converte medidas EMU (tile, padrões).
  static void fillPath(
    Canvas canvas,
    Path path,
    Rect bounds,
    ShapeFill? fill, {
    double rotationDeg = 0,
    double pxPerEmu = 1280 / 12192000,
    MaskFilter? maskFilter,
    double opacity = 1,
  }) {
    if (fill == null || fill is NoFill) return;
    final paint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    if (maskFilter != null) paint.maskFilter = maskFilter;
    switch (fill) {
      case SolidFill():
        paint.color = _withOpacity(fill.color, opacity);
        canvas.drawPath(path, paint);
      case GradientFill() when fill.kind == 'rect' || fill.kind == 'shape':
        _paintRectGradient(canvas, path, bounds, fill, opacity);
      case GradientFill():
        paint.shader = gradientShader(fill, bounds, rotationDeg: rotationDeg);
        if (opacity < 1) {
          paint.color = Color.fromRGBO(0, 0, 0, opacity);
        }
        canvas.drawPath(path, paint);
      case PatternFill():
        paint.shader = _patternShader(fill, pxPerEmu);
        canvas.drawPath(path, paint);
      case ImageFill():
        _paintImageFill(canvas, path, bounds, fill, pxPerEmu, opacity);
      case NoFill():
        break;
    }
  }

  static Color _withOpacity(Color c, double opacity) =>
      opacity >= 1 ? c : c.withValues(alpha: c.a * opacity);

  /// Cor representativa de um preenchimento (sombras, legendas…).
  static Color? representativeColor(ShapeFill? fill) => switch (fill) {
        SolidFill() => fill.color,
        GradientFill() => fill.stops.first.color,
        PatternFill() => fill.foreground,
        _ => null,
      };

  static Shader gradientShader(
    GradientFill g,
    Rect bounds, {
    double rotationDeg = 0,
  }) {
    final (colors, stops) = _linearLightStops(g.stops);
    if (g.kind == 'linear') {
      var ang = g.angleDeg;
      if (!g.rotateWithShape) ang -= rotationDeg;
      var rad = ang * math.pi / 180;
      if (g.scaled && bounds.width > 0 && bounds.height > 0) {
        // "scaled": as linhas de mesma cor são definidas num quadrado e
        // esticadas junto com a forma; a direção do gradiente é a normal
        // dessas linhas no espaço da forma.
        rad = math.atan2(
          math.sin(rad) * bounds.width,
          math.cos(rad) * bounds.height,
        );
      }
      final dx = math.cos(rad), dy = math.sin(rad);
      final half = (bounds.width * dx.abs() + bounds.height * dy.abs()) / 2;
      final c = bounds.center;
      return ui.Gradient.linear(
        c - Offset(dx * half, dy * half),
        c + Offset(dx * half, dy * half),
        colors,
        stops,
      );
    }
    // Gradientes de caminho: a posição 0 fica no foco (fillToRect).
    final focus = gradientFocus(g, bounds);
    final radius = [
      bounds.topLeft,
      bounds.topRight,
      bounds.bottomLeft,
      bounds.bottomRight,
    ].map((p) => (p - focus).distance).reduce(math.max);
    return ui.Gradient.radial(focus, math.max(radius, 0.001), colors, stops);
  }

  static Offset gradientFocus(GradientFill g, Rect bounds) {
    final ftr = g.fillToRect ?? const RelativeRect.fromLTRB(0.5, 0.5, 0.5, 0.5);
    return Offset(
      bounds.left + bounds.width * (ftr.left + (1 - ftr.right)) / 2,
      bounds.top + bounds.height * (ftr.top + (1 - ftr.bottom)) / 2,
    );
  }

  /// Interpola as cores em luz linear, como o PowerPoint (o meio entre
  /// vermelho e ciano fica claro, não cinza).
  static (List<Color>, List<double>) _linearLightStops(List<GradientStop> src) {
    final colors = <Color>[];
    final stops = <double>[];
    double lin(double c) => c <= 0.04045
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    double srgb(double c) {
      c = c.clamp(0.0, 1.0);
      return c <= 0.0031308
          ? c * 12.92
          : 1.055 * math.pow(c, 1 / 2.4).toDouble() - 0.055;
    }

    for (var i = 0; i < src.length; i++) {
      final s = src[i];
      if (i > 0) {
        final p = src[i - 1];
        const steps = 16;
        for (var k = 1; k < steps; k++) {
          final u = k / steps;
          // Peso suavizado (smoothstep) medido nos gradientes do PowerPoint.
          final t = u * u * (3 - 2 * u);
          colors.add(Color.from(
            alpha: p.color.a + (s.color.a - p.color.a) * t,
            red: srgb(lin(p.color.r) + (lin(s.color.r) - lin(p.color.r)) * t),
            green: srgb(lin(p.color.g) + (lin(s.color.g) - lin(p.color.g)) * t),
            blue: srgb(lin(p.color.b) + (lin(s.color.b) - lin(p.color.b)) * t),
          ));
          stops.add(p.position + (s.position - p.position) * u);
        }
      }
      colors.add(s.color);
      stops.add(s.position.clamp(0.0, 1.0));
    }
    if (colors.length == 1) {
      colors.add(colors.first);
      stops.add(1);
    }
    for (var i = 1; i < stops.length; i++) {
      if (stops[i] < stops[i - 1]) stops[i] = stops[i - 1];
    }
    return (colors, stops);
  }

  /// Gradiente retangular exato: quatro triângulos (foco → cada lado), cada
  /// um com gradiente linear perpendicular ao lado.
  static void _paintRectGradient(
    Canvas canvas,
    Path clip,
    Rect b,
    GradientFill g,
    double opacity,
  ) {
    final (colors, stops) = _linearLightStops(g.stops);
    final f = gradientFocus(g, b);
    canvas.save();
    canvas.clipPath(clip);
    void tri(Offset p1, Offset p2, Offset from, Offset to) {
      if ((to - from).distance < 0.01) return;
      final paint = Paint()
        ..isAntiAlias = false
        ..shader = ui.Gradient.linear(from, to, colors, stops);
      if (opacity < 1) paint.color = Color.fromRGBO(0, 0, 0, opacity);
      canvas.drawPath(
        Path()
          ..moveTo(f.dx, f.dy)
          ..lineTo(p1.dx, p1.dy)
          ..lineTo(p2.dx, p2.dy)
          ..close(),
        paint,
      );
    }

    final e = b.inflate(0.5);
    tri(e.topLeft, e.topRight, f, Offset(f.dx, e.top));
    tri(e.topRight, e.bottomRight, f, Offset(e.right, f.dy));
    tri(e.bottomRight, e.bottomLeft, f, Offset(f.dx, e.bottom));
    tri(e.bottomLeft, e.topLeft, f, Offset(e.left, f.dy));
    canvas.restore();
  }

  static void _paintImageFill(
    Canvas canvas,
    Path path,
    Rect bounds,
    ImageFill fill,
    double pxPerEmu,
    double opacity,
  ) {
    final image = PptxImageCache.instance.get(fill.bytes);
    if (image == null) return;
    final paint = Paint()
      ..isAntiAlias = true
      ..filterQuality = FilterQuality.medium
      ..color = Color.fromRGBO(0, 0, 0, (fill.alpha * opacity).clamp(0, 1));
    canvas.save();
    canvas.clipPath(path);
    if (fill.tile) {
      // Tamanho do bloco: pixels da imagem a 96 dpi × escala.
      final tw = image.width * 9525 * pxPerEmu * fill.tileScaleX;
      final th = image.height * 9525 * pxPerEmu * fill.tileScaleY;
      final m = Matrix4.identity()
        ..translateByDouble(
          bounds.left + fill.tileOffsetXEmu * pxPerEmu,
          bounds.top + fill.tileOffsetYEmu * pxPerEmu,
          0,
          1,
        )
        ..scaleByDouble(
          tw / image.width,
          th / image.height,
          1,
          1,
        );
      paint.shader = ImageShader(
        image,
        TileMode.repeated,
        TileMode.repeated,
        m.storage,
      );
      canvas.drawRect(bounds, paint);
    } else {
      final sr = fill.stretchRect;
      var dst = bounds;
      if (sr != null) {
        dst = Rect.fromLTRB(
          bounds.left + bounds.width * sr.left,
          bounds.top + bounds.height * sr.top,
          bounds.right - bounds.width * sr.right,
          bounds.bottom - bounds.height * sr.bottom,
        );
      }
      drawCroppedImage(canvas, image, dst, fill.crop, paint);
    }
    canvas.restore();
  }

  /// Desenha [image] em [dst] aplicando o recorte OOXML (frações l,t,r,b;
  /// valores negativos ampliam a área).
  static void drawCroppedImage(
    Canvas canvas,
    ui.Image image,
    Rect dst,
    RelativeRect? crop,
    Paint paint,
  ) {
    final iw = image.width.toDouble(), ih = image.height.toDouble();
    if (crop == null) {
      canvas.drawImageRect(image, Rect.fromLTWH(0, 0, iw, ih), dst, paint);
      return;
    }
    final visW = 1 - crop.left - crop.right;
    final visH = 1 - crop.top - crop.bottom;
    if (visW <= 0 || visH <= 0) return;
    // Retângulo da imagem completa no espaço de destino.
    final fullW = dst.width / visW;
    final fullH = dst.height / visH;
    final full = Rect.fromLTWH(
      dst.left - crop.left * fullW,
      dst.top - crop.top * fullH,
      fullW,
      fullH,
    );
    canvas.save();
    canvas.clipRect(dst);
    canvas.drawImageRect(image, Rect.fromLTWH(0, 0, iw, ih), full, paint);
    canvas.restore();
  }

  // ── Padrões ───────────────────────────────────────────────────────────────

  static final Map<String, ui.Image> _patternCache = {};

  static Shader _patternShader(PatternFill fill, double pxPerEmu) {
    final key =
        '${fill.preset}|${fill.foreground.toARGB32()}|${fill.background.toARGB32()}';
    var image = _patternCache[key];
    if (image == null) {
      final bits = _patterns[fill.preset] ?? _patterns['pct50']!;
      final recorder = ui.PictureRecorder();
      final c = Canvas(recorder);
      c.drawRect(
        const Rect.fromLTWH(0, 0, 8, 8),
        Paint()..color = fill.background,
      );
      final fg = Paint()..color = fill.foreground;
      for (var y = 0; y < 8; y++) {
        final row = bits[y % bits.length];
        for (var x = 0; x < 8; x++) {
          if ((row >> (7 - x)) & 1 == 1) {
            c.drawRect(Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1), fg);
          }
        }
      }
      image = recorder.endRecording().toImageSync(8, 8);
      _patternCache[key] = image;
    }
    // 1 bit = 1 pixel de tela a 96 dpi.
    final s = math.max(0.5, 9525 * pxPerEmu);
    final m = Matrix4.identity()..scaleByDouble(s, s, 1, 1);
    return ImageShader(
      image,
      TileMode.repeated,
      TileMode.repeated,
      m.storage,
      filterQuality: FilterQuality.none,
    );
  }

  static const Map<String, List<int>> _patterns = {
    'pct5': [0x80, 0, 0, 0, 0x08, 0, 0, 0],
    'pct10': [0x80, 0, 0x08, 0, 0x80, 0, 0x08, 0],
    'pct20': [0x88, 0, 0x22, 0, 0x88, 0, 0x22, 0],
    'pct25': [0x88, 0x22, 0x88, 0x22, 0x88, 0x22, 0x88, 0x22],
    'pct30': [0xAA, 0x44, 0xAA, 0x11, 0xAA, 0x44, 0xAA, 0x11],
    'pct40': [0xAA, 0x55, 0xAA, 0x15, 0xAA, 0x55, 0xAA, 0x51],
    'pct50': [0xAA, 0x55, 0xAA, 0x55, 0xAA, 0x55, 0xAA, 0x55],
    'pct60': [0xEE, 0x55, 0xBB, 0x55, 0xEE, 0x55, 0xBB, 0x55],
    'pct70': [0x77, 0xFF, 0xDD, 0xFF, 0x77, 0xFF, 0xDD, 0xFF],
    'pct75': [0xEE, 0xFF, 0xBB, 0xFF, 0xEE, 0xFF, 0xBB, 0xFF],
    'pct80': [0xF7, 0xFF, 0x7F, 0xFF, 0xF7, 0xFF, 0x7F, 0xFF],
    'pct90': [0xFF, 0xFF, 0xF7, 0xFF, 0xFF, 0xFF, 0x7F, 0xFF],
    'horz': [0xFF, 0, 0, 0, 0, 0, 0, 0],
    'vert': [0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80],
    'ltHorz': [0xFF, 0, 0, 0, 0xFF, 0, 0, 0],
    'ltVert': [0x88, 0x88, 0x88, 0x88, 0x88, 0x88, 0x88, 0x88],
    'dkHorz': [0xFF, 0xFF, 0, 0, 0xFF, 0xFF, 0, 0],
    'dkVert': [0xCC, 0xCC, 0xCC, 0xCC, 0xCC, 0xCC, 0xCC, 0xCC],
    'narHorz': [0xFF, 0, 0xFF, 0, 0xFF, 0, 0xFF, 0],
    'narVert': [0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA],
    'dashHorz': [0xF0, 0, 0, 0, 0x0F, 0, 0, 0],
    'dashVert': [0x80, 0x80, 0x80, 0x80, 0x08, 0x08, 0x08, 0x08],
    'cross': [0xFF, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80],
    'lgGrid': [0xFF, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80],
    'smGrid': [0xFF, 0x88, 0x88, 0x88, 0xFF, 0x88, 0x88, 0x88],
    'dotGrid': [0xAA, 0, 0x80, 0, 0x80, 0, 0x80, 0],
    'dnDiag': [0x88, 0x44, 0x22, 0x11, 0x88, 0x44, 0x22, 0x11],
    'upDiag': [0x11, 0x22, 0x44, 0x88, 0x11, 0x22, 0x44, 0x88],
    'ltDnDiag': [0x88, 0x44, 0x22, 0x11, 0x88, 0x44, 0x22, 0x11],
    'ltUpDiag': [0x11, 0x22, 0x44, 0x88, 0x11, 0x22, 0x44, 0x88],
    'dkDnDiag': [0xCC, 0x66, 0x33, 0x99, 0xCC, 0x66, 0x33, 0x99],
    'dkUpDiag': [0x33, 0x66, 0xCC, 0x99, 0x33, 0x66, 0xCC, 0x99],
    'wdDnDiag': [0xC1, 0xE0, 0x70, 0x38, 0x1C, 0x0E, 0x07, 0x83],
    'wdUpDiag': [0x83, 0x07, 0x0E, 0x1C, 0x38, 0x70, 0xE0, 0xC1],
    'dashDnDiag': [0x88, 0x44, 0, 0, 0x88, 0x44, 0, 0],
    'dashUpDiag': [0x11, 0x22, 0, 0, 0x11, 0x22, 0, 0],
    'diagCross': [0x81, 0x42, 0x24, 0x18, 0x18, 0x24, 0x42, 0x81],
    'smCheck': [0xCC, 0xCC, 0x33, 0x33, 0xCC, 0xCC, 0x33, 0x33],
    'lgCheck': [0xF0, 0xF0, 0xF0, 0xF0, 0x0F, 0x0F, 0x0F, 0x0F],
    'smConfetti': [0x80, 0x08, 0x40, 0x02, 0x10, 0x01, 0x20, 0x04],
    'lgConfetti': [0xB1, 0x30, 0x03, 0x1B, 0xD8, 0xC0, 0x0C, 0x8D],
    'horzBrick': [0xFF, 0x80, 0x80, 0x80, 0xFF, 0x08, 0x08, 0x08],
    'diagBrick': [0x01, 0x02, 0x04, 0x08, 0x18, 0x24, 0x42, 0x81],
    'solidDmnd': [0x10, 0x38, 0x7C, 0xFE, 0x7C, 0x38, 0x10, 0x00],
    'openDmnd': [0x80, 0x41, 0x22, 0x14, 0x08, 0x14, 0x22, 0x41],
    'dotDmnd': [0x80, 0x00, 0x22, 0x00, 0x08, 0x00, 0x22, 0x00],
    'plaid': [0xAA, 0x55, 0xAA, 0x55, 0xF0, 0xF0, 0xF0, 0xF0],
    'sphere': [0x77, 0x98, 0xF8, 0xF8, 0x77, 0x89, 0x8F, 0x8F],
    'weave': [0x88, 0x54, 0x22, 0x45, 0x88, 0x14, 0x22, 0x51],
    'divot': [0x00, 0x08, 0x04, 0x08, 0x00, 0x80, 0x40, 0x80],
    'shingle': [0x03, 0x84, 0x48, 0x30, 0x0C, 0x02, 0x01, 0x01],
    'wave': [0x00, 0x18, 0xA4, 0x03, 0x00, 0x18, 0xA4, 0x03],
    'trellis': [0xFF, 0x66, 0xFF, 0x99, 0xFF, 0x66, 0xFF, 0x99],
    'zigZag': [0x81, 0x42, 0x24, 0x18, 0x81, 0x42, 0x24, 0x18],
  };

  // ── Linhas ────────────────────────────────────────────────────────────────

  static const Map<String, List<double>> _dashes = {
    'sysDot': [1, 1],
    'sysDash': [3, 1],
    'sysDashDot': [3, 1, 1, 1],
    'sysDashDotDot': [3, 1, 1, 1, 1, 1],
    'dot': [1, 3],
    'dash': [4, 3],
    'lgDash': [8, 3],
    'dashDot': [4, 3, 1, 3],
    'lgDashDot': [8, 3, 1, 3],
    'lgDashDotDot': [8, 3, 1, 3, 1, 3],
  };

  /// Desenha o contorno [line] ao longo de [path]. [pxPerPt] converte a
  /// espessura em pontos para pixels do canvas.
  static void strokePath(
    Canvas canvas,
    Path path,
    ShapeLine line, {
    required double pxPerPt,
    Rect? bounds,
    bool drawArrows = true,
    double opacity = 1,
  }) {
    final color = line.color;
    if (color == null && line.gradient == null) return;
    final width = math.max(line.widthPt * pxPerPt, 0.6);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true
      ..strokeWidth = width
      ..strokeCap = switch (line.cap) {
        'rnd' => StrokeCap.round,
        'sq' => StrokeCap.square,
        _ => StrokeCap.butt,
      }
      ..strokeJoin = switch (line.join) {
        'bevel' => StrokeJoin.bevel,
        'miter' => StrokeJoin.miter,
        _ => StrokeJoin.round,
      }
      ..strokeMiterLimit = 8;
    if (line.gradient != null && bounds != null) {
      paint.shader = gradientShader(line.gradient!, bounds);
    } else {
      paint.color = _withOpacity(color!, opacity);
    }

    // Encurta o traço sob as pontas de seta cheias.
    var strokePathValue = path;
    final head = drawArrows ? line.headEnd : null;
    final tail = drawArrows ? line.tailEnd : null;
    if (head != null || tail != null) {
      strokePathValue = _trimForArrows(path, width, head, tail);
    }

    final pattern = line.dash == 'custom'
        ? line.customDash
        : (_dashes[line.dash] ?? const <double>[]);
    if (pattern.isNotEmpty) {
      // Com pontas arredondadas/quadradas o traço cresce: compensa.
      final capExtra = paint.strokeCap == StrokeCap.butt ? 0.0 : width;
      strokePathValue = _dashPath(
        strokePathValue,
        [
          for (var i = 0; i < pattern.length; i++)
            i.isEven
                ? math.max(pattern[i] * width - capExtra, 0.01)
                : pattern[i] * width + capExtra,
        ],
      );
    }

    if (line.compound != 'sng' && width >= 2) {
      // Linha dupla/tripla: traço inteiro com faixas internas apagadas.
      canvas.saveLayer(null, Paint());
      canvas.drawPath(strokePathValue, paint);
      final clear = Paint()
        ..style = PaintingStyle.stroke
        ..blendMode = BlendMode.clear
        ..strokeCap = paint.strokeCap
        ..strokeJoin = paint.strokeJoin;
      if (line.compound == 'tri') {
        canvas.drawPath(strokePathValue, clear..strokeWidth = width * 3 / 5);
        final inner = Paint()
          ..style = PaintingStyle.stroke
          ..color = paint.color
          ..strokeWidth = width / 5;
        canvas.drawPath(strokePathValue, inner);
      } else {
        canvas.drawPath(strokePathValue, clear..strokeWidth = width / 3);
      }
      canvas.restore();
    } else {
      canvas.drawPath(strokePathValue, paint);
    }

    if (head != null || tail != null) {
      final arrowPaint = Paint()
        ..isAntiAlias = true
        ..color = paint.color
        ..strokeWidth = width
        ..strokeJoin = StrokeJoin.miter;
      final metrics = path.computeMetrics().toList();
      if (metrics.isEmpty) return;
      if (head != null) {
        final m = metrics.first;
        final t = m.getTangentForOffset(0);
        if (t != null) {
          _drawArrow(canvas, t.position, -t.vector, head, width, arrowPaint);
        }
      }
      if (tail != null) {
        final m = metrics.last;
        final t = m.getTangentForOffset(m.length);
        if (t != null) {
          _drawArrow(canvas, t.position, t.vector, tail, width, arrowPaint);
        }
      }
    }
  }

  static double _arrowScale(String v) => switch (v) {
        'sm' => 2.0,
        'lg' => 5.0,
        _ => 3.0,
      };

  static (double, double) _arrowSize(LineEnd end, double width) {
    final w = math.max(width, 1.0);
    return (_arrowScale(end.length) * w, _arrowScale(end.width) * w);
  }

  static Path _trimForArrows(
    Path path,
    double width,
    LineEnd? head,
    LineEnd? tail,
  ) {
    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return path;
    double trim(LineEnd? e) {
      if (e == null) return 0;
      final (len, _) = _arrowSize(e, width);
      return switch (e.type) {
        'triangle' => len * 0.9,
        'stealth' => len * 0.6,
        'diamond' || 'oval' => len * 0.5,
        _ => 0,
      };
    }

    final out = Path();
    for (var i = 0; i < metrics.length; i++) {
      final m = metrics[i];
      final start = i == 0 ? trim(head) : 0.0;
      final end = i == metrics.length - 1 ? m.length - trim(tail) : m.length;
      if (end > start) out.addPath(m.extractPath(start, end), Offset.zero);
    }
    return out;
  }

  static void _drawArrow(
    Canvas canvas,
    Offset tip,
    Offset direction,
    LineEnd end,
    double width,
    Paint paint,
  ) {
    final d = direction.distance == 0 ? const Offset(1, 0) : direction;
    final u = d / d.distance;
    final n = Offset(-u.dy, u.dx);
    final (len, wid) = _arrowSize(end, width);
    final halfW = wid / 2;
    final base = tip - u * len;
    switch (end.type) {
      case 'triangle':
        canvas.drawPath(
          Path()
            ..moveTo(tip.dx, tip.dy)
            ..lineTo(base.dx + n.dx * halfW, base.dy + n.dy * halfW)
            ..lineTo(base.dx - n.dx * halfW, base.dy - n.dy * halfW)
            ..close(),
          paint..style = PaintingStyle.fill,
        );
      case 'stealth':
        final notch = tip - u * (len * 0.6);
        canvas.drawPath(
          Path()
            ..moveTo(tip.dx, tip.dy)
            ..lineTo(base.dx + n.dx * halfW, base.dy + n.dy * halfW)
            ..lineTo(notch.dx, notch.dy)
            ..lineTo(base.dx - n.dx * halfW, base.dy - n.dy * halfW)
            ..close(),
          paint..style = PaintingStyle.fill,
        );
      case 'diamond':
        final mid = tip - u * (len / 2);
        final back = tip - u * len;
        // Losango centrado na extremidade.
        final shift = u * (len / 2);
        canvas.drawPath(
          Path()
            ..moveTo(tip.dx + shift.dx, tip.dy + shift.dy)
            ..lineTo(mid.dx + n.dx * halfW + shift.dx,
                mid.dy + n.dy * halfW + shift.dy)
            ..lineTo(back.dx + shift.dx, back.dy + shift.dy)
            ..lineTo(mid.dx - n.dx * halfW + shift.dx,
                mid.dy - n.dy * halfW + shift.dy)
            ..close(),
          paint..style = PaintingStyle.fill,
        );
      case 'oval':
        canvas.save();
        canvas.translate(tip.dx, tip.dy);
        canvas.rotate(math.atan2(u.dy, u.dx));
        canvas.drawOval(
          Rect.fromCenter(center: Offset.zero, width: len, height: wid),
          paint..style = PaintingStyle.fill,
        );
        canvas.restore();
      case 'arrow':
        canvas.drawPath(
          Path()
            ..moveTo(base.dx + n.dx * halfW, base.dy + n.dy * halfW)
            ..lineTo(tip.dx, tip.dy)
            ..lineTo(base.dx - n.dx * halfW, base.dy - n.dy * halfW),
          paint
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.miter,
        );
    }
  }

  static Path _dashPath(Path source, List<double> pattern) {
    final out = Path();
    if (pattern.isEmpty) return source;
    for (final metric in source.computeMetrics()) {
      var distance = 0.0;
      var i = 0;
      var draw = true;
      while (distance < metric.length) {
        final len = pattern[i % pattern.length];
        final next = math.min(distance + len, metric.length);
        if (draw && next > distance) {
          out.addPath(metric.extractPath(distance, next), Offset.zero);
        }
        distance = next;
        draw = !draw;
        i++;
        if (i > 100000) break;
      }
    }
    return out;
  }

  // ── Efeitos ───────────────────────────────────────────────────────────────

  static double blurSigma(double blurPx) => blurPx <= 0 ? 0 : blurPx / 2.0;

  /// Deslocamento da sombra no espaço local (compensa a rotação da forma,
  /// pois a direção da sombra é relativa ao slide).
  static Offset shadowOffset(
    ShadowEffect s,
    double pxPerEmu, {
    double rotationDeg = 0,
    bool flipH = false,
    bool flipV = false,
  }) {
    final dist = s.distEmu * pxPerEmu;
    var a = (s.dirDeg - rotationDeg) * math.pi / 180;
    var o = Offset(math.cos(a) * dist, math.sin(a) * dist);
    if (flipH) o = Offset(-o.dx, o.dy);
    if (flipV) o = Offset(o.dx, -o.dy);
    a = 0;
    return o;
  }

  /// Sombra externa a partir de uma silhueta.
  static void paintOuterShadow(
    Canvas canvas,
    Path silhouette,
    ShadowEffect s,
    double pxPerEmu, {
    double rotationDeg = 0,
    bool flipH = false,
    bool flipV = false,
    Rect? bounds,
  }) {
    final off = shadowOffset(
      s,
      pxPerEmu,
      rotationDeg: rotationDeg,
      flipH: flipH,
      flipV: flipV,
    );
    final sigma = blurSigma(s.blurEmu * pxPerEmu);
    final paint = Paint()
      ..color = s.color
      ..isAntiAlias = true;
    if (sigma > 0) paint.maskFilter = MaskFilter.blur(BlurStyle.normal, sigma);
    var p = silhouette.shift(off);
    if ((s.scaleX != 1 || s.scaleY != 1) && bounds != null) {
      final anchor = Offset(bounds.center.dx, bounds.bottom) + off;
      final m = Matrix4.identity()
        ..translateByDouble(anchor.dx, anchor.dy, 0, 1)
        ..scaleByDouble(s.scaleX, s.scaleY, 1, 1)
        ..translateByDouble(-anchor.dx, -anchor.dy, 0, 1);
      p = p.transform(m.storage);
    }
    canvas.drawPath(p, paint);
  }

  static void paintInnerShadow(
    Canvas canvas,
    Path shape,
    ShadowEffect s,
    double pxPerEmu, {
    double rotationDeg = 0,
  }) {
    final off = shadowOffset(s, pxPerEmu, rotationDeg: rotationDeg);
    final sigma = math.max(blurSigma(s.blurEmu * pxPerEmu), 0.5);
    final bounds = shape.getBounds().inflate(sigma * 4 + off.distance);
    canvas.save();
    canvas.clipPath(shape);
    final inverse = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(bounds)
      ..addPath(shape.shift(off), Offset.zero);
    canvas.drawPath(
      inverse,
      Paint()
        ..color = s.color
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma),
    );
    canvas.restore();
  }

  static void paintGlow(
    Canvas canvas,
    Path silhouette,
    GlowEffect g,
    double pxPerEmu,
  ) {
    final r = g.radiusEmu * pxPerEmu;
    if (r <= 0) return;
    canvas.drawPath(
      silhouette,
      Paint()
        ..color = g.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = r
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r / 2.5),
    );
    canvas.drawPath(
      silhouette,
      Paint()
        ..color = g.color
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r / 2.5),
    );
  }

  /// Usado para converter bytes em uma imagem (atalho para o cache).
  static ui.Image? image(Uint8List bytes, {Color? transparentColor}) =>
      PptxImageCache.instance.get(bytes, transparentColor: transparentColor);
}
