// Runs the hand-written HTML example (examples/dashboard-html) inside the real
// WebView2 dashboard host: DOM output, interaction, state bridge, CSP limits,
// and the PPTX import → player → "Executar" path.
// Run: flutter test -d windows integration_test/dashboard_html_example_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_project_io.dart';

const _example = 'examples/dashboard-html/lancamento-obliquo';

List<int> _packExample() {
  final result = DashboardPacker.pack(
      readDashboardDirectory(Directory(_example)),
      packageId: 'lancamento-obliquo',
      name: 'Lançamento oblíquo');
  expect(result.ok, isTrue, reason: '${result.issues}');
  return result.bytes!;
}

Future<void> _settle(WidgetTester tester, bool Function() done,
    {int attempts = 100}) async {
  for (var i = 0; i < attempts && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the HTML example runs in WebView2 under the dashboard CSP',
      (tester) async {
    if (!await DashboardRuntimeView.isRuntimeAvailable()) {
      markTestSkipped('WebView2 Runtime not available.');
      return;
    }
    final package = DashboardPackage.decode(Uint8List.fromList(_packExample()));
    final ready = Completer<InAppWebViewController>();
    await tester.pumpWidget(MaterialApp(
      home: DashboardRuntimeView(
        package: package,
        onControllerAvailable: (c) {
          if (!ready.isCompleted) ready.complete(c);
        },
      ),
    ));
    await _settle(tester, () => ready.isCompleted);
    final controller = await ready.future.timeout(const Duration(seconds: 10));

    Future<Object?> js(String source) =>
        controller.evaluateJavascript(source: source);
    Future<String> text(String id) async =>
        '${await js("document.getElementById('$id')?.textContent ?? ''")}';
    Future<Object?> poll(String source, bool Function(Object?) ok) async {
      Object? value;
      for (var i = 0; i < 80; i++) {
        value = await js(source);
        if (ok(value)) break;
        await tester.pump(const Duration(milliseconds: 50));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return value;
    }

    // 1. Page script loaded from the package and rendered the default launch.
    expect(await poll('document.body?.dataset.ready ?? ""', (v) => v == 'true'),
        'true',
        reason: 'app.js should load from the package and finish rendering');
    expect(await text('alcance'), '40,77 m'); // 20²/9,81
    expect(await text('tempo'), '2,88 s');
    expect(await js('typeof window.lazec'), 'object',
        reason: 'the host bridge is injected');

    // 2. Interaction: 30°, then launch (saves state through the bridge).
    await js('''
      (() => {
        const a = document.getElementById('angulo');
        a.value = '30';
        a.dispatchEvent(new Event('input', { bubbles: true }));
        document.getElementById('lancar').click();
      })()
    ''');
    expect(await text('alcance'), '35,31 m'); // 20²·sin60°/9,81
    expect(await text('angulo-valor'), '30°');

    // 3. State round trip via window.lazec (host keeps it per session).
    await js('''
      window.__state = null;
      window.lazec.getState().then(s => window.__state = JSON.stringify(s),
                                   e => window.__state = 'error:' + e.message);
    ''');
    final state = await poll('window.__state', (v) => v is String);
    expect(jsonDecode(state as String), containsPair('angle', '30'));

    expect(find.textContaining('Não foi possível abrir este dashboard'),
        findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  // The probe runs from the package's own .js file: code injected by the test
  // (WebView2 ExecuteScript) is not subject to the page CSP, so it cannot
  // prove what package code may do.
  testWidgets('package code is held by the dashboard CSP', (tester) async {
    if (!await DashboardRuntimeView.isRuntimeAvailable()) {
      markTestSkipped('WebView2 Runtime not available.');
      return;
    }
    const probe = r'''
'use strict';
const out = {};
const settle = (name, promise) => promise.then(
  () => { out[name] = 'open'; }, () => { out[name] = 'blocked'; });
try { out.eval = String(eval('1+1')); } catch (_) { out.eval = 'blocked'; }
try { out.newFunction = String(new Function('return 2')()); }
catch (_) { out.newFunction = 'blocked'; }
try { setTimeout('window.__timer = 1', 0); } catch (_) {}
const inline = document.createElement('script');
inline.textContent = 'window.__inline = true';
document.body.appendChild(inline);
const violations = [];
document.addEventListener('securitypolicyviolation',
  e => violations.push(e.effectiveDirective));
const workerRan = new Promise(resolve => {
  try {
    const w = new Worker('w.js');
    w.onmessage = () => resolve('open');
    w.onerror = () => resolve('blocked');
  } catch (_) { resolve('blocked'); }
  setTimeout(() => resolve('blocked'), 2000);
}).then(v => { out.worker = v; });
Promise.all([
  workerRan,
  settle('network', fetch('https://example.com/')),
  settle('ownFile', fetch('probe.js')),
  settle('wasm', WebAssembly.compile(new Uint8Array(
    [0, 97, 115, 109, 1, 0, 0, 0]))),
  new Promise(r => setTimeout(r, 300)),
]).then(() => {
  out.inline = window.__inline === true ? 'open' : 'blocked';
  out.stringTimer = window.__timer === 1 ? 'open' : 'blocked';
  out.workerViolation = violations.includes('worker-src') ? 'yes' : 'no';
  document.body.dataset.probe = JSON.stringify(out);
});
''';
    final result = DashboardPacker.pack({
      'index.html': utf8.encode('<!doctype html><title>Probe</title>'
          '<body><script src="probe.js"></script></body>'),
      'probe.js': utf8.encode(probe),
      'w.js': utf8.encode('postMessage("ran");'),
    }, packageId: 'csp-probe', name: 'CSP probe');
    expect(result.ok, isTrue, reason: '${result.issues}');
    expect(result.warnings.map((w) => w.message).join(),
        allOf(contains('eval()'), contains('fetch()'), contains('workers')),
        reason: 'the packer flags what the probe exercises');

    final ready = Completer<InAppWebViewController>();
    await tester.pumpWidget(MaterialApp(
      home: DashboardRuntimeView(
        package: DashboardPackage.decode(result.bytes!),
        onControllerAvailable: (c) {
          if (!ready.isCompleted) ready.complete(c);
        },
      ),
    ));
    await _settle(tester, () => ready.isCompleted);
    final controller = await ready.future.timeout(const Duration(seconds: 10));
    Object? raw;
    for (var i = 0; i < 80; i++) {
      raw = await controller.evaluateJavascript(
          source: 'document.body?.dataset.probe ?? null');
      if (raw is String) break;
      await tester.pump(const Duration(milliseconds: 50));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(raw, isA<String>(), reason: 'probe.js should run');
    final outcome = Map<String, Object?>.from(jsonDecode(raw as String) as Map);
    expect(outcome, {
      'eval': 'blocked',
      'newFunction': 'blocked',
      'worker': 'blocked',
      'network': 'blocked',
      'ownFile': 'blocked',
      'wasm': 'blocked',
      'inline': 'blocked',
      'stringTimer': 'blocked',
      'workerViolation': 'yes',
    });
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('imported into a PPTX, the example opens from the player',
      (tester) async {
    if (!await DashboardRuntimeView.isRuntimeAvailable()) {
      markTestSkipped('WebView2 Runtime not available.');
      return;
    }
    final original = await File('assets/blank_presentation.pptx').readAsBytes();
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    try {
      final imported = PresentationTools(bus).call('dashboard.import', {
        'slideId': bus.document.slides.single.id,
        'base64': base64Encode(_packExample()),
      });
      expect(imported['ok'], isTrue, reason: '$imported');
      final saved = PptxDocumentWriter()
          .write(original: original, document: bus.document);
      final reopened =
          PresentationDocument.fromPresentation(PptxParser().parse(saved));

      await tester
          .pumpWidget(MaterialApp(home: DocumentPlayer(document: reopened)));
      expect(find.text('Executar'), findsOneWidget,
          reason: 'opening the deck shows the preview, nothing runs yet');
      expect(
          find.byTooltip('Parar a sessão e fechar o Dashboard'), findsNothing);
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
      await _settle(
          tester,
          () => find
              .byTooltip('Parar a sessão e fechar o Dashboard')
              .evaluate()
              .isNotEmpty);
      expect(find.byTooltip('Parar a sessão e fechar o Dashboard'),
          findsOneWidget);
      expect(find.textContaining('Não foi possível'), findsNothing);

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
}
