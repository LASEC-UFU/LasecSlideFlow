import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/interactive_activity.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_metadata_store.dart';

void main() {
  InteractiveActivity activity({
    String id = 'activity-1',
    String slideId = 'slide-1',
    String type = 'quiz',
    int version = 1,
    Map<String, Object?>? data,
  }) =>
      InteractiveActivity(
        id: id,
        slideId: slideId,
        type: type,
        schemaVersion: version,
        data: data ??
            const {
              'question': 'Q?',
              'options': ['A', 'B']
            },
      );

  test('metadata round trips typed activities and settings', () {
    final store = PresentationMetadataStore(
      presentationId: 'presentation-1',
      activities: [activity()],
      settings: const {'locale': 'pt-BR'},
    );

    final decoded = PresentationMetadataStore.decode(store.encode());

    expect(decoded.presentationId, 'presentation-1');
    expect(decoded.forSlide('slide-1').single.type, 'quiz');
    expect(decoded.forSlide('slide-2'), isEmpty);
    expect(decoded.settings['locale'], 'pt-BR');
  });

  test('unknown top-level metadata versions fail closed', () {
    final current = PresentationMetadataStore(presentationId: 'p').toJson();
    final future = {...current, 'schemaVersion': 2};
    expect(
      () => PresentationMetadataStore.decode(jsonEncode(future)),
      throwsFormatException,
    );
  });

  test('duplicate activity ids are rejected', () {
    expect(
      () => PresentationMetadataStore(
        presentationId: 'p',
        activities: [activity(), activity(slideId: 'slide-2')],
      ),
      throwsFormatException,
    );
  });

  test('activities cannot refer to a missing slide', () {
    final store = PresentationMetadataStore(
        presentationId: 'p', activities: [activity()]);

    expect(() => store.validateForSlides(['slide-2']), throwsFormatException);
  });

  test('unknown activity kinds survive validation for round trip', () {
    final store = PresentationMetadataStore(
      presentationId: 'p',
      activities: [activity(type: 'future.activity', version: 4)],
    );

    expect(store.validateForSlides(['slide-1']).activities.single.type,
        'future.activity');
  });

  test('registry migrates schemas one version at a time then validates', () {
    final registry = InteractiveActivityRegistry()
      ..register(InteractiveActivityType(
        type: 'python',
        currentSchemaVersion: 3,
        migrations: {
          1: (data) => {...data, 'migrated1': true},
          2: (data) => {...data, 'migrated2': true},
        },
        validate: (data) {
          if (data['code'] is! String) {
            throw const FormatException('code is required');
          }
        },
      ));

    final result = registry.normalize(activity(
      type: 'python',
      data: const {'code': 'print(1)'},
    ));

    expect(result!.schemaVersion, 3);
    expect(result.data['migrated1'], isTrue);
    expect(result.data['migrated2'], isTrue);
  });

  test('registry rejects a newer schema without executing it', () {
    final registry = InteractiveActivityRegistry()
      ..register(InteractiveActivityType(
        type: 'quiz',
        currentSchemaVersion: 1,
        validate: (_) {},
      ));

    expect(
        () => registry.normalize(activity(version: 2)), throwsFormatException);
  });

  test('non JSON activity values are rejected', () {
    expect(
      () => activity(data: {'notJson': Object()}),
      throwsFormatException,
    );
  });

  test('duplicating a slide gives its activities new persistent ids', () {
    final source = PresentationData(
      slides: const [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final original = PresentationDocument.fromPresentation(source);
    final slideId = original.slides.single.id;
    final bus = PresentationCommandBus(original.withMetadata(
      PresentationMetadataStore(
        presentationId: 'p',
        activities: [activity(slideId: slideId)],
      ),
    ));

    bus.execute(PresentationCommand('presentation.duplicateSlide', {
      'slideId': slideId,
    }));

    expect(bus.document.slides, hasLength(2));
    expect(bus.document.metadata.activities, hasLength(2));
    expect(bus.document.metadata.activities.map((item) => item.slideId).toSet(),
        hasLength(2));
    expect(bus.document.metadata.activities.map((item) => item.id).toSet(),
        hasLength(2));
    bus.dispose();
  });

  test('deleting a slide removes its activities from the metadata store', () {
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: []),
        SlideData(index: 1, elements: []),
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final original = PresentationDocument.fromPresentation(source);
    final deletedId = original.slides.first.id;
    final bus = PresentationCommandBus(original.withMetadata(
      PresentationMetadataStore(
        presentationId: 'p',
        activities: [activity(slideId: deletedId)],
      ),
    ));

    bus.execute(PresentationCommand('presentation.deleteSlide', {
      'slideId': deletedId,
    }));

    expect(bus.document.slides.map((slide) => slide.id),
        isNot(contains(deletedId)));
    expect(bus.document.metadata.activities, isEmpty);
    bus.dispose();
  });
}
