import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/document_player.dart';

Future<bool> _hasInstalledLasecSimulCore() async {
  if (!Platform.isWindows) return false;
  final user = Platform.environment['USERPROFILE'];
  if (user == null) return false;
  final root = Directory('$user\\.vscode\\extensions');
  if (!await root.exists()) return false;
  await for (final entity in root.list(followLinks: false)) {
    if (entity is! Directory ||
        !entity.path
            .split(Platform.pathSeparator)
            .last
            .toLowerCase()
            .startsWith('josuemoraisgh.lasecsimul-')) {
      continue;
    }
    try {
      final metadata =
          jsonDecode(await File('${entity.path}\\package.json').readAsString());
      if (metadata is! Map ||
          metadata['publisher'] != 'josuemoraisgh' ||
          metadata['name'] != 'lasecsimul') {
        continue;
      }
      for (final relative in [
        'bundled\\core\\build\\Release\\lasecsimul-core.exe',
        'bundled\\core\\build\\RelWithDebInfo\\lasecsimul-core.exe',
        'bundled\\core\\build\\Debug\\lasecsimul-core.exe',
        'bundled\\core\\build\\lasecsimul-core.exe',
      ]) {
        if (await File('${entity.path}\\$relative').exists()) return true;
      }
    } on FileSystemException {
      continue;
    } on FormatException {
      continue;
    }
  }
  return false;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late bool hasCore;

  setUpAll(() async {
    hasCore = await _hasInstalledLasecSimulCore();
  });

  testWidgets(
      'imports, saves, reopens and runs the exported dashboard from a PPTX',
      (tester) async {
    if (!Platform.isWindows || !hasCore) {
      markTestSkipped(
          'Windows and the installed LasecSimul Core are required.');
    }
    final packageBytes = await File(
            'integration_test/fixtures/lasecsimul-core-dashboard.lazecdashboard')
        .readAsBytes();
    final original = await File('assets/blank_presentation.pptx').readAsBytes();
    final originalParser = PptxParser();
    final originalData = originalParser.parse(original);
    expect(originalData.slides, hasLength(1),
        reason: 'minimal PPTX parser warnings: ${originalParser.warnings}');
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(originalData));
    try {
      final imported = PresentationTools(bus).call('dashboard.import', {
        'slideId': bus.document.slides.single.id,
        'base64': base64Encode(packageBytes),
      });
      expect(imported['ok'], isTrue, reason: '$imported');

      final saved = PptxDocumentWriter()
          .write(original: original, document: bus.document);
      final officeInput = File('build/dashboard-powerpoint-input.pptx');
      await officeInput.parent.create(recursive: true);
      await officeInput.writeAsBytes(saved);
      final reopened =
          PresentationDocument.fromPresentation(PptxParser().parse(saved));
      final activity = reopened.metadata.activities.single;
      final hash = activity.data['sha256'] as String;
      final embedded = reopened.source.lazecResources[hash]!;
      final package = DashboardPackage.decode(embedded);
      expect(package.packageId, activity.data['packageId']);
      expect(package.coreModelSchemaVersion, 1);
      expect(reopened.source.lazecMetadataError, isNull);

      await tester.pumpWidget(MaterialApp(
        home: DocumentPlayer(document: reopened),
      ));
      expect(find.text('Executar'), findsOneWidget);
      for (var attempt = 0; attempt < 60; attempt++) {
        final button = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Executar'),
        );
        if (button.onPressed != null) break;
        await tester.pump(const Duration(milliseconds: 100));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await tester.tap(find.text('Executar'));
      await tester.pump();
      expect(find.textContaining('instância isolada'), findsOneWidget);
      // Dashboard execution is gated by the presenter's explicit approval.
      await tester.tap(find.text('Executar').last);

      for (var attempt = 0;
          attempt < 100 &&
              find
                  .byTooltip('Parar a sessão e fechar o Dashboard')
                  .evaluate()
                  .isEmpty;
          attempt++) {
        await tester.pump(const Duration(milliseconds: 100));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(
          find.byTooltip('Parar a sessão e fechar o Dashboard'), findsOneWidget,
          reason: 'the PPTX activity should open DashboardRuntimeView');
      expect(find.byTooltip('Iniciar ou retomar simula\u00e7\u00e3o'), findsOneWidget);
      expect(find.byTooltip('Pausar simula\u00e7\u00e3o'), findsOneWidget);
      expect(find.byTooltip('Resetar simula\u00e7\u00e3o'), findsOneWidget);
      await tester.tap(find.byTooltip('Iniciar ou retomar simula\u00e7\u00e3o'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byTooltip('Pausar simula\u00e7\u00e3o'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byTooltip('Resetar simula\u00e7\u00e3o'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byTooltip('Dashboard em tela cheia'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byTooltip('Sair da tela cheia'), findsOneWidget);
      await tester.tap(find.byTooltip('Sair da tela cheia'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byTooltip('Dashboard em tela cheia'), findsOneWidget);
      expect(find.textContaining('Não foi possível abrir este dashboard'),
          findsNothing);

      await tester.tap(find.byTooltip('Parar a sessão e fechar o Dashboard'));
      for (var attempt = 0;
          attempt < 30 &&
              find
                  .byTooltip('Parar a sessão e fechar o Dashboard')
                  .evaluate()
                  .isNotEmpty;
          attempt++) {
        await tester.pump(const Duration(milliseconds: 100));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(find.text('Executar'), findsOneWidget,
          reason: 'closing the viewer should return to the presentation');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      bus.dispose();
    }
  });
}
