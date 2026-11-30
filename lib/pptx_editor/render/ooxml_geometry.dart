import 'dart:math' as math;
import 'dart:ui';

import 'package:xml/xml.dart';

import 'preset_shapes_data.dart';

/// Um sub-caminho de uma geometria DrawingML.
class GeometryPath {
  final Path path;

  /// norm, none, lighten, lightenLess, darken, darkenLess.
  final String fill;
  final bool stroke;
  const GeometryPath(this.path, {this.fill = 'norm', this.stroke = true});
}

class GeometryResult {
  final List<GeometryPath> paths;

  /// Retângulo de texto da forma (a:rect) em pixels.
  final Rect? textRect;
  const GeometryResult(this.paths, this.textRect);

  /// União de todos os caminhos (para recorte, sombras, etc.).
  Path get outline {
    final p = Path()..fillType = PathFillType.evenOdd;
    for (final gp in paths) {
      if (gp.fill != 'none') p.addPath(gp.path, Offset.zero);
    }
    return p;
  }

  bool get hasFill => paths.any((p) => p.fill != 'none');
}

/// Avalia geometrias DrawingML (formas predefinidas e personalizadas)
/// exatamente como descritas na especificação ECMA-376: guias com fórmulas
/// (`*/`, `+-`, `at2`, `pin`…) e comandos de caminho (moveTo, lnTo, arcTo,
/// quadBezTo, cubicBezTo, close).
class OoxmlGeometry {
  OoxmlGeometry._();

  static Map<String, XmlElement>? _presets;

  static Map<String, XmlElement> get _presetMap {
    final cached = _presets;
    if (cached != null) return cached;
    final doc = XmlDocument.parse(presetShapeDefinitionsXml);
    final map = <String, XmlElement>{};
    for (final el in doc.rootElement.children.whereType<XmlElement>()) {
      map[el.name.local] = el;
    }
    return _presets = map;
  }

  static bool hasPreset(String name) => _presetMap.containsKey(name);

  static List<String> get presetNames =>
      _presetMap.keys.toList(growable: false)..sort();

  /// Geometria de uma forma predefinida.
  ///
  /// [sizeEmu] é o tamanho real da forma em EMU (as fórmulas usam essa
  /// escala) e [scale] converte EMU em pixels.
  static GeometryResult? preset(
    String name,
    Size sizeEmu,
    double scale, {
    Map<String, double> adjust = const {},
  }) {
    final def = _presetMap[name];
    if (def == null) return null;
    return _evaluate(def, sizeEmu, scale, adjust);
  }

  /// Geometria personalizada (`a:custGeom`, XML do próprio elemento).
  static final Map<String, XmlElement> _customCache = {};

  static GeometryResult? custom(String xml, Size sizeEmu, double scale) {
    XmlElement? el = _customCache[xml];
    if (el == null) {
      try {
        el = XmlDocument.parse(xml).rootElement;
      } catch (_) {
        return null;
      }
      if (_customCache.length > 400) _customCache.clear();
      _customCache[xml] = el;
    }
    return _evaluate(el, sizeEmu, scale, const {});
  }

  static GeometryResult _evaluate(
    XmlElement def,
    Size sizeEmu,
    double scale,
    Map<String, double> adjust,
  ) {
    final w = sizeEmu.width;
    final h = sizeEmu.height;
    final vars = <String, double>{
      'w': w,
      'h': h,
      'l': 0,
      't': 0,
      'r': w,
      'b': h,
      'hc': w / 2,
      'vc': h / 2,
      'wd2': w / 2,
      'wd3': w / 3,
      'wd4': w / 4,
      'wd5': w / 5,
      'wd6': w / 6,
      'wd8': w / 8,
      'wd10': w / 10,
      'wd12': w / 12,
      'wd32': w / 32,
      'hd2': h / 2,
      'hd3': h / 3,
      'hd4': h / 4,
      'hd5': h / 5,
      'hd6': h / 6,
      'hd8': h / 8,
      'hd10': h / 10,
      'hd12': h / 12,
      'hd32': h / 32,
      'ss': math.min(w, h),
      'ls': math.max(w, h),
      'cd2': 10800000,
      'cd4': 5400000,
      'cd8': 2700000,
      '3cd4': 16200000,
      '3cd8': 8100000,
      '5cd8': 13500000,
      '7cd8': 18900000,
    };
    final ss = vars['ss']!;
    vars['ssd2'] = ss / 2;
    vars['ssd4'] = ss / 4;
    vars['ssd6'] = ss / 6;
    vars['ssd8'] = ss / 8;
    vars['ssd16'] = ss / 16;
    vars['ssd32'] = ss / 32;

    XmlElement? child(String name) => def.children
        .whereType<XmlElement>()
        .where((e) => e.name.local == name)
        .firstOrNull;

    // Ajustes (avLst) com sobrescritas do arquivo.
    final av = child('avLst');
    if (av != null) {
      for (final gd in av.children.whereType<XmlElement>()) {
        final name = gd.getAttribute('name');
        if (name == null) continue;
        vars[name] = _formula(gd.getAttribute('fmla') ?? 'val 0', vars);
      }
    }
    for (final e in adjust.entries) {
      vars[e.key] = e.value;
    }
    // Alias comum: arquivos com "adj" para formas com um único "adj1" e
    // vice-versa.
    if (adjust.containsKey('adj') && !adjust.containsKey('adj1')) {
      if (vars.containsKey('adj1')) vars['adj1'] = adjust['adj']!;
    }

    final gdLst = child('gdLst');
    if (gdLst != null) {
      for (final gd in gdLst.children.whereType<XmlElement>()) {
        final name = gd.getAttribute('name');
        if (name == null) continue;
        vars[name] = _formula(gd.getAttribute('fmla') ?? 'val 0', vars);
      }
    }

    double v(String? token) => _operand(token ?? '0', vars);

    final paths = <GeometryPath>[];
    final pathLst = child('pathLst');
    if (pathLst != null) {
      for (final p in pathLst.children.whereType<XmlElement>()) {
        if (p.name.local != 'path') continue;
        final pw = double.tryParse(p.getAttribute('w') ?? '');
        final ph = double.tryParse(p.getAttribute('h') ?? '');
        final sx = (pw != null && pw > 0) ? w / pw * scale : scale;
        final sy = (ph != null && ph > 0) ? h / ph * scale : scale;
        final path = Path()..fillType = PathFillType.evenOdd;
        var cur = Offset.zero;
        var start = Offset.zero;

        Offset pt(XmlElement ptEl) => Offset(
            v(ptEl.getAttribute('x')) * sx, v(ptEl.getAttribute('y')) * sy);

        List<Offset> pts(XmlElement cmd) => cmd.children
            .whereType<XmlElement>()
            .where((e) => e.name.local == 'pt')
            .map(pt)
            .toList();

        for (final cmd in p.children.whereType<XmlElement>()) {
          switch (cmd.name.local) {
            case 'moveTo':
              final list = pts(cmd);
              if (list.isEmpty) break;
              cur = start = list.first;
              path.moveTo(cur.dx, cur.dy);
            case 'lnTo':
              final list = pts(cmd);
              if (list.isEmpty) break;
              cur = list.first;
              path.lineTo(cur.dx, cur.dy);
            case 'quadBezTo':
              final list = pts(cmd);
              if (list.length < 2) break;
              path.quadraticBezierTo(
                  list[0].dx, list[0].dy, list[1].dx, list[1].dy);
              cur = list[1];
            case 'cubicBezTo':
              final list = pts(cmd);
              if (list.length < 3) break;
              path.cubicTo(list[0].dx, list[0].dy, list[1].dx, list[1].dy,
                  list[2].dx, list[2].dy);
              cur = list[2];
            case 'arcTo':
              final rx = v(cmd.getAttribute('wR')) * sx;
              final ry = v(cmd.getAttribute('hR')) * sy;
              final stAng = v(cmd.getAttribute('stAng')) / 60000.0;
              final swAng = v(cmd.getAttribute('swAng')) / 60000.0;
              cur = _arcTo(path, cur, rx, ry, stAng, swAng);
            case 'close':
              path.close();
              cur = start;
          }
        }
        paths.add(GeometryPath(
          path,
          fill: p.getAttribute('fill') ?? 'norm',
          stroke: p.getAttribute('stroke') != 'false' &&
              p.getAttribute('stroke') != '0',
        ));
      }
    }

    Rect? textRect;
    final rect = child('rect');
    if (rect != null) {
      textRect = Rect.fromLTRB(
        v(rect.getAttribute('l')) * scale,
        v(rect.getAttribute('t')) * scale,
        v(rect.getAttribute('r')) * scale,
        v(rect.getAttribute('b')) * scale,
      );
    }
    return GeometryResult(paths, textRect);
  }

  /// Arco elíptico DrawingML: ângulos visuais (não paramétricos) a partir
  /// do ponto atual.
  static Offset _arcTo(
    Path path,
    Offset cur,
    double rx,
    double ry,
    double stAngDeg,
    double swAngDeg,
  ) {
    if (rx <= 0 || ry <= 0) {
      return cur;
    }
    double param(double deg) {
      final a = deg * math.pi / 180;
      return math.atan2(rx * math.sin(a), ry * math.cos(a));
    }

    final tS = param(stAngDeg);
    double sweep;
    if (swAngDeg.abs() >= 360) {
      sweep = swAngDeg.sign * 2 * math.pi;
    } else {
      final tE = param(stAngDeg + swAngDeg);
      sweep = tE - tS;
      if (swAngDeg > 0 && sweep < 0) sweep += 2 * math.pi;
      if (swAngDeg < 0 && sweep > 0) sweep -= 2 * math.pi;
      if (swAngDeg == 0) sweep = 0;
    }
    final center = Offset(
      cur.dx - rx * math.cos(tS),
      cur.dy - ry * math.sin(tS),
    );
    final oval = Rect.fromCenter(center: center, width: rx * 2, height: ry * 2);
    if (sweep.abs() >= 2 * math.pi - 1e-9) {
      final half = sweep / 2;
      path.arcTo(oval, tS, half, false);
      path.arcTo(oval, tS + half, half, false);
    } else if (sweep != 0) {
      path.arcTo(oval, tS, sweep, false);
    }
    final tEnd = tS + sweep;
    return Offset(
      center.dx + rx * math.cos(tEnd),
      center.dy + ry * math.sin(tEnd),
    );
  }

  static double _operand(String token, Map<String, double> vars) {
    final known = vars[token];
    if (known != null) return known;
    return double.tryParse(token) ?? 0;
  }

  static double _formula(String fmla, Map<String, double> vars) {
    final parts = fmla.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) return 0;
    double a(int i) => i < parts.length ? _operand(parts[i], vars) : 0;
    double rad(double ang60k) => ang60k / 60000.0 * math.pi / 180.0;
    double toAng(double radians) => radians * 180.0 / math.pi * 60000.0;
    switch (parts[0]) {
      case 'val':
        return a(1);
      case '*/':
        final z = a(3);
        return z == 0 ? 0 : a(1) * a(2) / z;
      case '+-':
        return a(1) + a(2) - a(3);
      case '+/':
        final z = a(3);
        return z == 0 ? 0 : (a(1) + a(2)) / z;
      case '?:':
        return a(1) > 0 ? a(2) : a(3);
      case 'abs':
        return a(1).abs();
      case 'at2':
        return toAng(math.atan2(a(2), a(1)));
      case 'cat2':
        return a(1) * math.cos(math.atan2(a(3), a(2)));
      case 'sat2':
        return a(1) * math.sin(math.atan2(a(3), a(2)));
      case 'cos':
        return a(1) * math.cos(rad(a(2)));
      case 'sin':
        return a(1) * math.sin(rad(a(2)));
      case 'tan':
        return a(1) * math.tan(rad(a(2)));
      case 'max':
        return math.max(a(1), a(2));
      case 'min':
        return math.min(a(1), a(2));
      case 'mod':
        return math.sqrt(a(1) * a(1) + a(2) * a(2) + a(3) * a(3));
      case 'pin':
        final x = a(1), y = a(2), z = a(3);
        return y < x ? x : (y > z ? z : y);
      case 'sqrt':
        return math.sqrt(math.max(0, a(1)));
      default:
        return _operand(parts[0], vars);
    }
  }
}
