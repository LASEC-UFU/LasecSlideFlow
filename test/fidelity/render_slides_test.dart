// Renderiza slides de um PPTX em PNG para comparação com o PowerPoint.
//
// Uso:
//   $env:PPTX_PATH="C:\caminho\deck.pptx"
//   flutter test test/fidelity/render_slides_test.dart
// Saída padrão: build/fidelity. Variáveis opcionais: OUT_DIR, SLIDES="1,4,7" (1-based).
@Tags(['fidelity'])
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/platform/font_registry.dart';
import 'package:lasec_slide_flow/pptx_editor/render/image_cache.dart';
import 'package:lasec_slide_flow/pptx_editor/widgets/slide_renderer.dart';

void main() {
  final pptxPath = Platform.environment['PPTX_PATH'];
  final outDir = Platform.environment['OUT_DIR'] ?? 'build/fidelity';

  testWidgets('render PPTX slides to PNG', (tester) async {
    if (pptxPath == null) {
      markTestSkipped('Defina PPTX_PATH.');
      return;
    }
    final bytes = File(pptxPath).readAsBytesSync();
    final parser = PptxParser();
    final pres = parser.parse(Uint8List.fromList(bytes));
    File('$outDir/warnings.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync(parser.warnings.join('\n'));

    await tester.runAsync(() async {
      await PresentationFonts.ensureLoaded(pres, includeSystemFonts: true);
      // Pré-decodifica as imagens fora do relógio simulado do teste.
      void warm(SlideElement e) {
        if (e is ImageElement && e.imageBytes != null) {
          PptxImageCache.instance.get(
            e.imageBytes!,
            transparentColor: e.adjustments?.transparentColor,
          );
        }
        if (e is ShapeElement && e.fill is ImageFill) {
          PptxImageCache.instance.get((e.fill as ImageFill).bytes);
        }
      }

      for (final s in pres.slides) {
        s.elements.forEach(warm);
        final bg = s.background?.fill;
        if (bg is ImageFill) PptxImageCache.instance.get(bg.bytes);
      }
      await PptxImageCache.instance.settle();
    });

    final wanted = (Platform.environment['SLIDES'] ?? '')
        .split(',')
        .map((s) => int.tryParse(s.trim()))
        .whereType<int>()
        .toSet();
    final w = pres.canvasWidth;
    final h = pres.canvasHeight;
    tester.view.physicalSize = Size(w, h);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    for (var i = 0; i < pres.slides.length; i++) {
      if (wanted.isNotEmpty && !wanted.contains(i + 1)) continue;
      final key = GlobalKey();
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: Size(w, h)),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: w,
                height: h,
                child: SlideRenderer(
                  slide: pres.slides[i],
                  presentation: pres,
                  interpretCommands: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$outDir/${i + 1}.png').writeAsBytesSync(
          data!.buffer.asUint8List(),
        );
        image.dispose();
      });
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
