import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';

import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_packer.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_project_io.dart';

const _example = 'examples/dashboard-html/lancamento-obliquo';

Map<String, List<int>> _site(Map<String, String> text) => {
      'preview.png': File('$_example/preview.png').readAsBytesSync(),
      for (final entry in text.entries) entry.key: utf8.encode(entry.value),
    };

const _okHtml = '<!doctype html><title>T</title>'
    '<script src="app.js"></script><body><p id="x"></p></body>';

DashboardPackResult _pack(Map<String, List<int>> files,
        {List<String> capabilities = const []}) =>
    DashboardPacker.pack(files,
        packageId: 'teste', name: 'Teste', capabilities: capabilities);

void main() {
  test('packs the HTML example as a valid offline-interactive package', () {
    final result = DashboardPacker.pack(
        readDashboardDirectory(Directory(_example)),
        packageId: 'lancamento-obliquo',
        name: 'Lançamento oblíquo');
    expect(result.issues, isEmpty, reason: '${result.issues}');
    final package = DashboardPackage.decode(result.bytes!);
    expect(package.mode, 'offline-interactive');
    expect(package.entryPoint, 'index.html');
    expect(package.files.keys,
        containsAll(['index.html', 'app.js', 'style.css', 'preview.png']));
    final files = package.manifest['files'] as List;
    final js = files.cast<Map>().singleWhere((f) => f['path'] == 'app.js');
    expect(js['mediaType'], 'text/javascript');
  });

  test('packing is deterministic', () {
    final files = readDashboardDirectory(Directory(_example));
    final a = _pack(files).bytes!;
    final b = _pack(files).bytes!;
    expect(a, b);
  });

  test('refuses what the dashboard CSP would block', () {
    final cases = <String, Map<String, List<int>>>{
      'inline script': _site({
        'index.html': '<title>T</title><script>alert(1)</script>',
      }),
      'inline handler': _site({
        'index.html': '<title>T</title><button onclick="go()">x</button>',
      }),
      'CDN script': _site({
        'index.html':
            '<title>T</title><script src="https://cdn.jsdelivr.net/npm/x.js"></script>',
      }),
      'CDN stylesheet': _site({
        'index.html': _okHtml,
        'app.js': '',
        'a.css': '@import url("https://fonts.googleapis.com/css?family=X");',
      }),
      'wasm file': {
        ..._site({'index.html': _okHtml, 'app.js': ''}),
        'mod.wasm': [0, 97, 115, 109],
      },
      'manual manifest': _site({
        'index.html': _okHtml,
        'app.js': '',
        'manifest.json': '{}',
      }),
      'missing entry': _site({'page.html': _okHtml}),
      'unknown extension': _site({
        'index.html': _okHtml,
        'app.js': '',
        'tool.exe': 'MZ',
      }),
      'reserved folder': _site({
        'index.html': _okHtml,
        'simulation/model.lsproj': '{}',
      }),
    };
    for (final entry in cases.entries) {
      final result = _pack(entry.value);
      expect(result.ok, isFalse, reason: entry.key);
      expect(result.errors, isNotEmpty, reason: entry.key);
    }
    expect(
        _pack(_site({'index.html': _okHtml, 'app.js': ''}),
            capabilities: ['simulation-control']).ok,
        isFalse,
        reason: 'Core capabilities make no sense without the Core');
  });

  test('warns about blocked APIs without refusing the package', () {
    final result = _pack(_site({
      'index.html': _okHtml,
      'app.js': 'fetch("dados.json"); eval("1"); new Worker("w.js");',
    }));
    expect(result.ok, isTrue);
    final messages = result.warnings.map((w) => w.message).join('\n');
    expect(messages, contains('fetch()'));
    expect(messages, contains('eval()'));
    expect(messages, contains('workers'));
  });

  test('generates a PNG preview when none is given', () {
    final result = _pack({
      'index.html': utf8.encode(_okHtml),
      'app.js': utf8.encode(''),
    });
    expect(result.ok, isTrue);
    expect(result.warnings.single.path, 'preview.png');
    expect(DashboardPackage.decode(result.bytes!).preview!.sublist(1, 4),
        'PNG'.codeUnits);
  });

  test('the packed example survives import into a PPTX, save and reopen', () {
    final packageBytes = DashboardPacker.pack(
            readDashboardDirectory(Directory(_example)),
            packageId: 'lancamento-obliquo',
            name: 'Lançamento oblíquo')
        .bytes!;
    final original = File('assets/blank_presentation.pptx').readAsBytesSync();
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    addTearDown(bus.dispose);
    final imported = PresentationTools(bus).call('dashboard.import', {
      'slideId': bus.document.slides.single.id,
      'base64': base64Encode(packageBytes),
    });
    expect(imported['ok'], isTrue, reason: '$imported');

    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    final reopened =
        PresentationDocument.fromPresentation(PptxParser().parse(saved));
    final activity = reopened.metadata.activities.single;
    expect(activity.type, 'dashboard');
    final embedded =
        reopened.source.lazecResources[activity.data['sha256'] as String]!;
    final package = DashboardPackage.decode(embedded);
    expect(package.packageId, 'lancamento-obliquo');
    expect(package.mode, 'offline-interactive');
    expect(utf8.decode(package.readFile('app.js')!), contains('lazec'));
  });
}
