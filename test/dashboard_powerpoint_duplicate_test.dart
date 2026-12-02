import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';

void main() {
  final officeOutput = Platform.environment['LAZEC_OFFICE_DUPLICATE_PPTX'];
  final duplicateOutput =
      Platform.environment['LAZEC_OFFICE_DUPLICATE_BOTH_PPTX'];

  test(
    'PowerPoint duplicate, move and source deletion keep the Dashboard attached',
    () async {
      final bytes = await File(officeOutput!).readAsBytes();
      final source = PptxParser().parse(bytes);
      final document = PresentationDocument.fromPresentation(source);
      expect(document.slides, hasLength(1));
      final editedText = document.slides.single.source.elements
          .whereType<ShapeElement>()
          .expand((shape) => shape.paragraphs)
          .expand((paragraph) => paragraph.runs)
          .map((run) => run.text)
          .join();
      expect(editedText, contains('PowerPoint edit survived Save As'));
      final activities = document.metadata.activities
          .where((activity) => activity.type == 'dashboard')
          .toList();
      expect(activities, hasLength(1));
      final activity = activities.single;
      expect(activity.slideId, document.slides.single.id);
      final hash = activity.data['sha256'] as String;
      expect(document.dashboardPackages[hash], isNotNull);
      final previews = document.slides.single.layers
          .where((layer) =>
              layer.content is ImageElement &&
              (layer.content as ImageElement)
                      .altText
                      ?.startsWith('LazecDashboardPreview:${activity.id}:') ==
                  true)
          .toList();
      expect(previews, hasLength(1));

      final rewritten = PptxDocumentWriter().write(
        original: bytes,
        document: document,
      );
      final reopened = PresentationDocument.fromPresentation(
        PptxParser().parse(rewritten),
      );
      expect(reopened.metadata.activities, hasLength(1));
      expect(reopened.metadata.activities.single.slideId,
          reopened.slides.single.id);
      expect(reopened.dashboardPackages[hash], isNotNull);
    },
    skip: officeOutput == null
        ? 'Set LAZEC_OFFICE_DUPLICATE_PPTX to the PowerPoint duplicate/delete output.'
        : false,
  );

  test(
    'PowerPoint duplicated Dashboards get independent activities and shared package bytes',
    () async {
      final bytes = await File(duplicateOutput!).readAsBytes();
      final document =
          PresentationDocument.fromPresentation(PptxParser().parse(bytes));
      final activities = document.metadata.activities
          .where((activity) => activity.type == 'dashboard')
          .toList();
      expect(document.slides, hasLength(2));
      expect(activities, hasLength(2));
      expect(activities.map((activity) => activity.id).toSet(), hasLength(2));
      expect(
          activities.map((activity) => activity.slideId).toSet(), hasLength(2));
      final hashes =
          activities.map((activity) => activity.data['sha256']).toSet();
      expect(hashes, hasLength(1),
          reason: 'identical packages should deduplicate');
      expect(document.dashboardPackages, hasLength(1));
      for (final activity in activities) {
        final slide = document.slides.singleWhere(
          (candidate) => candidate.id == activity.slideId,
        );
        expect(
          slide.layers.where((layer) =>
              layer.content is ImageElement &&
              (layer.content as ImageElement)
                      .altText
                      ?.startsWith('LazecDashboardPreview:${activity.id}:') ==
                  true),
          hasLength(1),
        );
      }

      final rewritten = PptxDocumentWriter().write(
        original: bytes,
        document: document,
      );
      final reopened = PresentationDocument.fromPresentation(
        PptxParser().parse(rewritten),
      );
      expect(
        reopened.metadata.activities
            .where((activity) => activity.type == 'dashboard'),
        hasLength(2),
      );
      expect(reopened.dashboardPackages, hasLength(1));
    },
    skip: duplicateOutput == null
        ? 'Set LAZEC_OFFICE_DUPLICATE_BOTH_PPTX to the PowerPoint duplicate output.'
        : false,
  );
}
