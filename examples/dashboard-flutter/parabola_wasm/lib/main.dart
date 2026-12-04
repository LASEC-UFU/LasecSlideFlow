// Dashboard Flutter Web para o LasecSlideFlow, compilado para WebAssembly.
//
//   flutter build web --wasm --no-web-resources-cdn
//   dart run tool/pack_dashboard.dart <este projeto>/build/web --flutter
//
// Roda sem rede: a fonte vai no pacote e nada é buscado fora dele.
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:web/web.dart' as web;

/// Verdadeiro quando este código foi compilado pelo dart2wasm.
const bool runningOnWasm = bool.fromEnvironment('dart.tool.dart2wasm');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Cria a árvore de acessibilidade no DOM (leitores de tela e testes).
  SemanticsBinding.instance.ensureSemantics();
  runApp(const ParabolaApp());
}

class ParabolaApp extends StatelessWidget {
  const ParabolaApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Parábola',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          fontFamily: 'Roboto',
          colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF4FC3F7),
              brightness: Brightness.dark),
          scaffoldBackgroundColor: const Color(0xFF0F1A24),
        ),
        home: const ParabolaPage(),
      );
}

/// Ponte opcional com o LasecSlideFlow (`window.lazec`). Fora do host não
/// existe e a tela funciona igual, só sem guardar estado.
class LazecBridge {
  static JSObject? get _lazec {
    final value = globalContext['lazec'];
    return value.isA<JSObject>() ? value as JSObject : null;
  }

  static bool get available => _lazec != null;

  static Future<Map<String, Object?>> getState() async {
    final lazec = _lazec;
    if (lazec == null) return const {};
    final promise = lazec.callMethod<JSPromise<JSAny?>>('getState'.toJS);
    final result = await promise.toDart;
    final json = globalContext['JSON'] as JSObject;
    final text = json.callMethod<JSString>('stringify'.toJS, result).toDart;
    final decoded = jsonDecode(text);
    return decoded is Map ? Map<String, Object?>.from(decoded) : const {};
  }

  static Future<void> setState(Map<String, Object?> state) async {
    final lazec = _lazec;
    if (lazec == null) return;
    final json = globalContext['JSON'] as JSObject;
    final value = json.callMethod<JSAny?>('parse'.toJS, jsonEncode(state).toJS);
    await lazec
        .callMethod<JSPromise<JSAny?>>('setState'.toJS, value)
        .toDart;
  }
}

class Parabola {
  final double a, b, c;
  const Parabola(this.a, this.b, this.c);

  double at(double x) => a * x * x + b * x + c;
  double get delta => b * b - 4 * a * c;
  double get vertexX => -b / (2 * a);
  double get vertexY => at(vertexX);

  List<double> get roots {
    if (delta < 0) return const [];
    if (delta == 0) return [vertexX];
    final s = math.sqrt(delta);
    return [(-b - s) / (2 * a), (-b + s) / (2 * a)]..sort();
  }
}

String fmt(double v) {
  final rounded = (v * 100).round() / 100;
  final text = rounded == rounded.roundToDouble()
      ? rounded.toStringAsFixed(0)
      : rounded.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
  return (text == '-0' ? '0' : text).replaceAll('.', ',');
}

class ParabolaPage extends StatefulWidget {
  const ParabolaPage({super.key});
  @override
  State<ParabolaPage> createState() => _ParabolaPageState();
}

class _ParabolaPageState extends State<ParabolaPage> {
  double a = 1, b = -2, c = -3;
  int changes = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  Future<void> _restore() async {
    try {
      final state = await LazecBridge.getState();
      double? read(String key) =>
          state[key] is num ? (state[key] as num).toDouble() : null;
      if (!mounted) return;
      setState(() {
        a = read('a') ?? a;
        b = read('b') ?? b;
        c = read('c') ?? c;
      });
    } catch (_) {
      // Sem ponte: mantém os valores iniciais.
    }
    _publish();
  }

  void _change(void Function() update) {
    setState(() {
      update();
      if (a == 0) a = 0.5; // a = 0 não é parábola.
      changes++;
    });
    _publish();
    unawaited(LazecBridge.setState({'a': a, 'b': b, 'c': c})
        .catchError((Object _) {}));
  }

  /// Expõe o estado no DOM (atributo do body) para automação de testes.
  void _publish() {
    final p = Parabola(a, b, c);
    web.document.body?.setAttribute(
        'data-parabola',
        jsonEncode({
          'a': a,
          'b': b,
          'c': c,
          'roots': p.roots,
          'vertex': [p.vertexX, p.vertexY],
          'wasm': runningOnWasm,
          'bridge': LazecBridge.available,
          'changes': changes,
        }));
  }

  @override
  Widget build(BuildContext context) {
    final p = Parabola(a, b, c);
    final roots = p.roots;
    final theme = Theme.of(context);
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                child: Text('Função quadrática',
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.bold)),
              ),
              Chip(
                label: Text(runningOnWasm
                    ? 'WebAssembly (dart2wasm)'
                    : 'JavaScript (dart2js)'),
              ),
            ]),
            const SizedBox(height: 4),
            Text(
              'f(x) = ${fmt(a)}x² ${b < 0 ? '−' : '+'} ${fmt(b.abs())}x '
              '${c < 0 ? '−' : '+'} ${fmt(c.abs())}',
              style: theme.textTheme.titleLarge
                  ?.copyWith(color: const Color(0xFFFFB74D)),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 16, runSpacing: 8, children: [
              _Coefficient('a', a, 0.5, (d) => _change(() => a += d)),
              _Coefficient('b', b, 1, (d) => _change(() => b += d)),
              _Coefficient('c', c, 1, (d) => _change(() => c += d)),
            ]),
            const SizedBox(height: 12),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF172634),
                  border: Border.all(color: const Color(0xFF2D4356)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: CustomPaint(
                      painter: _GraphPainter(p), child: const SizedBox.expand()),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(children: [
              _Result('Δ', fmt(p.delta)),
              _Result(
                  'Raízes',
                  roots.isEmpty
                      ? 'nenhuma real'
                      : roots.map(fmt).join(' e ')),
              _Result('Vértice', '(${fmt(p.vertexX)}; ${fmt(p.vertexY)})'),
            ]),
          ],
        ),
      ),
    );
  }
}

class _Coefficient extends StatelessWidget {
  final String name;
  final double value;
  final double step;
  final ValueChanged<double> onChange;
  const _Coefficient(this.name, this.value, this.step, this.onChange);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFF172634),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: 'Diminuir $name',
            icon: const Icon(Icons.remove),
            onPressed: () => onChange(-step),
          ),
          SizedBox(
            width: 80,
            child: Text('$name = ${fmt(value)}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 18)),
          ),
          IconButton(
            tooltip: 'Aumentar $name',
            icon: const Icon(Icons.add),
            onPressed: () => onChange(step),
          ),
        ]),
      );
}

class _Result extends StatelessWidget {
  final String label, value;
  const _Result(this.label, this.value);

  @override
  Widget build(BuildContext context) => Expanded(
        child: Card(
          color: const Color(0xFF172634),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(color: Color(0xFF9FB3C3))),
              Text(value,
                  style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFFFFB74D))),
            ]),
          ),
        ),
      );
}

class _GraphPainter extends CustomPainter {
  final Parabola p;
  _GraphPainter(this.p);

  static const range = 10.0; // x e y em [-10, 10]

  @override
  void paint(Canvas canvas, Size size) {
    Offset map(double x, double y) => Offset(
        (x + range) / (2 * range) * size.width,
        size.height - (y + range) / (2 * range) * size.height);

    final grid = Paint()
      ..color = const Color(0xFF2D4356)
      ..strokeWidth = 1;
    for (var i = -range; i <= range; i += 2) {
      canvas.drawLine(map(i, -range), map(i, range), grid);
      canvas.drawLine(map(-range, i), map(range, i), grid);
    }
    final axis = Paint()
      ..color = const Color(0xFF9FB3C3)
      ..strokeWidth = 1.5;
    canvas.drawLine(map(-range, 0), map(range, 0), axis);
    canvas.drawLine(map(0, -range), map(0, range), axis);

    final path = Path();
    var started = false;
    for (var i = 0; i <= 400; i++) {
      final x = -range + i * (2 * range) / 400;
      final y = p.at(x).clamp(-range * 3, range * 3).toDouble();
      final point = map(x, y);
      started ? path.lineTo(point.dx, point.dy) : path.moveTo(point.dx, point.dy);
      started = true;
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF4FC3F7)
          ..strokeWidth = 3
          ..style = PaintingStyle.stroke);
    final dot = Paint()..color = const Color(0xFFFFB74D);
    for (final r in p.roots) {
      canvas.drawCircle(map(r, 0), 6, dot);
    }
    canvas.drawCircle(map(p.vertexX, p.vertexY), 6,
        Paint()..color = const Color(0xFFE57373));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GraphPainter old) =>
      old.p.a != p.a || old.p.b != p.b || old.p.c != p.c;
}
