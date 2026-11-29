import 'presentation_command_bus.dart';
import '../infrastructure/project_codec.dart';
import '../infrastructure/presentation_package.dart';
import '../domain/presentation_document.dart';
import '../../parsers/pptx_parser.dart';
import 'dart:convert';

/// Provider-neutral catalog. Both schemas and execution use stable tool names.
class PresentationTools {
  final PresentationCommandBus bus;
  PresentationTools(this.bus);

  static const _inputs = <String, Map<String, String>>{
    'text.changeStyle': {
      'slideId': 'string',
      'elementId': 'string',
      'fontSize': 'number',
      'color': 'string',
      'bold': 'boolean',
    },
    'slide.setBackground': {'slideId': 'string', 'color': 'string'},
    'shape.create': {
      'slideId': 'string',
      'geometry': 'string',
      'color': 'string',
      'x': 'number',
      'y': 'number',
      'width': 'number',
      'height': 'number',
    },
    'image.create': {
      'slideId': 'string',
      'base64': 'string',
      'mimeType': 'string',
      'description': 'string',
      'x': 'number',
      'y': 'number',
      'width': 'number',
      'height': 'number',
    },
    'import.pptx': {'base64': 'string'},
    'import.package': {'base64': 'string'},
    'export.package': {},
    'import.xml': {'xml': 'string'},
    'animation.add': {
      'slideId': 'string',
      'elementId': 'string',
      'effect': 'string',
      'trigger': 'string',
      'duration': 'number',
      'delay': 'number',
      'value': 'number',
    },
    'animation.update': {
      'slideId': 'string',
      'animationId': 'string',
      'elementId': 'string',
      'effect': 'string',
      'trigger': 'string',
      'duration': 'number',
      'delay': 'number',
      'value': 'number',
    },
    'animation.remove': {'slideId': 'string', 'animationId': 'string'},
    'animation.reorder': {
      'slideId': 'string',
      'animationId': 'string',
      'index': 'integer',
    },
    'project.export': {},
    'project.open': {'project': 'string'},
    'notes.get': {'slideId': 'string'},
    'notes.set': {'slideId': 'string', 'text': 'string'},
    'presentation.reorderSlide': {'slideId': 'string', 'index': 'integer'},
    'presentation.getDocument': {},
    'presentation.getCurrentSlide': {},
    'presentation.getSelectedElements': {},
    'presentation.createSlide': {},
    'presentation.deleteSlide': {'slideId': 'string'},
    'presentation.duplicateSlide': {'slideId': 'string'},
    'presentation.selectSlide': {'slideId': 'string'},
    'element.select': {'elementId': 'string'},
    'text.create': {
      'slideId': 'string',
      'text': 'string',
      'x': 'number',
      'y': 'number',
      'width': 'number',
      'height': 'number',
    },
    'text.update': {
      'slideId': 'string',
      'elementId': 'string',
      'text': 'string',
    },
    'element.move': {
      'slideId': 'string',
      'elementId': 'string',
      'x': 'number',
      'y': 'number',
    },
    'element.resize': {
      'slideId': 'string',
      'elementId': 'string',
      'width': 'number',
      'height': 'number',
    },
    'element.rotate': {
      'slideId': 'string',
      'elementId': 'string',
      'rotation': 'number',
    },
    'element.changeOpacity': {
      'slideId': 'string',
      'elementId': 'string',
      'opacity': 'number',
    },
    'element.changeLayer': {
      'slideId': 'string',
      'elementId': 'string',
      'index': 'integer',
    },
    'element.setVisible': {
      'slideId': 'string',
      'elementId': 'string',
      'visible': 'boolean',
    },
    'element.setLocked': {
      'slideId': 'string',
      'elementId': 'string',
      'locked': 'boolean',
    },
    'element.delete': {'slideId': 'string', 'elementId': 'string'},
    'element.duplicate': {'slideId': 'string', 'elementId': 'string'},
    'history.undo': {},
    'history.redo': {},
  };

  List<Map<String, Object?>> get schemas => [
        for (final entry in _inputs.entries)
          {
            'name': entry.key,
            'description':
                'Editor: ${entry.key}. Coordenadas em pixels de canvas; IDs do documento atual.',
            'parameters': {
              'type': 'object',
              'additionalProperties': false,
              'properties': {
                for (final p in entry.value.entries) p.key: {'type': p.value},
              },
              'required': entry.value.keys.toList(),
            },
          },
      ];

  Map<String, Object?> call(
    String name,
    Map<String, Object?> input, {
    CommandOrigin origin = CommandOrigin.agent,
  }) {
    try {
      _validate(name, input);
      switch (name) {
        case 'import.pptx':
        case 'import.package':
        case 'import.xml':
          try {
            final parser = PptxParser();
            final document = name == 'import.pptx'
                ? PresentationDocument.fromPresentation(
                    parser.parse(base64Decode(input['base64'] as String)),
                  )
                : name == 'import.package'
                    ? PresentationPackage().decode(
                        base64Decode(input['base64'] as String),
                      )
                    : PresentationPackage()
                        .decodeXml(input['xml'] as String, {});
            bus.replaceDocument(document, origin: origin);
            return {
              'ok': true,
              'document': document.describe(),
              'warnings': parser.warnings,
            };
          } catch (e) {
            return {
              'ok': false,
              'code': 'invalid_import',
              'message': 'NÃ£o foi possÃ­vel abrir: $e',
            };
          }
        case 'export.package':
          return {
            'ok': true,
            'base64': base64Encode(PresentationPackage().encode(bus.document)),
          };
        case 'project.export':
          return {
            'ok': true,
            'project': PresentationProjectCodec().encode(bus.document),
          };
        case 'project.open':
          bus.replaceDocument(
            PresentationProjectCodec().decode(input['project'] as String),
            origin: origin,
          );
        case 'notes.get':
          final slide = bus.document.slides
              .where((s) => s.id == input['slideId'])
              .firstOrNull;
          if (slide == null) {
            throw const CommandFailure('not_found', 'Slide nÃ£o encontrado.');
          }
          return {'ok': true, 'notes': slide.notes};
        case 'presentation.getDocument':
          return {'ok': true, 'document': bus.document.describe()};
        case 'presentation.getCurrentSlide':
          return {
            'ok': true,
            'slideId': bus.currentSlideId,
            'layers':
                bus.currentSlide?.layers.map((e) => e.describe()).toList(),
          };
        case 'presentation.getSelectedElements':
          return {
            'ok': true,
            'elements': bus.currentSlide?.layers
                    .where((e) => bus.selection.contains(e.id))
                    .map((e) => e.describe())
                    .toList() ??
                [],
          };
        case 'presentation.selectSlide':
          bus.selectSlide(input['slideId'] as String);
        case 'element.select':
          bus.selectElements([input['elementId'] as String]);
        case 'history.undo':
          bus.undo();
        case 'history.redo':
          bus.redo();
        default:
          bus.execute(PresentationCommand(name, input), origin: origin);
      }
      return {'ok': true, 'document': bus.document.describe()};
    } on CommandFailure catch (e) {
      return {'ok': false, 'code': e.code, 'message': e.message};
    } on FormatException catch (e) {
      return {'ok': false, 'code': 'invalid_project', 'message': e.message};
    }
  }

  void _validate(String name, Map<String, Object?> input) {
    final fields = _inputs[name];
    if (fields == null) {
      throw CommandFailure('unknown_tool', 'Ferramenta indisponÃ­vel: $name');
    }
    if (input.keys.any((key) => !fields.containsKey(key))) {
      throw const CommandFailure('invalid_input', 'Argumento desconhecido.');
    }
    for (final entry in fields.entries) {
      final v = input[entry.key];
      final valid = switch (entry.value) {
        'string' => v is String,
        'number' => v is num && v.isFinite,
        'integer' => v is int,
        'boolean' => v is bool,
        _ => false,
      };
      if (!valid) {
        throw CommandFailure('invalid_input', 'Campo ${entry.key} invÃ¡lido.');
      }
    }
  }
}
