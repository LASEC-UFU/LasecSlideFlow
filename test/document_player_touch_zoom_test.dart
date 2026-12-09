import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_session.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/document_player.dart';

void main() {
  testWidgets('touch slideshow: swipe changes slide, pinch zooms instead',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: []),
        SlideData(index: 1, elements: []),
        SlideData(index: 2, elements: []),
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final document = PresentationDocument.fromPresentation(source);
    final session = PresentationSession(document);
    await tester.pumpWidget(MaterialApp(
      home: DocumentPlayer(document: document, session: session),
    ));
    final viewer = find.byType(InteractiveViewer);
    expect(viewer, findsOneWidget);
    final center = tester.getCenter(viewer);

    await tester.fling(viewer, const Offset(-300, 0), 1500);
    await tester.pump(const Duration(milliseconds: 50));
    expect(session.slideIndex, 1);

    // Pinch out with two fingers: zooms, does not change the slide.
    final a = await tester.startGesture(center - const Offset(20, 0));
    final b = await tester.startGesture(center + const Offset(20, 0));
    for (var i = 1; i <= 10; i++) {
      await a.moveTo(center - Offset(20.0 + i * 15, 0));
      await b.moveTo(center + Offset(20.0 + i * 15, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(session.slideIndex, 1);
    final controller =
        tester.widget<InteractiveViewer>(viewer).transformationController!;
    expect(controller.value.getMaxScaleOnAxis(), greaterThan(1.5));

    // While zoomed a tap goes back to normal size instead of advancing.
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 400));
    expect(session.slideIndex, 1);
    expect(controller.value.getMaxScaleOnAxis(), closeTo(1, 0.01));

    await tester.pumpWidget(const SizedBox.shrink());
    session.dispose();
    debugDefaultTargetPlatformOverride = null;
  });
}
