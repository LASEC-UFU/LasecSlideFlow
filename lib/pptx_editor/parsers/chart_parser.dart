import 'package:flutter/material.dart';
import 'package:xml/xml.dart';

import '../models/pptx_models.dart';
import '../render/number_format.dart';
import 'ooxml_helpers.dart';

/// Interpreta uma parte de gráfico DrawingML (c:chartSpace) no modelo
/// [ChartSpec], usando os valores em cache gravados pelo PowerPoint.
class ChartParser {
  final ColorResolver colorResolver;
  final OOXMLTheme theme;

  const ChartParser({required this.colorResolver, required this.theme});

  ColorResolver get cr => colorResolver;

  ChartSpec parse(XmlElement chartSpace) {
    final chart = chartSpace.child('chart');
    if (chart == null) return const ChartSpec();
    final baseText = _textStyle(chartSpace.child('txPr')) ??
        RunProperties(
          fontSizePt: 10,
          color: const Color(0xFF595959),
          fontFamily: '+mn-lt',
        );

    final plotArea = chart.child('plotArea');
    final plots = <ChartPlot>[];
    final axes = <ChartAxis>[];
    var seriesCounter = 0;
    if (plotArea != null) {
      for (final el in plotArea.elementChildren) {
        final name = el.localName;
        if (name.endsWith('Chart')) {
          final plot = _parsePlot(el, seriesCounter, baseText);
          if (plot != null) {
            plots.add(plot);
            seriesCounter += plot.series.length;
          }
        } else if (name == 'catAx' ||
            name == 'valAx' ||
            name == 'dateAx' ||
            name == 'serAx') {
          axes.add(_parseAxis(el, baseText));
        }
      }
    }

    // Título: texto explícito; título automático = nome da série única.
    String? title;
    RunProperties? titleStyle;
    final titleEl = chart.child('title');
    final autoDeleted =
        attrBool(chart.child('autoTitleDeleted'), 'val') ?? false;
    if (titleEl != null) {
      title = _richText(titleEl.child('tx'));
      titleStyle = _richStyle(titleEl.child('tx')) ??
          _textStyle(titleEl.child('txPr'), base: baseText);
      if (title == null) {
        final allSeries = plots.expand((p) => p.series).toList();
        title = allSeries.length == 1 && allSeries.first.name.isNotEmpty
            ? allSeries.first.name
            : 'Título do Gráfico';
      }
      titleStyle ??= _merge(baseText, const RunProperties(fontSizePt: 18.6));
    } else if (!autoDeleted) {
      // Sem c:title e sem exclusão: o PowerPoint mostra o nome da série
      // única como título automático.
      final allSeries = plots.expand((p) => p.series).toList();
      if (allSeries.length == 1 && allSeries.first.name.isNotEmpty) {
        title = allSeries.first.name;
        titleStyle = _merge(baseText, const RunProperties(fontSizePt: 18.6));
      }
    }

    ChartLegend? legend;
    final legendEl = chart.child('legend');
    if (legendEl != null) {
      legend = ChartLegend(
        pos: legendEl.child('legendPos')?.attr('val') ?? 'r',
        overlay: attrBool(legendEl.child('overlay'), 'val') ?? false,
        textStyle: _textStyle(legendEl.child('txPr'), base: baseText),
      );
    }

    final chartSpPr = chartSpace.child('spPr');
    final plotSpPr = plotArea?.child('spPr');
    return ChartSpec(
      title: title,
      titleStyle: titleStyle,
      plots: plots,
      legend: legend,
      axes: axes,
      // Sem c:spPr a área do gráfico é transparente e sem borda.
      chartFill: parseFill(chartSpPr, cr),
      chartLine: parseLine(chartSpPr?.child('ln'), cr),
      plotFill: parseFill(plotSpPr, cr),
      textStyle: baseText,
      roundedCorners:
          attrBool(chartSpace.child('roundedCorners'), 'val') ?? false,
    );
  }

  ChartPlot? _parsePlot(
    XmlElement el,
    int seriesOffset,
    RunProperties baseText,
  ) {
    final type = el.localName.replaceAll('Chart', '');
    String v(String tag, String fallback) =>
        el.child(tag)?.attr('val') ?? fallback;
    final varyColors = attrBool(el.child('varyColors'), 'val') ?? false;
    final labels = _parseLabels(el.child('dLbls'), baseText);
    final series = <ChartSeries>[];
    var i = 0;
    for (final ser in el.children_('ser')) {
      series.add(
        _parseSeries(
          ser,
          seriesOffset + i,
          type,
          baseText,
          varyColors &&
              const {'pie', 'pie3D', 'doughnut', 'ofPie'}.contains(type),
        ),
      );
      i++;
    }
    final normalized = switch (type) {
      'bar3D' => 'bar',
      'line3D' => 'line',
      'area3D' => 'area',
      'pie3D' || 'ofPie' => 'pie',
      'surface' || 'surface3D' => 'area',
      'stock' => 'line',
      _ => type,
    };
    return ChartPlot(
      type: normalized,
      barDir: v('barDir', 'col'),
      grouping: v(
        'grouping',
        normalized == 'bar' ? 'clustered' : 'standard',
      ),
      gapWidth: double.tryParse(v('gapWidth', '150')) ?? 150,
      overlap: double.tryParse(v('overlap', '0')) ?? 0,
      holeSize: double.tryParse(v('holeSize', '50')) ?? 50,
      firstSliceAngle: double.tryParse(v('firstSliceAng', '0')) ?? 0,
      varyColors: varyColors,
      scatterStyle: el.child('scatterStyle')?.attr('val'),
      radarStyle: el.child('radarStyle')?.attr('val'),
      series: series,
      labels: labels,
      axisIds: el.children_('axId').map((a) => a.attr('val') ?? '').toList(),
    );
  }

  Color _autoColor(int index) {
    const accents = [
      'accent1',
      'accent2',
      'accent3',
      'accent4',
      'accent5',
      'accent6',
    ];
    final base = cr.schemeColor(accents[index % 6]);
    final cycle = index ~/ 6;
    if (cycle == 0) return base;
    // Ciclos seguintes: tons mais escuros/claros, como o PowerPoint.
    final hsl = HSLColor.fromColor(base);
    final factor = cycle.isOdd ? 0.6 : 1.4;
    return hsl
        .withLightness((hsl.lightness * factor).clamp(0.0, 1.0))
        .toColor();
  }

  ChartSeries _parseSeries(
    XmlElement ser,
    int index,
    String type,
    RunProperties baseText,
    bool varyByPoint,
  ) {
    final idx = int.tryParse(ser.child('idx')?.attr('val') ?? '') ?? index;
    final name = _seriesName(ser.child('tx'));
    final cats = _strValues(ser.child('cat') ?? ser.child('xVal'));
    final vals = _numValues(ser.child('val') ?? ser.child('yVal'));
    final xVals =
        ser.child('xVal') != null ? _numValues(ser.child('xVal')) : null;
    final bubble = ser.child('bubbleSize') != null
        ? _numValues(ser.child('bubbleSize'))
        : null;
    final spPr = ser.child('spPr');
    var fill = parseFill(spPr, cr);
    var line = parseLine(spPr?.child('ln'), cr);
    final auto = _autoColor(idx);
    final isLine = type == 'line' ||
        type == 'line3D' ||
        type == 'radar' ||
        type == 'scatter' ||
        type == 'stock';
    if (isLine) {
      if (spPr?.child('ln') == null) {
        line = ShapeLine(color: auto, widthPt: 2.25, cap: 'rnd');
      }
    } else {
      fill ??= SolidFill(auto);
    }

    ChartMarker? marker;
    final markerEl = ser.child('marker');
    if (markerEl != null || isLine) {
      final symbol = markerEl?.child('symbol')?.attr('val') ??
          (type == 'line' ? 'none' : (type == 'scatter' ? 'auto' : 'none'));
      final mSpPr = markerEl?.child('spPr');
      marker = ChartMarker(
        symbol: symbol,
        size: double.tryParse(markerEl?.child('size')?.attr('val') ?? '') ?? 5,
        fill: parseFill(mSpPr, cr) ?? SolidFill(line?.color ?? auto),
        line: parseLine(mSpPr?.child('ln'), cr) ??
            ShapeLine(color: line?.color ?? auto, widthPt: 0.75),
      );
    }

    final pointFills = <int, ShapeFill>{};
    final pointLines = <int, ShapeLine>{};
    if (varyByPoint) {
      for (var p = 0; p < vals.length; p++) {
        pointFills[p] = SolidFill(_autoColor(p));
      }
    }
    for (final dPt in ser.children_('dPt')) {
      final p = int.tryParse(dPt.child('idx')?.attr('val') ?? '');
      if (p == null) continue;
      final f = parseFill(dPt.child('spPr'), cr);
      if (f != null) pointFills[p] = f;
      final l = parseLine(dPt.child('spPr')?.child('ln'), cr);
      if (l != null) pointLines[p] = l;
    }

    return ChartSeries(
      name: name,
      categories: cats,
      values: vals,
      xValues: xVals,
      bubbleSizes: bubble,
      fill: fill,
      line: line,
      marker: marker,
      pointFills: pointFills,
      pointLines: pointLines,
      smooth: attrBool(ser.child('smooth'), 'val') ?? false,
      explosion:
          double.tryParse(ser.child('explosion')?.attr('val') ?? '0') ?? 0,
      labels: _parseLabels(ser.child('dLbls'), baseText),
      numFmt: _formatCode(ser.child('val') ?? ser.child('yVal')),
    );
  }

  String _seriesName(XmlElement? tx) {
    if (tx == null) return '';
    final v = tx.child('v')?.innerText;
    if (v != null) return v;
    final cache = tx.deep('strCache');
    final pt = cache?.child('pt')?.child('v')?.innerText;
    return pt ?? '';
  }

  List<String> _strValues(XmlElement? el) {
    if (el == null) return const [];
    final strCache = el.deep('strCache');
    if (strCache != null) return _cacheStrings(strCache);
    final numCache = el.deep('numCache');
    if (numCache != null) {
      final fmt = numCache.child('formatCode')?.innerText;
      final raw = _cacheStrings(numCache);
      return [
        for (final s in raw)
          double.tryParse(s) == null
              ? s
              : formatExcelNumber(double.parse(s), fmt),
      ];
    }
    final multi = el.deep('multiLvlStrCache');
    if (multi != null) {
      final lvl = multi.children_('lvl').firstOrNull;
      if (lvl != null) return _cacheStrings(lvl);
    }
    final lit = el.deep('strLit') ?? el.deep('numLit');
    if (lit != null) return _cacheStrings(lit);
    return const [];
  }

  List<String> _cacheStrings(XmlElement cache) {
    final count = int.tryParse(cache.child('ptCount')?.attr('val') ?? '') ?? 0;
    final pts = cache.children_('pt').toList();
    final n = count > 0 ? count : pts.length;
    final out = List<String>.filled(n, '');
    for (final pt in pts) {
      final i = int.tryParse(pt.attr('idx') ?? '') ?? -1;
      if (i >= 0 && i < n) out[i] = pt.child('v')?.innerText ?? '';
    }
    return out;
  }

  List<double?> _numValues(XmlElement? el) {
    if (el == null) return const [];
    final cache = el.deep('numCache') ?? el.deep('numLit');
    if (cache == null) {
      final strs = _strValues(el);
      return strs.map((s) => double.tryParse(s)).toList();
    }
    final count = int.tryParse(cache.child('ptCount')?.attr('val') ?? '') ?? 0;
    final pts = cache.children_('pt').toList();
    final n = count > 0 ? count : pts.length;
    final out = List<double?>.filled(n, null);
    for (final pt in pts) {
      final i = int.tryParse(pt.attr('idx') ?? '') ?? -1;
      if (i >= 0 && i < n) {
        out[i] = double.tryParse(pt.child('v')?.innerText ?? '');
      }
    }
    return out;
  }

  String? _formatCode(XmlElement? el) =>
      el?.deep('numCache')?.child('formatCode')?.innerText;

  ChartDataLabels? _parseLabels(XmlElement? dLbls, RunProperties baseText) {
    if (dLbls == null) return null;
    if (attrBool(dLbls.child('delete'), 'val') ?? false) {
      return const ChartDataLabels();
    }
    bool show(String tag) => attrBool(dLbls.child(tag), 'val') ?? false;
    final numFmt = dLbls.child('numFmt');
    return ChartDataLabels(
      showVal: show('showVal'),
      showPercent: show('showPercent'),
      showCatName: show('showCatName'),
      showSerName: show('showSerName'),
      pos: dLbls.child('dLblPos')?.attr('val'),
      numFmt: attrBool(numFmt, 'sourceLinked') == true
          ? null
          : numFmt?.attr('formatCode'),
      textStyle: _textStyle(dLbls.child('txPr'), base: baseText),
      separator: dLbls.child('separator')?.innerText ?? ', ',
    );
  }

  ChartAxis _parseAxis(XmlElement ax, RunProperties baseText) {
    final scaling = ax.child('scaling');
    final numFmt = ax.child('numFmt');
    final gridEl = ax.child('majorGridlines');
    final minorEl = ax.child('minorGridlines');
    final titleEl = ax.child('title');
    String? title;
    if (titleEl != null) {
      title = _richText(titleEl.child('tx')) ?? 'Título do Eixo';
    }
    final kind = switch (ax.localName) {
      'valAx' => 'val',
      'dateAx' => 'date',
      'serAx' => 'ser',
      _ => 'cat',
    };
    return ChartAxis(
      id: ax.child('axId')?.attr('val') ?? '',
      kind: kind,
      pos: ax.child('axPos')?.attr('val') ?? 'b',
      deleted: attrBool(ax.child('delete'), 'val') ?? false,
      reversed: scaling?.child('orientation')?.attr('val') == 'maxMin',
      min: attrDouble(scaling?.child('min'), 'val'),
      max: attrDouble(scaling?.child('max'), 'val'),
      majorUnit: attrDouble(ax.child('majorUnit'), 'val'),
      numFmt: numFmt?.attr('formatCode'),
      majorGridline: _lineOr(
        gridEl,
        const ShapeLine(color: Color(0xFFD9D9D9), widthPt: 0.75),
      ),
      minorGridline: _lineOr(
        minorEl,
        const ShapeLine(color: Color(0xFFF2F2F2), widthPt: 0.75),
      ),
      line: ax.child('spPr') == null
          ? (kind == 'cat'
              ? const ShapeLine(color: Color(0xFFD9D9D9), widthPt: 0.75)
              : null)
          : parseLine(ax.child('spPr')!.child('ln'), cr),
      textStyle: _textStyle(ax.child('txPr'), base: baseText),
      tickLabelPos: ax.child('tickLblPos')?.attr('val') ?? 'nextTo',
      title: title,
      titleStyle: titleEl == null
          ? null
          : (_richStyle(titleEl.child('tx')) ??
              _textStyle(titleEl.child('txPr'), base: baseText)),
      crossAxisId: ax.child('crossAx')?.attr('val'),
      crosses: ax.child('crosses')?.attr('val') ?? 'autoZero',
      crossesAt: attrDouble(ax.child('crossesAt'), 'val'),
      majorTickMark: ax.child('majorTickMark')?.attr('val') ?? 'out',
    );
  }

  /// Linha de um elemento com spPr: explícita (inclusive "sem linha") ou
  /// o padrão quando não há a:ln.
  ShapeLine? _lineOr(XmlElement? el, ShapeLine fallback) {
    if (el == null) return null;
    final ln = el.child('spPr')?.child('ln');
    if (ln == null) return fallback;
    return parseLine(ln, cr);
  }

  String? _richText(XmlElement? tx) {
    final rich = tx?.child('rich');
    if (rich == null) {
      final ref = tx?.deep('strCache')?.child('pt')?.child('v')?.innerText;
      return ref;
    }
    final lines = <String>[];
    for (final p in rich.children_('p')) {
      lines.add(
        p.elementChildren
            .where((e) => e.localName == 'r' || e.localName == 'fld')
            .map((r) => r.child('t')?.innerText ?? '')
            .join(),
      );
    }
    final text = lines.join('\n');
    return text.trim().isEmpty ? null : text;
  }

  RunProperties? _richStyle(XmlElement? tx) {
    final rich = tx?.child('rich');
    if (rich == null) return null;
    final p = rich.child('p');
    final defRPr = p?.child('pPr')?.child('defRPr');
    final rPr = p?.child('r')?.child('rPr');
    var style = _rPr(defRPr, null);
    style = _rPr(rPr, style);
    return style;
  }

  RunProperties? _textStyle(XmlElement? txPr, {RunProperties? base}) {
    if (txPr == null) return base;
    final defRPr = txPr.child('p')?.child('pPr')?.child('defRPr');
    return _rPr(defRPr, base) ?? base;
  }

  RunProperties? _rPr(XmlElement? rPr, RunProperties? base) {
    if (rPr == null) return base;
    final sz = rPr.attr('sz');
    final latin = rPr.child('latin')?.attr('typeface');
    final color = cr.resolveColorElement(rPr.child('solidFill'));
    return _merge(
      base ?? const RunProperties(),
      RunProperties(
        fontSizePt: sz == null ? null : (int.tryParse(sz) ?? 1000) / 100.0,
        bold: attrBool(rPr, 'b') ?? (base?.bold ?? false),
        italic: attrBool(rPr, 'i') ?? (base?.italic ?? false),
        color: color,
        fontFamily: latin,
      ),
    );
  }

  RunProperties _merge(RunProperties base, RunProperties over) => RunProperties(
        fontSizePt: over.fontSizePt ?? base.fontSizePt,
        bold: over.bold,
        italic: over.italic,
        color: over.color ?? base.color,
        fontFamily: over.fontFamily ?? base.fontFamily,
      );
}
