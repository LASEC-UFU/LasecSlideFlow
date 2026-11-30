import 'package:flutter/foundation.dart';

import 'presentation_document.dart';
import 'animation_cue.dart';

/// Estado único de uma apresentação em execução.
///
/// Tanto a janela da plateia quanto a do apresentador devem observar esta
/// sessão (ou sua réplica IPC), nunca manter índices independentes.
class PresentationSession extends ChangeNotifier {
  PresentationSession(this.document,
      {int initialSlide = 0, int Function()? nowMs})
      : _slideIndex = initialSlide.clamp(0, document.slides.length - 1),
        _nowMs = nowMs ?? _systemNowMs {
    _slideStartEpochMs = _nowMs();
  }

  static int _systemNowMs() => DateTime.now().millisecondsSinceEpoch;

  final PresentationDocument document;
  final int Function() _nowMs;
  int _slideIndex;
  int _animationStep = 0;
  bool _blackout = false;
  bool _presenterOnPublic = false;
  late int _slideStartEpochMs;
  final List<int> _clickEpochMs = [];

  int get slideIndex => _slideIndex;
  int get animationStep => _animationStep;
  bool get blackout => _blackout;
  bool get presenterOnPublic => _presenterOnPublic;
  int get elapsedMilliseconds =>
      (_nowMs() - _slideStartEpochMs).clamp(0, 1 << 53);
  double get elapsedSeconds => elapsedMilliseconds / 1000;
  List<double> get clickTimes => List<double>.unmodifiable(
        _clickEpochMs.map((click) => (click - _slideStartEpochMs) / 1000),
      );
  PresentationSlide get slide => document.slides[_slideIndex];
  int get animationTotal => slide.animations
      .where((cue) => cue.trigger == AnimationTrigger.onClick)
      .length;

  Map<String, Object> toWireState() => {
        'slideIndex': _slideIndex,
        'animationStep': _animationStep,
        'blackout': _blackout,
        'presenterOnPublic': _presenterOnPublic,
        'slideStartEpochMs': _slideStartEpochMs,
        'clickEpochMs': List<int>.of(_clickEpochMs),
      };

  void applyWireState(Map<Object?, Object?> state) {
    final index = state['slideIndex'];
    final step = state['animationStep'];
    final blackout = state['blackout'];
    final presenterOnPublic = state['presenterOnPublic'];
    final start = state['slideStartEpochMs'];
    final clicks = state['clickEpochMs'];
    if (index is! int ||
        step is! int ||
        blackout is! bool ||
        presenterOnPublic is! bool ||
        start is! int ||
        clicks is! List ||
        clicks.any((click) => click is! int)) {
      return;
    }
    final nextIndex = index.clamp(0, document.slides.length - 1);
    final nextStep = step.clamp(0, _clickCount(document.slides[nextIndex]));
    if (clicks.length != nextStep) return;
    if (_slideIndex == nextIndex &&
        _animationStep == nextStep &&
        _blackout == blackout &&
        _presenterOnPublic == presenterOnPublic &&
        _slideStartEpochMs == start &&
        listEquals(_clickEpochMs, clicks)) {
      return;
    }
    _slideIndex = nextIndex;
    _animationStep = nextStep;
    _blackout = blackout;
    _presenterOnPublic = presenterOnPublic;
    _slideStartEpochMs = start;
    _clickEpochMs
      ..clear()
      ..addAll(clicks.cast<int>());
    notifyListeners();
  }

  void advance() {
    if (_animationStep < animationTotal) {
      _animationStep++;
      _clickEpochMs.add(_nowMs());
    } else {
      final next = _visibleSlide(_slideIndex + 1, 1);
      if (next == null) return;
      _slideIndex = next;
      _animationStep = 0;
      _resetTimeline();
    }
    notifyListeners();
  }

  void retreat() {
    if (_animationStep > 0) {
      _animationStep--;
      _clickEpochMs.removeLast();
    } else {
      final previous = _visibleSlide(_slideIndex - 1, -1);
      if (previous == null) return;
      _slideIndex = previous;
      _animationStep = _clickCount(document.slides[previous]);
      _resetTimeline();
      _clickEpochMs.addAll(
        List<int>.filled(_animationStep, _slideStartEpochMs - 100000),
      );
    }
    notifyListeners();
  }

  void jumpTo(int index) {
    final target = index.clamp(0, document.slides.length - 1);
    if (_slideIndex == target && _animationStep == 0) return;
    _slideIndex = target;
    _animationStep = 0;
    _resetTimeline();
    notifyListeners();
  }

  void toggleBlackout() {
    _blackout = !_blackout;
    notifyListeners();
  }

  void togglePresenterDisplay() {
    _presenterOnPublic = !_presenterOnPublic;
    notifyListeners();
  }

  void _resetTimeline() {
    _slideStartEpochMs = _nowMs();
    _clickEpochMs.clear();
  }

  int? _visibleSlide(int start, int direction) {
    for (var i = start; i >= 0 && i < document.slides.length; i += direction) {
      if (!document.slides[i].source.hidden) return i;
    }
    return null;
  }

  int _clickCount(PresentationSlide value) => value.animations
      .where((cue) => cue.trigger == AnimationTrigger.onClick)
      .length;
}
