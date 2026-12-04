import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/presentation_editor.dart';

void main() {
  testWidgets(
    'orphan PowerPoint preview explains missing package and offers reimport',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final preview = Uint8List.fromList(
        image.encodePng(image.Image(width: 2, height: 2)),
      );
      final document = PresentationDocument.fromPresentation(PresentationData(
        slides: [
          SlideData(index: 0, elements: [
            ImageElement(
              xEmu: 0,
              yEmu: 0,
              cxEmu: 100,
              cyEmu: 100,
              zOrder: 0,
              imageBytes: preview,
              mimeType: 'image/png',
              altText: 'LazecDashboardPreview:source-id:Copied dashboard',
            ),
          ]),
        ],
        slideWidthEmu: 1280,
        slideHeightEmu: 720,
        theme: OOXMLTheme.defaultTheme,
      ));
      final bus = PresentationCommandBus(document);
      addTearDown(bus.dispose);
      await tester.pumpWidget(MaterialApp(home: PresentationEditor(bus: bus)));

      final dashboardTab = find.text('Dashboard').first;
      await tester.ensureVisible(dashboardTab);
      await tester.pumpAndSettle();
      await tester.tap(dashboardTab);
      await tester.pumpAndSettle();
      expect(find.text('Reimportar pacote'), findsOneWidget);
      final executeButton = find.ancestor(
        of: find.text('Executar no player'),
        matching: find.byType(InkWell),
      );
      expect(tester.widget<InkWell>(executeButton.first).onTap, isNull,
          reason:
              'an orphan preview must never try to start a missing package');

      await tester.tap(find.text('Integridade e preview'));
      await tester.pumpAndSettle();
      expect(
          find.text('Preview copiado sem o pacote Dashboard'), findsOneWidget);
      expect(
          find.textContaining('não transferiu os dados do Dashboard'),
          findsOneWidget);
      expect(find.text('Reimportar pacote'), findsNWidgets(2));
    },
  );
}
