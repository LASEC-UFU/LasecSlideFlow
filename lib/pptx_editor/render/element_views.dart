import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../models/pptx_models.dart';
import 'chart_painter.dart';
import 'image_cache.dart';
import 'ooxml_geometry.dart';
import 'shape_paint.dart';
import 'table_view.dart';
import 'text_layout.dart';

/// Bordas seletivas definidas pelo texto alternativo ("border: inferior").
enum SelectiveBorder { all, top, bottom, left, right }

GeometryResult? geometryFor({
  required String? preset,
  required CustomGeometry? custom,
  required Map<String, double> adjust,
  required double cxEmu,
  required double cyEmu,
  required double pxPerEmu,
}) {
  final size = Size(cxEmu, cyEmu);
  if (custom != null) {
    final g = OoxmlGeometry.custom(custom.xml, size, pxPerEmu);
    if (g != null && g.paths.isNotEmpty) return g;
  }
  final name = preset ?? 'rect';
  return OoxmlGeometry.preset(name, size, pxPerEmu, adjust: adjust) ??
      OoxmlGeometry.preset('rect', size, pxPerEmu);
}

// ─────────────────────────────────────────────────────────────────────────────
// Fundo
// ─────────────────────────────────────────────────────────────────────────────

class PptxBackgroundView extends StatelessWidget {
  final SlideBackground? background;
  final PresentationData pres;
  const PptxBackgroundView({super.key, this.background, required this.pres});

  @override
  Widget build(BuildContext context) {
    final fill = background?.fill ??
        (background?.imageBytes != null
            ? ImageFill(bytes: background!.imageBytes!)
            : SolidFill(Colors.white));
    return CustomPaint(
      painter: _FillPainter(fill, pres),
      size: Size.infinite,
    );
  }
}

class _FillPainter extends CustomPainter {
  final ShapeFill fill;
  final PresentationData pres;
  _FillPainter(this.fill, this.pres)
      : super(repaint: fill is ImageFill ? PptxImageCache.instance : null);

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    canvas.drawRect(r, Paint()..color = Colors.white);
    DrawingPaint.fillPath(
      canvas,
      Path()..addRect(r),
      r,
      fill,
      pxPerEmu: pres.emuToPx(1),
    );
  }

  @override
  bool shouldRepaint(_FillPainter old) => old.fill != fill;
}

// ─────────────────────────────────────────────────────────────────────────────
// Forma
// ─────────────────────────────────────────────────────────────────────────────

class PptxShapeView extends StatelessWidget {
  final ShapeElement el;
  final PresentationData pres;
  final double width;
  final double height;
  final SelectiveBorder border;

  const PptxShapeView({
    super.key,
    required this.el,
    required this.pres,
    required this.width,
    required this.height,
    this.border = SelectiveBorder.all,
  });

  @override
  Widget build(BuildContext context) {
    final pxPerEmu = pres.emuToPx(1);
    final geometry = geometryFor(
      preset: el.presetGeometry,
      custom: el.customGeometry,
      adjust: el.adjustValues,
      cxEmu: el.cxEmu,
      cyEmu: el.cyEmu,
      pxPerEmu: pxPerEmu,
    );
    final hasFill = el.fill != null && el.fill is! NoFill;
    final hasLine = el.outline?.color != null;
    final children = <Widget>[];
    if (geometry != null && (hasFill || hasLine || el.effects != null)) {
      children.add(
        Positioned.fill(
          child: CustomPaint(
            painter: _ShapePainter(
              geometry: geometry,
              el: el,
              pres: pres,
              border: border,
            ),
          ),
        ),
      );
    }

    final paragraphs = el.paragraphs;
    final hasText = paragraphs.any((p) => p.runs.isNotEmpty);
    if (hasText) {
      final bp = el.bodyProps;
      var textRect = geometry?.textRect ?? Rect.fromLTWH(0, 0, width, height);
      // Flip espelha a geometria, mas não o texto: o retângulo de texto é
      // espelhado junto com a forma.
      if (el.flipH) {
        textRect = Rect.fromLTRB(
          width - textRect.right,
          textRect.top,
          width - textRect.left,
          textRect.bottom,
        );
      }
      if (el.flipV) {
        textRect = Rect.fromLTRB(
          textRect.left,
          height - textRect.bottom,
          textRect.right,
          height - textRect.top,
        );
      }
      final inner = Rect.fromLTRB(
        textRect.left + pres.emuToPx(bp.insetLeftEmu),
        textRect.top + pres.emuToPx(bp.insetTopEmu),
        textRect.right - pres.emuToPx(bp.insetRightEmu),
        textRect.bottom - pres.emuToPx(bp.insetBottomEmu),
      );
      final shadow = (!hasFill && !hasLine) ? el.effects?.outerShadow : null;
      Widget text = PptxTextLayout(pres).body(
        paragraphs,
        bp,
        width: math.max(inner.width, 0),
        height: math.max(inner.height, 0),
        textShadow: shadow,
      );
      var turns = 0.0;
      if (el.flipV) turns += 180;
      turns += bp.rotationDeg;
      if (bp.upright && (el.rotationDeg ?? 0) != 0) turns -= el.rotationDeg!;
      if (turns % 360 != 0) {
        text = Transform.rotate(angle: turns * math.pi / 180, child: text);
      }
      children.add(Positioned.fromRect(rect: inner, child: text));
    }
    return SizedBox(
      width: width,
      height: height,
      child: Stack(clipBehavior: Clip.none, children: children),
    );
  }
}

class _ShapePainter extends CustomPainter {
  final GeometryResult geometry;
  final ShapeElement el;
  final PresentationData pres;
  final SelectiveBorder border;

  _ShapePainter({
    required this.geometry,
    required this.el,
    required this.pres,
    required this.border,
  }) : super(repaint: el.fill is ImageFill ? PptxImageCache.instance : null);

  Path _flipped(Path p, Size size) {
    if (!el.flipH && !el.flipV) return p;
    final m = Matrix4.identity()
      ..translateByDouble(
          el.flipH ? size.width : 0, el.flipV ? size.height : 0, 0, 1)
      ..scaleByDouble(el.flipH ? -1 : 1, el.flipV ? -1 : 1, 1, 1);
    return p.transform(m.storage);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final pxPerEmu = pres.emuToPx(1);
    final pxPerPt = pres.ptToPx(1);
    final rot = el.rotationDeg ?? 0;
    final fill = el.fill;
    final line = el.outline;
    final effects = el.effects;
    final paths = [
      for (final gp in geometry.paths)
        (path: _flipped(gp.path, size), fill: gp.fill, stroke: gp.stroke),
    ];
    final silhouette = Path()..fillType = PathFillType.evenOdd;
    for (final p in paths) {
      if (p.fill != 'none') silhouette.addPath(p.path, Offset.zero);
    }
    final hasFill = fill != null && fill is! NoFill;

    void drawBody(Canvas c) {
      for (final p in paths) {
        if (p.fill == 'none' || !hasFill) continue;
        var f = fill;
        if (p.fill != 'norm' && f is SolidFill) {
          f = SolidFill(_modulate(f.color, p.fill));
        }
        DrawingPaint.fillPath(
          c,
          p.path,
          bounds,
          f,
          rotationDeg: rot,
          pxPerEmu: pxPerEmu,
        );
        if (p.fill != 'norm' && f is! SolidFill) {
          // Faces mais claras/escuras (formas 3D: cubo, bisel…).
          c.drawPath(
            p.path,
            Paint()..color = _shadeOverlay(p.fill),
          );
        }
      }
      if (line != null && line.color != null) {
        switch (border) {
          case SelectiveBorder.all:
            for (final p in paths) {
              if (!p.stroke) continue;
              DrawingPaint.strokePath(
                c,
                p.path,
                line,
                pxPerPt: pxPerPt,
                bounds: bounds,
              );
            }
          default:
            final a = switch (border) {
              SelectiveBorder.top => (bounds.topLeft, bounds.topRight),
              SelectiveBorder.bottom => (bounds.bottomLeft, bounds.bottomRight),
              SelectiveBorder.left => (bounds.topLeft, bounds.bottomLeft),
              _ => (bounds.topRight, bounds.bottomRight),
            };
            DrawingPaint.strokePath(
              c,
              Path()
                ..moveTo(a.$1.dx, a.$1.dy)
                ..lineTo(a.$2.dx, a.$2.dy),
              line,
              pxPerPt: pxPerPt,
            );
        }
      }
    }

    // Reflexo.
    final refl = effects?.reflection;
    if (refl != null) {
      final dist = refl.distEmu * pxPerEmu;
      final h = size.height;
      final area = Rect.fromLTWH(
        -size.width,
        h + dist,
        size.width * 3,
        h * refl.endPos,
      );
      canvas.saveLayer(area, Paint());
      canvas.save();
      canvas.translate(0, 2 * h + dist);
      canvas.scale(1, -1);
      drawBody(canvas);
      canvas.restore();
      canvas.drawRect(
        area,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.Gradient.linear(
            Offset(0, h + dist),
            Offset(0, h + dist + h * refl.endPos),
            [
              Color.fromRGBO(0, 0, 0, refl.startAlpha),
              Color.fromRGBO(0, 0, 0, refl.endAlpha),
            ],
          ),
      );
      canvas.restore();
    }

    // Sombra externa.
    final outer = effects?.outerShadow;
    if (outer != null) {
      if (hasFill) {
        DrawingPaint.paintOuterShadow(
          canvas,
          silhouette,
          outer,
          pxPerEmu,
          rotationDeg: rot,
          flipH: el.flipH,
          flipV: el.flipV,
          bounds: bounds,
        );
      } else if (line?.color != null) {
        final off =
            DrawingPaint.shadowOffset(outer, pxPerEmu, rotationDeg: rot);
        final sigma = DrawingPaint.blurSigma(outer.blurEmu * pxPerEmu);
        canvas.save();
        canvas.translate(off.dx, off.dy);
        for (final p in paths) {
          if (!p.stroke) continue;
          canvas.drawPath(
            p.path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(line!.widthPt * pxPerPt, 1)
              ..color = outer.color
              ..maskFilter =
                  sigma > 0 ? MaskFilter.blur(BlurStyle.normal, sigma) : null,
          );
        }
        canvas.restore();
      }
    }

    // Brilho.
    final glow = effects?.glow;
    if (glow != null) {
      DrawingPaint.paintGlow(canvas, silhouette, glow, pxPerEmu);
    }

    final soft = (effects?.softEdgeEmu ?? 0) * pxPerEmu;
    if (soft > 0) {
      // Bordas suaves: desenha a forma numa camada e apaga as bordas com a
      // silhueta invertida desfocada.
      canvas.saveLayer(bounds.inflate(soft * 2), Paint());
      drawBody(canvas);
      canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(bounds.inflate(soft * 4))
          ..addPath(silhouette, Offset.zero),
        Paint()
          ..blendMode = BlendMode.dstOut
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, soft / 2),
      );
      canvas.restore();
    } else {
      drawBody(canvas);
    }

    final inner = effects?.innerShadow;
    if (inner != null && hasFill) {
      DrawingPaint.paintInnerShadow(
        canvas,
        silhouette,
        inner,
        pxPerEmu,
        rotationDeg: rot,
      );
    }
  }

  Color _modulate(Color c, String mode) {
    // Mesma regra do PowerPoint: mistura com branco/preto em RGB.
    final (toWhite, factor) = switch (mode) {
      'lighten' => (true, 0.4),
      'lightenLess' => (true, 0.2),
      'darken' => (false, 0.6),
      'darkenLess' => (false, 0.8),
      _ => (false, 1.0),
    };
    double ch(double v) => toWhite ? v + (1 - v) * factor : v * factor;
    return Color.from(alpha: c.a, red: ch(c.r), green: ch(c.g), blue: ch(c.b));
  }

  Color _shadeOverlay(String mode) => switch (mode) {
        'lighten' => const Color(0x66FFFFFF),
        'lightenLess' => const Color(0x33FFFFFF),
        'darken' => const Color(0x66000000),
        'darkenLess' => const Color(0x33000000),
        _ => const Color(0x00000000),
      };

  @override
  bool shouldRepaint(_ShapePainter old) =>
      old.el != el || old.geometry != geometry || old.border != border;
}

// ─────────────────────────────────────────────────────────────────────────────
// Imagem
// ─────────────────────────────────────────────────────────────────────────────

class PptxImageView extends StatelessWidget {
  final ImageElement el;
  final PresentationData pres;
  final double width;
  final double height;

  const PptxImageView({
    super.key,
    required this.el,
    required this.pres,
    required this.width,
    required this.height,
  });

  bool get _isSvg => (el.mimeType ?? '').toLowerCase().contains('svg');

  @override
  Widget build(BuildContext context) {
    final pxPerEmu = pres.emuToPx(1);
    final geometry =
        (el.presetGeometry != null && el.presetGeometry != 'rect') ||
                el.customGeometry != null
            ? geometryFor(
                preset: el.presetGeometry,
                custom: el.customGeometry,
                adjust: el.adjustValues,
                cxEmu: el.cxEmu,
                cyEmu: el.cyEmu,
                pxPerEmu: pxPerEmu,
              )
            : null;

    if (_isSvg && el.imageBytes != null) {
      Widget svg = SvgPicture.memory(
        el.imageBytes!,
        width: width,
        height: height,
        fit: BoxFit.fill,
        colorFilter: el.adjustments == null
            ? null
            : ColorFilter.matrix(_adjustMatrix(el.adjustments!)),
      );
      if (geometry != null) {
        svg = ClipPath(clipper: _PathClipper(geometry.outline), child: svg);
      }
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
              child: Opacity(opacity: el.adjustments?.alpha ?? 1, child: svg)),
          if (el.outline != null)
            Positioned.fill(
              child: CustomPaint(
                painter: _OutlinePainter(el.outline!, geometry, pres),
              ),
            ),
        ],
      );
    }
    return CustomPaint(
      size: Size(width, height),
      painter: _ImagePainter(el: el, geometry: geometry, pres: pres),
    );
  }
}

class _PathClipper extends CustomClipper<Path> {
  final Path path;
  _PathClipper(this.path);
  @override
  Path getClip(Size size) => path;
  @override
  bool shouldReclip(_PathClipper oldClipper) => oldClipper.path != path;
}

class _OutlinePainter extends CustomPainter {
  final ShapeLine line;
  final GeometryResult? geometry;
  final PresentationData pres;
  _OutlinePainter(this.line, this.geometry, this.pres);

  @override
  void paint(Canvas canvas, Size size) {
    final path = geometry?.outline ?? (Path()..addRect(Offset.zero & size));
    DrawingPaint.strokePath(canvas, path, line, pxPerPt: pres.ptToPx(1));
  }

  @override
  bool shouldRepaint(_OutlinePainter oldDelegate) => true;
}

class _ImagePainter extends CustomPainter {
  final ImageElement el;
  final GeometryResult? geometry;
  final PresentationData pres;

  _ImagePainter({required this.el, required this.geometry, required this.pres})
      : super(repaint: PptxImageCache.instance);

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final pxPerEmu = pres.emuToPx(1);
    final clip = geometry?.outline ?? (Path()..addRect(bounds));
    final effects = el.effects;

    final bytes = el.imageBytes;
    final adj = el.adjustments;
    final image = bytes == null
        ? null
        : PptxImageCache.instance.get(
            bytes,
            transparentColor: adj?.transparentColor,
          );

    // Sombra/brilho seguem o canal alfa da imagem (PNG transparente) quando
    // não há preenchimento nem contorno.
    final alphaSilhouette =
        image != null && el.fill == null && el.outline == null;
    void silhouette(Color color, Offset offset, double sigma) {
      canvas.saveLayer(
        bounds.inflate(sigma * 3 + offset.distance),
        Paint()
          ..colorFilter = ColorFilter.mode(color, BlendMode.srcIn)
          ..imageFilter = sigma > 0
              ? ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma)
              : null,
      );
      canvas.translate(offset.dx, offset.dy);
      canvas.clipPath(clip);
      DrawingPaint.drawCroppedImage(canvas, image!, bounds, el.crop, Paint());
      canvas.restore();
    }

    final shadow = effects?.outerShadow;
    if (shadow != null) {
      if (alphaSilhouette) {
        silhouette(
          shadow.color,
          DrawingPaint.shadowOffset(
            shadow,
            pxPerEmu,
            rotationDeg: el.rotationDeg ?? 0,
          ),
          DrawingPaint.blurSigma(shadow.blurEmu * pxPerEmu),
        );
      } else {
        DrawingPaint.paintOuterShadow(
          canvas,
          clip,
          shadow,
          pxPerEmu,
          rotationDeg: el.rotationDeg ?? 0,
          bounds: bounds,
        );
      }
    }
    if (effects?.glow != null) {
      if (alphaSilhouette) {
        final r = effects!.glow!.radiusEmu * pxPerEmu;
        silhouette(effects.glow!.color, Offset.zero, r / 2);
      } else {
        DrawingPaint.paintGlow(canvas, clip, effects!.glow!, pxPerEmu);
      }
    }
    if (el.fill != null) {
      DrawingPaint.fillPath(canvas, clip, bounds, el.fill, pxPerEmu: pxPerEmu);
    }
    if (image != null) {
      final paint = Paint()
        ..isAntiAlias = true
        ..filterQuality = FilterQuality.medium;
      if (adj != null) {
        paint.colorFilter = ColorFilter.matrix(_adjustMatrix(adj));
      }
      if ((effects?.softEdgeEmu ?? 0) > 0) {
        canvas.saveLayer(bounds, Paint());
      }
      canvas.save();
      canvas.clipPath(clip);
      DrawingPaint.drawCroppedImage(canvas, image, bounds, el.crop, paint);
      canvas.restore();
      if ((effects?.softEdgeEmu ?? 0) > 0) {
        final r = effects!.softEdgeEmu * pxPerEmu;
        canvas.drawPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(bounds.inflate(r * 2))
            ..addPath(clip, Offset.zero),
          Paint()
            ..blendMode = BlendMode.dstOut
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, r / 2),
        );
        canvas.restore();
      }
    }

    if (effects?.innerShadow != null) {
      DrawingPaint.paintInnerShadow(
          canvas, clip, effects!.innerShadow!, pxPerEmu);
    }
    final line = el.outline;
    if (line != null) {
      DrawingPaint.strokePath(canvas, clip, line, pxPerPt: pres.ptToPx(1));
    }
  }

  @override
  bool shouldRepaint(_ImagePainter oldDelegate) =>
      oldDelegate.el != el || oldDelegate.geometry != geometry;
}

/// Matriz de cor 5×4 com os ajustes de imagem do PowerPoint.
List<double> _adjustMatrix(ImageAdjustments a) {
  var m = <double>[
    1, 0, 0, 0, 0, //
    0, 1, 0, 0, 0, //
    0, 0, 1, 0, 0, //
    0, 0, 0, 1, 0, //
  ];
  List<double> mul(List<double> b, List<double> a) {
    // Resultado = b ∘ a (aplica a depois b).
    final out = List<double>.filled(20, 0);
    for (var r = 0; r < 4; r++) {
      for (var c = 0; c < 5; c++) {
        var v = 0.0;
        for (var k = 0; k < 4; k++) {
          v += b[r * 5 + k] * a[k * 5 + c];
        }
        if (c == 4) v += b[r * 5 + 4];
        out[r * 5 + c] = v;
      }
    }
    return out;
  }

  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  if (a.grayscale || a.biLevelThreshold != null) {
    m = mul([
      lr, lg, lb, 0, 0, //
      lr, lg, lb, 0, 0, //
      lr, lg, lb, 0, 0, //
      0, 0, 0, 1, 0,
    ], m);
  }
  if (a.biLevelThreshold != null) {
    const k = 40.0;
    final off = -k * a.biLevelThreshold! * 255 + 127;
    m = mul([
      k, 0, 0, 0, off, //
      0, k, 0, 0, off, //
      0, 0, k, 0, off, //
      0, 0, 0, 1, 0,
    ], m);
  }
  if (a.brightness != 0 || a.contrast != 0) {
    final c = a.contrast.clamp(-0.99, 0.99);
    final s = c >= 0 ? 1 / (1 - c) : 1 + c;
    final o = (0.5 - 0.5 * s + a.brightness) * 255;
    m = mul([
      s, 0, 0, 0, o, //
      0, s, 0, 0, o, //
      0, 0, s, 0, o, //
      0, 0, 0, 1, 0,
    ], m);
  }
  if (a.duotoneDark != null && a.duotoneLight != null) {
    final d = a.duotoneDark!, l = a.duotoneLight!;
    List<double> row(double dc, double lc) =>
        [(lc - dc) * lr, (lc - dc) * lg, (lc - dc) * lb, 0, dc * 255];
    m = mul([
      ...row(d.r, l.r),
      ...row(d.g, l.g),
      ...row(d.b, l.b),
      0,
      0,
      0,
      1,
      0,
    ], m);
  }
  if (a.alpha < 1) {
    m = mul([
      1, 0, 0, 0, 0, //
      0, 1, 0, 0, 0, //
      0, 0, 1, 0, 0, //
      0, 0, 0, a.alpha, 0,
    ], m);
  }
  return m;
}

// ─────────────────────────────────────────────────────────────────────────────
// Tabela e gráfico
// ─────────────────────────────────────────────────────────────────────────────

Widget buildTableView(
  TableElement el,
  PresentationData pres,
  double width,
  double height,
) =>
    PptxTableView(table: el, pres: pres, width: width, height: height);

Widget buildChartView(
  ChartElement el,
  PresentationData pres,
  double width,
  double height,
) =>
    CustomPaint(
      size: Size(width, height),
      painter: ChartPainter(el.chart, pres),
    );
