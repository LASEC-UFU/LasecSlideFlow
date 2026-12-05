// A deck created and saved by PowerPoint 16 through the LasecSlideFlow COM
// add-in (tool/quiz_host_probe/Test-PowerPointInteractiveSlides.ps1): blank
// slide, then Quiz, Python, HTML and Flutter WASM slides inserted with the
// ribbon code paths, with a Python edit made in PowerPoint's edit mode.
// SlideFlow must open it, find each slide's Activity, and save it back.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/interactive_activity.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/python_activity.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/python_slide_preview.dart';

const _fixture = 'integration_test/fixtures/powerpoint-interactive-slides.pptx';

Map<String, InteractiveActivity> _bySlide(PresentationDocument document) => {
      for (final activity in document.metadata.activities)
        activity.slideId: activity,
    };

void _expectDeck(PresentationDocument document) {
  expect(document.slides, hasLength(5));
  final activities = _bySlide(document);
  expect(activities[document.slides[0].id], isNull,
      reason: 'the first slide is plain content');

  final quiz = activities[document.slides[1].id]!;
  expect(quiz.type, 'quiz');
  expect(quiz.data.containsKey('studentPassword'), isFalse,
      reason: 'credentials are never written to the PPTX');
  final quizPreview = document.slides[1].layers
      .map((layer) => layer.content)
      .whereType<ImageElement>()
      .where((image) => image.altText == 'LazecQuizPreview');
  expect(quizPreview, hasLength(1),
      reason: 'the add-in adds the same native Quiz preview as SlideFlow');

  final python = PythonActivity.fromActivity(activities[document.slides[2].id]!);
  expect(python.code, "print('editado no modo de edicao do PowerPoint')\n",
      reason: 'the edit made in PowerPoint edit mode is the persisted code');
  final preview = document.slides[2].layers
      .map((layer) => layer.content)
      .whereType<ImageElement>()
      .where((image) =>
          PythonSlidePreview.activityIdFromAltText(image.altText) ==
          activities[document.slides[2].id]!.id);
  expect(preview, hasLength(1), reason: 'one native fallback image');

  final html = activities[document.slides[3].id]!;
  final flutter = activities[document.slides[4].id]!;
  for (final (activity, packageId, wasm) in [
    (html, 'lancamento-obliquo', false),
    (flutter, 'parabola-wasm', true),
  ]) {
    expect(activity.type, 'dashboard');
    expect(activity.data['packageId'], packageId);
    final bytes =
        document.source.lazecResources[activity.data['sha256'] as String];
    expect(bytes, isNotNull, reason: '$packageId is embedded in the PPTX');
    final package = DashboardPackage.decode(bytes!);
    expect(package.mode, 'offline-interactive');
    expect(package.allowsWebAssembly, wasm);
  }
}

void main() {
  test('SlideFlow opens the Quiz, Python, HTML and Flutter WASM slides '
      'that PowerPoint saved', () {
    final bytes = File(_fixture).readAsBytesSync();
    _expectDeck(PresentationDocument.fromPresentation(PptxParser().parse(bytes)));
  });

  test('and saves them back without losing any Activity or package', () {
    final original = File(_fixture).readAsBytesSync();
    final opened =
        PresentationDocument.fromPresentation(PptxParser().parse(original));
    final saved =
        PptxDocumentWriter().write(original: original, document: opened);
    final reopened =
        PresentationDocument.fromPresentation(PptxParser().parse(saved));
    _expectDeck(reopened);
    expect(
      {for (final a in reopened.metadata.activities) a.id},
      {for (final a in opened.metadata.activities) a.id},
      reason: 'Activity identities are stable across SlideFlow saves',
    );
  });
}
