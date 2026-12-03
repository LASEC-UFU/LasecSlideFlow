import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_definition.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_marker.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/pptx_parser.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_tools.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/interactive_activity.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_metadata_store.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/pptx_document_writer.dart';

String _marker(Map<String, Object?> json, {String accessible = ''}) {
  final payload =
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  final marker = '{QUIZ}\nquiz_data=$payload';
  return accessible.isEmpty ? marker : '$accessible\n$marker';
}

Map<String, dynamic> _payload(String marker) {
  final encoded = PptxQuizMarker.parse(marker)!.option(['data'])!;
  return jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(encoded))))
      as Map<String, dynamic>;
}

final _blank = Uint8List.fromList(
    File('assets/blank_presentation.pptx').readAsBytesSync());

/// Writes a deck with one valid Quiz, then replaces the AltText payload in
/// the slide XML with [marker]'s payload, as an older or newer tool would.
Uint8List _deckWithMarker(String marker) {
  final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(PptxParser().parse(_blank)));
  const placeholder = PptxQuizDefinition(question: 'placeholder');
  bus.execute(PresentationCommand(
      'quiz.insert', {'marker': placeholder.toMarker(), 'index': 0}));
  final written =
      PptxDocumentWriter().write(original: _blank, document: bus.document);
  bus.dispose();
  final placeholderPayload =
      PptxQuizMarker.parse(placeholder.toMarker())!.option(['data'])!;
  final replacement = PptxQuizMarker.parse(marker)!.option(['data'])!;
  final input = ZipDecoder().decodeBytes(written);
  final output = Archive();
  var replaced = 0;
  for (final file in input.files.where((file) => file.isFile)) {
    var bytes = Uint8List.fromList(file.content as List<int>);
    if (file.name.startsWith('ppt/slides/slide') &&
        file.name.endsWith('.xml')) {
      final xml = utf8.decode(bytes);
      if (xml.contains(placeholderPayload)) {
        replaced++;
        bytes = Uint8List.fromList(
            utf8.encode(xml.replaceAll(placeholderPayload, replacement)));
      }
    }
    output.addFile(ArchiveFile(file.name, bytes.length, bytes));
  }
  expect(replaced, 1, reason: 'fixture must contain exactly one Quiz slide');
  return Uint8List.fromList(ZipEncoder().encodeBytes(output));
}

List<String> _markers(Uint8List pptx) => [
      for (final slide in PptxParser().parse(pptx).slides)
        for (final element in slide.elements)
          if (switch (element) {
                ShapeElement(:final altText) => altText,
                ImageElement(:final altText) => altText,
                _ => null,
              }
              case final alt? when PptxQuizMarker.parse(alt) != null)
            alt,
    ];

void main() {
  group('marker decoding and migration', () {
    test('v0 option-only marker migrates to v1 deterministically', () {
      const legacy = '{QUIZ}\nquiz_tempo=45\nquiz_tipo=truefalse\nquiz_dev=sim';
      final v0 = PptxQuizDefinition.fromMarker(legacy);
      expect(v0.status, QuizDefinitionStatus.legacyOptions);
      expect(v0.isSupported, isTrue);
      expect(v0.durationSeconds, 45);
      expect(v0.type, 'truefalse');
      expect(v0.developerMode, isTrue);

      final v1Marker = v0.toMarker(existingDescription: legacy);
      final v1 = PptxQuizDefinition.fromMarker(v1Marker);
      expect(v1.status, QuizDefinitionStatus.valid);
      expect(_payload(v1Marker)['schemaVersion'], 1);
      expect(v1.durationSeconds, 45);
      expect(v1.type, 'truefalse');
      // Idempotent once advanced.
      expect(v1.toMarker(existingDescription: v1Marker), v1Marker);
      expect(v1.validate(), isEmpty);
    });

    test('v1 read and rewrite is idempotent and keeps unknown fields', () {
      final source = _marker({
        'schemaVersion': 1,
        'question': 'Q',
        'choices': ['A', 'B', 'C', 'D', 'E'],
        'correctIndex': 4,
        'type': 'multichoice',
        'mode': 'local',
        'futureOption': {'keep': true},
      }, accessible: 'Texto acessível');
      final once = PptxQuizDefinition.fromMarker(source)
          .toMarker(existingDescription: source);
      final twice = PptxQuizDefinition.fromMarker(once)
          .toMarker(existingDescription: once);
      expect(twice, once);
      expect(_payload(once)['futureOption'], {'keep': true});
      expect(_payload(once)['correctIndex'], 4);
      expect(PptxQuizDefinition.removeMarker(once), 'Texto acessível');
    });

    test('credentials from legacy v1 are never written back', () {
      final source = _marker({
        'schemaVersion': 1,
        'question': 'Q',
        'studentPassword': 'turma-2024',
        'plugin': {
          'wstoken': 'abc',
          'label': 'mantido',
          'nested': [
            {'apiKey': 'x', 'ok': 1}
          ]
        },
      });
      final definition = PptxQuizDefinition.fromMarker(source);
      expect(definition.hadLegacyCredentials, isTrue);
      final written = definition.toMarker();
      final json = jsonEncode(_payload(written));
      for (final secret in ['turma-2024', 'studentPassword', 'wstoken', 'abc', 'apiKey']) {
        expect(json, isNot(contains(secret)), reason: secret);
      }
      expect(_payload(written)['plugin']['label'], 'mantido');
      expect(_payload(written)['plugin']['nested'], [
        {'ok': 1}
      ]);
      expect(PptxQuizDefinition.fromMarker(written).hadLegacyCredentials,
          isFalse);
    });

    test('new Quiz markers carry no password at all', () {
      final json = _payload(const PptxQuizDefinition(question: 'Q').toMarker());
      expect(json.keys.where(PptxQuizDefinition.isCredentialKey), isEmpty);
    });

    test('future schema version is preserved byte for byte and not runnable',
        () {
      final future = _marker({
        'schemaVersion': 2,
        'question': 'Nova',
        'newShape': {'x': 1}
      }, accessible: 'Descrição');
      final definition = PptxQuizDefinition.fromMarker(future);
      expect(definition.status, QuizDefinitionStatus.unsupportedVersion);
      expect(definition.isSupported, isFalse);
      expect(definition.unsupportedReason, isNotNull);
      expect(definition.validate(), isNotEmpty);
      expect(definition.toMarker(existingDescription: 'outra'), future);
      expect(definition.copyWith(question: 'editado').toMarker(), future);
    });

    test('corrupt quiz_data is preserved and not runnable', () {
      const corrupt = '{QUIZ}\nquiz_data=%%%não-base64%%%';
      final definition = PptxQuizDefinition.fromMarker(corrupt);
      expect(definition.status, QuizDefinitionStatus.malformed);
      expect(definition.toMarker(), corrupt);
      const notAnObject = '{QUIZ}\nquiz_data=WzEsMl0'; // [1,2]
      expect(PptxQuizDefinition.fromMarker(notAnObject).status,
          QuizDefinitionStatus.malformed);
    });

    test('out-of-range and ill-typed values are reported, not hidden', () {
      final definition = PptxQuizDefinition.fromMarker(_marker({
        'schemaVersion': 1,
        'choices': ['A', 'B'],
        'correctIndex': 9,
        'points': -3,
        'durationSeconds': 'abc',
        'type': 'Not A Type!',
        'mode': 'cloud',
      }));
      expect(definition.isSupported, isTrue);
      expect(definition.correctIndex, lessThan(definition.choices.length));
      expect(definition.points, 0);
      expect(definition.durationSeconds, 30);
      final issues = definition.validate().join('\n');
      for (final key in ['correctIndex', 'points', 'durationSeconds', 'tipo', 'modo']) {
        expect(issues, contains(key));
      }
    });

    test('Moodle URL with embedded credentials is rejected', () {
      expect(
          const PptxQuizDefinition(
                  mode: 'moodle',
                  moodleBaseUrl: 'https://user:pw@moodle.example')
              .validate(),
          isNotEmpty);
      expect(
          const PptxQuizDefinition(
                  mode: 'moodle',
                  moodleBaseUrl: 'https://moodle.example/?wstoken=abc')
              .validate(),
          isNotEmpty);
      expect(
          const PptxQuizDefinition(
                  mode: 'moodle',
                  moodleBaseUrl: 'https://moodle.example',
                  moodleCourseId: 3,
                  moodleQuizId: 9)
              .validate(),
          isEmpty);
    });
  });

  group('command bus rejects unsafe Quiz writes', () {
    late PresentationCommandBus bus;
    late PresentationTools tools;
    setUp(() {
      bus = PresentationCommandBus(
          PresentationDocument.fromPresentation(PptxParser().parse(_blank)));
      tools = PresentationTools(bus);
    });
    tearDown(() => bus.dispose());

    test('insert refuses future versions, credentials and invalid data', () {
      for (final marker in [
        _marker({'schemaVersion': 2, 'question': 'x'}),
        _marker({'schemaVersion': 1, 'studentPassword': '123456'}),
        _marker({'schemaVersion': 1, 'mode': 'cloud'}),
        '{QUIZ}\nquiz_data=%%%',
      ]) {
        final before = bus.document.slides.length;
        final result = tools.call('quiz.insert', {'marker': marker, 'index': 0});
        expect(result['ok'], isFalse, reason: marker);
        expect(bus.document.slides.length, before);
      }
      expect(
          tools.call('quiz.insert', {
            'marker': const PptxQuizDefinition(question: 'ok').toMarker(),
            'index': 0
          })['ok'],
          isTrue);
    });
  });

  group('PPTX round trip of legacy and future markers', () {
    test('future-version Quiz survives open/save/reopen untouched', () {
      final future = _marker({
        'schemaVersion': 2,
        'question': 'Criado no futuro',
        'blocks': [1, 2, 3]
      });
      final deck = _deckWithMarker(future);
      final document = PresentationDocument.fromPresentation(
          PptxParser().parse(deck));
      expect(
          document.metadata.activities.where((a) => a.type == 'quiz'), isEmpty,
          reason: 'no canonical record may be derived from an unknown version');
      final saved =
          PptxDocumentWriter().write(original: deck, document: document);
      expect(_markers(saved), [future]);

      // A Desktop edit attempt is refused and leaves the marker intact.
      final bus = PresentationCommandBus(
          PresentationDocument.fromPresentation(PptxParser().parse(saved)));
      addTearDown(bus.dispose);
      final slide = bus.document.slides.first;
      final result = PresentationTools(bus).call('quiz.configure', {
        'slideId': slide.id,
        'marker': const PptxQuizDefinition(question: 'sobrescrever').toMarker(),
      });
      expect(result['ok'], isFalse);
      expect(
          _markers(PptxDocumentWriter()
              .write(original: saved, document: bus.document)),
          [future]);
    });

    test('legacy password is removed on the first Desktop save', () {
      final legacy = _marker({
        'schemaVersion': 1,
        'question': 'Antiga',
        'choices': ['A', 'B', 'C', 'D'],
        'correctIndex': 1,
        'studentPassword': 'senha-da-turma',
        'pluginOption': {'preserve': true},
      });
      final deck = _deckWithMarker(legacy);
      final document = PresentationDocument.fromPresentation(
          PptxParser().parse(deck));
      final saved =
          PptxDocumentWriter().write(original: deck, document: document);
      final marker = _markers(saved).single;
      final json = _payload(marker);
      expect(jsonEncode(json), isNot(contains('senha-da-turma')));
      expect(json.containsKey('studentPassword'), isFalse);
      expect(json['question'], 'Antiga');
      expect(json['correctIndex'], 1);
      expect(json['pluginOption'], {'preserve': true});

      final reopened = PresentationDocument.fromPresentation(
          PptxParser().parse(saved));
      final quiz =
          reopened.metadata.activities.singleWhere((a) => a.type == 'quiz');
      expect(jsonEncode(quiz.data), isNot(contains('senha-da-turma')));
      // Saving again is stable (idempotent migration).
      expect(
          _markers(PptxDocumentWriter()
              .write(original: saved, document: reopened)),
          [marker]);
    });

    test('v0 option marker deck reopens as a runnable Quiz', () {
      final document = PresentationDocument.fromPresentation(PptxParser()
          .parse(_deckWithMarker(_marker({'schemaVersion': 1}))));
      expect(document.metadata.activities.where((a) => a.type == 'quiz'),
          hasLength(1));
    });
  });

  group('canonical Quiz record validation', () {
    final registry = createInteractiveActivityRegistry();
    InteractiveActivity quiz(Map<String, Object?> data) => InteractiveActivity(
        id: 'q', slideId: 's', type: 'quiz', schemaVersion: 1, data: data);

    test('accepts a migrated v1 record with unknown fields', () {
      expect(
          registry.normalize(quiz({
            'question': 'Q',
            'choices': ['A', 'B'],
            'correctIndex': 1,
            'points': 2,
            'durationSeconds': 30,
            'type': 'multichoice',
            'mode': 'local',
            'legacyElementKey': 'slide:7',
            'futureField': [1],
          })),
          isNotNull);
    });

    test('rejects credentials, bad indices, types and ranges', () {
      for (final data in <Map<String, Object?>>[
        {'studentPassword': 'x'},
        {
          'extra': {'moodleToken': 't'}
        },
        {
          'choices': ['A'],
          'correctIndex': 1
        },
        {'points': -1},
        {'durationSeconds': 100000},
        {'type': 'Bad Type'},
        {'mode': 'cloud'},
        {'showFeedback': 'yes'},
        {'moodleBaseUrl': 'ftp://x'},
        {'moodleCourseId': 0},
        {'schemaVersion': 1, 'choices': 'A,B'},
      ]) {
        expect(() => registry.normalize(quiz(data)), throwsFormatException,
            reason: '$data');
      }
    });

    test('future canonical schema version does not validate', () {
      expect(
          () => registry.normalize(InteractiveActivity(
              id: 'q', slideId: 's', type: 'quiz', schemaVersion: 2, data: {})),
          throwsFormatException);
    });
  });
}
