import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/animation_cue.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_session.dart';

void main() {
  test('uses one authoritative state for animation and visible slides', () {
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: []),
        SlideData(index: 1, elements: [], hidden: true),
        SlideData(index: 2, elements: []),
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final document = PresentationDocument(source: source, slides: [
      PresentationSlide(
          id: 'a',
          source: source.slides[0],
          layers: const [],
          animations: const [
            AnimationCue(
                id: 'cue', elementId: 'x', effect: AnimationEffect.appear),
          ]),
      PresentationSlide(
          id: 'hidden', source: source.slides[1], layers: const []),
      PresentationSlide(id: 'c', source: source.slides[2], layers: const []),
    ]);
    final session = PresentationSession(document);
    session.advance();
    expect(session.slideIndex, 0);
    expect(session.animationStep, 1);
    session.advance();
    expect(session.slideIndex, 2);
    expect(session.animationStep, 0);
    session.toggleBlackout();
    expect(session.blackout, isTrue);
    final mirror = PresentationSession(document);
    mirror.applyWireState(session.toWireState());
    expect(mirror.toWireState(), session.toWireState());
  });
}
