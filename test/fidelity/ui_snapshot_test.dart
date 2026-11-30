// Captura telas do editor e do modo apresentador para revisão visual.
// Uso: PPTX_PATH. Saída padrão: build/fidelity; OUT_DIR e FLUTTER_ROOT são opcionais.
@Tags(['fidelity'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/platform/font_registry.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/document_player.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/presentation_editor.dart';
import 'package:lasec_slide_flow/pptx_editor/render/image_cache.dart';

void main() {
  final pptxPath = Platform.environment['PPTX_PATH'];
  final outDir = Platform.environment['OUT_DIR'] ?? 'build/fidelity';
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];

  testWidgets('editor and presenter snapshots', (tester) async {
    if (pptxPath == null) {
      markTestSkipped('Defina PPTX_PATH.');
      return;
    }
    final pres = PptxParser().parse(
      Uint8List.fromList(File(pptxPath).readAsBytesSync()),
    );
    await tester.runAsync(() async {
      await PresentationFonts.ensureLoaded(pres, includeSystemFonts: true);
      final uiFonts = PresentationData(
        slides: const [],
        slideWidthEmu: 1,
        slideHeightEmu: 1,
        theme: OOXMLTheme(
          colorScheme: const {},
          majorFontLatin: 'Segoe UI',
          minorFontLatin: 'Segoe UI Semibold',
        ),
      );
      await PresentationFonts.ensureLoaded(uiFonts, includeSystemFonts: true);
      if (flutterRoot != null) {
        final icons = File(
          '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
        );
        if (icons.existsSync()) {
          final loader = FontLoader('MaterialIcons')
            ..addFont(
                Future.value(ByteData.sublistView(icons.readAsBytesSync())));
          await loader.load();
        }
      }
      for (final s in pres.slides) {
        for (final e in s.elements) {
          if (e is ImageElement && e.imageBytes != null) {
            PptxImageCache.instance.get(e.imageBytes!);
          }
        }
      }
      await PptxImageCache.instance.settle();
    });

    const size = Size(1600, 900);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<void> shot(String name, Widget child) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: 'Segoe UI'),
            home: child,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$outDir/$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
    }

    final document = PresentationDocument.fromPresentation(pres);
    final bus = PresentationCommandBus(document);
    await shot(
      'editor',
      PresentationEditor(
          bus: bus, sourceName: File(pptxPath).uri.pathSegments.last),
    );
    final first = bus.document.slides.first.layers.firstOrNull;
    if (first != null) {
      bus.selectElements([first.id]);
      await shot(
        'editor_selected',
        PresentationEditor(bus: bus, sourceName: 'apresentacao.pptx'),
      );
    }
    await shot(
      'presenter',
      DocumentPlayer(document: document, initialSlide: 1, presenterMode: true),
    );
    await shot('audience', DocumentPlayer(document: document, initialSlide: 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }, timeout: const Timeout(Duration(minutes: 10)));
}
