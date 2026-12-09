import '../../../core/utils/quiz_slide_document.dart';
import 'presentation_command_bus.dart';
import '../infrastructure/project_codec.dart';
import '../infrastructure/presentation_package.dart';
import '../infrastructure/pptx_document_writer.dart';
import '../infrastructure/pptx_output_validator.dart';
import '../infrastructure/dashboard_package.dart';
import '../domain/presentation_document.dart';
import '../../parsers/pptx_parser.dart';
import '../../render/ooxml_geometry.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';

/// Provider-neutral catalog. Both schemas and execution use stable tool names.
class PresentationTools {
  final PresentationCommandBus bus;
  final void Function()? onBeforeSourceChanged;
  final void Function(Uint8List? originalPptx)? onSourceChanged;
  final Future<Map<String, Object?>> Function(String, Map<String, Object?>)?
      onRuntimeCommand;
  Uint8List? _originalPptx;
  List<PresentationLayer>? _clipboard;
  String? _clipboardSlideId;
  int? _clipboardSourceIndex;
  int _pasteCount = 0;
  PresentationTools(this.bus,
      {Uint8List? originalPptx,
      this.onBeforeSourceChanged,
      this.onSourceChanged,
      this.onRuntimeCommand})
      : _originalPptx = originalPptx;

  static const _inputs = <String, Map<String, String>>{
    'activity.upsert': {
      'slideId': 'string',
      'type': 'string',
      'schemaVersion': 'integer',
      'data': 'object',
    },
    'activity.remove': {'activityId': 'string'},
    'dashboard.import': {'slideId': 'string', 'base64': 'string'},
    'dashboard.insert': {'index': 'integer', 'base64': 'string'},
    'python.insert': {'index': 'integer'},
    'quiz.insert': {'marker': 'string', 'index': 'integer'},
    'quiz.configure': {'slideId': 'string', 'marker': 'string'},
    'quiz.importXml': {'xml': 'string', 'index': 'integer'},
    'quiz.openSession': {'slideId': 'string'},
    'quiz.getSession': {},
    'quiz.releaseQuestion': {'index': 'integer'},
    'quiz.closeQuestion': {},
    'quiz.resetSession': {},
    'quiz.finishSession': {},
    'quiz.getPendingReviews': {},
    'quiz.gradeAnswer': {'answerId': 'integer', 'score': 'integer'},
    'quiz.setStudentPassword': {'password': 'string'},
    'presentation.openFile': {},
    'presentation.saveFile': {},
    'presentation.startShow': {'fromStart': 'boolean', 'presenter': 'boolean'},
    'presentation.chooseAudienceDisplay': {},
    'quiz.importXmlFile': {},
    'quiz.connectMoodle': {'slideId': 'string'},
    'quiz.editQuestion': {'slideId': 'string'},
    'text.changeStyle': {
      'slideId': 'string',
      'elementId': 'string',
    },
    'text.setLayout': {
      'slideId': 'string',
      'elementId': 'string',
    },
    'text.setParagraphFormat': {
      'slideId': 'string',
      'elementId': 'string',
      'paragraphIndex': 'integer',
    },
    'slide.setBackground': {'slideId': 'string', 'color': 'string'},
    'slide.setHidden': {'slideId': 'string', 'hidden': 'boolean'},
    'shape.setFill': {
      'slideId': 'string',
      'elementId': 'string',
      'color': 'string',
    },
    'shape.setFillAlpha': {
      'slideId': 'string',
      'elementId': 'string',
      'alpha': 'number',
    },
    'shape.setGradient': {
      'slideId': 'string',
      'elementId': 'string',
      'startColor': 'string',
      'endColor': 'string',
      'angleDeg': 'number',
    },
    'shape.setGradientStop': {
      'slideId': 'string',
      'elementId': 'string',
      'stopIndex': 'integer',
      'color': 'string',
      'position': 'number',
    },
    'shape.setGradientAngle': {
      'slideId': 'string',
      'elementId': 'string',
      'angleDeg': 'number',
    },
    'element.setOuterShadow': {
      'slideId': 'string',
      'elementId': 'string',
      'color': 'string',
      'alpha': 'number',
      'blurPt': 'number',
      'distancePt': 'number',
      'angleDeg': 'number',
    },
    'element.removeOuterShadow': {
      'slideId': 'string',
      'elementId': 'string',
    },
    'shape.setOutline': {
      'slideId': 'string',
      'elementId': 'string',
      'color': 'string',
      'widthPt': 'number',
    },
    'slide.setTransition': {
      'slideId': 'string',
      'type': 'string',
      'durationMs': 'integer',
      'advanceOnClick': 'boolean',
      'advanceAfterMs': 'integer',
    },
    'shape.create': {
      'slideId': 'string',
      'geometry': 'string',
      'color': 'string',
      'x': 'number',
      'y': 'number',
      'width': 'number',
      'height': 'number',
    },
    'connector.create': {
      'slideId': 'string',
      'kind': 'string',
      'color': 'string',
      'widthPt': 'number',
      'dash': 'string',
      'startArrow': 'string',
      'endArrow': 'string',
      'x': 'number',
      'y': 'number',
      'width': 'number',
      'height': 'number',
    },
    'connector.attach': {
      'slideId': 'string',
      'elementId': 'string',
      'startElementId': 'string',
      'endElementId': 'string',
      'startSiteIndex': 'integer',
      'endSiteIndex': 'integer',
    },
    'shape.listPresets': {},
    'table.create': {
      'slideId': 'string',
      'rows': 'integer',
      'columns': 'integer',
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
    'image.setCrop': {
      'slideId': 'string',
      'elementId': 'string',
      'left': 'number',
      'top': 'number',
      'right': 'number',
      'bottom': 'number',
    },
    'image.setAlpha': {
      'slideId': 'string',
      'elementId': 'string',
      'alpha': 'number',
    },
    'image.setBorder': {
      'slideId': 'string',
      'elementId': 'string',
      'color': 'string',
      'widthPt': 'number',
    },
    'image.replace': {
      'slideId': 'string',
      'elementId': 'string',
      'base64': 'string',
      'mimeType': 'string',
    },
    'import.pptx': {'base64': 'string'},
    'import.package': {'base64': 'string'},
    'export.package': {},
    'export.pptx': {},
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
    'element.selectMany': {'elementIds': 'string[]'},
    'element.moveSelection': {'dx': 'number', 'dy': 'number'},
    'element.alignSelection': {'mode': 'string'},
    'element.distributeSelection': {'axis': 'string'},
    'element.setGroupFrame': {
      'slideId': 'string',
      'elementId': 'string',
      'x': 'number',
      'y': 'number',
      'width': 'number',
      'height': 'number',
    },
    'element.rotateGroup': {
      'slideId': 'string',
      'elementId': 'string',
      'deltaDeg': 'number',
    },
    'element.groupSelection': {},
    'element.ungroupSelection': {},
    'element.copySelection': {},
    'element.cutSelection': {},
    'element.pasteSelection': {},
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
    'text.updateRun': {
      'slideId': 'string',
      'elementId': 'string',
      'paragraphIndex': 'integer',
      'runIndex': 'integer',
      'text': 'string',
    },
    'text.setHyperlink': {
      'slideId': 'string',
      'elementId': 'string',
      'paragraphIndex': 'integer',
      'runIndex': 'integer',
      'url': 'string',
    },
    'table.updateCellRun': {
      'slideId': 'string',
      'elementId': 'string',
      'rowIndex': 'integer',
      'cellIndex': 'integer',
      'paragraphIndex': 'integer',
      'runIndex': 'integer',
      'text': 'string',
    },
    'table.changeCellRunStyle': {
      'slideId': 'string',
      'elementId': 'string',
      'rowIndex': 'integer',
      'cellIndex': 'integer',
      'paragraphIndex': 'integer',
      'runIndex': 'integer',
    },
    'table.fillEmptyCell': {
      'slideId': 'string',
      'elementId': 'string',
      'rowIndex': 'integer',
      'cellIndex': 'integer',
      'text': 'string',
    },
    'table.setCellFill': {
      'slideId': 'string',
      'elementId': 'string',
      'rowIndex': 'integer',
      'cellIndex': 'integer',
      'color': 'string',
    },
    'table.setCellFillAlpha': {
      'slideId': 'string',
      'elementId': 'string',
      'rowIndex': 'integer',
      'cellIndex': 'integer',
      'alpha': 'number',
    },
    'table.insertRow': {
      'slideId': 'string',
      'elementId': 'string',
      'index': 'integer',
    },
    'table.deleteRow': {
      'slideId': 'string',
      'elementId': 'string',
      'index': 'integer',
    },
    'table.insertColumn': {
      'slideId': 'string',
      'elementId': 'string',
      'index': 'integer',
    },
    'table.deleteColumn': {
      'slideId': 'string',
      'elementId': 'string',
      'index': 'integer',
    },
    'table.mergeCells': {
      'slideId': 'string',
      'elementId': 'string',
      'rowIndex': 'integer',
      'cellIndex': 'integer',
      'rowSpan': 'integer',
      'columnSpan': 'integer',
    },
    'table.unmergeCell': {
      'slideId': 'string',
      'elementId': 'string',
      'rowIndex': 'integer',
      'cellIndex': 'integer',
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
    'element.setQuizMarker': {
      'slideId': 'string',
      'elementId': 'string',
      'marker': 'string',
    },
    'element.duplicate': {'slideId': 'string', 'elementId': 'string'},
    'history.undo': {},
    'history.redo': {},
  };

  static const _optionalInputs = <String, Map<String, String>>{
    'activity.upsert': {'activityId': 'string'},
    'dashboard.import': {
      'displayMode': 'string',
      'replaceActivityId': 'string',
    },
    'dashboard.insert': {'displayMode': 'string'},
    'python.insert': {'code': 'string'},
    'quiz.importXml': {'layout': 'string'},
    'text.create': {'description': 'string'},
    'connector.create': {
      'startElementId': 'string',
      'endElementId': 'string',
      'startSiteIndex': 'integer',
      'endSiteIndex': 'integer',
    },
    'shape.setOutline': {
      'dash': 'string',
      'startArrow': 'string',
      'endArrow': 'string',
    },
    'text.changeStyle': {
      'fontSize': 'number',
      'color': 'string',
      'bold': 'boolean',
      'italic': 'boolean',
      'underline': 'boolean',
      'strikethrough': 'boolean',
      'fontFamily': 'string',
    },
    'table.changeCellRunStyle': {
      'fontSize': 'number',
      'color': 'string',
      'fontFamily': 'string',
      'bold': 'boolean',
      'italic': 'boolean',
      'underline': 'boolean',
      'strikethrough': 'boolean',
    },
    'text.setLayout': {
      'horizontal': 'string',
      'vertical': 'string',
      'orientation': 'string',
      'wrap': 'boolean',
      'marginLeftPt': 'number',
      'marginRightPt': 'number',
      'marginTopPt': 'number',
      'marginBottomPt': 'number',
    },
    'text.setParagraphFormat': {
      'spaceBeforePt': 'number',
      'spaceAfterPt': 'number',
      'lineSpacingPt': 'number',
      'leftIndentPt': 'number',
      'firstLineIndentPt': 'number',
      'level': 'integer',
      'bulletStyle': 'string',
      'bulletChar': 'string',
      'numberScheme': 'string',
      'numberStart': 'integer',
    },
  };

  List<Map<String, Object?>> get schemas => [
        for (final entry in _inputs.entries)
          if (!_runtimeNames.contains(entry.key) || onRuntimeCommand != null)
            {
              'name': entry.key,
              'description':
                  'Editor: ${entry.key}. Coordenadas em pixels de canvas; IDs do documento atual.',
              'parameters': {
                'type': 'object',
                'additionalProperties': false,
                'properties': {
                  for (final p in entry.value.entries)
                    p.key: p.value == 'string[]'
                        ? {
                            'type': 'array',
                            'items': {'type': 'string'}
                          }
                        : p.value == 'object'
                            ? {'type': 'object'}
                            : {'type': p.value},
                  for (final p in (_optionalInputs[entry.key] ?? {}).entries)
                    p.key: {'type': p.value},
                },
                'required': entry.value.keys.toList(),
              },
            },
      ];

  static const _runtimeNames = {
    'presentation.openFile',
    'presentation.saveFile',
    'presentation.startShow',
    'presentation.chooseAudienceDisplay',
    'quiz.importXmlFile',
    'quiz.connectMoodle',
    'quiz.editQuestion',
    'quiz.openSession',
    'quiz.getSession',
    'quiz.releaseQuestion',
    'quiz.closeQuestion',
    'quiz.resetSession',
    'quiz.finishSession',
    'quiz.getPendingReviews',
    'quiz.gradeAnswer',
    'quiz.setStudentPassword',
  };

  Future<Map<String, Object?>> invoke(String name, Map<String, Object?> input,
      {CommandOrigin origin = CommandOrigin.agent}) async {
    if (!_runtimeNames.contains(name)) return call(name, input, origin: origin);
    try {
      _validate(name, input);
      final callback = onRuntimeCommand;
      if (callback == null) {
        throw const CommandFailure(
            'unavailable', 'Sessão de Quiz indisponível neste ambiente.');
      }
      return await callback(name, input);
    } catch (error) {
      return {'ok': false, 'message': '$error'};
    }
  }

  Map<String, Object?> call(
    String name,
    Map<String, Object?> input, {
    CommandOrigin origin = CommandOrigin.agent,
  }) {
    try {
      _validate(name, input);
      switch (name) {
        case 'dashboard.insert':
        case 'python.insert':
          final before = bus.document.slides.map((s) => s.id).toSet();
          bus.execute(
              PresentationCommand(name, {
                'index': input['index'],
                if (name == 'dashboard.insert')
                  'packageBytes': base64Decode(input['base64'] as String),
                if (input['displayMode'] != null)
                  'displayMode': input['displayMode'],
                if (input['code'] != null) 'code': input['code'],
              }),
              origin: origin);
          final slide =
              bus.document.slides.firstWhere((s) => !before.contains(s.id));
          final activity = bus.document.metadata.activities
              .lastWhere((item) => item.slideId == slide.id);
          return {
            'ok': true,
            'slideId': slide.id,
            'activityId': activity.id,
            'type': activity.type,
          };
        case 'dashboard.import':
          final packageBytes = base64Decode(input['base64'] as String);
          final package = DashboardPackage.decode(packageBytes);
          final slideId = input['slideId'] as String;
          final displayMode = input['displayMode'] ?? 'inline';
          bus.execute(
              PresentationCommand('dashboard.import', {
                'slideId': slideId,
                'packageBytes': packageBytes,
                'displayMode': displayMode,
                if (input['replaceActivityId'] is String)
                  'replaceActivityId': input['replaceActivityId'],
              }),
              origin: origin);
          return {
            'ok': true,
            'activityId': input['replaceActivityId'] ??
                bus.document.metadata.activities.last.id,
            'packageId': package.packageId,
            'sha256': sha256.convert(packageBytes).toString(),
          };
        case 'quiz.importXml':
          final layout = input['layout'] ?? 'singleQuiz';
          if (layout != 'singleQuiz' && layout != 'questionSlides') {
            throw const FormatException('Use singleQuiz ou questionSlides.');
          }
          final definitions = layout == 'singleQuiz'
              ? [QuizSlideDocument.importQuestionnaire(input['xml'] as String)]
              : QuizSlideDocument.importXml(input['xml'] as String);
          if (definitions.isEmpty) {
            throw const FormatException('O arquivo n?o cont?m quest?es.');
          }
          bus.executeBatch([
            for (var i = 0; i < definitions.length; i++)
              PresentationCommand('quiz.insert', {
                'marker': definitions[i].toMarker(),
                'index': (input['index'] as int) + i,
              }),
          ], origin: origin);

        case 'shape.listPresets':
          return {'ok': true, 'presets': OoxmlGeometry.presetNames};
        case 'import.pptx':
          return importPptxBytes(
            base64Decode(input['base64'] as String),
            origin: origin,
          );
        case 'import.package':
        case 'import.xml':
          try {
            final parser = PptxParser();
            const Uint8List? pptxBytes = null;
            final document = name == 'import.package'
                ? PresentationPackage().decode(
                    base64Decode(input['base64'] as String),
                  )
                : PresentationPackage().decodeXml(input['xml'] as String, {});
            onBeforeSourceChanged?.call();
            bus.replaceDocument(document, origin: origin);
            _clipboard = null;
            _clipboardSlideId = null;
            _clipboardSourceIndex = null;
            _originalPptx = pptxBytes;
            onSourceChanged?.call(pptxBytes);
            return {
              'ok': true,
              'document': document.describe(),
              'warnings': parser.warnings,
            };
          } catch (e) {
            return {
              'ok': false,
              'code': 'invalid_import',
              'message': 'Não foi possível abrir: $e',
            };
          }
        case 'export.package':
          return {
            'ok': true,
            'base64': base64Encode(PresentationPackage().encode(bus.document)),
          };
        case 'export.pptx':
          final original = _originalPptx;
          if (original == null) {
            return {
              'ok': false,
              'code': 'missing_pptx_source',
              'message': 'Abra um PPTX antes de exportar em PPTX.',
            };
          }
          try {
            final bytes = PptxDocumentWriter().write(
              original: original,
              document: bus.document,
            );
            PptxOutputValidator().validate(
              bytes,
              expectedSlides: bus.document.slides.length,
            );
            return {
              'ok': true,
              'base64': base64Encode(bytes),
            };
          } catch (e) {
            return {
              'ok': false,
              'code': 'export_failed',
              'message': 'Não foi possível exportar o PPTX: $e',
            };
          }
        case 'project.export':
          return {
            'ok': true,
            'project': PresentationProjectCodec().encode(bus.document),
          };
        case 'project.open':
          final document =
              PresentationProjectCodec().decode(input['project'] as String);
          onBeforeSourceChanged?.call();
          bus.replaceDocument(document, origin: origin);
          _clipboard = null;
          _clipboardSlideId = null;
          _clipboardSourceIndex = null;
          _originalPptx = null;
          onSourceChanged?.call(null);
        case 'notes.get':
          final slide = bus.document.slides
              .where((s) => s.id == input['slideId'])
              .firstOrNull;
          if (slide == null) {
            throw const CommandFailure('not_found', 'Slide não encontrado.');
          }
          return {'ok': true, 'notes': slide.notes};
        case 'presentation.getDocument':
          return {'ok': true, 'document': bus.document.describe()};
        case 'presentation.getCurrentSlide':
          return {
            'ok': true,
            'slideId': bus.currentSlideId,
            'slide': bus.currentSlide?.describe(),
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
        case 'element.selectMany':
          bus.selectElements((input['elementIds'] as List).cast<String>());
        case 'element.moveSelection':
          final slide = bus.currentSlide;
          final selected = bus.selection;
          if (slide == null || selected.isEmpty) {
            throw const CommandFailure('invalid_selection',
                'Selecione ao menos um objeto para mover.');
          }
          for (final layer in slide.layers.where((item) =>
              selected.contains(item.id) && item.content.groupIds.isNotEmpty)) {
            final groupId = layer.content.groupIds.last;
            final members = slide.layers
                .where((item) => item.content.groupIds.contains(groupId))
                .toList();
            if (members.every((item) => selected.contains(item.id)) &&
                members.any((item) => item.locked)) {
              throw const CommandFailure('locked',
                  'Desbloqueie todos os membros do grupo para movê-lo.');
            }
          }
          final movable = slide.layers
              .where((layer) => selected.contains(layer.id) && !layer.locked)
              .toList();
          if (movable.isEmpty) {
            throw const CommandFailure('locked',
                'Desbloqueie ao menos um objeto selecionado para mover.');
          }
          final dx = (input['dx'] as num).toDouble();
          final dy = (input['dy'] as num).toDouble();
          bus.executeBatch([
            for (final layer in movable)
              PresentationCommand('element.move', {
                'slideId': slide.id,
                'elementId': layer.id,
                'x': layer.x + dx,
                'y': layer.y + dy,
              }),
          ], origin: origin);
        case 'element.alignSelection':
        case 'element.distributeSelection':
          _arrangeSelection(name, input, origin);
        case 'element.groupSelection':
        case 'element.ungroupSelection':
          bus.execute(
              PresentationCommand(name, {
                'slideId': bus.currentSlideId,
                'elementIds': bus.selection.toList(),
              }),
              origin: origin);
        case 'element.copySelection':
        case 'element.cutSelection':
          final slide = bus.currentSlide;
          if (slide == null || bus.selection.isEmpty) {
            throw const CommandFailure('invalid_selection',
                'Selecione objetos para copiar ou recortar.');
          }
          final selected = slide.layers
              .where((layer) =>
                  bus.selection.contains(layer.id) &&
                  (name == 'element.copySelection' || !layer.locked))
              .toList();
          if (selected.isEmpty) {
            throw const CommandFailure(
                'locked', 'Desbloqueie ao menos um objeto para recortar.');
          }
          if (name == 'element.cutSelection') {
            bus.executeBatch([
              for (final layer in selected)
                PresentationCommand('element.delete', {
                  'slideId': slide.id,
                  'elementId': layer.id,
                }),
            ], origin: origin);
          }
          _clipboard = selected;
          _clipboardSlideId = slide.id;
          _clipboardSourceIndex = slide.source.index;
          _pasteCount = 0;
        case 'element.pasteSelection':
          final slide = bus.currentSlide;
          final copied = _clipboard;
          if (slide == null || copied == null || copied.isEmpty) {
            throw const CommandFailure(
                'empty_clipboard', 'Copie ou recorte objetos antes de colar.');
          }
          final crossSlide = slide.id != _clipboardSlideId;
          final snapshots = [
            for (final layer in copied)
              crossSlide && layer.content.shapeId > 0
                  ? layer.copyWith(
                      nativeSourceSlideIndex:
                          layer.nativeSourceSlideIndex ?? _clipboardSourceIndex,
                    )
                  : layer,
          ];
          if (crossSlide &&
              snapshots.any((layer) =>
                  layer.content.shapeId > 0 &&
                  layer.nativeSourceSlideIndex == null)) {
            throw const CommandFailure('unsupported',
                'A origem nativa de um objeto copiado não está disponível.');
          }
          final oldIds = slide.layers.map((layer) => layer.id).toSet();
          final nextPasteCount = _pasteCount + 1;
          bus.execute(
              PresentationCommand('element.pasteSnapshot', {
                'slideId': slide.id,
                'layers': snapshots,
                'crossSlide': crossSlide,
                'offsetX': 20.0 * nextPasteCount,
                'offsetY': 20.0 * nextPasteCount,
              }),
              origin: origin);
          _pasteCount = nextPasteCount;
          bus.selectElements(bus.currentSlide!.layers
              .where((layer) => !oldIds.contains(layer.id))
              .map((layer) => layer.id));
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

  void _arrangeSelection(
      String name, Map<String, Object?> input, CommandOrigin origin) {
    final slide = bus.currentSlide;
    final selected = slide?.layers
            .where((layer) => bus.selection.contains(layer.id))
            .toList() ??
        const <PresentationLayer>[];
    final distributing = name == 'element.distributeSelection';
    if (selected.length < (distributing ? 3 : 2)) {
      throw CommandFailure(
          'invalid_selection',
          distributing
              ? 'Selecione pelo menos três objetos para distribuir.'
              : 'Selecione pelo menos dois objetos para alinhar.');
    }
    if (selected.any((layer) => layer.locked)) {
      throw const CommandFailure(
          'locked', 'Desbloqueie os objetos selecionados antes de organizar.');
    }
    final positions = <String, (double, double)>{};
    if (distributing) {
      final axis = input['axis'] as String;
      if (axis != 'horizontal' && axis != 'vertical') {
        throw const CommandFailure(
            'invalid_input', 'Use distribuição horizontal ou vertical.');
      }
      final horizontal = axis == 'horizontal';
      final sorted = [...selected]..sort((a, b) {
          final first = horizontal ? a.x : a.y;
          final second = horizontal ? b.x : b.y;
          final order = first.compareTo(second);
          return order != 0 ? order : a.id.compareTo(b.id);
        });
      final start = horizontal ? sorted.first.x : sorted.first.y;
      final end = horizontal
          ? sorted.last.x + sorted.last.width
          : sorted.last.y + sorted.last.height;
      final occupied = sorted.fold<double>(
          0, (sum, layer) => sum + (horizontal ? layer.width : layer.height));
      final gap = (end - start - occupied) / (sorted.length - 1);
      var cursor = start;
      for (final layer in sorted) {
        positions[layer.id] =
            horizontal ? (cursor, layer.y) : (layer.x, cursor);
        cursor += (horizontal ? layer.width : layer.height) + gap;
      }
    } else {
      final mode = input['mode'] as String;
      if (!const {'left', 'center', 'right', 'top', 'middle', 'bottom'}
          .contains(mode)) {
        throw const CommandFailure(
            'invalid_input', 'Modo de alinhamento inválido.');
      }
      final minX = selected.map((layer) => layer.x).reduce(math.min);
      final maxX =
          selected.map((layer) => layer.x + layer.width).reduce(math.max);
      final minY = selected.map((layer) => layer.y).reduce(math.min);
      final maxY =
          selected.map((layer) => layer.y + layer.height).reduce(math.max);
      for (final layer in selected) {
        final x = switch (mode) {
          'left' => minX,
          'center' => (minX + maxX - layer.width) / 2,
          'right' => maxX - layer.width,
          _ => layer.x,
        };
        final y = switch (mode) {
          'top' => minY,
          'middle' => (minY + maxY - layer.height) / 2,
          'bottom' => maxY - layer.height,
          _ => layer.y,
        };
        positions[layer.id] = (x, y);
      }
    }
    final commands = <PresentationCommand>[
      for (final layer in selected)
        if (positions[layer.id]!.$1 != layer.x ||
            positions[layer.id]!.$2 != layer.y)
          PresentationCommand('element.move', {
            'slideId': slide!.id,
            'elementId': layer.id,
            'x': positions[layer.id]!.$1,
            'y': positions[layer.id]!.$2,
          }),
    ];
    if (commands.isNotEmpty) bus.executeBatch(commands, origin: origin);
  }

  /// Abre um PPTX como o PowerPoint: todos os slides aparecem na hora, em
  /// branco, e são desenhados um a um — primeiro o slide selecionado, depois
  /// os seguintes. Ao tocar num slide ainda vazio ele passa a ser o próximo.
  /// [yieldToUi] devolve o controle à interface entre um slide e outro.
  Future<Map<String, Object?>> importPptxProgressive(
    Uint8List pptxBytes, {
    CommandOrigin origin = CommandOrigin.ui,
    Future<void> Function()? yieldToUi,
    Future<void> Function(PresentationDocument skeleton)? onSkeleton,
  }) async {
    final pause = yieldToUi ?? () => Future<void>.delayed(Duration.zero);
    final parser = PptxParser();
    int? token;
    try {
      final count = parser.open(pptxBytes);
      PresentationDocument build({required bool complete}) =>
          PresentationDocument.fromPresentation(
              parser.snapshot(complete: complete));
      onBeforeSourceChanged?.call();
      final skeleton = build(complete: false);
      token = bus.beginLoading(skeleton, total: count);
      await onSkeleton?.call(skeleton);
      final sinceUpdate = Stopwatch()..start();
      var done = 0;
      while (done < count) {
        if (!bus.isCurrentLoad(token)) {
          return {
            'ok': false,
            'code': 'cancelled',
            'message': 'A abertura foi substituída por outro documento.',
          };
        }
        final next = _nextSlideToLoad(parser);
        parser.parseSlideAt(next);
        done++;
        final isCurrent = bus.document.slides
                .indexWhere((slide) => slide.id == bus.currentSlideId) ==
            next;
        if (isCurrent || sinceUpdate.elapsedMilliseconds > 250) {
          bus.updateLoading(token, build(complete: false), done: done);
          sinceUpdate.reset();
        }
        await pause();
      }
      if (!bus.isCurrentLoad(token)) {
        return {
          'ok': false,
          'code': 'cancelled',
          'message': 'A abertura foi substituída por outro documento.',
        };
      }
      final document = build(complete: true);
      bus.finishLoading(token, document, origin: origin);
      _clipboard = null;
      _clipboardSlideId = null;
      _clipboardSourceIndex = null;
      _originalPptx = pptxBytes;
      onSourceChanged?.call(pptxBytes);
      return {
        'ok': true,
        'document': document.describe(),
        'warnings': parser.warnings,
      };
    } on OutOfMemoryError {
      if (token != null) bus.abortLoading(token);
      return {
        'ok': false,
        'code': 'out_of_memory',
        'message': 'Não foi possível abrir: o arquivo é grande demais para a '
            'memória disponível neste aparelho.',
      };
    } catch (e) {
      if (token != null) bus.abortLoading(token);
      return {
        'ok': false,
        'code': 'invalid_import',
        'message': 'Não foi possível abrir: $e',
      };
    }
  }

  /// O slide selecionado primeiro; depois os seguintes, voltando ao início.
  int _nextSlideToLoad(PptxParser parser) {
    final count = parser.slideCount;
    final current = bus.document.slides
        .indexWhere((slide) => slide.id == bus.currentSlideId);
    final start = current < 0 ? 0 : current;
    for (var offset = 0; offset < count; offset++) {
      final index = (start + offset) % count;
      if (!parser.isSlideReady(index)) return index;
    }
    return 0;
  }

  /// Abre um PPTX direto dos bytes, sem passar por base64 (evita cópias
  /// extras do arquivo inteiro na memória em aparelhos com pouca RAM).
  Map<String, Object?> importPptxBytes(
    Uint8List pptxBytes, {
    CommandOrigin origin = CommandOrigin.agent,
  }) {
    try {
      final parser = PptxParser();
      final document = PresentationDocument.fromPresentation(
        parser.parse(pptxBytes),
      );
      onBeforeSourceChanged?.call();
      bus.replaceDocument(document, origin: origin);
      _clipboard = null;
      _clipboardSlideId = null;
      _clipboardSourceIndex = null;
      _originalPptx = pptxBytes;
      onSourceChanged?.call(pptxBytes);
      return {
        'ok': true,
        'document': document.describe(),
        'warnings': parser.warnings,
      };
    } on OutOfMemoryError {
      return {
        'ok': false,
        'code': 'out_of_memory',
        'message': 'Não foi possível abrir: o arquivo é grande demais para a '
            'memória disponível neste aparelho.',
      };
    } catch (e) {
      return {
        'ok': false,
        'code': 'invalid_import',
        'message': 'Não foi possível abrir: $e',
      };
    }
  }

  void _validate(String name, Map<String, Object?> input) {
    final fields = _inputs[name];
    if (fields == null) {
      throw CommandFailure('unknown_tool', 'Ferramenta indisponível: $name');
    }
    final optional = _optionalInputs[name] ?? const <String, String>{};
    if (input.keys
        .any((key) => !fields.containsKey(key) && !optional.containsKey(key))) {
      throw const CommandFailure('invalid_input', 'Argumento desconhecido.');
    }
    for (final entry in {...fields, ...optional}.entries) {
      if (optional.containsKey(entry.key) && !input.containsKey(entry.key)) {
        continue;
      }
      final v = input[entry.key];
      final valid = switch (entry.value) {
        'string' => v is String,
        'number' => v is num && v.isFinite,
        'integer' => v is int,
        'boolean' => v is bool,
        'string[]' => v is List && v.every((item) => item is String),
        'object' => v is Map,
        _ => false,
      };
      if (!valid) {
        throw CommandFailure('invalid_input', 'Campo ${entry.key} inválido.');
      }
    }
  }
}
