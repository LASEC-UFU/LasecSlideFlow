import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/pptx_models.dart';
import 'number_format.dart';
import 'shape_paint.dart';
import 'text_layout.dart';

/// Desenha um gráfico DrawingML a partir de [ChartSpec].
class ChartPainter extends CustomPainter {
  final ChartSpec spec;
  final PresentationData pres;

  ChartPainter(this.spec, this.pres);

  late final PptxTextLayout _text = PptxTextLayout(pres);
  double get _pxPerPt => pres.ptToPx(1);

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    DrawingPaint.fillPath(
      canvas,
      Path()..addRect(bounds),
      bounds,
      spec.chartFill,
      pxPerEmu: pres.emuToPx(1),
    );
    if (spec.chartLine != null) {
      DrawingPaint.strokePath(
        canvas,
        Path()..addRect(bounds.deflate(0.5)),
        spec.chartLine!,
        pxPerPt: _pxPerPt,
      );
    }
    final pad = math.min(size.width, size.height) * 0.04;
    var area = bounds.deflate(pad);

    // Título.
    if (spec.title != null && spec.title!.trim().isNotEmpty) {
      final tp = _painter(
        spec.title!,
        spec.titleStyle ?? spec.textStyle,
        maxWidth: area.width,
        align: TextAlign.center,
      );
      tp.paint(canvas, Offset(area.center.dx - tp.width / 2, area.top));
      area = Rect.fromLTRB(
        area.left,
        area.top + tp.height + pad * 0.6,
        area.right,
        area.bottom,
      );
      tp.dispose();
    }

    // Legenda.
    final legend = spec.legend;
    if (legend != null) {
      area = _paintLegend(canvas, legend, area, pad);
    }

    if (spec.plots.isEmpty) return;
    final first = spec.plots.first;
    if (first.type == 'pie' || first.type == 'doughnut') {
      _paintPie(canvas, first, area);
    } else if (first.type == 'radar') {
      _paintRadar(canvas, first, area);
    } else {
      _paintCartesian(canvas, area);
    }
  }

  // ── Texto ─────────────────────────────────────────────────────────────────

  TextPainter _painter(
    String text,
    RunProperties? style, {
    double maxWidth = double.infinity,
    TextAlign align = TextAlign.left,
  }) {
    final ts = _text.runStyle(
      style ?? const RunProperties(fontSizePt: 10, color: Color(0xFF595959)),
    );
    final tp = TextPainter(
      text: TextSpan(text: text, style: ts.copyWith(height: null)),
      textDirection: TextDirection.ltr,
      textAlign: align,
    );
    tp.layout(maxWidth: maxWidth.isFinite ? math.max(maxWidth, 1) : maxWidth);
    return tp;
  }

  // ── Legenda ───────────────────────────────────────────────────────────────

  List<(String, ShapeFill?, ShapeLine?, ChartMarker?)> _legendEntries() {
    final first = spec.plots.first;
    if ((first.type == 'pie' || first.type == 'doughnut') &&
        first.series.isNotEmpty) {
      final s = first.series.first;
      return [
        for (var i = 0; i < s.values.length; i++)
          (
            i < s.categories.length ? s.categories[i] : '${i + 1}',
            s.pointFills[i] ?? s.fill,
            null,
            null,
          ),
      ];
    }
    final reversed = first.type == 'bar' && first.barDir == 'bar';
    final list = [
      for (final p in spec.plots)
        for (final s in p.series)
          (
            s.name,
            p.type == 'line' || p.type == 'scatter' || p.type == 'radar'
                ? null
                : s.fill,
            s.line,
            s.marker,
          ),
    ];
    return reversed ? list.reversed.toList() : list;
  }

  Rect _paintLegend(Canvas canvas, ChartLegend legend, Rect area, double pad) {
    final entries = _legendEntries();
    if (entries.isEmpty) return area;
    final style = legend.textStyle ?? spec.textStyle;
    final painters = [for (final e in entries) _painter(e.$1, style)];
    final lineH = painters.map((p) => p.height).fold<double>(0, math.max);
    final swatch = lineH * 0.6;
    final gap = swatch * 0.6;
    final horizontal = legend.pos == 't' || legend.pos == 'b';
    var result = area;
    if (horizontal) {
      final widths = [
        for (final p in painters) swatch + gap + p.width + gap * 2,
      ];
      final total = widths.fold<double>(0, (s, w) => s + w);
      var x = area.center.dx - math.min(total, area.width) / 2;
      final y = legend.pos == 't' ? area.top : area.bottom - lineH;
      for (var i = 0; i < entries.length; i++) {
        _legendSwatch(canvas, entries[i],
            Rect.fromLTWH(x, y + (lineH - swatch) / 2, swatch, swatch));
        painters[i].paint(canvas, Offset(x + swatch + gap, y));
        x += widths[i];
      }
      if (!legend.overlay) {
        result = legend.pos == 't'
            ? Rect.fromLTRB(area.left, area.top + lineH + pad * 0.5, area.right,
                area.bottom)
            : Rect.fromLTRB(area.left, area.top, area.right,
                area.bottom - lineH - pad * 0.5);
      }
    } else {
      final maxW =
          painters.map((p) => p.width).fold<double>(0, math.max) + swatch + gap;
      final totalH = lineH * entries.length * 1.15;
      final x = legend.pos == 'l' ? area.left : area.right - maxW;
      var y = legend.pos == 'tr' ? area.top : area.center.dy - totalH / 2;
      for (var i = 0; i < entries.length; i++) {
        _legendSwatch(canvas, entries[i],
            Rect.fromLTWH(x, y + (lineH - swatch) / 2, swatch, swatch));
        painters[i].paint(canvas, Offset(x + swatch + gap, y));
        y += lineH * 1.15;
      }
      if (!legend.overlay) {
        result = legend.pos == 'l'
            ? Rect.fromLTRB(
                area.left + maxW + pad, area.top, area.right, area.bottom)
            : Rect.fromLTRB(
                area.left, area.top, area.right - maxW - pad, area.bottom);
      }
    }
    for (final p in painters) {
      p.dispose();
    }
    return result;
  }

  void _legendSwatch(
    Canvas canvas,
    (String, ShapeFill?, ShapeLine?, ChartMarker?) e,
    Rect r,
  ) {
    if (e.$2 != null) {
      DrawingPaint.fillPath(canvas, Path()..addRect(r), r, e.$2);
      return;
    }
    final line = e.$3;
    if (line != null) {
      final y = r.center.dy;
      DrawingPaint.strokePath(
        canvas,
        Path()
          ..moveTo(r.left - r.width * 0.4, y)
          ..lineTo(r.right + r.width * 0.4, y),
        line,
        pxPerPt: _pxPerPt,
        drawArrows: false,
      );
    }
    final m = e.$4;
    if (m != null && m.symbol != 'none') {
      _marker(canvas, r.center, m, line?.color);
    }
  }

  // ── Pizza / rosca ─────────────────────────────────────────────────────────

  void _paintPie(Canvas canvas, ChartPlot plot, Rect area) {
    if (plot.series.isEmpty) return;
    final s = plot.series.first;
    final values = s.values.map((v) => (v ?? 0).abs()).toList();
    final total = values.fold<double>(0, (a, b) => a + b);
    if (total <= 0) return;
    final radius = math.min(area.width, area.height) / 2 * 0.95;
    final center = area.center;
    var angle = -math.pi / 2 + plot.firstSliceAngle * math.pi / 180;
    final hole = plot.type == 'doughnut' ? radius * plot.holeSize / 100 : 0.0;
    final labelStyle =
        s.labels?.textStyle ?? plot.labels?.textStyle ?? spec.textStyle;
    final labels = s.labels ?? plot.labels;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i] / total * 2 * math.pi;
      final mid = angle + sweep / 2;
      final explode = s.explosion > 0 ? radius * s.explosion / 100 : 0.0;
      final c = center + Offset(math.cos(mid), math.sin(mid)) * explode;
      final path = Path()
        ..moveTo(c.dx + math.cos(angle) * hole, c.dy + math.sin(angle) * hole)
        ..arcTo(
            Rect.fromCircle(center: c, radius: radius), angle, sweep, false);
      if (hole > 0) {
        path.arcTo(
          Rect.fromCircle(center: c, radius: hole),
          angle + sweep,
          -sweep,
          false,
        );
      } else {
        path.lineTo(c.dx, c.dy);
      }
      path.close();
      final fill = s.pointFills[i] ?? s.fill;
      DrawingPaint.fillPath(canvas, path, path.getBounds(), fill);
      final line = s.pointLines[i] ??
          s.line ??
          const ShapeLine(color: Colors.white, widthPt: 0.75);
      DrawingPaint.strokePath(canvas, path, line, pxPerPt: _pxPerPt);
      if (labels != null && labels.any) {
        final parts = <String>[
          if (labels.showSerName) s.name,
          if (labels.showCatName && i < s.categories.length) s.categories[i],
          if (labels.showVal)
            formatNumber(s.values[i] ?? 0, labels.numFmt ?? s.numFmt),
          if (labels.showPercent)
            formatNumber(values[i] / total, labels.numFmt ?? '0%'),
        ];
        final tp = _painter(parts.join(labels.separator), labelStyle);
        final rr = hole > 0
            ? (radius + hole) / 2
            : (labels.pos == 'outEnd' ? radius * 1.12 : radius * 0.65);
        final p = c + Offset(math.cos(mid), math.sin(mid)) * rr;
        tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
        tp.dispose();
      }
      angle += sweep;
    }
  }

  // ── Radar ─────────────────────────────────────────────────────────────────

  void _paintRadar(Canvas canvas, ChartPlot plot, Rect area) {
    final n = plot.series.fold<int>(0, (m, s) => math.max(m, s.values.length));
    if (n == 0) return;
    final maxV = plot.series
        .expand((s) => s.values)
        .whereType<double>()
        .fold<double>(0, math.max);
    final scale = _niceScale(0, maxV);
    final center = area.center;
    final radius = math.min(area.width, area.height) / 2 * 0.8;
    final grid = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0xFFD9D9D9)
      ..strokeWidth = _pxPerPt * 0.75;
    Offset pt(int i, double r) {
      final a = -math.pi / 2 + i * 2 * math.pi / n;
      return center + Offset(math.cos(a), math.sin(a)) * r;
    }

    for (var t = scale.min + scale.unit;
        t <= scale.max + 1e-9;
        t += scale.unit) {
      final r = radius * (t - scale.min) / (scale.max - scale.min);
      final path = Path()..moveTo(pt(0, r).dx, pt(0, r).dy);
      for (var i = 1; i < n; i++) {
        path.lineTo(pt(i, r).dx, pt(i, r).dy);
      }
      path.close();
      canvas.drawPath(path, grid);
    }
    final cats = plot.series.first.categories;
    for (var i = 0; i < n; i++) {
      canvas.drawLine(center, pt(i, radius), grid);
      if (i < cats.length) {
        final tp = _painter(
          cats[i],
          _axis('cat', plot)?.textStyle ?? spec.textStyle,
        );
        final p = pt(i, radius * 1.1);
        tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
        tp.dispose();
      }
    }
    for (final s in plot.series) {
      final path = Path();
      for (var i = 0; i < s.values.length; i++) {
        final r =
            radius * ((s.values[i] ?? 0) - scale.min) / (scale.max - scale.min);
        final p = pt(i, r);
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      path.close();
      if (plot.radarStyle == 'filled') {
        DrawingPaint.fillPath(canvas, path, path.getBounds(), s.fill);
      }
      if (s.line != null) {
        DrawingPaint.strokePath(canvas, path, s.line!, pxPerPt: _pxPerPt);
      }
    }
  }

  // ── Cartesiano (barras, linhas, áreas, dispersão) ─────────────────────────

  ChartAxis? _axis(String kind, ChartPlot plot) {
    for (final id in plot.axisIds) {
      final a = spec.axes.where((x) => x.id == id).firstOrNull;
      if (a == null) continue;
      if (kind == 'val' && a.kind == 'val') return a;
      if (kind == 'cat' && a.kind != 'val') return a;
    }
    // Dispersão: dois eixos de valor (o primeiro é X).
    if (kind == 'cat') {
      final vals = plot.axisIds
          .map((id) => spec.axes.where((x) => x.id == id).firstOrNull)
          .whereType<ChartAxis>()
          .where((a) => a.kind == 'val')
          .toList();
      if (vals.length == 2) {
        return vals.firstWhere(
          (a) => a.pos == 'b' || a.pos == 't',
          orElse: () => vals.first,
        );
      }
    }
    return null;
  }

  void _paintCartesian(Canvas canvas, Rect area) {
    final plots = spec.plots;
    final main = plots.first;
    final horizontal = main.type == 'bar' && main.barDir == 'bar';
    final isScatter = main.type == 'scatter' || main.type == 'bubble';
    final catAxis = _axis('cat', main);
    var valAxis = _axis('val', main);
    if (isScatter) {
      final vals = spec.axes.where((a) => a.kind == 'val').toList();
      valAxis = vals.firstWhere(
        (a) => a.pos == 'l' || a.pos == 'r',
        orElse: () =>
            vals.isNotEmpty ? vals.last : const ChartAxis(id: '', kind: 'val'),
      );
    }

    final nCats = plots
        .expand((p) => p.series)
        .fold<int>(0, (m, s) => math.max(m, s.values.length));
    if (nCats == 0) return;
    final categories = plots
            .expand((p) => p.series)
            .map((s) => s.categories)
            .where((c) => c.isNotEmpty)
            .firstOrNull ??
        [for (var i = 0; i < nCats; i++) '${i + 1}'];

    // Faixa de valores.
    double minV = double.infinity, maxV = -double.infinity;
    for (final p in plots) {
      final stacked = p.grouping == 'stacked' || p.grouping == 'percentStacked';
      if (p.grouping == 'percentStacked') {
        minV = math.min(minV, 0);
        maxV = math.max(maxV, 1);
        continue;
      }
      if (stacked) {
        for (var i = 0; i < nCats; i++) {
          var pos = 0.0, neg = 0.0;
          for (final s in p.series) {
            final v = i < s.values.length ? (s.values[i] ?? 0) : 0.0;
            v >= 0 ? pos += v : neg += v;
          }
          minV = math.min(minV, neg);
          maxV = math.max(maxV, pos);
        }
      } else {
        for (final s in p.series) {
          for (final v in s.values.whereType<double>()) {
            minV = math.min(minV, v);
            maxV = math.max(maxV, v);
          }
        }
      }
    }
    if (!minV.isFinite) minV = 0;
    if (!maxV.isFinite) maxV = 1;
    final barLike = main.type == 'bar' || main.type == 'area';
    if (barLike || minV > 0 && (maxV - minV) / maxV > 1 / 6) {
      if (minV > 0) minV = 0;
    }
    if (maxV < 0 && barLike) maxV = 0;
    final axisFontPx = _text
            .runStyle(valAxis?.textStyle ??
                spec.textStyle ??
                const RunProperties(fontSizePt: 9))
            .fontSize ??
        12;
    final maxIntervals = horizontal
        ? (area.width * 0.85 / (axisFontPx * 5)).floor().clamp(2, 10)
        : (area.height * 0.85 / (axisFontPx * 1.9)).floor().clamp(2, 10);
    final scale = _niceScale(
      valAxis?.min ?? minV,
      valAxis?.max ?? maxV,
      fixedMin: valAxis?.min != null,
      fixedMax: valAxis?.max != null,
      unit: valAxis?.majorUnit,
      maxIntervals: maxIntervals,
    );

    // Escala X da dispersão.
    _Scale? xScale;
    if (isScatter) {
      double xmin = double.infinity, xmax = -double.infinity;
      for (final s in main.series) {
        for (final v in (s.xValues ?? const <double?>[]).whereType<double>()) {
          xmin = math.min(xmin, v);
          xmax = math.max(xmax, v);
        }
      }
      if (!xmin.isFinite) {
        xmin = 1;
        xmax = nCats.toDouble();
      }
      if (xmin > 0) xmin = 0;
      xScale = _niceScale(
        catAxis?.min ?? xmin,
        catAxis?.max ?? xmax,
        fixedMin: catAxis?.min != null,
        fixedMax: catAxis?.max != null,
        maxIntervals:
            (area.width * 0.85 / (axisFontPx * 4)).floor().clamp(2, 10),
      );
    }

    final valFmt = valAxis?.numFmt ??
        (main.grouping == 'percentStacked'
            ? '0%'
            : main.series.firstOrNull?.numFmt);
    final valStyle = valAxis?.textStyle ?? spec.textStyle;
    final catStyle = catAxis?.textStyle ?? spec.textStyle;
    final showVal = valAxis == null || !valAxis.deleted;
    final showCat = catAxis == null || !catAxis.deleted;

    // Espaço para rótulos dos eixos.
    final valLabels = <String>[
      for (var t = scale.min;
          t <= scale.max + scale.unit * 1e-6;
          t += scale.unit)
        formatNumber(t, valFmt),
    ];
    final valPainters = [for (final l in valLabels) _painter(l, valStyle)];
    final valLabelW = showVal
        ? valPainters.map((p) => p.width).fold<double>(0, math.max)
        : 0.0;
    final valLabelH = valPainters.isEmpty ? 0.0 : valPainters.first.height;
    final catPainters = [
      for (final c in categories) _painter(c, catStyle),
    ];
    final slotEstimate =
        (horizontal ? area.height : area.width) * 0.85 / math.max(nCats, 1);
    final rotateCats = !horizontal &&
        !isScatter &&
        catPainters.any((p) => p.width > slotEstimate * 0.98);
    final catLabelH = showCat
        ? (rotateCats
            ? catPainters
                .map((p) => (p.width + p.height) * math.sqrt1_2)
                .fold<double>(0, math.max)
            : catPainters.map((p) => p.height).fold<double>(0, math.max))
        : 0.0;
    final catLabelW = showCat
        ? catPainters.map((p) => p.width).fold<double>(0, math.max)
        : 0.0;
    final gap = _pxPerPt * 4;

    // Títulos dos eixos.
    var plotRect = area;
    void axisTitle(ChartAxis? ax, {required bool vertical}) {
      if (ax == null || ax.title == null || ax.deleted) return;
      final tp = _painter(ax.title!, ax.titleStyle ?? spec.textStyle);
      if (vertical) {
        canvas.save();
        canvas.translate(plotRect.left + tp.height / 2, plotRect.center.dy);
        canvas.rotate(-math.pi / 2);
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
        canvas.restore();
        plotRect = Rect.fromLTRB(plotRect.left + tp.height + gap, plotRect.top,
            plotRect.right, plotRect.bottom);
      } else {
        tp.paint(
            canvas,
            Offset(plotRect.center.dx - tp.width / 2,
                plotRect.bottom - tp.height));
        plotRect = Rect.fromLTRB(plotRect.left, plotRect.top, plotRect.right,
            plotRect.bottom - tp.height - gap);
      }
      tp.dispose();
    }

    axisTitle(horizontal ? catAxis : valAxis, vertical: true);
    axisTitle(horizontal ? valAxis : catAxis, vertical: false);

    if (horizontal) {
      plotRect = Rect.fromLTRB(
        plotRect.left + (showCat ? catLabelW + gap : 0),
        plotRect.top + valLabelH / 2,
        plotRect.right - valLabelW / 2,
        plotRect.bottom - (showVal ? valLabelH + gap : 0),
      );
    } else {
      plotRect = Rect.fromLTRB(
        plotRect.left + (showVal ? valLabelW + gap : 0),
        plotRect.top + valLabelH / 2,
        plotRect.right,
        plotRect.bottom - (showCat ? catLabelH + gap : 0),
      );
    }
    if (plotRect.width <= 4 || plotRect.height <= 4) return;
    if (spec.plotFill != null) {
      DrawingPaint.fillPath(
          canvas, Path()..addRect(plotRect), plotRect, spec.plotFill);
    }

    double valuePos(double v) {
      final f = (v - scale.min) / (scale.max - scale.min);
      return horizontal
          ? plotRect.left + plotRect.width * f
          : plotRect.bottom - plotRect.height * f;
    }

    final reversedCats = catAxis?.reversed ?? false;
    final catCount = nCats;
    double catCenter(int i) {
      final idx = reversedCats ? catCount - 1 - i : i;
      if (horizontal) {
        final slot = plotRect.height / catCount;
        return plotRect.bottom - slot * (idx + 0.5);
      }
      final slot = plotRect.width / catCount;
      return plotRect.left + slot * (idx + 0.5);
    }

    double xPos(double x) =>
        plotRect.left +
        plotRect.width * (x - xScale!.min) / (xScale.max - xScale.min);

    // Linhas de grade e rótulos de valor.
    var k = 0;
    for (var t = scale.min;
        t <= scale.max + scale.unit * 1e-6;
        t += scale.unit) {
      final p = valuePos(t);
      final grid = valAxis?.majorGridline ??
          (valAxis == null
              ? const ShapeLine(color: Color(0xFFD9D9D9), widthPt: 0.75)
              : null);
      if (grid != null) {
        final path = horizontal
            ? (Path()
              ..moveTo(p, plotRect.top)
              ..lineTo(p, plotRect.bottom))
            : (Path()
              ..moveTo(plotRect.left, p)
              ..lineTo(plotRect.right, p));
        DrawingPaint.strokePath(canvas, path, grid, pxPerPt: _pxPerPt);
      }
      if (showVal && k < valPainters.length) {
        final tp = valPainters[k];
        if (horizontal) {
          tp.paint(canvas, Offset(p - tp.width / 2, plotRect.bottom + gap));
        } else {
          tp.paint(canvas,
              Offset(plotRect.left - gap - tp.width, p - tp.height / 2));
        }
      }
      k++;
    }

    // Grade vertical/rótulos da dispersão.
    if (isScatter && xScale != null) {
      for (var t = xScale.min;
          t <= xScale.max + xScale.unit * 1e-6;
          t += xScale.unit) {
        final x = xPos(t);
        if (catAxis?.majorGridline != null) {
          DrawingPaint.strokePath(
            canvas,
            Path()
              ..moveTo(x, plotRect.top)
              ..lineTo(x, plotRect.bottom),
            catAxis!.majorGridline!,
            pxPerPt: _pxPerPt,
          );
        }
        if (showCat) {
          final tp = _painter(formatNumber(t, catAxis?.numFmt), catStyle);
          tp.paint(canvas, Offset(x - tp.width / 2, plotRect.bottom + gap));
          tp.dispose();
        }
      }
    }

    // Eixo de categorias (linha base).
    final baseline = valuePos(
      scale.min <= 0 && scale.max >= 0 ? 0 : scale.min,
    );
    final axisLine = catAxis?.line ??
        const ShapeLine(color: Color(0xFFD9D9D9), widthPt: 0.75);
    if (catAxis == null || !catAxis.deleted) {
      final path = horizontal
          ? (Path()
            ..moveTo(baseline, plotRect.top)
            ..lineTo(baseline, plotRect.bottom))
          : (Path()
            ..moveTo(plotRect.left, baseline)
            ..lineTo(plotRect.right, baseline));
      DrawingPaint.strokePath(canvas, path, axisLine, pxPerPt: _pxPerPt);
    }
    if (valAxis?.line != null && showVal) {
      final path = horizontal
          ? (Path()
            ..moveTo(plotRect.left, plotRect.bottom)
            ..lineTo(plotRect.right, plotRect.bottom))
          : (Path()
            ..moveTo(plotRect.left, plotRect.top)
            ..lineTo(plotRect.left, plotRect.bottom));
      DrawingPaint.strokePath(canvas, path, valAxis!.line!, pxPerPt: _pxPerPt);
    }

    // Rótulos de categoria.
    if (showCat && !isScatter) {
      final slot = (horizontal ? plotRect.height : plotRect.width) / catCount;
      for (var i = 0; i < catCount && i < catPainters.length; i++) {
        var tp = catPainters[i];
        final c = catCenter(i);
        if (horizontal) {
          tp.paint(canvas,
              Offset(plotRect.left - gap - tp.width, c - tp.height / 2));
        } else if (rotateCats) {
          canvas.save();
          canvas.translate(c, plotRect.bottom + gap);
          canvas.rotate(-math.pi / 4);
          tp.paint(canvas, Offset(-tp.width, -tp.height / 2));
          canvas.restore();
        } else {
          if (tp.width > slot) {
            tp.dispose();
            tp = _painter(categories[i], catStyle,
                maxWidth: slot, align: TextAlign.center);
            catPainters[i] = tp;
          }
          tp.paint(canvas, Offset(c - tp.width / 2, plotRect.bottom + gap));
        }
      }
    }

    // Séries.
    for (final plot in plots) {
      switch (plot.type) {
        case 'bar':
          _paintBars(canvas, plot, plotRect, horizontal, valuePos, catCenter,
              catCount, baseline);
        case 'line':
        case 'area':
          _paintLines(canvas, plot, plotRect, horizontal, valuePos, catCenter,
              baseline);
        case 'scatter':
        case 'bubble':
          if (xScale != null) _paintScatter(canvas, plot, valuePos, xPos);
      }
    }

    for (final p in [...valPainters, ...catPainters]) {
      p.dispose();
    }
  }

  void _paintBars(
    Canvas canvas,
    ChartPlot plot,
    Rect rect,
    bool horizontal,
    double Function(double) valuePos,
    double Function(int) catCenter,
    int nCats,
    double baseline,
  ) {
    final stacked =
        plot.grouping == 'stacked' || plot.grouping == 'percentStacked';
    final percent = plot.grouping == 'percentStacked';
    final n = stacked ? 1 : plot.series.length;
    final slot = (horizontal ? rect.height : rect.width) / nCats;
    final overlap = (stacked ? 100 : plot.overlap) / 100.0;
    final barW = slot / (n - (n - 1) * overlap + plot.gapWidth / 100.0);
    final groupW = barW * (n - (n - 1) * overlap);
    final labels = plot.labels;
    for (var i = 0; i < nCats; i++) {
      final center = catCenter(i);
      var pos = 0.0, neg = 0.0;
      var total = 0.0;
      if (percent) {
        for (final s in plot.series) {
          total += i < s.values.length ? (s.values[i] ?? 0).abs() : 0;
        }
      }
      for (var si = 0; si < plot.series.length; si++) {
        final s = plot.series[si];
        if (i >= s.values.length || s.values[i] == null) continue;
        var v = s.values[i]!;
        if (percent) v = total == 0 ? 0 : v / total;
        double from, to;
        if (stacked) {
          if (v >= 0) {
            from = pos;
            pos += v;
            to = pos;
          } else {
            from = neg;
            neg += v;
            to = neg;
          }
        } else {
          from = 0;
          to = v;
        }
        final a = valuePos(from), b = valuePos(to);
        final offset = stacked ? 0.0 : si * barW * (1 - overlap);
        // Barras horizontais: a primeira série fica embaixo.
        final start = horizontal
            ? center + groupW / 2 - offset - barW
            : center - groupW / 2 + offset;
        final r = horizontal
            ? Rect.fromLTRB(math.min(a, b), start, math.max(a, b), start + barW)
            : Rect.fromLTRB(
                start, math.min(a, b), start + barW, math.max(a, b));
        final fill = s.pointFills[i] ?? s.fill;
        final path = Path()..addRect(r);
        DrawingPaint.fillPath(canvas, path, r, fill);
        final line = s.pointLines[i] ?? s.line;
        if (line != null) {
          DrawingPaint.strokePath(canvas, path, line, pxPerPt: _pxPerPt);
        }
        final lbl = s.labels ?? labels;
        if (lbl != null && lbl.showVal) {
          final tp = _painter(
            formatNumber(s.values[i]!, lbl.numFmt ?? s.numFmt),
            lbl.textStyle ?? spec.textStyle,
          );
          final inside = stacked || lbl.pos == 'ctr' || lbl.pos == 'inEnd';
          final o = horizontal
              ? Offset(
                  inside ? r.center.dx - tp.width / 2 : r.right + 3,
                  r.center.dy - tp.height / 2,
                )
              : Offset(
                  r.center.dx - tp.width / 2,
                  inside ? r.center.dy - tp.height / 2 : r.top - tp.height - 2,
                );
          tp.paint(canvas, o);
          tp.dispose();
        }
      }
    }
  }

  void _paintLines(
    Canvas canvas,
    ChartPlot plot,
    Rect rect,
    bool horizontal,
    double Function(double) valuePos,
    double Function(int) catCenter,
    double baseline,
  ) {
    final stacked =
        plot.grouping == 'stacked' || plot.grouping == 'percentStacked';
    final percent = plot.grouping == 'percentStacked';
    final n = plot.series.fold<int>(0, (m, s) => math.max(m, s.values.length));
    final acc = List<double>.filled(n, 0);
    final totals = List<double>.filled(n, 0);
    if (percent) {
      for (final s in plot.series) {
        for (var i = 0; i < s.values.length; i++) {
          totals[i] += (s.values[i] ?? 0).abs();
        }
      }
    }
    final isArea = plot.type == 'area';
    final previous = List<double>.filled(n, 0);
    for (final s in plot.series) {
      final points = <Offset?>[];
      final lower = <Offset>[];
      for (var i = 0; i < s.values.length; i++) {
        final raw = s.values[i];
        if (raw == null) {
          points.add(null);
          continue;
        }
        var v = percent ? (totals[i] == 0 ? 0.0 : raw / totals[i]) : raw;
        if (stacked) {
          previous[i] = acc[i];
          acc[i] += v;
          v = acc[i];
        }
        final c = catCenter(i);
        final p = valuePos(v);
        points.add(Offset(c, p));
        lower.add(Offset(c, stacked ? valuePos(previous[i]) : baseline));
      }
      final valid = points.whereType<Offset>().toList();
      if (valid.isEmpty) continue;
      if (isArea) {
        final path = Path()..moveTo(valid.first.dx, valid.first.dy);
        for (final p in valid.skip(1)) {
          path.lineTo(p.dx, p.dy);
        }
        for (final p in lower.reversed) {
          path.lineTo(p.dx, p.dy);
        }
        path.close();
        DrawingPaint.fillPath(canvas, path, rect, s.fill);
        if (s.line != null) {
          DrawingPaint.strokePath(canvas, path, s.line!, pxPerPt: _pxPerPt);
        }
        continue;
      }
      final path = s.smooth ? _smoothPath(valid) : _polyline(valid);
      if (s.line != null) {
        DrawingPaint.strokePath(canvas, path, s.line!, pxPerPt: _pxPerPt);
      }
      final m = s.marker;
      if (m != null && m.symbol != 'none') {
        for (final p in valid) {
          _marker(canvas, p, m, s.line?.color);
        }
      }
      final lbl = s.labels ?? plot.labels;
      if (lbl != null && lbl.showVal) {
        for (var i = 0; i < points.length; i++) {
          final p = points[i];
          if (p == null) continue;
          final tp = _painter(
            formatNumber(s.values[i]!, lbl.numFmt ?? s.numFmt),
            lbl.textStyle ?? spec.textStyle,
          );
          tp.paint(canvas, Offset(p.dx + 4, p.dy - tp.height - 2));
          tp.dispose();
        }
      }
    }
  }

  void _paintScatter(
    Canvas canvas,
    ChartPlot plot,
    double Function(double) valuePos,
    double Function(double) xPos,
  ) {
    for (final s in plot.series) {
      final pts = <Offset>[];
      for (var i = 0; i < s.values.length; i++) {
        final y = s.values[i];
        if (y == null) continue;
        final x = (s.xValues != null && i < s.xValues!.length)
            ? (s.xValues![i] ?? (i + 1).toDouble())
            : (i + 1).toDouble();
        pts.add(Offset(xPos(x), valuePos(y)));
      }
      if (pts.isEmpty) continue;
      final style = plot.scatterStyle ?? 'marker';
      final drawLine = s.line != null &&
          (style.contains('line') ||
              style.contains('Line') ||
              style == 'smoothMarker' ||
              style == 'smooth');
      if (drawLine) {
        final path = style.startsWith('smooth') || s.smooth
            ? _smoothPath(pts)
            : _polyline(pts);
        DrawingPaint.strokePath(canvas, path, s.line!, pxPerPt: _pxPerPt);
      }
      if (plot.type == 'bubble') {
        final sizes = s.bubbleSizes ?? const <double?>[];
        final maxS = sizes.whereType<double>().fold<double>(0, math.max);
        for (var i = 0; i < pts.length; i++) {
          final sz = i < sizes.length ? (sizes[i] ?? 0) : 0.0;
          final r = maxS <= 0 ? 6.0 : 4 + 26 * math.sqrt(sz / maxS);
          final path = Path()
            ..addOval(Rect.fromCircle(center: pts[i], radius: r));
          DrawingPaint.fillPath(canvas, path, path.getBounds(), s.fill);
        }
        continue;
      }
      final m = s.marker ?? ChartMarker(fill: s.fill, line: s.line);
      if (m.symbol != 'none') {
        for (final p in pts) {
          _marker(canvas, p, m, s.line?.color);
        }
      }
    }
  }

  Path _polyline(List<Offset> pts) {
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    return path;
  }

  Path _smoothPath(List<Offset> pts) {
    if (pts.length < 3) return _polyline(pts);
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 0; i < pts.length - 1; i++) {
      final p0 = i == 0 ? pts[i] : pts[i - 1];
      final p1 = pts[i];
      final p2 = pts[i + 1];
      final p3 = i + 2 < pts.length ? pts[i + 2] : p2;
      final c1 = p1 + (p2 - p0) / 6;
      final c2 = p2 - (p3 - p1) / 6;
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    return path;
  }

  void _marker(Canvas canvas, Offset c, ChartMarker m, Color? fallback) {
    final r = math.max(pres.ptToPx(m.size) / 2, 2.0);
    final rect = Rect.fromCircle(center: c, radius: r);
    final symbol = m.symbol == 'auto' ? 'circle' : m.symbol;
    final path = switch (symbol) {
      'square' => Path()..addRect(rect),
      'diamond' => Path()
        ..moveTo(c.dx, rect.top)
        ..lineTo(rect.right, c.dy)
        ..lineTo(c.dx, rect.bottom)
        ..lineTo(rect.left, c.dy)
        ..close(),
      'triangle' => Path()
        ..moveTo(c.dx, rect.top)
        ..lineTo(rect.right, rect.bottom)
        ..lineTo(rect.left, rect.bottom)
        ..close(),
      'x' || 'star' || 'plus' || 'dash' => () {
          final p = Path();
          if (symbol != 'dash') {
            if (symbol != 'plus') {
              p
                ..moveTo(rect.left, rect.top)
                ..lineTo(rect.right, rect.bottom)
                ..moveTo(rect.right, rect.top)
                ..lineTo(rect.left, rect.bottom);
            }
            if (symbol != 'x') {
              p
                ..moveTo(c.dx, rect.top)
                ..lineTo(c.dx, rect.bottom);
            }
          }
          p
            ..moveTo(rect.left, c.dy)
            ..lineTo(rect.right, c.dy);
          return p;
        }(),
      _ => Path()..addOval(rect),
    };
    final filled = !const {'x', 'star', 'plus', 'dash'}.contains(symbol);
    if (filled) {
      DrawingPaint.fillPath(
        canvas,
        path,
        rect,
        m.fill ?? SolidFill(fallback ?? Colors.blue),
      );
    }
    final line =
        m.line ?? ShapeLine(color: fallback ?? Colors.blue, widthPt: 0.75);
    DrawingPaint.strokePath(canvas, path, line, pxPerPt: _pxPerPt);
  }

  // ── Escala e números ──────────────────────────────────────────────────────

  _Scale _niceScale(
    double min,
    double max, {
    bool fixedMin = false,
    bool fixedMax = false,
    double? unit,
    int maxIntervals = 8,
  }) {
    if (max <= min) max = min + 1;
    final range = max - min;
    var u = unit;
    if (u == null || u <= 0) {
      // Menor unidade 1/2/5x10^n que gera no máximo [maxIntervals]
      // divisões (como o Excel, depende do espaço disponível).
      final target = range * 1.05 / math.max(maxIntervals, 1);
      var pow10 =
          math.pow(10, (math.log(target) / math.ln10).floor()).toDouble();
      u = pow10 * 10;
      var found = false;
      for (var k = 0; k < 4 && !found; k++) {
        for (final m in const [1.0, 2.0, 5.0]) {
          final cand = m * pow10;
          final lo = (min / cand).floor() * cand;
          final hi = ((max + range * 0.05) / cand).ceil() * cand;
          if ((hi - lo) / cand <= maxIntervals + 1e-9) {
            u = cand;
            found = true;
            break;
          }
        }
        pow10 *= 10;
      }
    }
    final double u0 = u ?? 1.0;
    u = u0;
    // Regra do Excel: 5% de folga além dos dados antes de arredondar.
    final headroom = range * 0.05;
    final lo = fixedMin
        ? min
        : (min < 0
            ? ((min - headroom) / u).floor() * u
            : (min / u).floor() * u);
    final hi = fixedMax
        ? max
        : (max > 0 ? ((max + headroom) / u).ceil() * u : (max / u).ceil() * u);
    return _Scale(lo, hi <= lo ? lo + u : hi, u);
  }

  static String formatNumber(double v, String? fmt) =>
      formatExcelNumber(v, fmt);

  @override
  bool shouldRepaint(ChartPainter oldDelegate) =>
      oldDelegate.spec != spec || oldDelegate.pres != pres;
}

class _Scale {
  final double min;
  final double max;
  final double unit;
  const _Scale(this.min, this.max, this.unit);
}
