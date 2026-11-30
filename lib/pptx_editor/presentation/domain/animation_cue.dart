enum AnimationEffect {
  appear,
  disappear,
  fadeIn,
  fadeOut,
  slideIn,
  slideOut,
  zoomIn,
  zoomOut,
  wipe,
  move,
  scale,
  opacity,
}

enum AnimationTrigger { onClick, withPrevious, afterPrevious, automatic }

class AnimationCue {
  final String id, elementId;
  final int? timingId;
  final int? targetGroupId;
  final AnimationEffect effect;
  final AnimationTrigger trigger;
  final double duration, delay, value;
  const AnimationCue({
    required this.id,
    required this.elementId,
    required this.effect,
    this.timingId,
    this.targetGroupId,
    this.trigger = AnimationTrigger.onClick,
    this.duration = 0.5,
    this.delay = 0,
    this.value = 100,
  });
  Map<String, Object?> toJson() => {
        'id': id,
        'elementId': elementId,
        if (timingId != null) 'timingId': timingId,
        if (targetGroupId != null) 'targetGroupId': targetGroupId,
        'effect': effect.name,
        'trigger': trigger.name,
        'duration': duration,
        'delay': delay,
        'value': value,
      };
  factory AnimationCue.fromJson(Map<String, dynamic> m) {
    final cue = AnimationCue(
      id: m['id'] as String,
      elementId: m['elementId'] as String,
      timingId: (m['timingId'] as num?)?.toInt(),
      targetGroupId: (m['targetGroupId'] as num?)?.toInt(),
      effect: AnimationEffect.values.byName(m['effect'] as String),
      trigger: AnimationTrigger.values.byName(m['trigger'] as String),
      duration: (m['duration'] as num).toDouble(),
      delay: (m['delay'] as num).toDouble(),
      value: (m['value'] as num).toDouble(),
    );
    if (cue.id.isEmpty ||
        cue.elementId.isEmpty ||
        !cue.duration.isFinite ||
        cue.duration < 0 ||
        !cue.delay.isFinite ||
        cue.delay < 0 ||
        !cue.value.isFinite) {
      throw const FormatException('Animação inválida.');
    }
    return cue;
  }
}

/// Click times use seconds since playback began. Missing clicks stay pending.
List<double> scheduleAnimations(
  List<AnimationCue> cues,
  List<double> clickTimes,
) {
  final starts = <double>[];
  var click = 0;
  for (var i = 0; i < cues.length; i++) {
    final cue = cues[i];
    final previous = i == 0 ? 0.0 : starts[i - 1];
    final start = switch (cue.trigger) {
      AnimationTrigger.onClick =>
        click < clickTimes.length ? clickTimes[click++] : double.infinity,
      AnimationTrigger.withPrevious => previous,
      AnimationTrigger.afterPrevious =>
        previous + (i == 0 ? 0 : cues[i - 1].duration),
      AnimationTrigger.automatic => 0.0,
    };
    starts.add(start + cue.delay);
  }
  return starts;
}

class AnimatedLayerState {
  final double opacity, offsetX, scale, reveal;
  const AnimatedLayerState({
    this.opacity = 1,
    this.offsetX = 0,
    this.scale = 1,
    this.reveal = 1,
  });
}

AnimatedLayerState evaluateAnimations(
    String elementId, List<AnimationCue> cues, List<double> starts, double time,
    {List<int> groupIds = const []}) {
  double opacity = 1, offset = 0, scale = 1, reveal = 1;
  var applied = false;
  for (var i = 0; i < cues.length; i++) {
    final c = cues[i];
    if (c.elementId != elementId &&
        (c.targetGroupId == null || !groupIds.contains(c.targetGroupId))) {
      continue;
    }
    final before = time < starts[i];
    // A later entrance must not hide an earlier visible state.
    if (before && applied) continue;
    final raw = before
        ? 0.0
        : c.duration == 0
            ? 1.0
            : ((time - starts[i]) / c.duration).clamp(0.0, 1.0);
    final t = raw * raw * (3 - 2 * raw);
    switch (c.effect) {
      case AnimationEffect.appear:
        opacity = before ? 0 : 1;
      case AnimationEffect.disappear:
        opacity = before ? 1 : 0;
      case AnimationEffect.fadeIn:
        opacity = t;
      case AnimationEffect.fadeOut:
        opacity = 1 - t;
      case AnimationEffect.slideIn:
        opacity = before ? 0 : 1;
        offset = c.value * (1 - t);
      case AnimationEffect.slideOut:
        offset = c.value * t;
        opacity = raw == 1 ? 0 : 1;
      case AnimationEffect.zoomIn:
        scale = 0.5 + t * 0.5;
        opacity = t;
      case AnimationEffect.zoomOut:
        scale = 1 + t * 0.5;
        opacity = 1 - t;
      case AnimationEffect.wipe:
        reveal = t;
      case AnimationEffect.move:
        offset = c.value * t;
      case AnimationEffect.scale:
        scale = 1 + (c.value.clamp(0.01, 10) - 1) * t;
      case AnimationEffect.opacity:
        opacity = 1 + (c.value.clamp(0, 1) - 1) * t;
    }
    applied = true;
  }
  return AnimatedLayerState(
    opacity: opacity,
    offsetX: offset,
    scale: scale,
    reveal: reveal,
  );
}
