import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Small OOXML package shared by round-trip and runtime integration tests.
Uint8List singleSlidePptxFixture() {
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
      '[Content_Types].xml', contentTypesBytes.length, contentTypesBytes));
  const presentation = '''<?xml version="1.0" encoding="UTF-8"?>
<p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><p:sldIdLst><p:sldId id="256" r:id="rId1"/></p:sldIdLst></p:presentation>''';
  final presentationBytes = utf8.encode(presentation);
  archive.addFile(ArchiveFile(
      'ppt/presentation.xml', presentationBytes.length, presentationBytes));
  const presentationRels =
      '''<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/></Relationships>''';
  final presentationRelsBytes = utf8.encode(presentationRels);
  archive.addFile(ArchiveFile('ppt/_rels/presentation.xml.rels',
      presentationRelsBytes.length, presentationRelsBytes));
  final slideBytes = utf8.encode(slide);
  archive.addFile(
      ArchiveFile('ppt/slides/slide1.xml', slideBytes.length, slideBytes));
  const slideRels =
      '''<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide" Target="../notesSlides/notesSlide1.xml"/>
<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>
</Relationships>''';
  final slideRelsBytes = utf8.encode(slideRels);
  archive.addFile(ArchiveFile('ppt/slides/_rels/slide1.xml.rels',
      slideRelsBytes.length, slideRelsBytes));
  const notes =
      '''<p:notes xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>Original</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:notes>''';
  final notesBytes = utf8.encode(notes);
  archive.addFile(ArchiveFile(
      'ppt/notesSlides/notesSlide1.xml', notesBytes.length, notesBytes));
  const extra = [1, 2, 3];
  archive.addFile(ArchiveFile('ppt/media/kept.bin', extra.length, extra));
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}
