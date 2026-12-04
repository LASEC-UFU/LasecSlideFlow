import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../../pptx_editor/presentation/domain/dashboard_activity.dart';
import '../../pptx_editor/presentation/domain/dashboard_runtime_bridge.dart';
import '../../pptx_editor/presentation/infrastructure/dashboard_core_provider.dart';
import '../../pptx_editor/presentation/infrastructure/dashboard_package.dart';
import '../../pptx_editor/presentation/ui/dashboard_runtime_view.dart';
import '../../pptx_editor/presentation/domain/lasecsimul_simulation_gate.dart';

/// PowerPoint COM starts this isolated viewer with a package extracted from the
/// presentation's Lazec Custom XML part. The package is validated again here.
Future<Widget?> buildEmbeddedDashboardHost(List<String> arguments,
    {Future<bool> Function()? runtimeAvailability,
    DashboardRuntimeBridgeFactory? runtimeFactory}) async {
  final flag = arguments.indexOf('--dashboard-state');
  if (flag < 0) return null;
  if (flag + 1 >= arguments.length) {
    throw const FormatException('Arquivo de estado do dashboard ausente.');
  }
  final stateFile = File(arguments[flag + 1]);
  final state = jsonDecode(await stateFile.readAsString());
  if (state is! Map || state['packageBase64'] is! String) {
    throw const FormatException('Estado do dashboard inválido.');
  }
  final packageBytes = base64Decode(state['packageBase64'] as String);
  final package = DashboardPackage.decode(Uint8List.fromList(packageBytes));
  final expectedHash = state['packageSha256'];
  if (expectedHash is! String || _sha256(packageBytes) != expectedHash) {
    throw const FormatException('Hash do pacote não confere com o PPTX.');
  }
  final activityId = state['activityId'];
  final slideId = state['slideId'];
  if (activityId is! String || slideId is! String) {
    throw const FormatException('Identidade da atividade inválida.');
  }
  return _EmbeddedDashboardApp(
    package: package,
    activityId: activityId,
    slideId: slideId,
    packageSha256: expectedHash,
    runtimeAvailability:
        runtimeAvailability ?? DashboardCoreProvider.isRuntimeAvailable,
    runtimeFactory: runtimeFactory,
  );
}

String _sha256(List<int> bytes) {
  // DashboardPackage checks every member; this digest is used as the activity
  // identity by the existing, allowlisted Core provider.
  return sha256.convert(bytes).toString();
}

class _EmbeddedDashboardApp extends StatefulWidget {
  final DashboardPackage package;
  final String activityId;
  final String slideId;
  final String packageSha256;
  final Future<bool> Function() runtimeAvailability;
  final DashboardRuntimeBridgeFactory? runtimeFactory;

  const _EmbeddedDashboardApp({
    required this.package,
    required this.activityId,
    required this.slideId,
    required this.packageSha256,
    required this.runtimeAvailability,
    this.runtimeFactory,
  });

  @override
  State<_EmbeddedDashboardApp> createState() => _EmbeddedDashboardAppState();
}

class _EmbeddedDashboardAppState extends State<_EmbeddedDashboardApp> {
  DashboardRuntimeBridgeSession? _session;
  bool _starting = false;
  bool _checkingRuntime = false;
  bool _runtimeAvailable = false;
  String? _error;
  AppLifecycleListener? _lifecycle;

  String? get _diagnosticPath {
    final path = Platform.environment['LASEC_SLIDE_FLOW_DASHBOARD_DIAGNOSTICS'];
    return path == null || path.trim().isEmpty ? null : path.trim();
  }

  void _recordDiagnostic(String event) {
    final path = _diagnosticPath;
    if (path == null) return;
    try {
      final file = File(path);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        '${jsonEncode({
              'time': DateTime.now().toIso8601String(),
              'pid': pid,
              'event': event
            })}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Diagnostics are optional and must not affect the presentation host.
    }
  }

  void _recordPointer(String kind, PointerEvent event) => _recordDiagnostic(
      'native-pointer:$kind:${event.kind.name}:${event.pointer}:'
      'buttons=${event.buttons}:${event.localPosition.dx.toStringAsFixed(1)},'
      '${event.localPosition.dy.toStringAsFixed(1)}');

  Future<void> _saveDiagnosticScreenshot(Uint8List screenshot) async {
    final path = _diagnosticPath;
    if (path == null) return;
    final file = File('$path.webview.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(screenshot, flush: true);
  }

  @override
  void initState() {
    super.initState();
    _recordDiagnostic('embedded-dashboard-initialized:${widget.package.mode}');
    if (_diagnosticPath != null) {
      _lifecycle = AppLifecycleListener(
          onStateChange: (state) => _recordDiagnostic('lifecycle:${state.name}'));
    }
    if (widget.package.mode == 'lasecsimul-core' &&
        !LasecSimulSimulationGate.blocksMode(widget.package.mode)) {
      _checkingRuntime = true;
      unawaited(_probeRuntime());
    }
  }

  Future<void> _probeRuntime() async {
    _recordDiagnostic('core-runtime-probe-start');
    final available = await widget.runtimeAvailability();
    _recordDiagnostic('core-runtime-probe-result:$available');
    if (!mounted) return;
    setState(() {
      _runtimeAvailable = available;
      _checkingRuntime = false;
    });
  }

  Future<void> _checkRuntimeAgain() async {
    if (_checkingRuntime) return;
    setState(() {
      _checkingRuntime = true;
      _error = null;
    });
    await _probeRuntime();
  }

  Future<void> _start() async {
    if (_starting || _checkingRuntime || !_runtimeAvailable) return;
    _recordDiagnostic('dashboard-start-requested');
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      if (widget.package.mode == 'lasecsimul-core') {
        final activity = DashboardActivity(
          packageId: widget.package.packageId,
          sha256: widget.packageSha256,
        );
        final createRuntime =
            widget.runtimeFactory ?? DashboardCoreProvider.create;
        _session = await createRuntime(
          activityId: widget.activityId,
          slideId: widget.slideId,
          activity: activity,
          package: widget.package,
        );
        _recordDiagnostic(
            'dashboard-core-session-created:${_session?.sessionId}');
        if (_session == null) {
          throw StateError(
              'O Core instalado do LasecSimul não está disponível.');
        }
      }
    } catch (error) {
      _recordDiagnostic('dashboard-start-error:$error');
      _error = 'Não foi possível iniciar o runtime do LasecSimul.\n'
          'Detalhes: $error';
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    final session = _session;
    if (session != null) unawaited(session.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        // Diagnostics only: what the native window delivers to Flutter, to
        // compare with the page's own input trace.
        builder: _diagnosticPath == null
            ? null
            : (context, child) => Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (e) => _recordPointer('down', e),
                  onPointerUp: (e) => _recordPointer('up', e),
                  onPointerCancel: (e) => _recordPointer('cancel', e),
                  child: child,
                ),
        home: LasecSimulSimulationGate.blocksMode(widget.package.mode)
            ? _SuspendedSimulation(widget.package)
            : _session != null || widget.package.mode == 'offline-interactive'
            ? DashboardRuntimeView(
                package: widget.package,
                sessionId: _session?.sessionId,
                onRequest: _session?.handle,
                onDiagnostic: _recordDiagnostic,
                onDiagnosticScreenshot:
                    _diagnosticPath == null ? null : _saveDiagnosticScreenshot,
                // The COM host positions this child window inside the active
                // PowerPoint slide; don't make the native child window fullscreen.
                presentationMode: true,
              )
            : Scaffold(
                backgroundColor: const Color(0xff101820),
                body: SafeArea(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxHeight < 280 ||
                          constraints.maxWidth < 420;
                      return SingleChildScrollView(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: Card(
                              child: Padding(
                                padding: EdgeInsets.all(compact ? 10 : 28),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!compact) ...[
                                      const Icon(Icons.play_circle_outline,
                                          size: 48),
                                      const SizedBox(height: 16),
                                    ],
                                    Text('Executar ${widget.package.name}?',
                                        textAlign: TextAlign.center,
                                        style: compact
                                            ? Theme.of(context)
                                                .textTheme
                                                .titleSmall
                                            : Theme.of(context)
                                                .textTheme
                                                .titleLarge),
                                    SizedBox(height: compact ? 2 : 12),
                                    Text(
                                        _checkingRuntime
                                            ? 'Verificando o Core local…'
                                            : !_runtimeAvailable
                                                ? compact
                                                    ? 'Core LasecSimul não encontrado ou incompatível.'
                                                    : 'Core LasecSimul não encontrado ou incompatível. Instale uma versão compatível da extensão ou configure LASECSIMUL_CORE_PATH.'
                                                : compact
                                                    ? 'Sessão local do Core LasecSimul.'
                                                    : 'Este pacote abrirá uma sessão isolada do Core LasecSimul neste computador.',
                                        textAlign: TextAlign.center,
                                        maxLines: compact ? 2 : null,
                                        overflow: compact
                                            ? TextOverflow.ellipsis
                                            : TextOverflow.visible),
                                    if (_error != null) ...[
                                      const SizedBox(height: 12),
                                      SelectableText(_error!,
                                          style: const TextStyle(
                                              color: Colors.redAccent)),
                                    ],
                                    SizedBox(height: compact ? 8 : 20),
                                    if (widget.package.mode ==
                                        'lasecsimul-core') ...[
                                      if (_runtimeAvailable)
                                        FilledButton.icon(
                                          onPressed:
                                              _starting || _checkingRuntime
                                                  ? null
                                                  : _start,
                                          icon: _starting
                                              ? const SizedBox(
                                                  width: 18,
                                                  height: 18,
                                                  child:
                                                      CircularProgressIndicator(
                                                          strokeWidth: 2))
                                              : const Icon(Icons.play_arrow),
                                          label: Text(_starting
                                              ? 'Iniciando…'
                                              : 'Executar no PowerPoint'),
                                        )
                                      else
                                        OutlinedButton.icon(
                                          onPressed: _checkingRuntime
                                              ? null
                                              : _checkRuntimeAgain,
                                          icon: _checkingRuntime
                                              ? const SizedBox(
                                                  width: 18,
                                                  height: 18,
                                                  child:
                                                      CircularProgressIndicator(
                                                          strokeWidth: 2))
                                              : const Icon(Icons.refresh),
                                          label: Text(_checkingRuntime
                                              ? 'Verificando Core…'
                                              : 'Verificar Core novamente'),
                                        ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
      );
}

/// Pacote de simulação LasecSimul com a simulação suspensa: mostra a prévia
/// do pacote e o motivo, sem procurar nem iniciar o Core.
class _SuspendedSimulation extends StatelessWidget {
  const _SuspendedSimulation(this.package);
  final DashboardPackage package;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xff101820),
        body: Stack(fit: StackFit.expand, children: [
          if (package.preview != null)
            Image.memory(package.preview!, fit: BoxFit.contain),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              width: double.infinity,
              color: const Color(0xcc101820),
              padding: const EdgeInsets.all(12),
              child: const Text(LasecSimulSimulationGate.message,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white)),
            ),
          ),
        ]),
      );
}
