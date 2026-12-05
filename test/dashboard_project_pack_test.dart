// "Inserir projeto web" takes the project itself (index.html / folder, .zip
// or .lazecdashboard); packing must give a package the loader accepts and
// refuse what the loader would refuse.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_packer.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_project_io.dart';

Map<String, List<int>> _project({String script = 'document.title = "x";'}) => {
      'index.html': utf8.encode('<!doctype html><html><head>'
          '<title>Lançamento</title><script src="app.js"></script>'
          '</head><body></body></html>'),
      'app.js': utf8.encode(script),
    };

void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('lazec-pack-'));
  tearDown(() => temp.deleteSync(recursive: true));

  test('a folder is packed from its index.html, named by its <title>', () {
    final folder = Directory('${temp.path}/meu projeto')..createSync();
    _project().forEach((path, bytes) =>
        File('${folder.path}/$path').writeAsBytesSync(bytes));

    final result = packDashboardProject('${folder.path}/index.html');
    expect(result.ok, isTrue, reason: '${result.issues}');
    expect(result.name, 'Lançamento');
    expect(result.packageId, 'meu-projeto');
    expect(result.preview, isNotNull);
    final package = DashboardPackage.decode(result.bytes!);
    expect(package.files.keys, containsAll(['index.html', 'app.js']));
    expect(result.fileCount, package.files.length + 1);
  });

  test('a .zip of the folder uses the folder inside as the root', () {
    final archive = Archive();
    _project().forEach((path, bytes) =>
        archive.addFile(ArchiveFile.bytes('lancamento/$path', bytes)));
    final zip = File('${temp.path}/lancamento.zip')
      ..writeAsBytesSync(ZipEncoder().encode(archive));

    final result = packDashboardProject(zip.path);
    expect(result.ok, isTrue, reason: '${result.issues}');
    expect(result.packageId, 'lancamento');
    expect(DashboardPackage.decode(result.bytes!).entryPoint, 'index.html');
  });

  test('a ready .lazecdashboard is checked by the loader, not repacked', () {
    final packed = DashboardPacker.packProject(_project(), folderName: 'p');
    final file = File('${temp.path}/p.lazecdashboard')
      ..writeAsBytesSync(packed.bytes!);
    final result = packDashboardProject(file.path);
    expect(result.ok, isTrue);
    expect(result.bytes, packed.bytes);
    expect(result.name, 'Lançamento');

    File('${temp.path}/bad.lazecdashboard').writeAsBytesSync([1, 2, 3]);
    final bad = packDashboardProject('${temp.path}/bad.lazecdashboard');
    expect(bad.ok, isFalse);
    expect(bad.errors, isNotEmpty);
  });

  test('what the sandbox blocks is refused before reaching the slide', () {
    final result = DashboardPacker.packProject({
      ..._project(),
      'index.html': utf8.encode(
          '<html><body><script>alert(1)</script><img src="https://x/y.png">'
          '</body></html>'),
    }, folderName: 'p');
    expect(result.ok, isFalse);
    expect(result.errors.map((e) => e.message).join('\n'),
        allOf(contains('inline'), contains('externo')));
  });
}
