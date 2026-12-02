import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';

void main() {
  final officeOutput = Platform.environment['LAZEC_OFFICE_ROUNDTRIP_PPTX'];

  test(
    'Microsoft PowerPoint round trip preserves dashboard OPC data and static fallback',
    () async {
      final bytes = await File(officeOutput!).readAsBytes();
      final source = PptxParser().parse(bytes);
      expect(source.lazecMetadataError, isNull);

      final document = PresentationDocument.fromPresentation(source);
      final activities = document.metadata.activities
          .where((activity) => activity.type == 'dashboard')
          .toList();
      expect(activities, hasLength(1));
      final activity = activities.single;
      final hash = activity.data['sha256'] as String;
      final packageBytes = document.dashboardPackages[hash];
      expect(packageBytes, isNotNull,
          reason:
              'PowerPoint must preserve the OPC relationship to the package');
      final package = DashboardPackage.decode(packageBytes!);
      expect(package.packageId, activity.data['packageId']);
      expect(package.coreModelSchemaVersion, 1);
      expect(package.preview, isNotNull);

      final fallbackImages = document.slides
          .singleWhere((slide) => slide.id == activity.slideId)
          .layers
          .where((layer) =>
              layer.content is ImageElement &&
              (layer.content as ImageElement)
                      .altText
                      ?.startsWith('LazecDashboardPreview:${activity.id}:') ==
                  true)
          .toList();
      expect(fallbackImages, hasLength(1),
          reason: 'the ordinary PPTX preview image must survive Office SaveAs');
      final image = fallbackImages.single.content as ImageElement;
      expect(image.imageBytes, isNotEmpty);
      expect(image.mimeType, 'image/png');
    },
    skip: officeOutput == null
        ? 'Set LAZEC_OFFICE_ROUNDTRIP_PPTX to the file saved by PowerPoint.'
        : false,
  );
}
