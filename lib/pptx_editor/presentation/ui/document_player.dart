import 'package:provider/provider.dart';
import 'package:crypto/crypto.dart';
import '../../../core/config/app_edition.dart';
import '../../../core/utils/pptx_quiz_marker.dart';
import '../../../core/utils/pptx_quiz_definition.dart';
import '../../../presentation/controllers/professor_controller.dart';
import 'quiz_slide_runtime.dart';
import 'quiz_audience_slide.dart';
import 'quiz_question_bank.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../models/pptx_models.dart';
import '../../widgets/slide_renderer.dart';
import '../domain/presentation_document.dart';
import '../domain/presentation_session.dart';
import '../domain/animation_cue.dart';
import '../domain/dashboard_runtime_bridge.dart';
import '../infrastructure/legacy_adapter.dart';
import 'presenter_panel.dart';
import 'dashboard_runtime_view.dart';
import '../infrastructure/dashboard_package.dart';
import '../infrastructure/dashboard_core_provider_stub.dart'
    if (dart.library.io) '../infrastructure/dashboard_core_provider.dart';
import '../domain/dashboard_activity.dart';

class DocumentCanvas extends StatelessWidget {
  final PresentationDocument document;
  final PresentationSlide slide;
  final double time;
  final List<double> clickTimes;
  final PythonActivityCodeChanged? onPythonActivityChanged;
  final bool renderPythonActivities;
  final bool renderDashboardActivities;
  final Map<String, String> pythonCodeOverrides;
  final DashboardExecutionRequested? onDashboardExecutionRequested;
  final bool dashboardCoreAvailable;
  final bool dashboardRuntimeAvailable;
  const DocumentCanvas({
    super.key,
    required this.document,
    required this.slide,
    this.time = 0,
    this.clickTimes = const [],
    this.onPythonActivityChanged,
    this.renderPythonActivities = true,
    this.renderDashboardActivities = true,
    this.pythonCodeOverrides = const {},
    this.onDashboardExecutionRequested,
    this.dashboardCoreAvailable = false,
    this.dashboardRuntimeAvailable = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = document.presentationData;
    final starts = scheduleAnimations(slide.animations, clickTimes);
    return SizedBox(
      width: p.canvasWidth,
      height: p.canvasHeight,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          SlideRenderer(
            presentation: p,
            slide: SlideData(
              index: 0,
              elements: const [],
              persistentId: slide.id,
              background: slide.source.background,
            ),
            renderPythonActivities: false,
            renderDashboardActivities: false,
          ),
          for (var i = 0; i < slide.layers.length; i++)
            if (slide.layers[i].visible)
              _renderLayer(slide.layers[i], i, starts),
          SlideRenderer(
            presentation: p,
            slide: SlideData(
              index: 0,
              elements: const [],
              persistentId: slide.id,
            ),
            drawBackground: false,
            renderPythonActivities: renderPythonActivities,
            renderDashboardActivities: renderDashboardActivities,
            onPythonActivityChanged: onPythonActivityChanged,
            pythonCodeOverrides: pythonCodeOverrides,
            onDashboardExecutionRequested: onDashboardExecutionRequested,
            dashboardCoreAvailable: dashboardCoreAvailable,
            dashboardRuntimeAvailable: dashboardRuntimeAvailable,
          ),
        ],
      ),
    );
  }

  Widget _renderLayer(PresentationLayer layer, int index, List<double> starts) {
    final p = document.presentationData;
    final state = evaluateAnimations(layer.id, slide.animations, starts, time,
        groupIds: layer.content.groupIds);
    final visual = layer.copyWith(
      x: layer.x + state.offsetX,
      y: layer.y + layer.height * (1 - state.scale) / 2,
      width: layer.width * state.scale,
      height: layer.height * state.scale,
    );
    final moved = visual.copyWith(
      x: visual.x + layer.width * (1 - state.scale) / 2,
    );
    final child = Opacity(
      opacity: (layer.opacity * state.opacity).clamp(0, 1),
      child: SlideRenderer(
        presentation: p,
        slide: SlideData(
          index: 0,
          elements: [materializeLayer(moved, p, index)],
        ),
        drawBackground: false,
        interpretCommands: false,
      ),
    );
    if (state.reveal == 1) return child;
    return ClipRect(
      clipper: _RevealClipper(
        Rect.fromLTWH(
          moved.x,
          moved.y,
          math.max(0, moved.width * state.reveal),
          math.max(0, moved.height),
        ),
      ),
      child: child,
    );
  }
}

class _RevealClipper extends CustomClipper<Rect> {
  final Rect rect;
  _RevealClipper(this.rect);
  @override
  Rect getClip(Size size) => rect;
  @override
  bool shouldReclip(_RevealClipper oldClipper) => oldClipper.rect != rect;
}

class DocumentPlayer extends StatefulWidget {
  final PresentationDocument document;
  final int initialSlide;

  /// Abre direto no modo de exibição do apresentador.
  final bool presenterMode;
  final PresentationSession? session;
  final VoidCallback? onExit;
  final bool audienceMode;
  final bool pairedWindow;
  final String quizServerUrl;
  final void Function(String slideId, PptxQuizDefinition definition)?
      onQuizChanged;
  final PythonActivityCodeChanged? onPythonActivityChanged;

  /// Must create a dedicated session over the installed LasecSimul Core; never
  /// falls back to the schematic editor's live Core.
  final DashboardRuntimeBridgeFactory? dashboardBridgeFactory;
  final DashboardPresentationCommandBus? dashboardCommandBus;
  final DashboardPresentationCommandHandler? onDashboardCommand;
  @visibleForTesting
  final ValueChanged<InAppWebViewController>? dashboardControllerAvailable;
  const DocumentPlayer({
    super.key,
    required this.document,
    this.initialSlide = 0,
    this.presenterMode = false,
    this.session,
    this.onExit,
    this.audienceMode = false,
    this.pairedWindow = false,
    this.quizServerUrl = '',
    this.onQuizChanged,
    this.onPythonActivityChanged,
    this.dashboardBridgeFactory,
    this.dashboardCommandBus,
    this.onDashboardCommand,
    this.dashboardControllerAvailable,
  });
  @override
  State<DocumentPlayer> createState() => _DocumentPlayerState();
}

class _DocumentPlayerState extends State<DocumentPlayer> {
  late final PresentationSession _session;
  late int _index = widget.initialSlide.clamp(
    0,
    widget.document.slides.length - 1,
  );
  late bool _presenter = widget.presenterMode;
  final _focus = FocusNode();
  Timer? _timer;
  Timer? _hideControls;

  /// Pinça com dois dedos amplia uma parte do slide (telas de toque).
  final _zoom = TransformationController();
  int _gesturePointers = 0;
  static bool get _touchZoom =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  bool get _zoomed => _zoom.value.getMaxScaleOnAxis() > 1.01;
  bool _black = false;
  bool _controlsVisible = false;
  bool _dashboardCoreAvailable = false;
  bool _dashboardRuntimeAvailable = false;
  DashboardRuntimeBridgeSession? _audienceDashboardSession;
  DashboardPackage? _audienceDashboardPackage;
  String? _audienceDashboardSlideId;
  bool _remoteDashboardRunning = false;
  late bool _wasAudience;
  late final DashboardPresentationCommandHandler _audienceCommandHandler =
      _handleAudienceDashboardCommand;
  final _quizOverrides = <String, PptxQuizDefinition>{};
  final _pythonCodeOverrides = <String, String>{};
  bool get _paired => widget.pairedWindow || widget.audienceMode;
  bool get _showPresenter => _paired
      ? (widget.audienceMode
          ? _session.presenterOnPublic
          : !_session.presenterOnPublic)
      : _presenter;
  bool get _hideAudienceControls => _paired && !_showPresenter;
  double get _time => _session.elapsedSeconds;
  List<double> get _clicks => _session.clickTimes;
  PresentationSlide get _slide => widget.document.slides[_index];
  int _clickCount(PresentationSlide s) =>
      s.animations.where((c) => c.trigger == AnimationTrigger.onClick).length;

  @override
  void initState() {
    super.initState();
    _session = widget.session ??
        PresentationSession(widget.document, initialSlide: widget.initialSlide);
    _index = _session.slideIndex;
    _wasAudience = _paired && !_showPresenter;
    _black = _session.blackout;
    _session.addListener(_onSessionChanged);
    if (_paired) {
      widget.dashboardCommandBus?.register(_audienceCommandHandler);
    }
    unawaited(_checkDashboardEnvironment());
    _timer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      if (!mounted) return;
      if (!widget.audienceMode &&
          _slide.source.advanceAfterMs > 0 &&
          _session.elapsedMilliseconds >= _slide.source.advanceAfterMs) {
        final next = _visibleFrom(_index + 1, 1);
        if (next != null) _session.jumpTo(next);
      }
      setState(() {});
    });
  }

  Future<void> _checkDashboardEnvironment() async {
    try {
      final results = await Future.wait<bool>([
        DashboardRuntimeView.isRuntimeAvailable(),
        widget.dashboardBridgeFactory != null
            ? Future<bool>.value(true)
            : DashboardCoreProvider.isRuntimeAvailable(),
      ]);
      if (!mounted) return;
      setState(() {
        _dashboardRuntimeAvailable = results[0];
        _dashboardCoreAvailable = results[1];
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _dashboardRuntimeAvailable = false;
        _dashboardCoreAvailable = false;
      });
    }
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    widget.dashboardCommandBus?.unregister(_audienceCommandHandler);
    final activeDashboard = _audienceDashboardSession;
    if (activeDashboard != null) unawaited(activeDashboard.close());
    if (widget.session == null) _session.dispose();
    _timer?.cancel();
    _hideControls?.cancel();
    _zoom.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    final isAudience = _paired && !_showPresenter;
    final lostAudienceRole = _wasAudience && !isAudience;
    _wasAudience = isAudience;
    setState(() {
      final changedSlide = _index != _session.slideIndex;
      _index = _session.slideIndex;
      _black = _session.blackout;
      if (changedSlide) {
        _controlsVisible = false;
        _zoom.value = Matrix4.identity();
      }
    });
    if (lostAudienceRole ||
        (isAudience &&
            _audienceDashboardSlideId != null &&
            _audienceDashboardSlideId != _slide.id)) {
      unawaited(_stopAudienceDashboard());
    }
  }

  ({String activityId, DashboardActivity activity, DashboardPackage package})?
      _dashboardReference(String slideId) {
    final activity = widget.document.metadata.activities
        .where((item) => item.type == 'dashboard' && item.slideId == slideId)
        .firstOrNull;
    if (activity == null) return null;
    try {
      final details = DashboardActivity.fromActivity(activity);
      final bytes = widget.document.dashboardPackages[details.sha256];
      if (bytes == null || sha256.convert(bytes).toString() != details.sha256) {
        return null;
      }
      final package = DashboardPackage.decode(bytes);
      if (package.packageId != details.packageId) return null;
      return (
        activityId: activity.id,
        activity: details,
        package: package,
      );
    } catch (_) {
      return null;
    }
  }

  Future<Object?> _handleAudienceDashboardCommand(
      DashboardPresentationCommand command) async {
    if (!_paired || _showPresenter || command.slideId != _slide.id) {
      throw StateError(
          'O Dashboard solicitado não está no slide público atual.');
    }
    final reference = _dashboardReference(command.slideId);
    if (reference == null) {
      throw StateError(
          'O slide público não possui um pacote Dashboard íntegro associado.');
    }
    if (reference.activityId != command.activityId) {
      throw StateError(
          'O ID da atividade Dashboard não corresponde ao pacote associado ao slide público.');
    }
    switch (command.action) {
      case 'start':
        if (_audienceDashboardSlideId == command.slideId &&
            _audienceDashboardPackage?.packageId ==
                reference.package.packageId) {
          return true;
        }
        await _stopAudienceDashboard();
        DashboardRuntimeBridgeSession? runtimeSession;
        if (reference.package.mode == 'lasecsimul-core') {
          final factory =
              widget.dashboardBridgeFactory ?? DashboardCoreProvider.create;
          runtimeSession = await factory(
            activityId: command.activityId,
            slideId: command.slideId,
            activity: reference.activity,
            package: reference.package,
          );
          if (runtimeSession == null) {
            throw StateError(
                'O provider Core do LasecSimul não está disponível.');
          }
        }
        if (!mounted) {
          await runtimeSession?.close();
          return false;
        }
        setState(() {
          _audienceDashboardSlideId = command.slideId;
          _audienceDashboardPackage = reference.package;
          _audienceDashboardSession = runtimeSession;
        });
        return true;
      case 'stop':
        await _stopAudienceDashboard();
        return true;
      case 'pause':
      case 'resume':
      case 'reset':
      case 'step':
        final handler = _audienceDashboardSession?.handle;
        if (handler == null || _audienceDashboardSlideId != command.slideId) {
          throw StateError(
              'O Dashboard ainda não está executando na tela pública.');
        }
        final requestType = switch (command.action) {
          'pause' => 'simulation.pause',
          'resume' => 'simulation.start',
          'step' => 'simulation.step',
          _ => 'simulation.reset',
        };
        await handler(DashboardBridgeRequest(
          sessionId: _audienceDashboardSession!.sessionId,
          requestId: 'presenter-${DateTime.now().microsecondsSinceEpoch}',
          type: requestType,
          payload: const {},
        ));
        return true;
      default:
        throw const FormatException('Comando Dashboard não permitido.');
    }
  }

  Future<void> _stopAudienceDashboard() async {
    final active = _audienceDashboardSession;
    if (_audienceDashboardPackage == null && active == null) return;
    // Shut down the authenticated Core/provider session while the WebView is
    // still mounted. This avoids racing WebView2 teardown against provider
    // socket and runtime cleanup when Stop is requested from the presenter.
    await active?.close();
    if (mounted) {
      setState(() {
        _audienceDashboardSlideId = null;
        _audienceDashboardPackage = null;
        _audienceDashboardSession = null;
      });
    } else {
      _audienceDashboardSlideId = null;
      _audienceDashboardPackage = null;
      _audienceDashboardSession = null;
    }
  }

  /// Próximo/anterior slide visível (o PowerPoint pula slides ocultos).
  int? _visibleFrom(int start, int step) {
    final slides = widget.document.slides;
    for (var i = start; i >= 0 && i < slides.length; i += step) {
      if (!slides[i].source.hidden) return i;
    }
    return null;
  }

  void _next() => _session.advance();

  void _previous() => _session.retreat();

  void _jump(int index) => _session.jumpTo(index);

  void _exit() {
    final callback = widget.onExit;
    if (callback != null) {
      callback();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<bool> _confirmDashboardExecution(DashboardPackage package) async {
    if (package.mode != 'lasecsimul-core') return true;
    final coreModelBytes = package.resolvedCoreModel;
    var containsPython = false;
    if (coreModelBytes != null) {
      final coreModel = jsonDecode(utf8.decode(coreModelBytes));
      if (coreModel is Map && coreModel['components'] is List) {
        containsPython = (coreModel['components'] as List).any(
          (component) =>
              component is Map && component['typeId'] == 'python.programmable',
        );
      }
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Executar simula\u00e7\u00e3o LasecSimul?'),
        content: Text(containsPython
            ? '\u201c${package.name}\u201d iniciar\u00e1 uma inst\u00e2ncia isolada do Core instalado e executar\u00e1 o modelo deste pacote, que cont\u00e9m um componente Python. Continue somente se confiar na origem do dashboard e no c\u00f3digo associado.'
            : '\u201c${package.name}\u201d iniciar\u00e1 uma inst\u00e2ncia isolada do Core instalado e executar\u00e1 o modelo deste pacote. Continue somente se confiar na origem do dashboard.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Executar'),
          ),
        ],
      ),
    );
    return approved == true && mounted;
  }

  Future<void> _openDashboard(
    String activityId,
    String slideId,
    DashboardActivity activity,
    DashboardPackage package,
  ) async {
    DashboardRuntimeBridgeSession? session;
    try {
      if (package.mode == 'lasecsimul-core') {
        if (!await _confirmDashboardExecution(package)) return;
        final factory =
            widget.dashboardBridgeFactory ?? DashboardCoreProvider.create;
        session = await factory(
          activityId: activityId,
          slideId: slideId,
          activity: activity,
          package: package,
        );
        if (session == null) {
          throw StateError(
              'O Core instalado do LasecSimul não está disponível.');
        }
      }
      if (!mounted) {
        await session?.close();
        return;
      }
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => Dialog.fullscreen(
          child: DashboardRuntimeView(
            package: package,
            sessionId: session?.sessionId,
            fullScreen: activity.displayMode == 'fullscreen',
            onRequest: session?.handle,
            onExit: () => Navigator.of(dialogContext).pop(),
            onControllerAvailable: widget.dashboardControllerAvailable,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Não foi possível iniciar o dashboard: $error')),
        );
      }
    } finally {
      try {
        await session?.close();
      } catch (_) {
        // Closing the viewer must not keep the presentation route open.
      }
    }
  }

  Future<void> _requestPublicDashboardCommand(
      DashboardPresentationCommand command) async {
    final send = widget.onDashboardCommand;
    if (send == null) return;
    final reference = _dashboardReference(command.slideId);
    if (reference == null || reference.activityId != command.activityId) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'O Dashboard associado a este slide est\u00e1 inv\u00e1lido.'),
        ));
      }
      return;
    }
    if (command.action == 'start' &&
        !await _confirmDashboardExecution(reference.package)) {
      return;
    }
    try {
      await send(command);
      if (!mounted) return;
      setState(() {
        if (command.action == 'start') _remoteDashboardRunning = true;
        if (command.action == 'stop') _remoteDashboardRunning = false;
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'N\u00e3o foi poss\u00edvel controlar o Dashboard na tela p\u00fablica: $error'),
      ));
    }
  }

  void _onDashboardExecutionRequested(
    String activityId,
    String slideId,
    DashboardActivity activity,
    DashboardPackage package,
  ) {
    if (_paired && _showPresenter && widget.onDashboardCommand != null) {
      unawaited(_requestPublicDashboardCommand(DashboardPresentationCommand(
        action: 'start',
        activityId: activityId,
        slideId: slideId,
      )));
    } else {
      unawaited(_openDashboard(activityId, slideId, activity, package));
    }
  }

  bool _dashboardControlAllowed(DashboardPackage package, String control) {
    final bindings = package.manifest['bindings'];
    if (bindings is! Map) return false;
    final capabilities = bindings['capabilities'];
    return capabilities is List && capabilities.contains(control);
  }

  Widget? _presenterDashboardControls() {
    if (!_paired || !_showPresenter || widget.onDashboardCommand == null) {
      return null;
    }
    final reference = _dashboardReference(_slide.id);
    if (reference == null) return null;
    final package = reference.package;
    Widget commandButton(String action, String tooltip, IconData icon) =>
        IconButton(
          tooltip: tooltip,
          onPressed: () => unawaited(_requestPublicDashboardCommand(
            DashboardPresentationCommand(
              action: action,
              activityId: reference.activityId,
              slideId: _slide.id,
            ),
          )),
          icon: Icon(icon),
          visualDensity: VisualDensity.compact,
        );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _remoteDashboardRunning
              ? 'Dashboard na tela p\u00fablica'
              : 'Dashboard parado',
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
        if (!_remoteDashboardRunning)
          commandButton('start', 'Executar Dashboard na tela p\u00fablica',
              Icons.play_arrow),
        if (_remoteDashboardRunning &&
            _dashboardControlAllowed(package, 'resume'))
          commandButton(
              'resume', 'Retomar Dashboard', Icons.play_circle_outline),
        if (_remoteDashboardRunning &&
            _dashboardControlAllowed(package, 'pause'))
          commandButton('pause', 'Pausar Dashboard', Icons.pause),
        if (_remoteDashboardRunning &&
            _dashboardControlAllowed(package, 'reset'))
          commandButton('reset', 'Resetar Dashboard', Icons.restart_alt),
        if (_remoteDashboardRunning &&
            _dashboardControlAllowed(package, 'step'))
          commandButton(
              'step', 'AvanÃ§ar um passo no Dashboard', Icons.skip_next),
        if (_remoteDashboardRunning)
          commandButton('stop', 'Parar Dashboard', Icons.stop),
      ],
    );
  }

  Widget _canvas(PresentationSlide slide, {bool complete = false}) => FittedBox(
        fit: BoxFit.contain,
        child: DocumentCanvas(
          document: widget.document,
          slide: slide,
          time: complete ? 1e6 : _time,
          clickTimes: complete
              ? List<double>.filled(_clickCount(slide), 0)
              : List<double>.of(_clicks),
          pythonCodeOverrides: _pythonCodeOverrides,
          onPythonActivityChanged: (activityId, slideId, code) {
            setState(() => _pythonCodeOverrides[activityId] = code);
            widget.onPythonActivityChanged?.call(activityId, slideId, code);
          },
          onDashboardExecutionRequested: _paired && !_showPresenter
              ? null
              : _onDashboardExecutionRequested,
          dashboardCoreAvailable: _dashboardCoreAvailable,
          dashboardRuntimeAvailable: _dashboardRuntimeAvailable,
        ),
      );

  Widget _transitionCanvas() {
    final audiencePackage =
        _paired && !_showPresenter && _audienceDashboardSlideId == _slide.id
            ? _audienceDashboardPackage
            : null;
    if (audiencePackage != null) {
      return DashboardRuntimeView(
        key: ValueKey(
            'audience-dashboard-${_slide.id}-${audiencePackage.packageId}'),
        package: audiencePackage,
        sessionId: _audienceDashboardSession?.sessionId,
        onRequest: _audienceDashboardSession?.handle,
        presentationMode: true,
        onControllerAvailable: widget.dashboardControllerAvailable,
      );
    }
    final type = _slide.source.transitionType;
    final duration = type == 'none'
        ? Duration.zero
        : Duration(milliseconds: _slide.source.transitionMs);
    return AnimatedSwitcher(
      duration: duration,
      transitionBuilder: (child, animation) => switch (type) {
        'push' => SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(1, 0),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        'wipe' => SizeTransition(
            sizeFactor: animation,
            axis: Axis.horizontal,
            alignment: AlignmentDirectional.centerStart,
            child: child,
          ),
        _ => FadeTransition(opacity: animation, child: child),
      },
      child: Center(key: ValueKey(_slide.id), child: _canvas(_slide)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final slides = widget.document.slides;
    final p = widget.document.source;
    PptxQuizDefinition? quiz;
    for (final layer in _slide.layers) {
      final description = switch (layer.content) {
        ShapeElement(:final altText) => altText,
        ImageElement(:final altText) => altText,
        _ => null,
      };
      if (PptxQuizMarker.parse(description ?? '') != null) {
        quiz = PptxQuizDefinition.fromMarker(description);
        break;
      }
    }
    if (quiz != null &&
        context.read<ProfessorController?>() == null &&
        !_black) {
      return QuizAudienceSlide(
          key: ValueKey(_slide.id),
          serverUrl: widget.quizServerUrl,
          definition: quiz);
    }
    if (quiz != null &&
        context.read<ProfessorController?>() != null &&
        !_black) {
      final current = _quizOverrides[_slide.id] ?? quiz;
      void save(PptxQuizDefinition definition) {
        final id = _slide.id;
        widget.onQuizChanged?.call(id, definition);
        setState(() => _quizOverrides[id] = definition);
      }

      return QuizSlideRuntime(
        key: ValueKey(_slide.id),
        definition: current,
        onChanged: save,
        onConfigure: !AppEdition.isPlayer &&
                current.mode == 'local' &&
                current.isSupported
            ? () async {
                final id = _slide.id;
                final updated = await editQuizQuestionBank(context, current);
                if (updated == null || !mounted) return;
                widget.onQuizChanged?.call(id, updated);
                setState(() => _quizOverrides[id] = updated);
              }
            : null,
        onPrevious: _previous,
        onNext: _next,
        onExit: _exit,
      );
    }
    if (_showPresenter) {
      return PresenterPanel(
        slideIndex: _index,
        slideCount: slides.length,
        animStep: _clicks.length,
        animTotal: _clickCount(_slide),
        aspectRatio: p.canvasWidth / p.canvasHeight,
        currentSlide: _canvas(_slide),
        nextSlide: _clicks.length < _clickCount(_slide)
            ? _canvas(_slide, complete: true)
            : _visibleFrom(_index + 1, 1) != null
                ? _canvas(slides[_visibleFrom(_index + 1, 1)!], complete: true)
                : null,
        notes: _slide.notes,
        blackScreen: _black,
        onAdvance: _next,
        onRetreat: _previous,
        onJump: _jump,
        onToggleBlack: _session.toggleBlackout,
        onSwap: _paired
            ? _session.togglePresenterDisplay
            : () => setState(() => _presenter = false),
        onExit: _exit,
        dashboardControls: _presenterDashboardControls(),
      );
    }
    return KeyboardListener(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (e) {
        if (e is! KeyDownEvent) return;
        final k = e.logicalKey;
        if (k == LogicalKeyboardKey.arrowRight ||
            k == LogicalKeyboardKey.arrowDown ||
            k == LogicalKeyboardKey.space ||
            k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.pageDown ||
            k == LogicalKeyboardKey.keyN) {
          _next();
        } else if (k == LogicalKeyboardKey.arrowLeft ||
            k == LogicalKeyboardKey.arrowUp ||
            k == LogicalKeyboardKey.pageUp ||
            k == LogicalKeyboardKey.backspace ||
            k == LogicalKeyboardKey.keyP) {
          _previous();
        } else if (k == LogicalKeyboardKey.home) {
          _jump(0);
        } else if (k == LogicalKeyboardKey.end) {
          _jump(slides.length - 1);
        } else if (k == LogicalKeyboardKey.escape) {
          _exit();
        } else if (k == LogicalKeyboardKey.keyB ||
            k == LogicalKeyboardKey.period) {
          _session.toggleBlackout();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: MouseRegion(
          onHover: _hideAudienceControls ? null : (_) => _revealControls(),
          child: Stack(
            children: [
              Positioned.fill(
                child: _touchZoom
                    ? _touchSlide()
                    : GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _slide.source.advanceOnClick ? _next : null,
                        onSecondaryTap: _previous,
                        // Touch screens have no hover or keyboard: swipe to change
                        // slides and long-press to show the controls.
                        onHorizontalDragEnd: (details) {
                          final velocity = details.primaryVelocity ?? 0;
                          if (velocity < -200) _next();
                          if (velocity > 200) _previous();
                        },
                        onLongPress:
                            _hideAudienceControls ? null : _revealControls,
                        child: _black
                            ? const SizedBox.expand()
                            : _transitionCanvas(),
                      ),
              ),
              if (!_hideAudienceControls)
                Positioned(
                  left: 16,
                  bottom: 16,
                  child: AnimatedOpacity(
                    opacity: _controlsVisible ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xCC1E1E1E),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _ctrl(Icons.chevron_left, 'Anterior', _previous),
                          _ctrl(Icons.chevron_right, 'Próximo', _next),
                          _ctrl(
                            Icons.co_present_outlined,
                            'Modo de exibição do apresentador',
                            () => setState(() => _presenter = true),
                          ),
                          _ctrl(
                            _black ? Icons.visibility : Icons.visibility_off,
                            'Tela preta (B)',
                            _session.toggleBlackout,
                          ),
                          _ctrl(Icons.close, 'Encerrar (Esc)', _exit),
                          Padding(
                            padding: const EdgeInsets.only(left: 4, right: 14),
                            child: Text(
                              '${_index + 1} / ${slides.length}',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Slide em tela de toque: pinça amplia/reduz uma região, um dedo arrasta a
  /// área ampliada; sem zoom, deslizar troca de slide. Com zoom, um toque
  /// volta ao tamanho normal em vez de avançar.
  Widget _touchSlide() => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_zoomed) {
            setState(() => _zoom.value = Matrix4.identity());
          } else if (_slide.source.advanceOnClick) {
            _next();
          }
        },
        onLongPress: _hideAudienceControls ? null : _revealControls,
        child: InteractiveViewer(
          transformationController: _zoom,
          minScale: 1,
          maxScale: 6,
          onInteractionStart: (details) =>
              _gesturePointers = details.pointerCount,
          onInteractionUpdate: (details) => _gesturePointers =
              math.max(_gesturePointers, details.pointerCount),
          onInteractionEnd: (details) {
            final wasPinch = _gesturePointers > 1;
            _gesturePointers = 0;
            if (wasPinch || _zoomed) return;
            final velocity = details.velocity.pixelsPerSecond;
            if (velocity.dx.abs() < velocity.dy.abs()) return;
            if (velocity.dx < -200) _next();
            if (velocity.dx > 200) _previous();
          },
          child: _black ? const SizedBox.expand() : _transitionCanvas(),
        ),
      );

  void _revealControls() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _hideControls?.cancel();
    _hideControls = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controlsVisible = false);
    });
  }

  Widget _ctrl(IconData icon, String tip, VoidCallback onTap) => IconButton(
        tooltip: tip,
        icon: Icon(icon, color: Colors.white, size: 20),
        onPressed: onTap,
      );
}
