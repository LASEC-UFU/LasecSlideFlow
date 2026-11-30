import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/animation_cue.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_session.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/document_player.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/presenter_panel.dart';

void main() {
  test('one imported group cue animates every member', () {
    const cue = AnimationCue(
      id: 'group-cue',
      elementId: 'first',
      targetGroupId: 8,
      effect: AnimationEffect.appear,
      duration: 0,
    );
    final decoded = AnimationCue.fromJson(cue.toJson());
    expect(decoded.targetGroupId, 8);
    expect(evaluateAnimations('first', [decoded], [1], 0).opacity, 0);
    expect(
        evaluateAnimations('second', [decoded], [1], 0, groupIds: [8]).opacity,
        0);
    expect(evaluateAnimations('outside', [decoded], [1], 0).opacity, 1);
    expect(
        evaluateAnimations('second', [decoded], [1], 1, groupIds: [8]).opacity,
        1);
  });
  testWidgets('swaps presenter and audience roles across paired windows',
      (tester) async {
    final source = PresentationData(
      slides: const [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final document = PresentationDocument.fromPresentation(source);
    final mainSession = PresentationSession(document);
    final publicSession = PresentationSession(document);

    await tester.pumpWidget(MaterialApp(
      home: DocumentPlayer(
        document: document,
        session: mainSession,
        pairedWindow: true,
      ),
    ));
    expect(find.byType(PresenterPanel), findsOneWidget);

    await tester.tap(find.byTooltip('Trocar para a tela da plateia'));
    await tester.pump();
    expect(mainSession.presenterOnPublic, true);
    publicSession.applyWireState(mainSession.toWireState());
    await tester.pump();
    expect(find.byType(PresenterPanel), findsNothing);

    await tester.pumpWidget(MaterialApp(
      home: DocumentPlayer(
        document: document,
        session: publicSession,
        audienceMode: true,
      ),
    ));
    expect(find.byType(PresenterPanel), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    mainSession.dispose();
    publicSession.dispose();
  });

  test('uses one authoritative state for animation and visible slides', () {
    var now = 1000000;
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
                id: 'cue',
                elementId: 'x',
                effect: AnimationEffect.fadeIn,
                duration: 1),
          ]),
      PresentationSlide(
          id: 'hidden', source: source.slides[1], layers: const []),
      PresentationSlide(id: 'c', source: source.slides[2], layers: const []),
    ]);
    final session = PresentationSession(document, nowMs: () => now);
    now += 200;
    session.advance();
    expect(session.slideIndex, 0);
    expect(session.animationStep, 1);
    expect(session.clickTimes, [0.2]);
    final starts = scheduleAnimations(
        document.slides.first.animations, session.clickTimes);
    expect(starts, [0.2]);
    expect(
      evaluateAnimations('x', document.slides.first.animations, starts, 0.2)
          .opacity,
      0,
    );
    expect(
      evaluateAnimations('x', document.slides.first.animations, starts, 0.7)
          .opacity,
      closeTo(0.5, 0.001),
    );
    final audience = PresentationSession(document, nowMs: () => now);
    audience.applyWireState(session.toWireState());
    expect(audience.clickTimes, session.clickTimes);
    expect(audience.elapsedMilliseconds, session.elapsedMilliseconds);
    audience.dispose();
    now += 300;
    session.advance();
    expect(session.slideIndex, 2);
    expect(session.animationStep, 0);
    session.toggleBlackout();
    expect(session.blackout, isTrue);
    final mirror = PresentationSession(document, nowMs: () => now);
    mirror.applyWireState(session.toWireState());
    expect(mirror.toWireState(), session.toWireState());
    session.togglePresenterDisplay();
    mirror.applyWireState(session.toWireState());
    expect(mirror.presenterOnPublic, isTrue);
    expect(mirror.toWireState(), session.toWireState());
  });
}
