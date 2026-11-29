import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../models/pptx_models.dart';
import '../platform/font_registry.dart';
import 'shape_paint.dart';

/// Monta o texto de formas/células com as regras de layout do PowerPoint.
class PptxTextLayout {
  final PresentationData pres;
  const PptxTextLayout(this.pres);

  // ── Corpo de texto ────────────────────────────────────────────────────────

  /// [width]/[height] são as dimensões da área de texto (já sem margens).
  Widget body(
    List<TextParagraph> paragraphs,
    TextBodyProperties props, {
    required double width,
    required double height,
    bool clip = false,
    ShadowEffect? textShadow,
  }) {
    if (paragraphs.isEmpty) return const SizedBox.shrink();
    final vertical = const {
      'vert',
      'eaVert',
      'wordArtVert',
      'mongolianVert',
      'wordArtVertRtl',
    }.contains(props.vert);
    final vert270 = props.vert == 'vert270';
    final rotated = vertical || vert270;
    final w = rotated ? height : width;
    final h = rotated ? width : height;

    Widget content;
    if (props.columns > 1) {
      content = _columns(paragraphs, props, w, h, textShadow);
    } else {
      content = _anchored(
        _paragraphColumn(paragraphs, props, w, textShadow),
        props,
        w,
        h,
        _firstAlignment(paragraphs),
      );
    }
    if (rotated) {
      content = RotatedBox(quarterTurns: vert270 ? 3 : 1, child: content);
    }
    if (clip) content = ClipRect(child: content);
    return SizedBox(width: width, height: height, child: content);
  }

  /// Coluna de parágrafos sem ancoragem (altura natural) — usada em
  /// células de tabela.
  Widget column(
    List<TextParagraph> paragraphs,
    TextBodyProperties props,
    double width,
  ) =>
      _paragraphColumn(paragraphs, props, width, null);

  TextAlign _firstAlignment(List<TextParagraph> paragraphs) =>
      paragraphs.isEmpty ? TextAlign.left : paragraphs.first.props.alignment;

  Widget _anchored(
    Widget column,
    TextBodyProperties props,
    double w,
    double h,
    TextAlign align,
  ) {
    final y = switch (props.vertAlign) {
      VerticalAlignment.top => -1.0,
      VerticalAlignment.middle => 0.0,
      VerticalAlignment.bottom => 1.0,
    };
    var x = -1.0;
    if (!props.wordWrap || props.anchorCenter) {
      x = switch (align) {
        TextAlign.center => 0.0,
        TextAlign.right || TextAlign.end => 1.0,
        _ => props.anchorCenter ? 0.0 : -1.0,
      };
    }
    return SizedBox(
      width: math.max(w, 0),
      height: math.max(h, 0),
      child: OverflowBox(
        alignment: Alignment(x, y),
        minWidth: props.wordWrap && !props.anchorCenter ? math.max(w, 0) : 0,
        maxWidth: props.wordWrap ? math.max(w, 0) : double.infinity,
        minHeight: 0,
        maxHeight: double.infinity,
        child: props.wordWrap && !props.anchorCenter
            ? column
            : IntrinsicWidth(child: column),
      ),
    );
  }

  Widget _paragraphColumn(
    List<TextParagraph> paragraphs,
    TextBodyProperties props,
    double width,
    ShadowEffect? textShadow,
  ) {
    final counters = <int, int>{};
    final schemes = <int, String>{};
    final children = <Widget>[];
    for (var i = 0; i < paragraphs.length; i++) {
      final para = paragraphs[i];
      String? autoNumber;
      final bullet = para.props.bullet;
      final level = para.props.level;
      final hasText = para.runs.any((r) => r.text.trim().isNotEmpty);
      if (bullet != null && bullet.isAutoNum && hasText) {
        final scheme = bullet.autoNumScheme ?? 'arabicPeriod';
        if (schemes[level] != scheme) {
          counters[level] = bullet.startAt - 1;
          schemes[level] = scheme;
        }
        counters[level] = (counters[level] ?? bullet.startAt - 1) + 1;
        counters.removeWhere((k, _) => k > level);
        autoNumber = formatAutoNumber(counters[level]!, scheme);
      } else if (hasText) {
        counters.removeWhere((k, _) => k > level);
      }
      children.add(
        paragraph(
          para,
          fontScale: props.fontScale,
          lineReduction: props.lineSpaceReduction,
          wrap: props.wordWrap,
          autoNumber: autoNumber,
          isFirst: i == 0,
          textShadow: textShadow,
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: props.wordWrap
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.start,
      children: children,
    );
  }

  /// Colunas de texto: o mesmo conteúdo é desenhado em cada coluna,
  /// deslocado e recortado (o fluxo é contínuo entre colunas).
  Widget _columns(
    List<TextParagraph> paragraphs,
    TextBodyProperties props,
    double w,
    double h,
    ShadowEffect? textShadow,
  ) {
    final n = props.columns;
    final gap = pres.emuToPx(props.columnSpacingEmu);
    final colW = math.max((w - gap * (n - 1)) / n, 1.0);
    final column = _paragraphColumn(paragraphs, props, colW, textShadow);
    final lineH = _lineHeightEstimate(paragraphs, props);
    final usable = lineH > 0 ? (h / lineH).floorToDouble() * lineH : h;
    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var k = 0; k < n; k++)
            Positioned(
              left: k * (colW + gap),
              top: 0,
              width: colW,
              height: k == n - 1 ? h * 4 : usable,
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  minHeight: 0,
                  maxHeight: double.infinity,
                  minWidth: colW,
                  maxWidth: colW,
                  child: Transform.translate(
                    offset: Offset(0, -k * usable),
                    child: column,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  double _lineHeightEstimate(
    List<TextParagraph> paragraphs,
    TextBodyProperties props,
  ) {
    for (final p in paragraphs) {
      final run = p.runs.where((r) => r.text.trim().isNotEmpty).firstOrNull;
      if (run == null) continue;
      final style = runStyle(run.props, fontScale: props.fontScale);
      return (style.fontSize ?? 12) * naturalLineRatio(style);
    }
    return 0;
  }

  // ── Parágrafo ─────────────────────────────────────────────────────────────

  Widget paragraph(
    TextParagraph para, {
    double fontScale = 1,
    double lineReduction = 0,
    bool wrap = true,
    String? autoNumber,
    bool isFirst = false,
    ShadowEffect? textShadow,
  }) {
    final props = para.props;
    final runs = para.runs;
    final hasRuns = runs.isNotEmpty;
    final baseProps = (hasRuns
            ? runs
                .firstWhere(
                  (r) => r.text.trim().isNotEmpty,
                  orElse: () => runs.first,
                )
                .props
            : null) ??
        para.endProps ??
        RunProperties.empty;
    final baseStyle = runStyle(baseProps, fontScale: fontScale);
    final baseFontPx = baseStyle.fontSize ?? 16;

    // Altura de linha (multiplicador sobre o tamanho da fonte de cada run).
    double? exactLinePx;
    var pct = (props.lineSpacingPct ?? 100.0) / 100.0;
    if (props.lineSpacingPt != null) {
      exactLinePx = pres.ptToPx(props.lineSpacingPt! * (1 - lineReduction));
    } else {
      pct = math.max(pct - lineReduction, 0.1);
    }

    TextStyle styled(TextStyle s) {
      final fontPx = s.fontSize ?? baseFontPx;
      final height = exactLinePx != null
          ? exactLinePx / fontPx
          : naturalLineRatio(s) * pct;
      return s.copyWith(height: height);
    }

    // Spans.
    final spans = <InlineSpan>[];
    final outlineSpans = <InlineSpan>[];
    var hasOutline = false;
    final tabStops = props.tabStopsEmu.map(pres.emuToPx).toList();
    final defaultTab = pres.emuToPx(props.defaultTabEmu ?? 914400);
    final marL = pres.emuToPx(props.marLeftEmu ?? 0);
    final indent = pres.emuToPx(props.indentEmu ?? 0);

    // Prefixo de marcador quando não é deslocado (recuo >= 0).
    final bulletLabel = _bulletLabel(props.bullet, autoNumber,
        hasRuns && runs.any((r) => r.text.trim().isNotEmpty));
    final bulletStyle = bulletLabel == null
        ? null
        : styled(_bulletStyle(props.bullet!, baseProps, fontScale));
    final hanging = bulletLabel != null && indent < 0;
    if (!hanging && indent > 0) {
      spans.add(WidgetSpan(child: SizedBox(width: indent, height: 1)));
      outlineSpans.add(WidgetSpan(child: SizedBox(width: indent, height: 1)));
    }
    if (bulletLabel != null && !hanging) {
      // Sem recuo deslocado o texto começa logo após o marcador.
      final label = bulletLabel;
      spans.add(_bulletSpan(label, bulletStyle!, props.bullet!));
      outlineSpans.add(
        TextSpan(
            text: label,
            style: bulletStyle.copyWith(color: Colors.transparent)),
      );
    }

    if (!hasRuns) {
      spans.add(TextSpan(text: '​', style: styled(baseStyle)));
    }

    final measured = <InlineSpan>[];
    for (final run in runs) {
      final style = styled(
          runStyle(run.props, fontScale: fontScale, shapeShadow: textShadow));
      if (run.text == '\n') {
        spans.add(TextSpan(text: '\n', style: style));
        outlineSpans.add(TextSpan(text: '\n', style: style));
        measured.clear();
        continue;
      }
      final text = _applyCaps(run.text, run.props.capsType);
      final pieces = text.split('\t');
      for (var i = 0; i < pieces.length; i++) {
        if (i > 0) {
          // Tabulação: avança até a próxima parada.
          final x =
              _measure(measured) + (hanging ? 0 : math.max(indent, 0)) + marL;
          var next = tabStops.firstWhere((t) => t > x + 0.5, orElse: () => -1);
          if (next < 0) {
            next = ((x / defaultTab).floor() + 1) * defaultTab;
          }
          final gap = math.max(next - x, 1.0);
          final box = WidgetSpan(child: SizedBox(width: gap, height: 1));
          spans.add(box);
          outlineSpans.add(box);
          measured.add(WidgetSpan(child: SizedBox(width: gap, height: 1)));
        }
        final piece = pieces[i];
        if (piece.isEmpty) continue;
        final span = _runSpan(piece, run.props, style);
        spans.add(span);
        measured.add(span);
        if (run.props.outline != null && run.props.outline!.color != null) {
          hasOutline = true;
          outlineSpans.add(_outlineSpan(piece, run.props, style));
        } else {
          outlineSpans.add(
            _runSpan(
                piece,
                run.props,
                style.copyWith(
                  color: Colors.transparent,
                  foreground: null,
                  background: null,
                  shadows: const [],
                  decoration: TextDecoration.none,
                )),
          );
        }
      }
    }

    final textDir = props.rtl ? TextDirection.rtl : TextDirection.ltr;
    final hasBreak = runs.any((r) => r.text == '\n');
    final onlyText = spans.every((s) => s is TextSpan || s is ShiftedTextSpan);
    Widget text = (props.alignment == TextAlign.justify &&
            wrap &&
            onlyText &&
            (hasBreak || props.distributed))
        ? JustifiedParagraph(
            spans: spans,
            textDirection: textDir,
            justifyLastLine: props.distributed,
          )
        : RichText(
            text: TextSpan(children: spans),
            textAlign: props.alignment,
            textDirection: textDir,
            softWrap: wrap,
            overflow: TextOverflow.visible,
            textHeightBehavior: const TextHeightBehavior(
              leadingDistribution: TextLeadingDistribution.proportional,
            ),
          );
    if (hasOutline) {
      text = Stack(
        children: [
          text,
          Positioned.fill(
            child: IgnorePointer(
              child: RichText(
                text: TextSpan(children: outlineSpans),
                textAlign: props.alignment,
                textDirection: textDir,
                softWrap: wrap,
                overflow: TextOverflow.visible,
                textHeightBehavior: const TextHeightBehavior(
                  leadingDistribution: TextLeadingDistribution.proportional,
                ),
              ),
            ),
          ),
        ],
      );
    }

    // Texto com preenchimento em gradiente: aplica sobre o parágrafo.
    final gradientRuns = runs
        .where((r) => r.text.trim().isNotEmpty)
        .map((r) => r.props.gradientFill)
        .toList();
    if (gradientRuns.isNotEmpty && gradientRuns.every((g) => g != null)) {
      final g = gradientRuns.first!;
      text = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (bounds) => DrawingPaint.gradientShader(g, bounds),
        child: text,
      );
    }

    if (hanging) {
      text = Stack(
        clipBehavior: Clip.none,
        children: [
          text,
          Positioned(
            left: indent,
            top: 0,
            child: RichText(
              text: _bulletSpan(bulletLabel, bulletStyle!, props.bullet!),
              softWrap: false,
              textHeightBehavior: const TextHeightBehavior(
                leadingDistribution: TextLeadingDistribution.proportional,
              ),
              strutStyle: StrutStyle.fromTextStyle(
                styled(baseStyle),
                forceStrutHeight: true,
              ),
            ),
          ),
        ],
      );
    }

    if (marL > 0) {
      text = Padding(padding: EdgeInsets.only(left: marL), child: text);
    }

    double spacing(double? pt, double? pctValue) {
      if (pt != null) return pres.ptToPx(pt);
      if (pctValue != null) {
        return baseFontPx * naturalLineRatio(baseStyle) * pctValue / 100.0;
      }
      return 0;
    }

    final top =
        isFirst ? 0.0 : spacing(props.spaceBeforePt, props.spaceBeforePct);
    final bottom = spacing(props.spaceAfterPt, props.spaceAfterPct);
    if (top > 0 || bottom > 0) {
      text = Padding(
        padding: EdgeInsets.only(top: top, bottom: bottom),
        child: text,
      );
    }
    return text;
  }

  double _measure(List<InlineSpan> spans) {
    if (spans.isEmpty) return 0;
    final tp = TextPainter(
      text: TextSpan(children: spans),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );
    try {
      tp.setPlaceholderDimensions([
        for (final s in spans)
          if (s is WidgetSpan)
            PlaceholderDimensions(
              size: Size(
                ((s.child as SizedBox).width ?? 0),
                1,
              ),
              alignment: ui.PlaceholderAlignment.bottom,
            ),
      ]);
      tp.layout();
      return tp.width;
    } catch (_) {
      return 0;
    } finally {
      tp.dispose();
    }
  }

  // ── Marcadores ────────────────────────────────────────────────────────────

  String? _bulletLabel(BulletSpec? b, String? autoNumber, bool hasText) {
    if (b == null || !hasText) return null;
    if (b.isAutoNum) return autoNumber;
    if (b.imageBytes != null) return '■';
    final c = b.char;
    if (c == null || c.isEmpty) return null;
    return _mapSymbolChar(c, b.fontFamily);
  }

  InlineSpan _bulletSpan(String label, TextStyle style, BulletSpec b) {
    if (b.imageBytes != null) {
      final s = (style.fontSize ?? 12) * 0.7;
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Padding(
          padding: EdgeInsets.only(right: s * 0.4),
          child: Image.memory(b.imageBytes!, width: s, height: s),
        ),
      );
    }
    return TextSpan(text: label, style: style);
  }

  TextStyle _bulletStyle(
    BulletSpec b,
    RunProperties first,
    double fontScale,
  ) {
    var style = runStyle(
      RunProperties(
        fontSizePt: first.fontSizePt,
        bold: b.isAutoNum ? first.bold : false,
        italic: b.isAutoNum ? first.italic : false,
        color: first.color,
        fontFamily:
            b.isAutoNum ? first.fontFamily : (b.fontFamily ?? first.fontFamily),
      ),
      fontScale: fontScale,
    );
    final basePt = (first.fontSizePt ?? 18) * fontScale;
    double? sizePt;
    if (b.sizePts != null) sizePt = b.sizePts! * fontScale;
    if (b.sizePct != null) sizePt = basePt * b.sizePct! / 100.0;
    if (sizePt != null) style = style.copyWith(fontSize: pres.ptToPx(sizePt));
    if (b.color != null) style = style.copyWith(color: b.color);
    final fam = b.fontFamily?.toLowerCase() ?? '';
    if (!b.isAutoNum &&
        (fam.contains('wingdings') || fam.contains('symbol')) &&
        kIsWeb) {
      // Na web as fontes de símbolos não existem: usa Unicode equivalente.
      style = style.copyWith(fontFamily: 'Segoe UI Symbol');
    }
    return style;
  }

  String _mapSymbolChar(String c, String? font) {
    final fam = (font ?? '').toLowerCase();
    var code = c.runes.first;
    if (code >= 0xF000 && code <= 0xF0FF) code -= 0xF000;
    final isSymbolFont = fam.contains('wingdings') || fam.contains('symbol');
    if (!isSymbolFont || c.runes.length > 1) {
      // Marcadores de texto podem ter vários caracteres (ex.: "1.").
      return c;
    }
    if (!kIsWeb) {
      // No desktop as fontes Wingdings/Symbol existem: usa o código original.
      return String.fromCharCode(code);
    }
    const wingdings = {
      0x6C: '●',
      0x6E: '■',
      0x6F: '□',
      0x71: '❑',
      0x75: '◆',
      0x76: '❖',
      0xA7: '▪',
      0xD8: '➢',
      0xFC: '✔',
      0xFB: '✖',
      0xE0: '→',
      0xE8: '➔',
      0xF0: '⇨',
      0x9F: '•',
      0xA8: '◻',
      0xAB: '★',
      0x77: '⬥',
      0x70: '◼',
      0x73: '◆',
      0x9E: '·',
      0x4A: '☺',
      0x4C: '☹',
      0xD7: '➤',
      0xF1: '⇧',
    };
    const symbol = {0xB7: '•', 0x2D: '−', 0xAE: '→'};
    final map = fam.contains('wingdings') ? wingdings : symbol;
    return map[code] ?? '•';
  }

  static String formatAutoNumber(int n, String scheme) {
    String alpha(int v, bool upper) {
      var s = '';
      var x = v;
      while (x > 0) {
        final r = (x - 1) % 26;
        s = String.fromCharCode((upper ? 65 : 97) + r) + s;
        x = (x - 1) ~/ 26;
      }
      return s;
    }

    String roman(int v, bool upper) {
      const vals = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
      const syms = [
        'm',
        'cm',
        'd',
        'cd',
        'c',
        'xc',
        'l',
        'xl',
        'x',
        'ix',
        'v',
        'iv',
        'i'
      ];
      var x = v;
      final sb = StringBuffer();
      for (var i = 0; i < vals.length; i++) {
        while (x >= vals[i]) {
          sb.write(syms[i]);
          x -= vals[i];
        }
      }
      final s = sb.toString();
      return upper ? s.toUpperCase() : s;
    }

    String core;
    if (scheme.startsWith('alphaLc')) {
      core = alpha(n, false);
    } else if (scheme.startsWith('alphaUc')) {
      core = alpha(n, true);
    } else if (scheme.startsWith('romanLc')) {
      core = roman(n, false);
    } else if (scheme.startsWith('romanUc')) {
      core = roman(n, true);
    } else if (scheme.startsWith('circleNum')) {
      return n >= 1 && n <= 20 ? String.fromCharCode(0x2460 + n - 1) : '$n';
    } else {
      core = '$n';
    }
    if (scheme.endsWith('ParenBoth')) return '($core)';
    if (scheme.endsWith('ParenR')) return '$core)';
    if (scheme.endsWith('Period')) return '$core.';
    if (scheme.endsWith('Minus')) return '- $core -';
    return core;
  }

  // ── Estilo de run ─────────────────────────────────────────────────────────

  TextStyle runStyle(
    RunProperties rp, {
    double fontScale = 1,
    ShadowEffect? shapeShadow,
  }) {
    final fontPt = (rp.fontSizePt ?? 18.0) * fontScale;
    final fontPx = math.max(pres.ptToPx(fontPt), 1.0);
    final family = resolveFont(rp.fontFamily);
    final shadows = <Shadow>[];
    final sh = rp.shadow ?? shapeShadow;
    if (sh != null) {
      final off = DrawingPaint.shadowOffset(sh, pres.emuToPx(1));
      shadows.add(Shadow(
        color: sh.color,
        offset: off,
        blurRadius: pres.emuToPx(sh.blurEmu),
      ));
    }
    if (rp.glow != null) {
      final r = pres.emuToPx(rp.glow!.radiusEmu);
      for (var i = 0; i < 3; i++) {
        shadows.add(Shadow(color: rp.glow!.color, blurRadius: r));
      }
    }
    const Paint? foreground = null;
    final color =
        rp.noFill ? Colors.transparent : (rp.color ?? const Color(0xFF000000));
    return TextStyle(
      fontSize: fontPx,
      fontWeight: rp.bold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: rp.italic ? FontStyle.italic : FontStyle.normal,
      decoration: _textDecoration(rp),
      decorationColor: rp.underlineColor ?? rp.color,
      decorationStyle: _textDecorationStyle(rp),
      decorationThickness: rp.underlineStyle?.contains('Heavy') == true ||
              rp.underlineStyle == 'heavy'
          ? 2
          : 1,
      color: foreground == null ? color : null,
      foreground: foreground,
      background:
          rp.highlight == null ? null : (Paint()..color = rp.highlight!),
      letterSpacing: pres.ptToPx(rp.letterSpacingPt ?? 0),
      fontFamily: family,
      fontFamilyFallback: fontFallback(family, rp.eastAsianFont),
      fontFeatures: _fontFeatures(rp),
      shadows: shadows.isEmpty ? null : shadows,
      leadingDistribution: TextLeadingDistribution.proportional,
    );
  }

  InlineSpan _runSpan(String text, RunProperties props, TextStyle style) {
    if ((props.capsType ?? '') == 'small') {
      return _smallCaps(text, style);
    }
    final shift = props.baselinePct ?? 0;
    if (shift == 0 || text.trim().isEmpty) {
      return TextSpan(text: text, style: style);
    }
    // Sobrescrito/subscrito: corpo menor deslocado da linha de base.
    final size = style.fontSize ?? 12;
    return ShiftedTextSpan(
      text: text,
      style: style.copyWith(fontSize: size * 0.66, height: 1),
      shift: size * shift / 100.0,
    );
  }

  InlineSpan _smallCaps(String text, TextStyle style) {
    final size = style.fontSize ?? 12;
    final children = <TextSpan>[];
    final buf = StringBuffer();
    bool? lower;
    void flush() {
      if (buf.isEmpty) return;
      children.add(
        TextSpan(
          text: buf.toString().toUpperCase(),
          style: lower == true ? style.copyWith(fontSize: size * 0.8) : style,
        ),
      );
      buf.clear();
    }

    for (final ch in text.characters) {
      final isLower = ch != ch.toUpperCase();
      if (lower != null && isLower != lower) flush();
      lower = isLower;
      buf.write(ch);
    }
    flush();
    return TextSpan(children: children);
  }

  InlineSpan _outlineSpan(String text, RunProperties props, TextStyle style) {
    final ln = props.outline!;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(pres.ptToPx(ln.widthPt), 0.6)
      ..strokeJoin = StrokeJoin.round
      ..color = ln.color!;
    return _runSpan(
      text,
      props,
      style.copyWith(
        color: null,
        foreground: paint,
        background: null,
        shadows: const [],
        decoration: TextDecoration.none,
      ),
    );
  }

  String _applyCaps(String text, String? capsType) =>
      (capsType ?? '') == 'all' ? text.toUpperCase() : text;

  String resolveFont(String? requested) =>
      PresentationFonts.resolve(_themeFont(requested));

  String _themeFont(String? requested) {
    final t = pres.theme;
    // Sem fonte latina em toda a cadeia de estilos o PowerPoint usa Arial.
    if (requested == null || requested.isEmpty) return 'Arial';
    if (requested.startsWith('+mj')) {
      return requested.endsWith('ea') && t.majorFontEa.isNotEmpty
          ? t.majorFontEa
          : t.majorFontLatin;
    }
    if (requested.startsWith('+mn')) {
      return requested.endsWith('ea') && t.minorFontEa.isNotEmpty
          ? t.minorFontEa
          : t.minorFontLatin;
    }
    return requested;
  }

  List<String> fontFallback(String family, String? eastAsian) {
    final f = family.toLowerCase();
    final list = <String>[];
    if (eastAsian != null &&
        eastAsian.isNotEmpty &&
        !eastAsian.startsWith('+')) {
      list.add(eastAsian);
    }
    if (f.contains('mono') || f.contains('courier') || f.contains('consolas')) {
      list.addAll(const ['Consolas', 'Courier New']);
    } else if (f.contains('serif') ||
        f.contains('times') ||
        f.contains('cambria') ||
        f.contains('georgia') ||
        f.contains('garamond')) {
      list.addAll(const ['Cambria', 'Times New Roman', 'Georgia']);
    }
    list.addAll(const ['Calibri', 'Segoe UI', 'Arial']);
    list.addAll(PresentationFonts.glyphFallbacks);
    return list;
  }

  List<ui.FontFeature>? _fontFeatures(RunProperties rp) {
    // O PowerPoint não usa ligaduras padrão (ex.: "ti" da Calibri) e só
    // aplica kerning com o atributo kern e corpo >= kern.
    final kern = rp.kerningPt;
    final size = rp.fontSizePt ?? 18;
    final kerning = kern != null && kern > 0 && size >= kern;
    return [
      const ui.FontFeature.disable('liga'),
      const ui.FontFeature.disable('clig'),
      kerning
          ? const ui.FontFeature.enable('kern')
          : const ui.FontFeature.disable('kern'),
    ];
  }

  TextDecoration _textDecoration(RunProperties rp) {
    if (rp.underline && rp.strikethrough) {
      return TextDecoration.combine([
        TextDecoration.underline,
        TextDecoration.lineThrough,
      ]);
    }
    if (rp.underline) return TextDecoration.underline;
    if (rp.strikethrough) return TextDecoration.lineThrough;
    return TextDecoration.none;
  }

  TextDecorationStyle _textDecorationStyle(RunProperties rp) {
    if (!rp.underline && rp.doubleStrikethrough) {
      return TextDecorationStyle.double;
    }
    final style = (rp.underlineStyle ?? '').toLowerCase();
    // dotDash/dotDotDash parecem traços; pontilhado puro fica pontilhado.
    if (style.startsWith('dash') ||
        style.startsWith('dotDash') ||
        style.startsWith('dotDotDash')) {
      return TextDecorationStyle.dashed;
    }
    if (style.startsWith('dot')) return TextDecorationStyle.dotted;
    if (style.startsWith('wavy')) return TextDecorationStyle.wavy;
    if (style == 'dbl') return TextDecorationStyle.double;
    return TextDecorationStyle.solid;
  }

  // ── Métricas ──────────────────────────────────────────────────────────────

  /// Espaçamento simples do PowerPoint: exatamente 1,2 × o corpo da fonte,
  /// para qualquer fonte (medido contra o PowerPoint; não usa as métricas
  /// da fonte).
  static double naturalLineRatio(TextStyle style) => 1.2;

  static void clearMetricsCache() {}
}

/// Parágrafo justificado como no PowerPoint: toda linha é esticada,
/// inclusive a que termina numa quebra manual (a:br); só a última linha do
/// parágrafo fica alinhada à esquerda (exceto em "distribuído").
class JustifiedParagraph extends StatelessWidget {
  final List<InlineSpan> spans;
  final TextDirection textDirection;
  final bool justifyLastLine;

  const JustifiedParagraph({
    super.key,
    required this.spans,
    required this.textDirection,
    this.justifyLastLine = false,
  });

  static const _behavior = TextHeightBehavior(
    leadingDistribution: TextLeadingDistribution.proportional,
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          if (!width.isFinite) {
            return RichText(
              text: TextSpan(children: spans),
              textAlign: TextAlign.justify,
              textDirection: textDirection,
              textHeightBehavior: _behavior,
            );
          }
          final full = TextSpan(children: spans);
          final plain = full.toPlainText(includeSemanticsLabels: false);
          final tp = TextPainter(
            text: full,
            textDirection: textDirection,
            textHeightBehavior: _behavior,
          );
          tp.setPlaceholderDimensions(_dimensions(spans));
          tp.layout(maxWidth: width);
          final lines = <(int, int)>[];
          var pos = 0;
          while (pos < plain.length) {
            final range = tp.getLineBoundary(TextPosition(offset: pos));
            var end = range.end;
            if (end <= pos) end = pos + 1;
            lines.add((pos, end));
            pos = end;
            if (pos < plain.length && plain[pos] == '\n') pos++;
          }
          tp.dispose();
          if (lines.isEmpty) return const SizedBox.shrink();

          final children = <Widget>[];
          for (var i = 0; i < lines.length; i++) {
            final (s, e) = lines[i];
            var trimmedEnd = e;
            while (trimmedEnd > s &&
                (plain[trimmedEnd - 1] == ' ' ||
                    plain[trimmedEnd - 1] == '\n')) {
              trimmedEnd--;
            }
            final sliced = _slice(s, trimmedEnd);
            final isLast = i == lines.length - 1;
            final text = plain.substring(s, trimmedEnd);
            final gaps = ' '.allMatches(text).length;
            var wordSpacing = 0.0;
            if ((!isLast || justifyLastLine) && gaps > 0) {
              final m = TextPainter(
                text: TextSpan(children: sliced),
                textDirection: textDirection,
                maxLines: 1,
              );
              m.setPlaceholderDimensions(_dimensions(sliced));
              m.layout();
              wordSpacing = math.max(0, (width - m.width) / gaps);
              m.dispose();
            }
            children.add(
              RichText(
                text: TextSpan(
                  children: [
                    for (final span in sliced)
                      if (span is TextSpan)
                        TextSpan(
                          text: span.text,
                          style: (span.style ?? const TextStyle())
                              .copyWith(wordSpacing: wordSpacing),
                        )
                      else
                        span,
                  ],
                ),
                textDirection: textDirection,
                softWrap: false,
                overflow: TextOverflow.visible,
                textHeightBehavior: _behavior,
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: children,
          );
        },
      );

  static List<PlaceholderDimensions> _dimensions(List<InlineSpan> spans) {
    final out = <PlaceholderDimensions>[];
    void visit(InlineSpan s) {
      if (s is ShiftedTextSpan) {
        out.add(s.dimensions());
      } else if (s is TextSpan) {
        for (final c in s.children ?? const <InlineSpan>[]) {
          visit(c);
        }
      }
    }

    spans.forEach(visit);
    return out;
  }

  /// Recorta os spans (planificados) para o intervalo [start, end).
  List<InlineSpan> _slice(int start, int end) {
    final out = <InlineSpan>[];
    var offset = 0;
    void visit(InlineSpan span, TextStyle? inherited) {
      if (span is ShiftedTextSpan) {
        if (offset >= start && offset < end) out.add(span);
        offset += 1;
        return;
      }
      if (span is! TextSpan) return;
      final style = inherited == null
          ? span.style
          : (span.style == null ? inherited : inherited.merge(span.style));
      final text = span.text ?? '';
      if (text.isNotEmpty) {
        final a = math.max(start, offset);
        final b = math.min(end, offset + text.length);
        if (b > a) {
          out.add(
            TextSpan(
              text: text.substring(a - offset, b - offset).replaceAll('\n', ''),
              style: style,
            ),
          );
        }
        offset += text.length;
      }
      for (final c in span.children ?? const <InlineSpan>[]) {
        visit(c, style);
      }
    }

    for (final s in spans) {
      visit(s, null);
    }
    if (out.isEmpty && spans.isNotEmpty) {
      out.add(TextSpan(text: '\u200B', style: spans.first.style));
    }
    return out;
  }
}

/// Trecho sobrescrito/subscrito: texto menor deslocado da linha de base.
class ShiftedTextSpan extends WidgetSpan {
  final String text;
  final TextStyle textStyle;
  final double shift;

  ShiftedTextSpan({
    required this.text,
    required TextStyle style,
    required this.shift,
  })  : textStyle = style,
        super(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: Transform.translate(
            offset: Offset(0, -shift),
            child: Text(text, style: style, softWrap: false),
          ),
        );

  PlaceholderDimensions dimensions() {
    final tp = TextPainter(
      text: TextSpan(text: text, style: textStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final d = PlaceholderDimensions(
      size: Size(tp.width, tp.height),
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      baselineOffset: tp.computeDistanceToActualBaseline(
        TextBaseline.alphabetic,
      ),
    );
    tp.dispose();
    return d;
  }
}
