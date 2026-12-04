import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import '../domain/dashboard_activity.dart';
import '../domain/dashboard_runtime_bridge.dart';
import 'dashboard_core_compatibility.dart';
import 'dashboard_core_readout.dart';
import 'dashboard_package.dart';
import '../domain/lasecsimul_simulation_gate.dart';

/// Starts a private, per-dashboard Core process. The native Windows channel
/// transports NDJSON; this layer owns protocol versioning and package allowlists.
class DashboardCoreProvider {
  static const _channel = MethodChannel('lazec_slide_flow/dashboard_core');
  static bool get isSupportedPlatform => Platform.isWindows;

  static Future<bool> isRuntimeAvailable() async {
    if (!LasecSimulSimulationGate.enabled) return false;
    if (!Platform.isWindows) return false;
    String? executable;
    try {
      executable = await _findCoreExecutable();
    } catch (_) {
      return false;
    }
    if (executable == null) return false;

    // A file can exist while carrying an old or incompatible Core. Probe the
    // same handshake used by a real session so the PowerPoint consent screen
    // does not advertise a runtime that will fail only after the presenter
    // clicks Run.
    final connection = _DashboardCoreConnection(
      executablePath: executable,
      pipeName: 'lasec-dashboard-probe-${_randomToken(24)}',
    );
    try {
      await connection.open();
      return true;
    } catch (_) {
      return false;
    } finally {
      await connection.close(timeout: const Duration(seconds: 3));
    }
  }

  static Future<DashboardRuntimeBridgeSession?> create({
    required String activityId,
    required String slideId,
    required DashboardActivity activity,
    required DashboardPackage package,
  }) async {
    if (LasecSimulSimulationGate.blocksMode(package.mode)) return null;
    if (!Platform.isWindows || package.mode != 'lasecsimul-core') return null;
    final executable = await _findCoreExecutable();
    if (executable == null) {
      throw StateError(
          'Não encontrei o Core instalado do LasecSimul. Instale a extensão LasecSimul no VS Code e tente novamente.');
    }
    final bytes = package.resolvedCoreModel;
    if (bytes == null) {
      throw const FormatException(
          'O pacote não contém o modelo Core resolvido.');
    }
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map ||
        decoded['components'] is! List ||
        decoded['wires'] is! List) {
      throw const FormatException('O modelo Core do dashboard é inválido.');
    }
    final pipeName = 'lasec-dashboard-${_randomToken(24)}';
    final sessionId = _randomToken(32);
    final connection = _DashboardCoreConnection(
        executablePath: executable, pipeName: pipeName);
    _DashboardSimulationSession? session;
    try {
      session = _DashboardSimulationSession(
        core: connection,
        model: Map<String, Object?>.from(decoded),
        manifest: package.manifest,
        sessionId: sessionId,
      );
      await connection.open();
      await session.start();
      return DashboardRuntimeBridgeSession(
          sessionId: sessionId, handle: session.handle, close: session.close);
    } catch (_) {
      await session?.close();
      await connection.close();
      rethrow;
    }
  }

  static Future<String?> _findCoreExecutable() async {
    final env = Platform.environment;
    final configuredCore = env['LASECSIMUL_CORE_PATH']?.trim();
    if (configuredCore != null && configuredCore.isNotEmpty) {
      final configuredFile = File(configuredCore);
      if (await configuredFile.exists()) {
        return configuredFile.absolute.path;
      }
    }
    final roots = <String>{};
    final override = env['LASECSIMUL_EXTENSION_PATH'];
    if (override != null && override.isNotEmpty) {
      roots.add(override);
    }
    final user = env['USERPROFILE'];
    if (user != null && user.isNotEmpty) {
      for (final editor in ['.vscode', '.vscode-insiders', '.vscode-oss']) {
        roots.add(
            '$user${Platform.pathSeparator}$editor${Platform.pathSeparator}extensions');
      }
    }
    final appData = env['APPDATA'];
    if (appData != null && appData.isNotEmpty) {
      for (final editor in ['Code', 'Code - Insiders', 'VSCodium']) {
        roots.add(
            '$appData${Platform.pathSeparator}$editor${Platform.pathSeparator}extensions');
      }
    }
    final candidates = <({String path, String version, DateTime modified})>[];
    for (final root in roots) {
      final directory = Directory(root);
      if (!await directory.exists()) {
        continue;
      }
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! Directory ||
            !entity.path
                .split(Platform.pathSeparator)
                .last
                .toLowerCase()
                .startsWith('josuemoraisgh.lasecsimul-')) {
          continue;
        }
        try {
          final metadata = jsonDecode(
              await File('${entity.path}${Platform.pathSeparator}package.json')
                  .readAsString());
          if (metadata is! Map ||
              metadata['publisher'] != 'josuemoraisgh' ||
              metadata['name'] != 'lasecsimul') {
            continue;
          }
          final version = metadata['version'] is String
              ? metadata['version'] as String
              : '0.0.0';
          for (final relative in [
            'bundled/core/build/lasecsimul-core.exe',
            'bundled/core/build/Release/lasecsimul-core.exe',
            'bundled/core/build/RelWithDebInfo/lasecsimul-core.exe',
            'bundled/core/build/Debug/lasecsimul-core.exe',
          ]) {
            final binary = File(
                '${entity.path}${Platform.pathSeparator}${relative.replaceAll('/', Platform.pathSeparator)}');
            if (await binary.exists()) {
              candidates.add((
                path: binary.path,
                version: version,
                modified: await binary.lastModified()
              ));
              break;
            }
          }
        } on FileSystemException {
          continue;
        } on FormatException {
          continue;
        }
      }
    }
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final version = _compareVersions(b.version, a.version);
      return version != 0 ? version : b.modified.compareTo(a.modified);
    });
    return candidates.first.path;
  }

  static int _compareVersions(String left, String right) {
    final a = left
        .split(RegExp(r'[^0-9]+'))
        .where((part) => part.isNotEmpty)
        .map((part) => int.tryParse(part) ?? 0)
        .toList();
    final b = right
        .split(RegExp(r'[^0-9]+'))
        .where((part) => part.isNotEmpty)
        .map((part) => int.tryParse(part) ?? 0)
        .toList();
    for (var i = 0; i < max(a.length, b.length); i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av != bv) return av.compareTo(bv);
    }
    return 0;
  }

  static String _randomToken(int length) {
    final random = Random.secure();
    const alphabet =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    return List.generate(
        length, (_) => alphabet[random.nextInt(alphabet.length)]).join();
  }
}

class _DashboardCoreConnection {
  final String executablePath;
  final String pipeName;
  int _requestId = 0;
  bool _opened = false;
  Future<void> _queue = Future<void>.value();

  _DashboardCoreConnection(
      {required this.executablePath, required this.pipeName});

  Future<void> open() async {
    final connectedId =
        await DashboardCoreProvider._channel.invokeMethod<String>('open', {
      'executablePath': executablePath,
      'pipeName': pipeName,
    });
    if (connectedId != pipeName) {
      throw StateError('O canal nativo abriu uma sessão inesperada.');
    }
    _opened = true;
    final hello = await request(
        'hello', {'clientVersion': '0.1.0'},
        timeout: const Duration(seconds: 5));
    if (hello is! Map) {
      throw StateError('O LasecSimul Core retornou um handshake inválido.');
    }
    final serverVersion = hello['serverVersion'];
    if (serverVersion is! String || serverVersion.trim().isEmpty) {
      throw StateError('O LasecSimul Core não informou a versão do binário.');
    }
    final protocol = hello['protocolVersion'];
    if (protocol != DashboardCoreCompatibility.protocolVersion) {
      throw StateError(
          'O LasecSimul Core $serverVersion usa um protocolo incompatível.');
    }
    if (!DashboardCoreCompatibility.supports(
        protocol: protocol as int, coreVersion: serverVersion)) {
      throw StateError(
          'A versão do LasecSimul Core $serverVersion ainda não foi validada para dashboards.');
    }
  }

  Future<Object?> request(String type, Object payload,
      {Duration timeout = const Duration(seconds: 120)}) async {
    final previous = _queue;
    final done = Completer<void>();
    _queue = done.future;
    await previous;
    try {
      if (!_opened && type != 'hello') {
        throw StateError('A conexão com o Core não está aberta.');
      }
      final id = '${++_requestId}';
      final line = jsonEncode({
        'id': id,
        'type': type,
        'payload': payload,
        'protocolVersion': DashboardCoreCompatibility.protocolVersion
      });
      final deadline = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(deadline)) {
        var raw = await DashboardCoreProvider._channel.invokeMethod<String>(
            'exchange', {'sessionId': pipeName, 'line': line});
        if (raw == null) {
          throw StateError('O Core retornou uma resposta IPC vazia.');
        }
        var response = jsonDecode(raw);
        while (response is! Map || response['id'] != id) {
          raw = await DashboardCoreProvider._channel
              .invokeMethod<String>('read', {'sessionId': pipeName});
          if (raw == null) {
            throw StateError('O Core retornou uma resposta IPC vazia.');
          }
          response = jsonDecode(raw);
        }
        if (response['ok'] != true) {
          throw StateError(response['error']?.toString() ??
              'O Core rejeitou o comando $type.');
        }
        return response['payload'];
      }
      throw TimeoutException('O Core não respondeu ao comando $type.', timeout);
    } finally {
      done.complete();
    }
  }

  Future<void> close({Duration timeout = const Duration(seconds: 120)}) async {
    if (!_opened) return;
    try {
      await request('shutdown', const {}, timeout: timeout);
    } catch (_) {/* Core may already have exited. */}
    _opened = false;
    await DashboardCoreProvider._channel
        .invokeMethod<void>('close', {'sessionId': pipeName});
  }
}

class _DashboardSimulationSession {
  final _DashboardCoreConnection core;
  final Map<String, Object?> model;
  final Map<String, Object?> manifest;
  final String sessionId;
  Directory? _subcircuitDirectory;
  final Map<String, String> _instanceByComponent = {};
  final Map<String, int> _historySinceNsByOutput = {};
  final Map<String, int> _historyTotalRecordedByOutput = {};
  final Map<String, int> _historyOverwrittenByOutput = {};
  final Map<String, int> _historyClearedByOutput = {};
  final Map<String, int> _historyClockRewindsByOutput = {};
  final Map<String, int> _historyExplicitResetsByOutput = {};
  final Map<String, Map<String, Object?>> _boundaryByComponent = {};
  final Map<String, Object?> _parameterValues = {};
  final Map<String, Map<String, Object?>> _labProcessByActivity = {};
  final Map<String, _DashboardLabSeriesSubscription> _labSeriesByActivity = {};
  final Map<String, Map<String, double>> _labValuesByActivity = {};
  String _labRunStatus = 'stopped';
  bool _closed = false;

  _DashboardSimulationSession(
      {required this.core,
      required this.model,
      required this.manifest,
      required this.sessionId}) {
    _validateBindings();
  }

  Future<void> start() async {
    await _registerEmbeddedSubcircuits();
    await core.request(
        'setSimulationConfig', model['simulationConfig'] ?? const {});
    await core.request(
        'setModelWorkspace', {'variables': model['workspace'] ?? const []});
    for (final raw in model['components'] as List) {
      if (raw is! Map) {
        throw const FormatException('Componente Core inválido.');
      }
      final component = Map<String, Object?>.from(raw);
      final response = await core.request('addComponent', {
        'typeId': component['typeId'],
        'properties': component['properties'] ?? const {},
        'pins': component['pins'] ?? const [],
        'instanceName': component['instanceName'] ?? component['id'],
        'signalAliases': component['signalAliases'] ?? const [],
      });
      if (response is! Map || response['instanceId'] is! String) {
        throw StateError('O Core não criou o componente ${component['id']}.');
      }
      final componentId = component['id'] as String;
      _instanceByComponent[componentId] = response['instanceId'] as String;
      for (final key in ['exposedPins', 'exposedSignalPins']) {
        final exposed = response[key];
        if (exposed is Map) {
          _boundaryByComponent
              .putIfAbsent(componentId, () => {})
              .addAll(Map<String, Object?>.from(exposed));
        }
      }
      final overrides = component['childPropertyOverrides'];
      if (overrides is List) {
        for (final rawOverride in overrides) {
          if (rawOverride is! Map) {
            throw const FormatException(
                'Override interno de subsistema inválido.');
          }
          final override = Map<String, Object?>.from(rawOverride);
          await core.request('setSubcircuitChildProperty', {
            'instanceId': response['instanceId'],
            'localId': override['innerComponentId'],
            'name': override['name'],
            'value': override['value'],
          });
        }
      }
    }
    for (final raw in model['wires'] as List) {
      if (raw is! Map || raw['from'] is! Map || raw['to'] is! Map) {
        throw const FormatException('Fio Core inválido.');
      }
      final from =
          _resolveEndpoint(Map<String, Object?>.from(raw['from'] as Map));
      final to = _resolveEndpoint(Map<String, Object?>.from(raw['to'] as Map));
      await core.request('connectWire', {'from': from, 'to': to});
    }
    await _prepareLabProcesses();
    _restoreParameterValues();
    if (_labProcessByActivity.isEmpty) {
      await core.request('start', const {});
      _labRunStatus = 'running';
    }
  }

  Future<void> _prepareLabProcesses() async {
    final extensions = manifest['extensions'];
    if (extensions == null) return;
    if (extensions is! Map) {
      throw const FormatException('ExtensÃµes do pacote Dashboard invÃ¡lidas.');
    }
    final rawLab = extensions['lasecsimul.calculus-lab.v1'];
    if (rawLab == null) return;
    if (rawLab is! Map ||
        rawLab['schemaVersion'] != 1 ||
        rawLab['processes'] is! List) {
      throw const FormatException(
          'Contrato do LaboratÃ³rio de CÃ¡lculo invÃ¡lido.');
    }
    final processes = rawLab['processes'] as List;
    if (processes.isEmpty || processes.length > 128) {
      throw const FormatException(
          'Quantidade de atividades de processo invÃ¡lida.');
    }
    for (final raw in processes) {
      if (raw is! Map) {
        throw const FormatException('Atividade de processo invÃ¡lida.');
      }
      final process = Map<String, Object?>.from(raw);
      final activityId = process['activityId'];
      final componentId = process['componentId'];
      final kind = process['kind'];
      final periodNs = process['periodNs'];
      final rawSeries = process['series'];
      final rawParameters = process['parameters'];
      final initialValues = process['initialValues'];
      if (activityId is! String ||
          !RegExp(r'^[A-Za-z0-9_.:-]{1,128}$').hasMatch(activityId) ||
          componentId is! String ||
          !_instanceByComponent.containsKey(componentId) ||
          !{'tank', 'firstOrder', 'sensor'}.contains(kind) ||
          periodNs is! int ||
          periodNs < 1 ||
          periodNs > 60000000000 ||
          rawSeries is! List ||
          rawSeries.isEmpty ||
          rawSeries.length > 64 ||
          rawParameters is! List ||
          rawParameters.isEmpty ||
          rawParameters.length > 64 ||
          initialValues is! Map ||
          _labProcessByActivity.containsKey(activityId)) {
        throw const FormatException(
            'DefiniÃ§Ã£o de processo do LaboratÃ³rio invÃ¡lida.');
      }
      final channelIds = <String>{};
      for (final rawChannel in rawSeries) {
        if (rawChannel is! Map ||
            rawChannel['id'] is! String ||
            rawChannel['localId'] is! String ||
            rawChannel['port'] is! String ||
            !RegExp(r'^[A-Za-z0-9_.-]{1,128}$')
                .hasMatch(rawChannel['localId']) ||
            !RegExp(r'^[A-Za-z0-9_.-]{1,128}$').hasMatch(rawChannel['port']) ||
            !channelIds.add(rawChannel['id'] as String)) {
          throw const FormatException(
              'Canal de sÃ©rie do LaboratÃ³rio invÃ¡lido.');
        }
      }
      final parameterIds = <String>{};
      for (final rawParameter in rawParameters) {
        if (rawParameter is! Map ||
            rawParameter['id'] is! String ||
            rawParameter['localId'] is! String ||
            rawParameter['property'] is! String ||
            !RegExp(r'^[A-Za-z0-9_.-]{1,128}$')
                .hasMatch(rawParameter['localId'] as String) ||
            !RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,127}$')
                .hasMatch(rawParameter['property'] as String) ||
            rawParameter['minimum'] is! num ||
            rawParameter['maximum'] is! num ||
            !(rawParameter['minimum'] as num).isFinite ||
            !(rawParameter['maximum'] as num).isFinite ||
            (rawParameter['minimum'] as num) >
                (rawParameter['maximum'] as num) ||
            !{'live', 'stop-required'}.contains(rawParameter['policy']) ||
            !{
              'direct',
              'first-order-gain',
              'first-order-tau',
              'first-order-initial'
            }.contains(rawParameter['writeKind']) ||
            !parameterIds.add(rawParameter['id'] as String)) {
          throw const FormatException('ParÃ¢metro do LaboratÃ³rio invÃ¡lido.');
        }
      }
      for (final entry in initialValues.entries) {
        if (entry.key is! String ||
            entry.value is! num ||
            !entry.value.isFinite ||
            !parameterIds.contains(entry.key)) {
          throw const FormatException(
              'Valor inicial de parÃ¢metro do LaboratÃ³rio invÃ¡lido.');
        }
      }
      _labProcessByActivity[activityId] = process;
      _labValuesByActivity[activityId] = Map<String, double>.from(
        initialValues.map((key, value) =>
            MapEntry(key.toString(), (value as num).toDouble())),
      );
    }
    final plantComponentIds = <String>{};
    for (final entry in _labProcessByActivity.entries) {
      final process = entry.value;
      final componentId = process['componentId'] as String;
      if (!plantComponentIds.add(componentId)) {
        throw const FormatException(
            'Duas atividades de processo nÃ£o podem compartilhar a mesma planta no PowerPoint.');
      }
      final parentInstanceId = _instanceByComponent[componentId]!;
      final values = _labValuesByActivity[entry.key]!;
      for (final id in values.keys.toList()) {
        await _setLabParameter(process, parentInstanceId, id, values[id]!,
            checkRunningPolicy: false);
      }
      final channels = <Map<String, Object?>>[];
      for (final rawChannel in process['series'] as List) {
        final channel = Map<String, Object?>.from(rawChannel as Map);
        final child = await core.request('getSubcircuitChildInstanceId', {
          'instanceId': parentInstanceId,
          'localId': channel['localId'],
        });
        if (child is! Map || child['instanceId'] is! String) {
          throw const FormatException(
              'O Core nÃ£o resolveu o canal interno da planta.');
        }
        channel['instanceId'] = child['instanceId'];
        channels.add(channel);
      }
      final response = await core.request('subscribeSeries', {
        'channels': [
          for (final channel in channels)
            {
              'instanceId': channel['instanceId'],
              'port': channel['port'],
              'element': 0
            },
        ],
        'periodNs': process['periodNs'],
        'capacityRows': 65536,
      });
      if (response is! Map || response['subscriptionId'] is! int) {
        throw const FormatException(
            'O Core nÃ£o criou a assinatura de sÃ©ries da planta.');
      }
      _labSeriesByActivity[entry.key] = _DashboardLabSeriesSubscription(
        subscriptionId: response['subscriptionId'] as int,
        channels: channels,
        columnIds: (process['series'] as List)
            .map((raw) => (raw as Map)['id'] as String)
            .toList(),
      );
    }
  }

  /// Subcircuit definitions travel inside the validated dashboard package. The Core IPC currently
  /// accepts definitions by path, so materialize only these JSON manifests in a private temporary
  /// directory for the lifetime of this isolated Core session.
  Future<void> _registerEmbeddedSubcircuits() async {
    final rawDefinitions = model['subcircuits'];
    if (rawDefinitions == null) return;
    if (rawDefinitions is! List || rawDefinitions.length > 256) {
      throw const FormatException(
          'Lista de subsistemas do modelo Core invÃ¡lida.');
    }
    if (rawDefinitions.isEmpty) return;
    final directory =
        await Directory.systemTemp.createTemp('lazec-dashboard-subcircuits-');
    _subcircuitDirectory = directory;
    final seen = <String>{};
    for (var index = 0; index < rawDefinitions.length; index++) {
      final raw = rawDefinitions[index];
      if (raw is! Map) {
        throw const FormatException('DefiniÃ§Ã£o de subsistema invÃ¡lida.');
      }
      final definition = Map<String, Object?>.from(raw);
      final typeId = definition['typeId'];
      if (typeId is! String ||
          !RegExp(r'^[A-Za-z0-9_.@-]{1,256}$').hasMatch(typeId) ||
          !seen.add(typeId) ||
          definition['components'] is! List) {
        throw const FormatException(
            'Identidade ou componentes de subsistema invÃ¡lidos.');
      }
      definition.remove('faceplate');
      definition.remove('origin');
      final file = File(
          '${directory.path}${Platform.pathSeparator}subcircuit-$index.lssubcircuit');
      await file.writeAsString('${jsonEncode(definition)}\n', flush: true);
      await core.request('registerAdhocSubcircuit', {
        'path': file.path,
        'replace': true,
        'returnPayload': false,
      });
    }
  }

  void _restoreParameterValues() {
    _parameterValues.clear();
    final rawBindings = manifest['bindings'];
    if (rawBindings is! Map || rawBindings['parameters'] is! Map) return;
    final parameterBindings = rawBindings['parameters'] as Map;
    for (final entry in parameterBindings.entries) {
      if (entry.value is! Map) continue;
      final binding = Map<String, Object?>.from(entry.value as Map);
      final componentId = binding['componentId'];
      final property = binding['property'];
      if (componentId is! String || property is! String) continue;
      for (final raw in model['components'] as List) {
        if (raw is! Map ||
            raw['id'] != componentId ||
            raw['properties'] is! Map) {
          continue;
        }
        final properties = raw['properties'] as Map;
        if (properties.containsKey(property)) {
          _parameterValues[entry.key.toString()] = properties[property];
        }
        break;
      }
    }
  }

  Future<Object?> handle(DashboardBridgeRequest request) async {
    if (_closed) {
      throw StateError('Sessão do dashboard encerrada.');
    }
    if (request.sessionId != sessionId) {
      throw const FormatException('Token da sessão do dashboard inválido.');
    }
    final rawBindings = manifest['bindings'];
    if (rawBindings is! Map) {
      throw const FormatException('Bindings do dashboard inválidos.');
    }
    final bindings = Map<String, Object?>.from(rawBindings);
    switch (request.type) {
      case 'parameters.get':
        _requireCapability('parameters');
        return Map<String, Object?>.from(_parameterValues);
      case 'parameters.set':
        _requireCapability('parameters');
        final name = request.payload['name'];
        final value = request.payload['value'];
        final parameters = bindings['parameters'];
        if (name is! String || parameters is! Map || parameters[name] is! Map) {
          throw const FormatException('Parâmetro não autorizado pelo pacote.');
        }
        final binding = Map<String, Object?>.from(parameters[name] as Map);
        if (!_isAllowedValue(value, binding['schema'])) {
          throw const FormatException('Valor fora do schema do parâmetro.');
        }
        final instanceId = _instanceByComponent[binding['componentId']];
        if (instanceId == null) {
          throw const FormatException('Binding de parâmetro inválido.');
        }
        await core.request('setProperty', {
          'instanceId': instanceId,
          'name': binding['property'],
          'value': value
        });
        _parameterValues[name] = value;
        return true;
      case 'telemetry.get':
        _requireCapability('telemetry');
        return _readBindings(bindings['outputs']);
      case 'simulation.start':
        _requireControl(bindings, 'resume');
        await core.request('resume', const {});
        _labRunStatus = 'running';
        return true;
      case 'simulation.pause':
        _requireControl(bindings, 'pause');
        await core.request('pause', const {});
        _labRunStatus = 'paused';
        return true;
      case 'simulation.reset':
        _requireControl(bindings, 'reset');
        await _reset();
        _labRunStatus = 'running';
        return true;
      case 'simulation.step':
        _requireControl(bindings, 'step');
        await core.request('step', const {});
        return true;
      case 'lab.process':
        _requireCapability('lab-process');
        return _handleLabProcess(request.payload);
      case 'event.emit':
        _requireCapability('dashboard-events');
        return {'accepted': true};
      default:
        throw const FormatException(
            'Operação não suportada pelo provider Core.');
    }
  }

  Future<Object?> _handleLabProcess(Map<String, Object?> payload) async {
    final operation = payload['operation'];
    final activityId = payload['activityId'];
    if (operation is! String || activityId is! String) {
      throw const FormatException('OperaÃ§Ã£o do LaboratÃ³rio invÃ¡lida.');
    }
    final process = _labProcessByActivity[activityId];
    if (process == null) {
      throw const FormatException(
          'Atividade de processo nÃ£o autorizada pelo pacote.');
    }
    final componentId = process['componentId'] as String;
    final parentInstanceId = _instanceByComponent[componentId]!;
    switch (operation) {
      case 'run':
        final bindings = manifest['bindings'] as Map;
        _requireControl(Map<String, Object?>.from(bindings), 'resume');
        await core.request('start', const {});
        _labRunStatus = 'running';
        return {'status': _labRunStatus};
      case 'pause':
        final bindings = manifest['bindings'] as Map;
        _requireControl(Map<String, Object?>.from(bindings), 'pause');
        await core.request('pause', const {});
        _labRunStatus = 'paused';
        return {'status': _labRunStatus};
      case 'restart':
        final bindings = manifest['bindings'] as Map;
        _requireControl(Map<String, Object?>.from(bindings), 'reset');
        final parameters = payload['parameters'];
        if (parameters is! Map) {
          throw const FormatException('ParÃ¢metros de reinÃ­cio invÃ¡lidos.');
        }
        final targetValues =
            Map<String, double>.from(_labValuesByActivity[activityId]!);
        for (final entry in parameters.entries) {
          if (entry.key is! String ||
              entry.value is! num ||
              !(entry.value as num).isFinite) {
            throw const FormatException('Invalid restart parameter.');
          }
          Map? spec;
          for (final rawParameter in process['parameters'] as List) {
            if (rawParameter is Map && rawParameter['id'] == entry.key) {
              spec = rawParameter;
              break;
            }
          }
          if (spec == null ||
              (entry.value as num) < (spec['minimum'] as num) ||
              (entry.value as num) > (spec['maximum'] as num)) {
            throw const FormatException(
                'Restart parameter is outside its contract.');
          }
          targetValues[entry.key as String] = (entry.value as num).toDouble();
        }
        if (process['kind'] == 'sensor' &&
            (targetValues['pmax'] ?? double.negativeInfinity) <=
                (targetValues['pmin'] ?? double.infinity)) {
          throw const FormatException('Pmax must be greater than Pmin.');
        }
        await core.request('stop', const {});
        _labRunStatus = 'stopped';
        for (final entry in parameters.entries) {
          if (entry.key is! String ||
              entry.value is! num ||
              !(entry.value as num).isFinite) {
            throw const FormatException('ParÃ¢metro de reinÃ­cio invÃ¡lido.');
          }
          await _setLabParameter(process, parentInstanceId, entry.key as String,
              (entry.value as num).toDouble(),
              checkRunningPolicy: false);
        }
        return {'status': _labRunStatus};
      case 'setParameter':
        final id = payload['id'];
        final value = payload['value'];
        if (id is! String || value is! num || !value.isFinite) {
          throw const FormatException('ParÃ¢metro do LaboratÃ³rio invÃ¡lido.');
        }
        return _setLabParameter(process, parentInstanceId, id, value.toDouble(),
            checkRunningPolicy: true);
      case 'drain':
        return _drainLabSeries(activityId);
      default:
        throw const FormatException(
            'OperaÃ§Ã£o do LaboratÃ³rio nÃ£o autorizada.');
    }
  }

  Future<Object?> _setLabParameter(Map<String, Object?> process,
      String parentInstanceId, String id, double value,
      {required bool checkRunningPolicy}) async {
    Map<String, Object?>? parameter;
    for (final raw in process['parameters'] as List) {
      if (raw is Map && raw['id'] == id) {
        parameter = Map<String, Object?>.from(raw);
        break;
      }
    }
    if (parameter == null) {
      throw const FormatException(
          'ParÃ¢metro nÃ£o autorizado para esta atividade.');
    }
    if (value < (parameter['minimum'] as num) ||
        value > (parameter['maximum'] as num)) {
      throw const FormatException(
          'Valor fora da faixa autorizada para o parÃ¢metro.');
    }
    if (checkRunningPolicy &&
        parameter['policy'] == 'stop-required' &&
        _labRunStatus != 'stopped') {
      throw const FormatException(
          'Este parÃ¢metro sÃ³ pode ser alterado com a simulaÃ§Ã£o parada. Use Reiniciar.');
    }
    final values = _labValuesByActivity[process['activityId'] as String]!;
    if (process['kind'] == 'sensor' &&
        ((id == 'pmin' && value >= (values['pmax'] ?? double.infinity)) ||
            (id == 'pmax' &&
                value <= (values['pmin'] ?? double.negativeInfinity)))) {
      throw const FormatException('Pmax must be greater than Pmin.');
    }
    final writes = _labParameterWrites(parameter, value, values);
    Object? appliedAtNs;
    for (final entry in writes.entries) {
      final result = await core.request('setSubcircuitChildProperty', {
        'instanceId': parentInstanceId,
        'localId': parameter['localId'],
        'name': entry.key,
        'value': entry.value,
      });
      if (result is Map && result['appliedAtNs'] is num) {
        appliedAtNs = result['appliedAtNs'];
      }
    }
    values[id] = value;
    return {
      'accepted': true,
      if (appliedAtNs != null) 'appliedAtNs': appliedAtNs
    };
  }

  Map<String, Object> _labParameterWrites(Map<String, Object?> parameter,
      double value, Map<String, double> current) {
    switch (parameter['writeKind']) {
      case 'first-order-gain':
        final tau = current['tau'] ?? 5;
        final pole = exp(-0.01 / tau);
        return {'Numerator': '[${_labNumber(value * (1 - pole))}]'};
      case 'first-order-tau':
        final gain = current['K'] ?? 2;
        final pole = exp(-0.01 / value);
        return {
          'Numerator': '[${_labNumber(gain * (1 - pole))}]',
          'Denominator': '[1 ${_labNumber(-pole)}]',
        };
      case 'first-order-initial':
        final tau = current['tau'] ?? 5;
        final gain = current['K'] ?? 2;
        final numerator = gain * (1 - exp(-0.01 / tau));
        if (numerator == 0 || !numerator.isFinite) {
          throw const FormatException(
              'NÃ£o foi possÃ­vel converter o estado inicial da planta.');
        }
        return {'InitialStates': _labNumber(value / numerator)};
      case 'direct':
        return {parameter['property'] as String: value};
      default:
        throw const FormatException(
            'Regra de escrita de parÃ¢metro desconhecida.');
    }
  }

  static String _labNumber(double value) =>
      double.parse(value.toStringAsPrecision(15)).toString();

  Future<Object?> _drainLabSeries(String activityId) async {
    final store = _labSeriesByActivity[activityId];
    if (store == null) {
      throw const FormatException('A atividade nÃ£o possui sÃ©ries Core.');
    }
    final response = await core.request('getTelemetryFrame', {
      'subscription': {
        'items': const [],
        'probes': const [],
        'series': [
          {
            'subscriptionId': store.subscriptionId,
            if (store.generation != null) 'generation': store.generation,
            'sinceSeq': store.nextSeq,
            'sinceEventSeq': store.nextEventSeq,
            'columns': store.columnIds.length,
          }
        ],
      },
      'sinceGeneration': 0,
    });
    if (response is! Map ||
        response['groups'] is! Map ||
        (response['groups'] as Map)['series'] is! List) {
      throw const FormatException(
          'O Core retornou um lote de sÃ©ries invÃ¡lido.');
    }
    final chunks = (response['groups'] as Map)['series'] as List;
    if (chunks.isEmpty || chunks.first is! Map) return null;
    final chunk = Map<String, Object?>.from(chunks.first as Map);
    if (chunk['missing'] == true ||
        chunk['subscriptionId'] != store.subscriptionId ||
        chunk['generation'] is! int ||
        chunk['toSeq'] is! int ||
        chunk['nextEventSeq'] is! int ||
        chunk['tNs'] is! List ||
        chunk['columns'] is! List ||
        chunk['events'] is! List) {
      throw const FormatException(
          'O Core retornou uma sÃ©rie ausente ou malformada.');
    }
    final generation = chunk['generation'] as int;
    final reset = store.generation != generation;
    final rawTimes = chunk['tNs'] as List;
    final rawColumns = chunk['columns'] as List;
    if (rawColumns.length != store.columnIds.length ||
        rawColumns.any(
            (column) => column is! List || column.length != rawTimes.length)) {
      throw const FormatException(
          'As colunas da sÃ©rie Core nÃ£o correspondem ao contrato do LaboratÃ³rio.');
    }
    final times = rawTimes.map((item) {
      if (item is! num || !item.isFinite) {
        throw const FormatException('Tempo de amostra Core invÃ¡lido.');
      }
      return item.toDouble() * 1e-9;
    }).toList();
    final columns = rawColumns
        .map((rawColumn) => (rawColumn as List).map((item) {
              if (item is! num || !item.isFinite) {
                throw const FormatException(
                    'Valor de sÃ©rie Core nÃ£o resolvido.');
              }
              return item.toDouble();
            }).toList())
        .toList();
    final events = (chunk['events'] as List).map((rawEvent) {
      if (rawEvent is! Map ||
          rawEvent['tNs'] is! num ||
          !{'start', 'parameter'}.contains(rawEvent['kind'])) {
        throw const FormatException('Evento de sÃ©rie Core invÃ¡lido.');
      }
      return <String, Object?>{
        'tS': (rawEvent['tNs'] as num).toDouble() * 1e-9,
        'kind': rawEvent['kind'],
        if (rawEvent['name'] is String) 'name': rawEvent['name'],
        if (rawEvent['value'] is num) 'value': rawEvent['value'],
        if (rawEvent['instanceId'] is String)
          'instanceId': rawEvent['instanceId'],
      };
    }).toList();
    final lost = chunk['lost'] is num ? (chunk['lost'] as num).toInt() : 0;
    store.generation = generation;
    store.nextSeq = chunk['toSeq'] as int;
    store.nextEventSeq = chunk['nextEventSeq'] as int;
    if (!reset && times.isEmpty && events.isEmpty && lost == 0) return null;
    return <String, Object?>{
      'reset': reset,
      'generation': generation,
      'columns': store.columnIds,
      't': times,
      'values': columns,
      'events': events,
      'lost': lost,
    };
  }

  Future<Map<String, Object?>> _readBindings(Object? raw) async {
    if (raw is! Map) return <String, Object?>{};
    final result = <String, Object?>{};
    final dashboardHistory = <String, Object?>{};
    final dashboardHistoryStats = <String, Object?>{};
    final stateItems = <Map<String, String>>[];
    final stateBindings = <String, Map<String, Object?>>{};
    for (final entry in raw.entries) {
      if (entry.value is! Map) {
        throw const FormatException('Invalid output binding.');
      }
      final binding = Map<String, Object?>.from(entry.value as Map);
      final instanceId = _instanceByComponent[binding['componentId']];
      if (instanceId == null) {
        throw const FormatException('Invalid output component.');
      }
      final rawFormat = binding['readoutFormat'];
      if (rawFormat is Map) {
        final format = Map<String, Object?>.from(rawFormat);
        Map<String, Object?>? component;
        for (final rawComponent in model['components'] as List) {
          if (rawComponent is Map &&
              rawComponent['id'] == binding['componentId']) {
            component = Map<String, Object?>.from(rawComponent);
            break;
          }
        }
        if (binding['typeId'] is! String ||
            component == null ||
            component['typeId'] != binding['typeId'] ||
            !DashboardCoreReadout.isFormatValid(format)) {
          throw const FormatException('Invalid typed Core telemetry binding.');
        }
        final key = entry.key.toString();
        if (format['kind'] == 'channelHistory') {
          final channels = format['channels'] as int;
          final sinceNs = _historySinceNsByOutput[key] ?? 0;
          final response = await core.request('getComponentStates', {
            'items': [
              {
                'key': key,
                'instanceId': instanceId,
                'history': {
                  'kind': 'channelHistory',
                  'channels': channels,
                  'sinceNs': sinceNs,
                },
              }
            ]
          });
          if (response is! Map || response['states'] is! Map) {
            throw const FormatException(
                'Core returned an invalid Oscope history response.');
          }
          final encoded = (response['states'] as Map)[key];
          final decoded =
              DashboardCoreReadout.decodeChannelHistoryOrSnapshotHexState(
                  encoded, channels);
          final rawHistoryInfo = response['history'];
          final historyInfo =
              rawHistoryInfo is Map && rawHistoryInfo[key] is Map
                  ? Map<String, Object?>.from(rawHistoryInfo[key] as Map)
                  : const <String, Object?>{};
          final reportedLatest = historyInfo['latestNs'];
          final latestNs =
              reportedLatest is int ? reportedLatest : decoded.latestNs;
          final reset = latestNs != null && latestNs < sinceNs;
          final deltaSamples = decoded.samples
              .map((channel) => reset
                  ? channel
                  : channel.where((sample) => sample.first > sinceNs).toList())
              .toList();
          result[key] = decoded.latest;
          if (!decoded.snapshotFallback) {
            dashboardHistory[key] = deltaSamples;
          }
          final priorNs = _historySinceNsByOutput[key];
          final interval = _sampleIntervalNsFor(binding['componentId']);
          final timestamps =
              deltaSamples.isEmpty ? const <List<num>>[] : deltaSamples.first;
          final firstNs = timestamps.isEmpty ? null : timestamps.first.first;
          var inferredDropped = 0;
          if (priorNs != null &&
              interval != null &&
              firstNs is int &&
              firstNs > priorNs + interval) {
            inferredDropped = ((firstNs - priorNs - 1) / interval).floor();
          }
          final totalRecordedRaw = historyInfo['totalRecorded'];
          final overwrittenRaw = historyInfo['overwritten'];
          final totalRecorded =
              totalRecordedRaw is num ? totalRecordedRaw.toInt() : null;
          final overwritten =
              overwrittenRaw is num ? overwrittenRaw.toInt() : null;
          final clearedRaw = historyInfo['cleared'];
          final cleared = clearedRaw is num ? clearedRaw.toInt() : null;
          final clockRewindsRaw = historyInfo['clockRewinds'];
          final clockRewinds =
              clockRewindsRaw is num ? clockRewindsRaw.toInt() : null;
          final explicitResetsRaw = historyInfo['explicitResets'];
          final explicitResets =
              explicitResetsRaw is num ? explicitResetsRaw.toInt() : null;
          final previousRecorded = _historyTotalRecordedByOutput[key];
          final previousOverwritten = _historyOverwrittenByOutput[key];
          final previousCleared = _historyClearedByOutput[key];
          final previousClockRewinds = _historyClockRewindsByOutput[key];
          final previousExplicitResets = _historyExplicitResetsByOutput[key];
          final generated = totalRecorded == null
              ? null
              : max(0, totalRecorded - (previousRecorded ?? 0));
          final evicted = overwritten == null
              ? null
              : max(0, overwritten - (previousOverwritten ?? 0));
          final clearedDelta =
              cleared == null ? null : max(0, cleared - (previousCleared ?? 0));
          final clockRewindsDelta = clockRewinds == null
              ? null
              : max(0, clockRewinds - (previousClockRewinds ?? 0));
          final explicitResetsDelta = explicitResets == null
              ? null
              : max(0, explicitResets - (previousExplicitResets ?? 0));
          if (totalRecorded != null) {
            _historyTotalRecordedByOutput[key] = totalRecorded;
          }
          if (overwritten != null) {
            _historyOverwrittenByOutput[key] = overwritten;
          }
          if (cleared != null) _historyClearedByOutput[key] = cleared;
          if (clockRewinds != null) {
            _historyClockRewindsByOutput[key] = clockRewinds;
          }
          if (explicitResets != null) {
            _historyExplicitResetsByOutput[key] = explicitResets;
          }
          dashboardHistoryStats[key] = {
            if (generated != null) 'generated': generated,
            if (evicted != null) 'evicted': evicted,
            if (clearedDelta != null) 'cleared': clearedDelta,
            if (clockRewindsDelta != null) 'clockRewinds': clockRewindsDelta,
            if (explicitResetsDelta != null)
              'explicitResets': explicitResetsDelta,
            'received': timestamps.length,
            'inferredDropped': inferredDropped,
            if (decoded.snapshotFallback) 'snapshotFallback': true,
            if (interval != null) 'sampleIntervalNs': interval,
          };
          if (latestNs != null) {
            // The Core reports a timestamp below the cursor after simulation
            // reset. The accompanying state is then a fresh full history.
            _historySinceNsByOutput[key] = latestNs;
          }
          continue;
        }
        stateItems.add({'key': key, 'instanceId': instanceId});
        stateBindings[key] = binding;
        continue;
      }
      final property = binding['property'];
      if (property is! String ||
          !RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,127}$').hasMatch(property)) {
        throw const FormatException('Invalid property output binding.');
      }
      final response = await core
          .request('getProperty', {'instanceId': instanceId, 'name': property});
      if (response is Map && response.containsKey('value')) {
        result[entry.key.toString()] = response['value'];
      }
    }
    if (stateItems.isNotEmpty) {
      final response =
          await core.request('getComponentStates', {'items': stateItems});
      if (response is! Map || response['states'] is! Map) {
        throw const FormatException(
            'Core returned an invalid telemetry response.');
      }
      final states = Map<String, Object?>.from(response['states'] as Map);
      for (final entry in stateBindings.entries) {
        final encoded = states[entry.key];
        result[entry.key] = DashboardCoreReadout.decodeHexState(encoded,
            Map<String, Object?>.from(entry.value['readoutFormat'] as Map));
      }
    }
    if (dashboardHistory.isNotEmpty) {
      result['_dashboardHistory'] = dashboardHistory;
    }
    if (dashboardHistoryStats.isNotEmpty) {
      result['_dashboardHistoryStats'] = dashboardHistoryStats;
    }
    return result;
  }

  int? _sampleIntervalNsFor(Object? componentId) {
    if (componentId is! String) return null;
    for (final raw in model['components'] as List) {
      if (raw is! Map ||
          raw['id'] != componentId ||
          raw['properties'] is! Map) {
        continue;
      }
      final value = (raw['properties'] as Map)['sampleIntervalNs'];
      if (value is num && value.isFinite && value > 0) return value.round();
      return null;
    }
    return null;
  }

  Map<String, Object?> _resolveEndpoint(Map<String, Object?> endpoint) {
    final componentId = endpoint['componentId'];
    final pinId = endpoint['pinId'];
    if (componentId is! String || pinId is! String) {
      throw const FormatException('Endpoint Core inválido.');
    }
    final boundary = _boundaryByComponent[componentId]?[pinId];
    if (boundary is Map) {
      final resolvedComponentId = boundary['instanceId'];
      final resolvedPinId = boundary['pinId'];
      if (resolvedComponentId is! String || resolvedPinId is! String) {
        throw const FormatException('Pino exposto de subsistema inválido.');
      }
      return {'componentId': resolvedComponentId, 'pinId': resolvedPinId};
    }
    final instanceId = _instanceByComponent[componentId];
    if (instanceId == null) {
      throw const FormatException('Endpoint Core sem componente resolvido.');
    }
    return {'componentId': instanceId, 'pinId': pinId};
  }

  void _requireCapability(String capability) {
    final capabilities = manifest['capabilities'];
    if (capabilities is! List || !capabilities.contains(capability)) {
      throw const FormatException('Capability não declarada pelo pacote.');
    }
  }

  void _validateBindings() {
    final rawBindings = manifest['bindings'];
    final rawCapabilities = manifest['capabilities'];
    if (rawBindings is! Map || rawCapabilities is! List) {
      throw const FormatException('Invalid dashboard bindings.');
    }
    final bindings = Map<String, Object?>.from(rawBindings);
    final components = <String, Map<String, Object?>>{};
    for (final raw in model['components'] as List) {
      final component = Map<String, Object?>.from(raw as Map);
      components[component['id'] as String] = component;
    }
    for (final groupName in ['parameters', 'outputs']) {
      final rawGroup = bindings[groupName] ?? const <String, Object?>{};
      if (rawGroup is! Map || rawGroup.length > 256) {
        throw const FormatException('Invalid or excessive binding group.');
      }
      for (final entry in rawGroup.entries) {
        if (!RegExp(r'^[A-Za-z][A-Za-z0-9_.-]{0,63}$')
                .hasMatch(entry.key.toString()) ||
            entry.value is! Map) {
          throw const FormatException('Invalid binding name or value.');
        }
        final binding = Map<String, Object?>.from(entry.value as Map);
        final component = components[binding['componentId']];
        final property = binding['property'];
        if (component == null) {
          throw const FormatException(
              'Binding references an unknown component.');
        }
        if (groupName == 'parameters') {
          if (property is! String ||
              !RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,127}$').hasMatch(property)) {
            throw const FormatException('Invalid parameter property.');
          }
          final properties = component['properties'];
          if (properties is! Map ||
              !properties.containsKey(property) ||
              !_isSchemaValid(binding['schema'])) {
            throw const FormatException(
                'Parameter must target an initialized property with a valid schema.');
          }
          _parameterValues[entry.key.toString()] = properties[property];
        } else {
          final rawFormat = binding['readoutFormat'];
          final propertyOutput = property is String &&
              RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,127}$').hasMatch(property) &&
              rawFormat == null &&
              binding['typeId'] == null;
          final stateOutput = rawFormat is Map &&
              binding['typeId'] == component['typeId'] &&
              DashboardCoreReadout.isFormatValid(
                  Map<String, Object?>.from(rawFormat));
          if (propertyOutput == stateOutput) {
            throw const FormatException(
                'Output must declare exactly one property or typed Core readout.');
          }
        }
      }
    }
    final controls = bindings['capabilities'] ?? const <Object?>[];
    if (controls is! List ||
        controls.toSet().length != controls.length ||
        controls.any(
            (item) => !{'pause', 'resume', 'reset', 'step'}.contains(item))) {
      throw const FormatException('Invalid simulation control capability.');
    }
    const knownCapabilities = {
      'state',
      'telemetry',
      'parameters',
      'simulation-control',
      'dashboard-events',
      'lab-process'
    };
    if (rawCapabilities.toSet().length != rawCapabilities.length ||
        rawCapabilities.any((item) => !knownCapabilities.contains(item))) {
      throw const FormatException('Unsupported dashboard capability.');
    }
    final parameterBindings = bindings['parameters'];
    final outputBindings = bindings['outputs'];
    if (parameterBindings is Map &&
        parameterBindings.isNotEmpty &&
        !rawCapabilities.contains('parameters')) {
      throw const FormatException(
          'Manifest does not declare parameters capability.');
    }
    if (outputBindings is Map &&
        outputBindings.isNotEmpty &&
        !rawCapabilities.contains('telemetry')) {
      throw const FormatException(
          'Manifest does not declare telemetry capability.');
    }
    if (controls.isNotEmpty &&
        !rawCapabilities.contains('simulation-control')) {
      throw const FormatException(
          'Manifest does not declare simulation-control capability.');
    }
  }

  static bool _isSchemaValid(Object? rawSchema) {
    if (rawSchema is! Map) return false;
    final schema = Map<String, Object?>.from(rawSchema);
    switch (schema['type']) {
      case 'number':
        final minimum = schema['minimum'];
        final maximum = schema['maximum'];
        final validMinimum =
            minimum == null || minimum is num && minimum.isFinite;
        final validMaximum =
            maximum == null || maximum is num && maximum.isFinite;
        final ordered = minimum == null ||
            maximum == null ||
            minimum is num && maximum is num && minimum <= maximum;
        return validMinimum && validMaximum && ordered;
      case 'boolean':
        return true;
      case 'string':
        final maxLength = schema['maxLength'];
        final values = schema['values'];
        return (maxLength == null ||
                maxLength is int && maxLength >= 0 && maxLength <= 4096) &&
            (values == null ||
                values is List &&
                    values.length <= 256 &&
                    values.every(
                        (item) => item is String && item.length <= 4096));
      default:
        return false;
    }
  }

  void _requireControl(Map<String, Object?> bindings, String control) {
    _requireCapability('simulation-control');
    final allowed = bindings['capabilities'];
    if (allowed is! List || !allowed.contains(control)) {
      throw const FormatException(
          'Controle de simulação não autorizado pelo pacote.');
    }
  }

  static bool _isAllowedValue(Object? value, Object? rawSchema) {
    if (rawSchema is! Map) return false;
    final schema = Map<String, Object?>.from(rawSchema);
    switch (schema['type']) {
      case 'number':
        if (value is! num || !value.isFinite) return false;
        final minimum = schema['minimum'];
        final maximum = schema['maximum'];
        return (minimum is! num || value >= minimum) &&
            (maximum is! num || value <= maximum);
      case 'boolean':
        return value is bool;
      case 'string':
        if (value is! String) return false;
        final maxLength = schema['maxLength'];
        final values = schema['values'];
        return (maxLength is! int || value.length <= maxLength) &&
            (values is! List || values.contains(value));
      default:
        return false;
    }
  }

  Future<void> _reset() async {
    await core.request('stop', const {});
    for (final raw in model['components'] as List) {
      final component = Map<String, Object?>.from(raw as Map);
      final instanceId = _instanceByComponent[component['id']];
      final properties = component['properties'];
      if (instanceId == null || properties is! Map) continue;
      for (final entry in properties.entries) {
        await core.request('setProperty', {
          'instanceId': instanceId,
          'name': entry.key.toString(),
          'value': entry.value
        });
      }
      final overrides = component['childPropertyOverrides'];
      if (overrides is List) {
        for (final rawOverride in overrides) {
          final override = Map<String, Object?>.from(rawOverride as Map);
          await core.request('setSubcircuitChildProperty', {
            'instanceId': instanceId,
            'localId': override['innerComponentId'],
            'name': override['name'],
            'value': override['value'],
          });
        }
      }
    }
    _restoreParameterValues();
    await core.request('start', const {});
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final store in _labSeriesByActivity.values) {
      await core.request('unsubscribeSeries', {
        'subscriptionId': store.subscriptionId
      }).catchError((Object _) => null);
    }
    _labSeriesByActivity.clear();
    _labProcessByActivity.clear();
    _labValuesByActivity.clear();
    _instanceByComponent.clear();
    _historySinceNsByOutput.clear();
    _historyTotalRecordedByOutput.clear();
    _historyOverwrittenByOutput.clear();
    _historyClearedByOutput.clear();
    _historyClockRewindsByOutput.clear();
    _historyExplicitResetsByOutput.clear();
    _boundaryByComponent.clear();
    _parameterValues.clear();
    try {
      await core.close();
    } finally {
      final directory = _subcircuitDirectory;
      _subcircuitDirectory = null;
      if (directory != null && await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  }
}

class _DashboardLabSeriesSubscription {
  final int subscriptionId;
  final List<Map<String, Object?>> channels;
  final List<String> columnIds;
  int? generation;
  int nextSeq = 0;
  int nextEventSeq = 0;

  _DashboardLabSeriesSubscription({
    required this.subscriptionId,
    required this.channels,
    required this.columnIds,
  });
}
