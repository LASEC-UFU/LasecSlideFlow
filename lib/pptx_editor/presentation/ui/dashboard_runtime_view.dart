import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:window_manager/window_manager.dart';

import '../domain/dashboard_runtime_bridge.dart';
import '../infrastructure/dashboard_package.dart';
import '../infrastructure/dashboard_web_content_server_stub.dart'
    if (dart.library.io) '../infrastructure/dashboard_web_content_server.dart';

/// Runs an immutable, validated dashboard bundle in a restricted WebView.
/// Core-backed commands are delegated to [onRequest]; JavaScript never receives
/// a Core pipe, file handle, process API, or arbitrary property setter.
class DashboardRuntimeView extends StatefulWidget {
  final DashboardPackage package;
  final DashboardBridgeHandler? onRequest;
  final String? sessionId;
  final VoidCallback? onExit;
  final bool fullScreen;
  final bool presentationMode;
  final ValueChanged<String>? onDiagnostic;
  final Future<void> Function(Uint8List screenshot)? onDiagnosticScreenshot;
  @visibleForTesting
  final ValueChanged<InAppWebViewController>? onControllerAvailable;

  const DashboardRuntimeView({
    super.key,
    required this.package,
    this.onRequest,
    this.sessionId,
    this.onExit,
    this.fullScreen = false,
    this.presentationMode = false,
    this.onDiagnostic,
    this.onDiagnosticScreenshot,
    this.onControllerAvailable,
  });

  static Future<bool> isRuntimeAvailable() async {
    if (kIsWeb) return false;
    // Android ships its own system WebView; Windows needs WebView2 installed.
    if (defaultTargetPlatform == TargetPlatform.android) return true;
    if (defaultTargetPlatform != TargetPlatform.windows) return false;
    try {
      return await WebViewEnvironment.getAvailableVersion() != null;
    } catch (_) {
      return false;
    }
  }

  @override
  State<DashboardRuntimeView> createState() => _DashboardRuntimeViewState();
}

class _DashboardRuntimeViewState extends State<DashboardRuntimeView> {
  late final DashboardWebContentServer _content =
      DashboardWebContentServer(widget.package);
  late final String _sessionId = widget.sessionId ?? _randomSessionId();
  InAppWebViewController? _controller;
  bool _loading = true;
  bool _isDashboardFullScreen = false;
  bool? _wasFullScreenBeforeDashboard;
  String? _error;
  Map<String, Object?> _runtimeState = {};

  @override
  void initState() {
    super.initState();
    final initial = widget.package.manifest['initialState'];
    if (initial is Map) _runtimeState = Map<String, Object?>.from(initial);
    unawaited(_startContent());
    if (widget.fullScreen) unawaited(_setDashboardFullscreen(true));
  }

  Future<void> _startContent() async {
    try {
      if (!await DashboardRuntimeView.isRuntimeAvailable()) {
        throw UnsupportedError(
            'WebView2 não está disponível. A prévia do slide continua disponível.');
      }
      await _content.start();
      if (mounted) setState(() => _loading = false);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    // InAppWebView owns and disposes its platform controller when its element is
    // unmounted. Disposing it here as well triggers a second Windows channel
    // teardown and throws while closing a dashboard.
    unawaited(_content.close());
    unawaited(_restoreWindowFullscreen());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xff101820),
      appBar: widget.presentationMode
          ? null
          : AppBar(
              title: Text(widget.package.name),
              backgroundColor: const Color(0xff101820),
              foregroundColor: Colors.white,
              actions: [
                if (_controlAllowed('resume') && widget.onRequest != null)
                  IconButton(
                    tooltip: 'Iniciar ou retomar simulação',
                    onPressed: () => _hostRequest('simulation.start'),
                    icon: const Icon(Icons.play_arrow),
                  ),
                if (_controlAllowed('pause') && widget.onRequest != null)
                  IconButton(
                    tooltip: 'Pausar simulação',
                    onPressed: () => _hostRequest('simulation.pause'),
                    icon: const Icon(Icons.pause),
                  ),
                if (_controlAllowed('reset') && widget.onRequest != null)
                  IconButton(
                    tooltip: 'Resetar simulação',
                    onPressed: () => _hostRequest('simulation.reset'),
                    icon: const Icon(Icons.restart_alt),
                  ),
                if (_controlAllowed('step') && widget.onRequest != null)
                  IconButton(
                    tooltip: 'AvanÃ§ar um passo da simulaÃ§Ã£o',
                    onPressed: () => _hostRequest('simulation.step'),
                    icon: const Icon(Icons.skip_next),
                  ),
                IconButton(
                  tooltip: _isDashboardFullScreen
                      ? 'Sair da tela cheia'
                      : 'Dashboard em tela cheia',
                  onPressed: () =>
                      _setDashboardFullscreen(!_isDashboardFullScreen),
                  icon: Icon(_isDashboardFullScreen
                      ? Icons.fullscreen_exit
                      : Icons.fullscreen),
                ),
                IconButton(
                  tooltip: 'Recarregar dashboard',
                  onPressed:
                      _controller == null ? null : () => _controller!.reload(),
                  icon: const Icon(Icons.refresh),
                ),
                IconButton(
                  tooltip: 'Parar a sessão e fechar o Dashboard',
                  onPressed:
                      widget.onExit ?? () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Não foi possível abrir este dashboard.\n$_error',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white70)),
                    const SizedBox(height: 16),
                    Image.memory(widget.package.preview!,
                        fit: BoxFit.contain, height: 320),
                  ],
                ),
              ),
            )
          : _loading
              ? const Center(child: CircularProgressIndicator())
              : Stack(children: [
                  InAppWebView(
                    initialUrlRequest:
                        URLRequest(url: WebUri(_content.entryUri)),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      javaScriptCanOpenWindowsAutomatically: false,
                      supportMultipleWindows: false,
                      useShouldOverrideUrlLoading: true,
                      useShouldInterceptRequest: true,
                      allowFileAccess: false,
                      allowFileAccessFromFileURLs: false,
                      allowUniversalAccessFromFileURLs: false,
                      mediaPlaybackRequiresUserGesture: true,
                      geolocationEnabled: false,
                      disableContextMenu: true,
                      incognito: true,
                      isInspectable: false,
                      useOnDownloadStart: true,
                    ),
                    initialUserScripts: UnmodifiableListView([
                      UserScript(
                        source: _bridgeBootstrap(_sessionId),
                        injectionTime:
                            UserScriptInjectionTime.AT_DOCUMENT_START,
                        forMainFrameOnly: true,
                      ),
                      if (widget.onDiagnostic != null)
                        UserScript(
                          source: _inputTraceScript,
                          injectionTime:
                              UserScriptInjectionTime.AT_DOCUMENT_START,
                          forMainFrameOnly: true,
                        ),
                    ]),
                    onWebViewCreated: (controller) {
                      _controller = controller;
                      widget.onDiagnostic?.call('webview-created');
                      controller.addJavaScriptHandler(
                        handlerName: 'lazecDashboard',
                        callback: _handleBridge,
                      );
                      widget.onControllerAvailable?.call(controller);
                    },
                    onConsoleMessage: widget.onDiagnostic == null
                        ? null
                        : (controller, message) => widget.onDiagnostic!(
                            'console:${message.messageLevel}:${message.message}'),
                    onLoadStart: (controller, url) {
                      widget.onDiagnostic?.call('load-start:${url ?? ''}');
                    },
                    onLoadStop: (controller, url) async {
                      widget.onDiagnostic?.call('load-stop:${url ?? ''}');
                      try {
                        final probe = await controller.evaluateJavascript(
                          source: '''JSON.stringify({
                            readyState: document.readyState,
                            title: document.title,
                            bodyText: (document.body?.innerText ?? '').slice(0, 160),
                            bodyChildren: document.body?.children.length ?? 0,
                            elementCount: document.getElementsByTagName('*').length,
                            viewport: [innerWidth, innerHeight],
                            svgCount: document.querySelectorAll('svg').length,
                            canvasCount: document.querySelectorAll('canvas').length,
                            crossOriginIsolated: self.crossOriginIsolated,
                            flutterLoader: typeof window._flutter,
                            flutterView: document.querySelectorAll('flutter-view, flt-glass-pane').length,
                            resources: performance.getEntriesByType('resource')
                              .map(e => e.name.split('/').slice(5).join('/') + ':' + e.responseStatus)
                          })''',
                        );
                        widget.onDiagnostic?.call('dom:$probe');
                      } catch (error) {
                        widget.onDiagnostic?.call('dom-probe-error:$error');
                      }
                      final capture = widget.onDiagnosticScreenshot;
                      if (capture != null) {
                        try {
                          final screenshot = await controller.takeScreenshot();
                          if (screenshot == null || screenshot.isEmpty) {
                            widget.onDiagnostic
                                ?.call('webview-screenshot-empty');
                          } else {
                            await capture(screenshot);
                            widget.onDiagnostic?.call(
                                'webview-screenshot-bytes:${screenshot.length}');
                          }
                        } catch (error) {
                          widget.onDiagnostic
                              ?.call('webview-screenshot-error:$error');
                        }
                      }
                      try {
                        // With a diagnostics file configured, probe again once
                        // late renderers (Flutter WASM) had time to paint.
                        if (widget.onDiagnosticScreenshot != null) {
                          await Future<void>.delayed(
                              const Duration(seconds: 8));
                          if (!mounted) return;
                          widget.onDiagnostic?.call(
                              'dom+8s:${await controller.evaluateJavascript(source: '''JSON.stringify({
                          flutterView: document.querySelectorAll('flutter-view, flt-glass-pane').length,
                          canvasCount: document.querySelectorAll('canvas').length,
                          resources: performance.getEntriesByType('resource')
                            .map(e => e.name.split('/').slice(5).join('/') + ':' + e.responseStatus)
                        })''')}');
                          final late = await controller.takeScreenshot();
                          if (late != null &&
                              widget.onDiagnosticScreenshot != null) {
                            await widget.onDiagnosticScreenshot!(late);
                            widget.onDiagnostic
                                ?.call('webview-screenshot+8s:${late.length}');
                          }
                        }
                      } catch (error) {
                        widget.onDiagnostic?.call('late-probe-error:$error');
                      }
                    },
                    shouldOverrideUrlLoading: (controller, action) async {
                      final url = action.request.url;
                      return url != null && _content.isAllowedUrl(url)
                          ? NavigationActionPolicy.ALLOW
                          : NavigationActionPolicy.CANCEL;
                    },
                    shouldInterceptRequest: (controller, request) async {
                      final url = request.url;
                      if (_content.isAllowedUrl(url)) return null;
                      return WebResourceResponse(
                        statusCode: 403,
                        reasonPhrase: 'Blocked by dashboard policy',
                        contentType: 'text/plain',
                        headers: const {'X-Content-Type-Options': 'nosniff'},
                        data: Uint8List.fromList(utf8.encode('blocked')),
                      );
                    },
                    onCreateWindow: (controller, action) async => false,
                    onDownloadStartRequest: (controller, request) async {},
                    onPermissionRequest: (controller, request) async =>
                        PermissionResponse(
                      resources: const [],
                      action: PermissionResponseAction.DENY,
                    ),
                    onReceivedError: (controller, request, error) {
                      widget.onDiagnostic?.call(
                          'load-error:${request.url}:${error.description}');
                      if (request.isForMainFrame == true && mounted) {
                        setState(() => _error = error.description);
                      }
                    },
                  ),
                  if (_loading)
                    const Center(child: CircularProgressIndicator()),
                ]),
    );
  }

  Future<Object?> _handleBridge(List<dynamic> arguments) async {
    try {
      final request = DashboardBridgeRequest.parse(
          arguments.isEmpty ? null : arguments.first, _sessionId);
      final result = await _dispatch(request);
      return {
        'protocol': 'lazec-dashboard',
        'version': 1,
        'sessionId': _sessionId,
        'requestId': request.requestId,
        'ok': true,
        'payload': result
      };
    } catch (error) {
      return {
        'protocol': 'lazec-dashboard',
        'version': 1,
        'sessionId': _sessionId,
        'ok': false,
        'error': error is FormatException ? 'request_denied' : 'request_failed'
      };
    }
  }

  Future<Object?> _dispatch(DashboardBridgeRequest request) async {
    switch (request.type) {
      case 'state.get':
        return Map<String, Object?>.from(_runtimeState);
      case 'state.set':
        final state = request.payload['state'];
        if (state is! Map ||
            DashboardBridgeRequest.jsonSize(state) > 16 * 1024) {
          throw const FormatException('Estado inválido.');
        }
        _runtimeState = {..._runtimeState, ...Map<String, Object?>.from(state)};
        return Map<String, Object?>.from(_runtimeState);
      case 'event.emit':
        _requireCapability('dashboard-events');
        return _forward(request);
      case 'parameters.get':
        _requireCapability('parameters');
        return _forward(request);
      case 'parameters.set':
        _requireCapability('parameters');
        return _forward(request);
      case 'telemetry.get':
        _requireCapability('telemetry');
        return _forward(request);
      case 'lab.process':
        _requireCapability('lab-process');
        return _forward(request);
      case 'fullscreen.request':
        await _setDashboardFullscreen(true);
        return _isDashboardFullScreen;
      case 'fullscreen.exit':
        await _setDashboardFullscreen(false);
        return !_isDashboardFullScreen;
      case 'simulation.start':
      case 'simulation.pause':
      case 'simulation.reset':
      case 'simulation.step':
        _requireCapability('simulation-control');
        return _forward(request);
    }
    throw const FormatException('Operação não suportada.');
  }

  Object? _forward(DashboardBridgeRequest request) {
    final handler = widget.onRequest;
    if (handler == null) {
      throw StateError('O provider local do LasecSimul não está conectado.');
    }
    return handler(request);
  }

  void _requireCapability(String capability) {
    final capabilities = widget.package.manifest['capabilities'];
    if (capabilities is! List || !capabilities.contains(capability)) {
      throw const FormatException('Capability não declarada pelo pacote.');
    }
  }

  bool _controlAllowed(String control) {
    final bindings = widget.package.manifest['bindings'];
    if (bindings is! Map) return false;
    final controls = bindings['capabilities'];
    return controls is List && controls.contains(control);
  }

  Future<void> _setDashboardFullscreen(bool enabled) async {
    try {
      if (enabled == _isDashboardFullScreen) return;
      if (enabled) {
        _wasFullScreenBeforeDashboard = await windowManager.isFullScreen();
        await windowManager.setFullScreen(true);
        if (mounted) setState(() => _isDashboardFullScreen = true);
      } else {
        await _restoreWindowFullscreen();
      }
    } catch (_) {
      // Fullscreen is an optional host capability; keep the runtime usable if
      // the current window manager cannot change the native window state.
      if (mounted) setState(() => _isDashboardFullScreen = false);
    }
  }

  Future<void> _restoreWindowFullscreen() async {
    final wasFullScreen = _wasFullScreenBeforeDashboard;
    if (wasFullScreen == null) return;
    _wasFullScreenBeforeDashboard = null;
    try {
      await windowManager.setFullScreen(wasFullScreen);
    } catch (_) {
      // The native window may already be closing.
    }
    if (mounted) setState(() => _isDashboardFullScreen = false);
  }

  Future<void> _hostRequest(String type) async {
    final handler = widget.onRequest;
    if (handler == null) return;
    final request = DashboardBridgeRequest(
      sessionId: _sessionId,
      requestId: 'host${DateTime.now().microsecondsSinceEpoch}',
      type: type,
      payload: const {},
    );
    try {
      await handler(request);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Não foi possível executar o comando do Dashboard: $error')),
      );
    }
  }

  static String _randomSessionId() {
    final random = Random.secure();
    return base64Url
        .encode(List<int>.generate(24, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  static String _bridgeBootstrap(String sessionId) => r'''
(() => {
  const sessionId = __LAZEC_SESSION_ID__;
  let sequence = 0;
  const request = (type, payload = {}) => {
    const requestId = `r${++sequence}`;
    const send = async () => {
      const response = await window.flutter_inappwebview.callHandler('lazecDashboard', {
        protocol: 'lazec-dashboard', version: 1, sessionId, requestId, type, payload
      });
      if (!response || response.protocol !== 'lazec-dashboard' || response.version !== 1 ||
          response.sessionId !== sessionId || response.requestId !== requestId || response.ok !== true) {
        throw new Error(response?.error || 'bridge_response_invalid');
      }
      return response.payload;
    };
    if (window.flutter_inappwebview) return send();
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('bridge_unavailable')), 5000);
      window.addEventListener('flutterInAppWebViewPlatformReady', () => {
        clearTimeout(timer); send().then(resolve, reject);
      }, { once: true });
    });
  };
  Object.defineProperty(window, 'lazec', { configurable: false, writable: false,
    value: Object.freeze({
      version: 1,
      getState: () => request('state.get'),
      setState: state => request('state.set', { state }),
      emit: (name, data = {}) => request('event.emit', { name, data }),
      getParameters: () => request('parameters.get'),
      setParameter: (name, value) => request('parameters.set', { name, value }),
      getTelemetry: () => request('telemetry.get'),
      lab: Object.freeze({ request: message => request('lab.process', message) }),
      requestFullscreen: () => request('fullscreen.request'),
      exitFullscreen: () => request('fullscreen.exit'),
      simulation: Object.freeze({
        start: () => request('simulation.start'),
        pause: () => request('simulation.pause'),
        reset: () => request('simulation.reset'),
        step: () => request('simulation.step')
      })
    })
  });
})();
'''
      .replaceAll('__LAZEC_SESSION_ID__', jsonEncode(sessionId));
}

/// Diagnostics only: logs, through the console, every input and focus event
/// the page receives (capture phase, before the app sees it).
const _inputTraceScript = r'''(() => {
  const t0 = performance.now();
  let hovers = 0;
  const log = (e) => console.log('input:' + JSON.stringify({
    t: Math.round(performance.now() - t0), type: e.type, trusted: e.isTrusted,
    pointer: e.pointerType, id: e.pointerId, button: e.button, buttons: e.buttons,
    x: e.clientX, y: e.clientY,
    target: e.target && (e.target.tagName || (e.target === window ? 'window' : '?')),
    focus: document.hasFocus(), active: document.activeElement && document.activeElement.tagName,
  }));
  for (const type of ['pointerover','pointerenter','pointerdown','pointermove','pointerup',
      'pointercancel','pointerleave','gotpointercapture','lostpointercapture',
      'mousedown','mouseup','click','focus','blur','focusin','focusout',
      'visibilitychange']) {
    window.addEventListener(type, (e) => {
      if (type === 'pointermove' && e.buttons === 0 && ++hovers > 3) return;
      log(e);
    }, true);
  }
})();''';
