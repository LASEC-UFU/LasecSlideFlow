import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';

Uint8List makePackage({
  String packageId = 'dashboard-1',
  Map<String, Object?> manifestOverrides = const {},
  String? entryPath,
  bool badHash = false,
  bool includeModel = true,
  bool duplicateCase = false,
  bool addUndeclared = false,
  bool addSymlink = false,
  bool previewOnlyWithoutPreview = false,
  bool wrongFormat = false,
  bool futureVersion = false,
  bool wrongMode = false,
  bool wrongEntryMediaType = false,
  bool inconsistentModelHash = false,
  bool inconsistentCoreModelHash = false,
  bool invalidCoreModel = false,
  bool coreModelWithSubcircuit = false,
  int? coreModelSchemaVersion = 1,
  bool omitDeclaredFile = false,
  bool duplicateDeclaredFile = false,
  bool absoluteDeclaredPath = false,

  /// A web package (`offline-interactive`) without LasecSimul simulation.
  bool offline = false,
}) {
  if (offline) includeModel = false;
  final previewBytes = Uint8List.fromList(
    image.encodePng(image.Image(width: 2, height: 2)),
  );
  final content = <String, List<int>>{
    'index.html': utf8.encode('<!doctype html><title>Demo</title>'),
    if (includeModel)
      'simulation/model.lsproj': utf8.encode('{"schemaVersion":2}'),
    if (includeModel)
      'simulation/core-model.json': utf8.encode(invalidCoreModel
          ? '{"components":[{"id":"c1","typeId":"other.ground","properties":{},"pins":[{"id":"p1","x":0,"y":0}]}],"wires":[{"from":{"componentId":"c1","pinId":"missing"},"to":{"componentId":"c1","pinId":"p1"}}]}'
          : coreModelWithSubcircuit
              ? '{"components":[{"id":"plant","typeId":"subsystem.plant","properties":{},"pins":[{"id":"out","x":0,"y":0}]}],"wires":[],"subcircuits":[{"schemaVersion":3,"typeId":"subsystem.plant","name":"Plant","components":[]}]}'
              : '{"components":[],"wires":[]}'),
    if (!previewOnlyWithoutPreview) 'preview.png': previewBytes,
  };
  String digest(String path) => sha256.convert(content[path]!).toString();
  final manifest = <String, Object?>{
    'format': wrongFormat ? 'unknown-format' : DashboardPackage.formatName,
    'formatVersion': futureVersion ? 99 : DashboardPackage.formatVersion,
    'packageId': packageId,
    'name': 'Demo',
    'entryPoint': entryPath ?? 'index.html',
    'mode': wrongMode
        ? 'unknown-mode'
        : previewOnlyWithoutPreview
            ? 'preview-only'
            : offline
                ? 'offline-interactive'
                : 'lasecsimul-core',
    if (!offline)
      'simulation': {
        'provider': 'lasecsimul-core',
        'minimumProtocolVersion': 2,
        if (coreModelSchemaVersion != null)
          'coreModelSchemaVersion': coreModelSchemaVersion,
        'modelPath': 'simulation/model.lsproj',
        'modelSha256': inconsistentModelHash
            ? List.filled(64, 'f').join()
            : includeModel
                ? digest('simulation/model.lsproj')
                : List.filled(64, '0').join(),
        'coreModelPath': 'simulation/core-model.json',
        'coreModelSha256': inconsistentCoreModelHash
            ? List.filled(64, 'f').join()
            : includeModel
                ? digest('simulation/core-model.json')
                : List.filled(64, '0').join(),
        'sessionPolicy': 'isolated',
      },
    'files': [
      for (final path in content.keys)
        {
          'path': absoluteDeclaredPath && path == 'index.html'
              ? '/index.html'
              : omitDeclaredFile && path == 'preview.png'
                  ? 'missing.png'
                  : path,
          'mediaType': wrongEntryMediaType && path == 'index.html'
              ? 'text/plain'
              : path.endsWith('.html')
                  ? 'text/html'
                  : path.endsWith('.png')
                      ? 'image/png'
                      : path.endsWith('core-model.json')
                          ? 'application/vnd.lasecsimul.core-model+json'
                          : 'application/vnd.lasecsimul.project+json',
          'sha256': badHash && path == 'index.html'
              ? List.filled(64, '0').join()
              : digest(path),
          'size': content[path]!.length,
        },
    ],
  };
  manifest.addAll(manifestOverrides);
  final records = manifest['files'] as List<Object?>;
  if (duplicateDeclaredFile) records.add(records.first);
  final archive = Archive();
  final manifestBytes = utf8.encode(jsonEncode(manifest));
  archive.addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes));
  for (final entry in content.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  if (duplicateCase) {
    archive.addFile(ArchiveFile(
        'INDEX.HTML', content['index.html']!.length, content['index.html']!));
  }
  if (addSymlink) archive.addFile(ArchiveFile.symlink('link', 'index.html'));
  if (addUndeclared) archive.addFile(ArchiveFile('extra.js', 1, [0]));
  if (entryPath == '../index.html') {
    archive.addFile(ArchiveFile('../index.html', 1, [0]));
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}

void main() {
  test('validates an isolated LasecSimul Core dashboard package', () {
    final package = DashboardPackage.decode(makePackage());

    expect(package.packageId, 'dashboard-1');
    expect(package.mode, 'lasecsimul-core');
    expect(package.simulationModel, isNotNull);
    expect(package.resolvedCoreModel, isNotNull);
    expect(package.coreModelSchemaVersion, 1);
    expect(package.preview, isNotNull);
    expect(package.files.keys, contains('index.html'));
  });

  test('rejects traversal paths before materializing content', () {
    expect(
        () => DashboardPackage.decode(makePackage(entryPath: '../index.html')),
        throwsFormatException);
  });

  test('rejects case-insensitive duplicate paths for Windows compatibility',
      () {
    expect(() => DashboardPackage.decode(makePackage(duplicateCase: true)),
        throwsFormatException);
  });

  test('rejects file hash mismatches', () {
    expect(() => DashboardPackage.decode(makePackage(badHash: true)),
        throwsFormatException);
  });

  test('rejects an absent simulation model', () {
    expect(() => DashboardPackage.decode(makePackage(includeModel: false)),
        throwsFormatException);
  });

  test('rejects files not declared by the manifest', () {
    expect(() => DashboardPackage.decode(makePackage(addUndeclared: true)),
        throwsFormatException);
  });

  test('rejects malformed zip bytes', () {
    expect(() => DashboardPackage.decode(Uint8List.fromList([1, 2, 3])),
        throwsFormatException);
  });

  test('rejects future package versions', () {
    expect(() => DashboardPackage.decode(makePackage(futureVersion: true)),
        throwsFormatException);
  });

  test('rejects unsupported resolved Core model schema versions', () {
    expect(
      () => DashboardPackage.decode(makePackage(coreModelSchemaVersion: 2)),
      throwsFormatException,
    );
  });

  test('reads legacy v1 packages without an explicit Core model schema field',
      () {
    final package =
        DashboardPackage.decode(makePackage(coreModelSchemaVersion: null));
    expect(package.coreModelSchemaVersion, 1);
  });

  test('rejects unknown execution modes', () {
    expect(() => DashboardPackage.decode(makePackage(wrongMode: true)),
        throwsFormatException);
  });

  test('requires an HTML entry point', () {
    expect(
        () => DashboardPackage.decode(makePackage(wrongEntryMediaType: true)),
        throwsFormatException);
  });

  test('checks the model declaration against its file hash', () {
    expect(
        () => DashboardPackage.decode(makePackage(inconsistentModelHash: true)),
        throwsFormatException);
  });

  test('checks the resolved Core model hash and rejects unresolved pins', () {
    expect(
        () => DashboardPackage.decode(
            makePackage(inconsistentCoreModelHash: true)),
        throwsFormatException);
    expect(() => DashboardPackage.decode(makePackage(invalidCoreModel: true)),
        throwsFormatException);
  });

  test('accepts an embedded Core subcircuit definition', () {
    final package =
        DashboardPackage.decode(makePackage(coreModelWithSubcircuit: true));
    expect(package.resolvedCoreModel, isNotNull);
  });

  test('accepts an allowlisted Core-backed Calculus Lab process', () {
    final package = DashboardPackage.decode(makePackage(
      coreModelWithSubcircuit: true,
      manifestOverrides: {
        'capabilities': ['lab-process'],
        'extensions': {
          'lasecsimul.calculus-lab.v1': {
            'schemaVersion': 1,
            'processes': [
              {
                'activityId': 'tank-activity',
                'kind': 'tank',
                'componentId': 'plant',
                'componentTypeId': 'subcircuits.process.hydraulic_tank',
                'periodNs': 10000000,
                'series': [
                  {
                    'id': 'V',
                    'localId': 'acc',
                    'port': 'out',
                    'unit': 'L',
                    'interpolation': 'linear'
                  }
                ],
                'parameters': [
                  {
                    'id': 'qIn',
                    'localId': 'c_qin',
                    'property': 'value',
                    'propertyNames': ['value'],
                    'minimum': 0,
                    'maximum': 2,
                    'step': 0.05,
                    'policy': 'live',
                    'writeKind': 'direct'
                  }
                ],
                'initialValues': {'qIn': 1}
              }
            ]
          }
        }
      },
    ));

    expect(package.manifest['capabilities'], contains('lab-process'));
  });

  test('rejects malformed Lab process extensions before Core starts', () {
    expect(
      () => DashboardPackage.decode(makePackage(
        coreModelWithSubcircuit: true,
        manifestOverrides: {
          'capabilities': ['lab-process'],
          'extensions': {
            'lasecsimul.calculus-lab.v1': {'schemaVersion': 99, 'processes': []}
          }
        },
      )),
      throwsFormatException,
    );
  });

  test('rejects manifest references to missing files', () {
    expect(() => DashboardPackage.decode(makePackage(omitDeclaredFile: true)),
        throwsFormatException);
  });

  test('preview-only packages require a fallback image', () {
    expect(
        () => DashboardPackage.decode(
            makePackage(previewOnlyWithoutPreview: true)),
        throwsFormatException);
  });

  test('all dashboard modes require a structurally valid PNG fallback', () {
    final invalidPreview = makePackage();
    final archive = ZipDecoder().decodeBytes(invalidPreview);
    final malformedBytes = [137, 80, 78, 71];
    final manifestFile =
        archive.files.singleWhere((entry) => entry.name == 'manifest.json');
    final manifest = jsonDecode(utf8.decode(manifestFile.content as List<int>))
        as Map<String, Object?>;
    final records = manifest['files'] as List<Object?>;
    final previewRecord = records
        .cast<Map<String, Object?>>()
        .singleWhere((record) => record['path'] == 'preview.png');
    previewRecord['sha256'] = sha256.convert(malformedBytes).toString();
    previewRecord['size'] = malformedBytes.length;
    final manifestBytes = utf8.encode(jsonEncode(manifest));
    final corruptedArchive = Archive()
      ..addFile(
          ArchiveFile('manifest.json', manifestBytes.length, manifestBytes));
    for (final entry in archive.files.where((entry) =>
        entry.name != 'manifest.json' && entry.name != 'preview.png')) {
      corruptedArchive.addFile(entry);
    }
    corruptedArchive.addFile(
        ArchiveFile('preview.png', malformedBytes.length, malformedBytes));
    expect(
      () => DashboardPackage.decode(
          Uint8List.fromList(ZipEncoder().encodeBytes(corruptedArchive))),
      throwsFormatException,
    );
  });

  test('rejects absolute paths', () {
    expect(
        () => DashboardPackage.decode(makePackage(absoluteDeclaredPath: true)),
        throwsFormatException);
  });

  test('rejects symbolic links', () {
    expect(() => DashboardPackage.decode(makePackage(addSymlink: true)),
        throwsFormatException);
  });

  test('rejects empty package input', () {
    expect(() => DashboardPackage.decode(Uint8List(0)), throwsFormatException);
  });

  test('rejects duplicate file declarations', () {
    expect(
        () => DashboardPackage.decode(makePackage(duplicateDeclaredFile: true)),
        throwsFormatException);
  });

  test('rejects unsupported package formats', () {
    expect(() => DashboardPackage.decode(makePackage(wrongFormat: true)),
        throwsFormatException);
  });

  test('rejects undeclared runtime permissions', () {
    expect(
      () => DashboardPackage.decode(makePackage(manifestOverrides: const {
        'permissions': ['network'],
      })),
      throwsFormatException,
    );
  });

  test('rejects dependency files that are absent from the package', () {
    expect(
      () => DashboardPackage.decode(makePackage(manifestOverrides: const {
        'dependencies': [
          {
            'name': 'charting',
            'version': '1.0.0',
            'license': 'MIT',
            'files': ['modules/chart.js'],
          }
        ],
      })),
      throwsFormatException,
    );
  });
}
