import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/pptx_models.dart';
import '../../widgets/slide_renderer.dart';
import '../domain/presentation_document.dart';
import '../domain/animation_cue.dart';
import '../infrastructure/legacy_adapter.dart';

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
    final state = evaluateAnimations(layer.id, slide.animations, starts, time);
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
  const DocumentPlayer({
    super.key,
    required this.document,
    this.initialSlide = 0,
  });
  @override
  State<DocumentPlayer> createState() => _DocumentPlayerState();
}

class _DocumentPlayerState extends State<DocumentPlayer> {
  late int _index = widget.initialSlide.clamp(
    0,
    widget.document.slides.length - 1,
  );
  final _clock = Stopwatch();
  final _total = Stopwatch();
  final _focus = FocusNode();
  final _clicks = <double>[];
  Timer? _timer;
  bool _black = false, _notes = false;
  double get _time => _clock.elapsedMilliseconds / 1000;
  PresentationSlide get _slide => widget.document.slides[_index];
  @override
  void initState() {
    super.initState();
    _clock.start();
    _total.start();
    _timer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _clock.stop();
    _total.stop();
    _focus.dispose();
    super.dispose();
  }

  void _reset() {
    _clicks.clear();
    _clock.reset();
  }

  void _next() => setState(() {
        final needed = _slide.animations
            .where((c) => c.trigger == AnimationTrigger.onClick)
            .length;
        if (_clicks.length < needed) {
          _clicks.add(_time);
        } else if (_index < widget.document.slides.length - 1) {
          _index++;
          _reset();
        }
      });
  void _previous() => setState(() {
        if (_clicks.isNotEmpty) {
          _clicks.removeLast();
        } else if (_index > 0) {
          _index--;
          _reset();
        }
      });
  @override
  Widget build(BuildContext context) => KeyboardListener(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: (e) {
          if (e is! KeyDownEvent) return;
          if (e.logicalKey == LogicalKeyboardKey.arrowRight ||
              e.logicalKey == LogicalKeyboardKey.space) {
            _next();
          }
          if (e.logicalKey == LogicalKeyboardKey.arrowLeft) _previous();
          if (e.logicalKey == LogicalKeyboardKey.escape) Navigator.pop(context);
          if (e.logicalKey == LogicalKeyboardKey.keyB) {
            setState(() => _black = !_black);
          }
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            title: Text(
              'Slide ${_index + 1}/${widget.document.slides.length} Â· '
              '${_total.elapsed.inMinutes}:${(_total.elapsed.inSeconds % 60).toString().padLeft(2, '0')}',
            ),
            actions: [
              IconButton(
                tooltip: 'Notas do apresentador',
                onPressed: () => setState(() => _notes = !_notes),
                icon: const Icon(Icons.notes),
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: _black
                    ? const SizedBox.expand()
                    : Center(
                        child: FittedBox(
                          child: DocumentCanvas(
                            document: widget.document,
                            slide: _slide,
                            time: _time,
                            clickTimes: _clicks,
                          ),
                        ),
                      ),
              ),
              if (_notes)
                Container(
                  color: Theme.of(context).colorScheme.surface,
                  padding: const EdgeInsets.all(16),
                  height: 160,
                  width: double.infinity,
                  child: SingleChildScrollView(
                    child: SelectableText(
                      _slide.notes.isEmpty ? '(sem notas)' : _slide.notes,
                    ),
                  ),
                ),
              Wrap(
                spacing: 12,
                children: [
                  TextButton(onPressed: _previous, child: const Text('Voltar')),
                  TextButton(
                    onPressed: () => setState(_reset),
                    child: const Text('Reiniciar slide'),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      if (_clock.isRunning) {
                        _clock.stop();
                        _total.stop();
                      } else {
                        _clock.start();
                        _total.start();
                      }
                    }),
                    child: Text(_clock.isRunning ? 'Pausar' : 'Continuar'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _black = !_black),
                    child: const Text('Tela preta'),
                  ),
                  FilledButton(onPressed: _next, child: const Text('AvanÃ§ar')),
                ],
              ),
            ],
          ),
        ),
      );
}
