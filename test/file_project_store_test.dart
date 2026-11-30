import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/file_project_store.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/presentation_package.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('keeps a recoverable draft after an interrupted desktop write',
      () async {
    final directory = await Directory.systemTemp.createTemp('slideflow-draft-');
    addTearDown(() => directory.delete(recursive: true));
    final store =
        FilePresentationProjectStore('test-deck', directory: directory);
    final source = PresentationData(
      slides: [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final document = PresentationDocument.fromPresentation(source);
    final first = base64Encode(PresentationPackage().encode(document));
    final second =
        base64Encode(PresentationPackage().encode(document.withSlides([
      ...document.slides,
      document.slides.first.copyWith(id: 'second-slide'),
    ])));

    await store.write(first);
    expect(await store.read(), first);
    await store.write(second);
    expect(await store.read(), second);
    final primary = directory
        .listSync()
        .whereType<File>()
        .singleWhere((file) => file.path.endsWith('.presentation'));
    await primary.writeAsString('corrupted');
    expect(await store.read(), first);

    final temporary = File('${primary.path}.tmp');
    await temporary.writeAsBytes(base64Decode(second), flush: true);
    await temporary
        .setLastModified(DateTime.now().add(const Duration(seconds: 2)));
    expect(await store.read(), second);
  });

  test('reads an existing SharedPreferences draft when no file exists',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('slideflow-legacy-');
    addTearDown(() => directory.delete(recursive: true));
    SharedPreferences.setMockInitialValues({'legacy-deck': 'legacy-value'});
    final store =
        FilePresentationProjectStore('legacy-deck', directory: directory);
    expect(await store.read(), 'legacy-value');
  });
}
