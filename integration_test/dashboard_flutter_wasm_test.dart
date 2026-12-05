// A Flutter Web app compiled to WebAssembly (examples/dashboard-flutter),
// packed with tool/pack_dashboard.dart --flutter, running inside the real
// WebView2 dashboard host: offline, sandboxed, interactive, and through the
// PPTX import → save → reopen → player path.
// Run: flutter test -d windows integration_test/dashboard_flutter_wasm_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/dashboard_runtime_view.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/document_player.dart';

import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_packer.dart';

const _fixture = 'integration_test/fixtures/parabola-wasm.lazecdashboard';

Future<void> _settle(WidgetTester tester, bool Function() done,
    {int attempts = 100}) async {
  for (var i = 0; i < attempts && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Helpers over a live WebView running the Parábola example.
class _Page {
  _Page(this.tester, this.controller);
  final WidgetTester tester;
  final InAppWebViewController controller;

  Future<Object?> js(String source) =>
      controller.evaluateJavascript(source: source);

  Future<Object?> poll(String source, bool Function(Object?) ok,
      {int attempts = 150}) async {
    Object? value;
    for (var i = 0; i < attempts; i++) {
      value = await js(source);
      if (ok(value)) return value;
      await tester.pump(const Duration(milliseconds: 50));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return value;
  }

  Future<Map<String, Object?>> state({bool Function(Map)? until}) async {
    final raw = await poll('document.body?.getAttribute("data-parabola")', (v) {
      if (v is! String) return false;
      return until == null || until(jsonDecode(v) as Map);
    });
    expect(raw, isA<String>(), reason: 'the Flutter app never rendered');
    return Map<String, Object?>.from(jsonDecode(raw as String) as Map);
  }

  /// Taps a Flutter button through its accessibility (semantics) node.
  Future<void> tapButton(String label) async {
    final clicked = await poll('''
      (() => {
        const node = [...document.querySelectorAll('flt-semantics')]
          .find(e => e.getAttribute('aria-label') === ${jsonEncode(label)} ||
                     e.textContent === ${jsonEncode(label)});
        if (!node) return false;
        node.click();
        return true;
      })()
    ''', (v) => v == true);
    expect(clicked, isTrue, reason: 'button "$label" not found');
  }
}

Future<_Page> _open(WidgetTester tester, Widget host,
    Completer<InAppWebViewController> ready) async {
  await tester.pumpWidget(host);
  await _settle(tester, () => ready.isCompleted);
  final controller = await ready.future.timeout(const Duration(seconds: 20));
  return _Page(tester, controller);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late bool webView;
  setUpAll(
      () async => webView = await DashboardRuntimeView.isRuntimeAvailable());

  testWidgets('the Flutter WASM app runs, offline, and is interactive',
      (tester) async {
    if (!webView) return markTestSkipped('WebView2 Runtime not available.');
    final package = DashboardPackage.decode(
        Uint8List.fromList(await File(_fixture).readAsBytes()));
    expect(package.allowsWebAssembly, isTrue);
    final ready = Completer<InAppWebViewController>();
    final page = await _open(
        tester,
        MaterialApp(
          home: DashboardRuntimeView(
            package: package,
            onControllerAvailable: (c) {
              if (!ready.isCompleted) ready.complete(c);
            },
          ),
        ),
        ready);

    final initial = await page.state();
    expect(initial['wasm'], isTrue,
        reason: 'must run the dart2wasm build, not the JS fallback');
    expect(initial['bridge'], isTrue, reason: 'window.lazec is injected');
    expect(initial['roots'], [-1.0, 3.0]);
    expect(initial['vertex'], [1.0, -4.0]);
    // No cross-origin isolation: Flutter uses single-threaded skwasm and the
    // page needs no workers (the sandbox blocks them).
    expect(await page.js('window.crossOriginIsolated'), isFalse);

    // It must actually paint: a blank WebView once passed every DOM check
    // while the renderer was stuck.
    final shot = await page.controller.takeScreenshot();
    expect(shot, isNotNull);
    final decoded = img.decodePng(shot!)!;
    final colors = <int>{};
    for (var y = 0; y < decoded.height; y += 4) {
      for (var x = 0; x < decoded.width; x += 4) {
        final p = decoded.getPixel(x, y);
        colors.add((p.r.toInt() << 16) | (p.g.toInt() << 8) | p.b.toInt());
      }
    }
    expect(colors.length, greaterThan(20),
        reason: 'the Flutter app must render pixels, not a blank surface');

    // Every resource came from this package's token path, with no failures.
    final resources = jsonDecode(await page.js('''
      JSON.stringify(performance.getEntriesByType('resource')
        .map(e => ({ url: e.name, status: e.responseStatus })))''') as String)
        as List;
    final origin = Uri.parse(await page.js('location.href') as String);
    final base =
        origin.replace(pathSegments: origin.pathSegments.take(2).toList());
    expect(resources, isNotEmpty);
    for (final entry in resources.cast<Map>()) {
      expect(entry['url'] as String, startsWith('$base/'),
          reason: 'only package files may be loaded');
      expect(entry['status'], 200, reason: '${entry['url']}');
    }
    expect(resources.map((e) => (e as Map)['url'] as String),
        contains(endsWith('/main.dart.wasm')));

    // Interaction through the app's own buttons: c = -3 → -2.
    await page.tapButton('Aumentar c');
    final changed = await page.state(until: (s) => s['c'] == -2.0);
    expect(changed['c'], -2.0);
    final roots = (changed['roots'] as List).cast<num>();
    expect(roots[0], closeTo(1 - 1.7320508, 1e-6)); // 1 ± √3
    expect(roots[1], closeTo(1 + 1.7320508, 1e-6));
    await page.tapButton('Diminuir a');
    final halved = await page.state(until: (s) => s['a'] == 0.5);
    expect(halved['a'], 0.5);

    // The app saved its state in the host session through window.lazec.
    await page.js('''
      window.__s = null;
      window.lazec.getState().then(s => window.__s = JSON.stringify(s));''');
    final saved = await page.poll('window.__s', (v) => v is String);
    expect(jsonDecode(saved as String), {'a': 0.5, 'b': -2.0, 'c': -2.0});

    await tester.pumpWidget(const SizedBox.shrink());
  });

  // Runs from the package's own file (code injected by the test is not
  // subject to the page CSP). Same profile as Flutter builds.
  testWidgets('the WebAssembly sandbox still blocks network, eval and devices',
      (tester) async {
    if (!webView) return markTestSkipped('WebView2 Runtime not available.');
    // A real local service the page must not reach (like the Quiz server).
    final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var localHits = 0;
    local.listen((request) {
      localHits++;
      request.response
        ..headers.set('Access-Control-Allow-Origin', '*')
        ..write('ok');
      request.response.close();
    });
    addTearDown(() => local.close(force: true));
    const probeTemplate = r'''
'use strict';
const out = {};
const settle = (name, promise, ms = 3000) => Promise.race([
  promise.then(() => 'open', () => 'blocked'),
  new Promise(r => setTimeout(() => r('blocked'), ms)),
]).then(v => { out[name] = v; });
try { out.eval = String(eval('1+1')); } catch (_) { out.eval = 'blocked'; }
try { out.newFunction = String(new Function('return 2')()); }
catch (_) { out.newFunction = 'blocked'; }
const inline = document.createElement('script');
inline.textContent = 'window.__inline = true';
document.body.appendChild(inline);
const wasm = new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0]);
const runWorker = (url) => new Promise((resolve, reject) => {
  try {
    const w = new Worker(url);
    w.onmessage = () => resolve();
    w.onerror = () => reject();
  } catch (e) { reject(e); }
});
const worker = runWorker('w.js');
const blobWorker = runWorker(URL.createObjectURL(
  new Blob(['postMessage(1)'], { type: 'text/javascript' })));
Promise.all([
  settle('wasm', WebAssembly.compile(wasm)),
  settle('ownFile', fetch('probe.js')),
  settle('sameOriginWorker', worker),
  settle('blobWorker', blobWorker),
  settle('internet', fetch('https://example.com/', { mode: 'no-cors' })),
  settle('otherLocalPort',
    fetch('http://127.0.0.1:__PORT__/', { mode: 'no-cors' })),
  settle('localFile', fetch('file:///C:/Windows/win.ini')),
  settle('webSocket', new Promise((res, rej) => {
    const s = new WebSocket('ws://127.0.0.1:__PORT__/');
    s.onopen = res; s.onerror = rej; })),
  settle('serviceWorker', navigator.serviceWorker
    ? navigator.serviceWorker.register('w.js') : Promise.reject()),
  settle('camera', navigator.mediaDevices
    ? navigator.mediaDevices.getUserMedia({ video: true }) : Promise.reject()),
  settle('geolocation', new Promise((res, rej) =>
    navigator.geolocation.getCurrentPosition(res, rej))),
  settle('clipboard', navigator.clipboard.readText()),
]).then(() => {
  out.inline = window.__inline === true ? 'open' : 'blocked';
  document.body.dataset.probe = JSON.stringify(out);
});
''';
    final probe = probeTemplate.replaceAll('__PORT__', '${local.port}');
    final result = DashboardPacker.pack({
      'index.html': utf8.encode('<!doctype html><title>Probe</title>'
          '<body><script src="probe.js"></script></body>'),
      'probe.js': utf8.encode(probe),
      'w.js': utf8.encode('postMessage("ran");'),
      // Minimal Flutter build shape so the packer applies the WASM profile.
      'flutter_bootstrap.js':
          utf8.encode('_flutter={buildConfig:{"useLocalCanvasKit":true}};'),
      'main.dart.wasm': const [0, 97, 115, 109, 1, 0, 0, 0],
      'main.dart.mjs': utf8.encode('export {};'),
      'canvaskit/skwasm.js': utf8.encode(''),
      'canvaskit/skwasm.wasm': const [0, 97, 115, 109, 1, 0, 0, 0],
    }, packageId: 'wasm-probe', name: 'WASM probe', flutter: true);
    expect(result.ok, isTrue, reason: '${result.issues}');
    expect(DashboardPackage.decode(result.bytes!).allowsWebAssembly, isTrue);

    final ready = Completer<InAppWebViewController>();
    final page = await _open(
        tester,
        MaterialApp(
          home: DashboardRuntimeView(
            package: DashboardPackage.decode(result.bytes!),
            onControllerAvailable: (c) {
              if (!ready.isCompleted) ready.complete(c);
            },
          ),
        ),
        ready);
    final raw = await page.poll(
        'document.body?.dataset.probe ?? null', (v) => v is String);
    expect(raw, isA<String>(), reason: 'probe.js should run');
    expect(Map<String, Object?>.from(jsonDecode(raw as String) as Map), {
      // Allowed by the WebAssembly profile (all inside the package):
      'wasm': 'open',
      'ownFile': 'open',
      // Still blocked:
      'sameOriginWorker': 'blocked',
      'blobWorker': 'blocked',
      'eval': 'blocked',
      'newFunction': 'blocked',
      'inline': 'blocked',
      'internet': 'blocked',
      'otherLocalPort': 'blocked',
      'localFile': 'blocked',
      'webSocket': 'blocked',
      'serviceWorker': 'blocked',
      'camera': 'blocked',
      'geolocation': 'blocked',
      'clipboard': 'blocked',
    });
    expect(localHits, 0, reason: 'no request may reach another local port');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('embedded in a PPTX, the Flutter app runs again after reopening',
      (tester) async {
    if (!webView) return markTestSkipped('WebView2 Runtime not available.');
    final original = await File('assets/blank_presentation.pptx').readAsBytes();
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    try {
      final imported = PresentationTools(bus).call('dashboard.import', {
        'slideId': bus.document.slides.single.id,
        'base64': base64Encode(await File(_fixture).readAsBytes()),
      });
      expect(imported['ok'], isTrue, reason: '$imported');
      final saved = PptxDocumentWriter()
          .write(original: original, document: bus.document);
      final reopened =
          PresentationDocument.fromPresentation(PptxParser().parse(saved));
      final activity = reopened.metadata.activities.single;
      final embedded = DashboardPackage.decode(
          reopened.source.lazecResources[activity.data['sha256'] as String]!);
      expect(embedded.allowsWebAssembly, isTrue,
          reason: 'the sandbox profile survives the PPTX round trip');

      final ready = Completer<InAppWebViewController>();
      await tester.pumpWidget(MaterialApp(
        home: DocumentPlayer(
          document: reopened,
          dashboardControllerAvailable: (c) {
            if (!ready.isCompleted) ready.complete(c);
          },
        ),
      ));
      expect(find.text('Executar'), findsOneWidget,
          reason: 'opening the deck runs nothing; the preview is shown');
      expect(ready.isCompleted, isFalse);
      await _settle(
          tester,
          () =>
              tester
                  .widget<FilledButton>(
                      find.widgetWithText(FilledButton, 'Executar'))
                  .onPressed !=
              null,
          attempts: 60);
      await tester.tap(find.text('Executar'));
      await _settle(tester, () => ready.isCompleted);
      final page = _Page(tester, await ready.future);
      final state = await page.state();
      expect(state['wasm'], isTrue);
      await page.tapButton('Aumentar b');
      expect((await page.state(until: (s) => s['b'] == -1.0))['b'], -1.0);

      await tester.tap(find.byTooltip('Parar a sessão e fechar o Dashboard'));
      await _settle(
          tester,
          () => find
              .byTooltip('Parar a sessão e fechar o Dashboard')
              .evaluate()
              .isEmpty,
          attempts: 30);
      expect(find.text('Executar'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      bus.dispose();
    }
  });

  testWidgets(
      'a deck saved by PowerPoint (COM add-in) runs its Flutter WASM slide '
      'in the SlideFlow player', (tester) async {
    if (!webView) return markTestSkipped('WebView2 Runtime not available.');
    final document = PresentationDocument.fromPresentation(PptxParser().parse(
        await File(
                'integration_test/fixtures/powerpoint-interactive-slides.pptx')
            .readAsBytes()));
    final ready = Completer<InAppWebViewController>();
    try {
      await tester.pumpWidget(MaterialApp(
        home: DocumentPlayer(
          document: document,
          initialSlide: 4,
          dashboardControllerAvailable: (c) {
            if (!ready.isCompleted) ready.complete(c);
          },
        ),
      ));
      expect(ready.isCompleted, isFalse, reason: 'opening runs nothing');
      await _settle(
          tester,
          () =>
              tester
                  .widget<FilledButton>(
                      find.widgetWithText(FilledButton, 'Executar'))
                  .onPressed !=
              null,
          attempts: 60);
      await tester.tap(find.text('Executar'));
      await _settle(tester, () => ready.isCompleted);
      final page = _Page(tester, await ready.future);
      final state = await page.state();
      expect(state['wasm'], isTrue);
      expect(state['bridge'], isTrue);
      await page.tapButton('Aumentar c');
      expect((await page.state(until: (s) => s['c'] == -2.0))['c'], -2.0);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
      'mouse clicks through the native WebView2 input path count from the '
      'first one', (tester) async {
    if (!webView) return markTestSkipped('WebView2 Runtime not available.');
    final package = DashboardPackage.decode(
        Uint8List.fromList(await File(_fixture).readAsBytes()));
    final ready = Completer<InAppWebViewController>();
    final trace = <String>[];
    final page = await _open(
        tester,
        MaterialApp(
          home: DashboardRuntimeView(
            package: package,
            onDiagnostic: (event) {
              if (event.startsWith('console:')) trace.add(event);
            },
            onControllerAvailable: (c) {
              if (!ready.isCompleted) ready.complete(c);
            },
          ),
        ),
        ready);
    try {
      expect((await page.state())['c'], -3.0);
      final rect = jsonDecode(await page.poll('''
        (() => {
          const node = [...document.querySelectorAll('flt-semantics')]
            .find(e => e.getAttribute('aria-label') === 'Aumentar c' ||
                       e.textContent === 'Aumentar c');
          if (!node) return null;
          const r = node.getBoundingClientRect();
          return JSON.stringify([r.left + r.width / 2, r.top + r.height / 2]);
        })()''', (v) => v is String) as String) as List;
      final target = tester.getTopLeft(find.byType(InAppWebView)) +
          Offset((rect[0] as num).toDouble(), (rect[1] as num).toDouble());

      // A real mouse: it enters, hovers, then presses and releases.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: target - const Offset(40, 40));
      await mouse.moveTo(target);
      await tester.pump(const Duration(milliseconds: 100));
      final counts = <double>[];
      for (var i = 0; i < 3; i++) {
        await mouse.down(target);
        await tester.pump(const Duration(milliseconds: 60));
        await mouse.up();
        final expected = -3.0 + i + 1;
        final s = await page.state(until: (s) => s['c'] == expected);
        counts.add((s['c'] as num).toDouble());
        await tester.pump(const Duration(milliseconds: 300));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      await mouse.removePointer();
      // ignore: avoid_print
      print('input trace:\n${trace.join('\n')}');
      expect(counts, [-2.0, -1.0, 0.0],
          reason: 'every click counts, the first one included');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
