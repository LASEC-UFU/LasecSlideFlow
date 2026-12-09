import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/file_project_store_io.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/native_codec.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/presentation_package.dart';

/// A deck of [count] slides, each with one text box "Slide n" and an image.
Uint8List _deck(int count) {
  final archive = Archive();
  void add(String name, String text) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  const p = 'http://schemas.openxmlformats.org/presentationml/2006/main';
  const a = 'http://schemas.openxmlformats.org/drawingml/2006/main';
  const r =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  const rel = 'http://schemas.openxmlformats.org/package/2006/relationships';
  add('[Content_Types].xml',
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>');
  add(
      'ppt/presentation.xml',
      '<p:presentation xmlns:p="$p" xmlns:r="$r"><p:sldIdLst>'
          '${[
        for (var i = 0; i < count; i++)
          '<p:sldId id="${256 + i}" r:id="rId${i + 1}"/>'
      ].join()}'
          '</p:sldIdLst></p:presentation>');
  add(
      'ppt/_rels/presentation.xml.rels',
      '<Relationships xmlns="$rel">'
          '${[
        for (var i = 0; i < count; i++)
          '<Relationship Id="rId${i + 1}" Type="$r/slide" Target="slides/slide${i + 1}.xml"/>'
      ].join()}'
          '</Relationships>');
  final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
  archive.addFile(ArchiveFile('ppt/media/image1.png', png.length, png));
  for (var i = 0; i < count; i++) {
    add(
        'ppt/slides/slide${i + 1}.xml',
        '<p:sld xmlns:p="$p" xmlns:a="$a" xmlns:r="$r"><p:cSld><p:spTree>'
            '<p:sp><p:nvSpPr><p:cNvPr id="2" name="T"/></p:nvSpPr><p:spPr><a:xfrm><a:off x="1" y="2"/><a:ext cx="300" cy="400"/></a:xfrm></p:spPr>'
            '<p:txBody><a:p><a:r><a:t>Slide ${i + 1}</a:t></a:r></a:p></p:txBody></p:sp>'
            '<p:pic><p:nvPicPr><p:cNvPr id="3" name="P"/></p:nvPicPr><p:blipFill><a:blip r:embed="rIdImg"/></p:blipFill>'
            '<p:spPr><a:xfrm><a:off x="10" y="10"/><a:ext cx="100" cy="100"/></a:xfrm></p:spPr></p:pic>'
            '</p:spTree></p:cSld></p:sld>');
    add('ppt/slides/_rels/slide${i + 1}.xml.rels',
        '<Relationships xmlns="$rel"><Relationship Id="rIdImg" Type="$r/image" Target="../media/image1.png"/></Relationships>');
  }
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  test('progressive parse gives the same deck as a full parse', () {
    final bytes = _deck(5);
    final full = PptxParser().parse(bytes);
    final parser = PptxParser();
    expect(parser.open(bytes), 5);
    final skeleton = parser.snapshot(complete: false);
    expect(skeleton.slides, hasLength(5));
    expect(skeleton.slides.every((s) => s.elements.isEmpty), isTrue);
    for (final i in [4, 0, 2, 1, 3]) {
      parser.parseSlideAt(i);
    }
    final done = parser.snapshot(complete: true);
    expect(done.slides.map((s) => s.persistentId),
        full.slides.map((s) => s.persistentId));
    expect(nativeContentHash(done), nativeContentHash(full));
  });

  test('streamed content hash equals the previous json+utf8 hash', () {
    final data = PptxParser().parse(_deck(3));
    expect(
      nativeContentHash(data),
      sha256.convert(utf8.encode(jsonEncode(encodeNative(data)))),
    );
  });

  test('opens with every slide blank, current slide first, one undo step',
      () async {
    final blank =
        PresentationDocument.fromPresentation(PptxParser().parse(_deck(1)));
    final bus = PresentationCommandBus(blank);
    final tools = PresentationTools(bus);
    final seen = <int>[];
    var sawSkeleton = false;
    late String lastId;
    final result = await tools.importPptxProgressive(
      _deck(8),
      onSkeleton: (skeleton) async {
        sawSkeleton = true;
        expect(skeleton.slides, hasLength(8));
        expect(bus.isLoading, isTrue);
        lastId = skeleton.slides.last.id;
        // The user taps the last slide while it is still blank.
        bus.selectSlide(lastId);
        expect(
          () => bus.execute(PresentationCommand('slide.add', {})),
          throwsA(isA<CommandFailure>()),
        );
      },
      yieldToUi: () async {
        seen.add(bus.loadingDone);
      },
    );
    expect(result['ok'], isTrue, reason: '${result['message']}');
    expect(sawSkeleton, isTrue);
    expect(seen.first, 1);
    expect(bus.isLoading, isFalse);
    expect(bus.document.slides, hasLength(8));
    expect(bus.currentSlideId, lastId);
    expect(bus.currentSlide!.layers, isNotEmpty);
    expect(bus.history, hasLength(1));
    bus.undo();
    expect(bus.document.slides, hasLength(1));
  });

  test('draft store writes raw bytes and keeps the original pptx', () async {
    final dir = await Directory.systemTemp.createTemp('draft-store');
    addTearDown(() => dir.delete(recursive: true));
    final store = FilePresentationProjectStore('k', directory: dir);
    expect(await store.readDocument(), isNull);
    final pptx = _deck(2);
    final document =
        PresentationDocument.fromPresentation(PptxParser().parse(pptx));
    await store.writeBytes(PresentationPackage().encode(document));
    await store.writeSource(pptx);
    final restored = await store.readDocument();
    expect(restored!.slides.map((s) => s.id), document.slides.map((s) => s.id));
    expect(await store.readSource(), pptx);
    await expectLater(
        store.writeBytes(Uint8List.fromList([1, 2, 3])), throwsA(anything));
  });
}
