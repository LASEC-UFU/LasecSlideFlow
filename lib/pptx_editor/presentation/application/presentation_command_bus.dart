import '../../../core/utils/pptx_quiz_definition.dart';
import '../../../core/utils/pptx_quiz_marker.dart';
import '../../../core/utils/quiz_preview_renderer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color, RelativeRect;
import 'dart:convert';
import 'dart:math' as math;
import 'package:image/image.dart' as img;
import '../../models/pptx_models.dart';
import '../../render/ooxml_geometry.dart';
import '../domain/presentation_document.dart';
import '../domain/interactive_activity.dart';
import '../domain/presentation_metadata_store.dart';
import '../domain/animation_cue.dart';
import '../infrastructure/legacy_adapter.dart';
import '../infrastructure/native_codec.dart';
import '../infrastructure/dashboard_package.dart';
import 'package:crypto/crypto.dart';
import '../domain/lasecsimul_simulation_gate.dart';
import '../domain/python_activity.dart';
import '../infrastructure/python_slide_preview.dart';

enum CommandOrigin { ui, agent }

class PresentationCommand {
  final String name;
  final Map<String, Object?> input;
  PresentationCommand(this.name, Map<String, Object?> input)
      : input = Map.unmodifiable(input);
}

class CommandFailure implements Exception {
  final String code, message;
  const CommandFailure(this.code, this.message);
  @override
  String toString() => message;
}

class PresentationHistoryEntry {
  final PresentationDocument before, after;
  final CommandOrigin origin;
  final List<String> commands;
  PresentationHistoryEntry(
    this.before,
    this.after,
    this.origin,
    Iterable<String> commands,
  ) : commands = List.unmodifiable(commands);
}

/// Shared entrypoint for UI and tools. Batches commit once or not at all.
class PresentationCommandBus extends ChangeNotifier {
  PresentationDocument _document;
  final int historyLimit;
  final _undo = <PresentationHistoryEntry>[];
  final _redo = <PresentationHistoryEntry>[];
  int _serial = 0;
  String? _currentSlideId;
  Set<String> _selection = {};

  PresentationCommandBus(this._document, {this.historyLimit = 100}) {
    if (historyLimit < 1) throw ArgumentError.value(historyLimit);
    _currentSlideId = _document.slides.firstOrNull?.id;
  }
  PresentationDocument get document => _document;
  String? get currentSlideId => _currentSlideId;
  Set<String> get selection => Set.unmodifiable(_selection);
  PresentationSlide? get currentSlide =>
      _document.slides.where((s) => s.id == _currentSlideId).firstOrNull;
  List<PresentationHistoryEntry> get history => List.unmodifiable(_undo);
  bool get canUndo => !_loading && _undo.isNotEmpty;
  bool get canRedo => !_loading && _redo.isNotEmpty;

  // ── Abertura progressiva ──────────────────────────────────────────────────
  // Uma apresentação grande aparece na hora com todos os slides em branco e
  // eles vão sendo desenhados um a um, como no PowerPoint. Enquanto isso o
  // documento muda sem entrar no histórico e edições ficam bloqueadas.
  bool _loading = false;
  int _loadingDone = 0;
  int _loadingTotal = 0;
  int _loadingGeneration = 0;
  PresentationDocument? _beforeLoading;
  bool get isLoading => _loading;
  int get loadingDone => _loadingDone;
  int get loadingTotal => _loadingTotal;

  /// Starts a progressive load and returns its token; a newer load (or any
  /// [replaceDocument]) invalidates older tokens.
  int beginLoading(PresentationDocument skeleton, {required int total}) {
    _beforeLoading = _loading ? _beforeLoading : _document;
    _loading = true;
    _loadingDone = 0;
    _loadingTotal = total;
    _document = skeleton;
    _selection = {};
    _reconcileSelection();
    notifyListeners();
    return ++_loadingGeneration;
  }

  bool isCurrentLoad(int token) => _loading && token == _loadingGeneration;

  void updateLoading(int token, PresentationDocument partial,
      {required int done}) {
    if (!isCurrentLoad(token)) return;
    _document = partial;
    _loadingDone = done;
    _reconcileSelection();
    notifyListeners();
  }

  void finishLoading(int token, PresentationDocument complete,
      {CommandOrigin origin = CommandOrigin.ui}) {
    if (!isCurrentLoad(token)) return;
    final before = _beforeLoading ?? _document;
    _loading = false;
    _beforeLoading = null;
    _loadingDone = _loadingTotal;
    _undo.add(
      PresentationHistoryEntry(before, complete, origin, ['project.open']),
    );
    if (_undo.length > historyLimit) _undo.removeAt(0);
    _redo.clear();
    _document = complete;
    _reconcileSelection();
    notifyListeners();
  }

  /// Gives up a load (e.g. it failed) and shows the previous document again.
  void abortLoading(int token) {
    if (!isCurrentLoad(token)) return;
    _loading = false;
    _document = _beforeLoading ?? _document;
    _beforeLoading = null;
    _reconcileSelection();
    notifyListeners();
  }

  void selectSlide(String id) {
    if (!_document.slides.any((s) => s.id == id)) {
      throw const CommandFailure('not_found', 'Slide não encontrado.');
    }
    _currentSlideId = id;
    _selection = {};
    notifyListeners();
  }

  void selectElements(Iterable<String> ids) {
    final selected = ids.toSet();
    final allowed = currentSlide?.layers.map((e) => e.id).toSet() ?? {};
    if (!allowed.containsAll(selected)) {
      throw const CommandFailure('not_found', 'Camada fora do slide atual.');
    }
    _selection = selected;
    notifyListeners();
  }

  void execute(
    PresentationCommand command, {
    CommandOrigin origin = CommandOrigin.ui,
  }) =>
      executeBatch([command], origin: origin);

  void executeBatch(
    List<PresentationCommand> commands, {
    CommandOrigin origin = CommandOrigin.ui,
  }) {
    if (commands.isEmpty) return;
    if (_loading) {
      throw const CommandFailure(
          'loading', 'Aguarde a apresentação terminar de abrir.');
    }
    if (commands.length > 200) {
      throw const CommandFailure('batch_limit', 'Máximo de 200 comandos.');
    }
    final before = _document;
    var after = before;
    for (final command in commands) {
      after = _apply(after, command);
    }
    _undo.add(
      PresentationHistoryEntry(
        before,
        after,
        origin,
        commands.map((c) => c.name),
      ),
    );
    if (_undo.length > historyLimit) _undo.removeAt(0);
    _redo.clear();
    _document = after;
    _reconcileSelection();
    notifyListeners();
  }

  void undo() {
    if (!canUndo) return;
    final entry = _undo.removeLast();
    _redo.add(entry);
    _document = entry.before;
    _reconcileSelection();
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    final entry = _redo.removeLast();
    _undo.add(entry);
    _document = entry.after;
    _reconcileSelection();
    notifyListeners();
  }

  void _reconcileSelection() {
    if (currentSlide == null) {
      _currentSlideId = _document.slides.firstOrNull?.id;
    }
    final ids = currentSlide?.layers.map((e) => e.id).toSet() ?? {};
    _selection = _selection.intersection(ids);
  }

  PresentationDocument _removeDashboardPreview(
      PresentationDocument document, String activityId) {
    final prefix = 'LazecDashboardPreview:$activityId:';
    return document.withSlides([
      for (final slide in document.slides)
        slide.copyWith(
            layers: slide.layers.where((layer) =>
                layer.content is! ImageElement ||
                !((layer.content as ImageElement).altText?.startsWith(prefix) ??
                    false))),
    ]);
  }

  PresentationDocument _pruneDashboardPackages(PresentationDocument document) {
    final referenced = document.metadata.activities
        .where((activity) => activity.type == 'dashboard')
        .map((activity) => activity.data['sha256'])
        .whereType<String>()
        .toSet();
    return document.withDashboardPackages({
      for (final entry in document.dashboardPackages.entries)
        if (referenced.contains(entry.key)) entry.key: entry.value,
    });
  }

  void replaceDocument(
    PresentationDocument value, {
    CommandOrigin origin = CommandOrigin.ui,
  }) {
    if (_loading) {
      // Another document replaces one still loading: drop that load.
      _loading = false;
      _loadingGeneration++;
      _beforeLoading = null;
    }
    _undo.add(
      PresentationHistoryEntry(_document, value, origin, ['project.open']),
    );
    if (_undo.length > historyLimit) _undo.removeAt(0);
    _redo.clear();
    _document = value;
    _reconcileSelection();
    notifyListeners();
  }

  String _id(PresentationDocument d) {
    final used = {
      for (final s in d.slides) s.id,
      for (final s in d.slides) ...s.layers.map((e) => e.id),
      for (final s in d.slides) ...s.animations.map((e) => e.id),
    };
    String next;
    do {
      next = 'edit-${++_serial}';
    } while (used.contains(next));
    return next;
  }

  int _pngDimension(Uint8List bytes, int offset) =>
      (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];

  ConnectorAttachment? _attachment(
    Map<String, Object?> input,
    String elementKey,
    String siteKey,
    List<PresentationLayer> layers,
  ) {
    if (!input.containsKey(elementKey)) return null;
    final id = _string(input, elementKey, allowEmpty: true);
    if (id.isEmpty) return null;
    final target = layers.where((layer) => layer.id == id).firstOrNull;
    if (target == null ||
        target.content is! ShapeElement ||
        (target.content as ShapeElement).isConnector) {
      throw const CommandFailure('invalid_input',
          'Conectores exigem uma forma válida no mesmo slide.');
    }
    final value = input[siteKey];
    if (input.containsKey(siteKey) &&
        (value is! int || value < 0 || value > 1000)) {
      throw const CommandFailure('invalid_input', 'Ponto de conexão inválido.');
    }
    final site =
        value is int ? value : (elementKey == 'startElementId' ? 3 : 1);
    return ConnectorAttachment(
      layerId: id,
      shapeId: target.content.shapeId > 0 ? target.content.shapeId : null,
      siteIndex: site,
    );
  }

  PresentationDocument _apply(PresentationDocument d, PresentationCommand c) {
    final a = c.input;
    final slides = [...d.slides];
    if (c.name == 'presentation.createSlide') {
      slides.add(
        PresentationSlide(
          id: _id(d),
          source: const SlideData(index: -1, elements: []),
          layers: [],
        ),
      );
      return d.withSlides(slides);
    }
    if (c.name == 'python.insert' || c.name == 'dashboard.insert') {
      // Each interactive resource is slide content: a new slide carries the
      // Activity (PPTX metadata) and a native fallback image for viewers
      // without LasecSlideFlow.
      final index = a['index'];
      if (index is! int || index < 0 || index > slides.length) {
        throw const CommandFailure(
            'invalid_input', 'Posição de slide inválida.');
      }
      final slideId = _id(d);
      slides.insert(
          index,
          PresentationSlide(
            id: slideId,
            source: const SlideData(index: -1, elements: []),
            layers: const [],
          ));
      final withSlide = d.withSlides(slides);
      if (c.name == 'dashboard.insert') {
        return _apply(
            withSlide,
            PresentationCommand('dashboard.import', {
              'slideId': slideId,
              'packageBytes': a['packageBytes'],
              if (a['displayMode'] != null) 'displayMode': a['displayMode'],
            }));
      }
      final rawCode = a['code'] ?? PythonActivity.starterCode;
      if (rawCode is! String) {
        throw const CommandFailure('invalid_input', 'Código Python inválido.');
      }
      final activityId = _id(withSlide);
      final activity = PythonActivity(code: rawCode)
          .toActivity(id: activityId, slideId: slideId);
      final slideWidth = d.source.canvasWidth;
      final slideHeight = d.source.canvasHeight;
      final previewLayer = PresentationLayer(
        id: '$activityId-preview',
        content: ImageElement(
          xEmu: 0,
          yEmu: 0,
          cxEmu: 1,
          cyEmu: 1,
          zOrder: 0,
          imageBytes: PythonSlidePreview.render(rawCode),
          mimeType: 'image/png',
          altText: PythonSlidePreview.altText(activityId),
        ),
        x: 0,
        y: 0,
        width: slideWidth,
        height: slideHeight,
        locked: true,
      );
      final withPreview = withSlide.withSlides([
        for (final item in withSlide.slides)
          if (item.id == slideId)
            item.copyWith(layers: [previewLayer])
          else
            item,
      ]);
      final metadata = PresentationMetadataStore(
        presentationId: d.metadata.presentationId,
        activities: [...d.metadata.activities, activity],
        settings: d.metadata.settings,
      ).validateForSlides(
        withPreview.slides.map((slide) => slide.id),
        registry: createInteractiveActivityRegistry(),
      );
      return withPreview.withMetadata(metadata);
    }
    if (c.name == 'dashboard.import') {
      final slideId = _string(a, 'slideId');
      if (!slides.any((slide) => slide.id == slideId)) {
        throw const CommandFailure('not_found', 'Slide não encontrado.');
      }
      final rawBytes = a['packageBytes'];
      if (rawBytes is! List || rawBytes.any((byte) => byte is! int)) {
        throw const CommandFailure(
            'invalid_input', 'Pacote dashboard inválido.');
      }
      final bytes = Uint8List.fromList(rawBytes.cast<int>());
      final dashboard = DashboardPackage.decode(bytes);
      if (LasecSimulSimulationGate.blocksMode(dashboard.mode)) {
        throw const CommandFailure(
            'unsupported', LasecSimulSimulationGate.message);
      }
      final hash = sha256.convert(bytes).toString();
      final replaceActivityId = a['replaceActivityId'];
      if (replaceActivityId != null && replaceActivityId is! String) {
        throw const CommandFailure(
            'invalid_input', 'Activity de substituição inválida.');
      }
      final requestedActivity = replaceActivityId is String
          ? d.metadata.activities
              .where((item) => item.id == replaceActivityId)
              .firstOrNull
          : null;
      if (replaceActivityId != null &&
          (requestedActivity == null ||
              requestedActivity.type != 'dashboard' ||
              requestedActivity.slideId != slideId)) {
        throw const CommandFailure('not_found',
            'Dashboard a atualizar não pertence ao slide selecionado.');
      }
      final existingActivity = requestedActivity ??
          d.metadata.activities
              .where((item) =>
                  item.type == 'dashboard' &&
                  item.slideId == slideId &&
                  item.data['packageId'] == dashboard.packageId)
              .firstOrNull;
      final activityId = existingActivity?.id ?? _id(d);
      final displayMode = a['displayMode'] ?? 'inline';
      if (displayMode is! String ||
          !{'inline', 'fullscreen'}.contains(displayMode)) {
        throw const CommandFailure(
            'invalid_input', 'Modo de exibição inválido.');
      }
      final initialState = dashboard.manifest['initialState'];
      final activity = InteractiveActivity(
        id: activityId,
        slideId: slideId,
        type: 'dashboard',
        schemaVersion: 1,
        data: {
          'packageId': dashboard.packageId,
          'sha256': hash,
          'displayMode': displayMode,
          'initialState': initialState is Map
              ? Map<String, Object?>.from(initialState)
              : const <String, Object?>{},
        },
      );
      final preview = dashboard.preview!;
      final previewWidth = _pngDimension(preview, 16);
      final previewHeight = _pngDimension(preview, 20);
      final slide = slides.firstWhere((item) => item.id == slideId);
      final slideWidth = d.source.canvasWidth;
      final slideHeight = d.source.canvasHeight;
      final previewAspect = previewWidth / previewHeight;
      final slideAspect = slideWidth / slideHeight;
      final fallbackWidth = previewAspect >= slideAspect
          ? slideWidth
          : slideHeight * previewAspect;
      final fallbackHeight = previewAspect >= slideAspect
          ? slideWidth / previewAspect
          : slideHeight;
      final fallbackLayer = PresentationLayer(
        id: '$activityId-preview',
        content: ImageElement(
          xEmu: 0,
          yEmu: 0,
          cxEmu: 1,
          cyEmu: 1,
          zOrder: slide.layers.length,
          imageBytes: preview,
          mimeType: 'image/png',
          altText: 'LazecDashboardPreview:$activityId:${dashboard.name}',
        ),
        x: (slideWidth - fallbackWidth) / 2,
        y: (slideHeight - fallbackHeight) / 2,
        width: fallbackWidth,
        height: fallbackHeight,
        locked: true,
      );
      final withFallback = d.withSlides([
        for (final item in slides)
          if (item.id == slideId)
            item.copyWith(layers: [
              ...item.layers.where((layer) =>
                  layer.content is! ImageElement ||
                  !((layer.content as ImageElement).altText?.startsWith(
                          'LazecDashboardPreview:${existingActivity?.id ?? activityId}:') ??
                      false)),
              fallbackLayer,
            ])
          else
            item,
      ]);
      final activities = [
        for (final item in d.metadata.activities)
          if (item.id == existingActivity?.id) activity else item,
        if (existingActivity == null) activity,
      ];
      final metadata = PresentationMetadataStore(
        presentationId: d.metadata.presentationId,
        activities: activities,
        settings: d.metadata.settings,
      ).validateForSlides(
        slides.map((slide) => slide.id),
        registry: createInteractiveActivityRegistry(),
      );
      final imported =
          withFallback.withDashboardPackage(hash, bytes).withMetadata(metadata);
      return _pruneDashboardPackages(imported);
    }
    if (c.name == 'activity.upsert') {
      final slideId = _string(a, 'slideId');
      if (!slides.any((slide) => slide.id == slideId)) {
        throw const CommandFailure('not_found', 'Slide não encontrado.');
      }
      final type = _string(a, 'type');
      final schemaVersion = a['schemaVersion'];
      final data = a['data'];
      if (schemaVersion is! int || data is! Map) {
        throw const CommandFailure(
            'invalid_input', 'Activity payload inválido.');
      }
      final rawActivityId = a['activityId'];
      if (rawActivityId != null && rawActivityId is! String) {
        throw const CommandFailure('invalid_input', 'activityId inválido.');
      }
      final requestedId = rawActivityId as String? ?? '';
      final id = requestedId.isEmpty ? _id(d) : requestedId;
      final activity = InteractiveActivity(
        id: id,
        slideId: slideId,
        type: type,
        schemaVersion: schemaVersion,
        data: Map<String, Object?>.from(data),
      );
      final store = PresentationMetadataStore(
        presentationId: d.metadata.presentationId,
        activities: [
          ...d.metadata.activities.where((item) => item.id != id),
          activity,
        ],
        settings: d.metadata.settings,
      ).validateForSlides(
        slides.map((slide) => slide.id),
        registry: createInteractiveActivityRegistry(),
      );
      final code = activity.data['code'];
      if (activity.type != 'python' || code is! String) {
        return d.withMetadata(store);
      }
      // Keep the native fallback image in step with the Python Activity.
      final prefix = '${PythonSlidePreview.altTextPrefix}$id:';
      Uint8List? preview;
      final refreshed = [
        for (final slide in slides)
          slide.copyWith(layers: [
            for (final layer in slide.layers)
              if (layer.content is ImageElement &&
                  ((layer.content as ImageElement)
                          .altText
                          ?.startsWith(prefix) ??
                      false))
                layer.copyWith(
                    content: (layer.content as ImageElement).copyWith(
                        imageBytes: preview ??=
                            PythonSlidePreview.render(code)))
              else
                layer,
          ]),
      ];
      return d.withSlides(refreshed).withMetadata(store);
    }
    if (c.name == 'activity.remove') {
      final id = _string(a, 'activityId');
      final activity =
          d.metadata.activities.where((item) => item.id == id).firstOrNull;
      if (activity == null) {
        throw const CommandFailure('not_found', 'Activity não encontrada.');
      }
      var updated = d.withMetadata(PresentationMetadataStore(
        presentationId: d.metadata.presentationId,
        activities: d.metadata.activities.where((item) => item.id != id),
        settings: d.metadata.settings,
      ));
      if (activity.type == 'dashboard') {
        updated = _removeDashboardPreview(updated, id);
      }
      return _pruneDashboardPackages(updated);
    }
    if (c.name == 'quiz.insert') {
      final marker = _string(a, 'marker');
      if (PptxQuizMarker.parse(marker) == null) {
        throw const CommandFailure(
            'invalid_input', 'Configura??o de Quiz inv?lida.');
      }
      final definition = _validatedQuizDefinition(marker);
      final index = a['index'];
      if (index is! int || index < 0 || index > slides.length) {
        throw const CommandFailure(
            'invalid_input', 'Posi??o de slide inv?lida.');
      }
      final slideId = _id(d);
      final elementId = '$slideId-quiz';
      slides.insert(
          index,
          PresentationSlide(
            id: slideId,
            source: const SlideData(index: -1, elements: []),
            layers: [
              PresentationLayer(
                id: elementId,
                x: 40,
                y: 40,
                width: math.max(1, d.source.canvasWidth - 80),
                height: math.max(1, d.source.canvasHeight - 80),
                content: ShapeElement(
                  xEmu: 0,
                  yEmu: 0,
                  cxEmu: 1,
                  cyEmu: 1,
                  zOrder: 0,
                  altText: marker,
                  bodyProps: const TextBodyProperties(),
                  paragraphs: [
                    TextParagraph(props: const ParagraphProperties(), runs: [
                      TextRun(
                        text: definition.question.isEmpty
                            ? 'Quiz — configure as questões na aba LasecFlow'
                            : definition.question,
                        props: const RunProperties(fontSizePt: 28),
                      )
                    ])
                  ],
                ),
              ),
              PresentationLayer(
                id: '$slideId-quiz-preview',
                x: 0,
                y: 0,
                width: d.source.canvasWidth,
                height: d.source.canvasHeight,
                locked: true,
                content: ImageElement(
                  xEmu: 0,
                  yEmu: 0,
                  cxEmu: 1,
                  cyEmu: 1,
                  zOrder: 1,
                  imageBytes: QuizPreviewRenderer.render(definition),
                  mimeType: 'image/png',
                  altText: 'LazecQuizPreview',
                ),
              ),
            ],
          ));
      return d.withSlides(slides);
    }
    final slideId = _string(a, 'slideId');
    final si = slides.indexWhere((s) => s.id == slideId);
    if (si < 0) {
      throw const CommandFailure('not_found', 'Slide não encontrado.');
    }
    final slide = slides[si];
    if (c.name == 'quiz.configure') {
      final quiz = slide.layers.where((layer) {
        final description = switch (layer.content) {
          ShapeElement(:final altText) => altText,
          ImageElement(:final altText) => altText,
          _ => null,
        };
        return PptxQuizMarker.parse(description ?? '') != null;
      }).firstOrNull;
      if (quiz == null) {
        throw const CommandFailure('not_found', 'Este slide n?o cont?m Quiz.');
      }
      return _apply(
          d,
          PresentationCommand('element.setQuizMarker', {
            'slideId': slideId,
            'elementId': quiz.id,
            'marker': _string(a, 'marker'),
          }));
    }

    if (c.name == 'slide.setBackground') {
      final color = _color(a, 'color');
      slides[si] = slide.copyWith(
        source: slide.source.copyWith(
          background: SlideBackground(fill: SolidFill(color)),
        ),
      );
      return d.withSlides(slides);
    }
    if (c.name == 'slide.setHidden') {
      slides[si] = slide.copyWith(
          source: slide.source.copyWith(hidden: _bool(a, 'hidden')));
      return d.withSlides(slides);
    }
    if (c.name == 'slide.setTransition') {
      final type = _string(a, 'type');
      if (!const {'none', 'fade', 'wipe', 'push'}.contains(type)) {
        throw const CommandFailure('invalid_input', 'Transição inválida.');
      }
      final duration = _number(a, 'durationMs', min: 0, max: 5000);
      final advanceAfter = _number(a, 'advanceAfterMs', min: 0, max: 86400000);
      if (duration != duration.roundToDouble() ||
          advanceAfter != advanceAfter.roundToDouble()) {
        throw const CommandFailure(
            'invalid_input', 'Tempo inteiro obrigatório.');
      }
      slides[si] = slide.copyWith(
        source: slide.source.copyWith(
          transitionMs: duration.toInt(),
          transitionType: type,
          advanceOnClick: _bool(a, 'advanceOnClick'),
          advanceAfterMs: advanceAfter.toInt(),
        ),
      );
      return d.withSlides(slides);
    }
    if (c.name.startsWith('animation.')) {
      final cues = [...slide.animations];
      if (c.name == 'animation.add' || c.name == 'animation.update') {
        final elementId = _string(a, 'elementId');
        final layer = slide.layers.where((e) => e.id == elementId).firstOrNull;
        if (layer == null) {
          throw const CommandFailure('not_found', 'Camada não encontrada.');
        }
        if (layer.locked) {
          throw const CommandFailure('locked', 'Camada bloqueada.');
        }
        try {
          final existingIndex = c.name == 'animation.update'
              ? cues.indexWhere((cue) => cue.id == _string(a, 'animationId'))
              : -1;
          if (c.name == 'animation.update' && existingIndex < 0) {
            throw const CommandFailure(
              'not_found',
              'Animação não encontrada.',
            );
          }
          final cue = AnimationCue.fromJson({
            ...a,
            'id':
                c.name == 'animation.add' ? _id(d) : _string(a, 'animationId'),
            if (existingIndex >= 0) 'timingId': cues[existingIndex].timingId,
          });
          if (c.name == 'animation.add') {
            cues.add(cue);
          } else {
            cues[existingIndex] = cue;
          }
        } on ArgumentError {
          throw const CommandFailure(
            'invalid_input',
            'Efeito ou trigger inválido.',
          );
        } on FormatException {
          throw const CommandFailure(
            'invalid_input',
            'Tempo ou valor de animação inválido.',
          );
        } on TypeError {
          throw const CommandFailure(
            'invalid_input',
            'Campos de animação incompletos.',
          );
        }
      } else {
        final index = cues.indexWhere(
          (cue) => cue.id == _string(a, 'animationId'),
        );
        if (index < 0) {
          throw const CommandFailure('not_found', 'Animação não encontrada.');
        }
        if (slide.layers.any(
          (e) => e.id == cues[index].elementId && e.locked,
        )) {
          throw const CommandFailure('locked', 'Camada bloqueada.');
        }
        if (c.name == 'animation.remove') {
          cues.removeAt(index);
        } else if (c.name == 'animation.reorder') {
          final dest = a['index'];
          if (dest is! int || dest < 0 || dest >= cues.length) {
            throw const CommandFailure(
              'invalid_input',
              'Posição de animação inválida.',
            );
          }
          cues.insert(dest, cues.removeAt(index));
        } else {
          throw const CommandFailure(
            'unknown_command',
            'Comando desconhecido.',
          );
        }
      }
      slides[si] = slide.copyWith(animations: cues);
      return d.withSlides(slides);
    }
    if (c.name == 'notes.set') {
      slides[si] = slide.copyWith(notes: _string(a, 'text', allowEmpty: true));
      return d.withSlides(slides);
    }
    if (c.name == 'presentation.reorderSlide') {
      final index = a['index'];
      if (index is! int || index < 0 || index >= slides.length) {
        throw const CommandFailure(
          'invalid_input',
          'Índice de slide inválido.',
        );
      }
      slides.removeAt(si);
      slides.insert(index, slide);
      return d.withSlides(slides);
    }
    if (c.name == 'presentation.deleteSlide') {
      slides.removeAt(si);
      final updated =
          d.withSlides(slides).withMetadata(PresentationMetadataStore(
                presentationId: d.metadata.presentationId,
                activities: d.metadata.activities
                    .where((activity) => activity.slideId != slide.id),
                settings: d.metadata.settings,
              ));
      return _pruneDashboardPackages(updated);
    }
    if (c.name == 'presentation.duplicateSlide') {
      final id = _id(d);
      final sourceActivities = d.metadata.activities
          .where((item) => item.slideId == slide.id)
          .toList();
      final clonedActivities = <InteractiveActivity>[];
      final activityIdMap = <String, String>{};
      for (final activity in sourceActivities) {
        final clonedId = '$id-activity-${clonedActivities.length}';
        activityIdMap[activity.id] = clonedId;
        clonedActivities.add(activity.copyWith(
          id: clonedId,
          slideId: id,
        ));
      }
      slides.insert(
        si + 1,
        slide.copyWith(
          id: id,
          animations: [
            for (var i = 0; i < slide.animations.length; i++)
              AnimationCue.fromJson({
                ...slide.animations[i].toJson(),
                'id': '$id-animation-$i',
                'elementId':
                    '$id-layer-${slide.layers.indexWhere((e) => e.id == slide.animations[i].elementId)}',
              }),
          ],
          layers: [
            for (var i = 0; i < slide.layers.length; i++)
              _cloneSlideLayer(slide.layers[i], '$id-layer-$i', activityIdMap),
          ],
        ),
      );
      return d.withSlides(slides).withMetadata(PresentationMetadataStore(
            presentationId: d.metadata.presentationId,
            activities: [...d.metadata.activities, ...clonedActivities],
            settings: d.metadata.settings,
          ));
    }
    final layers = [...slide.layers];
    if (c.name == 'element.rotateGroup') {
      final targetId = _string(a, 'elementId');
      final target = layers.where((layer) => layer.id == targetId).firstOrNull;
      if (target == null || target.content.groupIds.length != 1) {
        throw const CommandFailure(
            'invalid_selection', 'Selecione um grupo simples.');
      }
      final groupId = target.content.groupIds.single;
      final members = layers
          .where((layer) =>
              layer.content.groupIds.length == 1 &&
              layer.content.groupIds.single == groupId)
          .toList();
      if (members.length < 2 || members.any((layer) => layer.locked)) {
        throw const CommandFailure('invalid_selection',
            'Selecione um grupo com ao menos dois membros desbloqueados.');
      }
      double normalized(double angle) => (angle % 360 + 360) % 360;
      if (groupId > 0) {
        final originals = slide.source.elements
            .where((element) =>
                element.groupIds.length == 1 &&
                element.groupIds.single == groupId)
            .toList();
        final originalsById = {
          for (final element in originals) element.shapeId: element,
        };
        if (members.length < 2 ||
            members.length != originals.length ||
            originalsById.length != members.length ||
            members.any((layer) =>
                layer.locked ||
                layer.nativeSourceSlideIndex != null ||
                !originalsById.containsKey(layer.content.shapeId))) {
          throw const CommandFailure('unsupported',
              'A rotação exige todos os membros originais desbloqueados do grupo.');
        }
        final first = members.first;
        final firstOriginal = originalsById[first.content.shapeId]!;
        final currentAngle =
            normalized(first.rotation - (firstOriginal.rotationDeg ?? 0));
        final currentRadians = currentAngle * math.pi / 180;
        final cosine = math.cos(currentRadians),
            sine = math.sin(currentRadians);
        double originalCenterX(SlideElement element) =>
            d.source.emuToPx(element.xEmu + element.cxEmu / 2);
        double originalCenterY(SlideElement element) =>
            d.source.emuToPx(element.yEmu + element.cyEmu / 2);
        final tx = first.x +
            first.width / 2 -
            (originalCenterX(firstOriginal) * cosine -
                originalCenterY(firstOriginal) * sine);
        final ty = first.y +
            first.height / 2 -
            (originalCenterX(firstOriginal) * sine +
                originalCenterY(firstOriginal) * cosine);
        bool close(double a, double b) => (a - b).abs() < 0.01;
        if (members.any((layer) {
          final original = originalsById[layer.content.shapeId]!;
          return original.flipH ||
              original.flipV ||
              !close(layer.width, d.source.emuToPx(original.cxEmu)) ||
              !close(layer.height, d.source.emuToPx(original.cyEmu)) ||
              !close(normalized(layer.rotation - (original.rotationDeg ?? 0)),
                  currentAngle) ||
              !close(
                  layer.x + layer.width / 2,
                  originalCenterX(original) * cosine -
                      originalCenterY(original) * sine +
                      tx) ||
              !close(
                  layer.y + layer.height / 2,
                  originalCenterX(original) * sine +
                      originalCenterY(original) * cosine +
                      ty);
        })) {
          throw const CommandFailure('unsupported',
              'Gire o grupo antes de redimensionar ou editar a geometria de seus membros.');
        }
      }
      final delta = _number(a, 'deltaDeg', min: -360, max: 360);
      final angle = delta * math.pi / 180;
      final left = members.map((layer) => layer.x).reduce(math.min);
      final top = members.map((layer) => layer.y).reduce(math.min);
      final right =
          members.map((layer) => layer.x + layer.width).reduce(math.max);
      final bottom =
          members.map((layer) => layer.y + layer.height).reduce(math.max);
      final pivotX = (left + right) / 2, pivotY = (top + bottom) / 2;
      for (var index = 0; index < layers.length; index++) {
        final layer = layers[index];
        if (!layer.content.groupIds.contains(groupId)) continue;
        final centerX = layer.x + layer.width / 2;
        final centerY = layer.y + layer.height / 2;
        final offsetX = centerX - pivotX, offsetY = centerY - pivotY;
        final nextCenterX =
            pivotX + offsetX * math.cos(angle) - offsetY * math.sin(angle);
        final nextCenterY =
            pivotY + offsetX * math.sin(angle) + offsetY * math.cos(angle);
        layers[index] = layer.copyWith(
          x: nextCenterX - layer.width / 2,
          y: nextCenterY - layer.height / 2,
          rotation: (layer.rotation + delta) % 360,
        );
      }
      slides[si] = slide.copyWith(
        layers: layers,
        groupRotations: groupId < 0
            ? {
                ...slide.groupRotations,
                groupId:
                    normalized((slide.groupRotations[groupId] ?? 0) + delta)
              }
            : null,
      );
      return d.withSlides(slides);
    }
    if (c.name == 'element.setGroupFrame') {
      final targetId = _string(a, 'elementId');
      final target = layers.where((layer) => layer.id == targetId).firstOrNull;
      if (target == null || target.content.groupIds.length != 1) {
        throw const CommandFailure(
            'invalid_selection', 'Selecione um membro de um grupo simples.');
      }
      final groupId = target.content.groupIds.single;
      final members = layers
          .where((layer) => layer.content.groupIds.contains(groupId))
          .toList();
      if (members.any((layer) => layer.locked)) {
        throw const CommandFailure(
            'locked', 'Desbloqueie todos os membros do grupo.');
      }
      final left = members.map((layer) => layer.x).reduce(math.min);
      final top = members.map((layer) => layer.y).reduce(math.min);
      final right =
          members.map((layer) => layer.x + layer.width).reduce(math.max);
      final bottom =
          members.map((layer) => layer.y + layer.height).reduce(math.max);
      final oldWidth = right - left, oldHeight = bottom - top;
      if (oldWidth <= 0 || oldHeight <= 0) {
        throw const CommandFailure(
            'invalid_selection', 'O grupo precisa ter dimensões positivas.');
      }
      final x = _number(a, 'x'), y = _number(a, 'y');
      final width = _number(a, 'width', min: 1);
      final height = _number(a, 'height', min: 1);
      final scaleX = width / oldWidth, scaleY = height / oldHeight;
      for (var index = 0; index < layers.length; index++) {
        final layer = layers[index];
        if (!layer.content.groupIds.contains(groupId)) continue;
        layers[index] = layer.copyWith(
          x: x + (layer.x - left) * scaleX,
          y: y + (layer.y - top) * scaleY,
          width: layer.width * scaleX,
          height: layer.height * scaleY,
        );
      }
      slides[si] = slide.copyWith(layers: layers);
      return d.withSlides(slides);
    }
    if (c.name == 'element.groupSelection' ||
        c.name == 'element.ungroupSelection') {
      final ids = (a['elementIds'] as List?)?.cast<String>().toSet() ?? {};
      if (ids.isEmpty ||
          !layers.map((layer) => layer.id).toSet().containsAll(ids)) {
        throw const CommandFailure('invalid_selection',
            'Selecione objetos deste slide para organizar.');
      }
      final selected = layers.where((layer) => ids.contains(layer.id)).toList();
      int? removedGroupId;
      if (c.name == 'element.groupSelection') {
        if (selected.length < 2) {
          throw const CommandFailure('invalid_selection',
              'Selecione pelo menos dois objetos para agrupar.');
        }
        if (selected.any(
            (layer) => layer.locked || layer.content.groupIds.isNotEmpty)) {
          throw const CommandFailure('invalid_selection',
              'Desbloqueie e desagrupe os objetos selecionados primeiro.');
        }
        final used = [
          for (final item in layers) ...item.content.groupIds,
        ];
        final groupId = used.where((id) => id < 0).fold<int>(0, math.min) - 1;
        for (var index = 0; index < layers.length; index++) {
          if (ids.contains(layers[index].id)) {
            final layer = layers[index];
            layers[index] = layer.copyWith(
                content: layer.content.copyWith(groupIds: [groupId]));
          }
        }
      } else {
        final groupIds =
            selected.map((layer) => layer.content.groupIds).toList();
        if (groupIds.any((groups) => groups.length != 1) ||
            groupIds.map((groups) => groups.single).toSet().length != 1) {
          throw const CommandFailure('invalid_selection',
              'Selecione membros de um único grupo simples.');
        }
        final groupId = groupIds.first.single;
        removedGroupId = groupId;
        if (slide.animations.any((cue) => cue.targetGroupId == groupId)) {
          throw const CommandFailure(
              'unsupported', 'Remova a animação do grupo antes de desagrupar.');
        }
        if (layers.any((layer) =>
            layer.content is ShapeElement &&
            ((layer.content as ShapeElement).startConnection?.shapeId ==
                    groupId ||
                (layer.content as ShapeElement).endConnection?.shapeId ==
                    groupId))) {
          throw const CommandFailure('unsupported',
              'Desconecte os objetos ligados ao grupo antes de desagrupar.');
        }
        final members = layers
            .where((layer) => layer.content.groupIds.contains(groupId))
            .toList();
        if (members.any((layer) => layer.locked)) {
          throw const CommandFailure(
              'locked', 'Desbloqueie todos os membros do grupo.');
        }
        for (var index = 0; index < layers.length; index++) {
          if (layers[index].content.groupIds.contains(groupId)) {
            final layer = layers[index];
            layers[index] = layer.copyWith(
                content: layer.content.copyWith(groupIds: const []));
          }
        }
      }
      slides[si] = slide.copyWith(
        layers: layers,
        groupRotations: removedGroupId == null
            ? null
            : ({...slide.groupRotations}..remove(removedGroupId)),
      );
      return d.withSlides(slides);
    }
    if (c.name == 'element.pasteSnapshot') {
      final snapshots = a['layers'];
      if (snapshots is! List<PresentationLayer> || snapshots.isEmpty) {
        throw const CommandFailure(
            'invalid_input', 'Objetos copiados inválidos.');
      }
      final offsetX = _number(a, 'offsetX');
      final offsetY = _number(a, 'offsetY');
      final crossSlide = _bool(a, 'crossSlide');
      final ids = {for (final layer in snapshots) layer.id: _id(d)};
      ConnectorAttachment? remap(ConnectorAttachment? attachment) {
        if (attachment == null) return null;
        final target = attachment.layerId;
        if (target != null && ids.containsKey(target)) {
          return ConnectorAttachment(
            layerId: ids[target],
            siteIndex: attachment.siteIndex,
          );
        }
        if (attachment.shapeId != null) {
          final copiedTarget = snapshots
              .where((layer) => layer.content.shapeId == attachment.shapeId)
              .firstOrNull;
          if (copiedTarget != null) {
            return ConnectorAttachment(
              layerId: ids[copiedTarget.id],
              siteIndex: attachment.siteIndex,
            );
          }
        }
        if (crossSlide) return null;
        if (target != null && !layers.any((layer) => layer.id == target)) {
          return null;
        }
        return attachment;
      }

      for (final snapshot in snapshots) {
        var content = snapshot.content.copyWith(groupIds: const []);
        if (content is ShapeElement && content.isConnector) {
          content = content.copyWith(
            startConnection: remap(content.startConnection),
            endConnection: remap(content.endConnection),
            clearStartConnection: remap(content.startConnection) == null,
            clearEndConnection: remap(content.endConnection) == null,
          );
        }
        layers.add(snapshot.copyWith(
          id: ids[snapshot.id],
          content: content,
          x: snapshot.x + offsetX,
          y: snapshot.y + offsetY,
          locked: false,
        ));
      }
      _synchronizeConnectorBounds(layers);
      slides[si] = slide.copyWith(layers: layers);
      return d.withSlides(slides);
    }
    if (c.name == 'table.create') {
      final rowCount = a['rows'], columnCount = a['columns'];
      if (rowCount is! int ||
          rowCount < 1 ||
          rowCount > 30 ||
          columnCount is! int ||
          columnCount < 1 ||
          columnCount > 30) {
        throw const CommandFailure(
            'invalid_input', 'Use entre 1 e 30 linhas e colunas.');
      }
      final x = _number(a, 'x'), y = _number(a, 'y');
      final width = _number(a, 'width', min: 1);
      final height = _number(a, 'height', min: 1);
      final emuPerPx = d.source.slideWidthEmu / d.source.canvasWidth;
      final border = ShapeLine(color: const Color(0xFFB7C3D0), widthPt: 0.75);
      final cell = SlideTableCell(
        paragraphs: const [
          TextParagraph(runs: [], props: ParagraphProperties())
        ],
        fill: SolidFill(const Color(0xFFFFFFFF)),
        borderLeft: border,
        borderRight: border,
        borderTop: border,
        borderBottom: border,
      );
      layers.add(PresentationLayer(
        id: _id(d),
        x: x,
        y: y,
        width: width,
        height: height,
        content: TableElement(
          xEmu: x * emuPerPx,
          yEmu: y * emuPerPx,
          cxEmu: width * emuPerPx,
          cyEmu: height * emuPerPx,
          zOrder: layers.length,
          colWidthsEmu:
              List.filled(columnCount, width * emuPerPx / columnCount),
          rows: List.generate(
              rowCount,
              (_) => SlideTableRow(
                    heightEmu: height * emuPerPx / rowCount,
                    cells: List.generate(columnCount, (_) => cell),
                  )),
        ),
      ));
    } else if (c.name == 'shape.create' ||
        c.name == 'connector.create' ||
        c.name == 'image.create') {
      final x = _number(a, 'x'), y = _number(a, 'y');
      final width = _number(a, 'width', min: 1),
          height = _number(a, 'height', min: 1);
      final SlideElement content;
      if (c.name == 'shape.create') {
        final geometry = _string(a, 'geometry');
        if (!OoxmlGeometry.hasPreset(geometry)) {
          throw const CommandFailure('invalid_input', 'Forma não suportada.');
        }
        final isConnector = const {
          'line',
          'straightConnector1',
          'bentConnector3',
          'curvedConnector3',
        }.contains(geometry);
        content = ShapeElement(
          xEmu: 0,
          yEmu: 0,
          cxEmu: 1,
          cyEmu: 1,
          zOrder: layers.length,
          presetGeometry: geometry,
          fill: isConnector ? NoFill() : SolidFill(_color(a, 'color')),
          outline: isConnector
              ? ShapeLine(color: _color(a, 'color'), widthPt: 2)
              : null,
          paragraphs: const [],
          bodyProps: const TextBodyProperties(),
          isConnector: isConnector,
        );
      } else if (c.name == 'connector.create') {
        const geometries = {
          'line': 'line',
          'straight': 'straightConnector1',
          'bent': 'bentConnector3',
          'curved': 'curvedConnector3',
        };
        final geometry = geometries[_string(a, 'kind')];
        if (geometry == null) {
          throw const CommandFailure(
              'invalid_input', 'Tipo de conector inválido.');
        }
        final dash = _string(a, 'dash');
        if (!const {'solid', 'dot', 'dash', 'lgDash', 'dashDot'}
            .contains(dash)) {
          throw const CommandFailure('invalid_input', 'Tracejado inválido.');
        }
        final start = _string(a, 'startArrow');
        final end = _string(a, 'endArrow');
        const ends = {
          'none',
          'triangle',
          'stealth',
          'diamond',
          'oval',
          'arrow'
        };
        if (!ends.contains(start) || !ends.contains(end)) {
          throw const CommandFailure(
              'invalid_input', 'Ponta de seta inválida.');
        }
        content = ShapeElement(
          xEmu: 0,
          yEmu: 0,
          cxEmu: 1,
          cyEmu: 1,
          zOrder: layers.length,
          presetGeometry: geometry,
          fill: NoFill(),
          outline: ShapeLine(
            color: _color(a, 'color'),
            widthPt: _number(a, 'widthPt', min: 0.1, max: 100),
            dash: dash,
            headEnd: LineEnd(type: start),
            tailEnd: LineEnd(type: end),
          ),
          paragraphs: const [],
          bodyProps: const TextBodyProperties(),
          isConnector: true,
          startConnection:
              _attachment(a, 'startElementId', 'startSiteIndex', layers),
          endConnection: _attachment(a, 'endElementId', 'endSiteIndex', layers),
        );
      } else {
        try {
          final (bytes, mimeType) = _validatedImage(a);
          content = ImageElement(
            xEmu: 0,
            yEmu: 0,
            cxEmu: 1,
            cyEmu: 1,
            zOrder: layers.length,
            imageBytes: bytes,
            mimeType: mimeType,
            altText: a.containsKey('description')
                ? _string(a, 'description', allowEmpty: true)
                : null,
          );
        } on FormatException {
          throw const CommandFailure(
            'invalid_input',
            'Imagem inválida ou maior que 25 MB.',
          );
        }
      }
      layers.add(
        PresentationLayer(
          id: _id(d),
          content: content,
          x: x,
          y: y,
          width: width,
          height: height,
        ),
      );
    } else if (c.name == 'text.create') {
      final text = _string(a, 'text', allowEmpty: true);
      final x = _number(a, 'x'), y = _number(a, 'y');
      final w = _number(a, 'width', min: 1), h = _number(a, 'height', min: 1);
      final size =
          a.containsKey('fontSize') ? _number(a, 'fontSize', min: 1) : 32.0;
      layers.add(
        PresentationLayer(
          id: _id(d),
          x: x,
          y: y,
          width: w,
          height: h,
          content: ShapeElement(
            xEmu: 0,
            yEmu: 0,
            cxEmu: 1,
            cyEmu: 1,
            zOrder: layers.length,
            bodyProps: const TextBodyProperties(),
            altText: a.containsKey('description')
                ? _string(a, 'description', allowEmpty: true)
                : null,
            paragraphs: [
              TextParagraph(
                runs: [
                  TextRun(
                    text: text,
                    props: RunProperties(fontSizePt: size),
                  ),
                ],
                props: const ParagraphProperties(),
              ),
            ],
          ),
        ),
      );
    } else {
      final id = _string(a, 'elementId');
      final ei = layers.indexWhere((e) => e.id == id);
      if (ei < 0) {
        throw const CommandFailure('not_found', 'Camada não encontrada.');
      }
      var e = layers[ei];
      if (e.locked && c.name != 'element.setLocked') {
        throw const CommandFailure('locked', 'Desbloqueie a camada primeiro.');
      }
      switch (c.name) {
        case 'element.setOuterShadow':
        case 'element.removeOuterShadow':
          if (e.content is! ShapeElement && e.content is! ImageElement) {
            throw const CommandFailure(
                'wrong_type', 'Selecione uma forma ou imagem.');
          }
          final current = e.content.effects ?? const ShapeEffects();
          final shadow = c.name == 'element.removeOuterShadow'
              ? null
              : ShadowEffect(
                  color: _color(a, 'color')
                      .withValues(alpha: _number(a, 'alpha', min: 0, max: 1)),
                  blurEmu: _number(a, 'blurPt', min: 0, max: 100) * 12700,
                  distEmu: _number(a, 'distancePt', min: 0, max: 100) * 12700,
                  dirDeg: _number(a, 'angleDeg', min: 0, max: 360),
                  scaleX: current.outerShadow?.scaleX ?? 1,
                  scaleY: current.outerShadow?.scaleY ?? 1,
                );
          final effects = ShapeEffects(
            outerShadow: shadow,
            innerShadow: current.innerShadow,
            glow: current.glow,
            softEdgeEmu: current.softEdgeEmu,
            reflection: current.reflection,
          );
          e = e.copyWith(
              content: switch (e.content) {
            ShapeElement shape => shape.copyWith(effects: effects),
            ImageElement image => image.copyWith(effects: effects),
            _ => e.content,
          });
        case 'image.replace':
          if (e.content is! ImageElement) {
            throw const CommandFailure('wrong_type', 'Selecione uma imagem.');
          }
          try {
            final (bytes, mimeType) = _validatedImage(a);
            e = e.copyWith(
              content: (e.content as ImageElement).copyWith(
                imageBytes: bytes,
                mimeType: mimeType,
              ),
            );
          } on FormatException {
            throw const CommandFailure(
              'invalid_input',
              'Imagem inválida ou maior que 25 MB.',
            );
          }
        case 'image.setCrop':
          if (e.content is! ImageElement) {
            throw const CommandFailure('wrong_type', 'Selecione uma imagem.');
          }
          final left = _number(a, 'left', min: 0, max: 0.99);
          final top = _number(a, 'top', min: 0, max: 0.99);
          final right = _number(a, 'right', min: 0, max: 0.99);
          final bottom = _number(a, 'bottom', min: 0, max: 0.99);
          if (left + right >= 1 || top + bottom >= 1) {
            throw const CommandFailure(
              'invalid_input',
              'O recorte deve deixar uma área visível da imagem.',
            );
          }
          e = e.copyWith(
            content: (e.content as ImageElement).copyWith(
              crop: RelativeRect.fromLTRB(left, top, right, bottom),
            ),
          );
        case 'image.setAlpha':
          if (e.content is! ImageElement) {
            throw const CommandFailure('wrong_type', 'Selecione uma imagem.');
          }
          final image = e.content as ImageElement;
          e = e.copyWith(
            content: image.copyWith(
              adjustments: (image.adjustments ?? const ImageAdjustments())
                  .copyWith(alpha: _number(a, 'alpha', min: 0, max: 1)),
            ),
          );
        case 'image.setBorder':
          if (e.content is! ImageElement) {
            throw const CommandFailure('wrong_type', 'Selecione uma imagem.');
          }
          final image = e.content as ImageElement;
          e = e.copyWith(
            content: image.copyWith(
              outline: (image.outline ?? const ShapeLine()).copyWith(
                color: _color(a, 'color'),
                widthPt: _number(a, 'widthPt', min: 0, max: 100),
              ),
            ),
          );
        case 'shape.setFill':
          if (e.content is! ShapeElement) {
            throw const CommandFailure('wrong_type', 'Selecione uma forma.');
          }
          final currentFill = (e.content as ShapeElement).fill;
          e = e.copyWith(
            content: (e.content as ShapeElement).copyWith(
              fill: SolidFill(_color(a, 'color').withValues(
                alpha: currentFill is SolidFill ? currentFill.color.a : 1,
              )),
            ),
          );
        case 'shape.setFillAlpha':
          if (e.content is! ShapeElement ||
              (e.content as ShapeElement).fill is! SolidFill) {
            throw const CommandFailure('wrong_type',
                'Selecione uma forma com preenchimento de cor sólida.');
          }
          final shape = e.content as ShapeElement;
          final fill = shape.fill as SolidFill;
          e = e.copyWith(
            content: shape.copyWith(
              fill: SolidFill(fill.color.withValues(
                alpha: _number(a, 'alpha', min: 0, max: 1),
              )),
            ),
          );
        case 'shape.setGradient':
          if (e.content is! ShapeElement) {
            throw const CommandFailure('wrong_type', 'Selecione uma forma.');
          }
          e = e.copyWith(
            content: (e.content as ShapeElement).copyWith(
              fill: GradientFill(
                stops: [
                  GradientStop(color: _color(a, 'startColor'), position: 0),
                  GradientStop(color: _color(a, 'endColor'), position: 1),
                ],
                angleDeg: _number(a, 'angleDeg', min: 0, max: 360),
              ),
            ),
          );
        case 'shape.setGradientStop':
          if (e.content is! ShapeElement ||
              (e.content as ShapeElement).fill is! GradientFill) {
            throw const CommandFailure('wrong_type',
                'Selecione uma forma com preenchimento gradiente.');
          }
          final shape = e.content as ShapeElement;
          final gradient = shape.fill as GradientFill;
          final rawIndex = a['stopIndex'];
          if (rawIndex is! int) {
            throw const CommandFailure(
                'invalid_input', 'Índice de parada de gradiente inválido.');
          }
          final index = rawIndex;
          if (index < 0 || index >= gradient.stops.length) {
            throw const CommandFailure(
                'invalid_input', 'Índice de parada de gradiente inválido.');
          }
          final stops = [...gradient.stops];
          final position = _number(a, 'position', min: 0, max: 1);
          if ((index > 0 && position < stops[index - 1].position) ||
              (index + 1 < stops.length &&
                  position > stops[index + 1].position)) {
            throw const CommandFailure('invalid_input',
                'A parada deve permanecer entre as paradas vizinhas.');
          }
          stops[index] = GradientStop(
            color: _color(a, 'color')
                .withValues(alpha: gradient.stops[index].color.a),
            position: position,
          );
          e = e.copyWith(
            content: shape.copyWith(
              fill: GradientFill(
                stops: stops,
                angleDeg: gradient.angleDeg,
                kind: gradient.kind,
                fillToRect: gradient.fillToRect,
                scaled: gradient.scaled,
                rotateWithShape: gradient.rotateWithShape,
              ),
            ),
          );
        case 'shape.setGradientAngle':
          if (e.content is! ShapeElement ||
              (e.content as ShapeElement).fill is! GradientFill) {
            throw const CommandFailure('wrong_type',
                'Selecione uma forma com preenchimento gradiente.');
          }
          final shape = e.content as ShapeElement;
          final gradient = shape.fill as GradientFill;
          if (gradient.kind != 'linear') {
            throw const CommandFailure(
                'unsupported', 'Ângulo só se aplica a gradientes lineares.');
          }
          e = e.copyWith(
            content: shape.copyWith(
              fill: GradientFill(
                stops: gradient.stops,
                angleDeg: _number(a, 'angleDeg', min: 0, max: 360),
                kind: gradient.kind,
                fillToRect: gradient.fillToRect,
                scaled: gradient.scaled,
                rotateWithShape: gradient.rotateWithShape,
              ),
            ),
          );
        case 'shape.setOutline':
          if (e.content is! ShapeElement) {
            throw const CommandFailure('wrong_type', 'Selecione uma forma.');
          }
          final shape = e.content as ShapeElement;
          final color = _color(a, 'color');
          final width = _number(a, 'widthPt', min: 0, max: 100);
          final dash = a.containsKey('dash') ? _string(a, 'dash') : null;
          if (dash != null &&
              !const {'solid', 'dot', 'dash', 'lgDash', 'dashDot'}
                  .contains(dash)) {
            throw const CommandFailure('invalid_input', 'Tracejado inválido.');
          }
          LineEnd? end(String key) {
            if (!a.containsKey(key)) return null;
            final value = _string(a, key);
            if (!const {
              'none',
              'triangle',
              'stealth',
              'diamond',
              'oval',
              'arrow'
            }.contains(value)) {
              throw const CommandFailure(
                  'invalid_input', 'Ponta de seta inválida.');
            }
            return LineEnd(type: value);
          }
          e = e.copyWith(
            content: shape.copyWith(
              outline: (shape.outline ?? const ShapeLine()).copyWith(
                  color: color,
                  widthPt: width,
                  dash: dash,
                  headEnd: end('startArrow'),
                  tailEnd: end('endArrow')),
            ),
          );
        case 'connector.attach':
          if (e.content is! ShapeElement ||
              !(e.content as ShapeElement).isConnector) {
            throw const CommandFailure('wrong_type', 'Selecione um conector.');
          }
          final start =
              _attachment(a, 'startElementId', 'startSiteIndex', layers);
          final end = _attachment(a, 'endElementId', 'endSiteIndex', layers);
          if (start != null && start.layerId == end?.layerId) {
            throw const CommandFailure(
                'invalid_input', 'Selecione duas formas diferentes.');
          }
          e = e.copyWith(
            content: (e.content as ShapeElement).copyWith(
              startConnection: start,
              endConnection: end,
              clearStartConnection: start == null,
              clearEndConnection: end == null,
            ),
          );
        case 'text.changeStyle':
          if (e.content is! ShapeElement) {
            throw const CommandFailure('wrong_type', 'Selecione texto.');
          }
          final changes = _runStyleChanges(a);
          final map = Map<String, dynamic>.from(encodeNative(e.content) as Map);
          for (final paragraph in map['paragraphs'] as List) {
            for (final run in paragraph['runs'] as List) {
              (run['props'] as Map).addAll(changes);
            }
          }
          e = e.copyWith(content: decodeNative(map) as ShapeElement);
        case 'text.setLayout':
          if (e.content is! ShapeElement) {
            throw const CommandFailure('wrong_type', 'Selecione texto.');
          }
          if (!a.keys.any((key) => key != 'slideId' && key != 'elementId')) {
            throw const CommandFailure('invalid_input',
                'Informe uma propriedade de disposição do texto.');
          }
          final map = Map<String, dynamic>.from(encodeNative(e.content) as Map);
          final body = map['bodyProps'] as Map;
          if (a.containsKey('horizontal')) {
            final horizontal = _string(a, 'horizontal');
            if (!const {'left', 'center', 'right', 'justify'}
                .contains(horizontal)) {
              throw const CommandFailure(
                  'invalid_input', 'Alinhamento horizontal inválido.');
            }
            for (final paragraph in map['paragraphs'] as List) {
              (paragraph['props'] as Map)['alignment'] = horizontal;
            }
          }
          if (a.containsKey('vertical')) {
            final vertical = _string(a, 'vertical');
            if (!const {'top', 'middle', 'bottom'}.contains(vertical)) {
              throw const CommandFailure(
                  'invalid_input', 'Alinhamento vertical inválido.');
            }
            body['vertAlign'] = vertical;
          }
          if (a.containsKey('orientation')) {
            final orientation = _string(a, 'orientation');
            if (!const {'horz', 'vert', 'vert270'}.contains(orientation)) {
              throw const CommandFailure(
                  'invalid_input', 'Orientação do texto inválida.');
            }
            body['vert'] = orientation;
          }
          if (a.containsKey('wrap')) {
            body['wordWrap'] = _bool(a, 'wrap');
          }
          for (final (key, field) in [
            ('marginLeftPt', 'insetLeftEmu'),
            ('marginRightPt', 'insetRightEmu'),
            ('marginTopPt', 'insetTopEmu'),
            ('marginBottomPt', 'insetBottomEmu'),
          ]) {
            if (a.containsKey(key)) {
              body[field] = _number(a, key, min: 0, max: 720) * 12700;
            }
          }
          e = e.copyWith(content: decodeNative(map) as ShapeElement);
        case 'text.setParagraphFormat':
          if (e.content is! ShapeElement) {
            throw const CommandFailure('wrong_type', 'Selecione texto.');
          }
          final shape = e.content as ShapeElement;
          final index = a['paragraphIndex'];
          if (index is! int || index < 0 || index >= shape.paragraphs.length) {
            throw const CommandFailure('invalid_input', 'Parágrafo inválido.');
          }
          if (!a.keys.any((key) =>
              key != 'slideId' &&
              key != 'elementId' &&
              key != 'paragraphIndex')) {
            throw const CommandFailure(
                'invalid_input', 'Informe uma propriedade do parágrafo.');
          }
          final map = Map<String, dynamic>.from(encodeNative(shape) as Map);
          final props = ((map['paragraphs'] as List)[index]['props']) as Map;
          for (final (key, ptKey, pctKey, min) in [
            ('spaceBeforePt', 'spaceBeforePt', 'spaceBeforePct', 0.0),
            ('spaceAfterPt', 'spaceAfterPt', 'spaceAfterPct', 0.0),
            ('lineSpacingPt', 'lineSpacingPt', 'lineSpacingPct', 1.0),
          ]) {
            if (a.containsKey(key)) {
              props[ptKey] = _number(a, key, min: min, max: 720);
              props[pctKey] = null;
            }
          }
          if (a.containsKey('leftIndentPt')) {
            props['marLeftEmu'] =
                _number(a, 'leftIndentPt', min: 0, max: 720) * 12700;
          }
          if (a.containsKey('firstLineIndentPt')) {
            props['indentEmu'] =
                _number(a, 'firstLineIndentPt', min: -720, max: 720) * 12700;
          }
          if (a.containsKey('level')) {
            final level = a['level'];
            if (level is! int || level < 0 || level > 8) {
              throw const CommandFailure(
                  'invalid_input', 'Nível de lista inválido.');
            }
            props['level'] = level;
          }
          final originalBullet = shape.paragraphs[index].props.bullet;
          final style = a.containsKey('bulletStyle')
              ? _string(a, 'bulletStyle')
              : originalBullet == null
                  ? 'none'
                  : originalBullet.isAutoNum
                      ? 'number'
                      : 'char';
          if (!const {'none', 'char', 'number'}.contains(style)) {
            throw const CommandFailure(
                'invalid_input', 'Tipo de marcador inválido.');
          }
          if (a.containsKey('bulletChar') && style != 'char') {
            throw const CommandFailure('invalid_input',
                'Escolha marcador de caractere para alterar seu símbolo.');
          }
          if ((a.containsKey('numberScheme') || a.containsKey('numberStart')) &&
              style != 'number') {
            throw const CommandFailure('invalid_input',
                'Escolha numeração para alterar o esquema ou início.');
          }
          if (a.keys.any((key) => const {
                'bulletStyle',
                'bulletChar',
                'numberScheme',
                'numberStart'
              }.contains(key))) {
            if (style == 'none' &&
                a.keys.any((key) =>
                    key == 'bulletChar' ||
                    key == 'numberScheme' ||
                    key == 'numberStart')) {
              throw const CommandFailure('invalid_input',
                  'Escolha um marcador ou numeração para editar seus detalhes.');
            }
            final char = a.containsKey('bulletChar')
                ? _string(a, 'bulletChar')
                : originalBullet?.char ?? '•';
            if (style == 'char' && (char.isEmpty || char.runes.length > 2)) {
              throw const CommandFailure(
                  'invalid_input', 'Informe um marcador curto.');
            }
            final scheme = a.containsKey('numberScheme')
                ? _string(a, 'numberScheme')
                : originalBullet?.autoNumScheme ?? 'arabicPeriod';
            if (style == 'number' &&
                !const {
                  'arabicPeriod',
                  'arabicParenR',
                  'romanUcPeriod',
                  'romanLcPeriod',
                  'alphaUcPeriod',
                  'alphaLcPeriod'
                }.contains(scheme) &&
                (a.containsKey('numberScheme') ||
                    originalBullet?.autoNumScheme != scheme)) {
              throw const CommandFailure(
                  'invalid_input', 'Esquema de numeração inválido.');
            }
            final start = a.containsKey('numberStart')
                ? a['numberStart']
                : originalBullet?.startAt ?? 1;
            if (start is! int || start < 1 || start > 32767) {
              throw const CommandFailure(
                  'invalid_input', 'Início da numeração inválido.');
            }
            props['bullet'] = style == 'none'
                ? null
                : encodeNative(BulletSpec(
                    char: style == 'char' ? char : null,
                    isAutoNum: style == 'number',
                    autoNumScheme: style == 'number' ? scheme : null,
                    startAt: start,
                    color: originalBullet?.color,
                    fontFamily: originalBullet?.fontFamily,
                    sizePct: originalBullet?.sizePct,
                    sizePts: originalBullet?.sizePts,
                  ));
          }
          e = e.copyWith(content: decodeNative(map) as ShapeElement);
        case 'element.move':
          e = e.copyWith(x: _number(a, 'x'), y: _number(a, 'y'));
        case 'element.resize':
          e = e.copyWith(
            width: _number(a, 'width', min: 1),
            height: _number(a, 'height', min: 1),
          );
        case 'element.rotate':
          if (e.content is TableElement) {
            throw const CommandFailure(
              'unsupported',
              'Rotação de tabelas ainda não suportada.',
            );
          }
          e = e.copyWith(rotation: _number(a, 'rotation'));
        case 'element.changeOpacity':
          e = e.copyWith(opacity: _number(a, 'opacity', min: 0, max: 1));
        case 'element.setVisible':
          e = e.copyWith(visible: _bool(a, 'visible'));
        case 'element.setLocked':
          e = e.copyWith(locked: _bool(a, 'locked'));
        case 'text.update':
          if (e.content is! ShapeElement) {
            throw const CommandFailure(
              'wrong_type',
              'Selecione uma camada de texto.',
            );
          }
          e = e.copyWith(
            content: replaceLayerText(
              e,
              d.source,
              _string(a, 'text', allowEmpty: true),
            ),
          );
        case 'text.updateRun':
          if (e.content is! ShapeElement) {
            throw const CommandFailure(
              'wrong_type',
              'Selecione uma caixa de texto.',
            );
          }
          final shape = e.content as ShapeElement;
          final paragraphIndex = a['paragraphIndex'];
          final runIndex = a['runIndex'];
          if (paragraphIndex is! int ||
              paragraphIndex < 0 ||
              paragraphIndex >= shape.paragraphs.length ||
              runIndex is! int ||
              runIndex < 0 ||
              runIndex >= shape.paragraphs[paragraphIndex].runs.length) {
            throw const CommandFailure(
              'invalid_input',
              'Trecho de texto inválido.',
            );
          }
          final paragraphs = [...shape.paragraphs];
          final paragraph = paragraphs[paragraphIndex];
          final runs = [...paragraph.runs];
          runs[runIndex] = TextRun(
            text: _string(a, 'text', allowEmpty: true),
            props: runs[runIndex].props,
          );
          paragraphs[paragraphIndex] = TextParagraph(
            runs: runs,
            props: paragraph.props,
            endProps: paragraph.endProps,
          );
          e = e.copyWith(content: shape.copyWith(paragraphs: paragraphs));
        case 'table.mergeCells':
        case 'table.unmergeCell':
          if (e.content is! TableElement) {
            throw const CommandFailure('wrong_type', 'Selecione uma tabela.');
          }
          final table = e.content as TableElement;
          final rowIndex = a['rowIndex'], cellIndex = a['cellIndex'];
          if (rowIndex is! int ||
              cellIndex is! int ||
              rowIndex < 0 ||
              rowIndex >= table.rows.length ||
              cellIndex < 0 ||
              cellIndex >= table.rows[rowIndex].cells.length) {
            throw const CommandFailure('invalid_input', 'Célula inválida.');
          }
          final anchor = table.rows[rowIndex].cells[cellIndex];
          final int rowsToMerge, columnsToMerge;
          if (c.name == 'table.mergeCells') {
            final rowSpan = a['rowSpan'], columnSpan = a['columnSpan'];
            if (rowSpan is! int ||
                columnSpan is! int ||
                rowSpan < 1 ||
                columnSpan < 1 ||
                rowSpan * columnSpan < 2) {
              throw const CommandFailure(
                  'invalid_input', 'Selecione ao menos duas células.');
            }
            rowsToMerge = rowSpan;
            columnsToMerge = columnSpan;
          } else {
            if (anchor.hMerge ||
                anchor.vMerge ||
                (anchor.gridSpan == 1 && anchor.rowSpan == 1)) {
              throw const CommandFailure('invalid_input',
                  'Selecione a célula principal da mesclagem.');
            }
            rowsToMerge = anchor.rowSpan;
            columnsToMerge = anchor.gridSpan;
          }
          if (rowIndex + rowsToMerge > table.rows.length ||
              table.rows.skip(rowIndex).take(rowsToMerge).any(
                  (row) => cellIndex + columnsToMerge > row.cells.length)) {
            throw const CommandFailure(
                'invalid_input', 'A mesclagem ultrapassa a grade da tabela.');
          }
          final rows = [...table.rows];
          for (var r = rowIndex; r < rowIndex + rowsToMerge; r++) {
            final cells = [...rows[r].cells];
            for (var col = cellIndex; col < cellIndex + columnsToMerge; col++) {
              final cell = cells[col];
              final top = r == rowIndex, left = col == cellIndex;
              if (c.name == 'table.mergeCells') {
                if (cell.gridSpan != 1 ||
                    cell.rowSpan != 1 ||
                    cell.hMerge ||
                    cell.vMerge) {
                  throw const CommandFailure(
                      'unsupported', 'A área já contém células mescladas.');
                }
              } else if (!top || !left) {
                if (cell.hMerge != !left || cell.vMerge != !top) {
                  throw const CommandFailure(
                      'unsupported', 'A mesclagem existente é irregular.');
                }
              }
              cells[col] = cell.copyWith(
                gridSpan:
                    c.name == 'table.mergeCells' && left ? columnsToMerge : 1,
                rowSpan: c.name == 'table.mergeCells' && top ? rowsToMerge : 1,
                hMerge: c.name == 'table.mergeCells' && !left,
                vMerge: c.name == 'table.mergeCells' && !top,
              );
            }
            rows[r] = SlideTableRow(cells: cells, heightEmu: rows[r].heightEmu);
          }
          e = e.copyWith(content: table.copyWith(rows: rows));
        case 'table.insertRow':
        case 'table.deleteRow':
        case 'table.insertColumn':
        case 'table.deleteColumn':
          if (e.content is! TableElement) {
            throw const CommandFailure('wrong_type', 'Selecione uma tabela.');
          }
          final table = e.content as TableElement;
          if (table.rows.any((row) => row.cells.any((cell) =>
              cell.gridSpan != 1 ||
              cell.rowSpan != 1 ||
              cell.hMerge ||
              cell.vMerge))) {
            throw const CommandFailure('unsupported',
                'Desfaça as mesclagens antes de alterar a tabela.');
          }
          if (c.name == 'table.insertRow' && table.rows.length >= 30) {
            throw const CommandFailure(
                'invalid_input', 'A tabela pode ter no máximo 30 linhas.');
          }
          if (c.name == 'table.insertColumn' &&
              table.colWidthsEmu.length >= 30) {
            throw const CommandFailure(
                'invalid_input', 'A tabela pode ter no máximo 30 colunas.');
          }
          if (c.name.endsWith('Column') &&
              (table.colWidthsEmu.isEmpty ||
                  table.rows.any((row) =>
                      row.cells.length != table.colWidthsEmu.length))) {
            throw const CommandFailure(
                'unsupported', 'A grade de colunas desta tabela é irregular.');
          }
          final index = a['index'];
          final edit = TableStructureEdit(
              c.name.substring('table.'.length), index is int ? index : -1);
          List<SlideTableRow> nextRows;
          List<double> nextWidths;
          try {
            nextRows = edit.applyToRows(table.rows);
            nextWidths = edit.applyToColumns(table.colWidthsEmu);
          } on FormatException {
            throw const CommandFailure('invalid_input', 'Índice inválido.');
          }
          final oldHeight =
              table.rows.fold<double>(0, (sum, row) => sum + row.heightEmu);
          final newHeight =
              nextRows.fold<double>(0, (sum, row) => sum + row.heightEmu);
          final oldWidth =
              table.colWidthsEmu.fold<double>(0, (sum, width) => sum + width);
          final newWidth =
              nextWidths.fold<double>(0, (sum, width) => sum + width);
          e = e.copyWith(
            height: oldHeight > 0 ? e.height * newHeight / oldHeight : e.height,
            width: oldWidth > 0 ? e.width * newWidth / oldWidth : e.width,
            content: table.copyWith(
              rows: nextRows,
              colWidthsEmu: nextWidths,
              structureEdits: [...table.structureEdits, edit],
            ),
          );
        case 'table.updateCellRun':
        case 'table.changeCellRunStyle':
        case 'table.fillEmptyCell':
        case 'table.setCellFill':
        case 'table.setCellFillAlpha':
          if (e.content is! TableElement) {
            throw const CommandFailure('wrong_type', 'Selecione uma tabela.');
          }
          final table = e.content as TableElement;
          final rowIndex = a['rowIndex'];
          final cellIndex = a['cellIndex'];
          if (rowIndex is! int ||
              rowIndex < 0 ||
              rowIndex >= table.rows.length ||
              cellIndex is! int ||
              cellIndex < 0 ||
              cellIndex >= table.rows[rowIndex].cells.length) {
            throw const CommandFailure('invalid_input', 'Célula inválida.');
          }
          final rows = [...table.rows];
          final row = rows[rowIndex];
          final cells = [...row.cells];
          final cell = cells[cellIndex];
          if (cell.hMerge || cell.vMerge) {
            throw const CommandFailure(
                'invalid_input', 'Edite a célula principal da mesclagem.');
          }
          if (c.name == 'table.setCellFill' ||
              c.name == 'table.setCellFillAlpha') {
            final ShapeFill fill;
            if (c.name == 'table.setCellFill') {
              final current = cell.fill;
              fill = SolidFill(_color(a, 'color').withValues(
                alpha: current is SolidFill ? current.color.a : 1,
              ));
            } else {
              if (cell.fill is! SolidFill) {
                throw const CommandFailure('wrong_type',
                    'A célula precisa ter uma cor sólida para alterar a opacidade.');
              }
              fill = SolidFill((cell.fill as SolidFill)
                  .color
                  .withValues(alpha: _number(a, 'alpha', min: 0, max: 1)));
            }
            cells[cellIndex] = cell.copyWith(fill: fill);
            rows[rowIndex] =
                SlideTableRow(cells: cells, heightEmu: row.heightEmu);
            e = e.copyWith(content: table.copyWith(rows: rows));
            break;
          }
          final paragraphs = [...cell.paragraphs];
          if (c.name == 'table.fillEmptyCell') {
            final value = _string(a, 'text', allowEmpty: true);
            if (paragraphs.any((paragraph) => paragraph.runs.isNotEmpty)) {
              throw const CommandFailure('invalid_input',
                  'A célula já contém texto; edite o trecho existente.');
            }
            paragraphs
              ..clear()
              ..add(TextParagraph(
                runs: [TextRun(text: value, props: RunProperties.empty)],
                props: const ParagraphProperties(),
              ));
          } else {
            final paragraphIndex = a['paragraphIndex'];
            final runIndex = a['runIndex'];
            if (paragraphIndex is! int ||
                paragraphIndex < 0 ||
                paragraphIndex >= paragraphs.length ||
                runIndex is! int ||
                runIndex < 0 ||
                runIndex >= paragraphs[paragraphIndex].runs.length) {
              throw const CommandFailure(
                  'invalid_input', 'Trecho da célula inválido.');
            }
            final paragraph = paragraphs[paragraphIndex];
            final runs = [...paragraph.runs];
            final previous = runs[runIndex];
            if (c.name == 'table.changeCellRunStyle') {
              final props = Map<String, dynamic>.from(
                  encodeNative(previous.props) as Map);
              props.addAll(_runStyleChanges(a));
              runs[runIndex] = TextRun(
                text: previous.text,
                props: decodeNative(props) as RunProperties,
              );
            } else {
              runs[runIndex] = TextRun(
                text: _string(a, 'text', allowEmpty: true),
                props: previous.props,
              );
            }
            paragraphs[paragraphIndex] = TextParagraph(
                runs: runs,
                props: paragraph.props,
                endProps: paragraph.endProps);
          }
          cells[cellIndex] = cell.copyWith(paragraphs: paragraphs);
          rows[rowIndex] =
              SlideTableRow(cells: cells, heightEmu: row.heightEmu);
          e = e.copyWith(content: table.copyWith(rows: rows));
        case 'text.setHyperlink':
          if (e.content is! ShapeElement) {
            throw const CommandFailure(
                'wrong_type', 'Selecione uma caixa de texto.');
          }
          final shape = e.content as ShapeElement;
          final paragraphIndex = a['paragraphIndex'];
          final runIndex = a['runIndex'];
          if (paragraphIndex is! int ||
              paragraphIndex < 0 ||
              paragraphIndex >= shape.paragraphs.length ||
              runIndex is! int ||
              runIndex < 0 ||
              runIndex >= shape.paragraphs[paragraphIndex].runs.length) {
            throw const CommandFailure(
                'invalid_input', 'Trecho de texto inválido.');
          }
          final url = _string(a, 'url', allowEmpty: true).trim();
          final uri = Uri.tryParse(url);
          if (url.length > 4096 ||
              url.contains(RegExp(r'[\r\n]')) ||
              (url.isNotEmpty &&
                  (uri == null ||
                      !uri.hasScheme ||
                      ((uri.scheme == 'http' || uri.scheme == 'https') &&
                          uri.host.isEmpty)))) {
            throw const CommandFailure(
                'invalid_input', 'Informe uma URL absoluta válida.');
          }
          final paragraphs = [...shape.paragraphs];
          final paragraph = paragraphs[paragraphIndex];
          final runs = [...paragraph.runs];
          final run = runs[runIndex];
          runs[runIndex] = TextRun(
            text: run.text,
            props: run.props.copyWith(
              hyperlink: url.isNotEmpty,
              hyperlinkTarget: url,
              clearHyperlinkTarget: url.isEmpty,
            ),
          );
          paragraphs[paragraphIndex] = TextParagraph(
            runs: runs,
            props: paragraph.props,
            endProps: paragraph.endProps,
          );
          e = e.copyWith(content: shape.copyWith(paragraphs: paragraphs));
        case 'element.setQuizMarker':
          final marker = _string(a, 'marker', allowEmpty: true);
          final previousContent = e.content;
          e = e.copyWith(content: _withAltText(e.content, marker));
          final definition = PptxQuizMarker.parse(marker) == null
              ? null
              : _validatedQuizDefinition(marker,
                  previous: switch (previousContent) {
                    ShapeElement(:final altText) => altText,
                    ImageElement(:final altText) => altText,
                    _ => null,
                  });
          if (definition != null && definition.isSupported) {
            for (var i = 0; i < layers.length; i++) {
              final content = layers[i].content;
              if (content is ImageElement &&
                  content.altText == 'LazecQuizPreview') {
                layers[i] = layers[i].copyWith(
                  content: content.copyWith(
                    imageBytes: QuizPreviewRenderer.render(definition),
                  ),
                );
              }
            }
          }
        case 'element.delete':
          layers.removeAt(ei);
        case 'element.duplicate':
          layers.insert(
            ei + 1,
            e.copyWith(
              id: _id(d),
              content: e.content.copyWith(groupIds: const []),
              x: e.x + 20,
              y: e.y + 20,
            ),
          );
        case 'element.changeLayer':
          final index = a['index'];
          if (index is! int || index < 0 || index >= layers.length) {
            throw const CommandFailure(
              'invalid_input',
              'Índice de camada inválido.',
            );
          }
          layers.removeAt(ei);
          layers.insert(index, e);
        default:
          throw CommandFailure(
            'unknown_command',
            'Comando desconhecido: ${c.name}',
          );
      }
      if (!{
        'element.delete',
        'element.duplicate',
        'element.changeLayer',
      }.contains(c.name)) {
        layers[ei] = e;
      }
    }
    if (c.name == 'connector.create' ||
        c.name == 'connector.attach' ||
        ((c.name == 'element.move' || c.name == 'element.resize') &&
            a['elementId'] is String &&
            layers.any((layer) =>
                layer.id == a['elementId'] &&
                layer.content is ShapeElement &&
                !(layer.content as ShapeElement).isConnector))) {
      _synchronizeConnectorBounds(layers);
    }
    if (c.name == 'element.delete') {
      final deletedId = a['elementId'];
      final deletedShapeId = slide.layers
          .where((layer) => layer.id == deletedId)
          .firstOrNull
          ?.content
          .shapeId;
      bool lostTarget(ConnectorAttachment? connection) =>
          connection?.layerId == deletedId ||
          (connection?.layerId == null &&
              deletedShapeId != null &&
              deletedShapeId > 0 &&
              connection?.shapeId == deletedShapeId &&
              !layers.any((layer) => layer.content.shapeId == deletedShapeId));
      for (var index = 0; index < layers.length; index++) {
        final content = layers[index].content;
        if (content is! ShapeElement || !content.isConnector) continue;
        if (lostTarget(content.startConnection) ||
            lostTarget(content.endConnection)) {
          layers[index] = layers[index].copyWith(
            content: content.copyWith(
              clearStartConnection: lostTarget(content.startConnection),
              clearEndConnection: lostTarget(content.endConnection),
            ),
          );
        }
      }
      final pendingGroups = <int>{
        for (final layer in layers)
          for (final groupId in layer.content.groupIds)
            if (groupId < 0) groupId,
      };
      for (final groupId in pendingGroups) {
        final remaining = layers
            .where((layer) => layer.content.groupIds.contains(groupId))
            .toList();
        if (remaining.length == 1) {
          final index = layers.indexOf(remaining.single);
          final layer = layers[index];
          layers[index] = layer.copyWith(
              content: layer.content.copyWith(groupIds: const []));
        }
      }
    }
    slides[si] = slide.copyWith(
      layers: layers,
      groupRotations: {
        for (final entry in slide.groupRotations.entries)
          if (layers
                  .where((layer) => layer.content.groupIds.contains(entry.key))
                  .length >=
              2)
            entry.key: entry.value,
      },
      animations: slide.animations.where(
        (a) => layers.any((e) => e.id == a.elementId),
      ),
    );
    return d.withSlides(slides);
  }

  PresentationLayer _cloneSlideLayer(
      PresentationLayer layer, String id, Map<String, String> activityIdMap) {
    final content = layer.content;
    if (content is ImageElement) {
      var altText = content.altText;
      for (final entry in activityIdMap.entries) {
        final prefix = 'LazecDashboardPreview:${entry.key}:';
        if (altText?.startsWith(prefix) == true) {
          altText = 'LazecDashboardPreview:${entry.value}:'
              '${altText!.substring(prefix.length)}';
          break;
        }
      }
      return layer.copyWith(
          id: id, content: content.copyWith(altText: altText));
    }
    return layer.copyWith(id: id);
  }

  void _synchronizeConnectorBounds(List<PresentationLayer> layers) {
    (double, double)? point(ConnectorAttachment? connection) {
      if (connection == null || connection.siteIndex > 3) return null;
      final target = layers
          .where((layer) =>
              layer.id == connection.layerId ||
              (connection.layerId == null &&
                  layer.content.shapeId == connection.shapeId))
          .firstOrNull;
      if (target == null || target.rotation.abs() > 0.001) return null;
      final shape = target.content;
      if (shape is! ShapeElement ||
          shape.isConnector ||
          !const {'rect', 'roundRect', 'ellipse'}
              .contains(shape.presetGeometry)) {
        return null;
      }
      return switch (connection.siteIndex) {
        0 => (target.x + target.width / 2, target.y),
        1 => (target.x, target.y + target.height / 2),
        2 => (target.x + target.width / 2, target.y + target.height),
        _ => (target.x + target.width, target.y + target.height / 2),
      };
    }

    for (var index = 0; index < layers.length; index++) {
      final layer = layers[index];
      final shape = layer.content;
      if (shape is! ShapeElement || !shape.isConnector) continue;
      final start = point(shape.startConnection);
      final end = point(shape.endConnection);
      if (start == null || end == null) continue;
      layers[index] = layer.copyWith(
        x: math.min(start.$1, end.$1),
        y: math.min(start.$2, end.$2),
        width: math.max((start.$1 - end.$1).abs(), 1),
        height: math.max((start.$2 - end.$2).abs(), 1),
        content: shape.copyWith(
          flipH: start.$1 > end.$1,
          flipV: start.$2 > end.$2,
        ),
      );
    }
  }

  SlideElement _withAltText(SlideElement content, String marker) {
    return switch (content) {
      ShapeElement() => content.copyWith(altText: marker),
      ImageElement() => content.copyWith(altText: marker),
      _ =>
        throw const CommandFailure('wrong_type', 'Selecione texto ou imagem.'),
    };
  }

  (Uint8List, String) _validatedImage(Map<String, Object?> input) {
    final bytes = Uint8List.fromList(base64Decode(_string(input, 'base64')));
    if (bytes.isEmpty ||
        bytes.length > 25 * 1024 * 1024 ||
        img.decodeImage(bytes) == null) {
      throw const FormatException('Imagem inválida ou maior que 25 MB.');
    }
    final expectedMime = switch (img.findFormatForData(bytes)) {
      img.ImageFormat.png => 'image/png',
      img.ImageFormat.jpg => 'image/jpeg',
      img.ImageFormat.webp => 'image/webp',
      img.ImageFormat.gif => 'image/gif',
      img.ImageFormat.bmp => 'image/bmp',
      img.ImageFormat.tiff => 'image/tiff',
      _ => null,
    };
    final suppliedMime = _string(input, 'mimeType').toLowerCase();
    if (expectedMime == null ||
        (suppliedMime != expectedMime &&
            !(expectedMime == 'image/jpeg' && suppliedMime == 'image/jpg'))) {
      throw const FormatException('Formato ou MIME de imagem incompatível.');
    }
    return (bytes.asUnmodifiableView(), expectedMime);
  }

  Color _color(Map<String, Object?> input, String key) {
    final value = input[key];
    if (value is! String || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
      throw const CommandFailure(
        'invalid_input',
        'Use uma cor hexadecimal #RRGGBB.',
      );
    }
    return Color(0xff000000 | int.parse(value.substring(1), radix: 16));
  }

  Map<String, Object?> _runStyleChanges(Map<String, Object?> args) {
    const keys = {
      'fontSize',
      'color',
      'fontFamily',
      'bold',
      'italic',
      'underline',
      'strikethrough',
    };
    if (!args.keys.any(keys.contains)) {
      throw const CommandFailure(
          'invalid_input', 'Informe um estilo de texto.');
    }
    final changes = <String, Object?>{};
    if (args.containsKey('fontSize')) {
      changes['fontSizePt'] = _number(args, 'fontSize', min: 1, max: 400);
    }
    if (args.containsKey('color')) {
      changes['color'] = _color(args, 'color').toARGB32();
    }
    for (final key in ['bold', 'italic', 'underline', 'strikethrough']) {
      if (args.containsKey(key)) changes[key] = _bool(args, key);
    }
    if (args.containsKey('underline')) {
      changes['underlineStyle'] = _bool(args, 'underline') ? 'sng' : 'none';
    }
    if (args.containsKey('strikethrough')) {
      changes['doubleStrikethrough'] = false;
    }
    if (args.containsKey('fontFamily')) {
      final family = _string(args, 'fontFamily').trim();
      if (family.isEmpty) {
        throw const CommandFailure(
            'invalid_input', 'Informe a família da fonte.');
      }
      changes['fontFamily'] = family;
    }
    return changes;
  }

  /// Strict structural validation for every Quiz marker written to a deck.
  /// A marker of an unsupported/corrupt version may only be written back
  /// unchanged (round-trip); it can never be created or modified.
  static PptxQuizDefinition _validatedQuizDefinition(String marker,
      {String? previous}) {
    if (previous != null && previous != marker) {
      final existing = PptxQuizMarker.parse(previous) == null
          ? null
          : PptxQuizDefinition.fromMarker(previous);
      if (existing != null && !existing.isSupported) {
        // Never overwrite a Quiz this version cannot read.
        throw CommandFailure('invalid_input',
            existing.unsupportedReason ?? 'Quiz não suportado.');
      }
    }
    final definition = PptxQuizDefinition.fromMarker(marker);
    if (!definition.isSupported) {
      if (previous != null && previous == marker) return definition;
      throw CommandFailure('invalid_input',
          definition.unsupportedReason ?? 'Configuração de Quiz inválida.');
    }
    if (definition.hadLegacyCredentials) {
      throw const CommandFailure('invalid_input',
          'A configuração do Quiz não pode conter senhas ou tokens.');
    }
    final issues = definition.validate();
    if (issues.isNotEmpty) {
      throw CommandFailure('invalid_input',
          'Configuração de Quiz inválida: ${issues.join('; ')}.');
    }
    return definition;
  }

  String _string(
    Map<String, Object?> a,
    String key, {
    bool allowEmpty = false,
  }) {
    final v = a[key];
    if (v is! String || (!allowEmpty && v.trim().isEmpty)) {
      throw CommandFailure('invalid_input', 'Campo $key inválido.');
    }
    return v;
  }

  double _number(
    Map<String, Object?> a,
    String key, {
    double? min,
    double? max,
  }) {
    final v = a[key];
    if (v is! num ||
        !v.isFinite ||
        (min != null && v < min) ||
        (max != null && v > max)) {
      throw CommandFailure('invalid_input', 'Valor $key inválido.');
    }
    return v.toDouble();
  }

  bool _bool(Map<String, Object?> a, String key) {
    final v = a[key];
    if (v is! bool) {
      throw CommandFailure('invalid_input', 'Campo $key inválido.');
    }
    return v;
  }
}
