import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_marker.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:xml/xml.dart';

void main() {
  test(
      'keeps a PPTX package valid while writing text and invisible quiz marker',
      () {
    final original = _pptx();
    const shape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      altText: '{QUIZ}\nquiz_package=aula.slideflow\nquiz_id=q1',
      paragraphs: [
        TextParagraph(
          runs: [TextRun(text: 'Editado', props: RunProperties.empty)],
          props: ParagraphProperties(),
        ),
      ],
      bodyProps: TextBodyProperties(),
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [shape])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final document = PresentationDocument.fromPresentation(source);
    final bytes =
        PptxDocumentWriter().write(original: original, document: document);

    expect(utf8.decode(bytes.take(2).toList()), 'PK');
    final zip = ZipDecoder().decodeBytes(bytes, verify: true);
    final slide =
        zip.files.singleWhere((file) => file.name == 'ppt/slides/slide1.xml');
    final xml = XmlDocument.parse(utf8.decode(slide.content as List<int>));
    final elements = xml.descendants.whereType<XmlElement>();
    expect(
        elements.where((element) => element.name.local == 't').single.innerText,
        'Editado');
    final marker = elements
        .where((element) => element.name.local == 'cNvPr')
        .single
        .getAttribute('descr');
    expect(marker, contains('{QUIZ}'));
    expect(
        PptxQuizMarker.parse(marker!)?.option(['package']), 'aula.slideflow');
    expect(
        elements
            .where((element) => element.name.local == 'off')
            .single
            .getAttribute('x'),
        '0');
    expect(
      utf8.decode(zip.files
          .singleWhere((file) => file.name == '[Content_Types].xml')
          .content as List<int>),
      contains('presentationml.presentation.main+xml'),
    );
    expect(
      zip.files
          .singleWhere((file) => file.name == 'ppt/media/kept.bin')
          .content,
      orderedEquals(const [1, 2, 3]),
    );
  });

  test('writes a new editable DrawingML text shape without flattening it', () {
    final original = _pptx();
    const originalShape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [],
      bodyProps: TextBodyProperties(),
    );
    final created = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 1,
      cyEmu: 1,
      zOrder: 1,
      presetGeometry: 'roundRect',
      fill: SolidFill(Color(0xFF336699)),
      paragraphs: [
        TextParagraph(
          runs: [
            TextRun(
                text: 'Novo texto',
                props: RunProperties(fontSizePt: 24, bold: true))
          ],
          props: ParagraphProperties(),
        ),
      ],
      bodyProps: TextBodyProperties(),
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [originalShape])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final document = PresentationDocument(
      source: source,
      slides: [
        PresentationSlide(
          id: 'slide-0',
          source: source.slides.single,
          layers: [
            PresentationLayer(
                id: 'old',
                content: originalShape,
                x: 0,
                y: 0,
                width: 100,
                height: 100),
            PresentationLayer(
                id: 'new',
                content: created,
                x: 200,
                y: 100,
                width: 300,
                height: 120),
          ],
        ),
      ],
    );
    final zip = ZipDecoder().decodeBytes(
      PptxDocumentWriter().write(original: original, document: document),
      verify: true,
    );
    final xml = XmlDocument.parse(utf8.decode(zip.files
        .singleWhere((f) => f.name == 'ppt/slides/slide1.xml')
        .content as List<int>));
    final shapes = xml.descendants
        .whereType<XmlElement>()
        .where((e) => e.name.local == 'sp')
        .toList();
    expect(shapes, hasLength(2));
    expect(
        shapes.last.descendants
            .whereType<XmlElement>()
            .where((e) => e.name.local == 't')
            .single
            .innerText,
        'Novo texto');
    expect(
        shapes.last.descendants
            .whereType<XmlElement>()
            .where((e) => e.name.local == 'prstGeom')
            .single
            .getAttribute('prst'),
        'roundRect');
  });

  test('writes a new image as media, relationship and native picture', () {
    final original = _pptx();
    const existing = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 1,
      cyEmu: 1,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [],
      bodyProps: TextBodyProperties(),
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [existing])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final document = PresentationDocument(
      source: source,
      slides: [
        PresentationSlide(id: 's', source: source.slides.single, layers: [
          const PresentationLayer(
              id: 'old', content: existing, x: 0, y: 0, width: 1, height: 1),
          PresentationLayer(
            id: 'image',
            x: 10,
            y: 20,
            width: 200,
            height: 100,
            content: ImageElement(
                xEmu: 0,
                yEmu: 0,
                cxEmu: 1,
                cyEmu: 1,
                zOrder: 1,
                imageBytes: Uint8List.fromList(const [137, 80, 78, 71]),
                mimeType: 'image/png'),
          ),
        ])
      ],
    );
    final zip = ZipDecoder().decodeBytes(
        PptxDocumentWriter().write(original: original, document: document),
        verify: true);
    expect(zip.files.any((f) => f.name == 'ppt/media/image1.png'), isTrue);
    final rels = utf8.decode(zip.files
        .singleWhere((f) => f.name == 'ppt/slides/_rels/slide1.xml.rels')
        .content as List<int>);
    expect(rels, contains('../media/image1.png'));
    final slide = utf8.decode(zip.files
        .singleWhere((f) => f.name == 'ppt/slides/slide1.xml')
        .content as List<int>);
    expect(slide, contains('p:pic'));
    final contentTypes = utf8.decode(zip.files
        .singleWhere((f) => f.name == '[Content_Types].xml')
        .content as List<int>);
    expect(contentTypes, contains('Extension="png"'));
    expect(contentTypes, contains('ContentType="image/png"'));
  });

  test('writes edited presenter notes back to the native notes slide', () {
    final original = _pptx();
    const shape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 1,
      cyEmu: 1,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [],
      bodyProps: TextBodyProperties(),
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [shape], notes: 'Original')
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final document = PresentationDocument(
      source: source,
      slides: [
        PresentationSlide(
            id: 's',
            source: source.slides.single,
            layers: const [
              PresentationLayer(
                  id: 'shape', content: shape, x: 0, y: 0, width: 1, height: 1),
            ],
            notes: 'Notas alteradas')
      ],
    );
    final zip = ZipDecoder().decodeBytes(
        PptxDocumentWriter().write(original: original, document: document),
        verify: true);
    final notes = utf8.decode(zip.files
        .singleWhere((f) => f.name == 'ppt/notesSlides/notesSlide1.xml')
        .content as List<int>);
    expect(notes, contains('Notas alteradas'));
  });
}

Uint8List _pptx() {
  const slide = '''<?xml version="1.0" encoding="UTF-8"?>
<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
<p:cSld><p:spTree><p:sp><p:nvSpPr><p:cNvPr id="7" name="Text"/></p:nvSpPr><p:spPr><a:xfrm><a:off x="1" y="2"/><a:ext cx="3" cy="4"/></a:xfrm></p:spPr><p:txBody><a:p><a:r><a:t>Original</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>''';
  final archive = Archive();
  const contentTypes = '''<?xml version="1.0" encoding="UTF-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>
</Types>''';
  final contentTypesBytes = utf8.encode(contentTypes);
  archive.addFile(ArchiveFile(
    '[Content_Types].xml',
    contentTypesBytes.length,
    contentTypesBytes,
  ));
  const presentation = '''<?xml version="1.0" encoding="UTF-8"?>
<p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"/>''';
  final presentationBytes = utf8.encode(presentation);
  archive.addFile(ArchiveFile(
    'ppt/presentation.xml',
    presentationBytes.length,
    presentationBytes,
  ));
  final bytes = utf8.encode(slide);
  archive.addFile(ArchiveFile('ppt/slides/slide1.xml', bytes.length, bytes));
  const rels =
      '''<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide" Target="../notesSlides/notesSlide1.xml"/>
</Relationships>''';
  final relBytes = utf8.encode(rels);
  archive.addFile(ArchiveFile(
      'ppt/slides/_rels/slide1.xml.rels', relBytes.length, relBytes));
  const notes =
      '''<p:notes xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>Original</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:notes>''';
  final notesBytes = utf8.encode(notes);
  archive.addFile(ArchiveFile(
      'ppt/notesSlides/notesSlide1.xml', notesBytes.length, notesBytes));
  const extra = [1, 2, 3];
  archive.addFile(ArchiveFile('ppt/media/kept.bin', extra.length, extra));
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}
