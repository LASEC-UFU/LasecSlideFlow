import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart' show Color, TextAlign;
import 'package:path/path.dart' as path_util;
import 'package:xml/xml.dart';

import '../../models/pptx_models.dart';
import '../../render/ooxml_geometry.dart';
import '../domain/presentation_document.dart';
import '../domain/animation_cue.dart';
import '../domain/presentation_metadata_store.dart';
import 'native_codec.dart';
import 'dashboard_package.dart';
import 'pptx_metadata_part.dart';

/// Atualiza partes específicas de um PPTX existente sem achatar os slides.
///
/// Partes não selecionadas para escrita são copiadas do pacote original.
/// Slides editados são serializados como OOXML; objetos nativos não reconhecidos
/// permanecem no XML do slide. O marcador invisível `{QUIZ}` fica no texto
/// alternativo do objeto.
class PptxDocumentWriter {
  static const _emuPerCanvasPx = 1.0;
  static const _blankSlideXml =
      '''<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr></p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>''';

  Uint8List write({
    required Uint8List original,
    required PresentationDocument document,
  }) {
    for (final slide in document.slides) {
      for (final layer in slide.layers) {
        if ((layer.opacity - 1).abs() > 0.000001) {
          throw UnsupportedError(
              'A opacidade geral do objeto ${layer.label} ainda não pode ser gravada em PPTX. '
              'Use a opacidade do preenchimento da forma ou da imagem.');
        }
      }
    }
    final source = ZipDecoder().decodeBytes(original, verify: true);
    final replacements = <String, Uint8List>{};
    final additions = <String, Uint8List>{};
    final importedSlides =
        PresentationDocument.fromPresentation(document.source).slides;
    final (slidePaths, originalSlidePaths) =
        _writeSlideOrder(source, document, replacements);
    for (var slidePosition = 0;
        slidePosition < document.slides.length;
        slidePosition++) {
      final slide = document.slides[slidePosition];
      final path = slidePaths[slidePosition];
      ArchiveFile? originalSlide;
      for (final file in source.files) {
        if (file.isFile && file.name == path) {
          originalSlide = file;
          break;
        }
      }
      final xml = originalSlide == null
          ? XmlDocument.parse(replacements[path] == null
              ? _blankSlideXml
              : utf8.decode(replacements[path]!))
          : XmlDocument.parse(
              utf8.decode(originalSlide.content as List<int>,
                  allowMalformed: true),
            );
      final tree = _descendants(xml, 'spTree').firstOrNull;
      if (tree != null) {
        _applyImportedGroupFrames(tree, slide, document.source);
        _applyImportedGroupRotations(tree, slide, document.source);
      }
      var nextShapeId = _nextShapeId(xml);
      final assignedIds = <String, int>{};
      final seenShapeIds = <int>{};
      final relPath =
          '${path_util.posix.dirname(path)}/_rels/${path_util.posix.basename(path)}.rels';
      final relFile =
          source.files.where((f) => f.isFile && f.name == relPath).firstOrNull;
      final rels = relFile == null
          ? XmlDocument.parse(replacements[relPath] == null
              ? '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>'
              : utf8.decode(replacements[relPath]!))
          : XmlDocument.parse(
              utf8.decode(relFile.content as List<int>, allowMalformed: true));
      var nextRelationId = _nextRelationId(rels);
      for (final layer in slide.layers) {
        final id = layer.content.shapeId;
        final nativeSourceIndex = layer.nativeSourceSlideIndex;
        if (nativeSourceIndex != null && id > 0) {
          if (nativeSourceIndex < 0 ||
              nativeSourceIndex >= originalSlidePaths.length ||
              tree == null) {
            throw const FormatException(
                'Origem nativa do objeto copiado inválida.');
          }
          final assignedId = nextShapeId++;
          final (clone, nextId) = _cloneNativeObject(
            source,
            originalSlidePaths[nativeSourceIndex],
            path,
            id,
            assignedId,
            rels,
            nextRelationId,
          );
          nextRelationId = nextId;
          tree.children.add(clone);
          assignedIds[layer.id] = assignedId;
          _applyGeometry(clone, layer, document.source);
          _applyVisibility(clone, layer);
          final originalContent = document
              .source.slides[nativeSourceIndex].elements
              .where((element) => element.shapeId == id)
              .firstOrNull;
          if (layer.content case ImageElement image) {
            final previous =
                originalContent is ImageElement ? originalContent : null;
            if (!listEquals(image.imageBytes, previous?.imageBytes) ||
                image.mimeType != previous?.mimeType) {
              final bytes = image.imageBytes;
              final blip = _descendants(clone, 'blip').firstOrNull;
              if (bytes == null || bytes.isEmpty || blip == null) {
                throw UnsupportedError(
                    'Não foi possível copiar a mídia editada desta imagem PPTX.');
              }
              final extension = _imageExtension(image.mimeType);
              final mediaPath = _nextMediaPath(source, additions, extension);
              final relationId = 'rId${nextRelationId++}';
              additions[mediaPath] = bytes;
              rels.rootElement.children.add(_relationship(
                  relationId, '../media/${mediaPath.split('/').last}'));
              blip.setAttribute('r:embed', relationId);
              blip.removeAttribute('r:link');
            }
          }
          _applyContent(clone, layer.content, originalContent: originalContent);
          _applyTableContent(clone, layer.content, originalContent);
          nextRelationId = _applyRunHyperlinks(
              clone, layer.content, originalContent, rels, nextRelationId);
          _applyTextLayout(clone, layer.content, originalContent);
          _applyImageCrop(clone, layer.content, originalContent);
          _applyImageAlpha(clone, layer.content, originalContent);
          _applyShapeFill(clone, layer.content, originalContent);
          _applyOutline(clone, layer.content, originalContent);
          _applyOuterShadow(clone, layer.content, originalContent);
          continue;
        }
        if (id <= 0) {
          final inherited = slide.source.index >= 0 &&
              slide.source.elements.any((element) =>
                  element.shapeId == id &&
                  element.zOrder == layer.content.zOrder &&
                  element.runtimeType == layer.content.runtimeType);
          if (inherited) continue;
          // New vector/text objects stay native DrawingML objects. They are
          // never rasterised merely because they were created in SlideFlow.
          if (tree != null && layer.content is ShapeElement) {
            final assignedId = nextShapeId++;
            final newShape = _newShape(
              layer,
              layer.content as ShapeElement,
              assignedId,
              document.source,
            );
            tree.children.add(newShape);
            _applyOuterShadow(newShape, layer.content, null);
            nextRelationId = _applyRunHyperlinks(
                newShape, layer.content, null, rels, nextRelationId);
            assignedIds[layer.id] = assignedId;
          } else if (tree != null && layer.content is ImageElement) {
            final image = layer.content as ImageElement;
            final bytes = image.imageBytes;
            if (bytes != null && bytes.isNotEmpty) {
              final extension = _imageExtension(image.mimeType);
              final mediaPath = _nextMediaPath(source, additions, extension);
              final relationId = 'rId${nextRelationId++}';
              additions[mediaPath] = bytes;
              rels.rootElement.children.add(_relationship(
                  relationId, '../media/${mediaPath.split('/').last}'));
              final assignedId = nextShapeId++;
              final picture = _newPicture(
                  layer, image, assignedId, relationId, document.source);
              _applyImageCrop(picture, image, null);
              _applyImageAlpha(picture, image, null);
              _applyOutline(picture, image, null);
              _applyOuterShadow(picture, image, null);
              tree.children.add(picture);
              assignedIds[layer.id] = assignedId;
            }
          } else if (tree != null && layer.content is TableElement) {
            final assignedId = nextShapeId++;
            tree.children.add(_newTable(layer, layer.content as TableElement,
                assignedId, document.source));
            assignedIds[layer.id] = assignedId;
          }
          continue;
        }
        XmlElement? node = _shape(xml, id);
        if (node == null) continue;
        final duplicateNativeNode = !seenShapeIds.add(id);
        if (duplicateNativeNode) {
          final clone =
              XmlDocument.parse(node.toXmlString(pretty: false)).rootElement;
          clone.remove();
          final newId = nextShapeId++;
          _descendants(clone, 'cNvPr').first.setAttribute('id', '$newId');
          tree?.children.add(clone);
          node = clone;
          assignedIds[layer.id] = newId;
        } else {
          assignedIds[layer.id] = id;
        }
        final originalContent = slide.source.elements
            .where((element) =>
                element.shapeId == id && element.zOrder == layer.content.zOrder)
            .firstOrNull;
        _applyGeometry(node, layer, document.source,
            original: duplicateNativeNode ? null : originalContent);
        _applyVisibility(node, layer);
        if (layer.content case ImageElement image) {
          final previous = originalContent is ImageElement
              ? originalContent
              : slide.source.elements
                  .whereType<ImageElement>()
                  .where((element) => element.shapeId == id)
                  .firstOrNull;
          if (!listEquals(image.imageBytes, previous?.imageBytes) ||
              image.mimeType != previous?.mimeType) {
            final bytes = image.imageBytes;
            final blip = _descendants(node, 'blip').firstOrNull;
            if (bytes == null || bytes.isEmpty || blip == null) {
              throw UnsupportedError(
                  'Não foi possível substituir a mídia desta imagem PPTX.');
            }
            final extension = _imageExtension(image.mimeType);
            final mediaPath = _nextMediaPath(source, additions, extension);
            final relationId = 'rId${nextRelationId++}';
            additions[mediaPath] = bytes;
            rels.rootElement.children.add(_relationship(
                relationId, '../media/${mediaPath.split('/').last}'));
            blip.setAttribute('r:embed', relationId);
            blip.removeAttribute('r:link');
          }
        }
        _applyContent(node, layer.content, originalContent: originalContent);
        _applyTableContent(node, layer.content, originalContent);
        nextRelationId = _applyRunHyperlinks(
            node, layer.content, originalContent, rels, nextRelationId);
        _applyTextLayout(node, layer.content, originalContent);
        _applyImageCrop(node, layer.content, originalContent);
        _applyImageAlpha(node, layer.content, originalContent);
        _applyShapeFill(node, layer.content, originalContent);
        _applyOutline(node, layer.content, originalContent);
        _applyOuterShadow(node, layer.content, originalContent);
      }
      // Group containers have a cNvPr ID and can be animation targets even
      // though the shape writer does not edit their nested geometry yet.
      for (final layer in slide.layers) {
        final id = layer.content.shapeId;
        if (id > 0 &&
            !assignedIds.containsKey(layer.id) &&
            _descendants(xml, 'cNvPr')
                .any((node) => node.getAttribute('id') == '$id')) {
          assignedIds[layer.id] = id;
        }
      }
      final retainedIds = slide.layers
          .where((layer) => layer.nativeSourceSlideIndex == null)
          .map((layer) => layer.content.shapeId)
          .toSet();
      for (final originalElement in slide.source.elements) {
        final id = originalElement.shapeId;
        if (id > 0 && !retainedIds.contains(id)) {
          _shape(xml, id)?.remove();
        }
      }
      _applyConnectorAttachments(xml, slide, assignedIds);
      if (tree != null) {
        _applyLayerOrder(tree, slide.layers, assignedIds);
        nextShapeId = _applyGroupStructure(
            tree, slide, assignedIds, document.source, nextShapeId);
      }
      final originalIndex = slide.source.index;
      _applyTransition(
        xml,
        slide.source,
        originalIndex >= 0 && originalIndex < document.source.slides.length
            ? document.source.slides[originalIndex]
            : null,
      );
      _applyBackground(
        xml,
        slide.source,
        originalIndex >= 0 && originalIndex < document.source.slides.length
            ? document.source.slides[originalIndex]
            : null,
      );
      _applyHidden(
        xml,
        slide.source,
        originalIndex >= 0 && originalIndex < document.source.slides.length
            ? document.source.slides[originalIndex]
            : null,
      );
      _appendNativeAnimations(
        xml,
        slide,
        assignedIds,
        originalIndex >= 0 && originalIndex < importedSlides.length
            ? importedSlides[originalIndex].animations
            : const <AnimationCue>[],
      );
      replacements[path] = Uint8List.fromList(
        utf8.encode(xml.toXmlString(pretty: false)),
      );
      replacements[relPath] =
          Uint8List.fromList(utf8.encode(rels.toXmlString(pretty: false)));
      final notesPath = _notesPath(rels, relPath);
      if (notesPath != null) {
        final notesFile = source.files
            .where((file) => file.isFile && file.name == notesPath)
            .firstOrNull;
        final notesBytes =
            notesFile?.content as List<int>? ?? replacements[notesPath];
        if (notesBytes != null) {
          final notes = XmlDocument.parse(
            utf8.decode(notesBytes, allowMalformed: true),
          );
          _writeNotes(notes, slide.notes);
          replacements[notesPath] = Uint8List.fromList(
            utf8.encode(notes.toXmlString(pretty: false)),
          );
        }
      }
    }

    final newSlidePaths = slidePaths.where((path) =>
        !source.files.any((file) => file.isFile && file.name == path));
    final newNotesPaths = replacements.keys.where((part) =>
        part.startsWith('ppt/notesSlides/') &&
        part.endsWith('.xml') &&
        !source.files.any((file) => file.isFile && file.name == part));
    if (additions.isNotEmpty ||
        newSlidePaths.isNotEmpty ||
        newNotesPaths.isNotEmpty) {
      final contentTypes = source.files
          .where((file) => file.isFile && file.name == '[Content_Types].xml')
          .firstOrNull;
      if (contentTypes != null) {
        final xml = XmlDocument.parse(
          utf8.decode(contentTypes.content as List<int>, allowMalformed: true),
        );
        for (final path in additions.keys) {
          _ensureImageContentType(xml, path);
        }
        for (final slidePath in newSlidePaths) {
          final fragment = XmlDocument.parse(
            '<Override xmlns="http://schemas.openxmlformats.org/package/2006/content-types" PartName="/$slidePath" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>',
          );
          final override = fragment.rootElement;
          override.remove();
          xml.rootElement.children.add(override);
        }
        for (final notesPath in newNotesPaths) {
          final fragment = XmlDocument.parse(
            '<Override xmlns="http://schemas.openxmlformats.org/package/2006/content-types" PartName="/$notesPath" ContentType="application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml"/>',
          );
          final override = fragment.rootElement;
          override.remove();
          xml.rootElement.children.add(override);
        }
        replacements['[Content_Types].xml'] = Uint8List.fromList(
          utf8.encode(xml.toXmlString(pretty: false)),
        );
      }
    }

    final removedLazecParts =
        _writeLazecMetadata(source, document, replacements);

    final output = Archive();
    for (final file in source.files.where(
        (file) => file.isFile && !removedLazecParts.contains(file.name))) {
      final bytes = replacements[file.name] ??
          Uint8List.fromList(file.content as List<int>);
      output.addFile(ArchiveFile(file.name, bytes.length, bytes));
    }
    for (final entry in replacements.entries) {
      if (source.files.any((file) => file.isFile && file.name == entry.key)) {
        continue;
      }
      output.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }
    for (final entry in additions.entries) {
      output.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }
    return Uint8List.fromList(ZipEncoder().encodeBytes(output));
  }

  Set<String> _writeLazecMetadata(
    Archive source,
    PresentationDocument document,
    Map<String, Uint8List> replacements,
  ) {
    if (document.source.lazecMetadataError != null) {
      throw const FormatException(
          'Metadata Lazec invÃ¡lida no PPTX; resolva o aviso antes de sobrescrever.');
    }
    final packages = <String, Uint8List>{};
    for (final activity in document.metadata.activities
        .where((item) => item.type == 'dashboard')) {
      final hash = activity.data['sha256'];
      final packageId = activity.data['packageId'];
      final bytes = hash is String ? document.dashboardPackages[hash] : null;
      if (hash is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
          bytes == null ||
          sha256.convert(bytes).toString() != hash ||
          packageId is! String) {
        throw const FormatException(
            'Atividade dashboard sem pacote válido vinculado.');
      }
      final decoded = DashboardPackage.decode(bytes);
      if (decoded.packageId != packageId) {
        throw const FormatException(
            'packageId da atividade diverge do pacote dashboard.');
      }
      packages[hash] = bytes;
    }
    const presentationPath = 'ppt/presentation.xml';
    const relsPath = 'ppt/_rels/presentation.xml.rels';
    final presentationFile = source.files
        .where((file) => file.isFile && file.name == presentationPath)
        .firstOrNull;
    final presentationBytes = replacements[presentationPath] ??
        (presentationFile?.content as List<int>?);
    final relationshipsFile = source.files
        .where((file) => file.isFile && file.name == relsPath)
        .firstOrNull;
    final relationshipsBytes =
        replacements[relsPath] ?? (relationshipsFile?.content as List<int>?);
    if (presentationBytes == null || relationshipsBytes == null) {
      throw const FormatException(
          'PPTX presentation relationships are missing.');
    }
    final presentation = XmlDocument.parse(utf8.decode(presentationBytes));
    final sldIdList = _descendants(presentation, 'sldIdLst').firstOrNull;
    final nativeIds = sldIdList?.children
            .whereType<XmlElement>()
            .where((element) => element.name.local == 'sldId')
            .toList() ??
        const <XmlElement>[];
    if (nativeIds.length != document.slides.length) {
      throw const FormatException('PPTX slide identity list is inconsistent.');
    }
    final slideIds = <int, String>{};
    for (var i = 0; i < nativeIds.length; i++) {
      final nativeId = int.tryParse(nativeIds[i].getAttribute('id') ?? '');
      if (nativeId == null || nativeId < 256) {
        throw const FormatException('Invalid native PPTX slide identity.');
      }
      slideIds[nativeId] = document.slides[i].id;
    }
    final metadata = document.metadata.validateForSlides(
      document.slides.map((slide) => slide.id),
      registry: createInteractiveActivityRegistry(),
    );
    final metadataPart = PptxMetadataPart(store: metadata, slideIds: slideIds);
    final relationships = XmlDocument.parse(utf8.decode(relationshipsBytes));
    final removedParts = <String>{};

    String resolvePresentationTarget(String target) => target.startsWith('/')
        ? target.substring(1)
        : path_util.posix.normalize(path_util.posix.join('ppt', target));

    void removePart(String partPath) {
      removedParts.add(partPath);
      final relsPath = _metadataRelationshipsPath(partPath);
      final relsFile = source.files
          .where((file) => file.isFile && file.name == relsPath)
          .firstOrNull;
      if (relsFile == null) return;
      final rels = XmlDocument.parse(utf8.decode(relsFile.content as List<int>));
      for (final childRelation in _descendants(rels, 'Relationship')) {
        final target = childRelation.getAttribute('Target');
        if (target == null) continue;
        final childPath = target.startsWith('/')
            ? target.substring(1)
            : path_util.posix.normalize(
                path_util.posix.join(path_util.posix.dirname(partPath), target));
        if (childRelation.getAttribute('Type') ==
            PptxMetadataPart.customXmlPropsRelationshipType) {
          removedParts.add(childPath);
        } else if (childRelation.getAttribute('Type') ==
            PptxMetadataPart.dashboardRelationshipType) {
          removedParts.add(childPath);
        }
      }
      removedParts.add(relsPath);
    }

    // Remove only older Lazec metadata and our own recognized custom XML parts.
    // Other custom XML payloads remain untouched.
    for (final relation in _descendants(relationships, 'Relationship').toList()) {
      final type = relation.getAttribute('Type');
      final target = relation.getAttribute('Target');
      if (target == null || type == null) continue;
      final targetPath = resolvePresentationTarget(target);
      if (type == PptxMetadataPart.relationshipType) {
        final oldMetadataRels = source.files
            .where((file) =>
                file.isFile &&
                file.name == _metadataRelationshipsPath(targetPath))
            .firstOrNull;
        if (oldMetadataRels != null) {
          final oldRels = XmlDocument.parse(
              utf8.decode(oldMetadataRels.content as List<int>));
          for (final childRelation
              in _descendants(oldRels, 'Relationship').toList()) {
            if (childRelation.getAttribute('Type') ==
                PptxMetadataPart.dashboardRelationshipType) {
              final childTarget = childRelation.getAttribute('Target');
              if (childTarget != null) {
                removedParts.add(childTarget.startsWith('/')
                    ? childTarget.substring(1)
                    : path_util.posix.normalize(path_util.posix.join(
                        path_util.posix.dirname(targetPath), childTarget)));
              }
            }
          }
        }
        removePart(targetPath);
        relation.remove();
      } else if (type == PptxMetadataPart.customXmlRelationshipType) {
        final partFile = source.files
            .where((file) => file.isFile && file.name == targetPath)
            .firstOrNull;
        if (partFile == null) continue;
        try {
          final root = XmlDocument.parse(
                  utf8.decode(partFile.content as List<int>))
              .rootElement;
          if ((root.name.namespaceUri == PptxMetadataPart.metadataNamespace &&
                  root.name.local ==
                      PptxMetadataPart.customXmlMetadataRoot) ||
              (root.name.namespaceUri ==
                      PptxMetadataPart.dashboardNamespace &&
                  root.name.local ==
                      PptxMetadataPart.customXmlDashboardRoot)) {
            removePart(targetPath);
            relation.remove();
          }
        } catch (_) {
          // Leave malformed or unrelated custom XML to its original owner.
        }
      }
    }

    var partIndex = 1;
    final numberedParts = <String>{
      for (final file in source.files)
        if (file.isFile) file.name,
      ...replacements.keys,
    };
    while (numberedParts.contains('customXml/item$partIndex.xml') ||
        numberedParts.contains('customXml/itemProps$partIndex.xml')) {
      partIndex++;
    }
    final metadataPath = 'customXml/item$partIndex.xml';
    final metadataPropsPath = 'customXml/itemProps$partIndex.xml';
    _appendCustomXmlRelationship(relationships, metadataPath);
    replacements[metadataPath] = metadataPart.encodeCustomXml();
    replacements[_metadataRelationshipsPath(metadataPath)] =
        _customXmlPropertiesRelationships(metadataPropsPath);
    replacements[metadataPropsPath] =
        _customXmlProperties(PptxMetadataPart.metadataNamespace);
    final customXmlPropsPaths = <String>{metadataPropsPath};

    for (final entry in packages.entries) {
      partIndex++;
      while (numberedParts.contains('customXml/item$partIndex.xml') ||
          numberedParts.contains('customXml/itemProps$partIndex.xml')) {
        partIndex++;
      }
      final packageId = DashboardPackage.decode(entry.value).packageId;
      final packagePath = 'customXml/item$partIndex.xml';
      final propsPath = 'customXml/itemProps$partIndex.xml';
      _appendCustomXmlRelationship(relationships, packagePath);
      replacements[packagePath] = PptxMetadataPart.encodeDashboardCustomXml(
        packageId: packageId,
        sha256: entry.key,
        packageBytes: entry.value,
      );
      replacements[_metadataRelationshipsPath(packagePath)] =
          _customXmlPropertiesRelationships(propsPath);
      replacements[propsPath] =
          _customXmlProperties(PptxMetadataPart.dashboardNamespace);
      customXmlPropsPaths.add(propsPath);
    }
    replacements[relsPath] = Uint8List.fromList(
        utf8.encode(relationships.toXmlString(pretty: false)));

    final contentTypesFile = source.files
        .where((file) => file.isFile && file.name == '[Content_Types].xml')
        .firstOrNull;
    if (contentTypesFile == null) {
      throw const FormatException('PPTX content types part is missing.');
    }
    final contentTypes = XmlDocument.parse(utf8.decode(
      replacements['[Content_Types].xml'] ??
          contentTypesFile.content as List<int>,
    ));
    for (final stalePart in removedParts) {
      for (final staleOverride in _descendants(contentTypes, 'Override')
          .where((element) => element.getAttribute('PartName') == '/$stalePart')
          .toList()) {
        staleOverride.remove();
      }
    }
    final xmlDefault = _descendants(contentTypes, 'Default')
        .where((element) => element.getAttribute('Extension') == 'xml')
        .firstOrNull;
    if (xmlDefault == null) {
      final fragment = XmlDocument.parse(
        '<Default xmlns="http://schemas.openxmlformats.org/package/2006/content-types" Extension="xml" ContentType="application/xml"/>',
      );
      final element = fragment.rootElement;
      element.remove();
      contentTypes.rootElement.children.add(element);
    } else {
      xmlDefault.setAttribute('ContentType', 'application/xml');
    }
    for (final path in customXmlPropsPaths) {
      final partName = '/$path';
      final override = _descendants(contentTypes, 'Override')
          .where((element) => element.getAttribute('PartName') == partName)
          .firstOrNull;
      if (override == null) {
        final fragment = XmlDocument.parse(
          '<Override xmlns="http://schemas.openxmlformats.org/package/2006/content-types" '
          'PartName="$partName" ContentType="${PptxMetadataPart.itemPropsContentType}"/>',
        );
        final element = fragment.rootElement;
        element.remove();
        contentTypes.rootElement.children.add(element);
      } else {
        override.setAttribute(
            'ContentType', PptxMetadataPart.itemPropsContentType);
      }
    }
    replacements['[Content_Types].xml'] = Uint8List.fromList(
        utf8.encode(contentTypes.toXmlString(pretty: false)));
    return removedParts;
  }

  String _metadataRelationshipsPath(String metadataPath) =>
      '${path_util.posix.dirname(metadataPath)}/_rels/${path_util.posix.basename(metadataPath)}.rels';

  void _appendCustomXmlRelationship(XmlDocument relationships, String partPath) {
    final target = path_util.posix.relative(partPath, from: 'ppt');
    final fragment = XmlDocument.parse(
      '<Relationship xmlns="http://schemas.openxmlformats.org/package/2006/relationships" '
      'Id="rId${_nextRelationId(relationships)}" '
      'Type="${PptxMetadataPart.customXmlRelationshipType}" Target="$target"/>',
    );
    final element = fragment.rootElement;
    element.remove();
    relationships.rootElement.children.add(element);
  }

  Uint8List _customXmlPropertiesRelationships(String propsPath) =>
      Uint8List.fromList(utf8.encode(
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="${PptxMetadataPart.customXmlPropsRelationshipType}" '
        'Target="${path_util.posix.basename(propsPath)}"/></Relationships>',
      ));

  Uint8List _customXmlProperties(String schemaUri) {
    final random = math.Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    final guid = '{${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}}';
    return Uint8List.fromList(utf8.encode(
      '<ds:datastoreItem ds:itemID="$guid" xmlns:ds="http://schemas.openxmlformats.org/officeDocument/2006/customXml">'
      '<ds:schemaRefs><ds:schemaRef ds:uri="$schemaUri"/></ds:schemaRefs></ds:datastoreItem>',
    ));
  }

  (List<String>, List<String>) _writeSlideOrder(Archive source,
      PresentationDocument document, Map<String, Uint8List> replacements) {
    const path = 'ppt/presentation.xml';
    final file =
        source.files.where((f) => f.isFile && f.name == path).firstOrNull;
    if (file == null) throw const FormatException('Manifesto PPTX ausente.');
    final xml = XmlDocument.parse(utf8.decode(file.content as List<int>));
    final list = _descendants(xml, 'sldIdLst').firstOrNull;
    final original = list?.children
            .whereType<XmlElement>()
            .where((node) => node.name.local == 'sldId')
            .toList() ??
        const <XmlElement>[];
    if (list == null || original.isEmpty) {
      throw const FormatException('Lista nativa de slides ausente no PPTX.');
    }
    const relsPath = 'ppt/_rels/presentation.xml.rels';
    final relsFile =
        source.files.where((f) => f.isFile && f.name == relsPath).firstOrNull;
    if (relsFile == null) {
      throw const FormatException('Relacionamentos dos slides ausentes.');
    }
    final rels = XmlDocument.parse(utf8.decode(relsFile.content as List<int>));
    final targets = {
      for (final relation in _descendants(rels, 'Relationship'))
        if ((relation.getAttribute('Type') ?? '').endsWith('/slide'))
          relation.getAttribute('Id'): relation.getAttribute('Target'),
    };
    final slidePaths = <String>[];
    for (final node in original) {
      final relationId = node.attributes
          .where((attribute) =>
              attribute.name.local == 'id' &&
              attribute.name.namespaceUri ==
                  'http://schemas.openxmlformats.org/officeDocument/2006/relationships')
          .firstOrNull
          ?.value;
      final target = targets[relationId];
      if (target == null || target.isEmpty) {
        throw const FormatException('Destino de slide ausente no PPTX.');
      }
      slidePaths.add(target.startsWith('/')
          ? path_util.posix.normalize(target.substring(1))
          : path_util.posix.normalize(path_util.posix.join('ppt', target)));
    }
    final indices = document.slides.map((slide) => slide.source.index).toList();
    final existingIndices = indices.where((index) => index >= 0).toList();
    if (existingIndices.any((index) => index >= original.length)) {
      throw const FormatException('Índice de slide original inválido.');
    }
    var nextSlideNumber = 1;
    var nextSlideId = original
            .map((node) => int.tryParse(node.getAttribute('id') ?? '') ?? 255)
            .reduce(math.max) +
        1;
    var nextRelationId = _nextRelationId(rels);
    final orderedPaths = <String>[];
    final usedOriginalIndices = <int>{};
    final firstPath = slidePaths.first;
    final firstRelsPath =
        '${path_util.posix.dirname(firstPath)}/_rels/${path_util.posix.basename(firstPath)}.rels';
    final firstRelsFile = source.files
        .where((file) => file.isFile && file.name == firstRelsPath)
        .firstOrNull;
    final layout = firstRelsFile == null
        ? null
        : _descendants(
            XmlDocument.parse(utf8.decode(firstRelsFile.content as List<int>)),
            'Relationship',
          )
            .where((relation) =>
                (relation.getAttribute('Type') ?? '').endsWith('/slideLayout'))
            .firstOrNull;
    for (final node in original) {
      node.remove();
    }
    for (final index in indices) {
      if (index >= 0 && usedOriginalIndices.add(index)) {
        list.children.add(original[index]);
        orderedPaths.add(slidePaths[index]);
        continue;
      }
      if (index < -1) throw const FormatException('Índice de slide inválido.');
      if (index == -1 && layout == null) {
        throw const FormatException(
            'Layout de slide ausente para novo slide PPTX.');
      }
      while (source.files.any(
              (file) => file.name == 'ppt/slides/slide$nextSlideNumber.xml') ||
          orderedPaths.contains('ppt/slides/slide$nextSlideNumber.xml')) {
        nextSlideNumber++;
      }
      final newPath = 'ppt/slides/slide$nextSlideNumber.xml';
      final newRelationId = 'rId${nextRelationId++}';
      orderedPaths.add(newPath);
      final slideId = XmlDocument.parse(
        '<p:sldId xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" id="${nextSlideId++}" r:id="$newRelationId"/>',
      ).rootElement;
      slideId.remove();
      list.children.add(slideId);
      final relation = XmlDocument.parse(
        '<Relationship xmlns="http://schemas.openxmlformats.org/package/2006/relationships" Id="$newRelationId" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide$nextSlideNumber.xml"/>',
      ).rootElement;
      relation.remove();
      rels.rootElement.children.add(relation);
      if (index >= 0) {
        _cloneSlide(source, slidePaths[index], newPath, replacements);
      } else {
        final layoutRels = XmlDocument.parse(
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="${layout!.getAttribute('Id')}" Type="${layout.getAttribute('Type')}" Target="${layout.getAttribute('Target')}"/></Relationships>',
        );
        replacements['ppt/slides/_rels/slide$nextSlideNumber.xml.rels'] =
            Uint8List.fromList(
                utf8.encode(layoutRels.toXmlString(pretty: false)));
      }
    }
    replacements[path] =
        Uint8List.fromList(utf8.encode(xml.toXmlString(pretty: false)));
    replacements[relsPath] =
        Uint8List.fromList(utf8.encode(rels.toXmlString(pretty: false)));
    return (orderedPaths, slidePaths);
  }

  void _cloneSlide(Archive source, String originalPath, String newPath,
      Map<String, Uint8List> replacements) {
    final slideFile = source.files
        .where((file) => file.isFile && file.name == originalPath)
        .firstOrNull;
    if (slideFile == null) {
      throw FormatException('Parte original ausente: $originalPath');
    }
    replacements[newPath] = Uint8List.fromList(slideFile.content as List<int>);
    final originalRelsPath =
        '${path_util.posix.dirname(originalPath)}/_rels/${path_util.posix.basename(originalPath)}.rels';
    final newRelsPath =
        '${path_util.posix.dirname(newPath)}/_rels/${path_util.posix.basename(newPath)}.rels';
    final relFile = source.files
        .where((file) => file.isFile && file.name == originalRelsPath)
        .firstOrNull;
    if (relFile == null) return;
    final rels = XmlDocument.parse(utf8.decode(relFile.content as List<int>));
    final originalNotesPath = _notesPath(rels, originalRelsPath);
    if (originalNotesPath != null) {
      final originalNotes = source.files
          .where((file) => file.isFile && file.name == originalNotesPath)
          .firstOrNull;
      if (originalNotes == null) {
        throw FormatException('Notas originais ausentes: $originalNotesPath');
      }
      var number = 1;
      while (source.files.any(
              (file) => file.name == 'ppt/notesSlides/notesSlide$number.xml') ||
          replacements.containsKey('ppt/notesSlides/notesSlide$number.xml')) {
        number++;
      }
      final newNotesPath = 'ppt/notesSlides/notesSlide$number.xml';
      replacements[newNotesPath] =
          Uint8List.fromList(originalNotes.content as List<int>);
      final notesRelation = _descendants(rels, 'Relationship')
          .where((relation) =>
              (relation.getAttribute('Type') ?? '').endsWith('/notesSlide'))
          .first;
      notesRelation.setAttribute(
          'Target', '../notesSlides/notesSlide$number.xml');
      final originalNotesRelsPath =
          '${path_util.posix.dirname(originalNotesPath)}/_rels/${path_util.posix.basename(originalNotesPath)}.rels';
      final newNotesRelsPath =
          'ppt/notesSlides/_rels/notesSlide$number.xml.rels';
      final notesRelsFile = source.files
          .where((file) => file.isFile && file.name == originalNotesRelsPath)
          .firstOrNull;
      final notesRels = notesRelsFile == null
          ? XmlDocument.parse(
              '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="../slides/${path_util.posix.basename(newPath)}"/></Relationships>')
          : XmlDocument.parse(utf8.decode(notesRelsFile.content as List<int>));
      for (final relation in _descendants(notesRels, 'Relationship')) {
        if ((relation.getAttribute('Type') ?? '').endsWith('/slide')) {
          relation.setAttribute(
              'Target', '../slides/${path_util.posix.basename(newPath)}');
        }
      }
      replacements[newNotesRelsPath] =
          Uint8List.fromList(utf8.encode(notesRels.toXmlString(pretty: false)));
    }
    replacements[newRelsPath] =
        Uint8List.fromList(utf8.encode(rels.toXmlString(pretty: false)));
  }

  int _nextRelationId(XmlDocument rels) {
    var maximum = 0;
    for (final relation in _descendants(rels, 'Relationship')) {
      final id = relation.getAttribute('Id') ?? '';
      maximum = math.max(
          maximum, int.tryParse(id.replaceFirst(RegExp(r'^rId'), '')) ?? 0);
    }
    return maximum + 1;
  }

  String? _notesPath(XmlDocument rels, String relPath) {
    final relation = _descendants(rels, 'Relationship').firstWhere(
      (node) => (node.getAttribute('Type') ?? '').endsWith('/notesSlide'),
      orElse: () => XmlElement(XmlName('missing')),
    );
    final target = relation.getAttribute('Target');
    if (target == null || target.isEmpty) return null;
    final folder = relPath.substring(0, relPath.lastIndexOf('/_rels/'));
    final segments = <String>[...folder.split('/')];
    for (final segment in target.split('/')) {
      if (segment == '..') {
        if (segments.isNotEmpty) segments.removeLast();
      } else if (segment.isNotEmpty && segment != '.') {
        segments.add(segment);
      }
    }
    return segments.join('/');
  }

  void _writeNotes(XmlDocument xml, String text) {
    final nodes = _descendants(xml, 't');
    if (nodes.isEmpty) return;
    nodes.first.innerText = text;
    for (final node in nodes.skip(1)) {
      node.innerText = '';
    }
  }

  String _nextMediaPath(
      Archive source, Map<String, Uint8List> additions, String extension) {
    var n = 1;
    while (source.files.any((f) => f.name == 'ppt/media/image$n.$extension') ||
        additions.containsKey('ppt/media/image$n.$extension')) {
      n++;
    }
    return 'ppt/media/image$n.$extension';
  }

  String _imageExtension(String? mimeType) => switch (mimeType?.toLowerCase()) {
        'image/jpeg' || 'image/jpg' => 'jpeg',
        'image/gif' => 'gif',
        'image/bmp' => 'bmp',
        'image/tiff' => 'tiff',
        'image/webp' => 'webp',
        _ => 'png',
      };

  void _ensureImageContentType(XmlDocument xml, String path) {
    final extension = path.split('.').last.toLowerCase();
    if (_descendants(xml, 'Default').any(
      (node) => node.getAttribute('Extension')?.toLowerCase() == extension,
    )) {
      return;
    }
    const types = {
      'png': 'image/png',
      'jpeg': 'image/jpeg',
      'gif': 'image/gif',
      'bmp': 'image/bmp',
      'tiff': 'image/tiff',
      'webp': 'image/webp',
    };
    final type = types[extension];
    if (type == null) return;
    final fragment = XmlDocument.parse(
      '<Default xmlns="http://schemas.openxmlformats.org/package/2006/content-types" Extension="$extension" ContentType="$type"/>',
    );
    final element = fragment.rootElement;
    element.remove();
    xml.rootElement.children.add(element);
  }

  XmlElement _relationship(String id, String target) {
    final doc = XmlDocument.parse(
        '<Relationship xmlns="http://schemas.openxmlformats.org/package/2006/relationships" Id="$id" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="$target"/>');
    final element = doc.rootElement;
    element.remove();
    return element;
  }

  (XmlElement, int) _cloneNativeObject(
    Archive source,
    String sourceSlidePath,
    String targetSlidePath,
    int sourceShapeId,
    int targetShapeId,
    XmlDocument targetRels,
    int nextRelationId,
  ) {
    final slideFile = source.files
        .where((file) => file.isFile && file.name == sourceSlidePath)
        .firstOrNull;
    if (slideFile == null) {
      throw FormatException('Slide de origem ausente: $sourceSlidePath');
    }
    final sourceXml = XmlDocument.parse(
        utf8.decode(slideFile.content as List<int>, allowMalformed: true));
    final node = _shape(sourceXml, sourceShapeId);
    if (node == null) {
      throw FormatException('Objeto nativo ausente: $sourceShapeId');
    }
    final clone =
        XmlDocument.parse(node.toXmlString(pretty: false)).rootElement;
    clone.remove();
    _descendants(clone, 'cNvPr').first.setAttribute('id', '$targetShapeId');

    final sourceRelsPath =
        '${path_util.posix.dirname(sourceSlidePath)}/_rels/${path_util.posix.basename(sourceSlidePath)}.rels';
    final sourceRelsFile = source.files
        .where((file) => file.isFile && file.name == sourceRelsPath)
        .firstOrNull;
    final sourceRels = sourceRelsFile == null
        ? null
        : XmlDocument.parse(utf8.decode(sourceRelsFile.content as List<int>));
    final copiedIds = <String, String>{};
    for (final element in <XmlElement>[
      clone,
      ...clone.descendants.whereType<XmlElement>(),
    ]) {
      for (final attribute in element.attributes.toList()) {
        if (attribute.name.namespaceUri !=
                'http://schemas.openxmlformats.org/officeDocument/2006/relationships' &&
            attribute.name.prefix != 'r') {
          continue;
        }
        final oldId = attribute.value;
        var newId = copiedIds[oldId];
        if (newId == null) {
          final relation = sourceRels == null
              ? null
              : _descendants(sourceRels, 'Relationship')
                  .where((entry) => entry.getAttribute('Id') == oldId)
                  .firstOrNull;
          if (relation == null) {
            throw FormatException('Relação nativa ausente: $oldId');
          }
          newId = 'rId${nextRelationId++}';
          final copied = XmlDocument.parse(relation.toXmlString(pretty: false))
              .rootElement;
          copied.remove();
          copied.setAttribute('Id', newId);
          final target = relation.getAttribute('Target');
          if (target == null) {
            throw FormatException('Destino de relação ausente: $oldId');
          }
          if (relation.getAttribute('TargetMode') != 'External') {
            final hash = target.indexOf('#');
            final part = hash < 0 ? target : target.substring(0, hash);
            final suffix = hash < 0 ? '' : target.substring(hash);
            final absolute = part.startsWith('/')
                ? path_util.posix.normalize(part.substring(1))
                : path_util.posix.normalize(path_util.posix
                    .join(path_util.posix.dirname(sourceSlidePath), part));
            copied.setAttribute(
              'Target',
              '${path_util.posix.relative(absolute, from: path_util.posix.dirname(targetSlidePath))}$suffix',
            );
          }
          targetRels.rootElement.children.add(copied);
          copiedIds[oldId] = newId;
        }
        element.setAttribute(attribute.name.toString(), newId);
      }
    }
    return (clone, nextRelationId);
  }

  XmlElement? _shape(XmlDocument document, int id) {
    for (final element in document.descendants.whereType<XmlElement>().where(
        (element) => const {'sp', 'pic', 'cxnSp', 'graphicFrame'}
            .contains(element.localName))) {
      final props = _descendants(element, 'cNvPr');
      if (props.any((prop) => prop.getAttribute('id') == '$id')) return element;
    }
    return null;
  }

  void _applyLayerOrder(XmlElement tree, List<PresentationLayer> layers,
      Map<String, int> assignedIds) {
    final wanted = <XmlElement>[];
    for (final layer in layers) {
      final id = assignedIds[layer.id];
      if (id == null) continue;
      final node = tree.children.whereType<XmlElement>().firstWhere(
            (element) =>
                {'sp', 'pic', 'cxnSp', 'graphicFrame'}
                    .contains(element.name.local) &&
                _descendants(element, 'cNvPr')
                    .any((prop) => prop.getAttribute('id') == '$id'),
            orElse: () => XmlElement(XmlName('missing')),
          );
      if (node.name.local != 'missing') wanted.add(node);
    }
    if (wanted.length < 2) return;
    for (final node in wanted) {
      node.remove();
    }
    for (final node in wanted) {
      tree.children.add(node);
    }
  }

  void _applyImportedGroupRotations(
      XmlElement tree, PresentationSlide slide, PresentationData source) {
    final ids = <int>{
      for (final element in slide.source.elements)
        if (element.groupIds.length == 1) element.groupIds.single,
    };
    final scale = source.slideWidthEmu / source.canvasWidth * _emuPerCanvasPx;
    for (final id in ids) {
      final originals = slide.source.elements
          .where((element) =>
              element.groupIds.length == 1 && element.groupIds.single == id)
          .toList();
      final byId = {for (final element in originals) element.shapeId: element};
      final members = slide.layers
          .where((layer) =>
              layer.nativeSourceSlideIndex == null &&
              layer.content.groupIds.length == 1 &&
              layer.content.groupIds.single == id &&
              byId.containsKey(layer.content.shapeId))
          .toList();
      if (members.length < 2 ||
          members.length != originals.length ||
          byId.length != members.length) {
        continue;
      }
      final first = members.first;
      final firstOriginal = byId[first.content.shapeId]!;
      final delta =
          ((first.rotation - (firstOriginal.rotationDeg ?? 0)) % 360 + 360) %
              360;
      if (delta.abs() < 0.000001) {
        continue;
      }
      final radians = delta * math.pi / 180;
      final cosine = math.cos(radians), sine = math.sin(radians);
      double oldCenterX(SlideElement e) => source.emuToPx(e.xEmu + e.cxEmu / 2);
      double oldCenterY(SlideElement e) => source.emuToPx(e.yEmu + e.cyEmu / 2);
      final tx = first.x +
          first.width / 2 -
          (oldCenterX(firstOriginal) * cosine -
              oldCenterY(firstOriginal) * sine);
      final ty = first.y +
          first.height / 2 -
          (oldCenterX(firstOriginal) * sine +
              oldCenterY(firstOriginal) * cosine);
      bool close(double a, double b) => (a - b).abs() < 0.01;
      final rigid = members.every((layer) {
        final original = byId[layer.content.shapeId]!;
        final angle =
            ((layer.rotation - (original.rotationDeg ?? 0)) % 360 + 360) % 360;
        return close(angle, delta) &&
            close(layer.width, source.emuToPx(original.cxEmu)) &&
            close(layer.height, source.emuToPx(original.cyEmu)) &&
            layer.content.flipH == original.flipH &&
            layer.content.flipV == original.flipV &&
            close(
                layer.x + layer.width / 2,
                oldCenterX(original) * cosine -
                    oldCenterY(original) * sine +
                    tx) &&
            close(
                layer.y + layer.height / 2,
                oldCenterX(original) * sine +
                    oldCenterY(original) * cosine +
                    ty);
      });
      if (!rigid) continue;
      final group = tree.children
          .whereType<XmlElement>()
          .where((node) =>
              node.localName == 'grpSp' &&
              _descendants(node, 'cNvPr').firstOrNull?.getAttribute('id') ==
                  '$id')
          .firstOrNull;
      final properties = group?.children
          .whereType<XmlElement>()
          .where((node) => node.localName == 'grpSpPr')
          .firstOrNull;
      final xfrm = properties?.children
          .whereType<XmlElement>()
          .where((node) => node.localName == 'xfrm')
          .firstOrNull;
      if (xfrm == null ||
          xfrm.getAttribute('flipH') == '1' ||
          xfrm.getAttribute('flipV') == '1') {
        throw UnsupportedError('Grupo não pode ser rotacionado nativamente.');
      }
      XmlElement? child(String name) => xfrm.children
          .whereType<XmlElement>()
          .where((node) => node.localName == name)
          .firstOrNull;
      final off = child('off'), ext = child('ext');
      final oldX = double.tryParse(off?.getAttribute('x') ?? '');
      final oldY = double.tryParse(off?.getAttribute('y') ?? '');
      final width = double.tryParse(ext?.getAttribute('cx') ?? '');
      final height = double.tryParse(ext?.getAttribute('cy') ?? '');
      if (off == null ||
          oldX == null ||
          oldY == null ||
          width == null ||
          height == null ||
          width <= 0 ||
          height <= 0) {
        throw UnsupportedError('Transformação nativa do grupo inválida.');
      }
      final oldGroupCenterX = (oldX + width / 2) / scale;
      final oldGroupCenterY = (oldY + height / 2) / scale;
      final newGroupCenterX =
          oldGroupCenterX * cosine - oldGroupCenterY * sine + tx;
      final newGroupCenterY =
          oldGroupCenterX * sine + oldGroupCenterY * cosine + ty;
      off.setAttribute(
          'x', (newGroupCenterX * scale - width / 2).round().toString());
      off.setAttribute(
          'y', (newGroupCenterY * scale - height / 2).round().toString());
      final oldRotation = double.tryParse(xfrm.getAttribute('rot') ?? '0') ?? 0;
      xfrm.setAttribute('rot',
          ((oldRotation / 60000 + delta) % 360 * 60000).round().toString());
    }
  }

  void _applyImportedGroupFrames(
      XmlElement tree, PresentationSlide slide, PresentationData source) {
    final ids = <int>{
      for (final element in slide.source.elements)
        if (element.groupIds.length == 1) element.groupIds.single,
    };
    for (final id in ids) {
      final originals = slide.source.elements
          .where((element) =>
              element.groupIds.length == 1 && element.groupIds.single == id)
          .toList();
      final members = slide.layers
          .where((layer) =>
              layer.nativeSourceSlideIndex == null &&
              layer.content.groupIds.length == 1 &&
              layer.content.groupIds.single == id &&
              originals
                  .any((element) => element.shapeId == layer.content.shapeId))
          .toList();
      if (members.length != originals.length || members.length < 2) continue;
      final originalById = {
        for (final element in originals) element.shapeId: element
      };
      if (originalById.length != members.length) continue;
      final oldLeft =
          originals.map((e) => source.emuToPx(e.xEmu)).reduce(math.min);
      final oldTop =
          originals.map((e) => source.emuToPx(e.yEmu)).reduce(math.min);
      final oldRight = originals
          .map((e) => source.emuToPx(e.xEmu + e.cxEmu))
          .reduce(math.max);
      final oldBottom = originals
          .map((e) => source.emuToPx(e.yEmu + e.cyEmu))
          .reduce(math.max);
      final newLeft = members.map((e) => e.x).reduce(math.min);
      final newTop = members.map((e) => e.y).reduce(math.min);
      final newRight = members.map((e) => e.x + e.width).reduce(math.max);
      final newBottom = members.map((e) => e.y + e.height).reduce(math.max);
      if (oldRight <= oldLeft || oldBottom <= oldTop) continue;
      final sx = (newRight - newLeft) / (oldRight - oldLeft);
      final sy = (newBottom - newTop) / (oldBottom - oldTop);
      bool close(double a, double b) => (a - b).abs() < 0.0001;
      final uniform = members.every((layer) {
        final original = originalById[layer.content.shapeId]!;
        return close(layer.x,
                newLeft + (source.emuToPx(original.xEmu) - oldLeft) * sx) &&
            close(layer.y,
                newTop + (source.emuToPx(original.yEmu) - oldTop) * sy) &&
            close(layer.width, source.emuToPx(original.cxEmu) * sx) &&
            close(layer.height, source.emuToPx(original.cyEmu) * sy);
      });
      if (!uniform ||
          (close(sx, 1) &&
              close(sy, 1) &&
              close(newLeft, oldLeft) &&
              close(newTop, oldTop))) {
        continue;
      }
      final group = tree.children
          .whereType<XmlElement>()
          .where((node) =>
              node.localName == 'grpSp' &&
              _descendants(node, 'cNvPr').firstOrNull?.getAttribute('id') ==
                  '$id')
          .firstOrNull;
      final properties = group?.children
          .whereType<XmlElement>()
          .where((node) => node.localName == 'grpSpPr')
          .firstOrNull;
      final xfrm = properties?.children
          .whereType<XmlElement>()
          .where((node) => node.localName == 'xfrm')
          .firstOrNull;
      XmlElement? child(String name) => xfrm?.children
          .whereType<XmlElement>()
          .where((node) => node.localName == name)
          .firstOrNull;
      final off = child('off'), ext = child('ext');
      if (off == null || ext == null) {
        continue;
      }
      if (xfrm!.getAttribute('rot') != null ||
          xfrm.getAttribute('flipH') == '1' ||
          xfrm.getAttribute('flipV') == '1') {
        continue;
      }
      final ox = double.tryParse(off.getAttribute('x') ?? '');
      final oy = double.tryParse(off.getAttribute('y') ?? '');
      final cx = double.tryParse(ext.getAttribute('cx') ?? '');
      final cy = double.tryParse(ext.getAttribute('cy') ?? '');
      if (ox == null ||
          oy == null ||
          cx == null ||
          cy == null ||
          cx <= 0 ||
          cy <= 0) {
        continue;
      }
      final scale = source.slideWidthEmu / source.canvasWidth * _emuPerCanvasPx;
      off.setAttribute(
          'x', (ox * sx + (newLeft - oldLeft * sx) * scale).round().toString());
      off.setAttribute(
          'y', (oy * sy + (newTop - oldTop * sy) * scale).round().toString());
      ext.setAttribute('cx', (cx * sx).round().toString());
      ext.setAttribute('cy', (cy * sy).round().toString());
    }
  }

  int _applyGroupStructure(XmlElement tree, PresentationSlide slide,
      Map<String, int> assignedIds, PresentationData source, int nextShapeId) {
    final originalGroups = <int>{
      for (final element in slide.source.elements)
        if (element.groupIds.length == 1) element.groupIds.single,
    };
    final directKinds = {'sp', 'pic', 'cxnSp', 'graphicFrame'};
    int? nodeId(XmlElement node) =>
        _descendants(node, 'cNvPr').firstOrNull == null
            ? null
            : int.tryParse(
                _descendants(node, 'cNvPr').first.getAttribute('id') ?? '');
    for (final groupId in originalGroups) {
      final originalMembers = slide.source.elements
          .where((element) =>
              element.groupIds.length == 1 &&
              element.groupIds.single == groupId)
          .toList();
      final currentMembers = slide.layers
          .where((layer) =>
              originalMembers
                  .any((element) => element.shapeId == layer.content.shapeId) &&
              layer.nativeSourceSlideIndex == null)
          .toList();
      if (currentMembers.length != originalMembers.length &&
          currentMembers.isNotEmpty &&
          currentMembers
              .every((layer) => !layer.content.groupIds.contains(groupId))) {
        throw UnsupportedError(
            'Não foi possível desagrupar objetos duplicados ou removidos do grupo.');
      }
      if (currentMembers.length != originalMembers.length ||
          currentMembers
              .any((layer) => layer.content.groupIds.contains(groupId))) {
        continue;
      }
      final group = tree.children
          .whereType<XmlElement>()
          .where((node) => node.localName == 'grpSp' && nodeId(node) == groupId)
          .firstOrNull;
      if (group == null) throw const FormatException('Grupo nativo ausente.');
      if (group.children.whereType<XmlElement>().any((node) =>
          !directKinds.contains(node.localName) &&
          !const {'nvGrpSpPr', 'grpSpPr'}.contains(node.localName))) {
        throw UnsupportedError(
            'Grupo contém objetos ou metadados não reconhecidos; não foi desagrupado.');
      }
      final membersById = {
        for (final layer in currentMembers) assignedIds[layer.id]: layer,
      };
      final nativeChildren = group.children
          .whereType<XmlElement>()
          .where((node) => directKinds.contains(node.localName))
          .toList();
      if (nativeChildren.length != currentMembers.length ||
          nativeChildren
              .any((node) => !membersById.containsKey(nodeId(node)))) {
        throw UnsupportedError(
            'Grupo contém objetos não editáveis; não foi desagrupado.');
      }
      var insertAt = tree.children.indexOf(group);
      for (final child in nativeChildren) {
        final layer = membersById[nodeId(child)]!;
        child.remove();
        tree.children.insert(insertAt++, child);
        _applyGeometry(child, layer, source);
      }
      group.remove();
    }
    final pending = <int>{
      for (final layer in slide.layers)
        for (final id in layer.content.groupIds)
          if (id < 0) id,
    };
    for (final groupId in pending) {
      final members = slide.layers
          .where((layer) => layer.content.groupIds.contains(groupId))
          .toList();
      if (members.length < 2) {
        throw const FormatException('Grupo precisa de ao menos dois objetos.');
      }
      final nodes = <XmlElement>[];
      for (final layer in members) {
        final nativeId = assignedIds[layer.id];
        final node = tree.children
            .whereType<XmlElement>()
            .where((child) =>
                directKinds.contains(child.localName) &&
                nodeId(child) == nativeId)
            .firstOrNull;
        if (node == null) {
          throw FormatException('Objeto nativo ausente do grupo: ${layer.id}');
        }
        nodes.add(node);
      }
      final first = nodes.map(tree.children.indexOf).reduce(math.min);
      final scale = source.slideWidthEmu / source.canvasWidth * _emuPerCanvasPx;
      final left = members.map((layer) => layer.x).reduce(math.min);
      final top = members.map((layer) => layer.y).reduce(math.min);
      final right =
          members.map((layer) => layer.x + layer.width).reduce(math.max);
      final bottom =
          members.map((layer) => layer.y + layer.height).reduce(math.max);
      final rotation = slide.groupRotations[groupId] ?? 0;
      final pivotX = (left + right) / 2, pivotY = (top + bottom) / 2;
      final angle = -rotation * math.pi / 180;
      var halfWidth = 0.0, halfHeight = 0.0;
      for (final layer in members) {
        final centerX = layer.x + layer.width / 2;
        final centerY = layer.y + layer.height / 2;
        final dx = centerX - pivotX, dy = centerY - pivotY;
        final unrotatedX = dx * math.cos(angle) - dy * math.sin(angle);
        final unrotatedY = dx * math.sin(angle) + dy * math.cos(angle);
        halfWidth = math.max(halfWidth, unrotatedX.abs() + layer.width / 2);
        halfHeight = math.max(halfHeight, unrotatedY.abs() + layer.height / 2);
      }
      final x = ((pivotX - halfWidth) * scale).round();
      final y = ((pivotY - halfHeight) * scale).round();
      final cx = math.max(1, (2 * halfWidth * scale).round());
      final cy = math.max(1, (2 * halfHeight * scale).round());
      final rot = rotation.abs() < 0.000001
          ? ''
          : ' rot="${(rotation * 60000).round()}"';
      final group = XmlDocument.parse(
              '<p:grpSp xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
              '<p:nvGrpSpPr><p:cNvPr id="${nextShapeId++}" name="SlideFlow group"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>'
              '<p:grpSpPr><a:xfrm$rot><a:off x="$x" y="$y"/><a:ext cx="$cx" cy="$cy"/>'
              '<a:chOff x="$x" y="$y"/><a:chExt cx="$cx" cy="$cy"/></a:xfrm></p:grpSpPr>'
              '</p:grpSp>')
          .rootElement;
      group.remove();
      for (final node in nodes) {
        node.remove();
        group.children.add(node);
      }
      tree.children.insert(first, group);
      for (var index = 0; index < nodes.length; index++) {
        _applyGeometry(nodes[index], members[index], source);
      }
    }
    return nextShapeId;
  }

  int _nextShapeId(XmlDocument document) {
    var maximum = 0;
    for (final prop in _descendants(document, 'cNvPr')) {
      maximum =
          math.max(maximum, int.tryParse(prop.getAttribute('id') ?? '') ?? 0);
    }
    return maximum + 1;
  }

  XmlElement _newTable(PresentationLayer layer, TableElement table, int id,
      PresentationData source) {
    final columns = table.colWidthsEmu.length;
    if (columns == 0 ||
        table.rows.isEmpty ||
        table.rows.any((row) => row.cells.length != columns)) {
      throw const FormatException('Dimensões da tabela nova inválidas.');
    }
    final scale = source.slideWidthEmu / source.canvasWidth * _emuPerCanvasPx;
    final width = math.max(1, (layer.width * scale).round());
    final height = math.max(1, (layer.height * scale).round());
    final colTotal =
        table.colWidthsEmu.fold<double>(0, (sum, value) => sum + value);
    final rowTotal =
        table.rows.fold<double>(0, (sum, row) => sum + row.heightEmu);
    if (colTotal <= 0 || rowTotal <= 0) {
      throw const FormatException('Larguras ou alturas da tabela inválidas.');
    }
    final grid = table.colWidthsEmu
        .map((value) =>
            '<a:gridCol w="${math.max(1, (width * value / colTotal).round())}"/>')
        .join();
    String border(String tag, ShapeLine? line) {
      if (line?.color == null) return '';
      return '<a:$tag w="${(line!.widthPt * 12700).round()}">'
          '<a:solidFill><a:srgbClr val="${_rgb(line.color!)}"/></a:solidFill>'
          '</a:$tag>';
    }

    String cell(SlideTableCell value) {
      final fill = _shapeFillXml(value.fill);
      if (value.fill != null && fill.isEmpty) {
        throw UnsupportedError(
            'Preenchimento da célula não pode ser criado em PPTX.');
      }
      final paragraphs = value.paragraphs.isEmpty
          ? '<a:p/>'
          : value.paragraphs.map(_paragraphXml).join();
      final anchor = switch (value.anchor) {
        VerticalAlignment.top => 't',
        VerticalAlignment.middle => 'ctr',
        VerticalAlignment.bottom => 'b',
      };
      final props = '<a:tcPr marL="${value.marginLeftEmu.round()}" '
          'marR="${value.marginRightEmu.round()}" '
          'marT="${value.marginTopEmu.round()}" '
          'marB="${value.marginBottomEmu.round()}" anchor="$anchor">'
          '${border('lnL', value.borderLeft)}'
          '${border('lnR', value.borderRight)}'
          '${border('lnT', value.borderTop)}'
          '${border('lnB', value.borderBottom)}'
          '$fill</a:tcPr>';
      return '<a:tc'
          '${value.gridSpan > 1 ? ' gridSpan="${value.gridSpan}"' : ''}'
          '${value.rowSpan > 1 ? ' rowSpan="${value.rowSpan}"' : ''}'
          '${value.hMerge ? ' hMerge="1"' : ''}'
          '${value.vMerge ? ' vMerge="1"' : ''}>'
          '<a:txBody><a:bodyPr/><a:lstStyle/>$paragraphs'
          '</a:txBody>$props</a:tc>';
    }

    final rows = table.rows
        .map((row) =>
            '<a:tr h="${math.max(1, (height * row.heightEmu / rowTotal).round())}">'
            '${row.cells.map(cell).join()}</a:tr>')
        .join();
    final xml =
        '<p:graphicFrame xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
        '<p:nvGraphicFramePr><p:cNvPr id="$id" name="SlideFlow table $id"'
        '${layer.visible ? '' : ' hidden="1"'}/><p:cNvGraphicFramePr/><p:nvPr/>'
        '</p:nvGraphicFramePr>'
        '<p:xfrm><a:off x="${(layer.x * scale).round()}" '
        'y="${(layer.y * scale).round()}"/>'
        '<a:ext cx="$width" cy="$height"/></p:xfrm>'
        '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table">'
        '<a:tbl><a:tblPr/><a:tblGrid>$grid</a:tblGrid>$rows</a:tbl>'
        '</a:graphicData></a:graphic></p:graphicFrame>';
    final element = XmlDocument.parse(xml).rootElement;
    element.remove();
    return element;
  }

  XmlElement _newShape(
    PresentationLayer layer,
    ShapeElement shape,
    int id,
    PresentationData source,
  ) {
    final scale = source.slideWidthEmu / source.canvasWidth * _emuPerCanvasPx;
    final geometry = shape.presetGeometry != null &&
            OoxmlGeometry.hasPreset(shape.presetGeometry!)
        ? shape.presetGeometry!
        : 'rect';
    final paragraphs = shape.paragraphs.isEmpty
        ? '<a:p/>'
        : shape.paragraphs.map(_paragraphXml).join();
    final fill = _shapeFillXml(shape.fill);
    if (shape.fill != null && fill.isEmpty) {
      throw UnsupportedError(
          'Tipo de preenchimento ainda não pode ser criado em PPTX.');
    }
    final line = _newLineXml(shape.outline);
    final rotation = layer.rotation.abs() < 0.001
        ? ''
        : ' rot="${(layer.rotation * 60000).round()}"';
    final flips = '${shape.flipH ? ' flipH="1"' : ''}'
        '${shape.flipV ? ' flipV="1"' : ''}';
    final xml = shape.isConnector
        ? '''<p:cxnSp xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
<p:nvCxnSpPr><p:cNvPr id="$id" name="SlideFlow connector $id"${layer.visible ? '' : ' hidden="1"'}/><p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr>
<p:spPr><a:xfrm$rotation$flips><a:off x="${(layer.x * scale).round()}" y="${(layer.y * scale).round()}"/><a:ext cx="${(layer.width * scale).round()}" cy="${(layer.height * scale).round()}"/></a:xfrm><a:prstGeom prst="$geometry"><a:avLst/></a:prstGeom><a:noFill/>$line</p:spPr></p:cxnSp>'''
        : '''<p:sp xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
<p:nvSpPr><p:cNvPr id="$id" name="SlideFlow shape $id"${layer.visible ? '' : ' hidden="1"'}/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>
<p:spPr><a:xfrm$rotation$flips><a:off x="${(layer.x * scale).round()}" y="${(layer.y * scale).round()}"/><a:ext cx="${(layer.width * scale).round()}" cy="${(layer.height * scale).round()}"/></a:xfrm><a:prstGeom prst="$geometry"><a:avLst/></a:prstGeom>$fill$line</p:spPr>
<p:txBody>${_bodyPrXml(shape.bodyProps)}<a:lstStyle/>$paragraphs</p:txBody></p:sp>''';
    final fragment = XmlDocument.parse(xml);
    final element = fragment.rootElement;
    if (shape.altText != null) {
      _descendants(element, 'cNvPr')
          .first
          .setAttribute('descr', shape.altText!);
    }
    element.remove();
    return element;
  }

  String _newLineXml(ShapeLine? outline) {
    if (outline == null) return '';
    final fill = outline.color == null
        ? '<a:noFill/>'
        : '<a:solidFill><a:srgbClr val="${_rgb(outline.color!)}"/></a:solidFill>';
    final dash = outline.dash == 'solid'
        ? ''
        : '<a:prstDash val="${_escape(outline.dash)}"/>';
    final head = outline.headEnd == null
        ? ''
        : '<a:headEnd type="${_escape(outline.headEnd!.type)}"/>';
    final tail = outline.tailEnd == null
        ? ''
        : '<a:tailEnd type="${_escape(outline.tailEnd!.type)}"/>';
    return '<a:ln w="${(outline.widthPt * 12700).round()}">$fill$dash$head$tail</a:ln>';
  }

  void _applyConnectorAttachments(
    XmlDocument xml,
    PresentationSlide slide,
    Map<String, int> assignedIds,
  ) {
    int? targetId(ConnectorAttachment connection) {
      if (connection.layerId != null) {
        return assignedIds[connection.layerId];
      }
      final shapeId = connection.shapeId;
      if (shapeId == null) return null;
      final target = slide.layers
          .where((layer) => layer.content.shapeId == shapeId)
          .firstOrNull;
      if (target != null) return assignedIds[target.id];
      return _descendants(xml, 'cNvPr')
              .any((element) => element.getAttribute('id') == '$shapeId')
          ? shapeId
          : null;
    }

    for (final layer in slide.layers) {
      final shape = layer.content;
      if (shape is! ShapeElement || !shape.isConnector) continue;
      final id = assignedIds[layer.id];
      if (id == null) continue;
      final node = _shape(xml, id);
      final properties =
          node == null ? null : _descendants(node, 'cNvCxnSpPr').firstOrNull;
      if (properties == null) continue;
      void update(String tag, ConnectorAttachment? connection) {
        final existing = properties.children
            .whereType<XmlElement>()
            .where((element) => element.localName == tag)
            .firstOrNull;
        final target = connection == null ? null : targetId(connection);
        if (target == null) {
          existing?.remove();
          return;
        }
        if (existing?.getAttribute('id') == '$target' &&
            existing?.getAttribute('idx') == '${connection!.siteIndex}') {
          return;
        }
        if (existing != null) {
          existing.setAttribute('id', '$target');
          existing.setAttribute('idx', '${connection!.siteIndex}');
          return;
        }
        final created = XmlDocument.parse(
          '<a:$tag xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
          'id="$target" idx="${connection!.siteIndex}"/>',
        ).rootElement;
        created.remove();
        if (tag == 'stCxn') {
          final before = properties.children.indexWhere(
              (child) => child is XmlElement && child.localName == 'endCxn');
          properties.children.insert(
              before < 0 ? properties.children.length : before, created);
        } else {
          properties.children.add(created);
        }
      }

      update('stCxn', shape.startConnection);
      update('endCxn', shape.endConnection);
    }
  }

  XmlElement _newPicture(
    PresentationLayer layer,
    ImageElement image,
    int id,
    String relationId,
    PresentationData source,
  ) {
    final scale = source.slideWidthEmu / source.canvasWidth * _emuPerCanvasPx;
    final rotation = layer.rotation.abs() < 0.001
        ? ''
        : ' rot="${(layer.rotation * 60000).round()}"';
    final description =
        image.altText == null ? '' : ' descr="${_escape(image.altText!)}"';
    final hidden = layer.visible ? '' : ' hidden="1"';
    final xml =
        '''<p:pic xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
<p:nvPicPr><p:cNvPr id="$id" name="SlideFlow image $id"$description$hidden/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>
<p:blipFill><a:blip r:embed="$relationId"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>
<p:spPr><a:xfrm$rotation><a:off x="${(layer.x * scale).round()}" y="${(layer.y * scale).round()}"/><a:ext cx="${(layer.width * scale).round()}" cy="${(layer.height * scale).round()}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>''';
    final fragment = XmlDocument.parse(xml);
    final element = fragment.rootElement;
    element.remove();
    return element;
  }

  String _paragraphXml(TextParagraph paragraph) {
    final runs = paragraph.runs.map((run) {
      final props = run.props;
      final size = props.fontSizePt == null
          ? ''
          : ' sz="${(props.fontSizePt! * 100).round()}"';
      final bold = props.bold ? ' b="1"' : '';
      final italic = props.italic ? ' i="1"' : '';
      final underline = props.underline
          ? ' u="${_escape(props.underlineStyle ?? 'sng')}"'
          : '';
      final strike = props.strikethrough
          ? ' strike="${props.doubleStrikethrough ? 'dblStrike' : 'sngStrike'}"'
          : '';
      final font = props.fontFamily == null
          ? ''
          : '<a:latin typeface="${_escape(props.fontFamily!)}"/>';
      final color = props.color == null
          ? ''
          : '<a:solidFill><a:srgbClr val="${_rgb(props.color!)}"/></a:solidFill>';
      return '<a:r><a:rPr$size$bold$italic$underline$strike>$font$color</a:rPr><a:t>${_escape(run.text)}</a:t></a:r>';
    }).join();
    return '<a:p>${_paragraphPropertiesXml(paragraph.props)}$runs</a:p>';
  }

  String _paragraphPropertiesXml(ParagraphProperties props) {
    final alignment = _alignmentToken(props);
    final attributes = StringBuffer(' algn="$alignment" lvl="${props.level}"');
    if (props.marLeftEmu != null) {
      attributes.write(' marL="${props.marLeftEmu!.round()}"');
    }
    if (props.indentEmu != null) {
      attributes.write(' indent="${props.indentEmu!.round()}"');
    }
    final children = StringBuffer()
      ..write(_spacingXml('lnSpc', props.lineSpacingPt, props.lineSpacingPct))
      ..write(_spacingXml('spcBef', props.spaceBeforePt, props.spaceBeforePct))
      ..write(_spacingXml('spcAft', props.spaceAfterPt, props.spaceAfterPct))
      ..write(_bulletXml(props.bullet));
    return '<a:pPr$attributes>$children</a:pPr>';
  }

  String _alignmentToken(ParagraphProperties props) =>
      switch (props.alignment) {
        TextAlign.left => 'l',
        TextAlign.center => 'ctr',
        TextAlign.right => 'r',
        TextAlign.justify => props.distributed ? 'dist' : 'just',
        _ => 'l',
      };

  String _spacingXml(String tag, double? pt, double? pct) {
    if (pt != null) {
      return '<a:$tag><a:spcPts val="${(pt * 100).round()}"/></a:$tag>';
    }
    if (pct != null) {
      return '<a:$tag><a:spcPct val="${(pct * 1000).round()}"/></a:$tag>';
    }
    return '';
  }

  String _bulletXml(BulletSpec? bullet) {
    if (bullet == null) return '<a:buNone/>';
    if (bullet.imageBytes != null) {
      throw UnsupportedError(
          'Marcadores de imagem exigem uma relação de mídia nativa.');
    }
    final result = StringBuffer();
    if (bullet.color != null) {
      result.write(
          '<a:buClr><a:srgbClr val="${_rgb(bullet.color!)}"/></a:buClr>');
    }
    if (bullet.sizePts != null) {
      result.write('<a:buSzPts val="${(bullet.sizePts! * 100).round()}"/>');
    } else if (bullet.sizePct != null) {
      result.write('<a:buSzPct val="${(bullet.sizePct! * 1000).round()}"/>');
    }
    if (bullet.fontFamily != null) {
      result.write('<a:buFont typeface="${_escape(bullet.fontFamily!)}"/>');
    }
    if (bullet.isAutoNum) {
      result.write(
          '<a:buAutoNum type="${_escape(bullet.autoNumScheme ?? 'arabicPeriod')}" '
          'startAt="${bullet.startAt}"/>');
    } else {
      result.write('<a:buChar char="${_escape(bullet.char ?? '•')}"/>');
    }
    return result.toString();
  }

  String _bodyPrXml(TextBodyProperties props) {
    final anchor = switch (props.vertAlign) {
      VerticalAlignment.top => 't',
      VerticalAlignment.middle => 'ctr',
      VerticalAlignment.bottom => 'b',
    };
    return '<a:bodyPr anchor="$anchor" vert="${_escape(props.vert)}" wrap="${props.wordWrap ? 'square' : 'none'}" '
        'lIns="${props.insetLeftEmu.round()}" '
        'rIns="${props.insetRightEmu.round()}" '
        'tIns="${props.insetTopEmu.round()}" '
        'bIns="${props.insetBottomEmu.round()}"/>';
  }

  String _rgb(Color color) => (color.toARGB32() & 0x00ffffff)
      .toRadixString(16)
      .padLeft(6, '0')
      .toUpperCase();

  String _escape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  void _applyGeometry(
      XmlElement node, PresentationLayer layer, PresentationData source,
      {SlideElement? original}) {
    if (original != null &&
        layer.content.groupIds.isNotEmpty &&
        (layer.x - source.emuToPx(original.xEmu)).abs() < 0.000001 &&
        (layer.y - source.emuToPx(original.yEmu)).abs() < 0.000001 &&
        (layer.width - source.emuToPx(original.cxEmu)).abs() < 0.000001 &&
        (layer.height - source.emuToPx(original.cyEmu)).abs() < 0.000001 &&
        (layer.rotation - (original.rotationDeg ?? 0)).abs() < 0.000001 &&
        layer.content.flipH == original.flipH &&
        layer.content.flipV == original.flipV) {
      return;
    }
    final scale = source.slideWidthEmu / source.canvasWidth * _emuPerCanvasPx;
    final transforms = _descendants(node, 'xfrm');
    final xfrm = transforms.isEmpty ? null : transforms.first;
    final offsets =
        xfrm == null ? const <XmlElement>[] : _descendants(xfrm, 'off');
    final extents =
        xfrm == null ? const <XmlElement>[] : _descendants(xfrm, 'ext');
    final off = offsets.isEmpty ? null : offsets.first;
    final ext = extents.isEmpty ? null : extents.first;
    if (xfrm == null || off == null || ext == null) return;
    var x = layer.x * scale, y = layer.y * scale;
    var width = layer.width * scale, height = layer.height * scale;
    var rotation = layer.rotation;
    var flipH = layer.content.flipH, flipV = layer.content.flipV;
    final groups = <XmlElement>[];
    for (var ancestor = node.parentElement;
        ancestor != null;
        ancestor = ancestor.parentElement) {
      if (ancestor.localName == 'grpSp') groups.add(ancestor);
    }
    double value(XmlElement? element, String name, double fallback) =>
        double.tryParse(element?.getAttribute(name) ?? '') ?? fallback;
    for (final group in groups.reversed) {
      final properties = group.children
          .whereType<XmlElement>()
          .where((element) => element.localName == 'grpSpPr')
          .firstOrNull;
      final transform = properties?.children
          .whereType<XmlElement>()
          .where((element) => element.localName == 'xfrm')
          .firstOrNull;
      if (transform == null) {
        throw UnsupportedError('Transformação de grupo ausente.');
      }
      XmlElement? child(String name) => transform.children
          .whereType<XmlElement>()
          .where((element) => element.localName == name)
          .firstOrNull;
      final groupOff = child('off'), groupExt = child('ext');
      final groupX = value(groupOff, 'x', 0), groupY = value(groupOff, 'y', 0);
      final groupWidth = value(groupExt, 'cx', 0);
      final groupHeight = value(groupExt, 'cy', 0);
      final childOff = child('chOff'), childExt = child('chExt');
      final childX = value(childOff, 'x', groupX);
      final childY = value(childOff, 'y', groupY);
      final childWidth = value(childExt, 'cx', groupWidth);
      final childHeight = value(childExt, 'cy', groupHeight);
      if (groupWidth <= 0 ||
          groupHeight <= 0 ||
          childWidth <= 0 ||
          childHeight <= 0) {
        throw UnsupportedError('Dimensões de grupo inválidas.');
      }
      final scaleX = groupWidth / childWidth;
      final scaleY = groupHeight / childHeight;
      final groupCenterX = groupX + groupWidth / 2;
      final groupCenterY = groupY + groupHeight / 2;
      var centerX = x + width / 2;
      var centerY = y + height / 2;
      final groupRotation = value(transform, 'rot', 0) / 60000;
      if (groupRotation != 0) {
        final angle = -groupRotation * math.pi / 180;
        final dx = centerX - groupCenterX;
        final dy = centerY - groupCenterY;
        centerX = groupCenterX + dx * math.cos(angle) - dy * math.sin(angle);
        centerY = groupCenterY + dx * math.sin(angle) + dy * math.cos(angle);
      }
      rotation -= groupRotation;
      if (transform.getAttribute('flipV') == '1') {
        centerY = 2 * groupCenterY - centerY;
        rotation = -rotation;
        flipV = !flipV;
      }
      if (transform.getAttribute('flipH') == '1') {
        centerX = 2 * groupCenterX - centerX;
        rotation = -rotation;
        flipH = !flipH;
      }
      width /= scaleX;
      height /= scaleY;
      centerX = childX + (centerX - groupX) / scaleX;
      centerY = childY + (centerY - groupY) / scaleY;
      x = centerX - width / 2;
      y = centerY - height / 2;
    }
    off.setAttribute('x', '${x.round()}');
    off.setAttribute('y', '${y.round()}');
    ext.setAttribute('cx', '${width.round()}');
    ext.setAttribute('cy', '${height.round()}');
    if (rotation.abs() < 0.001) {
      xfrm.removeAttribute('rot');
    } else {
      xfrm.setAttribute('rot', '${(rotation * 60000).round()}');
    }
    if (flipH) {
      xfrm.setAttribute('flipH', '1');
    } else {
      xfrm.removeAttribute('flipH');
    }
    if (flipV) {
      xfrm.setAttribute('flipV', '1');
    } else {
      xfrm.removeAttribute('flipV');
    }
  }

  void _applyImageCrop(
      XmlElement node, SlideElement content, SlideElement? original) {
    if (content is! ImageElement || node.localName != 'pic') return;
    final crop = content.crop;
    final oldCrop = original is ImageElement ? original.crop : null;
    if (crop == oldCrop) return;
    final fill = node.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'blipFill')
        .firstOrNull;
    if (fill == null) return;
    for (final sourceRect in fill.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'srcRect')
        .toList()) {
      sourceRect.remove();
    }
    if (crop == null ||
        (crop.left == 0 &&
            crop.top == 0 &&
            crop.right == 0 &&
            crop.bottom == 0)) {
      return;
    }
    final rect = XmlDocument.parse(
      '<a:srcRect xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'l="${(crop.left * 100000).round()}" '
      't="${(crop.top * 100000).round()}" '
      'r="${(crop.right * 100000).round()}" '
      'b="${(crop.bottom * 100000).round()}"/>',
    ).rootElement;
    rect.remove();
    final blipIndex = fill.children.indexWhere(
        (element) => element is XmlElement && element.localName == 'blip');
    fill.children.insert(blipIndex < 0 ? 0 : blipIndex + 1, rect);
  }

  void _applyImageAlpha(
      XmlElement node, SlideElement content, SlideElement? original) {
    if (content is! ImageElement || node.localName != 'pic') return;
    final alpha = content.adjustments?.alpha ?? 1;
    final before =
        original is ImageElement ? original.adjustments?.alpha ?? 1 : 1.0;
    if (alpha == before) return;
    final blipFill = node.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'blipFill')
        .firstOrNull;
    final blip = blipFill?.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'blip')
        .firstOrNull;
    if (blip == null) {
      throw UnsupportedError(
          'Não foi possível editar a transparência desta imagem.');
    }
    for (final effect in blip.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'alphaModFix')
        .toList()) {
      effect.remove();
    }
    if (alpha >= 1) return;
    final effect = XmlDocument.parse(
      '<a:alphaModFix xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'amt="${(alpha * 100000).round()}"/>',
    ).rootElement;
    effect.remove();
    final index = blip.children.indexWhere((element) =>
        element is XmlElement &&
        const {
          'alphaRepl',
          'biLevel',
          'blur',
          'clrChange',
          'clrRepl',
          'duotone',
          'fillOverlay',
          'grayscl',
          'hsl',
          'lum',
          'tint',
          'extLst'
        }.contains(element.localName));
    blip.children.insert(index < 0 ? blip.children.length : index, effect);
  }

  void _applyVisibility(XmlElement node, PresentationLayer layer) {
    final props = _descendants(node, 'cNvPr').firstOrNull;
    if (props == null) return;
    if (layer.visible) {
      props.removeAttribute('hidden');
    } else {
      props.setAttribute('hidden', '1');
    }
  }

  void _applyTransition(
      XmlDocument xml, SlideData current, SlideData? original) {
    if (original != null &&
        original.transitionType == current.transitionType &&
        original.transitionMs == current.transitionMs &&
        original.advanceOnClick == current.advanceOnClick &&
        original.advanceAfterMs == current.advanceAfterMs) {
      return;
    }
    if (original == null &&
        current.transitionType == 'none' &&
        current.advanceOnClick &&
        current.advanceAfterMs == 0) {
      return;
    }
    final root = xml.rootElement;
    for (final node in root.children
        .whereType<XmlElement>()
        .where((node) => node.localName == 'transition')
        .toList()) {
      node.remove();
    }
    if (current.transitionType == 'none' &&
        current.advanceOnClick &&
        current.advanceAfterMs == 0) {
      return;
    }
    final effect = current.transitionType == 'none'
        ? ''
        : '<p:${current.transitionType}/>';
    final transition = XmlDocument.parse(
      '<p:transition xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
      'xmlns:p14="http://schemas.microsoft.com/office/powerpoint/2010/main" '
      'p14:dur="${current.transitionMs}" '
      'advClick="${current.advanceOnClick ? 1 : 0}" '
      'advTm="${current.advanceAfterMs}">$effect</p:transition>',
    ).rootElement;
    transition.remove();
    final before = root.children.indexWhere((node) =>
        node is XmlElement &&
        const {'timing', 'extLst'}.contains(node.localName));
    root.children
        .insert(before < 0 ? root.children.length : before, transition);
  }

  void _applyBackground(
      XmlDocument xml, SlideData current, SlideData? original) {
    if (original != null &&
        jsonEncode(encodeNative(current.background)) ==
            jsonEncode(encodeNative(original.background))) {
      return;
    }
    final fill = current.background?.fill;
    if (fill is! SolidFill) return;
    final cSld = xml.rootElement.children
        .whereType<XmlElement>()
        .where((node) => node.localName == 'cSld')
        .firstOrNull;
    if (cSld == null) return;
    for (final node in cSld.children
        .whereType<XmlElement>()
        .where((node) => node.localName == 'bg')
        .toList()) {
      node.remove();
    }
    final bg = XmlDocument.parse(
      '<p:bg xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
      'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
      '<p:bgPr><a:solidFill><a:srgbClr val="${_rgb(fill.color)}"/>'
      '</a:solidFill><a:effectLst/></p:bgPr></p:bg>',
    ).rootElement;
    bg.remove();
    cSld.children.insert(0, bg);
  }

  void _applyHidden(XmlDocument xml, SlideData current, SlideData? original) {
    if (original?.hidden == current.hidden ||
        (original == null && !current.hidden)) {
      return;
    }
    if (current.hidden) {
      xml.rootElement.setAttribute('show', '0');
    } else {
      xml.rootElement.removeAttribute('show');
    }
  }

  void _appendNativeAnimations(
    XmlDocument xml,
    PresentationSlide slide,
    Map<String, int> assignedIds,
    List<AnimationCue> baseline,
  ) {
    final nativeBaseline =
        baseline.where((cue) => cue.timingId != null).toList();
    final nativeCurrent =
        slide.animations.where((cue) => cue.timingId != null).toList();
    final baselineIds = nativeBaseline.map((cue) => cue.timingId).toSet();
    if (nativeCurrent.any((cue) => !baselineIds.contains(cue.timingId)) ||
        nativeCurrent.map((cue) => cue.timingId).toSet().length !=
            nativeCurrent.length) {
      throw UnsupportedError('Identificador de animação PPTX inválido.');
    }
    final fallbackBaseline =
        baseline.where((cue) => cue.timingId == null).toList();
    final currentWithoutTiming =
        slide.animations.where((cue) => cue.timingId == null).toList();
    if (currentWithoutTiming.length < fallbackBaseline.length) {
      throw UnsupportedError(
          'A remoção de animações importadas não reconhecidas ainda não pode ser gravada em PPTX.');
    }
    for (var i = 0; i < fallbackBaseline.length; i++) {
      final current = currentWithoutTiming[i];
      final original = fallbackBaseline[i];
      if (current.effect != original.effect ||
          current.trigger != original.trigger ||
          current.duration != original.duration ||
          current.delay != original.delay ||
          current.value != original.value) {
        throw UnsupportedError(
            'A edição de animações importadas não reconhecidas ainda não pode ser gravada em PPTX.');
      }
    }
    final added = currentWithoutTiming.skip(fallbackBaseline.length).toList();
    if (nativeBaseline.isEmpty && added.isEmpty) return;
    for (final cue in added) {
      if (cue.trigger != AnimationTrigger.onClick ||
          !const {
            AnimationEffect.appear,
            AnimationEffect.disappear,
            AnimationEffect.fadeIn,
            AnimationEffect.fadeOut,
          }.contains(cue.effect)) {
        throw UnsupportedError(
            'A animação ${cue.effect.name}/${cue.trigger.name} ainda não pode ser gravada em PPTX.');
      }
      if (assignedIds[cue.elementId] == null) {
        throw UnsupportedError(
            'A animação ${cue.id} não possui alvo nativo neste slide.');
      }
    }
    var timing = xml.rootElement.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'timing')
        .firstOrNull;
    if (timing == null && nativeBaseline.isNotEmpty) {
      throw UnsupportedError('Árvore de animação PPTX ausente.');
    }
    if (timing == null) {
      timing = XmlDocument.parse(
        '<p:timing xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">'
        '<p:tnLst><p:par><p:cTn id="1" dur="indefinite" restart="never" nodeType="tmRoot">'
        '<p:childTnLst><p:seq concurrent="1" nextAc="seek">'
        '<p:cTn id="2" dur="indefinite" nodeType="mainSeq"><p:childTnLst/></p:cTn>'
        '<p:prevCondLst><p:cond evt="onPrev" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst>'
        '<p:nextCondLst><p:cond evt="onNext" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst>'
        '</p:seq></p:childTnLst></p:cTn></p:par></p:tnLst></p:timing>',
      ).rootElement;
      timing.remove();
      final before = xml.rootElement.children.indexWhere(
          (element) => element is XmlElement && element.localName == 'extLst');
      xml.rootElement.children.insert(
          before < 0 ? xml.rootElement.children.length : before, timing);
    }
    final sequence = _descendants(timing, 'seq').firstOrNull;
    final main = sequence?.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'cTn')
        .firstOrNull;
    final groups = main?.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'childTnLst')
        .firstOrNull;
    if (groups == null) {
      throw UnsupportedError('Árvore de animação PPTX não reconhecida.');
    }
    final groupForCue = <String, XmlElement>{};
    for (final original in nativeBaseline) {
      final current = nativeCurrent
          .where((cue) => cue.timingId == original.timingId)
          .firstOrNull;
      final effectNode = _descendants(timing, 'cTn')
          .where((node) => node.getAttribute('id') == '${original.timingId}')
          .firstOrNull;
      if (effectNode == null) {
        throw UnsupportedError('Animação importada ausente no XML do slide.');
      }
      final group = groups.children
          .whereType<XmlElement>()
          .where((node) => _descendants(node, 'cTn').contains(effectNode))
          .firstOrNull;
      if (group == null) {
        throw UnsupportedError('Grupo da animação importada não encontrado.');
      }
      if (current == null) {
        final effects = _descendants(group, 'cTn')
            .where((node) =>
                node.getAttribute('nodeType')?.endsWith('Effect') ?? false)
            .toList();
        if (effects.length == 1) {
          group.remove();
          continue;
        }
        // Removing the final effect leaves the click effect and the timing
        // of every earlier effect in the same group unchanged.
        if (effects.isEmpty || !identical(effects.last, effectNode)) {
          throw UnsupportedError(
              'A remoção desta animação em grupo PPTX ainda não é suportada.');
        }
        final wrapper = effectNode.parentElement;
        if (wrapper != null &&
            wrapper.localName == 'par' &&
            wrapper.children.whereType<XmlElement>().length == 1) {
          wrapper.remove();
        } else {
          effectNode.remove();
        }
        continue;
      }
      groupForCue[current.id] = group;
      if (current.effect != original.effect ||
          current.trigger != original.trigger ||
          current.value != original.value) {
        throw UnsupportedError(
            'Este efeito ou gatilho de animação importada ainda não pode ser alterado em PPTX.');
      }
      final target = _descendants(effectNode, 'spTgt').firstOrNull;
      final targetId = assignedIds[current.elementId];
      if (target == null || targetId == null) {
        throw UnsupportedError('Alvo nativo da animação não encontrado.');
      }
      if (current.elementId != original.elementId) {
        target.setAttribute('spid', '$targetId');
      }
      if (current.delay != original.delay) {
        final conditions = effectNode.children
            .whereType<XmlElement>()
            .where((node) => node.localName == 'stCondLst')
            .firstOrNull;
        final condition = conditions?.children
            .whereType<XmlElement>()
            .where((node) => node.localName == 'cond')
            .firstOrNull;
        if (condition == null) {
          throw UnsupportedError('Atraso desta animação PPTX não é editável.');
        }
        condition.setAttribute('delay', '${(current.delay * 1000).round()}');
      }
      if (current.duration != original.duration) {
        final animation = _descendants(effectNode, 'animEffect').firstOrNull;
        final behavior = animation == null
            ? null
            : _descendants(animation, 'cTn').firstOrNull;
        if (behavior == null) {
          throw UnsupportedError('Duração desta animação PPTX não é editável.');
        }
        behavior.setAttribute('dur', '${(current.duration * 1000).round()}');
      }
    }
    var nextId = _descendants(timing, 'cTn')
            .map((element) =>
                int.tryParse(element.getAttribute('id') ?? '') ?? 0)
            .fold<int>(0, math.max) +
        1;
    for (final cue in added) {
      final shapeId = assignedIds[cue.elementId]!;
      final groupId = nextId++;
      final effectId = nextId++;
      final behaviorId = nextId++;
      final delayMs = (cue.delay * 1000).round();
      final durationMs = (cue.duration * 1000).round();
      final exit = cue.effect == AnimationEffect.disappear ||
          cue.effect == AnimationEffect.fadeOut;
      final presetClass = exit ? 'exit' : 'entr';
      final isSet = cue.effect == AnimationEffect.appear ||
          cue.effect == AnimationEffect.disappear;
      final filter = switch (cue.effect) {
        AnimationEffect.fadeIn || AnimationEffect.fadeOut => 'fade',
        _ => '',
      };
      final presetId = isSet ? 1 : 10;
      final behavior = isSet
          ? '<p:set><p:cBhvr><p:cTn id="$behaviorId" dur="1" fill="hold">'
              '<p:stCondLst><p:cond delay="0"/></p:stCondLst></p:cTn>'
              '<p:tgtEl><p:spTgt spid="$shapeId"/></p:tgtEl>'
              '<p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst>'
              '</p:cBhvr><p:to><p:strVal val="${exit ? 'hidden' : 'visible'}"/></p:to></p:set>'
          : '<p:animEffect transition="${exit ? 'out' : 'in'}" filter="$filter">'
              '<p:cBhvr><p:cTn id="$behaviorId" dur="$durationMs" fill="hold"/>'
              '<p:tgtEl><p:spTgt spid="$shapeId"/></p:tgtEl></p:cBhvr>'
              '</p:animEffect>';
      final group = XmlDocument.parse(
        '<p:par xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">'
        '<p:cTn id="$groupId" fill="hold"><p:stCondLst>'
        '<p:cond delay="indefinite"/></p:stCondLst><p:childTnLst>'
        '<p:par><p:cTn id="$effectId" presetID="$presetId" presetClass="$presetClass" '
        'presetSubtype="0" fill="hold" nodeType="clickEffect">'
        '<p:stCondLst><p:cond delay="$delayMs"/></p:stCondLst>'
        '<p:childTnLst>$behavior</p:childTnLst></p:cTn></p:par>'
        '</p:childTnLst></p:cTn></p:par>',
      ).rootElement;
      group.remove();
      groups.children.add(group);
      groupForCue[cue.id] = group;
    }
    if (fallbackBaseline.isNotEmpty) {
      final retainedOrder = nativeBaseline
          .where((cue) =>
              nativeCurrent.any((current) => current.timingId == cue.timingId))
          .map((cue) => cue.timingId)
          .join(',');
      final currentOrder = nativeCurrent.map((cue) => cue.timingId).join(',');
      final addedIds = added.map((cue) => cue.id).toSet();
      final lastImported =
          slide.animations.lastIndexWhere((cue) => !addedIds.contains(cue.id));
      if (retainedOrder != currentOrder ||
          (added.isNotEmpty &&
              slide.animations.indexWhere((cue) => addedIds.contains(cue.id)) <
                  lastImported)) {
        throw UnsupportedError(
            'A reordenação de animações não reconhecidas ainda não pode ser gravada em PPTX.');
      }
    } else {
      for (final group in groupForCue.values.toSet()) {
        final expected = nativeBaseline
            .where((original) => nativeCurrent.any((current) =>
                current.timingId == original.timingId &&
                identical(groupForCue[current.id], group)))
            .map((cue) => cue.timingId)
            .join(',');
        final actual = nativeCurrent
            .where((cue) => identical(groupForCue[cue.id], group))
            .map((cue) => cue.timingId)
            .join(',');
        if (expected != actual) {
          throw UnsupportedError(
              'A reordenação dentro de um grupo de animações PPTX ainda não é suportada.');
        }
      }
      final existingGroups = groups.children.whereType<XmlElement>().toList();
      final desiredGroups = <XmlElement?>[];
      for (final cue in slide.animations) {
        final group = groupForCue[cue.id];
        if (desiredGroups.contains(group)) {
          if (!identical(desiredGroups.last, group)) {
            throw UnsupportedError(
                'Animações do mesmo grupo PPTX não podem ser separadas na exportação.');
          }
        } else {
          desiredGroups.add(group);
        }
      }
      final actualMapped = existingGroups
          .where((group) => groupForCue.values.contains(group))
          .toList();
      final needsReorder = actualMapped.length != desiredGroups.length ||
          List.generate(actualMapped.length, (i) => i).any((i) =>
              i >= desiredGroups.length ||
              !identical(actualMapped[i], desiredGroups[i]));
      if (needsReorder) {
        if (desiredGroups.any((group) => group == null) ||
            existingGroups.length != desiredGroups.length ||
            existingGroups.any((group) =>
                _descendants(group, 'cTn')
                    .where((node) =>
                        node.getAttribute('nodeType')?.endsWith('Effect') ??
                        false)
                    .length !=
                1)) {
          throw UnsupportedError(
              'A reordenação deste grupo de animações PPTX ainda não é suportada.');
        }
        for (final group in existingGroups) {
          group.remove();
        }
        groups.children.addAll(desiredGroups.whereType<XmlElement>());
      }
    }
  }

  String _fillColorXml(Color color) {
    final alpha = (color.a * 100000).round().clamp(0, 100000);
    return '<a:srgbClr val="${_rgb(color)}">'
        '${alpha < 100000 ? '<a:alpha val="$alpha"/>' : ''}'
        '</a:srgbClr>';
  }

  String _shapeFillXml(ShapeFill? fill) => switch (fill) {
        SolidFill(:final color) =>
          '<a:solidFill>${_fillColorXml(color)}</a:solidFill>',
        GradientFill(
          :final stops,
          :final angleDeg,
          :final scaled,
          :final rotateWithShape
        )
            when fill.kind == 'linear' && stops.length >= 2 =>
          '<a:gradFill rotWithShape="${rotateWithShape ? 1 : 0}">'
              '<a:gsLst>${stops.map((stop) => '<a:gs pos="${(stop.position * 100000).round()}">${_fillColorXml(stop.color)}</a:gs>').join()}</a:gsLst>'
              '<a:lin ang="${(angleDeg * 60000).round()}" scaled="${scaled ? 1 : 0}"/>'
              '</a:gradFill>',
        NoFill() => '<a:noFill/>',
        _ => '',
      };

  void _applyShapeFill(
      XmlElement node, SlideElement content, SlideElement? original) {
    if (content is! ShapeElement || content.fill == null) return;
    if (original is ShapeElement &&
        jsonEncode(encodeNative(content.fill)) ==
            jsonEncode(encodeNative(original.fill))) {
      return;
    }
    final spPr = node.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'spPr')
        .firstOrNull;
    if (spPr == null) return;
    if (content.fill is GradientFill &&
        original is ShapeElement &&
        original.fill is GradientFill) {
      final next = content.fill as GradientFill;
      final previous = original.fill as GradientFill;
      final native = spPr.children
          .whereType<XmlElement>()
          .where((element) => element.localName == 'gradFill')
          .firstOrNull;
      final list = native?.children
          .whereType<XmlElement>()
          .where((element) => element.localName == 'gsLst')
          .firstOrNull;
      final nativeStops = list?.children
          .whereType<XmlElement>()
          .where((element) => element.localName == 'gs')
          .toList();
      if (native != null &&
          nativeStops != null &&
          nativeStops.length == next.stops.length &&
          previous.stops.length == next.stops.length &&
          previous.kind == next.kind) {
        for (var i = 0; i < next.stops.length; i++) {
          final stop = next.stops[i];
          final before = previous.stops[i];
          if ((stop.position - before.position).abs() > 0.000001) {
            nativeStops[i].setAttribute(
                'pos', (stop.position * 100000).round().toString());
          }
          if (stop.color.toARGB32() != before.color.toARGB32()) {
            for (final color in nativeStops[i]
                .children
                .whereType<XmlElement>()
                .where((element) => const {
                      'srgbClr',
                      'schemeClr',
                      'sysClr',
                      'prstClr',
                      'scrgbClr',
                      'hslClr'
                    }.contains(element.localName))
                .toList()) {
              color.remove();
            }
            final color = XmlDocument.parse(
                    '<root xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">${_fillColorXml(stop.color)}</root>')
                .rootElement
                .children
                .whereType<XmlElement>()
                .single;
            color.remove();
            nativeStops[i].children.add(color);
          }
        }
        if (next.kind == 'linear' &&
            (next.angleDeg - previous.angleDeg).abs() > 0.000001) {
          final lin = native.children
              .whereType<XmlElement>()
              .where((element) => element.localName == 'lin')
              .firstOrNull;
          if (lin == null) {
            throw UnsupportedError(
                'Gradiente linear nativo sem ângulo editável.');
          }
          lin.setAttribute('ang', (next.angleDeg * 60000).round().toString());
        }
        return;
      }
    }
    const fills = {
      'noFill',
      'solidFill',
      'gradFill',
      'blipFill',
      'pattFill',
      'grpFill',
    };
    for (final fill in spPr.children
        .whereType<XmlElement>()
        .where((element) => fills.contains(element.localName))
        .toList()) {
      fill.remove();
    }
    final xml = _shapeFillXml(content.fill);
    if (xml.isEmpty) {
      throw UnsupportedError(
          'Tipo de preenchimento ainda não editável em PPTX.');
    }
    final fill = XmlDocument.parse(
      '<root xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">$xml</root>',
    ).rootElement.children.whereType<XmlElement>().single;
    fill.remove();
    final before = spPr.children.indexWhere((element) =>
        element is XmlElement &&
        const {'ln', 'effectLst', 'effectDag', 'scene3d', 'sp3d', 'extLst'}
            .contains(element.localName));
    spPr.children.insert(before < 0 ? spPr.children.length : before, fill);
  }

  void _applyOuterShadow(
      XmlElement node, SlideElement content, SlideElement? original) {
    if (content is! ShapeElement && content is! ImageElement) {
      return;
    }
    final shadow = content.effects?.outerShadow;
    final previous = original?.effects?.outerShadow;
    if (jsonEncode(encodeNative(shadow)) ==
        jsonEncode(encodeNative(previous))) {
      return;
    }
    final spPr = node.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'spPr')
        .firstOrNull;
    if (spPr == null) {
      throw UnsupportedError('Objeto sem propriedades para gravar sombra.');
    }
    var effects = spPr.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'effectLst')
        .firstOrNull;
    if (effects == null) {
      if (spPr.children
          .whereType<XmlElement>()
          .any((element) => element.localName == 'effectDag')) {
        throw UnsupportedError(
            'Efeitos avançados deste objeto não permitem editar a sombra externa.');
      }
      effects = XmlDocument.parse(
              '<a:effectLst xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"/>')
          .rootElement;
      effects.remove();
      final before = spPr.children.indexWhere((child) =>
          child is XmlElement &&
          const {'effectDag', 'scene3d', 'sp3d', 'extLst'}
              .contains(child.localName));
      spPr.children.insert(before < 0 ? spPr.children.length : before, effects);
    }
    final existing = effects.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'outerShdw')
        .firstOrNull;
    for (final old in effects.children
        .whereType<XmlElement>()
        .where((element) =>
            element.localName == 'prstShdw' ||
            (shadow == null && element.localName == 'outerShdw'))
        .toList()) {
      old.remove();
    }
    if (shadow == null) return;
    final alpha = (shadow.color.a * 100000).round().clamp(0, 100000);
    final replacement = XmlDocument.parse(
      '<a:outerShdw xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'blurRad="${shadow.blurEmu.round()}" dist="${shadow.distEmu.round()}" '
      'dir="${(shadow.dirDeg * 60000).round()}" '
      'sx="${(shadow.scaleX * 100000).round()}" '
      'sy="${(shadow.scaleY * 100000).round()}">'
      '<a:srgbClr val="${_rgb(shadow.color)}"><a:alpha val="$alpha"/></a:srgbClr>'
      '</a:outerShdw>',
    ).rootElement;
    replacement.remove();
    if (existing == null) {
      effects.children.add(replacement);
    } else {
      for (final name in const ['blurRad', 'dist', 'dir', 'sx', 'sy']) {
        existing.setAttribute(name, replacement.getAttribute(name)!);
      }
      for (final color in existing.children
          .whereType<XmlElement>()
          .where((element) => const {
                'srgbClr',
                'schemeClr',
                'sysClr',
                'prstClr',
                'scrgbClr',
                'hslClr'
              }.contains(element.localName))
          .toList()) {
        color.remove();
      }
      final color = replacement.children.whereType<XmlElement>().single;
      color.remove();
      existing.children.add(color);
    }
  }

  void _applyOutline(
      XmlElement node, SlideElement content, SlideElement? original) {
    final outline = switch (content) {
      ShapeElement(:final outline) => outline,
      ImageElement(:final outline) => outline,
      _ => null,
    };
    final previous = switch (original) {
      ShapeElement(:final outline) => outline,
      ImageElement(:final outline) => outline,
      _ => null,
    };
    if (outline == null) return;
    if (original != null &&
        jsonEncode(encodeNative(outline)) ==
            jsonEncode(encodeNative(previous))) {
      return;
    }
    final spPr = node.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'spPr')
        .firstOrNull;
    if (spPr == null) return;
    var line = spPr.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'ln')
        .firstOrNull;
    if (line == null) {
      line = XmlDocument.parse(
        '<a:ln xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"/>',
      ).rootElement;
      line.remove();
      final before = spPr.children.indexWhere((element) =>
          element is XmlElement &&
          const {'effectLst', 'effectDag', 'scene3d', 'sp3d', 'extLst'}
              .contains(element.localName));
      spPr.children.insert(before < 0 ? spPr.children.length : before, line);
    }
    line.setAttribute('w', '${(outline.widthPt * 12700).round()}');
    if (previous == null || previous.color != outline.color) {
      for (final fill in line.children
          .whereType<XmlElement>()
          .where((element) => const {
                'noFill',
                'solidFill',
                'gradFill',
                'pattFill',
                'grpFill',
              }.contains(element.localName))
          .toList()) {
        fill.remove();
      }
      final color = outline.color;
      if (color != null) {
        final fill = XmlDocument.parse(
          '<a:solidFill xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
          '<a:srgbClr val="${_rgb(color)}"/></a:solidFill>',
        ).rootElement;
        fill.remove();
        final before = line.children.indexWhere((element) =>
            element is XmlElement &&
            const {
              'prstDash',
              'custDash',
              'round',
              'bevel',
              'miter',
              'headEnd',
              'tailEnd',
              'extLst'
            }.contains(element.localName));
        line.children.insert(before < 0 ? line.children.length : before, fill);
      }
    }
    if (previous == null || previous.dash != outline.dash) {
      for (final dash in line.children
          .whereType<XmlElement>()
          .where((element) =>
              const {'prstDash', 'custDash'}.contains(element.localName))
          .toList()) {
        dash.remove();
      }
      if (outline.dash != 'solid') {
        final dash = XmlDocument.parse(
          '<a:prstDash xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
          'val="${_escape(outline.dash)}"/>',
        ).rootElement;
        dash.remove();
        final before = line.children.indexWhere((element) =>
            element is XmlElement &&
            const {'round', 'bevel', 'miter', 'headEnd', 'tailEnd', 'extLst'}
                .contains(element.localName));
        line.children.insert(before < 0 ? line.children.length : before, dash);
      }
    }
    void updateEnd(String localName, LineEnd? oldEnd, LineEnd? newEnd) {
      if (newEnd == null ||
          (oldEnd?.type == newEnd.type &&
              oldEnd?.width == newEnd.width &&
              oldEnd?.length == newEnd.length)) {
        return;
      }
      var node = line!.children
          .whereType<XmlElement>()
          .where((element) => element.localName == localName)
          .firstOrNull;
      if (node == null) {
        node = XmlDocument.parse(
          '<a:$localName xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"/>',
        ).rootElement;
        node.remove();
        final before = line.children.indexWhere((element) =>
            element is XmlElement &&
            (localName == 'headEnd'
                    ? const {'tailEnd', 'extLst'}
                    : const {'extLst'})
                .contains(element.localName));
        line.children.insert(before < 0 ? line.children.length : before, node);
      }
      node.setAttribute('type', newEnd.type);
      node.setAttribute('w', newEnd.width);
      node.setAttribute('len', newEnd.length);
    }

    updateEnd('headEnd', previous?.headEnd, outline.headEnd);
    updateEnd('tailEnd', previous?.tailEnd, outline.tailEnd);
  }

  void _applyContent(XmlElement node, SlideElement content,
      {SlideElement? originalContent}) {
    final description = switch (content) {
      ShapeElement(:final altText) => altText,
      ImageElement(:final altText) => altText,
      _ => null,
    };
    if (description != null) {
      final descriptions = _descendants(node, 'cNvPr');
      if (descriptions.isNotEmpty) {
        descriptions.first.setAttribute('descr', description);
      }
    }
    if (content is! ShapeElement) return;
    if (originalContent is ShapeElement &&
        _sameTextRuns(originalContent.paragraphs, content.paragraphs)) {
      return;
    }
    var body = _descendants(node, 'txBody').firstOrNull;
    if (body != null &&
        originalContent is ShapeElement &&
        _patchRuns(body, originalContent.paragraphs, content.paragraphs)) {
      return;
    }
    if (body == null) {
      body = XmlDocument.parse(
        '<p:txBody xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:bodyPr/><a:lstStyle/></p:txBody>',
      ).rootElement;
      body.remove();
      node.children.add(body);
    }
    for (final paragraph in body.children
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'p')
        .toList()) {
      paragraph.remove();
    }
    for (final paragraph in content.paragraphs) {
      final fragment = XmlDocument.parse(
        '<root xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">${_paragraphXml(paragraph)}</root>',
      );
      final element = fragment.rootElement.childElements.single;
      element.remove();
      body.children.add(element);
    }
  }

  void _applyTableContent(
      XmlElement node, SlideElement content, SlideElement? original) {
    if (content is! TableElement || original is! TableElement) return;
    final table = _descendants(node, 'tbl').firstOrNull;
    if (table == null) {
      throw const FormatException('Tabela nativa ausente no PPTX.');
    }
    final baseline = _applyTableStructureEdits(table, original, content);
    final xmlRows = table.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'tr')
        .toList();
    if (baseline.rows.length != content.rows.length ||
        xmlRows.length != content.rows.length) {
      throw const FormatException('Estrutura de linhas da tabela divergente.');
    }
    for (var row = 0; row < content.rows.length; row++) {
      final xmlCells = xmlRows[row]
          .children
          .whereType<XmlElement>()
          .where((element) => element.localName == 'tc')
          .toList();
      final oldCells = baseline.rows[row].cells;
      final nextCells = content.rows[row].cells;
      if (oldCells.length != nextCells.length ||
          xmlCells.length != nextCells.length) {
        throw const FormatException(
            'Estrutura de células da tabela divergente.');
      }
      for (var cell = 0; cell < nextCells.length; cell++) {
        _applyTableCellMerge(xmlCells[cell], nextCells[cell], oldCells[cell]);
        _applyTableCellFill(xmlCells[cell], nextCells[cell], oldCells[cell]);
        final oldParagraphs = oldCells[cell].paragraphs;
        final nextParagraphs = nextCells[cell].paragraphs;
        final oldEmpty = oldParagraphs.every((p) => p.runs.isEmpty);
        final addedToEmpty = oldEmpty &&
            nextParagraphs.length == 1 &&
            nextParagraphs.single.runs.length == 1;
        var body = xmlCells[cell]
            .children
            .whereType<XmlElement>()
            .where((element) => element.localName == 'txBody')
            .firstOrNull;
        if (body == null && addedToEmpty) {
          body = XmlDocument.parse(
                  '<a:txBody xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:bodyPr/><a:lstStyle/></a:txBody>')
              .rootElement;
          body.remove();
          xmlCells[cell].children.insert(0, body);
        }
        if (body == null) {
          if (nextParagraphs.any((p) => p.runs.isNotEmpty)) {
            throw const FormatException('Texto nativo da célula ausente.');
          }
          continue;
        }
        if (addedToEmpty) {
          for (final paragraph in body.children
              .whereType<XmlElement>()
              .where((element) => element.localName == 'p')
              .toList()) {
            paragraph.remove();
          }
          final fragment = XmlDocument.parse(
              '<root xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">${_paragraphXml(nextParagraphs.single)}</root>');
          final paragraph = fragment.rootElement.childElements.single;
          paragraph.remove();
          body.children.add(paragraph);
          continue;
        }
        if (_patchRuns(body, oldParagraphs, nextParagraphs)) {
          continue;
        }
        for (var p = 0;
            p < oldParagraphs.length && p < nextParagraphs.length;
            p++) {
          final oldRuns = oldParagraphs[p].runs;
          final nextRuns = nextParagraphs[p].runs;
          for (var r = 0; r < oldRuns.length && r < nextRuns.length; r++) {
            if (jsonEncode(_runStyleWithoutHyperlink(oldRuns[r].props)) !=
                jsonEncode(_runStyleWithoutHyperlink(nextRuns[r].props))) {
              throw UnsupportedError(
                  'O estilo deste trecho da tabela não pode ser gravado sem alterar o conteúdo nativo.');
            }
          }
        }
        final xmlParagraphs = body.children
            .whereType<XmlElement>()
            .where((element) => element.localName == 'p')
            .toList();
        if (oldParagraphs.length != nextParagraphs.length ||
            xmlParagraphs.length != nextParagraphs.length) {
          throw const FormatException('Parágrafos da célula divergentes.');
        }
        for (var p = 0; p < nextParagraphs.length; p++) {
          final oldRuns = oldParagraphs[p].runs;
          final nextRuns = nextParagraphs[p].runs;
          if (oldRuns.length != nextRuns.length) {
            throw const FormatException('Trechos da célula divergentes.');
          }
          final xmlRuns = xmlParagraphs[p]
              .children
              .whereType<XmlElement>()
              .where((element) =>
                  const {'r', 'fld', 'br'}.contains(element.localName))
              .toList();
          if (xmlRuns.length < nextRuns.length) {
            throw const FormatException('Trechos nativos da célula ausentes.');
          }
          for (var run = 0; run < nextRuns.length; run++) {
            if (oldRuns[run].text == nextRuns[run].text) continue;
            final textNode = xmlRuns[run]
                .children
                .whereType<XmlElement>()
                .where((element) => element.localName == 't')
                .firstOrNull;
            if (textNode == null || textNode.innerText != oldRuns[run].text) {
              throw const FormatException('Texto nativo da célula divergente.');
            }
            textNode.children
              ..clear()
              ..add(XmlText(nextRuns[run].text));
            if (nextRuns[run].text.startsWith(' ') ||
                nextRuns[run].text.endsWith(' ')) {
              textNode.setAttribute('xml:space', 'preserve');
            }
          }
        }
      }
    }
  }

  void _applyTableCellMerge(
      XmlElement node, SlideTableCell content, SlideTableCell original) {
    if (content.gridSpan == original.gridSpan &&
        content.rowSpan == original.rowSpan &&
        content.hMerge == original.hMerge &&
        content.vMerge == original.vMerge) {
      return;
    }
    void span(String attribute, int value) {
      if (value > 1) {
        node.setAttribute(attribute, value.toString());
      } else {
        node.removeAttribute(attribute);
      }
    }

    void merge(String attribute, bool value) {
      if (value) {
        node.setAttribute(attribute, '1');
      } else {
        node.removeAttribute(attribute);
      }
    }

    span('gridSpan', content.gridSpan);
    span('rowSpan', content.rowSpan);
    merge('hMerge', content.hMerge);
    merge('vMerge', content.vMerge);
  }

  TableElement _applyTableStructureEdits(
      XmlElement table, TableElement original, TableElement content) {
    var baseline = original;
    for (final edit in content.structureEdits) {
      final rows = table.children
          .whereType<XmlElement>()
          .where((element) => element.localName == 'tr')
          .toList();
      if (rows.length != baseline.rows.length) {
        throw const FormatException('Linhas nativas da tabela divergentes.');
      }
      final nextRows = edit.applyToRows(baseline.rows);
      final nextWidths = edit.applyToColumns(baseline.colWidthsEmu);
      if (edit.kind == 'insertRow') {
        final template = rows[edit.index == 0 ? 0 : edit.index - 1];
        final row = XmlDocument.parse(template.toXmlString()).rootElement;
        row.remove();
        _removeClonedTableExtensions(row);
        for (final cell in row.children
            .whereType<XmlElement>()
            .where((element) => element.localName == 'tc')) {
          _clearNativeTableCellText(cell);
        }
        final position = edit.index < rows.length
            ? table.children.indexOf(rows[edit.index])
            : table.children.indexOf(rows.last) + 1;
        table.children.insert(position, row);
      } else if (edit.kind == 'deleteRow') {
        rows[edit.index].remove();
      } else if (edit.kind == 'insertColumn' || edit.kind == 'deleteColumn') {
        final grid = table.children
            .whereType<XmlElement>()
            .where((element) => element.localName == 'tblGrid')
            .firstOrNull;
        final columns = grid?.children
                .whereType<XmlElement>()
                .where((element) => element.localName == 'gridCol')
                .toList() ??
            const <XmlElement>[];
        if (grid == null || columns.length != baseline.colWidthsEmu.length) {
          throw const FormatException('Grade nativa da tabela divergente.');
        }
        if (edit.kind == 'insertColumn') {
          final template = columns[edit.index == 0 ? 0 : edit.index - 1];
          final column = XmlDocument.parse(template.toXmlString()).rootElement;
          column.remove();
          final position = edit.index < columns.length
              ? grid.children.indexOf(columns[edit.index])
              : grid.children.indexOf(columns.last) + 1;
          grid.children.insert(position, column);
        } else {
          columns[edit.index].remove();
        }
        for (final row in rows) {
          final cells = row.children
              .whereType<XmlElement>()
              .where((element) => element.localName == 'tc')
              .toList();
          if (cells.length != baseline.colWidthsEmu.length) {
            throw const FormatException(
                'Células nativas da tabela divergentes.');
          }
          if (edit.kind == 'insertColumn') {
            final template = cells[edit.index == 0 ? 0 : edit.index - 1];
            final cell = XmlDocument.parse(template.toXmlString()).rootElement;
            cell.remove();
            _removeClonedTableExtensions(cell);
            _clearNativeTableCellText(cell);
            final position = edit.index < cells.length
                ? row.children.indexOf(cells[edit.index])
                : row.children.indexOf(cells.last) + 1;
            row.children.insert(position, cell);
          } else {
            cells[edit.index].remove();
          }
        }
      }
      baseline = baseline.copyWith(rows: nextRows, colWidthsEmu: nextWidths);
    }
    return baseline;
  }

  void _removeClonedTableExtensions(XmlElement node) {
    for (final extension in node.descendants
        .whereType<XmlElement>()
        .where((element) => element.localName == 'extLst')
        .toList()) {
      extension.remove();
    }
  }

  void _clearNativeTableCellText(XmlElement cell) {
    final body = cell.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'txBody')
        .firstOrNull;
    if (body == null) return;
    final paragraphs = body.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'p')
        .toList();
    if (paragraphs.isNotEmpty) {
      for (final node in paragraphs.first.children
          .whereType<XmlElement>()
          .where(
              (element) => const {'r', 'fld', 'br'}.contains(element.localName))
          .toList()) {
        node.remove();
      }
      for (final paragraph in paragraphs.skip(1)) {
        paragraph.remove();
      }
      return;
    }
    final empty = XmlDocument.parse(
            '<a:p xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"/>')
        .rootElement;
    empty.remove();
    final ext = body.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'extLst')
        .firstOrNull;
    body.children.insert(
        ext == null ? body.children.length : body.children.indexOf(ext), empty);
  }

  void _applyTableCellFill(
      XmlElement node, SlideTableCell content, SlideTableCell original) {
    if (jsonEncode(encodeNative(content.fill)) ==
        jsonEncode(encodeNative(original.fill))) {
      return;
    }
    final xml = _shapeFillXml(content.fill);
    if (xml.isEmpty) {
      throw UnsupportedError('Preenchimento de célula não editável em PPTX.');
    }
    var props = node.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'tcPr')
        .firstOrNull;
    if (props == null) {
      props = XmlDocument.parse(
              '<a:tcPr xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"/>')
          .rootElement;
      props.remove();
      node.children.add(props);
    }
    for (final previous in props.children
        .whereType<XmlElement>()
        .where((element) => const {
              'noFill',
              'solidFill',
              'gradFill',
              'blipFill',
              'pattFill',
              'grpFill',
            }.contains(element.localName))
        .toList()) {
      previous.remove();
    }
    final fill = XmlDocument.parse(
            '<root xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">$xml</root>')
        .rootElement
        .childElements
        .single;
    fill.remove();
    final before = props.children.indexWhere((child) =>
        child is XmlElement &&
        const {'headers', 'extLst'}.contains(child.localName));
    props.children.insert(before < 0 ? props.children.length : before, fill);
  }

  int _applyRunHyperlinks(XmlElement node, SlideElement content,
      SlideElement? originalContent, XmlDocument rels, int nextRelationId) {
    if (content is! ShapeElement) return nextRelationId;
    final before = originalContent is ShapeElement
        ? originalContent.paragraphs
        : const <TextParagraph>[];
    final body = _descendants(node, 'txBody').firstOrNull;
    final xmlParagraphs = body?.children
            .whereType<XmlElement>()
            .where((element) => element.localName == 'p')
            .toList() ??
        const <XmlElement>[];
    for (var p = 0; p < content.paragraphs.length; p++) {
      final runs = content.paragraphs[p].runs;
      final oldRuns = p < before.length ? before[p].runs : const <TextRun>[];
      if (p >= xmlParagraphs.length) {
        if (runs.any((run) => run.props.hyperlinkTarget != null)) {
          throw const FormatException('Trechos de texto ausentes no PPTX.');
        }
        continue;
      }
      final xmlRuns = xmlParagraphs[p]
          .children
          .whereType<XmlElement>()
          .where(
              (element) => const {'r', 'fld', 'br'}.contains(element.localName))
          .toList();
      for (var r = 0; r < runs.length; r++) {
        final current = runs[r].props;
        final old = r < oldRuns.length ? oldRuns[r].props : null;
        if (old == null &&
            !current.hyperlink &&
            current.hyperlinkTarget == null) {
          continue;
        }
        if (current.hyperlink == old?.hyperlink &&
            current.hyperlinkTarget == old?.hyperlinkTarget) {
          continue;
        }
        if (r >= xmlRuns.length) {
          throw const FormatException('Trecho de texto ausente no PPTX.');
        }
        final run = xmlRuns[r];
        var props = run.children
            .whereType<XmlElement>()
            .where((element) => element.localName == 'rPr')
            .firstOrNull;
        if (props == null) {
          props = XmlDocument.parse(
                  '<a:rPr xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"/>')
              .rootElement;
          props.remove();
          run.children.insert(0, props);
        }
        for (final link in props.children
            .whereType<XmlElement>()
            .where((element) => element.localName == 'hlinkClick')
            .toList()) {
          link.remove();
        }
        final target = current.hyperlinkTarget;
        if (target == null || target.isEmpty) continue;
        final id = 'rId${nextRelationId++}';
        final relation = XmlDocument.parse(
                '<Relationship xmlns="http://schemas.openxmlformats.org/package/2006/relationships" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" TargetMode="External"/>')
            .rootElement;
        relation.remove();
        relation.setAttribute('Id', id);
        relation.setAttribute('Target', target);
        rels.rootElement.children.add(relation);
        final link = XmlDocument.parse(
                '<a:hlinkClick xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"/>')
            .rootElement;
        link.remove();
        link.setAttribute('r:id', id);
        props.children.add(link);
      }
    }
    return nextRelationId;
  }

  bool _sameTextRuns(List<TextParagraph> before, List<TextParagraph> after) {
    if (before.length != after.length) return false;
    for (var index = 0; index < before.length; index++) {
      final beforeRuns = before[index].runs;
      final afterRuns = after[index].runs;
      if (beforeRuns.length != afterRuns.length ||
          jsonEncode(encodeNative(before[index].endProps)) !=
              jsonEncode(encodeNative(after[index].endProps))) {
        return false;
      }
      for (var r = 0; r < beforeRuns.length; r++) {
        if (beforeRuns[r].text != afterRuns[r].text ||
            jsonEncode(_runStyleWithoutHyperlink(beforeRuns[r].props)) !=
                jsonEncode(_runStyleWithoutHyperlink(afterRuns[r].props))) {
          return false;
        }
      }
    }
    return true;
  }

  Map<String, Object?> _runStyleWithoutHyperlink(RunProperties props) =>
      Map<String, Object?>.from(encodeNative(props) as Map<String, Object?>)
        ..remove('hyperlink')
        ..remove('hyperlinkTarget');

  bool _paragraphLayoutEqual(
          ParagraphProperties current, ParagraphProperties old) =>
      current.alignment == old.alignment &&
      current.distributed == old.distributed &&
      current.level == old.level &&
      current.marLeftEmu == old.marLeftEmu &&
      current.indentEmu == old.indentEmu &&
      current.spaceBeforePt == old.spaceBeforePt &&
      current.spaceBeforePct == old.spaceBeforePct &&
      current.spaceAfterPt == old.spaceAfterPt &&
      current.spaceAfterPct == old.spaceAfterPct &&
      current.lineSpacingPt == old.lineSpacingPt &&
      current.lineSpacingPct == old.lineSpacingPct &&
      jsonEncode(encodeNative(current.bullet)) ==
          jsonEncode(encodeNative(old.bullet));

  void _applyTextLayout(
      XmlElement node, SlideElement content, SlideElement? original) {
    if (content is! ShapeElement) return;
    final before = original is ShapeElement ? original : null;
    if (before != null &&
        content.bodyProps.vertAlign == before.bodyProps.vertAlign &&
        content.bodyProps.vert == before.bodyProps.vert &&
        content.bodyProps.wordWrap == before.bodyProps.wordWrap &&
        content.bodyProps.insetLeftEmu == before.bodyProps.insetLeftEmu &&
        content.bodyProps.insetRightEmu == before.bodyProps.insetRightEmu &&
        content.bodyProps.insetTopEmu == before.bodyProps.insetTopEmu &&
        content.bodyProps.insetBottomEmu == before.bodyProps.insetBottomEmu &&
        content.paragraphs.length == before.paragraphs.length &&
        List.generate(content.paragraphs.length, (index) => index).every(
            (index) => _paragraphLayoutEqual(content.paragraphs[index].props,
                before.paragraphs[index].props))) {
      return;
    }
    final body = _descendants(node, 'txBody').firstOrNull;
    if (body == null) return;
    var bodyPr = body.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'bodyPr')
        .firstOrNull;
    if (bodyPr == null) {
      bodyPr = XmlDocument.parse(
        '<a:bodyPr xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"/>',
      ).rootElement;
      bodyPr.remove();
      body.children.insert(0, bodyPr);
    }
    final props = content.bodyProps;
    final previous = before?.bodyProps;
    if (previous == null || props.vertAlign != previous.vertAlign) {
      bodyPr.setAttribute(
          'anchor',
          switch (props.vertAlign) {
            VerticalAlignment.top => 't',
            VerticalAlignment.middle => 'ctr',
            VerticalAlignment.bottom => 'b',
          });
    }
    if (previous == null || props.vert != previous.vert) {
      bodyPr.setAttribute('vert', props.vert);
    }
    if (previous == null || props.wordWrap != previous.wordWrap) {
      bodyPr.setAttribute('wrap', props.wordWrap ? 'square' : 'none');
    }
    for (final (name, current, old) in [
      ('lIns', props.insetLeftEmu, previous?.insetLeftEmu),
      ('rIns', props.insetRightEmu, previous?.insetRightEmu),
      ('tIns', props.insetTopEmu, previous?.insetTopEmu),
      ('bIns', props.insetBottomEmu, previous?.insetBottomEmu),
    ]) {
      if (old == null || current != old) {
        bodyPr.setAttribute(name, '${current.round()}');
      }
    }
    final paragraphs = body.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'p')
        .toList();
    for (var index = 0;
        index < content.paragraphs.length && index < paragraphs.length;
        index++) {
      final current = content.paragraphs[index].props;
      final old = index < (before?.paragraphs.length ?? 0)
          ? before!.paragraphs[index].props
          : null;
      if (old != null && _paragraphLayoutEqual(current, old)) {
        continue;
      }
      var pPr = paragraphs[index]
          .children
          .whereType<XmlElement>()
          .where((element) => element.localName == 'pPr')
          .firstOrNull;
      if (pPr == null) {
        pPr = XmlDocument.parse(
          '<a:pPr xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"/>',
        ).rootElement;
        pPr.remove();
        paragraphs[index].children.insert(0, pPr);
      }
      if (old == null ||
          current.alignment != old.alignment ||
          current.distributed != old.distributed) {
        pPr.setAttribute('algn', _alignmentToken(current));
      }
      if (old == null || current.level != old.level) {
        pPr.setAttribute('lvl', '${current.level}');
      }
      for (final (name, value, previous) in [
        ('marL', current.marLeftEmu, old?.marLeftEmu),
        ('indent', current.indentEmu, old?.indentEmu),
      ]) {
        if (value != null && value != previous) {
          pPr.setAttribute(name, '${value.round()}');
        }
      }
      for (final (tag, pt, pct, oldPt, oldPct) in [
        (
          'lnSpc',
          current.lineSpacingPt,
          current.lineSpacingPct,
          old?.lineSpacingPt,
          old?.lineSpacingPct
        ),
        (
          'spcBef',
          current.spaceBeforePt,
          current.spaceBeforePct,
          old?.spaceBeforePt,
          old?.spaceBeforePct
        ),
        (
          'spcAft',
          current.spaceAfterPt,
          current.spaceAfterPct,
          old?.spaceAfterPt,
          old?.spaceAfterPct
        ),
      ]) {
        if (pt != oldPt || pct != oldPct) {
          _replaceParagraphChild(pPr, tag, _spacingXml(tag, pt, pct));
        }
      }
      if (old == null ||
          jsonEncode(encodeNative(current.bullet)) !=
              jsonEncode(encodeNative(old.bullet))) {
        for (final child in pPr.children
            .whereType<XmlElement>()
            .where((element) => const {
                  'buNone',
                  'buAutoNum',
                  'buChar',
                  'buBlip',
                  'buClr',
                  'buClrTx',
                  'buSzTx',
                  'buSzPct',
                  'buSzPts',
                  'buFontTx',
                  'buFont',
                }.contains(element.localName))
            .toList()) {
          child.remove();
        }
        final fragment = XmlDocument.parse(
          '<root xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">${_bulletXml(current.bullet)}</root>',
        );
        for (final child in fragment.rootElement.childElements.toList()) {
          child.remove();
          _insertParagraphChild(pPr, child);
        }
      }
    }
  }

  void _replaceParagraphChild(XmlElement parent, String tag, String xml) {
    for (final element in parent.children
        .whereType<XmlElement>()
        .where((element) => element.localName == tag)
        .toList()) {
      element.remove();
    }
    if (xml.isEmpty) return;
    final element = XmlDocument.parse(
      '<root xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">$xml</root>',
    ).rootElement.childElements.single;
    element.remove();
    _insertParagraphChild(parent, element);
  }

  void _insertParagraphChild(XmlElement parent, XmlElement child) {
    const ranks = {
      'lnSpc': 10,
      'spcBef': 20,
      'spcAft': 30,
      'buClrTx': 40,
      'buClr': 41,
      'buSzTx': 50,
      'buSzPct': 51,
      'buSzPts': 52,
      'buFontTx': 60,
      'buFont': 61,
      'buNone': 70,
      'buAutoNum': 71,
      'buChar': 72,
      'buBlip': 73,
      'tabLst': 80,
      'defRPr': 90,
      'extLst': 100,
    };
    final rank = ranks[child.localName] ?? 100;
    final before = parent.children.indexWhere(
        (node) => node is XmlElement && (ranks[node.localName] ?? 100) > rank);
    parent.children.insert(before < 0 ? parent.children.length : before, child);
  }

  bool _patchRuns(
      XmlElement body, List<TextParagraph> before, List<TextParagraph> after) {
    final xmlParagraphs = body.children
        .whereType<XmlElement>()
        .where((element) => element.localName == 'p')
        .toList();
    if (before.length != after.length ||
        before.length != xmlParagraphs.length) {
      return false;
    }
    final xmlRuns = <List<XmlElement>>[];
    for (var p = 0; p < before.length; p++) {
      if (jsonEncode(encodeNative(before[p].endProps)) !=
              jsonEncode(encodeNative(after[p].endProps)) ||
          before[p].runs.length != after[p].runs.length) {
        return false;
      }
      final runs = xmlParagraphs[p]
          .children
          .whereType<XmlElement>()
          .where(
              (element) => const {'r', 'fld', 'br'}.contains(element.localName))
          .toList();
      if (runs.length != before[p].runs.length) return false;
      for (var r = 0; r < runs.length; r++) {
        final old = before[p].runs[r];
        final next = after[p].runs[r];
        final xmlText = runs[r].localName == 'br'
            ? '\n'
            : runs[r]
                .children
                .whereType<XmlElement>()
                .where((element) => element.localName == 't')
                .firstOrNull
                ?.innerText;
        if (xmlText != old.text ||
            (runs[r].localName == 'br' && next.text != '\n')) {
          return false;
        }
        final oldOther = Map<String, Object?>.from(
            encodeNative(old.props) as Map<String, Object?>)
          ..remove('fontSizePt')
          ..remove('bold')
          ..remove('color')
          ..remove('italic')
          ..remove('underline')
          ..remove('underlineStyle')
          ..remove('strikethrough')
          ..remove('doubleStrikethrough')
          ..remove('fontFamily')
          ..remove('hyperlink')
          ..remove('hyperlinkTarget');
        final nextOther = Map<String, Object?>.from(
            encodeNative(next.props) as Map<String, Object?>)
          ..remove('fontSizePt')
          ..remove('bold')
          ..remove('color')
          ..remove('italic')
          ..remove('underline')
          ..remove('underlineStyle')
          ..remove('strikethrough')
          ..remove('doubleStrikethrough')
          ..remove('fontFamily')
          ..remove('hyperlink')
          ..remove('hyperlinkTarget');
        if (jsonEncode(oldOther) != jsonEncode(nextOther)) return false;
      }
      xmlRuns.add(runs);
    }
    for (var p = 0; p < before.length; p++) {
      for (var r = 0; r < before[p].runs.length; r++) {
        final old = before[p].runs[r].props;
        final next = after[p].runs[r].props;
        final oldText = before[p].runs[r].text;
        final nextText = after[p].runs[r].text;
        if (oldText != nextText) {
          final t = xmlRuns[p][r]
              .children
              .whereType<XmlElement>()
              .where((element) => element.localName == 't')
              .first;
          t.children
            ..clear()
            ..add(XmlText(nextText));
          if (nextText.startsWith(' ') || nextText.endsWith(' ')) {
            t.setAttribute('xml:space', 'preserve');
          }
        }
        if (old.fontSizePt == next.fontSizePt &&
            old.bold == next.bold &&
            old.color == next.color &&
            old.italic == next.italic &&
            old.underline == next.underline &&
            old.underlineStyle == next.underlineStyle &&
            old.strikethrough == next.strikethrough &&
            old.doubleStrikethrough == next.doubleStrikethrough &&
            old.fontFamily == next.fontFamily) {
          continue;
        }
        final run = xmlRuns[p][r];
        var rPr = run.children
            .whereType<XmlElement>()
            .where((element) => element.localName == 'rPr')
            .firstOrNull;
        if (rPr == null) {
          rPr = XmlDocument.parse(
            '<a:rPr xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"/>',
          ).rootElement;
          rPr.remove();
          run.children.insert(0, rPr);
        }
        if (old.fontSizePt != next.fontSizePt) {
          if (next.fontSizePt == null) {
            rPr.removeAttribute('sz');
          } else {
            rPr.setAttribute('sz', '${(next.fontSizePt! * 100).round()}');
          }
        }
        if (old.bold != next.bold) {
          rPr.setAttribute('b', next.bold ? '1' : '0');
        }
        if (old.italic != next.italic) {
          rPr.setAttribute('i', next.italic ? '1' : '0');
        }
        if (old.underline != next.underline ||
            old.underlineStyle != next.underlineStyle) {
          rPr.setAttribute(
              'u', next.underline ? next.underlineStyle ?? 'sng' : 'none');
        }
        if (old.strikethrough != next.strikethrough ||
            old.doubleStrikethrough != next.doubleStrikethrough) {
          rPr.setAttribute(
              'strike',
              next.strikethrough
                  ? (next.doubleStrikethrough ? 'dblStrike' : 'sngStrike')
                  : 'noStrike');
        }
        if (old.fontFamily != next.fontFamily) {
          final latin = rPr.children
              .whereType<XmlElement>()
              .where((element) => element.localName == 'latin')
              .firstOrNull;
          if (next.fontFamily == null) {
            latin?.remove();
          } else if (latin != null) {
            latin.setAttribute('typeface', next.fontFamily!);
          } else {
            final font = XmlDocument.parse(
              '<a:latin xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
              'typeface="${_escape(next.fontFamily!)}"/>',
            ).rootElement;
            font.remove();
            final before = rPr.children.indexWhere((element) =>
                element is XmlElement &&
                const {
                  'ea',
                  'cs',
                  'sym',
                  'hlinkClick',
                  'hlinkMouseOver',
                  'rtl',
                  'extLst'
                }.contains(element.localName));
            rPr.children
                .insert(before < 0 ? rPr.children.length : before, font);
          }
        }
        if (old.color != next.color) {
          for (final fill in rPr.children
              .whereType<XmlElement>()
              .where((element) => const {
                    'noFill',
                    'solidFill',
                    'gradFill',
                    'blipFill',
                    'pattFill',
                    'grpFill',
                  }.contains(element.localName))
              .toList()) {
            fill.remove();
          }
          if (next.color != null) {
            final fill = XmlDocument.parse(
              '<a:solidFill xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
              '<a:srgbClr val="${_rgb(next.color!)}"/></a:solidFill>',
            ).rootElement;
            fill.remove();
            final before = rPr.children.indexWhere((element) =>
                element is XmlElement &&
                const {
                  'effectLst',
                  'effectDag',
                  'highlight',
                  'uLnTx',
                  'uLn',
                  'uFillTx',
                  'uFill',
                  'latin',
                  'ea',
                  'cs',
                  'sym',
                  'hlinkClick',
                  'hlinkMouseOver',
                  'rtl',
                  'extLst',
                }.contains(element.localName));
            rPr.children
                .insert(before < 0 ? rPr.children.length : before, fill);
          }
        }
      }
    }
    return true;
  }

  List<XmlElement> _descendants(XmlNode node, String localName) =>
      node.descendants
          .whereType<XmlElement>()
          .where((element) => element.name.local == localName)
          .toList(growable: false);
}
