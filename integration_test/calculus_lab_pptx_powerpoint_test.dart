import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'embeds the real Calculus Lab package in a reopenable PowerPoint file',
      (tester) async {
    if (!Platform.isWindows) {
      markTestSkipped('The PowerPoint desktop package test is Windows-only.');
      return;
    }

    final packageBytes = Uint8List.fromList(await File(
      'integration_test/fixtures/calculus-lab-tank-process.lazecdashboard',
    ).readAsBytes());
    final package = DashboardPackage.decode(packageBytes);
    final original = await File('assets/blank_presentation.pptx').readAsBytes();
    final parsedOriginal = PptxParser().parse(original);
    expect(parsedOriginal.slides, hasLength(1));

    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(parsedOriginal),
    );
    try {
      final imported = PresentationTools(bus).call('dashboard.import', {
        'slideId': bus.document.slides.single.id,
        'base64': base64Encode(packageBytes),
      });
      expect(imported['ok'], isTrue, reason: '$imported');

      final activity = bus.document.metadata.activities.singleWhere(
        (item) => item.type == 'dashboard',
      );
      final packageHash = sha256.convert(packageBytes).toString();
      expect(activity.data['packageId'], package.packageId);
      expect(activity.data['sha256'], packageHash);
      expect(activity.slideId, bus.document.slides.single.id);

      final saved = PptxDocumentWriter().write(
        original: original,
        document: bus.document,
      );
      final output = File('build/calculus-lab-powerpoint-host.pptx');
      await output.parent.create(recursive: true);
      await output.writeAsBytes(saved);

      final reopened = PresentationDocument.fromPresentation(
        PptxParser().parse(saved),
      );
      final reopenedActivity = reopened.metadata.activities.singleWhere(
        (item) => item.type == 'dashboard',
      );
      final embedded = reopened.source.lazecResources[packageHash];
      expect(reopened.source.lazecMetadataError, isNull);
      expect(reopenedActivity.id, activity.id);
      expect(reopenedActivity.slideId, activity.slideId);
      expect(reopenedActivity.data['packageId'], package.packageId);
      expect(embedded, isNotNull);
      expect(sha256.convert(embedded!).toString(), packageHash);
      expect(DashboardPackage.decode(embedded).packageId, package.packageId);
      expect(reopened.orphanDashboardPreviewSlideIds, isEmpty);

      // PowerPoint without Lazec uses this ordinary slide image as its fallback.
      final previewMarkers = reopened.slides.single.layers.where((layer) {
        final content = layer.content;
        return content is ImageElement &&
            (content.altText?.startsWith('LazecDashboardPreview:') ?? false);
      });
      expect(previewMarkers, hasLength(1));
    } finally {
      bus.dispose();
    }
  });
}
