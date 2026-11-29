import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:xml/xml.dart';

import '../models/pptx_models.dart';

/// Utilitários para leitura de atributos XML sem namespace.
extension XmlElementExt on XmlElement {
  String? attr(String name) =>
      attributes.where((a) => a.localName == name).firstOrNull?.value;

  XmlElement? child(String localName) => children
      .whereType<XmlElement>()
      .where((e) => e.localName == localName)
      .firstOrNull;

  Iterable<XmlElement> children_(String localName) =>
      children.whereType<XmlElement>().where((e) => e.localName == localName);

  Iterable<XmlElement> get elementChildren => children.whereType<XmlElement>();

  XmlElement? deep(String localName) => descendants
      .whereType<XmlElement>()
      .where((e) => e.localName == localName)
      .firstOrNull;

  Iterable<XmlElement> deepAll(String localName) => descendants
      .whereType<XmlElement>()
      .where((e) => e.localName == localName);
}

double? attrDouble(XmlElement? el, String name) =>
    el == null ? null : double.tryParse(el.attr(name) ?? '');

bool? attrBool(XmlElement? el, String name) {
  final v = el?.attr(name);
  if (v == null) return null;
  return v == '1' || v == 'true' || v == 'on';
}

// ─────────────────────────────────────────────────────────────────────────────
// Resolução de cores
// ─────────────────────────────────────────────────────────────────────────────

class ColorResolver {
  final OOXMLTheme theme;

  /// Mapeamento lógico → tema (p:clrMap do master, com p:clrMapOvr).
  final Map<String, String> clrMap;

  /// Cor substituta de `phClr` (estilos do tema referenciados por
  /// p:style/a:fillRef etc.).
  final Color? phColor;

  static const defaultClrMap = {
    'bg1': 'lt1',
    'tx1': 'dk1',
    'bg2': 'lt2',
    'tx2': 'dk2',
    'accent1': 'accent1',
    'accent2': 'accent2',
    'accent3': 'accent3',
    'accent4': 'accent4',
    'accent5': 'accent5',
    'accent6': 'accent6',
    'hlink': 'hlink',
    'folHlink': 'folHlink',
  };

  const ColorResolver(this.theme, {this.clrMap = defaultClrMap, this.phColor});

  ColorResolver withPhColor(Color? color) =>
      ColorResolver(theme, clrMap: clrMap, phColor: color);

  ColorResolver withClrMap(Map<String, String> map) =>
      ColorResolver(theme, clrMap: map, phColor: phColor);

  /// Resolve o primeiro elemento de cor filho de [el] (srgbClr, schemeClr,
  /// sysClr, prstClr, scrgbClr, hslClr).
  Color? resolveColorElement(XmlElement? el) {
    if (el == null) return null;
    for (final c in el.elementChildren) {
      final resolved = resolveColor(c);
      if (resolved != null) return resolved;
    }
    return null;
  }

  /// Resolve um elemento de cor em si (a:srgbClr etc.).
  Color? resolveColor(XmlElement c) {
    Color? base;
    switch (c.localName) {
      case 'srgbClr':
        base = hexToColor(c.attr('val'));
      case 'schemeClr':
        base = schemeColor(c.attr('val') ?? '');
      case 'sysClr':
        base = hexToColor(c.attr('lastClr')) ?? _systemColor(c.attr('val'));
      case 'prstClr':
        base = presetColor(c.attr('val') ?? '');
      case 'scrgbClr':
        double p(String n) => ((int.tryParse(c.attr(n) ?? '0') ?? 0) / 100000)
            .clamp(0.0, 1.0)
            .toDouble();
        base = Color.from(
          alpha: 1,
          red: _linearToSrgb(p('r')),
          green: _linearToSrgb(p('g')),
          blue: _linearToSrgb(p('b')),
        );
      case 'hslClr':
        final hue = (int.tryParse(c.attr('hue') ?? '0') ?? 0) / 21600000.0;
        final sat = (int.tryParse(c.attr('sat') ?? '0') ?? 0) / 100000.0;
        final lum = (int.tryParse(c.attr('lum') ?? '0') ?? 0) / 100000.0;
        final rgb = _hslToRgb(
          hue,
          sat.clamp(0.0, 1.0).toDouble(),
          lum.clamp(0.0, 1.0).toDouble(),
        );
        base = Color.from(alpha: 1, red: rgb.$1, green: rgb.$2, blue: rgb.$3);
      default:
        return null;
    }
    if (base == null) return null;
    return applyTransforms(base, c);
  }

  Color schemeColor(String token) {
    if (token == 'phClr') return phColor ?? const Color(0xFF000000);
    final mapped = clrMap[token] ?? defaultClrMap[token] ?? token;
    return theme.colorScheme[mapped] ??
        theme.colorScheme[token] ??
        const Color(0xFF000000);
  }

  /// Aplica as transformações de cor DrawingML na ordem em que aparecem.
  static Color applyTransforms(Color color, XmlElement el) {
    var r = color.r, g = color.g, b = color.b, a = color.a;
    for (final mod in el.elementChildren) {
      final raw = int.tryParse(mod.attr('val') ?? '');
      final f = (raw ?? 0) / 100000.0;
      switch (mod.localName) {
        case 'alpha':
          a = f;
        case 'alphaMod':
          a = a * f;
        case 'alphaOff':
          a = a + f;
        case 'lumMod' || 'lumOff' || 'lum':
          final hsl = _rgbToHsl(r, g, b);
          final l = switch (mod.localName) {
            'lumMod' => hsl.$3 * f,
            'lumOff' => hsl.$3 + f,
            _ => f,
          };
          (r, g, b) = _hslToRgb(hsl.$1, hsl.$2, l.clamp(0.0, 1.0));
        case 'satMod' || 'satOff' || 'sat':
          final hsl = _rgbToHsl(r, g, b);
          final s = switch (mod.localName) {
            'satMod' => hsl.$2 * f,
            'satOff' => hsl.$2 + f,
            _ => f,
          };
          (r, g, b) = _hslToRgb(hsl.$1, s.clamp(0.0, 1.0), hsl.$3);
        case 'hueMod' || 'hueOff' || 'hue':
          final hsl = _rgbToHsl(r, g, b);
          final deg = (raw ?? 0) / 60000.0;
          var h = switch (mod.localName) {
            'hueMod' => hsl.$1 * f,
            'hueOff' => hsl.$1 + deg / 360.0,
            _ => deg / 360.0,
          };
          h = h - h.floorToDouble();
          (r, g, b) = _hslToRgb(h, hsl.$2, hsl.$3);
        case 'shade':
          // "10% de shade" = 10% da cor + 90% preto (espaço linear).
          r = _linearToSrgb(_srgbToLinear(r) * f);
          g = _linearToSrgb(_srgbToLinear(g) * f);
          b = _linearToSrgb(_srgbToLinear(b) * f);
        case 'tint':
          // "10% de tint" = 10% da cor + 90% branco (espaço linear).
          r = _linearToSrgb(_srgbToLinear(r) * f + (1 - f));
          g = _linearToSrgb(_srgbToLinear(g) * f + (1 - f));
          b = _linearToSrgb(_srgbToLinear(b) * f + (1 - f));
        case 'comp':
          final hsl = _rgbToHsl(r, g, b);
          var h = hsl.$1 + 0.5;
          h = h - h.floorToDouble();
          (r, g, b) = _hslToRgb(h, hsl.$2, hsl.$3);
        case 'inv':
          r = 1 - r;
          g = 1 - g;
          b = 1 - b;
        case 'gray':
          final y = 0.299 * r + 0.587 * g + 0.114 * b;
          r = g = b = y;
        case 'gamma':
          r = _linearToSrgb(r);
          g = _linearToSrgb(g);
          b = _linearToSrgb(b);
        case 'invGamma':
          r = _srgbToLinear(r);
          g = _srgbToLinear(g);
          b = _srgbToLinear(b);
        case 'red':
          r = _linearToSrgb(f);
        case 'green':
          g = _linearToSrgb(f);
        case 'blue':
          b = _linearToSrgb(f);
        case 'redMod':
          r = _linearToSrgb(_srgbToLinear(r) * f);
        case 'greenMod':
          g = _linearToSrgb(_srgbToLinear(g) * f);
        case 'blueMod':
          b = _linearToSrgb(_srgbToLinear(b) * f);
        case 'redOff':
          r = _linearToSrgb(_srgbToLinear(r) + f);
        case 'greenOff':
          g = _linearToSrgb(_srgbToLinear(g) + f);
        case 'blueOff':
          b = _linearToSrgb(_srgbToLinear(b) + f);
      }
      r = r.clamp(0.0, 1.0);
      g = g.clamp(0.0, 1.0);
      b = b.clamp(0.0, 1.0);
      a = a.clamp(0.0, 1.0);
    }
    return Color.from(alpha: a, red: r, green: g, blue: b);
  }

  static double _srgbToLinear(double c) =>
      c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

  static double _linearToSrgb(double c) {
    c = c.clamp(0.0, 1.0);
    return c <= 0.0031308
        ? c * 12.92
        : 1.055 * math.pow(c, 1 / 2.4).toDouble() - 0.055;
  }

  static (double, double, double) _rgbToHsl(double r, double g, double b) {
    final maxV = math.max(r, math.max(g, b));
    final minV = math.min(r, math.min(g, b));
    final l = (maxV + minV) / 2.0;
    if (maxV == minV) return (0, 0, l);
    final d = maxV - minV;
    final s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV);
    double h;
    if (maxV == r) {
      h = (g - b) / d + (g < b ? 6 : 0);
    } else if (maxV == g) {
      h = (b - r) / d + 2;
    } else {
      h = (r - g) / d + 4;
    }
    return (h / 6.0, s, l);
  }

  static (double, double, double) _hslToRgb(double h, double s, double l) {
    if (s == 0) return (l, l, l);
    double hue2rgb(double p, double q, double t) {
      if (t < 0) t += 1;
      if (t > 1) t -= 1;
      if (t < 1 / 6) return p + (q - p) * 6 * t;
      if (t < 1 / 2) return q;
      if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6;
      return p;
    }

    final q = l < 0.5 ? l * (1 + s) : l + s - l * s;
    final p = 2 * l - q;
    return (
      hue2rgb(p, q, h + 1 / 3),
      hue2rgb(p, q, h),
      hue2rgb(p, q, h - 1 / 3),
    );
  }

  static Color? hexToColor(String? hex) {
    if (hex == null || hex.isEmpty) return null;
    final clean = hex.replaceAll('#', '');
    if (clean.length == 6) {
      final v = int.tryParse(clean, radix: 16);
      if (v == null) return null;
      return Color(0xFF000000 | v);
    }
    if (clean.length == 8) {
      final v = int.tryParse(clean, radix: 16);
      if (v == null) return null;
      return Color(v);
    }
    return null;
  }

  static Color? _systemColor(String? name) => switch (name) {
        'window' => const Color(0xFFFFFFFF),
        'windowText' => const Color(0xFF000000),
        'btnFace' => const Color(0xFFF0F0F0),
        'btnText' => const Color(0xFF000000),
        'highlight' => const Color(0xFF0078D7),
        'highlightText' => const Color(0xFFFFFFFF),
        'grayText' => const Color(0xFF6D6D6D),
        _ => null,
      };

  static Color? presetColor(String name) {
    final v = _presetColors[name] ??
        _presetColors.entries
            .where((e) => e.key.toLowerCase() == name.toLowerCase())
            .firstOrNull
            ?.value;
    return v == null ? null : Color(0xFF000000 | v);
  }
}

/// Cores predefinidas DrawingML (ST_PresetColorVal).
const Map<String, int> _presetColors = {
  'aliceBlue': 0xF0F8FF,
  'antiqueWhite': 0xFAEBD7,
  'aqua': 0x00FFFF,
  'aquamarine': 0x7FFFD4,
  'azure': 0xF0FFFF,
  'beige': 0xF5F5DC,
  'bisque': 0xFFE4C4,
  'black': 0x000000,
  'blanchedAlmond': 0xFFEBCD,
  'blue': 0x0000FF,
  'blueViolet': 0x8A2BE2,
  'brown': 0xA52A2A,
  'burlyWood': 0xDEB887,
  'cadetBlue': 0x5F9EA0,
  'chartreuse': 0x7FFF00,
  'chocolate': 0xD2691E,
  'coral': 0xFF7F50,
  'cornflowerBlue': 0x6495ED,
  'cornsilk': 0xFFF8DC,
  'crimson': 0xDC143C,
  'cyan': 0x00FFFF,
  'darkBlue': 0x00008B,
  'darkCyan': 0x008B8B,
  'darkGoldenrod': 0xB8860B,
  'darkGray': 0xA9A9A9,
  'darkGrey': 0xA9A9A9,
  'darkGreen': 0x006400,
  'darkKhaki': 0xBDB76B,
  'darkMagenta': 0x8B008B,
  'darkOliveGreen': 0x556B2F,
  'darkOrange': 0xFF8C00,
  'darkOrchid': 0x9932CC,
  'darkRed': 0x8B0000,
  'darkSalmon': 0xE9967A,
  'darkSeaGreen': 0x8FBC8F,
  'darkSlateBlue': 0x483D8B,
  'darkSlateGray': 0x2F4F4F,
  'darkSlateGrey': 0x2F4F4F,
  'darkTurquoise': 0x00CED1,
  'darkViolet': 0x9400D3,
  'deepPink': 0xFF1493,
  'deepSkyBlue': 0x00BFFF,
  'dimGray': 0x696969,
  'dimGrey': 0x696969,
  'dodgerBlue': 0x1E90FF,
  'firebrick': 0xB22222,
  'floralWhite': 0xFFFAF0,
  'forestGreen': 0x228B22,
  'fuchsia': 0xFF00FF,
  'gainsboro': 0xDCDCDC,
  'ghostWhite': 0xF8F8FF,
  'gold': 0xFFD700,
  'goldenrod': 0xDAA520,
  'gray': 0x808080,
  'grey': 0x808080,
  'green': 0x008000,
  'greenYellow': 0xADFF2F,
  'honeydew': 0xF0FFF0,
  'hotPink': 0xFF69B4,
  'indianRed': 0xCD5C5C,
  'indigo': 0x4B0082,
  'ivory': 0xFFFFF0,
  'khaki': 0xF0E68C,
  'lavender': 0xE6E6FA,
  'lavenderBlush': 0xFFF0F5,
  'lawnGreen': 0x7CFC00,
  'lemonChiffon': 0xFFFACD,
  'lightBlue': 0xADD8E6,
  'lightCoral': 0xF08080,
  'lightCyan': 0xE0FFFF,
  'lightGoldenrodYellow': 0xFAFAD2,
  'lightGray': 0xD3D3D3,
  'lightGrey': 0xD3D3D3,
  'lightGreen': 0x90EE90,
  'lightPink': 0xFFB6C1,
  'lightSalmon': 0xFFA07A,
  'lightSeaGreen': 0x20B2AA,
  'lightSkyBlue': 0x87CEFA,
  'lightSlateGray': 0x778899,
  'lightSlateGrey': 0x778899,
  'lightSteelBlue': 0xB0C4DE,
  'lightYellow': 0xFFFFE0,
  'lime': 0x00FF00,
  'limeGreen': 0x32CD32,
  'linen': 0xFAF0E6,
  'magenta': 0xFF00FF,
  'maroon': 0x800000,
  'medAquamarine': 0x66CDAA,
  'medBlue': 0x0000CD,
  'medOrchid': 0xBA55D3,
  'medPurple': 0x9370DB,
  'medSeaGreen': 0x3CB371,
  'medSlateBlue': 0x7B68EE,
  'medSpringGreen': 0x00FA9A,
  'medTurquoise': 0x48D1CC,
  'medVioletRed': 0xC71585,
  'midnightBlue': 0x191970,
  'mintCream': 0xF5FFFA,
  'mistyRose': 0xFFE4E1,
  'moccasin': 0xFFE4B5,
  'navajoWhite': 0xFFDEAD,
  'navy': 0x000080,
  'oldLace': 0xFDF5E6,
  'olive': 0x808000,
  'oliveDrab': 0x6B8E23,
  'orange': 0xFFA500,
  'orangeRed': 0xFF4500,
  'orchid': 0xDA70D6,
  'paleGoldenrod': 0xEEE8AA,
  'paleGreen': 0x98FB98,
  'paleTurquoise': 0xAFEEEE,
  'paleVioletRed': 0xDB7093,
  'papayaWhip': 0xFFEFD5,
  'peachPuff': 0xFFDAB9,
  'peru': 0xCD853F,
  'pink': 0xFFC0CB,
  'plum': 0xDDA0DD,
  'powderBlue': 0xB0E0E6,
  'purple': 0x800080,
  'red': 0xFF0000,
  'rosyBrown': 0xBC8F8F,
  'royalBlue': 0x4169E1,
  'saddleBrown': 0x8B4513,
  'salmon': 0xFA8072,
  'sandyBrown': 0xF4A460,
  'seaGreen': 0x2E8B57,
  'seaShell': 0xFFF5EE,
  'sienna': 0xA0522D,
  'silver': 0xC0C0C0,
  'skyBlue': 0x87CEEB,
  'slateBlue': 0x6A5ACD,
  'slateGray': 0x708090,
  'slateGrey': 0x708090,
  'snow': 0xFFFAFA,
  'springGreen': 0x00FF7F,
  'steelBlue': 0x4682B4,
  'tan': 0xD2B48C,
  'teal': 0x008080,
  'thistle': 0xD8BFD8,
  'tomato': 0xFF6347,
  'turquoise': 0x40E0D0,
  'violet': 0xEE82EE,
  'wheat': 0xF5DEB3,
  'white': 0xFFFFFF,
  'whiteSmoke': 0xF5F5F5,
  'yellow': 0xFFFF00,
  'yellowGreen': 0x9ACD32,
  'dkBlue': 0x00008B,
  'dkCyan': 0x008B8B,
  'dkGoldenrod': 0xB8860B,
  'dkGray': 0xA9A9A9,
  'dkGrey': 0xA9A9A9,
  'dkGreen': 0x006400,
  'dkKhaki': 0xBDB76B,
  'dkMagenta': 0x8B008B,
  'dkOliveGreen': 0x556B2F,
  'dkOrange': 0xFF8C00,
  'dkOrchid': 0x9932CC,
  'dkRed': 0x8B0000,
  'dkSalmon': 0xE9967A,
  'dkSeaGreen': 0x8FBC8F,
  'dkSlateBlue': 0x483D8B,
  'dkSlateGray': 0x2F4F4F,
  'dkSlateGrey': 0x2F4F4F,
  'dkTurquoise': 0x00CED1,
  'dkViolet': 0x9400D3,
  'ltBlue': 0xADD8E6,
  'ltCoral': 0xF08080,
  'ltCyan': 0xE0FFFF,
  'ltGoldenrodYellow': 0xFAFAD2,
  'ltGray': 0xD3D3D3,
  'ltGrey': 0xD3D3D3,
  'ltGreen': 0x90EE90,
  'ltPink': 0xFFB6C1,
  'ltSalmon': 0xFFA07A,
  'ltSeaGreen': 0x20B2AA,
  'ltSkyBlue': 0x87CEFA,
  'ltSlateGray': 0x778899,
  'ltSlateGrey': 0x778899,
  'ltSteelBlue': 0xB0C4DE,
  'ltYellow': 0xFFFFE0,
};

// ─────────────────────────────────────────────────────────────────────────────
// Preenchimento, linha e efeitos
// ─────────────────────────────────────────────────────────────────────────────

/// Resolve uma imagem referenciada por r:embed.
typedef BlipResolver = ({Uint8List bytes, String? mime})? Function(String rId);

const _fillTags = {
  'noFill',
  'solidFill',
  'gradFill',
  'pattFill',
  'blipFill',
  'grpFill',
};

/// Lê o primeiro preenchimento DrawingML entre os filhos de [parent].
ShapeFill? parseFill(
  XmlElement? parent,
  ColorResolver cr, {
  BlipResolver? blip,
  ShapeFill? groupFill,
}) {
  if (parent == null) return null;
  for (final el in parent.elementChildren) {
    if (!_fillTags.contains(el.localName)) continue;
    return parseFillElement(el, cr, blip: blip, groupFill: groupFill);
  }
  return null;
}

ShapeFill? parseFillElement(
  XmlElement el,
  ColorResolver cr, {
  BlipResolver? blip,
  ShapeFill? groupFill,
}) {
  switch (el.localName) {
    case 'noFill':
      return NoFill();
    case 'grpFill':
      return groupFill ?? NoFill();
    case 'solidFill':
      final c = cr.resolveColorElement(el);
      return c != null ? SolidFill(c) : null;
    case 'gradFill':
      return parseGradient(el, cr);
    case 'pattFill':
      final fg =
          cr.resolveColorElement(el.child('fgClr')) ?? const Color(0xFF000000);
      final bg =
          cr.resolveColorElement(el.child('bgClr')) ?? const Color(0xFFFFFFFF);
      return PatternFill(
        foreground: fg,
        background: bg,
        preset: el.attr('prst') ?? 'pct5',
      );
    case 'blipFill':
      final b = el.child('blip');
      final rid = b == null ? null : embedId(b);
      final img = rid == null ? null : blip?.call(rid);
      if (img == null) return null;
      final tile = el.child('tile');
      final stretch = el.child('stretch');
      var alpha = 1.0;
      final amf = b?.child('alphaModFix');
      if (amf != null) {
        alpha =
            (int.tryParse(amf.attr('amt') ?? '100000') ?? 100000) / 100000.0;
      }
      return ImageFill(
        bytes: img.bytes,
        mimeType: img.mime,
        crop: parseRelRect(el.child('srcRect')),
        tile: tile != null,
        tileScaleX: (attrDouble(tile, 'sx') ?? 100000) / 100000.0,
        tileScaleY: (attrDouble(tile, 'sy') ?? 100000) / 100000.0,
        tileOffsetXEmu: attrDouble(tile, 'tx') ?? 0,
        tileOffsetYEmu: attrDouble(tile, 'ty') ?? 0,
        stretchRect: parseRelRect(stretch?.child('fillRect')),
        alpha: alpha,
      );
  }
  return null;
}

String? embedId(XmlElement blip) =>
    blip.attributes.where((a) => a.localName == 'embed').firstOrNull?.value;

/// Retângulo relativo (l,t,r,b em 1/100000) → frações.
RelativeRect? parseRelRect(XmlElement? el) {
  if (el == null) return null;
  double v(String n) => (double.tryParse(el.attr(n) ?? '0') ?? 0) / 100000.0;
  final r = RelativeRect.fromLTRB(v('l'), v('t'), v('r'), v('b'));
  if (r.left == 0 && r.top == 0 && r.right == 0 && r.bottom == 0) return null;
  return r;
}

GradientFill? parseGradient(XmlElement grad, ColorResolver cr) {
  final gsLst = grad.child('gsLst');
  if (gsLst == null) return null;
  final stops = <GradientStop>[];
  for (final gs in gsLst.children_('gs')) {
    final pos = (int.tryParse(gs.attr('pos') ?? '0') ?? 0) / 100000.0;
    final c = cr.resolveColorElement(gs);
    if (c != null) stops.add(GradientStop(color: c, position: pos));
  }
  if (stops.isEmpty) return null;
  stops.sort((a, b) => a.position.compareTo(b.position));
  final lin = grad.child('lin');
  final path = grad.child('path');
  return GradientFill(
    stops: stops,
    angleDeg: (int.tryParse(lin?.attr('ang') ?? '0') ?? 0) / 60000.0,
    kind: path?.attr('path') ?? 'linear',
    fillToRect: parseRelRect(path?.child('fillToRect')),
    scaled: attrBool(lin, 'scaled') ?? false,
    rotateWithShape: attrBool(grad, 'rotWithShape') ?? true,
  );
}

/// Lê a:ln. Retorna `null` para "sem linha" (a:noFill) ou quando não há cor.
/// [base] permite herdar atributos (largura, traço) de um estilo do tema.
ShapeLine? parseLine(
  XmlElement? ln,
  ColorResolver cr, {
  ShapeLine? base,
}) {
  if (ln == null) return base;
  if (ln.child('noFill') != null) return null;
  Color? color = base?.color;
  GradientFill? gradient = base?.gradient;
  final solid = ln.child('solidFill');
  final grad = ln.child('gradFill');
  final patt = ln.child('pattFill');
  if (solid != null) {
    color = cr.resolveColorElement(solid);
    gradient = null;
  } else if (grad != null) {
    gradient = parseGradient(grad, cr);
    color = gradient?.stops.first.color;
  } else if (patt != null) {
    color = cr.resolveColorElement(patt.child('fgClr'));
    gradient = null;
  }
  final wAttr = ln.attr('w');
  final widthPt = wAttr != null
      ? (int.tryParse(wAttr) ?? 12700) / 12700.0
      : (base?.widthPt ?? 0.75);
  final prstDash = ln.child('prstDash')?.attr('val');
  final custDash = ln.child('custDash');
  List<double> customDash = base?.customDash ?? const [];
  if (custDash != null) {
    customDash = [];
    for (final ds in custDash.children_('ds')) {
      customDash.add((double.tryParse(ds.attr('d') ?? '100000') ?? 0) / 100000);
      customDash
          .add((double.tryParse(ds.attr('sp') ?? '100000') ?? 0) / 100000);
    }
  }
  String join = base?.join ?? 'round';
  if (ln.child('round') != null) join = 'round';
  if (ln.child('bevel') != null) join = 'bevel';
  if (ln.child('miter') != null) join = 'miter';
  LineEnd? end(String tag, LineEnd? fallback) {
    final e = ln.child(tag);
    if (e == null) return fallback;
    final type = e.attr('type') ?? 'none';
    if (type == 'none') return null;
    return LineEnd(
      type: type,
      width: e.attr('w') ?? 'med',
      length: e.attr('len') ?? 'med',
    );
  }

  if (color == null && gradient == null) return null;
  return ShapeLine(
    color: color,
    widthPt: widthPt,
    dash: prstDash ?? (custDash != null ? 'custom' : (base?.dash ?? 'solid')),
    customDash: customDash,
    cap: ln.attr('cap') ?? base?.cap ?? 'flat',
    join: join,
    compound: ln.attr('cmpd') ?? base?.compound ?? 'sng',
    headEnd: end('headEnd', base?.headEnd),
    tailEnd: end('tailEnd', base?.tailEnd),
    gradient: gradient,
  );
}

/// Lê a:effectLst (sombras, brilho, bordas suaves, reflexo).
ShapeEffects? parseEffects(XmlElement? effectLst, ColorResolver cr) {
  if (effectLst == null) return null;
  ShadowEffect? shadow(XmlElement? e, {bool inner = false}) {
    if (e == null) return null;
    final color = cr.resolveColorElement(e) ?? const Color(0x80000000);
    return ShadowEffect(
      color: color,
      blurEmu: attrDouble(e, 'blurRad') ?? 0,
      distEmu: attrDouble(e, 'dist') ?? 0,
      dirDeg: (attrDouble(e, 'dir') ?? 0) / 60000.0,
      scaleX: (attrDouble(e, 'sx') ?? 100000) / 100000.0,
      scaleY: (attrDouble(e, 'sy') ?? 100000) / 100000.0,
      inner: inner,
    );
  }

  var outer = shadow(effectLst.child('outerShdw'));
  final prst = effectLst.child('prstShdw');
  if (outer == null && prst != null) {
    outer = ShadowEffect(
      color: cr.resolveColorElement(prst) ?? const Color(0x80000000),
      distEmu: attrDouble(prst, 'dist') ?? 38100,
      dirDeg: (attrDouble(prst, 'dir') ?? 2700000) / 60000.0,
    );
  }
  final glowEl = effectLst.child('glow');
  final soft = effectLst.child('softEdge');
  final refl = effectLst.child('reflection');
  final effects = ShapeEffects(
    outerShadow: outer,
    innerShadow: shadow(effectLst.child('innerShdw'), inner: true),
    glow: glowEl == null
        ? null
        : GlowEffect(
            color: cr.resolveColorElement(glowEl) ?? const Color(0x80FFFF00),
            radiusEmu: attrDouble(glowEl, 'rad') ?? 0,
          ),
    softEdgeEmu: attrDouble(soft, 'rad') ?? 0,
    reflection: refl == null
        ? null
        : ReflectionEffect(
            blurEmu: attrDouble(refl, 'blurRad') ?? 0,
            startAlpha: (attrDouble(refl, 'stA') ?? 100000) / 100000.0,
            endAlpha: (attrDouble(refl, 'endA') ?? 0) / 100000.0,
            endPos: (attrDouble(refl, 'endPos') ?? 100000) / 100000.0,
            distEmu: attrDouble(refl, 'dist') ?? 0,
          ),
  );
  return effects.isEmpty ? null : effects;
}
