import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';

void main() {
  final copiedDeck = Platform.environment['LAZEC_OFFICE_CROSS_DECK_COPY_PPTX'];

  test(
    'PowerPoint cross-presentation copy preserves only the static preview and is reported as orphaned',
    () async {
      final bytes = await File(copiedDeck!).readAsBytes();
      final document =
          PresentationDocument.fromPresentation(PptxParser().parse(bytes));
      expect(document.slides, hasLength(2));
      expect(
        document.metadata.activities
            .where((activity) => activity.type == 'dashboard'),
        isEmpty,
        reason:
            'PowerPoint slide paste did not transfer presentation-level Lazec metadata',
      );
      expect(document.dashboardPackages, isEmpty,
          reason: 'PowerPoint slide paste did not transfer package bytes');
      final copiedSlide = document.slides.last;
      final previews = copiedSlide.layers
          .where((layer) =>
              layer.content is ImageElement &&
              (layer.content as ImageElement)
                      .altText
                      ?.startsWith('LazecDashboardPreview:') ==
                  true)
          .toList();
      expect(previews, hasLength(1),
          reason: 'the ordinary static fallback should remain visible');
      expect(document.orphanDashboardPreviewSlideIds, {copiedSlide.id},
          reason:
              'SlideFlow should offer reimport instead of a broken Run action');
    },
    skip: copiedDeck == null
        ? 'Set LAZEC_OFFICE_CROSS_DECK_COPY_PPTX to the PowerPoint cross-deck copy output.'
        : false,
  );
}
