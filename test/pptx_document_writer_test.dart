import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart' show Color, TextAlign;
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_marker.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_definition.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_metadata_part.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_output_validator.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/project_codec.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/interactive_activity.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_metadata_store.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/python_activity.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/python_slide_preview.dart';
import 'package:xml/xml.dart';
import 'dashboard_package_test.dart' show makePackage;

void main() {
  test('LasecSimul simulation packages are refused while suspended', () async {
    final original = _pptx();
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(PptxParser().parse(original)),
    );
    addTearDown(bus.dispose);
    for (final fixture in [
      'lasecsimul-core-dashboard',
      'calculus-lab-tank-process',
    ]) {
      final result = PresentationTools(bus).call('dashboard.import', {
        'slideId': bus.document.slides.single.id,
        'base64': base64Encode(await File(
                'integration_test/fixtures/$fixture.lazecdashboard')
            .readAsBytes()),
      });
      expect(result['ok'], isFalse, reason: fixture);
      expect('$result', contains('simulação do LasecSimul está desativada'));
    }
    expect(bus.document.metadata.activities, isEmpty);
  });

  test(
      'imports a Flutter WASM web package and preserves it through PPTX round trip',
      () async {
    final original = _pptx();
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(PptxParser().parse(original)),
    );
    addTearDown(bus.dispose);
    final slideId = bus.document.slides.single.id;
    final packageBytes = await File(
            'integration_test/fixtures/parabola-wasm.lazecdashboard')
        .readAsBytes();
    final result = PresentationTools(bus).call('dashboard.import', {
      'slideId': slideId,
      'base64': base64Encode(packageBytes),
    });
    expect(result['ok'], isTrue, reason: '$result');
    final repeated = PresentationTools(bus).call('dashboard.import', {
      'slideId': slideId,
      'base64': base64Encode(packageBytes),
    });
    expect(repeated['ok'], isTrue, reason: '$repeated');
    expect(bus.document.metadata.activities.single.type, 'dashboard');
    expect(
      bus.document.slides.single.layers
          .where((layer) =>
              layer.content is ImageElement &&
              (layer.content as ImageElement)
                      .altText
                      ?.startsWith('LazecDashboardPreview:') ==
                  true)
          .length,
      1,
    );

    final output = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PresentationDocument.fromPresentation(
      PptxParser().parse(output),
    );
    final activity = reopened.metadata.activities.single;
    final hash = activity.data['sha256'] as String;
    final fallback = reopened.slides.single.layers
        .where((layer) =>
            layer.content is ImageElement &&
            (layer.content as ImageElement)
                    .altText
                    ?.startsWith('LazecDashboardPreview:${activity.id}:') ==
                true)
        .single;

    expect(activity.slideId, slideId);
    expect(activity.data['packageId'], 'parabola-wasm');
    expect(reopened.source.lazecResources[hash], packageBytes);
    final storedPackage =
        DashboardPackage.decode(reopened.source.lazecResources[hash]!);
    expect(storedPackage.name, 'Parábola (Flutter WASM)');
    expect(storedPackage.allowsWebAssembly, isTrue);
    expect(storedPackage.readFile('main.dart.wasm'), isNotNull);
    expect(fallback.content, isA<ImageElement>());
    expect((fallback.content as ImageElement).mimeType, 'image/png');
    expect((fallback.content as ImageElement).imageBytes, isNotNull);
  });

  test('updating a dashboard preserves its activity and prunes old package',
      () async {
    final original = _pptx();
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(PptxParser().parse(original)),
    );
    addTearDown(bus.dispose);
    final slideId = bus.document.slides.single.id;
    final tools = PresentationTools(bus);
    final first = makePackage(packageId: 'dashboard-old', offline: true);
    final second = makePackage(packageId: 'dashboard-new', offline: true);
    final imported = tools.call('dashboard.import', {
      'slideId': slideId,
      'base64': base64Encode(first),
    });
    expect(imported['ok'], isTrue, reason: '$imported');
    final activityId = imported['activityId'];
    final oldHash = sha256.convert(first).toString();
    final updated = tools.call('dashboard.import', {
      'slideId': slideId,
      'base64': base64Encode(second),
      'replaceActivityId': activityId,
    });
    expect(updated['ok'], isTrue, reason: '$updated');
    expect(updated['activityId'], activityId);
    expect(bus.document.metadata.activities, hasLength(1));
    expect(bus.document.metadata.activities.single.id, activityId);
    expect(bus.document.metadata.activities.single.data['packageId'],
        'dashboard-new');
    expect(bus.document.dashboardPackages.containsKey(oldHash), isFalse);
    expect(bus.document.dashboardPackages, hasLength(1));
    expect(
        bus.document.slides.single.layers.where((layer) =>
            layer.content is ImageElement &&
            (layer.content as ImageElement)
                    .altText
                    ?.startsWith('LazecDashboardPreview:$activityId:') ==
                true),
        hasLength(1));
    bus.execute(
        PresentationCommand('activity.remove', {'activityId': activityId}));
    expect(bus.document.metadata.activities, isEmpty);
    expect(bus.document.dashboardPackages, isEmpty);
    expect(
        bus.document.slides.single.layers.where((layer) =>
            layer.content is ImageElement &&
            (layer.content as ImageElement)
                    .altText
                    ?.startsWith('LazecDashboardPreview:') ==
                true),
        isEmpty);
  });

  test(
      'duplicating a dashboard creates independent activity and cleans last use',
      () async {
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(PptxParser().parse(_pptx())),
    );
    addTearDown(bus.dispose);
    final originalSlideId = bus.document.slides.single.id;
    final bytes = makePackage(packageId: 'shared-dashboard', offline: true);
    final imported = PresentationTools(bus).call('dashboard.import', {
      'slideId': originalSlideId,
      'base64': base64Encode(bytes),
    });
    expect(imported['ok'], isTrue, reason: '$imported');
    bus.execute(PresentationCommand(
        'presentation.duplicateSlide', {'slideId': originalSlideId}));

    expect(bus.document.slides, hasLength(2));
    expect(bus.document.metadata.activities, hasLength(2));
    expect(bus.document.metadata.activities[0].id,
        isNot(bus.document.metadata.activities[1].id));
    expect(bus.document.dashboardPackages, hasLength(1));
    for (final activity in bus.document.metadata.activities) {
      expect(
          bus.document.slides
              .singleWhere((slide) => slide.id == activity.slideId)
              .layers
              .where((layer) =>
                  layer.content is ImageElement &&
                  (layer.content as ImageElement).altText?.startsWith(
                          'LazecDashboardPreview:${activity.id}:') ==
                      true),
          hasLength(1));
    }

    final duplicatedSlideId = bus.document.slides.last.id;
    bus.execute(PresentationCommand(
        'presentation.deleteSlide', {'slideId': duplicatedSlideId}));
    expect(bus.document.metadata.activities, hasLength(1));
    expect(bus.document.dashboardPackages, hasLength(1));
    bus.execute(PresentationCommand('activity.remove', {
      'activityId': bus.document.metadata.activities.single.id,
    }));
    expect(bus.document.dashboardPackages, isEmpty);
  });

  test('persists Python source inside PPTX metadata without executing it', () {
    final original = _pptx();
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(PptxParser().parse(original)),
    );
    addTearDown(bus.dispose);
    final slideId = bus.document.slides.single.id;
    final result = PresentationTools(bus).call('activity.upsert', {
      'slideId': slideId,
      'type': 'python',
      'schemaVersion': 1,
      'data': {'code': 'print("run only after explicit approval")'},
    });
    expect(result['ok'], isTrue, reason: '$result');

    final output = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PresentationDocument.fromPresentation(
      PptxParser().parse(output),
    );

    expect(reopened.metadata.activities, hasLength(1));
    expect(reopened.metadata.activities.single.type, 'python');
    expect(reopened.metadata.activities.single.data['code'],
        'print("run only after explicit approval")');
  });

  test(
      'python.insert creates a Python slide with activity and native preview '
      'that survives a PPTX round trip', () {
    final original = _pptx();
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(PptxParser().parse(original)),
    );
    addTearDown(bus.dispose);
    final firstSlide = bus.document.slides.single.id;
    final result =
        PresentationTools(bus).call('python.insert', {'index': 1});
    expect(result['ok'], isTrue, reason: '$result');
    expect(result['type'], 'python');
    expect(bus.document.slides, hasLength(2));
    expect(bus.document.slides.first.id, firstSlide);
    final slide = bus.document.slides[1];
    expect(slide.id, result['slideId']);
    final activity = bus.document.metadata.activities.single;
    expect(activity.id, result['activityId']);
    expect(activity.slideId, slide.id);
    expect(activity.data['code'], PythonActivity.starterCode);
    final preview = slide.layers.single;
    expect(preview.locked, isTrue);
    final image = preview.content as ImageElement;
    expect(PythonSlidePreview.activityIdFromAltText(image.altText), activity.id);
    final firstPreview = image.imageBytes;

    // Editing the code refreshes the native fallback of the same slide.
    final edit = PresentationTools(bus).call('activity.upsert', {
      'slideId': slide.id,
      'activityId': activity.id,
      'type': 'python',
      'schemaVersion': 1,
      'data': {'code': 'print("edited")'},
    });
    expect(edit['ok'], isTrue, reason: '$edit');
    final refreshed =
        bus.document.slides[1].layers.single.content as ImageElement;
    expect(refreshed.altText, image.altText);
    expect(refreshed.imageBytes, isNot(equals(firstPreview)));
    expect(bus.document.metadata.activities, hasLength(1));

    final output =
        PptxDocumentWriter().write(original: original, document: bus.document);
    final reopened =
        PresentationDocument.fromPresentation(PptxParser().parse(output));
    expect(reopened.slides, hasLength(2));
    final saved = reopened.metadata.activities.single;
    expect(saved.id, activity.id);
    expect(saved.slideId, reopened.slides[1].id);
    expect(saved.data['code'], 'print("edited")');
    final savedPreview = reopened.slides[1].layers
        .map((layer) => layer.content)
        .whereType<ImageElement>()
        .where((element) =>
            PythonSlidePreview.activityIdFromAltText(element.altText) ==
            saved.id);
    expect(savedPreview, hasLength(1));
    expect(savedPreview.single.imageBytes, isNotEmpty);
  });

  test('python.insert rejects an invalid position or code', () {
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(PptxParser().parse(_pptx())),
    );
    addTearDown(bus.dispose);
    expect(PresentationTools(bus).call('python.insert', {'index': 5})['ok'],
        isFalse);
    expect(
        PresentationTools(bus)
            .call('python.insert', {'index': 0, 'code': 42})['ok'],
        isFalse);
    expect(bus.document.slides, hasLength(1));
    expect(bus.document.metadata.activities, isEmpty);
  });

  test(
      'dashboard.insert adds HTML and Flutter WASM slides and refuses '
      'suspended LasecSimul packages', () async {
    final original = _pptx();
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(PptxParser().parse(original)),
    );
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    final wasm = await File(
            'integration_test/fixtures/parabola-wasm.lazecdashboard')
        .readAsBytes();
    final html = makePackage(offline: true);
    final wasmResult =
        tools.call('dashboard.insert', {'index': 1, 'base64': base64Encode(wasm)});
    expect(wasmResult['ok'], isTrue, reason: '$wasmResult');
    final htmlResult =
        tools.call('dashboard.insert', {'index': 2, 'base64': base64Encode(html)});
    expect(htmlResult['ok'], isTrue, reason: '$htmlResult');
    final simulation = await File(
            'integration_test/fixtures/lasecsimul-core-dashboard.lazecdashboard')
        .readAsBytes();
    final refused = tools.call(
        'dashboard.insert', {'index': 3, 'base64': base64Encode(simulation)});
    expect(refused['ok'], isFalse);
    expect(bus.document.slides, hasLength(3),
        reason: 'a refused package must not leave an empty slide behind');

    final output =
        PptxDocumentWriter().write(original: original, document: bus.document);
    final reopened =
        PresentationDocument.fromPresentation(PptxParser().parse(output));
    final activities = {
      for (final activity in reopened.metadata.activities)
        activity.slideId: activity
    };
    expect(activities[reopened.slides[1].id]?.data['packageId'],
        'parabola-wasm');
    expect(activities[reopened.slides[2].id]?.type, 'dashboard');
    for (final activity in activities.values) {
      final bytes =
          reopened.source.lazecResources[activity.data['sha256'] as String];
      expect(bytes, isNotNull);
      DashboardPackage.decode(bytes!);
    }
  });

  test('migrates legacy slide quizzes into persistent activity metadata', () {
    final original = _pptx();
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(PptxParser().parse(original)),
    );
    addTearDown(bus.dispose);
    bus.execute(PresentationCommand('quiz.insert', {
      'marker': const PptxQuizDefinition(
        question: 'Qual é a resposta?',
        choices: ['A', 'B', 'C', 'D'],
        correctIndex: 2,
      ).toMarker(),
      'index': 1,
    }));

    final insertedQuizSlide = bus.document.slides[1];
    final previewLayer = insertedQuizSlide.layers
        .where((layer) => layer.content is ImageElement)
        .map((layer) => layer.content as ImageElement)
        .where((image) => image.altText == 'LazecQuizPreview')
        .single;
    expect(previewLayer.mimeType, 'image/png');
    expect(previewLayer.imageBytes, isNotNull);

    final legacyPptx = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final migrated = PresentationDocument.fromPresentation(
      PptxParser().parse(legacyPptx),
    );
    final quiz = migrated.metadata.activities.single;
    final persistedPreview = migrated.slides.last.layers
        .where((layer) => layer.content is ImageElement)
        .map((layer) => layer.content as ImageElement)
        .where((image) => image.altText == 'LazecQuizPreview')
        .single;
    expect(persistedPreview.imageBytes, isNotNull);
    expect(persistedPreview.mimeType, 'image/png');

    expect(quiz.type, 'quiz');
    expect(quiz.slideId, migrated.slides.last.id);
    expect(quiz.data['question'], 'Qual é a resposta?');
    expect(quiz.data['choices'], ['A', 'B', 'C', 'D']);
    expect(quiz.data['correctIndex'], 2);
    expect(quiz.data.containsKey('studentPassword'), isFalse);

    final migratedPptx = PptxDocumentWriter().write(
      original: legacyPptx,
      document: migrated,
    );
    final reopened = PresentationDocument.fromPresentation(
      PptxParser().parse(migratedPptx),
    );
    expect(reopened.metadata.activities, hasLength(1));
    expect(reopened.metadata.activities.single.id, quiz.id);
    expect(reopened.metadata.activities.single.data['correctIndex'], 2);
  });

  test('persists activity metadata and slide identities through a PPTX reorder',
      () {
    final original = _pptxTwoSlides();
    final parser = PptxParser();
    final source = parser.parse(original);
    final document = PresentationDocument.fromPresentation(source);
    final firstSlideId = document.slides.first.id;
    final secondSlideId = document.slides.last.id;
    final packageBytes = makePackage();
    final packageHash = sha256.convert(packageBytes).toString();
    final withActivity = document
        .withDashboardPackage(packageHash, packageBytes)
        .withMetadata(PresentationMetadataStore(
          presentationId: 'presentation-roundtrip',
          activities: [
            InteractiveActivity(
              id: 'dashboard-activity-1',
              slideId: firstSlideId,
              type: 'dashboard',
              schemaVersion: 1,
              data: {'packageId': 'dashboard-1', 'sha256': packageHash},
            ),
          ],
        ));
    final reordered = withActivity.withSlides(withActivity.slides.reversed);
    final reopenedProject = PresentationProjectCodec()
        .decode(PresentationProjectCodec().encode(reordered));
    expect(reopenedProject.dashboardPackages[packageHash], packageBytes);
    expect(reopenedProject.source.lazecResources, isEmpty,
        reason:
            'runtime lookup must use the restored project package store, not the original PPTX source');

    final output = PptxDocumentWriter().write(
      original: original,
      document: reordered,
    );
    final reparsed = PresentationDocument.fromPresentation(
      PptxParser().parse(output),
    );
    final archive = ZipDecoder().decodeBytes(output, verify: true);
    final relationships = utf8.decode(archive.files
        .singleWhere((file) => file.name == 'ppt/_rels/presentation.xml.rels')
        .content as List<int>);
    final contentTypes = utf8.decode(archive.files
        .singleWhere((file) => file.name == '[Content_Types].xml')
        .content as List<int>);

    expect(reparsed.slides.map((slide) => slide.id),
        [secondSlideId, firstSlideId]);
    expect(reparsed.metadata.presentationId, 'presentation-roundtrip');
    expect(reparsed.metadata.activities.single.slideId, firstSlideId);
    expect(relationships, contains(PptxMetadataPart.customXmlRelationshipType));
    expect(relationships, isNot(contains('urn:lazec:relationships/')));
    expect(contentTypes, contains(PptxMetadataPart.itemPropsContentType));
    expect(contentTypes, contains('ContentType="application/xml"'));
    expect(
        contentTypes, isNot(contains('application/vnd.lazec.dashboard+zip')));
    expect(
      archive.files.any((file) =>
          file.name.startsWith('customXml/item') &&
          file.name.endsWith('.xml') &&
          utf8
              .decode(file.content as List<int>, allowMalformed: true)
              .contains(PptxMetadataPart.metadataNamespace)),
      isTrue,
    );
    expect(reparsed.source.lazecResources[packageHash], packageBytes);
    expect(
        archive.files.any((file) =>
            file.name.startsWith('customXml/item') &&
            file.name.endsWith('.xml') &&
            utf8
                .decode(file.content as List<int>, allowMalformed: true)
                .contains(PptxMetadataPart.dashboardNamespace) &&
            utf8
                .decode(file.content as List<int>, allowMalformed: true)
                .contains(packageHash)),
        isTrue);
  });

  test('does not overwrite a referenced corrupt Lazec metadata part', () {
    final original = _pptx();
    final initialDocument =
        PresentationDocument.fromPresentation(PptxParser().parse(original));
    final withMetadata = PptxDocumentWriter().write(
      original: original,
      document: initialDocument,
    );
    final corrupt = _replacePart(
      withMetadata,
      'customXml/item1.xml',
      '<lz:presentationMetadata xmlns:lz="${PptxMetadataPart.metadataNamespace}" encoding="base64">not-base64%%%</lz:presentationMetadata>',
    );
    final parsed = PresentationDocument.fromPresentation(
      PptxParser().parse(corrupt),
    );

    expect(parsed.source.lazecMetadataError, isNotNull);
    expect(
      () => PptxDocumentWriter().write(original: corrupt, document: parsed),
      throwsFormatException,
    );
  });

  test('duplicates an activity with a new slide and activity identity', () {
    final original = _pptx();
    final source = PptxParser().parse(original);
    final document = PresentationDocument.fromPresentation(source);
    final originalSlideId = document.slides.single.id;
    final packageBytes = makePackage();
    final packageHash = sha256.convert(packageBytes).toString();
    final bus = PresentationCommandBus(
        document.withDashboardPackage(packageHash, packageBytes).withMetadata(
              PresentationMetadataStore(
                presentationId: 'presentation-duplicate',
                activities: [
                  InteractiveActivity(
                    id: 'dashboard-activity',
                    slideId: originalSlideId,
                    type: 'dashboard',
                    schemaVersion: 1,
                    data: {'packageId': 'dashboard-1', 'sha256': packageHash},
                  ),
                ],
              ),
            ));
    addTearDown(bus.dispose);
    bus.execute(PresentationCommand('presentation.duplicateSlide', {
      'slideId': originalSlideId,
    }));

    final output = PptxDocumentWriter().write(
      original: original,
      document: bus.document,
    );
    final reopened = PresentationDocument.fromPresentation(
      PptxParser().parse(output),
    );

    expect(reopened.slides, hasLength(2));
    expect(reopened.metadata.activities, hasLength(2));
    expect(reopened.metadata.activities.map((item) => item.id).toSet(),
        hasLength(2));
    expect(reopened.metadata.activities.map((item) => item.slideId).toSet(),
        hasLength(2));
    expect(reopened.metadata.activities.map((item) => item.data['packageId']),
        ['dashboard-1', 'dashboard-1']);
    expect(reopened.metadata.activities.map((item) => item.data['sha256']),
        [packageHash, packageHash]);
  });

  test('merges and separates native table cells across three PPTX saves', () {
    final original = _pptx();
    final creator = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    addTearDown(creator.dispose);
    final creatorTools = PresentationTools(creator);
    expect(
        creatorTools.call('table.create', {
          'slideId': creator.currentSlideId!,
          'rows': 2,
          'columns': 3,
          'x': 100,
          'y': 100,
          'width': 450,
          'height': 160,
        })['ok'],
        true);
    final createdId = creator.currentSlide!.layers.last.id;
    for (var row = 0; row < 2; row++) {
      for (var col = 0; col < 3; col++) {
        expect(
            creatorTools.call('table.fillEmptyCell', {
              'slideId': creator.currentSlideId!,
              'elementId': createdId,
              'rowIndex': row,
              'cellIndex': col,
              'text': 'R${row}C$col',
            })['ok'],
            true);
      }
    }
    final first = PptxDocumentWriter()
        .write(original: original, document: creator.document);
    final merger = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(first)));
    addTearDown(merger.dispose);
    final tools = PresentationTools(merger);
    final layer = merger.currentSlide!.layers
        .singleWhere((layer) => layer.content is TableElement);
    final target = {'slideId': merger.currentSlideId!, 'elementId': layer.id};
    expect(
        tools.call('table.mergeCells', {
          ...target,
          'rowIndex': 0,
          'cellIndex': 0,
          'rowSpan': 2,
          'columnSpan': 3,
        })['ok'],
        true);
    final merged =
        PptxDocumentWriter().write(original: first, document: merger.document);
    PptxOutputValidator().validate(merged, expectedSlides: 1);
    final parsedMerged = PptxParser().parse(merged);
    final mergedTable =
        parsedMerged.slides.single.elements.whereType<TableElement>().single;
    expect(mergedTable.rows[0].cells[0].gridSpan, 3);
    expect(mergedTable.rows[0].cells[0].rowSpan, 2);
    expect(mergedTable.rows[0].cells[1].hMerge, true);
    expect(mergedTable.rows[0].cells[1].rowSpan, 2);
    expect(mergedTable.rows[1].cells[0].vMerge, true);
    expect(mergedTable.rows[1].cells[0].gridSpan, 3);
    expect(mergedTable.rows[1].cells[1].hMerge, true);
    expect(mergedTable.rows[1].cells[1].vMerge, true);
    final separator = PresentationCommandBus(
        PresentationDocument.fromPresentation(parsedMerged));
    addTearDown(separator.dispose);
    final separatorTools = PresentationTools(separator);
    final mergedId = separator.currentSlide!.layers
        .singleWhere((layer) => layer.content is TableElement)
        .id;
    expect(
        separatorTools.call('table.unmergeCell', {
          'slideId': separator.currentSlideId!,
          'elementId': mergedId,
          'rowIndex': 0,
          'cellIndex': 0,
        })['ok'],
        true);
    final separated = PptxDocumentWriter()
        .write(original: merged, document: separator.document);
    PptxOutputValidator().validate(separated, expectedSlides: 1);
    final finalTable = PptxParser()
        .parse(separated)
        .slides
        .single
        .elements
        .whereType<TableElement>()
        .single;
    for (var row = 0; row < 2; row++) {
      for (var col = 0; col < 3; col++) {
        final cell = finalTable.rows[row].cells[col];
        expect(cell.gridSpan, 1);
        expect(cell.rowSpan, 1);
        expect(cell.hMerge, false);
        expect(cell.vMerge, false);
        expect(cell.paragraphs.single.runs.single.text, 'R${row}C$col');
      }
    }
  });

  test('inserts and deletes imported table rows without flattening cells', () {
    final original = _pptx();
    final creator = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    addTearDown(creator.dispose);
    final creatorTools = PresentationTools(creator);
    expect(
        creatorTools.call('table.create', {
          'slideId': creator.currentSlideId!,
          'rows': 2,
          'columns': 2,
          'x': 100,
          'y': 120,
          'width': 400,
          'height': 120,
        })['ok'],
        true);
    final createdId = creator.currentSlide!.layers.last.id;
    for (final (row, label) in [(0, 'Primeira'), (1, 'Segunda')]) {
      expect(
          creatorTools.call('table.fillEmptyCell', {
            'slideId': creator.currentSlideId!,
            'elementId': createdId,
            'rowIndex': row,
            'cellIndex': 0,
            'text': label,
          })['ok'],
          true);
      expect(
          creatorTools.call('table.setCellFill', {
            'slideId': creator.currentSlideId!,
            'elementId': createdId,
            'rowIndex': row,
            'cellIndex': 0,
            'color': row == 0 ? '#ABCDEF' : '#123456',
          })['ok'],
          true);
    }
    final first = PptxDocumentWriter()
        .write(original: original, document: creator.document);
    final editor = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(first)));
    addTearDown(editor.dispose);
    final tools = PresentationTools(editor);
    final layer = editor.currentSlide!.layers
        .singleWhere((item) => item.content is TableElement);
    final target = {'slideId': editor.currentSlideId!, 'elementId': layer.id};
    expect(tools.call('table.insertRow', {...target, 'index': 1})['ok'], true);
    expect(
        tools.call('table.fillEmptyCell', {
          ...target,
          'rowIndex': 1,
          'cellIndex': 0,
          'text': 'Inserida',
        })['ok'],
        true);
    expect(tools.call('table.deleteRow', {...target, 'index': 0})['ok'], true);
    expect(tools.call('table.insertRow', {...target, 'index': 2})['ok'], true);
    expect(
        tools.call('table.insertColumn', {...target, 'index': 2})['ok'], true);
    expect(
        tools.call('table.fillEmptyCell', {
          ...target,
          'rowIndex': 0,
          'cellIndex': 2,
          'text': 'Coluna',
        })['ok'],
        true);
    expect(
        tools.call('table.deleteColumn', {...target, 'index': 1})['ok'], true);
    expect(
        editor.currentSlide!.layers
            .singleWhere((item) => item.id == layer.id)
            .height,
        closeTo(180, 0.01));
    final project = PresentationProjectCodec().encode(editor.document);
    final restored = PresentationProjectCodec().decode(project);
    final restoredTable = restored.slides.single.layers
        .singleWhere((item) => item.content is TableElement)
        .content as TableElement;
    expect(restoredTable.structureEdits, hasLength(5));
    final output =
        PptxDocumentWriter().write(original: first, document: restored);
    PptxOutputValidator().validate(output, expectedSlides: 1);
    final parsed = PptxParser().parse(output);
    final table =
        parsed.slides.single.elements.whereType<TableElement>().single;
    expect(table.rows, hasLength(3));
    expect(
        table.rows[0].cells[0].paragraphs.single.runs.single.text, 'Inserida');
    expect(
        table.rows[1].cells[0].paragraphs.single.runs.single.text, 'Segunda');
    expect(table.rows[2].cells[0].paragraphs.single.runs, isEmpty);
    expect(table.rows[0].cells[1].paragraphs.single.runs.single.text, 'Coluna');
    expect((table.rows[0].cells[0].fill as SolidFill).color.toARGB32(),
        0xffabcdef);
    expect((table.rows[1].cells[0].fill as SolidFill).color.toARGB32(),
        0xff123456);
    expect(table.rows.every((row) => row.cells.length == 2), true);
  });

  test('changes one imported table cell fill and keeps adjacent native XML',
      () {
    final base = _pptx();
    const slidePath = 'ppt/slides/slide1.xml';
    final slideSource = utf8.decode(ZipDecoder()
        .decodeBytes(base)
        .files
        .singleWhere((file) => file.name == slidePath)
        .content as List<int>);
    const nativeTable =
        '''<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="7" name="Tabela"/></p:nvGraphicFramePr><p:xfrm><a:off x="100" y="200"/><a:ext cx="400" cy="100"/></p:xfrm><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl><a:tblPr/><a:tblGrid><a:gridCol w="200"/><a:gridCol w="200"/></a:tblGrid><a:tr h="100"><a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr b="1"/><a:t>Um</a:t></a:r></a:p></a:txBody><a:tcPr marL="42"><a:solidFill><a:srgbClr val="ABCDEF"/></a:solidFill></a:tcPr></a:tc><a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr i="1"/><a:t>Dois</a:t></a:r></a:p></a:txBody><a:tcPr><a:solidFill><a:srgbClr val="DDEEFF"/></a:solidFill></a:tcPr></a:tc></a:tr></a:tbl></a:graphicData></a:graphic></p:graphicFrame>''';
    final original = _replacePart(
        base,
        slidePath,
        slideSource.replaceFirst(
            RegExp(r'<p:sp>.*?</p:sp>', dotAll: true), nativeTable));
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    final target = {
      'slideId': bus.currentSlideId!,
      'elementId': bus.currentSlide!.layers.single.id,
      'rowIndex': 0,
      'cellIndex': 0,
    };
    expect(
        tools.call('table.setCellFill', {...target, 'color': '#123456'})['ok'],
        true);
    expect(
        tools.call('table.setCellFillAlpha', {...target, 'alpha': 0.5})['ok'],
        true);
    final output =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(output, expectedSlides: 1);
    final xml = XmlDocument.parse(utf8.decode(ZipDecoder()
        .decodeBytes(output)
        .files
        .singleWhere((file) => file.name == slidePath)
        .content as List<int>));
    final cells = xml.descendants
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'tc')
        .toList();
    expect(cells[0].getElement('a:tcPr')?.getAttribute('marL'), '42');
    expect(cells[0].toXmlString(), contains('val="123456"'));
    expect(cells[0].toXmlString(), contains('val="50000"'));
    expect(cells[0].toXmlString(), contains('b="1"'));
    expect(cells[1].toXmlString(), contains('val="DDEEFF"'));
    expect(cells[1].toXmlString(), contains('i="1"'));
    final parsed = PptxParser().parse(output);
    final fill = parsed.slides.single.elements
        .whereType<TableElement>()
        .single
        .rows
        .single
        .cells
        .first
        .fill as SolidFill;
    expect(fill.color.a, closeTo(0.5, 0.001));
  });

  test('creates, edits and resizes a native PPTX table across two saves', () {
    final original = _pptx();
    final bus = PresentationCommandBus(
        PresentationDocument.fromPresentation(PptxParser().parse(original)));
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    expect(
        tools.call('table.create', {
          'slideId': bus.currentSlideId!,
          'rows': 2,
          'columns': 3,
          'x': 100,
          'y': 120,
          'width': 480,
          'height': 180,
        })['ok'],
        true);
    final layer = bus.currentSlide!.layers.last;
    expect(layer.content, isA<TableElement>());
    expect(
        tools.call('table.mergeCells', {
          'slideId': bus.currentSlideId!,
          'elementId': layer.id,
          'rowIndex': 0,
          'cellIndex': 0,
          'rowSpan': 1,
          'columnSpan': 2,
        })['ok'],
        true);
    expect(
        tools.call('table.fillEmptyCell', {
          'slideId': bus.currentSlideId!,
          'elementId': layer.id,
          'rowIndex': 1,
          'cellIndex': 2,
          'text': 'Lasec',
        })['ok'],
        true);
    expect(
        tools.call('table.setCellFill', {
          'slideId': bus.currentSlideId!,
          'elementId': layer.id,
          'rowIndex': 1,
          'cellIndex': 2,
          'color': '#2468AC',
        })['ok'],
        true);
    expect(
        tools.call('table.setCellFillAlpha', {
          'slideId': bus.currentSlideId!,
          'elementId': layer.id,
          'rowIndex': 1,
          'cellIndex': 2,
          'alpha': 0.4,
        })['ok'],
        true);
    final describedCell =
        (bus.currentSlide!.layers.last.describe()['tableCells'] as List).last
            as Map;
    expect(describedCell['fillColor'], '#2468AC');
    expect(describedCell['fillAlpha'], closeTo(0.4, 0.001));
    final first =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(first, expectedSlides: 1);
    final opened = PptxParser().parse(first);
    final table =
        opened.slides.single.elements.whereType<TableElement>().single;
    expect(table.rows, hasLength(2));
    expect(table.rows.first.cells, hasLength(3));
    expect(table.rows.first.cells.first.gridSpan, 2);
    expect(table.rows.first.cells[1].hMerge, true);
    expect(
        table.rows.last.cells.last.paragraphs.single.runs.single.text, 'Lasec');
    expect((table.rows.last.cells.last.fill as SolidFill).color.a,
        closeTo(0.4, 0.001));
    expect(table.rows.first.cells.first.fill, isA<SolidFill>());
    expect(table.rows.first.cells.first.borderLeft, isNotNull);
    final reopenedBus =
        PresentationCommandBus(PresentationDocument.fromPresentation(opened));
    addTearDown(reopenedBus.dispose);
    final reopenedTools = PresentationTools(reopenedBus);
    final reopenedLayer = reopenedBus.currentSlide!.layers
        .singleWhere((item) => item.content is TableElement);
    expect(
        reopenedTools.call('element.resize', {
          'slideId': reopenedBus.currentSlideId!,
          'elementId': reopenedLayer.id,
          'width': 600,
          'height': 200,
        })['ok'],
        true);
    expect(
        reopenedTools.call('table.updateCellRun', {
          'slideId': reopenedBus.currentSlideId!,
          'elementId': reopenedLayer.id,
          'rowIndex': 1,
          'cellIndex': 2,
          'paragraphIndex': 0,
          'runIndex': 0,
          'text': 'SlideFlow',
        })['ok'],
        true);
    final second = PptxDocumentWriter()
        .write(original: first, document: reopenedBus.document);
    PptxOutputValidator().validate(second, expectedSlides: 1);
    final finalTable = PptxParser()
        .parse(second)
        .slides
        .single
        .elements
        .whereType<TableElement>()
        .single;
    expect(finalTable.rows.last.cells.last.paragraphs.single.runs.single.text,
        'SlideFlow');
    expect(opened.emuToPx(finalTable.cxEmu), closeTo(600, 0.01));
    expect(opened.emuToPx(finalTable.cyEmu), closeTo(200, 0.01));
  });

  test('groups and ungroups editable native shapes across two PPTX saves', () {
    const path = 'ppt/slides/slide1.xml';
    final base = _pptx();
    final slide = utf8.decode(ZipDecoder()
        .decodeBytes(base)
        .files
        .singleWhere((file) => file.name == path)
        .content as List<int>);
    final withSecond = slide.replaceFirst(
        '</p:spTree>',
        '<p:sp><p:nvSpPr><p:cNvPr id="8" name="Second"/></p:nvSpPr>'
            '<p:spPr><a:xfrm><a:off x="10000" y="20000"/>'
            '<a:ext cx="3000" cy="4000"/></a:xfrm></p:spPr>'
            '<p:txBody><a:p><a:r><a:t>Second</a:t></a:r></a:p></p:txBody>'
            '</p:sp></p:spTree>');
    final original = _replacePart(base, path, withSecond);
    final source = PptxParser().parse(original);
    final rotatedBus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(rotatedBus.dispose);
    final rotatedTools = PresentationTools(rotatedBus);
    final rotateMembers = rotatedBus.currentSlide!.layers;
    expect(
        rotatedTools.call('element.selectMany', {
          'elementIds': rotateMembers.map((layer) => layer.id).toList(),
        })['ok'],
        true);
    expect(rotatedTools.call('element.groupSelection', {})['ok'], true);
    expect(
        rotatedTools.call('element.rotateGroup', {
          'slideId': rotatedBus.currentSlideId!,
          'elementId': rotateMembers.first.id,
          'deltaDeg': 45,
        })['ok'],
        true);
    final pendingGroupId =
        rotatedBus.currentSlide!.layers.first.content.groupIds.single;
    expect(pendingGroupId, lessThan(0));
    expect(rotatedBus.currentSlide!.groupRotations[pendingGroupId], 45);
    rotatedBus.undo();
    expect(rotatedBus.currentSlide!.groupRotations, isEmpty);
    expect(rotatedBus.currentSlide!.layers.first.rotation,
        closeTo(rotateMembers.first.rotation, 0.0001));
    rotatedBus.redo();
    expect(rotatedBus.currentSlide!.groupRotations[pendingGroupId], 45);
    final project = PresentationProjectCodec().encode(rotatedBus.document);
    final restoredProject = PresentationProjectCodec().decode(project);
    expect(restoredProject.slides.single.groupRotations[pendingGroupId], 45);
    final deletionBus = PresentationCommandBus(restoredProject);
    addTearDown(deletionBus.dispose);
    expect(
        PresentationTools(deletionBus).call('element.delete', {
          'slideId': deletionBus.currentSlideId!,
          'elementId': deletionBus.currentSlide!.layers.first.id,
        })['ok'],
        true);
    expect(deletionBus.currentSlide!.groupRotations, isEmpty);
    expect(deletionBus.currentSlide!.layers.single.content.groupIds, isEmpty);
    expect(
        () => PresentationProjectCodec()
            .decode(PresentationProjectCodec().encode(deletionBus.document)),
        returnsNormally);
    final rotated = PptxDocumentWriter()
        .write(original: original, document: rotatedBus.document);
    PptxOutputValidator().validate(rotated, expectedSlides: 1);
    final rotatedXml = XmlDocument.parse(utf8.decode(ZipDecoder()
        .decodeBytes(rotated)
        .files
        .singleWhere((file) => file.name == path)
        .content as List<int>));
    final newGroup = rotatedXml.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'grpSp');
    final newGroupXfrm = newGroup.children
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'grpSpPr')
        .children
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'xfrm');
    expect(newGroupXfrm.getAttribute('rot'), '2700000');
    final reopenedRotated = PptxParser().parse(rotated).slides.single.elements;
    for (var i = 0; i < reopenedRotated.length; i++) {
      expect(source.emuToPx(reopenedRotated[i].xEmu),
          closeTo(rotatedBus.currentSlide!.layers[i].x, 0.01));
      expect(source.emuToPx(reopenedRotated[i].yEmu),
          closeTo(rotatedBus.currentSlide!.layers[i].y, 0.01));
      expect(reopenedRotated[i].rotationDeg ?? 0,
          closeTo(rotatedBus.currentSlide!.layers[i].rotation, 0.01));
      expect(reopenedRotated[i].groupIds.single, greaterThan(0));
    }
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    final initial = bus.currentSlide!.layers;
    expect(initial, hasLength(2));
    expect(
        tools.call('element.selectMany', {
          'elementIds': initial.map((layer) => layer.id).toList(),
        })['ok'],
        true);
    expect(tools.call('element.groupSelection', {})['ok'], true);
    final newGroupId = bus.currentSlide!.layers.first.content.groupIds.single;
    expect(newGroupId, lessThan(0));
    expect(bus.currentSlide!.layers.last.content.groupIds, [newGroupId]);
    final grouped =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(grouped, expectedSlides: 1);
    final groupedXml = XmlDocument.parse(utf8.decode(ZipDecoder()
        .decodeBytes(grouped)
        .files
        .singleWhere((file) => file.name == path)
        .content as List<int>));
    final nativeGroup = groupedXml.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'grpSp');
    expect(
        nativeGroup.children
            .whereType<XmlElement>()
            .where((element) => element.name.local == 'sp'),
        hasLength(2));
    final groupedSource = PptxParser().parse(grouped);
    final groupMembers = groupedSource.slides.single.elements;
    expect(groupMembers.map((element) => element.groupIds.single).toSet(),
        hasLength(1));
    expect(groupMembers[0].xEmu,
        closeTo(source.slides.single.elements[0].xEmu, 1));
    expect(groupMembers[1].xEmu,
        closeTo(source.slides.single.elements[1].xEmu, 1));
    final reopenedBus = PresentationCommandBus(
        PresentationDocument.fromPresentation(groupedSource));
    addTearDown(reopenedBus.dispose);
    final reopenedTools = PresentationTools(reopenedBus);
    expect(
        reopenedTools.call('element.select', {
          'elementId': reopenedBus.currentSlide!.layers.first.id,
        })['ok'],
        true);
    expect(reopenedTools.call('element.ungroupSelection', {})['ok'], true);
    expect(
        reopenedBus.currentSlide!.layers
            .every((layer) => layer.content.groupIds.isEmpty),
        true);
    final ungrouped = PptxDocumentWriter()
        .write(original: grouped, document: reopenedBus.document);
    PptxOutputValidator().validate(ungrouped, expectedSlides: 1);
    final ungroupedXml = XmlDocument.parse(utf8.decode(ZipDecoder()
        .decodeBytes(ungrouped)
        .files
        .singleWhere((file) => file.name == path)
        .content as List<int>));
    expect(
        ungroupedXml.descendants
            .whereType<XmlElement>()
            .where((element) => element.name.local == 'grpSp'),
        isEmpty);
    final ungroupedElements =
        PptxParser().parse(ungrouped).slides.single.elements;
    expect(ungroupedElements, hasLength(2));
    expect(
        ungroupedElements.every((element) => element.groupIds.isEmpty), true);
    expect(ungroupedElements[0].xEmu,
        closeTo(source.slides.single.elements[0].xEmu, 1));
    expect(ungroupedElements[1].xEmu,
        closeTo(source.slides.single.elements[1].xEmu, 1));
  });
  test('edits a grouped child by its own native ID without flattening group',
      () {
    final base = _pptx();
    const slidePath = 'ppt/slides/slide1.xml';
    final slideSource = utf8.decode(ZipDecoder()
        .decodeBytes(base)
        .files
        .singleWhere((file) => file.name == slidePath)
        .content as List<int>);
    const group =
        '''<p:grpSp><p:nvGrpSpPr><p:cNvPr id="8" name="Grupo"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="10000" y="20000"/><a:ext cx="40000" cy="30000"/><a:chOff x="0" y="0"/><a:chExt cx="20000" cy="30000"/></a:xfrm></p:grpSpPr><p:sp><p:nvSpPr><p:cNvPr id="9" name="Filho A"/></p:nvSpPr><p:spPr><a:xfrm><a:off x="1000" y="2000"/><a:ext cx="3000" cy="4000"/></a:xfrm></p:spPr><p:txBody><a:bodyPr/><a:p><a:r><a:t>Primeiro</a:t></a:r></a:p></p:txBody></p:sp><p:sp><p:nvSpPr><p:cNvPr id="10" name="Filho B"/></p:nvSpPr><p:spPr><a:xfrm><a:off x="7000" y="2000"/><a:ext cx="3000" cy="4000"/></a:xfrm></p:spPr><p:txBody><a:bodyPr/><a:p><a:r><a:t>Segundo</a:t></a:r></a:p></p:txBody></p:sp></p:grpSp>''';
    final original = _replacePart(
        base,
        slidePath,
        slideSource.replaceFirst(
            RegExp(r'<p:sp>.*?</p:sp>', dotAll: true), group));
    final source = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    final layers = bus.currentSlide!.layers;
    expect(layers.map((layer) => layer.content.shapeId), [9, 10]);
    expect(layers.map((layer) => layer.content.groupIds), [
      [8],
      [8]
    ]);
    final project = PresentationProjectCodec().encode(bus.document);
    final restored = PresentationProjectCodec().decode(project);
    expect(restored.slides.single.layers.first.content.groupIds, [8]);
    final tools = PresentationTools(bus);
    expect(
        tools.call('text.updateRun', {
          'slideId': bus.currentSlideId!,
          'elementId': layers.first.id,
          'paragraphIndex': 0,
          'runIndex': 0,
          'text': 'Editado',
        })['ok'],
        true);
    final written =
        PptxDocumentWriter().write(original: original, document: bus.document);
    final savedXml = XmlDocument.parse(utf8.decode(ZipDecoder()
        .decodeBytes(written)
        .files
        .singleWhere((file) => file.name == slidePath)
        .content as List<int>));
    final nativeGroup = savedXml.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'grpSp');
    final children = nativeGroup.children
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'sp')
        .toList();
    expect(children, hasLength(2));
    expect(children.first.innerText, contains('Editado'));
    expect(children.last.innerText, contains('Segundo'));
    final childOffset = children.first.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'off');
    expect(childOffset.getAttribute('x'), '1000');
    final reopened = PptxParser().parse(written);
    expect(reopened.slides.single.elements.first.shapeId, 9);
    expect(
        (reopened.slides.single.elements.first as ShapeElement)
            .paragraphs
            .single
            .runs
            .single
            .text,
        'Editado');
    expect(
        tools.call('element.rotateGroup', {
          'slideId': bus.currentSlideId!,
          'elementId': layers.first.id,
          'deltaDeg': 90,
        })['ok'],
        true);
    final rotatedLayers = bus.currentSlide!.layers;
    final rotated =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(rotated, expectedSlides: 1);
    final rotatedXml = XmlDocument.parse(utf8.decode(ZipDecoder()
        .decodeBytes(rotated)
        .files
        .singleWhere((file) => file.name == slidePath)
        .content as List<int>));
    final rotatedGroup = rotatedXml.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'grpSp');
    final groupXfrm = rotatedGroup.children
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'grpSpPr')
        .children
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'xfrm');
    expect(groupXfrm.getAttribute('rot'), '5400000');
    final rotatedElements = PptxParser().parse(rotated).slides.single.elements;
    for (var i = 0; i < rotatedElements.length; i++) {
      expect(source.emuToPx(rotatedElements[i].xEmu),
          closeTo(rotatedLayers[i].x, 0.01));
      expect(source.emuToPx(rotatedElements[i].yEmu),
          closeTo(rotatedLayers[i].y, 0.01));
      expect(rotatedElements[i].rotationDeg ?? 0,
          closeTo(rotatedLayers[i].rotation, 0.01));
      expect(rotatedElements[i].groupIds, [8]);
    }
    expect(
        tools.call('element.rotateGroup', {
          'slideId': bus.currentSlideId!,
          'elementId': layers.first.id,
          'deltaDeg': -30,
        })['ok'],
        true);
    final twiceRotated =
        PptxDocumentWriter().write(original: original, document: bus.document);
    final twiceXml = XmlDocument.parse(utf8.decode(ZipDecoder()
        .decodeBytes(twiceRotated)
        .files
        .singleWhere((file) => file.name == slidePath)
        .content as List<int>));
    final twiceGroup = twiceXml.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'grpSp');
    final twiceXfrm = twiceGroup.children
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'grpSpPr')
        .children
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'xfrm');
    expect(twiceXfrm.getAttribute('rot'), '3600000');
    bus.undo();
    bus.undo();
    expect(bus.currentSlide!.layers.first.rotation,
        closeTo(layers.first.rotation, 0.0001));
    final beforeFrame = bus.currentSlide!.layers;
    final left =
        beforeFrame.map((layer) => layer.x).reduce((a, b) => a < b ? a : b);
    final top =
        beforeFrame.map((layer) => layer.y).reduce((a, b) => a < b ? a : b);
    final right = beforeFrame
        .map((layer) => layer.x + layer.width)
        .reduce((a, b) => a > b ? a : b);
    final bottom = beforeFrame
        .map((layer) => layer.y + layer.height)
        .reduce((a, b) => a > b ? a : b);
    expect(
        tools.call('element.setGroupFrame', {
          'slideId': bus.currentSlideId!,
          'elementId': layers.first.id,
          'x': left + 20,
          'y': top + 10,
          'width': (right - left) * 2,
          'height': (bottom - top) * 2,
        })['ok'],
        true);
    final resized =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(resized, expectedSlides: 1);
    final resizedXml = XmlDocument.parse(utf8.decode(ZipDecoder()
        .decodeBytes(resized)
        .files
        .singleWhere((file) => file.name == slidePath)
        .content as List<int>));
    final resizedGroup = resizedXml.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'grpSp');
    final groupExt = resizedGroup.children
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'grpSpPr')
        .descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'ext');
    expect(groupExt.getAttribute('cx'), '80000');
    expect(groupExt.getAttribute('cy'), '60000');
    final resizedElements = PptxParser().parse(resized).slides.single.elements;
    expect(
        resizedElements.first.xEmu,
        closeTo(
            source.slides.single.elements.first.xEmu +
                20 * source.slideWidthEmu / source.canvasWidth,
            2));
    expect(resizedElements.first.cxEmu,
        closeTo(source.slides.single.elements.first.cxEmu * 2, 2));
    bus.undo();
    expect(bus.currentSlide!.layers.first.x, closeTo(layers.first.x, 0.0001));
    expect(
        tools.call('element.move', {
          'slideId': bus.currentSlideId!,
          'elementId': layers.first.id,
          'x': layers.first.x + 20,
          'y': layers.first.y,
        })['ok'],
        true);
    expect(
        tools.call('element.rotateGroup', {
          'slideId': bus.currentSlideId!,
          'elementId': layers.first.id,
          'deltaDeg': 30,
        })['ok'],
        false);
    final moved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    final movedElements = PptxParser().parse(moved).slides.single.elements;
    expect(
        movedElements.first.xEmu,
        closeTo(
            source.slides.single.elements.first.xEmu +
                20 * source.slideWidthEmu / source.canvasWidth,
            2));
    expect(movedElements.last.xEmu, source.slides.single.elements.last.xEmu);
    expect(
        tools.call('element.duplicate', {
          'slideId': bus.currentSlideId!,
          'elementId': layers.first.id,
        })['ok'],
        true);
    expect(bus.currentSlide!.layers[1].content.groupIds, isEmpty);
    final duplicated =
        PptxDocumentWriter().write(original: original, document: bus.document);
    final duplicateElements =
        PptxParser().parse(duplicated).slides.single.elements;
    expect(duplicateElements, hasLength(3));
    expect(duplicateElements.where((e) => e.groupIds.isEmpty), hasLength(1));
    final ungroupBus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(ungroupBus.dispose);
    final ungroupTools = PresentationTools(ungroupBus);
    expect(
        ungroupTools.call('element.select', {
          'elementId': ungroupBus.currentSlide!.layers.first.id,
        })['ok'],
        true);
    expect(ungroupTools.call('element.ungroupSelection', {})['ok'], true);
    final flat = PptxDocumentWriter()
        .write(original: original, document: ungroupBus.document);
    final flatElements = PptxParser().parse(flat).slides.single.elements;
    expect(flatElements.every((element) => element.groupIds.isEmpty), true);
    expect(flatElements.first.xEmu,
        closeTo(source.slides.single.elements.first.xEmu, 2));
    expect(flatElements.last.xEmu,
        closeTo(source.slides.single.elements.last.xEmu, 2));
  });
  test('edits native table runs and fills an empty cell without flattening',
      () {
    final base = _pptx();
    final slidePath = 'ppt/slides/slide1.xml';
    final slideSource = utf8.decode(ZipDecoder()
        .decodeBytes(base)
        .files
        .singleWhere((file) => file.name == slidePath)
        .content as List<int>);
    const nativeTable =
        '''<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="7" name="Tabela"/></p:nvGraphicFramePr><p:xfrm><a:off x="1" y="2"/><a:ext cx="3" cy="4"/></p:xfrm><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl><a:tblPr/><a:tblGrid><a:gridCol w="200"/><a:gridCol w="200"/></a:tblGrid><a:tr h="100"><a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr b="1"/><a:t>Um</a:t></a:r><a:r><a:rPr i="1"/><a:t xml:space="preserve"> dois</a:t></a:r></a:p></a:txBody><a:tcPr><a:solidFill><a:srgbClr val="ABCDEF"/></a:solidFill></a:tcPr></a:tc><a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p/></a:txBody><a:tcPr/></a:tc></a:tr></a:tbl></a:graphicData></a:graphic></p:graphicFrame>''';
    final slide = slideSource.replaceFirst(
        RegExp(r'<p:sp>.*?</p:sp>', dotAll: true), nativeTable);
    final original = _replacePart(base, slidePath, slide);
    const table = TableElement(
      xEmu: 1,
      yEmu: 2,
      cxEmu: 3,
      cyEmu: 4,
      zOrder: 0,
      shapeId: 7,
      rows: [
        SlideTableRow(heightEmu: 100, cells: [
          SlideTableCell(paragraphs: [
            TextParagraph(
              runs: [
                TextRun(text: 'Um', props: RunProperties(bold: true)),
                TextRun(text: ' dois', props: RunProperties(italic: true)),
              ],
              props: ParagraphProperties(),
            )
          ]),
          SlideTableCell(paragraphs: [
            TextParagraph(
              runs: [],
              props: ParagraphProperties(),
            )
          ]),
        ])
      ],
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [table])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    final target = {
      'slideId': bus.currentSlideId!,
      'elementId': bus.currentSlide!.layers.single.id,
    };
    expect(
        tools.call('table.updateCellRun', {
          ...target,
          'rowIndex': 0,
          'cellIndex': 0,
          'paragraphIndex': 0,
          'runIndex': 1,
          'text': ' três',
        })['ok'],
        true);
    expect(
        tools.call('table.fillEmptyCell', {
          ...target,
          'rowIndex': 0,
          'cellIndex': 1,
          'text': 'Nova',
        })['ok'],
        true);
    expect(
        tools.call('table.changeCellRunStyle', {
          ...target,
          'rowIndex': 0,
          'cellIndex': 0,
          'paragraphIndex': 0,
          'runIndex': 1,
          'fontSize': 24,
          'fontFamily': 'Aptos',
          'color': '#123456',
          'bold': true,
          'underline': true,
        })['ok'],
        true);
    final cells =
        bus.currentSlide!.layers.single.describe()['tableCells'] as List;
    expect(cells[0]['paragraphs'][0]['runs'][1]['text'], ' três');
    expect(cells[0]['paragraphs'][0]['runs'][1]['fontSize'], 24);
    expect(cells[0]['paragraphs'][0]['runs'][1]['color'], '#123456');
    final output =
        PptxDocumentWriter().write(original: original, document: bus.document);
    final written = XmlDocument.parse(utf8.decode(ZipDecoder()
        .decodeBytes(output)
        .files
        .singleWhere((file) => file.name == slidePath)
        .content as List<int>));
    final nativeCells = written.descendants
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'tc')
        .toList();
    expect(nativeCells, hasLength(2));
    expect(nativeCells[0].innerText, contains('Um três'));
    expect(nativeCells[1].innerText, contains('Nova'));
    final styledRun = nativeCells[0]
        .descendants
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'r')
        .last;
    final styledProperties = styledRun.children
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'rPr');
    expect(styledProperties.getAttribute('sz'), '2400');
    expect(styledProperties.getAttribute('b'), '1');
    expect(styledProperties.getAttribute('i'), '1');
    expect(styledProperties.getAttribute('u'), 'sng');
    expect(styledProperties.toXmlString(), contains('val="123456"'));
    expect(styledProperties.toXmlString(), contains('typeface="Aptos"'));
    expect(
        nativeCells[0].descendants.whereType<XmlElement>().any((element) =>
            element.name.local == 'rPr' && element.getAttribute('i') == '1'),
        true);
    expect(
        nativeCells[0].descendants.whereType<XmlElement>().any((element) =>
            element.name.local == 'srgbClr' &&
            element.getAttribute('val') == 'ABCDEF'),
        true);
    final reopened = PptxParser().parse(output);
    final reopenedTable =
        reopened.slides.single.elements.whereType<TableElement>().single;
    expect(reopenedTable.rows.single.cells[0].paragraphs.single.runs.last.text,
        ' três');
    final reopenedProps =
        reopenedTable.rows.single.cells[0].paragraphs.single.runs.last.props;
    expect(reopenedProps.fontSizePt, 24);
    expect(reopenedProps.color?.toARGB32(), 0xff123456);
    expect(reopenedProps.fontFamily, 'Aptos');
    expect(reopenedProps.bold, true);
    expect(reopenedProps.italic, true);
    expect(reopenedProps.underline, true);
    expect(
        reopenedTable.rows.single.cells[1].paragraphs.single.runs.single.text,
        'Nova');
  });
  test('validates slide manifest and XML before PPTX export', () {
    final validator = PptxOutputValidator();
    expect(
        () => validator.validate(_pptx(), expectedSlides: 1), returnsNormally);
    expect(
      () => validator.validate(_pptx(), expectedSlides: 2),
      throwsFormatException,
    );
    final corrupt = _replacePart(
      _pptx(),
      'ppt/slides/slide1.xml',
      '<p:sld><broken></p:sld>',
    );
    expect(
      () => validator.validate(corrupt, expectedSlides: 1),
      throwsFormatException,
    );
    final missingSlide = _replacePart(
      _pptx(),
      'ppt/_rels/presentation.xml.rels',
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>',
    );
    expect(
      () => validator.validate(missingSlide, expectedSlides: 1),
      throwsFormatException,
    );
  });

  test('changes outline color and width while preserving dash and arrow', () {
    final sourceZip = ZipDecoder().decodeBytes(_pptx());
    final package = Archive();
    for (final file in sourceZip.files.where((file) => file.isFile)) {
      var bytes = Uint8List.fromList(file.content as List<int>);
      if (file.name == 'ppt/slides/slide1.xml') {
        final xml = utf8.decode(bytes).replaceFirst(
              '</p:spPr>',
              '<a:ln w="12700"><a:prstDash val="dash"/>'
                  '<a:headEnd type="triangle"/></a:ln></p:spPr>',
            );
        bytes = Uint8List.fromList(utf8.encode(xml));
      }
      package.addFile(ArchiveFile(file.name, bytes.length, bytes));
    }
    const shape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      outline: ShapeLine(
        widthPt: 1,
        dash: 'dash',
        headEnd: LineEnd(type: 'triangle'),
      ),
      paragraphs: [],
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
    final imported = PresentationDocument.fromPresentation(source);
    final edited = imported.withSlides([
      imported.slides.single.copyWith(layers: [
        imported.slides.single.layers.single.copyWith(
          content: shape.copyWith(
            outline: shape.outline!.copyWith(
              color: const Color(0xFF123ABC),
              widthPt: 2.5,
            ),
          ),
        ),
      ]),
    ]);
    final zip = ZipDecoder().decodeBytes(PptxDocumentWriter().write(
      original: Uint8List.fromList(ZipEncoder().encodeBytes(package)),
      document: edited,
    ));
    final slide = XmlDocument.parse(utf8.decode(zip.files
        .singleWhere((file) => file.name == 'ppt/slides/slide1.xml')
        .content as List<int>));
    final line = slide.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'ln');
    expect(line.getAttribute('w'), '${(2.5 * 12700).round()}');
    expect(
        line.descendants.whereType<XmlElement>().any((element) =>
            element.name.local == 'srgbClr' &&
            element.getAttribute('val') == '123ABC'),
        true);
    expect(
        line.descendants.whereType<XmlElement>().any((element) =>
            element.name.local == 'prstDash' &&
            element.getAttribute('val') == 'dash'),
        true);
    expect(
        line.descendants.whereType<XmlElement>().any((element) =>
            element.name.local == 'headEnd' &&
            element.getAttribute('type') == 'triangle'),
        true);
  });

  test('changes a run without deleting hyperlink and paragraph XML', () {
    final sourceZip = ZipDecoder().decodeBytes(_pptx());
    final package = Archive();
    for (final file in sourceZip.files.where((file) => file.isFile)) {
      var bytes = Uint8List.fromList(file.content as List<int>);
      if (file.name == 'ppt/slides/slide1.xml') {
        final xml = utf8.decode(bytes).replaceFirst(
              '<a:p><a:r><a:t>Original</a:t></a:r></a:p>',
              '<a:p><a:pPr algn="ctr"/><a:r><a:rPr i="1">'
                  '<a:hlinkClick xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" r:id="rId9"/>'
                  '</a:rPr><a:t>Original</a:t></a:r><a:br/>'
                  '<a:fld id="{123}" type="datetime"><a:t>Campo</a:t></a:fld></a:p>',
            );
        bytes = Uint8List.fromList(utf8.encode(xml));
      }
      package.addFile(ArchiveFile(file.name, bytes.length, bytes));
    }
    const original = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [
        TextParagraph(
          runs: [
            TextRun(
              text: 'Original',
              props: RunProperties(italic: true, hyperlink: true),
            ),
            TextRun(text: '\n', props: RunProperties()),
            TextRun(text: 'Campo', props: RunProperties()),
          ],
          props: ParagraphProperties(alignment: TextAlign.center),
        ),
      ],
      bodyProps: TextBodyProperties(),
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [original])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final imported = PresentationDocument.fromPresentation(source);
    final editedShape = original.copyWith(
        bodyProps: const TextBodyProperties(
          vertAlign: VerticalAlignment.bottom,
          wordWrap: false,
          insetLeftEmu: 25400,
        ),
        paragraphs: const [
          TextParagraph(
            runs: [
              TextRun(
                text: 'Atualizado',
                props: RunProperties(
                  fontSizePt: 28,
                  bold: true,
                  italic: true,
                  underline: true,
                  strikethrough: true,
                  fontFamily: 'Aptos',
                  color: Color(0xFF123ABC),
                  hyperlink: true,
                  hyperlinkTarget: 'https://example.org/updated',
                ),
              ),
              TextRun(text: '\n', props: RunProperties()),
              TextRun(text: 'Campo', props: RunProperties()),
            ],
            props: ParagraphProperties(
              alignment: TextAlign.right,
              spaceBeforePt: 8,
              spaceAfterPt: 6,
              lineSpacingPt: 24,
              marLeftEmu: 228600,
              indentEmu: -114300,
              level: 1,
              bullet: BulletSpec(isAutoNum: true, startAt: 3),
            ),
          ),
        ]);
    final edited = imported.withSlides([
      imported.slides.single.copyWith(layers: [
        imported.slides.single.layers.single.copyWith(content: editedShape),
      ]),
    ]);
    final zip = ZipDecoder().decodeBytes(PptxDocumentWriter().write(
      original: Uint8List.fromList(ZipEncoder().encodeBytes(package)),
      document: edited,
    ));
    final slide = XmlDocument.parse(utf8.decode(zip.files
        .singleWhere((file) => file.name == 'ppt/slides/slide1.xml')
        .content as List<int>));
    final p = slide.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'p');
    final hyperlink = p.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'hlinkClick');
    final linkId = hyperlink.getAttribute('id',
        namespace:
            'http://schemas.openxmlformats.org/officeDocument/2006/relationships');
    final linkRels = XmlDocument.parse(utf8.decode(zip.files
        .singleWhere((file) => file.name == 'ppt/slides/_rels/slide1.xml.rels')
        .content as List<int>));
    expect(
        linkRels.descendants
            .whereType<XmlElement>()
            .singleWhere((element) =>
                element.name.local == 'Relationship' &&
                element.getAttribute('Id') == linkId)
            .getAttribute('Target'),
        'https://example.org/updated');
    expect(p.children.whereType<XmlElement>().first.getAttribute('algn'), 'r');
    final bodyPr = slide.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'bodyPr');
    expect(bodyPr.getAttribute('anchor'), 'b');
    expect(bodyPr.getAttribute('wrap'), 'none');
    expect(bodyPr.getAttribute('lIns'), '25400');
    final pPr = p.children.whereType<XmlElement>().first;
    expect(pPr.getAttribute('marL'), '228600');
    expect(pPr.getAttribute('indent'), '-114300');
    expect(pPr.getAttribute('lvl'), '1');
    expect(
        pPr.descendants
            .whereType<XmlElement>()
            .singleWhere((element) => element.name.local == 'spcBef')
            .descendants
            .whereType<XmlElement>()
            .single
            .getAttribute('val'),
        '800');
    expect(
        pPr.descendants
            .whereType<XmlElement>()
            .singleWhere((element) => element.name.local == 'spcAft')
            .descendants
            .whereType<XmlElement>()
            .single
            .getAttribute('val'),
        '600');
    expect(
        pPr.descendants
            .whereType<XmlElement>()
            .singleWhere((element) => element.name.local == 'lnSpc')
            .descendants
            .whereType<XmlElement>()
            .single
            .getAttribute('val'),
        '2400');
    expect(
        pPr.descendants
            .whereType<XmlElement>()
            .singleWhere((element) => element.name.local == 'buAutoNum')
            .getAttribute('startAt'),
        '3');
    final rPr = p.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'rPr');
    expect(rPr.getAttribute('i'), '1');
    expect(rPr.getAttribute('u'), 'sng');
    expect(rPr.getAttribute('strike'), 'sngStrike');
    expect(
        rPr.descendants
            .whereType<XmlElement>()
            .singleWhere((element) => element.name.local == 'latin')
            .getAttribute('typeface'),
        'Aptos');
    expect(rPr.getAttribute('b'), '1');
    expect(rPr.getAttribute('sz'), '2800');
    expect(
        rPr.descendants.whereType<XmlElement>().any((element) =>
            element.name.local == 'hlinkClick' &&
            element.attributes.any(
                (attr) => attr.name.local == 'id' && attr.value == linkId)),
        true);
    expect(
        rPr.descendants.whereType<XmlElement>().any((element) =>
            element.name.local == 'srgbClr' &&
            element.getAttribute('val') == '123ABC'),
        true);
    expect(p.innerText, contains('Atualizado'));
    expect(
        p.descendants.whereType<XmlElement>().any((element) =>
            element.name.local == 'fld' &&
            element.getAttribute('type') == 'datetime'),
        true);
    expect(
        p.descendants
            .whereType<XmlElement>()
            .any((element) => element.name.local == 'br'),
        true);
  });

  test('recolors a native shape without flattening its text', () {
    const shape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [],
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
    final imported = PresentationDocument.fromPresentation(source);
    final edited = imported.withSlides([
      imported.slides.single.copyWith(layers: [
        imported.slides.single.layers.single.copyWith(
          content: shape.copyWith(fill: SolidFill(const Color(0xFF123ABC))),
        ),
      ]),
    ]);
    final zip = ZipDecoder().decodeBytes(PptxDocumentWriter().write(
      original: _pptx(),
      document: edited,
    ));
    final slide = XmlDocument.parse(utf8.decode(zip.files
        .singleWhere((file) => file.name == 'ppt/slides/slide1.xml')
        .content as List<int>));
    final sp = slide.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'sp');
    expect(
      sp.descendants
          .whereType<XmlElement>()
          .singleWhere((element) => element.name.local == 'srgbClr')
          .getAttribute('val'),
      '123ABC',
    );
    expect(
        sp.descendants.whereType<XmlElement>().any((element) =>
            element.name.local == 't' && element.innerText == 'Original'),
        true);
  });

  test('roundtrips a native shape fill with editable transparency', () {
    final original = _pptx();
    final source = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    final target = {
      'slideId': bus.currentSlideId!,
      'elementId': bus.currentSlide!.layers.single.id,
    };
    expect(tools.call('shape.setFill', {...target, 'color': '#123ABC'})['ok'],
        true);
    expect(tools.call('shape.setFillAlpha', {...target, 'alpha': 0.4})['ok'],
        true);
    expect(tools.call('shape.setFill', {...target, 'color': '#ABC123'})['ok'],
        true);
    expect(bus.currentSlide!.layers.single.describe()['fillAlpha'],
        closeTo(0.4, 0.001));
    final written =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(written, expectedSlides: 1);
    final xml = XmlDocument.parse(utf8.decode(ZipDecoder()
        .decodeBytes(written)
        .files
        .singleWhere((file) => file.name == 'ppt/slides/slide1.xml')
        .content as List<int>));
    final color = xml.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'srgbClr');
    expect(color.getAttribute('val'), 'ABC123');
    expect(
        color.descendants
            .whereType<XmlElement>()
            .singleWhere((element) => element.name.local == 'alpha')
            .getAttribute('val'),
        '40000');
    final reopened = PptxParser().parse(written).slides.single.elements.single
        as ShapeElement;
    expect((reopened.fill as SolidFill).color.a, closeTo(0.4, 0.001));
  });

  test('refuses to silently drop general layer opacity on PPTX export', () {
    final original = _pptx();
    final source = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    final layer = bus.currentSlide!.layers.single;
    final tools = PresentationTools(bus);
    expect(
        tools.call('element.changeOpacity', {
          'slideId': bus.currentSlideId!,
          'elementId': layer.id,
          'opacity': 0.5,
        })['ok'],
        true);
    expect(
        () => PptxDocumentWriter()
            .write(original: original, document: bus.document),
        throwsA(isA<UnsupportedError>()));
  });

  test('creates and edits a native gradient without flattening the shape', () {
    const slidePath = 'ppt/slides/slide1.xml';
    final original = _pptx();
    final source = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    final target = {
      'slideId': bus.currentSlideId!,
      'elementId': bus.currentSlide!.layers.single.id,
    };
    expect(
        tools.call('shape.setGradient', {
          ...target,
          'startColor': '#112233',
          'endColor': '#AABBCC',
          'angleDeg': 45,
        })['ok'],
        true);
    final first =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(first, expectedSlides: 1);
    final firstXml = utf8.decode(ZipDecoder()
        .decodeBytes(first)
        .files
        .singleWhere((file) => file.name == slidePath)
        .content as List<int>);
    expect(firstXml, contains('<a:gradFill'));
    expect(firstXml, contains('ang="2700000"'));
    final decorated = _replacePart(
        first,
        slidePath,
        firstXml.replaceFirst('</a:gradFill>',
            '<a:tileRect l="1000" t="0" r="0" b="0"/></a:gradFill>'));
    final imported = PptxParser().parse(decorated);
    final editBus =
        PresentationCommandBus(PresentationDocument.fromPresentation(imported));
    addTearDown(editBus.dispose);
    final editTools = PresentationTools(editBus);
    final editTarget = {
      'slideId': editBus.currentSlideId!,
      'elementId': editBus.currentSlide!.layers.single.id,
    };
    expect(
        editTools.call('shape.setGradientStop', {
          ...editTarget,
          'stopIndex': 1,
          'color': '#445566',
          'position': 0.8,
        })['ok'],
        true);
    expect(
        editTools.call('shape.setGradientAngle', {
          ...editTarget,
          'angleDeg': 90,
        })['ok'],
        true);
    final saved = PptxDocumentWriter()
        .write(original: decorated, document: editBus.document);
    PptxOutputValidator().validate(saved, expectedSlides: 1);
    final savedXml = utf8.decode(ZipDecoder()
        .decodeBytes(saved)
        .files
        .singleWhere((file) => file.name == slidePath)
        .content as List<int>);
    expect(savedXml, contains('<a:tileRect l="1000"'));
    expect(savedXml, contains('ang="5400000"'));
    expect(savedXml, contains('pos="80000"'));
    expect(savedXml, contains('val="445566"'));
    final reopened =
        PptxParser().parse(saved).slides.single.elements.single as ShapeElement;
    final gradient = reopened.fill as GradientFill;
    expect(gradient.angleDeg, 90);
    expect(gradient.stops.last.position, closeTo(0.8, 0.0001));
    expect(gradient.stops.last.color.toARGB32(),
        const Color(0xFF445566).toARGB32());
    expect(reopened.paragraphs.first.runs.first.text, 'Original');
  });

  test('writes a new editable shape with a native gradient', () {
    final original = _pptx();
    final source = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    expect(
        tools.call('shape.create', {
          'slideId': bus.currentSlideId!,
          'geometry': 'rect',
          'color': '#112233',
          'x': 100,
          'y': 100,
          'width': 200,
          'height': 100,
        })['ok'],
        true);
    final layer = bus.currentSlide!.layers.last;
    expect(
        tools.call('shape.setGradient', {
          'slideId': bus.currentSlideId!,
          'elementId': layer.id,
          'startColor': '#112233',
          'endColor': '#AABBCC',
          'angleDeg': 120,
        })['ok'],
        true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(saved, expectedSlides: 1);
    final reopened = PptxParser().parse(saved).slides.single.elements;
    expect(reopened, hasLength(2));
    expect(reopened.last, isA<ShapeElement>());
    final gradient = (reopened.last as ShapeElement).fill as GradientFill;
    expect(gradient.angleDeg, 120);
    expect(gradient.stops.map((stop) => stop.color.toARGB32()), [
      const Color(0xFF112233).toARGB32(),
      const Color(0xFFAABBCC).toARGB32()
    ]);
  });

  test('edits and removes a native outer shadow while preserving other effects',
      () {
    const path = 'ppt/slides/slide1.xml';
    final base = _pptx();
    final slide = utf8.decode(ZipDecoder()
        .decodeBytes(base)
        .files
        .singleWhere((file) => file.name == path)
        .content as List<int>);
    final original = _replacePart(
        base,
        path,
        slide.replaceFirst(
          '</p:spPr>',
          '<a:effectLst><a:glow rad="50800"><a:srgbClr val="ABCDEF"/></a:glow>'
              '<a:outerShdw blurRad="25400" dist="12700" dir="2700000" algn="ctr">'
              '<a:srgbClr val="000000"><a:alpha val="50000"/></a:srgbClr>'
              '</a:outerShdw></a:effectLst></p:spPr>',
        ));
    final source = PptxParser().parse(original);
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    final tools = PresentationTools(bus);
    final target = {
      'slideId': bus.currentSlideId!,
      'elementId': bus.currentSlide!.layers.single.id
    };
    expect(
        tools.call('element.setOuterShadow', {
          ...target,
          'color': '#123456',
          'alpha': 0.4,
          'blurPt': 5,
          'distancePt': 3,
          'angleDeg': 90,
        })['ok'],
        true);
    final saved =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(saved, expectedSlides: 1);
    final xml = XmlDocument.parse(utf8.decode(ZipDecoder()
        .decodeBytes(saved)
        .files
        .singleWhere((file) => file.name == path)
        .content as List<int>));
    final effectList = xml.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'effectLst');
    final shadow = effectList.children
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'outerShdw');
    expect(shadow.getAttribute('algn'), 'ctr');
    expect(shadow.getAttribute('blurRad'), '63500');
    expect(shadow.getAttribute('dist'), '38100');
    expect(shadow.getAttribute('dir'), '5400000');
    expect(
        effectList.descendants
            .whereType<XmlElement>()
            .any((element) => element.name.local == 'glow'),
        true);
    final reopened =
        PptxParser().parse(saved).slides.single.elements.single as ShapeElement;
    expect(reopened.effects!.outerShadow!.color.a, closeTo(0.4, 0.001));
    expect(reopened.effects!.glow, isNotNull);
    expect(tools.call('element.removeOuterShadow', target)['ok'], true);
    final removed =
        PptxDocumentWriter().write(original: original, document: bus.document);
    final removedShape = PptxParser()
        .parse(removed)
        .slides
        .single
        .elements
        .single as ShapeElement;
    expect(removedShape.effects?.outerShadow, isNull);
    expect(removedShape.effects?.glow, isNotNull);
    expect(
        tools.call('shape.create', {
          'slideId': bus.currentSlideId!,
          'geometry': 'rect',
          'color': '#FFFFFF',
          'x': 80,
          'y': 80,
          'width': 120,
          'height': 60,
        })['ok'],
        true);
    final newLayer = bus.currentSlide!.layers.last;
    expect(
        tools.call('element.setOuterShadow', {
          'slideId': bus.currentSlideId!,
          'elementId': newLayer.id,
          'color': '#654321',
          'alpha': 0.6,
          'blurPt': 4,
          'distancePt': 2,
          'angleDeg': 30,
        })['ok'],
        true);
    final withNew =
        PptxDocumentWriter().write(original: original, document: bus.document);
    PptxOutputValidator().validate(withNew, expectedSlides: 1);
    final elements = PptxParser().parse(withNew).slides.single.elements;
    expect(elements, hasLength(2));
    expect(elements.last.effects?.outerShadow?.color.a, closeTo(0.6, 0.001));
  });

  test('writes slide visibility through the native show attribute', () {
    final source = PresentationData(
      slides: const [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final imported = PresentationDocument.fromPresentation(source);
    final edited = imported.withSlides([
      imported.slides.single.copyWith(
        source: imported.slides.single.source.copyWith(hidden: true),
      ),
    ]);
    final zip = ZipDecoder().decodeBytes(PptxDocumentWriter().write(
      original: _pptx(),
      document: edited,
    ));
    final slide = XmlDocument.parse(utf8.decode(zip.files
        .singleWhere((file) => file.name == 'ppt/slides/slide1.xml')
        .content as List<int>));
    expect(slide.rootElement.getAttribute('show'), '0');
  });

  test('writes an editable slide background as native OOXML', () {
    final source = PresentationData(
      slides: const [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final imported = PresentationDocument.fromPresentation(source);
    final edited = imported.withSlides([
      imported.slides.single.copyWith(
        source: SlideData(
          index: 0,
          elements: const [],
          background: SlideBackground(
            fill: SolidFill(const Color(0xFF123ABC)),
          ),
        ),
      ),
    ]);
    final zip = ZipDecoder().decodeBytes(PptxDocumentWriter().write(
      original: _pptx(),
      document: edited,
    ));
    final slide = XmlDocument.parse(utf8.decode(zip.files
        .singleWhere((file) => file.name == 'ppt/slides/slide1.xml')
        .content as List<int>));
    final background = slide.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'bg');
    expect(
      background.descendants
          .whereType<XmlElement>()
          .singleWhere((element) => element.name.local == 'srgbClr')
          .getAttribute('val'),
      '123ABC',
    );
    expect(
        slide.descendants.whereType<XmlElement>().any((element) =>
            element.name.local == 'sp' &&
            element.descendants.whereType<XmlElement>().any((part) =>
                part.name.local == 't' && part.innerText == 'Original')),
        true);
  });

  test('writes a native transition without replacing slide content', () {
    final source = PresentationData(
      slides: const [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final imported = PresentationDocument.fromPresentation(source);
    final edited = imported.withSlides([
      imported.slides.single.copyWith(
        source: const SlideData(
          index: 0,
          elements: [],
          transitionType: 'fade',
          transitionMs: 850,
          advanceOnClick: false,
          advanceAfterMs: 4000,
        ),
      ),
    ]);
    final zip = ZipDecoder().decodeBytes(PptxDocumentWriter().write(
      original: _pptx(),
      document: edited,
    ));
    final slide = XmlDocument.parse(utf8.decode(zip.files
        .singleWhere((file) => file.name == 'ppt/slides/slide1.xml')
        .content as List<int>));
    final transition = slide.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'transition');
    expect(transition.getAttribute('advClick'), '0');
    expect(transition.getAttribute('advTm'), '4000');
    expect(
        transition.attributes.singleWhere((a) => a.name.local == 'dur').value,
        '850');
    expect(
        transition.children.whereType<XmlElement>().single.name.local, 'fade');
  });

  test('preserves native mixed text runs when only alt text changes', () {
    final original = ZipDecoder().decodeBytes(_pptx());
    final package = Archive();
    for (final file in original.files.where((file) => file.isFile)) {
      var bytes = Uint8List.fromList(file.content as List<int>);
      if (file.name == 'ppt/slides/slide1.xml') {
        final xml = utf8.decode(bytes).replaceFirst(
              '<a:r><a:t>Original</a:t></a:r>',
              '<a:r><a:rPr b="1"/><a:t>Parte A</a:t></a:r><a:r><a:rPr i="1"/><a:t>Parte B</a:t></a:r>',
            );
        bytes = Uint8List.fromList(utf8.encode(xml));
      }
      package.addFile(ArchiveFile(file.name, bytes.length, bytes));
    }
    const shape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [
        TextParagraph(
          runs: [
            TextRun(text: 'Parte A', props: RunProperties(bold: true)),
            TextRun(text: 'Parte B', props: RunProperties(italic: true)),
          ],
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
    final imported = PresentationDocument.fromPresentation(source);
    final edited = imported.withSlides([
      imported.slides.single.copyWith(layers: [
        imported.slides.single.layers.single.copyWith(
          content: shape.copyWith(altText: '{QUIZ}'),
        ),
      ]),
    ]);
    final zip = ZipDecoder().decodeBytes(PptxDocumentWriter().write(
      original: Uint8List.fromList(ZipEncoder().encodeBytes(package)),
      document: edited,
    ));
    final slide = utf8.decode(zip.files
        .singleWhere((file) => file.name == 'ppt/slides/slide1.xml')
        .content as List<int>);
    expect(slide, contains('<a:rPr b="1"/>'));
    expect(slide, contains('<a:rPr i="1"/>'));
    expect(slide, contains('descr="{QUIZ}"'));
  });

  test('duplicates an imported shape with a distinct native ID and position',
      () {
    const shape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [],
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
    final document = PresentationDocument(source: source, slides: [
      PresentationSlide(id: 's', source: source.slides.single, layers: const [
        PresentationLayer(
            id: 'original',
            content: shape,
            x: 10,
            y: 0,
            width: 100,
            height: 100),
        PresentationLayer(
            id: 'copy', content: shape, x: 200, y: 0, width: 100, height: 100),
      ]),
    ]);
    final zip = ZipDecoder().decodeBytes(PptxDocumentWriter().write(
      original: _pptx(),
      document: document,
    ));
    final slide = XmlDocument.parse(utf8.decode(zip.files
        .singleWhere((file) => file.name == 'ppt/slides/slide1.xml')
        .content as List<int>));
    final shapes = slide.descendants
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'sp')
        .toList();
    expect(shapes, hasLength(2));
    expect(
        shapes
            .map((shape) => shape.descendants
                .whereType<XmlElement>()
                .firstWhere((element) => element.name.local == 'cNvPr')
                .getAttribute('id'))
            .toSet(),
        hasLength(2));
    expect(
        shapes.map((shape) => shape.descendants
            .whereType<XmlElement>()
            .firstWhere((element) => element.name.local == 'off')
            .getAttribute('x')),
        ['10', '200']);
  });

  test('duplicates native slide and keeps presenter notes independent', () {
    const shape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [],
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
    const layer = PresentationLayer(
        id: 'shape', content: shape, x: 0, y: 0, width: 100, height: 100);
    final document = PresentationDocument(source: source, slides: [
      PresentationSlide(
          id: 'original',
          source: source.slides.single,
          layers: [layer],
          notes: 'Primeiras notas'),
      PresentationSlide(
          id: 'copy',
          source: source.slides.single,
          layers: [layer],
          notes: 'Notas da cópia'),
    ]);
    final zip = ZipDecoder().decodeBytes(
        PptxDocumentWriter().write(
          original: _pptx(),
          document: document,
        ),
        verify: true);
    expect(zip.files.any((file) => file.name == 'ppt/slides/slide2.xml'), true);
    expect(
        utf8.decode(zip.files
            .singleWhere(
              (file) => file.name == 'ppt/notesSlides/notesSlide1.xml',
            )
            .content as List<int>),
        contains('Primeiras notas'));
    expect(
        utf8.decode(zip.files
            .singleWhere(
              (file) => file.name == 'ppt/notesSlides/notesSlide2.xml',
            )
            .content as List<int>),
        contains('Notas da cópia'));
    expect(
        utf8.decode(zip.files
            .singleWhere(
              (file) => file.name == 'ppt/slides/_rels/slide2.xml.rels',
            )
            .content as List<int>),
        contains('../notesSlides/notesSlide2.xml'));
  });

  test('locates slide parts through PPTX relationships, not filenames', () {
    final original = ZipDecoder().decodeBytes(_pptx());
    final package = Archive();
    for (final file in original.files.where((file) => file.isFile)) {
      var name = file.name.replaceAll('slide1.xml', 'slide42.xml');
      var bytes = Uint8List.fromList(file.content as List<int>);
      if (name == 'ppt/_rels/presentation.xml.rels') {
        bytes = Uint8List.fromList(utf8.encode(
            utf8.decode(bytes).replaceAll('slide1.xml', 'slide42.xml')));
      }
      package.addFile(ArchiveFile(name, bytes.length, bytes));
    }
    const shape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [
        TextParagraph(
          runs: [TextRun(text: 'Alterado', props: RunProperties.empty)],
          props: ParagraphProperties(),
        ),
      ],
      bodyProps: TextBodyProperties(),
    );
    final originalShape = shape.copyWith(paragraphs: const [
      TextParagraph(
        runs: [TextRun(text: 'Original', props: RunProperties.empty)],
        props: ParagraphProperties(),
      ),
    ]);
    final source = PresentationData(
      slides: [
        SlideData(index: 0, elements: [originalShape])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final imported = PresentationDocument.fromPresentation(source);
    final edited = imported.withSlides([
      imported.slides.single.copyWith(layers: [
        imported.slides.single.layers.single.copyWith(content: shape),
      ]),
    ]);
    final result = ZipDecoder().decodeBytes(PptxDocumentWriter().write(
      original: Uint8List.fromList(ZipEncoder().encodeBytes(package)),
      document: edited,
    ));
    expect(result.files.any((file) => file.name == 'ppt/slides/slide1.xml'),
        false);
    expect(
      utf8.decode(result.files
          .singleWhere((file) => file.name == 'ppt/slides/slide42.xml')
          .content as List<int>),
      contains('Alterado'),
    );
  });

  test('removes a deleted native shape from the saved slide', () {
    const shape = ShapeElement(
      xEmu: 0,
      yEmu: 0,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [],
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
    final document = PresentationDocument(source: source, slides: [
      PresentationSlide(id: 's', source: source.slides.single, layers: []),
    ]);
    final zip = ZipDecoder().decodeBytes(
      PptxDocumentWriter().write(original: _pptx(), document: document),
    );
    final slide = XmlDocument.parse(utf8.decode(zip.files
        .singleWhere((file) => file.name == 'ppt/slides/slide1.xml')
        .content as List<int>));
    expect(
      slide.descendants
          .whereType<XmlElement>()
          .where((element) => element.name.local == 'sp'),
      isEmpty,
    );
  });

  test('persists slide reorder and deletion in the PPTX manifest', () {
    final original = _pptxTwoSlides();
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: []),
        SlideData(index: 1, elements: []),
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final reordered = PresentationDocument(source: source, slides: [
      PresentationSlide(id: 'two', source: source.slides[1], layers: []),
      PresentationSlide(id: 'one', source: source.slides[0], layers: []),
    ]);
    final zip = ZipDecoder().decodeBytes(
      PptxDocumentWriter().write(original: original, document: reordered),
    );
    final manifest = XmlDocument.parse(utf8.decode(zip.files
        .singleWhere((file) => file.name == 'ppt/presentation.xml')
        .content as List<int>));
    final ids = manifest.descendants
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'sldId')
        .map((element) => element.getAttribute('id'))
        .toList();
    expect(ids, ['257', '256']);

    final deleted = PresentationDocument(source: source, slides: [
      PresentationSlide(id: 'two', source: source.slides[1], layers: []),
    ]);
    final deletedZip = ZipDecoder().decodeBytes(
      PptxDocumentWriter().write(original: original, document: deleted),
    );
    final deletedManifest = XmlDocument.parse(utf8.decode(deletedZip.files
        .singleWhere((file) => file.name == 'ppt/presentation.xml')
        .content as List<int>));
    expect(
      deletedManifest.descendants
          .whereType<XmlElement>()
          .where((element) => element.name.local == 'sldId')
          .map((element) => element.getAttribute('id')),
      ['257'],
    );
  });

  test('writes a newly created slide as editable native PPTX part', () {
    final source = PresentationData(
      slides: const [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final document = PresentationDocument(source: source, slides: [
      PresentationSlide(id: 'old', source: source.slides[0], layers: []),
      PresentationSlide(
          id: 'new',
          source: const SlideData(index: -1, elements: []),
          layers: []),
    ]);
    final zip = ZipDecoder().decodeBytes(
      PptxDocumentWriter().write(original: _pptx(), document: document),
      verify: true,
    );
    expect(zip.files.any((file) => file.name == 'ppt/slides/slide2.xml'), true);
    final manifest = utf8.decode(zip.files
        .singleWhere((file) => file.name == 'ppt/presentation.xml')
        .content as List<int>);
    expect(manifest, contains('id="257"'));
    expect(
        utf8.decode(zip.files
            .singleWhere(
                (file) => file.name == 'ppt/_rels/presentation.xml.rels')
            .content as List<int>),
        contains('slides/slide2.xml'));
    expect(
        utf8.decode(zip.files
            .singleWhere((file) => file.name == '[Content_Types].xml')
            .content as List<int>),
        contains('/ppt/slides/slide2.xml'));
  });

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
    final originalShape = shape.copyWith(paragraphs: const [
      TextParagraph(
        runs: [TextRun(text: 'Original', props: RunProperties.empty)],
        props: ParagraphProperties(),
      ),
    ]);
    final source = PresentationData(
      slides: [
        SlideData(index: 0, elements: [originalShape])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final imported = PresentationDocument.fromPresentation(source);
    expect(
      imported.slides.single.layers.where((layer) =>
          layer.content is ImageElement &&
          (layer.content as ImageElement).altText == 'LazecQuizPreview'),
      hasLength(1),
    );
    final originalLayer = imported.slides.single.layers
        .firstWhere((layer) => layer.content is ShapeElement);
    final document = imported.withSlides([
      imported.slides.single.copyWith(
        layers: [originalLayer.copyWith(content: shape)],
      ),
    ]);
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
                props: RunProperties(
                    fontSizePt: 24,
                    bold: true,
                    hyperlink: true,
                    hyperlinkTarget: 'https://example.org/a?x=1&y=2'))
          ],
          props: ParagraphProperties(),
        ),
      ],
      bodyProps: TextBodyProperties(vert: 'vert'),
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
    final link = shapes.last.descendants
        .whereType<XmlElement>()
        .singleWhere((element) => element.name.local == 'hlinkClick');
    final relationId = link.getAttribute('id',
        namespace:
            'http://schemas.openxmlformats.org/officeDocument/2006/relationships');
    final rels = XmlDocument.parse(utf8.decode(zip.files
        .singleWhere((f) => f.name == 'ppt/slides/_rels/slide1.xml.rels')
        .content as List<int>));
    final relation = rels.descendants.whereType<XmlElement>().singleWhere(
        (element) =>
            element.name.local == 'Relationship' &&
            element.getAttribute('Id') == relationId);
    expect(relation.getAttribute('Target'), 'https://example.org/a?x=1&y=2');
    expect(relation.getAttribute('TargetMode'), 'External');
    expect(
        shapes.last.descendants
            .whereType<XmlElement>()
            .singleWhere((element) => element.name.local == 'bodyPr')
            .getAttribute('vert'),
        'vert');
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
                mimeType: 'image/png',
                adjustments: const ImageAdjustments(alpha: 0.6),
                outline: const ShapeLine(color: Color(0xFF123ABC), widthPt: 2)),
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
    final nodes = XmlDocument.parse(slide).descendants.whereType<XmlElement>();
    expect(
        nodes
            .singleWhere((node) => node.name.local == 'alphaModFix')
            .getAttribute('amt'),
        '60000');
    expect(slide, contains('a:srgbClr val="123ABC"'));
    expect(
        nodes.singleWhere((node) => node.name.local == 'ln').getAttribute('w'),
        '25400');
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

Uint8List _replacePart(Uint8List original, String path, String content) {
  final output = Archive();
  for (final file
      in ZipDecoder().decodeBytes(original).files.where((f) => f.isFile)) {
    final bytes = file.name == path
        ? utf8.encode(content)
        : Uint8List.fromList(file.content as List<int>);
    output.addFile(ArchiveFile(file.name, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(output));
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
<p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><p:sldIdLst><p:sldId id="256" r:id="rId1"/></p:sldIdLst></p:presentation>''';
  final presentationBytes = utf8.encode(presentation);
  archive.addFile(ArchiveFile(
    'ppt/presentation.xml',
    presentationBytes.length,
    presentationBytes,
  ));
  const presentationRels =
      '''<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/></Relationships>''';
  final presentationRelsBytes = utf8.encode(presentationRels);
  archive.addFile(ArchiveFile(
    'ppt/_rels/presentation.xml.rels',
    presentationRelsBytes.length,
    presentationRelsBytes,
  ));
  final bytes = utf8.encode(slide);
  archive.addFile(ArchiveFile('ppt/slides/slide1.xml', bytes.length, bytes));
  const rels =
      '''<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide" Target="../notesSlides/notesSlide1.xml"/>
<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>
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

Uint8List _pptxTwoSlides() {
  final original = ZipDecoder().decodeBytes(_pptx());
  final output = Archive();
  for (final file in original.files.where((file) => file.isFile)) {
    var bytes = Uint8List.fromList(file.content as List<int>);
    if (file.name == 'ppt/presentation.xml') {
      final xml = utf8.decode(bytes).replaceFirst(
          '</p:sldIdLst>', '<p:sldId id="257" r:id="rId2"/></p:sldIdLst>');
      bytes = Uint8List.fromList(utf8.encode(xml));
    } else if (file.name == 'ppt/_rels/presentation.xml.rels') {
      final xml = utf8.decode(bytes).replaceFirst('</Relationships>',
          '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide2.xml"/></Relationships>');
      bytes = Uint8List.fromList(utf8.encode(xml));
    }
    output.addFile(ArchiveFile(file.name, bytes.length, bytes));
  }
  const second =
      '<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:cSld><p:spTree/></p:cSld></p:sld>';
  final secondBytes = utf8.encode(second);
  output.addFile(
      ArchiveFile('ppt/slides/slide2.xml', secondBytes.length, secondBytes));
  return Uint8List.fromList(ZipEncoder().encodeBytes(output));
}
