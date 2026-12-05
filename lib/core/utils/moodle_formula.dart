import 'dart:math' as math;

/// Evaluates the formulas of Moodle "calculated" questions.
///
/// Same language as Moodle (qtype_calculated, which hands the formula to PHP
/// after checking it): numbers, `{name}` placeholders, `+ - * / %`, `**`
/// (power), parentheses and the functions Moodle allows: abs, acos, acosh,
/// asin, asinh, atan, atan2, atanh, ceil, cos, cosh, deg2rad, exp, expm1,
/// floor, fmod, log (natural, or log(x, base)), log10, log1p, max, min, pi,
/// pow, rad2deg, round, sin, sinh, sqrt, tan, tanh.
class MoodleFormula {
  MoodleFormula._(this._source, this._variables);

  final String _source;
  final Map<String, double> _variables;
  int _at = 0;

  /// Throws [FormatException] for a formula Moodle would reject or that uses
  /// a placeholder missing from [variables].
  static double evaluate(String formula, Map<String, double> variables) {
    final parser = MoodleFormula._(formula, variables);
    final value = parser._expression();
    parser._skipSpaces();
    if (parser._at != formula.length) {
      throw FormatException('Fórmula inválida: $formula');
    }
    return value;
  }

  void _skipSpaces() {
    while (_at < _source.length && _source[_at].trim().isEmpty) {
      _at++;
    }
  }

  bool _take(String token) {
    _skipSpaces();
    if (_source.startsWith(token, _at)) {
      _at += token.length;
      return true;
    }
    return false;
  }

  double _expression() {
    var value = _term();
    while (true) {
      if (_take('+')) {
        value += _term();
      } else if (_take('-')) {
        value -= _term();
      } else {
        return value;
      }
    }
  }

  double _term() {
    var value = _power();
    while (true) {
      _skipSpaces();
      if (_source.startsWith('**', _at)) return value;
      if (_take('*')) {
        value *= _power();
      } else if (_take('/')) {
        value /= _power();
      } else if (_take('%')) {
        // PHP's % works on integers.
        final divisor = _power().truncate();
        value = (value.truncate() % divisor).toDouble();
      } else {
        return value;
      }
    }
  }

  double _power() {
    final base = _unary();
    if (_take('**')) return math.pow(base, _power()).toDouble();
    return base;
  }

  double _unary() {
    if (_take('-')) return -_unary();
    if (_take('+')) return _unary();
    return _primary();
  }

  double _primary() {
    _skipSpaces();
    if (_take('(')) {
      final value = _expression();
      if (!_take(')')) throw FormatException('Falta ")" em $_source');
      return value;
    }
    if (_take('{')) {
      final end = _source.indexOf('}', _at);
      if (end < 0) throw FormatException('Falta "}" em $_source');
      final name = _source.substring(_at, end).trim();
      _at = end + 1;
      final value = _variables[name];
      if (value == null) {
        throw FormatException(
            'Variável {$name} sem valor no conjunto de dados.');
      }
      return value;
    }
    final number =
        RegExp(r'(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?').matchAsPrefix(_source, _at);
    if (number != null) {
      _at = number.end;
      return double.parse(number[0]!);
    }
    final name = RegExp(r'[a-z_][a-z0-9_]*').matchAsPrefix(_source, _at);
    if (name != null) {
      _at = name.end;
      if (!_take('(')) throw FormatException('Função sem "(": ${name[0]}');
      final arguments = <double>[];
      if (!_take(')')) {
        do {
          arguments.add(_expression());
        } while (_take(','));
        if (!_take(')')) throw FormatException('Falta ")" em $_source');
      }
      return _call(name[0]!, arguments);
    }
    throw FormatException('Fórmula inválida: $_source');
  }

  static double _call(String name, List<double> a) {
    double one() {
      if (a.length != 1) throw FormatException('$name espera 1 argumento.');
      return a.first;
    }

    double two() {
      if (a.length != 2) throw FormatException('$name espera 2 argumentos.');
      return a.first;
    }

    double log(double x) => math.log(x);
    return switch (name) {
      'abs' => one().abs(),
      'acos' => math.acos(one()),
      'acosh' => log(one() + math.sqrt(a[0] * a[0] - 1)),
      'asin' => math.asin(one()),
      'asinh' => log(one() + math.sqrt(a[0] * a[0] + 1)),
      'atan' => math.atan(one()),
      'atan2' => math.atan2(two(), a[1]),
      'atanh' => 0.5 * log((1 + one()) / (1 - a[0])),
      'ceil' => one().ceilToDouble(),
      'cos' => math.cos(one()),
      'cosh' => (math.exp(one()) + math.exp(-a[0])) / 2,
      'deg2rad' => one() * math.pi / 180,
      'exp' => math.exp(one()),
      'expm1' => math.exp(one()) - 1,
      'floor' => one().floorToDouble(),
      'fmod' => two().remainder(a[1]),
      'log' => a.length == 2 ? log(a[0]) / log(a[1]) : log(one()),
      'log10' => log(one()) / math.ln10,
      'log1p' => log(1 + one()),
      'max' when a.isNotEmpty => a.reduce(math.max),
      'min' when a.isNotEmpty => a.reduce(math.min),
      'pi' when a.isEmpty => math.pi,
      'pow' => math.pow(two(), a[1]).toDouble(),
      'rad2deg' => one() * 180 / math.pi,
      'round' => a.length == 2
          ? (a[0] * math.pow(10, a[1])).roundToDouble() / math.pow(10, a[1])
          : one().roundToDouble(),
      'sin' => math.sin(one()),
      'sinh' => (math.exp(one()) - math.exp(-a[0])) / 2,
      'sqrt' => math.sqrt(one()),
      'tan' => math.tan(one()),
      'tanh' => (math.exp(2 * one()) - 1) / (math.exp(2 * a[0]) + 1),
      _ => throw FormatException('Função não permitida pelo Moodle: $name'),
    };
  }

  /// Formats a computed value the way Moodle shows dataset values and
  /// `{=...}` results: no trailing zeros, no exponent for usual magnitudes.
  static String format(double value) {
    if (value.isNaN || value.isInfinite) return '$value';
    if (value == value.roundToDouble() && value.abs() < 1e15) {
      return value.toInt().toString();
    }
    var text = value.toStringAsPrecision(12);
    if (text.contains('e')) return text;
    if (text.contains('.')) {
      text = text
          .replaceFirst(RegExp(r'0+$'), '')
          .replaceFirst(RegExp(r'\.$'), '');
    }
    return text;
  }
}
