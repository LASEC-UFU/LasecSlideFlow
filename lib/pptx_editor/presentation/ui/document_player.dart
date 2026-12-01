import 'package:provider/provider.dart';
import '../../../core/utils/pptx_quiz_marker.dart';
import '../../../core/utils/pptx_quiz_definition.dart';
import '../../../presentation/controllers/professor_controller.dart';
import 'quiz_slide_runtime.dart';
import 'quiz_audience_slide.dart';
import 'quiz_question_bank.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/pptx_models.dart';
import '../../widgets/slide_renderer.dart';
import '../domain/presentation_document.dart';
import '../domain/presentation_session.dart';
import '../domain/animation_cue.dart';
import '../infrastructure/legacy_adapter.dart';
import 'presenter_panel.dart';

class DocumentCanvas extends StatelessWidget {
  final PresentationDocument document;
  final PresentationSlide slide;
  final double time;
  final List<double> clickTimes;
  const DocumentCanvas({
    super.key,
    required this.document,
    required this.slide,
    this.time = 0,
    this.clickTimes = const [],
  });

  @override
  Widget build(BuildContext context) {
    final p = document.source;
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
              background: slide.source.background,
            ),
          ),
          for (var i = 0; i < slide.layers.length; i++)
            if (slide.layers[i].visible)
              _renderLayer(slide.layers[i], i, starts),
        ],
      ),
    );
  }

  Widget _renderLayer(PresentationLayer layer, int index, List<double> starts) {
    final p = document.source;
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
  bool _black = false;
  bool _controlsVisible = false;
  final _quizOverrides = <String, PptxQuizDefinition>{};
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
    _black = _session.blackout;
    _session.addListener(_onSessionChanged);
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

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    if (widget.session == null) _session.dispose();
    _timer?.cancel();
    _hideControls?.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    setState(() {
      final changedSlide = _index != _session.slideIndex;
      _index = _session.slideIndex;
      _black = _session.blackout;
      if (changedSlide) _controlsVisible = false;
    });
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

  Widget _canvas(PresentationSlide slide, {bool complete = false}) => FittedBox(
        fit: BoxFit.contain,
        child: DocumentCanvas(
          document: widget.document,
          slide: slide,
          time: complete ? 1e6 : _time,
          clickTimes: complete
              ? List<double>.filled(_clickCount(slide), 0)
              : List<double>.of(_clicks),
        ),
      );

  Widget _transitionCanvas() {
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
            axisAlignment: -1,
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
        onConfigure: current.mode == 'local'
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
          onHover: _hideAudienceControls
              ? null
              : (_) {
                  if (!_controlsVisible) {
                    setState(() => _controlsVisible = true);
                  }
                  _hideControls?.cancel();
                  _hideControls = Timer(const Duration(seconds: 3), () {
                    if (mounted) setState(() => _controlsVisible = false);
                  });
                },
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _slide.source.advanceOnClick ? _next : null,
                  onSecondaryTap: _previous,
                  child: _black ? const SizedBox.expand() : _transitionCanvas(),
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

  Widget _ctrl(IconData icon, String tip, VoidCallback onTap) => IconButton(
        tooltip: tip,
        icon: Icon(icon, color: Colors.white, size: 20),
        onPressed: onTap,
      );
}
