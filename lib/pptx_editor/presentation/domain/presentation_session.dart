import 'package:flutter/foundation.dart';

import 'presentation_document.dart';
import 'animation_cue.dart';

/// Estado único de uma apresentação em execução.
///
/// Tanto a janela da plateia quanto a do apresentador devem observar esta
/// sessão (ou sua réplica IPC), nunca manter índices independentes.
class PresentationSession extends ChangeNotifier {
  PresentationSession(this.document, {int initialSlide = 0})
      : _slideIndex = initialSlide.clamp(0, document.slides.length - 1);

  final PresentationDocument document;
  int _slideIndex;
  int _animationStep = 0;
  bool _blackout = false;

  int get slideIndex => _slideIndex;
  int get animationStep => _animationStep;
  bool get blackout => _blackout;
  PresentationSlide get slide => document.slides[_slideIndex];
  int get animationTotal => slide.animations
      .where((cue) => cue.trigger == AnimationTrigger.onClick)
      .length;

  Map<String, Object> toWireState() => {
        'slideIndex': _slideIndex,
        'animationStep': _animationStep,
        'blackout': _blackout,
      };

  void applyWireState(Map<Object?, Object?> state) {
    final index = state['slideIndex'];
    final step = state['animationStep'];
    final blackout = state['blackout'];
    if (index is! int || step is! int || blackout is! bool) {
      return;
    }
    final nextIndex = index.clamp(0, document.slides.length - 1);
    final nextStep = step.clamp(0, _clickCount(document.slides[nextIndex]));
    if (_slideIndex == nextIndex &&
        _animationStep == nextStep &&
        _blackout == blackout) {
      return;
    }
    _slideIndex = nextIndex;
    _animationStep = nextStep;
    _blackout = blackout;
    notifyListeners();
  }

  void advance() {
    if (_animationStep < animationTotal) {
      _animationStep++;
    } else {
      final next = _visibleSlide(_slideIndex + 1, 1);
      if (next == null) return;
      _slideIndex = next;
      _animationStep = 0;
    }
    notifyListeners();
  }

  void retreat() {
    if (_animationStep > 0) {
      _animationStep--;
    } else {
      final previous = _visibleSlide(_slideIndex - 1, -1);
      if (previous == null) return;
      _slideIndex = previous;
      _animationStep = _clickCount(document.slides[previous]);
    }
    notifyListeners();
  }

  void jumpTo(int index) {
    final target = index.clamp(0, document.slides.length - 1);
    if (_slideIndex == target && _animationStep == 0) return;
    _slideIndex = target;
    _animationStep = 0;
    notifyListeners();
  }

  void toggleBlackout() {
    _blackout = !_blackout;
    notifyListeners();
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
