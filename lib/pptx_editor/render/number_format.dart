/// Formatação de números e datas no estilo do Excel/PowerPoint.
class NumberFormatConfig {
  /// O PowerPoint usa a localidade do sistema (pt-BR por padrão aqui).
  static String decimalSeparator = ',';
  static String groupSeparator = '.';
  static const months = [
    'jan',
    'fev',
    'mar',
    'abr',
    'mai',
    'jun',
    'jul',
    'ago',
    'set',
    'out',
    'nov',
    'dez',
  ];
  static const monthNames = [
    'janeiro',
    'fevereiro',
    'março',
    'abril',
    'maio',
    'junho',
    'julho',
    'agosto',
    'setembro',
    'outubro',
    'novembro',
    'dezembro',
  ];
}

bool isDateFormat(String? fmt) {
  if (fmt == null) return false;
  final f = fmt
      .replaceAll(RegExp(r'"[^"]*"'), '')
      .replaceAll(RegExp(r'\[[^\]]*\]'), '')
      .toLowerCase();
  if (f.contains('0') || f.contains('#')) return false;
  return f.contains('d') ||
      f.contains('y') ||
      f.contains('mmm') ||
      (f.contains('m') && (f.contains('/') || f.contains('-')));
}

/// Formata um número serial do Excel como data.
String formatExcelDate(double serial, String fmt) {
  final date = DateTime(1899, 12, 30).add(
    Duration(milliseconds: (serial * 86400000).round()),
  );
  final f = fmt.replaceAll(RegExp(r'\[[^\]]*\]'), '').replaceAll('\\', '');
  final out = StringBuffer();
  String two(int v) => v.toString().padLeft(2, '0');
  var i = 0;
  while (i < f.length) {
    final ch = f[i];
    if (ch == '"') {
      final end = f.indexOf('"', i + 1);
      out.write(f.substring(i + 1, end < 0 ? f.length : end));
      i = end < 0 ? f.length : end + 1;
      continue;
    }
    var j = i;
    while (j < f.length && f[j].toLowerCase() == ch.toLowerCase()) {
      j++;
    }
    final n = j - i;
    switch (ch.toLowerCase()) {
      case 'y':
        out.write(n <= 2 ? two(date.year % 100) : '${date.year}');
      case 'm':
        out.write(switch (n) {
          1 => '${date.month}',
          2 => two(date.month),
          3 => NumberFormatConfig.months[date.month - 1],
          _ => NumberFormatConfig.monthNames[date.month - 1],
        });
      case 'd':
        out.write(n == 1 ? '${date.day}' : two(date.day));
      default:
        out.write(f.substring(i, j));
    }
    i = j;
  }
  return out.toString();
}

/// Formato de data curta do sistema (o formato interno 14 do Excel,
/// gravado como "m/d/yyyy", é exibido conforme a localidade).
String shortDatePattern = 'dd/mm/yyyy';

String formatExcelNumber(double v, String? fmt) {
  if (isDateFormat(fmt)) {
    final f = fmt!.trim();
    if (f == 'm/d/yyyy' || f == 'm/d/yy' || f == 'mm-dd-yy') {
      return formatExcelDate(v, shortDatePattern);
    }
    return formatExcelDate(v, f);
  }
  final f = (fmt ?? 'General').trim();
  String group(String intPart) {
    final neg = intPart.startsWith('-');
    final digits = neg ? intPart.substring(1) : intPart;
    final sb = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) {
        sb.write(NumberFormatConfig.groupSeparator);
      }
      sb.write(digits[i]);
    }
    return (neg ? '-' : '') + sb.toString();
  }

  String fixed(double x, int decimals, bool grouping) {
    final s = x.toStringAsFixed(decimals);
    final parts = s.split('.');
    final ip = grouping ? group(parts[0]) : parts[0];
    return parts.length > 1
        ? '$ip${NumberFormatConfig.decimalSeparator}${parts[1]}'
        : ip;
  }

  if (f.isEmpty || f == 'General' || f == 'Geral') {
    if (v == v.roundToDouble() && v.abs() < 1e15) {
      return fixed(v, 0, false);
    }
    var s = v.toStringAsPrecision(10);
    if (s.contains('e')) return s;
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    }
    return s.replaceAll('.', NumberFormatConfig.decimalSeparator);
  }
  // Seções: positivo;negativo;zero — usa a primeira.
  final section = f.split(';').first;
  final percent = section.contains('%');
  final x = percent ? v * 100 : v;
  final numPart = RegExp(r'[#0,]*0(?:\.0+)?|[#0,]+').firstMatch(section);
  var decimals = 0;
  var grouping = false;
  if (numPart != null) {
    final np = numPart.group(0)!;
    final dot = np.indexOf('.');
    decimals = dot >= 0 ? np.length - dot - 1 : 0;
    grouping = np.contains(',');
  }
  final number = fixed(x, decimals, grouping);
  var prefix = '';
  var suffix = percent ? '%' : '';
  if (numPart != null) {
    prefix = section.substring(0, numPart.start);
    final rest = section.substring(numPart.end).replaceAll('%', '');
    suffix = rest + suffix;
  }
  String clean(String s) => s
      .replaceAll(RegExp(r'\[[^\]]*\]'), '')
      .replaceAll('"', '')
      .replaceAll('\\', '')
      .replaceAll('_-', ' ')
      .replaceAll('*', '');
  return '${clean(prefix)}$number${clean(suffix)}'.trim();
}
