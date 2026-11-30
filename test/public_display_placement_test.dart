import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/public_display_placement.dart';

void main() {
  const primary = Display(
    id: 'main',
    size: Size(1920, 1080),
    visiblePosition: Offset.zero,
  );
  const projector = Display(
    id: 'projector',
    size: Size(1280, 1024),
    visiblePosition: Offset(-1280, 0),
  );

  test('places the audience fullscreen on the selected secondary display', () {
    final placement =
        choosePublicDisplay([primary, projector], primary, 'projector');
    expect(placement.displayId, 'projector');
    expect(placement.fullScreen, true);
    expect(placement.bounds, const Rect.fromLTWH(-1280, 0, 1280, 1024));
  });

  test('honors a selected projector among several secondary displays', () {
    const secondProjector = Display(
      id: 'second-projector',
      size: Size(1600, 900),
      visiblePosition: Offset(1920, -200),
    );
    final placement = choosePublicDisplay(
      [primary, projector, secondProjector],
      primary,
      'second-projector',
    );
    expect(placement.displayId, 'second-projector');
    expect(placement.bounds, const Rect.fromLTWH(1920, -200, 1600, 900));
  });

  test('recovers visibly when the projector is removed and reconnected', () {
    final withoutProjector =
        choosePublicDisplay([primary], primary, 'projector');
    expect(withoutProjector.displayId, 'main');
    expect(withoutProjector.fullScreen, false);
    expect(withoutProjector.bounds, const Rect.fromLTWH(0, 0, 1536, 864));

    const reconnected = Display(
      id: 'new-projector-id',
      size: Size(1024, 768),
      visiblePosition: Offset(1920, 0),
    );
    final restored = choosePublicDisplay(
      [primary, reconnected],
      primary,
      'projector',
    );
    expect(restored.displayId, 'new-projector-id');
    expect(restored.fullScreen, true);
    expect(restored.bounds, const Rect.fromLTWH(1920, 0, 1024, 768));
  });
}
