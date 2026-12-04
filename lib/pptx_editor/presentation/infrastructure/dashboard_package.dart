import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

/// A validated, in-memory dashboard package. Files are never extracted to disk
/// by this reader and must be rendered by an isolated DashboardRuntime.
class DashboardPackage {
  static const formatName = 'lazec-interactive-dashboard';
  static const formatVersion = 1;
  static const maxArchiveBytes = 64 * 1024 * 1024;
  static const maxExpandedBytes = 64 * 1024 * 1024;
  static const maxFiles = 512;
  static const maxFileBytes = 16 * 1024 * 1024;
  static const maxCompressionRatio = 100;

  final Map<String, Object?> _manifest;
  final Map<String, Uint8List> _files;

  DashboardPackage._(
      Map<String, Object?> manifest, Map<String, Uint8List> files)
      : _manifest = _freezeJsonMap(manifest),
        _files = Map.unmodifiable({
          for (final entry in files.entries)
            entry.key: Uint8List.fromList(entry.value),
        });

  Map<String, Object?> get manifest => _manifest;
  Map<String, Uint8List> get files => Map.unmodifiable({
        for (final entry in _files.entries)
          entry.key: Uint8List.fromList(entry.value),
      });

  String get packageId => manifest['packageId']! as String;
  String get name => manifest['name']! as String;
  String get entryPoint => manifest['entryPoint']! as String;
  String get mode => manifest['mode']! as String;

  /// Sandbox profile requested by the package. `strict` (default) is the v1
  /// policy; `webassembly` additionally lets the page compile WebAssembly,
  /// fetch its *own* package files and start same-origin workers (needed by
  /// Flutter Web builds). Network, storage and device access stay blocked in
  /// both, and only `offline-interactive` packages may ask for it.
  String get sandboxProfile =>
      manifest['sandbox'] is String ? manifest['sandbox']! as String : strictSandbox;
  bool get allowsWebAssembly => sandboxProfile == webAssemblySandbox;

  static const strictSandbox = 'strict';
  static const webAssemblySandbox = 'webassembly';
  Uint8List? get preview => readFile('preview.png');
  Uint8List? get simulationModel => readFile('simulation/model.lsproj');
  Uint8List? get resolvedCoreModel => readFile('simulation/core-model.json');
  int get coreModelSchemaVersion {
    final simulation = manifest['simulation'];
    if (simulation is! Map) return 0;
    // Packages emitted before this field was introduced used the v1 resolved
    // Core model. Keep those v1 packages readable; future versions are explicit.
    return simulation['coreModelSchemaVersion'] is int
        ? simulation['coreModelSchemaVersion'] as int
        : 1;
  }

  Uint8List? readFile(String path) {
    final bytes = _files[path];
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  static DashboardPackage decode(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxArchiveBytes) {
      throw const FormatException('Dashboard package size is invalid.');
    }

    final seen = <String>{};
    var expandedBytes = 0;
    var fileCount = 0;
    final decoder = ZipDecoder();
    final archive = decoder.decodeBytes(
      bytes,
      verify: true,
      callback: (entry) {
        _validatePath(entry.name, directory: entry.isDirectory);
        if (entry.isSymbolicLink || entry.isHardLink) {
          throw const FormatException(
              'Links are not allowed in dashboard packages.');
        }
        final canonicalName = entry.isDirectory && entry.name.endsWith('/')
            ? entry.name.substring(0, entry.name.length - 1)
            : entry.name;
        final key = canonicalName.toLowerCase();
        if (!seen.add(key)) {
          throw FormatException('Duplicate package path: ${entry.name}');
        }
        if (!entry.isFile) return;
        fileCount++;
        if (fileCount > maxFiles ||
            entry.size < 0 ||
            entry.size > maxFileBytes) {
          throw const FormatException('Dashboard package file limit exceeded.');
        }
        expandedBytes += entry.size;
        if (expandedBytes > maxExpandedBytes) {
          throw const FormatException(
              'Dashboard package expands beyond 64 MiB.');
        }
      },
    );

    final headers = decoder.directory.fileHeaders;
    if (headers.length != archive.files.length) {
      throw const FormatException(
          'Dashboard package directory is inconsistent.');
    }
    for (final header in headers) {
      final compressed = header.compressedSize;
      final expanded = header.uncompressedSize;
      if (expanded > 0 &&
          (compressed == 0 || expanded / compressed > maxCompressionRatio)) {
        throw const FormatException(
            'Dashboard package compression ratio exceeded.');
      }
    }

    final entries = <String, ArchiveFile>{
      for (final entry in archive.files)
        if (entry.isFile) entry.name: entry,
    };
    final manifestEntry = entries['manifest.json'];
    if (manifestEntry == null || manifestEntry.size > 256 * 1024) {
      throw const FormatException(
          'Dashboard manifest is missing or too large.');
    }
    final decodedManifest = jsonDecode(utf8.decode(
      Uint8List.fromList(manifestEntry.content as List<int>),
    ));
    if (decodedManifest is! Map) {
      throw const FormatException('Dashboard manifest must be an object.');
    }
    final manifest = Map<String, Object?>.from(decodedManifest);
    if (manifest['format'] != formatName ||
        manifest['formatVersion'] != formatVersion) {
      throw const FormatException('Unsupported dashboard package format.');
    }
    final packageId = manifest['packageId'];
    final name = manifest['name'];
    final entryPoint = manifest['entryPoint'];
    final mode = manifest['mode'];
    if (packageId is! String ||
        packageId.isEmpty ||
        packageId.length > 128 ||
        name is! String ||
        name.trim().isEmpty ||
        name.length > 512 ||
        entryPoint is! String ||
        mode is! String ||
        !{'lasecsimul-core', 'offline-interactive', 'preview-only'}
            .contains(mode)) {
      throw const FormatException('Invalid dashboard manifest fields.');
    }
    _validatePath(entryPoint);

    final rawFiles = manifest['files'];
    if (rawFiles is! List || rawFiles.isEmpty || rawFiles.length > maxFiles) {
      throw const FormatException('Dashboard manifest file list is invalid.');
    }
    final declared = <String, ({String sha256, int size, String mediaType})>{};
    for (final raw in rawFiles) {
      if (raw is! Map) {
        throw const FormatException('Invalid dashboard file record.');
      }
      final item = Map<String, Object?>.from(raw);
      final path = item['path'];
      final hash = item['sha256'];
      final size = item['size'];
      final mediaType = item['mediaType'];
      if (path is! String ||
          hash is! String ||
          size is! int ||
          mediaType is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
        throw const FormatException('Invalid dashboard file metadata.');
      }
      _validatePath(path);
      final key = path.toLowerCase();
      if (key == 'manifest.json' || declared.containsKey(key)) {
        throw FormatException('Duplicate or reserved dashboard path: $path');
      }
      declared[key] = (sha256: hash, size: size, mediaType: mediaType);
    }
    if (!declared.containsKey(entryPoint.toLowerCase()) ||
        declared[entryPoint.toLowerCase()]!.mediaType != 'text/html') {
      throw const FormatException(
          'Dashboard entry point must be declared as HTML.');
    }
    if (mode == 'lasecsimul-core') {
      final simulation = manifest['simulation'];
      if (simulation is! Map ||
          simulation['provider'] != 'lasecsimul-core' ||
          simulation['minimumProtocolVersion'] is! int ||
          simulation['modelPath'] != 'simulation/model.lsproj' ||
          simulation['modelSha256'] is! String ||
          !RegExp(r'^[a-f0-9]{64}$')
              .hasMatch(simulation['modelSha256'] as String) ||
          simulation['sessionPolicy'] != 'isolated') {
        throw const FormatException('Invalid LasecSimul Core declaration.');
      }
      if (simulation['coreModelPath'] != 'simulation/core-model.json' ||
          simulation['coreModelSha256'] is! String ||
          !RegExp(r'^[a-f0-9]{64}$')
              .hasMatch(simulation['coreModelSha256'] as String) ||
          (simulation['coreModelSchemaVersion'] != null &&
              simulation['coreModelSchemaVersion'] != 1)) {
        throw const FormatException(
            'Resolved Core model declaration or schema version is unsupported.');
      }
    }

    final files = <String, Uint8List>{};
    for (final entry in entries.entries) {
      final key = entry.key.toLowerCase();
      if (key == 'manifest.json') continue;
      final expected = declared[key];
      if (expected == null) {
        throw FormatException('Undeclared dashboard file: ${entry.key}');
      }
      if (entry.value.size != expected.size) {
        throw FormatException('Dashboard file size mismatch: ${entry.key}');
      }
      final content = Uint8List.fromList(entry.value.content as List<int>);
      if (sha256.convert(content).toString() != expected.sha256) {
        throw FormatException('Dashboard file hash mismatch: ${entry.key}');
      }
      files[entry.key] = content;
    }
    if (declared.keys
        .any((path) => !files.keys.any((f) => f.toLowerCase() == path))) {
      throw const FormatException(
          'Dashboard manifest references a missing file.');
    }
    if (mode == 'lasecsimul-core' &&
        !files.containsKey('simulation/model.lsproj')) {
      throw const FormatException('Dashboard simulation model is missing.');
    }
    if (mode == 'lasecsimul-core' &&
        !files.containsKey('simulation/core-model.json')) {
      throw const FormatException('Dashboard resolved Core model is missing.');
    }
    if (mode == 'lasecsimul-core' &&
        declared['simulation/model.lsproj']?.sha256 !=
            (manifest['simulation'] as Map)['modelSha256']) {
      throw const FormatException(
          'Dashboard simulation model hash is inconsistent.');
    }
    if (mode == 'lasecsimul-core' &&
        declared['simulation/core-model.json']?.sha256 !=
            (manifest['simulation'] as Map)['coreModelSha256']) {
      throw const FormatException('Resolved Core model hash is inconsistent.');
    }
    if (mode == 'lasecsimul-core') {
      _validateResolvedCoreModel(files['simulation/core-model.json']!);
    }
    if (!files.containsKey('preview.png') ||
        declared['preview.png']?.mediaType != 'image/png' ||
        !_hasPngHeader(files['preview.png']!)) {
      throw const FormatException(
          'Dashboard package requires a valid PNG fallback preview.');
    }
    _validateRuntimePolicy(manifest, declared.keys.toSet());
    return DashboardPackage._(
      manifest,
      Map<String, Uint8List>.unmodifiable(files),
    );
  }

  static void _validateRuntimePolicy(
      Map<String, Object?> manifest, Set<String> declaredPaths) {
    const knownCapabilities = {
      'state',
      'telemetry',
      'parameters',
      'simulation-control',
      'dashboard-events',
      'lab-process',
    };
    final rawCapabilities = manifest['capabilities'] ?? const <Object?>[];
    if (rawCapabilities is! List ||
        rawCapabilities.toSet().length != rawCapabilities.length ||
        rawCapabilities.any(
            (item) => item is! String || !knownCapabilities.contains(item))) {
      throw const FormatException('Dashboard capabilities are invalid.');
    }
    _validateLabProcessContract(manifest, rawCapabilities);

    final sandbox = manifest['sandbox'] ?? strictSandbox;
    if (sandbox != strictSandbox && sandbox != webAssemblySandbox) {
      throw const FormatException('Dashboard sandbox profile is unsupported.');
    }
    if (sandbox == webAssemblySandbox &&
        manifest['mode'] != 'offline-interactive') {
      throw const FormatException(
          'The WebAssembly sandbox is only available to offline packages.');
    }
    final wasmFiles =
        declaredPaths.where((path) => path.endsWith('.wasm')).toList();
    if (sandbox == strictSandbox && wasmFiles.isNotEmpty) {
      throw const FormatException(
          'WebAssembly files require the webassembly sandbox profile.');
    }

    // This runtime currently grants no external permission. A package asking
    // for network, filesystem, native APIs or unknown permissions is rejected
    // instead of silently running with a broader policy than it declared.
    final rawPermissions = manifest['permissions'] ?? const <Object?>[];
    if (rawPermissions is! List || rawPermissions.isNotEmpty) {
      throw const FormatException(
          'Dashboard requests permissions unsupported by this runtime.');
    }

    final rawDependencies = manifest['dependencies'] ?? const <Object?>[];
    if (rawDependencies is! List || rawDependencies.length > 128) {
      throw const FormatException('Dashboard dependencies are invalid.');
    }
    final names = <String>{};
    final dependencyFiles = <String>{};
    for (final raw in rawDependencies) {
      if (raw is! Map) {
        throw const FormatException('Dashboard dependency is invalid.');
      }
      final dependency = Map<String, Object?>.from(raw);
      final name = dependency['name'];
      final version = dependency['version'];
      final license = dependency['license'];
      final rawFiles = dependency['files'];
      if (name is! String ||
          name.trim().isEmpty ||
          name.length > 256 ||
          version is! String ||
          version.trim().isEmpty ||
          version.length > 128 ||
          license is! String ||
          license.trim().isEmpty ||
          license.length > 128 ||
          rawFiles is! List ||
          rawFiles.isEmpty ||
          rawFiles.length > maxFiles) {
        throw const FormatException(
            'Dashboard dependency metadata or license is incomplete.');
      }
      if (!names.add(name.toLowerCase())) {
        throw const FormatException('Duplicate dashboard dependency.');
      }
      for (final rawPath in rawFiles) {
        if (rawPath is! String) {
          throw const FormatException('Dashboard dependency file is invalid.');
        }
        _validatePath(rawPath);
        final path = rawPath.toLowerCase();
        if (!declaredPaths.contains(path) || !dependencyFiles.add(path)) {
          throw const FormatException(
              'Dashboard dependency references a missing or duplicate file.');
        }
      }
    }
    if (declaredPaths.any((path) =>
        path.startsWith('modules/') && !dependencyFiles.contains(path))) {
      throw const FormatException(
          'Dashboard module file has no declared dependency and license.');
    }
  }

  static void _validateLabProcessContract(
      Map<String, Object?> manifest, List<Object?> capabilities) {
    const extensionId = 'lasecsimul.calculus-lab.v1';
    final extensions = manifest['extensions'];
    final rawLab = extensions is Map ? extensions[extensionId] : null;
    final declaresLab = capabilities.contains('lab-process');
    if (!declaresLab && rawLab == null) return;
    if (!declaresLab ||
        extensions is! Map ||
        rawLab is! Map ||
        rawLab['schemaVersion'] != 1 ||
        rawLab['processes'] is! List) {
      throw const FormatException(
          'Dashboard Calculus Lab process contract is invalid.');
    }
    final processes = rawLab['processes'] as List;
    if (processes.isEmpty || processes.length > 128) {
      throw const FormatException(
          'Dashboard Calculus Lab process count is invalid.');
    }
    final activityIds = <String>{};
    final componentIds = <String>{};
    for (final raw in processes) {
      if (raw is! Map ||
          raw['activityId'] is! String ||
          !RegExp(r'^[A-Za-z0-9_.:-]{1,128}$')
              .hasMatch(raw['activityId'] as String) ||
          !activityIds.add(raw['activityId'] as String) ||
          raw['componentId'] is! String ||
          (raw['componentId'] as String).isEmpty ||
          !componentIds.add(raw['componentId'] as String) ||
          !{'tank', 'firstOrder', 'sensor'}.contains(raw['kind']) ||
          raw['periodNs'] is! int ||
          (raw['periodNs'] as int) < 1 ||
          (raw['periodNs'] as int) > 60000000000 ||
          raw['series'] is! List ||
          (raw['series'] as List).isEmpty ||
          (raw['series'] as List).length > 64 ||
          raw['parameters'] is! List ||
          (raw['parameters'] as List).isEmpty ||
          (raw['parameters'] as List).length > 64 ||
          raw['initialValues'] is! Map) {
        throw const FormatException(
            'Dashboard Calculus Lab process binding is invalid.');
      }
      final channelIds = <String>{};
      for (final channel in raw['series'] as List) {
        if (channel is! Map ||
            channel['id'] is! String ||
            (channel['id'] as String).isEmpty ||
            !channelIds.add(channel['id'] as String) ||
            channel['localId'] is! String ||
            !RegExp(r'^[A-Za-z0-9_.-]{1,128}$')
                .hasMatch(channel['localId'] as String) ||
            channel['port'] is! String ||
            !RegExp(r'^[A-Za-z0-9_.-]{1,128}$')
                .hasMatch(channel['port'] as String) ||
            channel['unit'] is! String ||
            channel['interpolation'] is! String) {
          throw const FormatException(
              'Dashboard Calculus Lab series binding is invalid.');
        }
      }
      final parameterIds = <String>{};
      for (final parameter in raw['parameters'] as List) {
        if (parameter is! Map ||
            parameter['id'] is! String ||
            !RegExp(r'^[A-Za-z0-9_.-]{1,128}$')
                .hasMatch(parameter['id'] as String) ||
            !parameterIds.add(parameter['id'] as String) ||
            parameter['localId'] is! String ||
            !RegExp(r'^[A-Za-z0-9_.-]{1,128}$')
                .hasMatch(parameter['localId'] as String) ||
            parameter['property'] is! String ||
            !RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,127}$')
                .hasMatch(parameter['property'] as String) ||
            parameter['minimum'] is! num ||
            parameter['maximum'] is! num ||
            !(parameter['minimum'] as num).isFinite ||
            !(parameter['maximum'] as num).isFinite ||
            (parameter['minimum'] as num) > (parameter['maximum'] as num) ||
            !{'live', 'stop-required'}.contains(parameter['policy']) ||
            !{
              'direct',
              'first-order-gain',
              'first-order-tau',
              'first-order-initial'
            }.contains(parameter['writeKind'])) {
          throw const FormatException(
              'Dashboard Calculus Lab parameter binding is invalid.');
        }
      }
      final initialValues = raw['initialValues'] as Map;
      for (final entry in initialValues.entries) {
        if (entry.key is! String ||
            !parameterIds.contains(entry.key) ||
            entry.value is! num ||
            !(entry.value as num).isFinite) {
          throw const FormatException(
              'Dashboard Calculus Lab initial parameter is invalid.');
        }
      }
    }
  }

  static bool _hasPngHeader(Uint8List bytes) {
    const signature = [137, 80, 78, 71, 13, 10, 26, 10];
    if (bytes.length < 24) return false;
    for (var index = 0; index < signature.length; index++) {
      if (bytes[index] != signature[index]) return false;
    }
    if (String.fromCharCodes(bytes.sublist(12, 16)) != 'IHDR') return false;
    final width =
        (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19];
    final height =
        (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23];
    return width > 0 && height > 0 && width <= 16384 && height <= 16384;
  }

  static void _validateResolvedCoreModel(Uint8List bytes) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map ||
        decoded['components'] is! List ||
        decoded['wires'] is! List) {
      throw const FormatException(
          'Resolved Core model must contain components and wires.');
    }
    final components = decoded['components'] as List;
    final wires = decoded['wires'] as List;
    final rawSubcircuits = decoded['subcircuits'] ?? const <Object?>[];
    if (components.length > 10000 ||
        wires.length > 50000 ||
        rawSubcircuits is! List ||
        rawSubcircuits.length > 256) {
      throw const FormatException(
          'Resolved Core model exceeds runtime limits.');
    }
    final subcircuitIds = <String>{};
    for (final raw in rawSubcircuits) {
      if (raw is! Map ||
          raw['typeId'] is! String ||
          !RegExp(r'^subsystem\.[A-Za-z0-9_.-]{1,240}$')
              .hasMatch(raw['typeId'] as String) ||
          raw['name'] is! String ||
          raw['components'] is! List ||
          (raw['components'] as List).length > 10000 ||
          !subcircuitIds.add(raw['typeId'] as String) ||
          utf8.encode(jsonEncode(raw)).length > 16 * 1024 * 1024) {
        throw const FormatException(
            'Resolved Core model contains an invalid embedded subcircuit.');
      }
    }
    for (final raw in rawSubcircuits) {
      final definition = raw as Map;
      for (final child in definition['components'] as List) {
        if (child is! Map || child['typeId'] is! String) {
          throw const FormatException(
              'Embedded subcircuit contains an invalid component.');
        }
        final childTypeId = child['typeId'] as String;
        if (childTypeId.startsWith('subsystem.') &&
            !subcircuitIds.contains(childTypeId)) {
          throw const FormatException(
              'Embedded subcircuit references a missing definition.');
        }
      }
    }
    final ids = <String>{};
    final pinsByComponent = <String, Set<String>>{};
    for (final raw in components) {
      if (raw is! Map ||
          raw['id'] is! String ||
          !(raw['id'] as String).isNotEmpty ||
          (raw['id'] as String).length > 128 ||
          raw['typeId'] is! String ||
          !RegExp(r'^[A-Za-z0-9._-]{1,256}$')
              .hasMatch(raw['typeId'] as String) ||
          raw['properties'] is! Map ||
          raw['pins'] is! List ||
          (raw['pins'] as List).length > 256 ||
          raw.containsKey('fpga') ||
          raw.containsKey('plc') ||
          !ids.add(raw['id'] as String)) {
        throw const FormatException(
            'Resolved Core model contains an invalid or non-portable component.');
      }
      final componentId = raw['id'] as String;
      final properties = raw['properties'] as Map;
      if (properties.keys.any((key) => key is! String) ||
          utf8.encode(jsonEncode(properties)).length > 1024 * 1024) {
        throw const FormatException(
            'Resolved Core component properties are invalid or too large.');
      }
      final pins = <String>{};
      for (final rawPin in raw['pins'] as List) {
        if (rawPin is! Map ||
            rawPin['id'] is! String ||
            (rawPin['id'] as String).isEmpty ||
            rawPin['x'] is! num ||
            rawPin['y'] is! num ||
            !(rawPin['x'] as num).isFinite ||
            !(rawPin['y'] as num).isFinite ||
            !pins.add(rawPin['id'] as String)) {
          throw const FormatException(
              'Resolved Core component has invalid pins.');
        }
      }
      pinsByComponent[componentId] = pins;
      final typeId = raw['typeId'] as String;
      if (typeId.startsWith('subsystem.') && !subcircuitIds.contains(typeId)) {
        throw const FormatException(
            'Resolved Core model is missing a component subcircuit definition.');
      }
    }
    for (final raw in wires) {
      if (raw is! Map ||
          raw['from'] is! Map ||
          raw['to'] is! Map ||
          !ids.contains((raw['from'] as Map)['componentId']) ||
          !ids.contains((raw['to'] as Map)['componentId'])) {
        throw const FormatException(
            'Resolved Core model contains an unresolved wire.');
      }
      final from = raw['from'] as Map;
      final to = raw['to'] as Map;
      final fromPins = pinsByComponent[from['componentId']];
      final toPins = pinsByComponent[to['componentId']];
      if (from['pinId'] is! String ||
          to['pinId'] is! String ||
          !fromPins!.contains(from['pinId']) ||
          !toPins!.contains(to['pinId'])) {
        throw const FormatException(
            'Resolved Core model contains an unresolved pin.');
      }
    }
  }

  static void _validatePath(String value, {bool directory = false}) {
    final path = directory && value.endsWith('/')
        ? value.substring(0, value.length - 1)
        : value;
    if (path.isEmpty ||
        path.startsWith('/') ||
        path.contains('\\') ||
        path.contains(':') ||
        path.contains('\u0000')) {
      throw FormatException('Unsafe dashboard package path: $value');
    }
    final segments = path.split('/');
    if (segments.any(
        (segment) => segment.isEmpty || segment == '.' || segment == '..')) {
      throw FormatException('Unsafe dashboard package path: $value');
    }
  }

  static Map<String, Object?> _freezeJsonMap(Map<String, Object?> value) {
    return _freezeMap(value);
  }

  static Map<String, Object?> _freezeMap(Map<String, Object?> input) =>
      Map<String, Object?>.unmodifiable({
        for (final entry in input.entries) entry.key: _freezeValue(entry.value),
      });

  static Object? _freezeValue(Object? item) {
    if (item is Map) return _freezeMap(Map<String, Object?>.from(item));
    if (item is List) return List<Object?>.unmodifiable(item.map(_freezeValue));
    return item;
  }
}
