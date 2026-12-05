import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_web_content_server.dart';

import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_packer.dart';
import 'dashboard_package_test.dart' show makePackage;

const _preview = 'examples/dashboard-html/lancamento-obliquo/preview.png';

/// The shape of `flutter build web --wasm --no-web-resources-cdn` output.
Map<String, List<int>> _flutterBuild({bool cdn = false}) => {
      'index.html': utf8.encode('<!DOCTYPE html><html><head>'
          '<base href="/">\n<meta charset="UTF-8"><title>App</title>'
          '<link rel="manifest" href="manifest.json">\n'
          '</head><body><script src="flutter_bootstrap.js" async></script>'
          '</body></html>'),
      'flutter_bootstrap.js': utf8.encode(
          '_flutter.buildConfig = {"engineRevision":"x",'
          '"builds":[{"compileTarget":"dart2wasm","renderer":"skwasm",'
          '"mainWasmPath":"main.dart.wasm","jsSupportRuntimePath":"main.dart.mjs"}]'
          '${cdn ? '' : ',"useLocalCanvasKit":true'}};'),
      'flutter.js': utf8.encode('/* loader */'),
      'main.dart.wasm': [0, 97, 115, 109, 1, 0, 0, 0],
      'main.dart.mjs': utf8.encode('export {};'),
      'main.dart.js': utf8.encode('/* dart2js fallback */'),
      'main.dart.wasm.symbols': utf8.encode('symbols'),
      'canvaskit/skwasm.js': utf8.encode('/* skwasm */'),
      'canvaskit/skwasm.wasm': [0, 97, 115, 109, 1, 0, 0, 0],
      'canvaskit/skwasm_heavy.wasm': [0, 97, 115, 109, 1, 0, 0, 0],
      'canvaskit/canvaskit.wasm': [0, 97, 115, 109, 1, 0, 0, 0],
      'canvaskit/chromium/canvaskit.wasm': [0, 97, 115, 109, 1, 0, 0, 0],
      'manifest.json': utf8.encode('{}'),
      'flutter_service_worker.js': utf8.encode('self.addEventListener();'),
      'version.json': utf8.encode('{}'),
      r'assets\FontManifest.json': utf8.encode('[]'),
      'assets/NOTICES': utf8.encode('licenses'),
      'preview.png': File(_preview).readAsBytesSync(),
    };

DashboardPackResult _pack(Map<String, List<int>> files,
        {bool flutter = true, bool keepAll = false}) =>
    DashboardPacker.pack(files,
        packageId: 'app',
        name: 'App',
        flutter: flutter,
        flutterKeepAll: keepAll);

void main() {
  test('packs a Flutter WASM build with only what WebView2 loads', () {
    final result = _pack(_flutterBuild());
    expect(result.issues.where((i) => i.blocking), isEmpty,
        reason: '${result.issues}');
    final package = DashboardPackage.decode(result.bytes!);
    expect(package.mode, 'offline-interactive');
    expect(package.sandboxProfile, DashboardPackage.webAssemblySandbox);
    expect(package.allowsWebAssembly, isTrue);
    expect(
        package.files.keys,
        containsAll([
          'index.html',
          'flutter_bootstrap.js',
          'main.dart.wasm',
          'main.dart.mjs',
          'canvaskit/skwasm.js',
          'canvaskit/skwasm.wasm',
          'assets/FontManifest.json',
          'assets/NOTICES',
        ]));
    for (final pruned in [
      'main.dart.js',
      'main.dart.wasm.symbols',
      'canvaskit/skwasm_heavy.wasm',
      'canvaskit/canvaskit.wasm',
      'canvaskit/chromium/canvaskit.wasm',
      'flutter_service_worker.js',
      'version.json',
    ]) {
      expect(package.files.keys, isNot(contains(pruned)), reason: pruned);
    }
    final html = utf8.decode(package.readFile('index.html')!);
    expect(html, isNot(contains('<base')));
    expect(html, isNot(contains('rel="manifest"')));
    expect(html, contains('flutter_bootstrap.js'));
    final records = (package.manifest['files'] as List).cast<Map>();
    expect(
        records.singleWhere((r) => r['path'] == 'main.dart.wasm')['mediaType'],
        'application/wasm');
    expect(
        records.singleWhere((r) => r['path'] == 'assets/NOTICES')['mediaType'],
        'text/plain');
  });

  test('--flutter-keep-all keeps the fallback renderers', () {
    final package =
        DashboardPackage.decode(_pack(_flutterBuild(), keepAll: true).bytes!);
    expect(package.files.keys,
        containsAll(['main.dart.js', 'canvaskit/canvaskit.wasm']));
    expect(package.files.keys, isNot(contains('flutter_service_worker.js')));
  });

  test('refuses WASM outside a Flutter build and CDN or incomplete builds', () {
    final plain = _pack(_flutterBuild(), flutter: false);
    expect(plain.bytes, isNull);
    expect(
        plain.issues.any((i) =>
            i.blocking &&
            i.path == 'main.dart.wasm' &&
            i.message.contains('--flutter')),
        isTrue,
        reason: '${plain.issues}');

    final cdn = _pack(_flutterBuild(cdn: true));
    expect(cdn.bytes, isNull);
    expect(cdn.issues.any((i) => i.path == 'flutter_bootstrap.js'), isTrue);

    final incomplete = _flutterBuild()..remove('canvaskit/skwasm.wasm');
    final missing = _pack(incomplete);
    expect(missing.bytes, isNull);
    expect(
        missing.issues.any((i) => i.path == 'canvaskit/skwasm.wasm'), isTrue);
  });

  test('the package validator enforces the sandbox profile', () {
    expect(
        () => DashboardPackage.decode(
            makePackage(offline: true, manifestOverrides: {'sandbox': 'none'})),
        throwsFormatException);
    expect(
        () => DashboardPackage.decode(makePackage(manifestOverrides: {
              'sandbox': DashboardPackage.webAssemblySandbox
            })),
        throwsFormatException,
        reason: 'only offline web packages may run WebAssembly');
    final strict = DashboardPackage.decode(makePackage(offline: true));
    expect(strict.sandboxProfile, DashboardPackage.strictSandbox);
    expect(strict.allowsWebAssembly, isFalse);
    final relaxed = DashboardPackage.decode(makePackage(
        offline: true,
        manifestOverrides: {'sandbox': DashboardPackage.webAssemblySandbox}));
    expect(relaxed.allowsWebAssembly, isTrue);
  });

  test(
      'CSP: strict stays closed; WASM profile only adds wasm compilation and same-origin fetch',
      () {
    final strict = DashboardWebContentServer(
            DashboardPackage.decode(makePackage(offline: true)))
        .contentSecurityPolicy;
    expect(strict, isNot(contains('wasm-unsafe-eval')));
    expect(strict, isNot(contains("'unsafe-eval'")));
    expect(strict, contains("connect-src 'none'"));
    expect(strict, contains("worker-src 'none'"));

    final wasm = DashboardWebContentServer(DashboardPackage.decode(makePackage(
        offline: true,
        manifestOverrides: {
          'sandbox': DashboardPackage.webAssemblySandbox
        }))).contentSecurityPolicy;
    expect(wasm, contains("'wasm-unsafe-eval'"));
    expect(wasm, isNot(contains("'unsafe-eval'")));
    expect(wasm, contains("script-src 'self' 'wasm-unsafe-eval';"));
    expect(wasm, contains("connect-src 'self'"));
    expect(wasm, contains("worker-src 'none'"));
    expect(wasm, isNot(contains('http:')));
    expect(wasm, isNot(contains('https:')));
    expect(wasm, isNot(contains('*')));
  });
}
