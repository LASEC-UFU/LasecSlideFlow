import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:crypto/crypto.dart';

import '../models/pptx_models.dart';
import '../platform/python_runtime.dart' as python_runtime;
import '../presentation/domain/interactive_activity.dart';
import '../presentation/domain/dashboard_activity.dart';
import '../presentation/domain/python_activity.dart';
import '../presentation/domain/python_runtime.dart';
import '../presentation/infrastructure/dashboard_package.dart';
import '../render/element_views.dart';
import '../presentation/domain/lasecsimul_simulation_gate.dart';

typedef PythonActivityCodeChanged = void Function(
    String activityId, String slideId, String code);
typedef DashboardExecutionRequested = void Function(
  String activityId,
  String slideId,
  DashboardActivity activity,
  DashboardPackage package,
);

/// Renderiza um único slide como widget Flutter.
class SlideRenderer extends StatelessWidget {
  final SlideData slide;
  final PresentationData presentation;

  /// IDs de shapes visíveis. null = tudo visível. shapeId==0 = sempre visível.
  final Set<int>? visibleIds;

  /// Step de animação atual (usado apenas para rebuild trigger).
  final int animStep;
  final bool drawBackground;
  final bool interpretCommands;
  final bool renderPythonActivities;
  final bool renderDashboardActivities;
  final PythonActivityCodeChanged? onPythonActivityChanged;
  final Map<String, String> pythonCodeOverrides;
  final DashboardExecutionRequested? onDashboardExecutionRequested;
  final bool dashboardCoreAvailable;
  final bool dashboardRuntimeAvailable;

  const SlideRenderer({
    super.key,
    required this.slide,
    required this.presentation,
    this.visibleIds,
    this.animStep = 0,
    this.drawBackground = true,
    this.interpretCommands = true,
    this.renderPythonActivities = true,
    this.renderDashboardActivities = true,
    this.onPythonActivityChanged,
    this.pythonCodeOverrides = const {},
    this.onDashboardExecutionRequested,
    this.dashboardCoreAvailable = false,
    this.dashboardRuntimeAvailable = false,
  });

  @override
  Widget build(BuildContext context) {
    final w = presentation.canvasWidth;
    final h = presentation.canvasHeight;
    final renderables = _buildRenderables(presentation);

    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          if (drawBackground) _buildBackground(w, h),
          ...renderables.map(
            (entry) => switch (entry) {
              _ElementRenderable() => _buildElement(
                  entry.element,
                  presentation,
                ),
              _OverlayRenderable() => _buildCommandOverlay(
                  entry.spec,
                  presentation,
                ),
            },
          ),
        ],
      ),
    );
  }

  List<_RenderableEntry> _buildRenderables(PresentationData pres) {
    final sorted = slide.elements.where((element) => !element.hidden).toList()
      ..sort((a, b) => a.zOrder.compareTo(b.zOrder));
    final overlays = interpretCommands
        ? _buildCommandOverlays(sorted)
        : <_CommandOverlaySpec>[];
    if (interpretCommands &&
        (renderPythonActivities || renderDashboardActivities)) {
      overlays.addAll(_buildActivityOverlays(
        pres,
        renderPython: renderPythonActivities,
        renderDashboard: renderDashboardActivities,
      ));
    }
    final hiddenElementKeys =
        overlays.expand((overlay) => overlay.hiddenElementKeys).toSet();
    final renderables = <_RenderableEntry>[];

    for (final element in sorted) {
      if (element.hidden) continue;
      if (_shouldHideForCommandOverlay(element, hiddenElementKeys)) continue;
      renderables.add(_ElementRenderable(element.zOrder.toDouble(), element));
    }

    renderables.addAll(
      overlays.map(
        (overlay) => _OverlayRenderable(overlay.zOrder + 0.5, overlay),
      ),
    );
    renderables.sort((a, b) => a.zOrder.compareTo(b.zOrder));
    return renderables;
  }

  List<_CommandOverlaySpec> _buildActivityOverlays(
    PresentationData pres, {
    required bool renderPython,
    required bool renderDashboard,
  }) {
    final slideId = slide.persistentId;
    final rawStore = pres.lazecMetadata?['metadataStore'];
    if (slideId == null || rawStore is! Map) return const [];
    final rawActivities = rawStore['activities'];
    if (rawActivities is! List) return const [];
    final activities = <_SlideActivityOverlayData>[];
    for (final raw in rawActivities.whereType<Map>()) {
      final id = raw['id'];
      final activitySlideId = raw['slideId'];
      final data = raw['data'];
      if (id is! String || activitySlideId != slideId || data is! Map) {
        continue;
      }
      try {
        final generic = InteractiveActivity(
          id: id,
          slideId: slideId,
          type: raw['type'] as String,
          schemaVersion: raw['schemaVersion'] as int,
          data: Map<String, Object?>.from(data),
        );
        if (generic.type == 'python' && renderPython) {
          activities.add(_SlideActivityOverlayData.python(
            generic,
            PythonActivity.fromActivity(generic),
          ));
        } else if (generic.type == 'dashboard' && renderDashboard) {
          activities.add(_SlideActivityOverlayData.dashboard(
            generic,
            DashboardActivity.fromActivity(generic),
            pres.lazecResources[generic.data['sha256']],
          ));
        }
      } catch (_) {
        // Invalid and future schemas remain stored but are not run/rendered.
      }
    }
    if (activities.isEmpty) return const [];

    final width = pres.slideWidthEmu;
    final height = pres.slideHeightEmu;
    final rowHeight = height / activities.length;
    return [
      for (var index = 0; index < activities.length; index++)
        _activityOverlay(
          activities[index],
          width: width,
          top: rowHeight * index,
          height: rowHeight,
          zOrder: 100000.0 + index,
          onChanged: onPythonActivityChanged,
          codeOverride: pythonCodeOverrides[activities[index].id],
          onDashboardRun: onDashboardExecutionRequested,
          dashboardCoreAvailable: dashboardCoreAvailable,
          dashboardRuntimeAvailable: dashboardRuntimeAvailable,
        ),
    ];
  }

  _CommandOverlaySpec _activityOverlay(
    _SlideActivityOverlayData item, {
    required double width,
    required double top,
    required double height,
    required double zOrder,
    required PythonActivityCodeChanged? onChanged,
    required String? codeOverride,
    required DashboardExecutionRequested? onDashboardRun,
    required bool dashboardCoreAvailable,
    required bool dashboardRuntimeAvailable,
  }) {
    final root = _OverlayBounds(
      xEmu: 0,
      yEmu: top,
      cxEmu: width,
      cyEmu: height,
    );
    if (item.dashboard != null) {
      return _CommandOverlaySpec(
        command: _AltCommand.dashboardActivity,
        shapeId: 0,
        zOrder: zOrder,
        bounds: root,
        semanticsLabel: 'Dashboard Interactive',
        hiddenElementKeys: const {},
        activityId: item.id,
        activitySlideId: item.slideId,
        dashboardActivity: item.dashboard,
        dashboardPackageBytes: item.packageBytes,
        onDashboardExecutionRequested: onDashboardRun,
        dashboardCoreAvailable: dashboardCoreAvailable,
        dashboardRuntimeAvailable: dashboardRuntimeAvailable,
      );
    }
    final code = _OverlayBounds(
      xEmu: 0,
      yEmu: top,
      cxEmu: width / 2,
      cyEmu: height,
    );
    final output = _OverlayBounds(
      xEmu: width / 2,
      yEmu: top,
      cxEmu: width / 2,
      cyEmu: height,
    );
    return _CommandOverlaySpec(
      command: _AltCommand.pyodideWorkspace,
      shapeId: 0,
      zOrder: zOrder,
      bounds: root,
      semanticsLabel: 'Python Interactive',
      hiddenElementKeys: const {},
      activityId: item.id,
      activitySlideId: item.slideId,
      onPythonActivityChanged: onChanged,
      readOnly: onChanged == null,
      pyodideLayout: _PyodideLayoutSpec(
        groupBounds: root,
        codeBounds: code,
        runBounds: null,
        answerBounds: output,
        initialCode: codeOverride ?? item.activity!.code,
        initialOutput: '',
        runLabel: 'Executar',
        activity: item.activity,
      ),
    );
  }

  List<_CommandOverlaySpec> _buildCommandOverlays(List<SlideElement> sorted) {
    final byShapeId = <int, List<SlideElement>>{};
    for (final element in sorted) {
      if (element.shapeId == 0) continue;
      byShapeId.putIfAbsent(element.shapeId, () => []).add(element);
    }

    final globalPyodideRunCandidates = sorted
        .where((e) => _elementHasCommand(e, _AltCommand.pyodideRun))
        .toList();
    final globalPyodideAnswerCandidates = sorted
        .where((e) => _elementHasCommand(e, _AltCommand.pyodideAnswer))
        .toList();
    final consumedGlobalPyodideElementKeys = <String>{};

    final overlays = <_CommandOverlaySpec>[];
    for (final entry in byShapeId.entries) {
      final groupElements = entry.value;
      final commands =
          groupElements.expand(_extractCommandsFromElement).toSet();

      final pyodideOverlay = _buildPyodideOverlayForGroup(
        entry.key,
        groupElements,
        commands,
        globalPyodideRunCandidates: globalPyodideRunCandidates,
        globalPyodideAnswerCandidates: globalPyodideAnswerCandidates,
        consumedGlobalPyodideElementKeys: consumedGlobalPyodideElementKeys,
      );
      if (pyodideOverlay != null) {
        overlays.add(pyodideOverlay);
        continue;
      }

      final arduinoOverlay = _buildArduinoOverlayForGroup(
        entry.key,
        groupElements,
        commands,
      );
      if (arduinoOverlay != null) overlays.add(arduinoOverlay);
    }
    return overlays;
  }

  _CommandOverlaySpec? _buildArduinoOverlayForGroup(
    int shapeId,
    List<SlideElement> groupElements,
    Set<_AltCommand> commands,
  ) {
    if (!commands.contains(_AltCommand.arduino)) return null;

    final textShapes = groupElements
        .whereType<ShapeElement>()
        .where((shape) => shape.paragraphs.isNotEmpty)
        .toList()
      ..sort((a, b) => a.zOrder.compareTo(b.zOrder));
    if (textShapes.isEmpty) return null;

    final sourceTexts = textShapes
        .map(_extractOriginalTextPreservingLines)
        .where((text) => text.isNotEmpty)
        .toList();
    if (sourceTexts.isEmpty) return null;

    return _CommandOverlaySpec(
      command: _AltCommand.arduino,
      shapeId: shapeId,
      zOrder: groupElements.last.zOrder.toDouble(),
      bounds: _computeOverlayBounds(groupElements),
      content: _concatenateCommandTexts(sourceTexts),
      semanticsLabel: groupElements
          .map(_elementLabelText)
          .whereType<String>()
          .where((text) => text.isNotEmpty)
          .join(' '),
      hiddenElementKeys: groupElements.map(_shapeKeyFor).toSet(),
    );
  }

  _CommandOverlaySpec? _buildPyodideOverlayForGroup(
    int shapeId,
    List<SlideElement> groupElements,
    Set<_AltCommand> commands, {
    required List<SlideElement> globalPyodideRunCandidates,
    required List<SlideElement> globalPyodideAnswerCandidates,
    required Set<String> consumedGlobalPyodideElementKeys,
  }) {
    final hasAnyPyodide = commands.contains(_AltCommand.pyodideCode) ||
        commands.contains(_AltCommand.pyodideRun) ||
        commands.contains(_AltCommand.pyodideAnswer);
    if (!hasAnyPyodide) return null;

    final codeElements = groupElements
        .where((e) => _elementHasCommand(e, _AltCommand.pyodideCode))
        .toList();
    final runElements = groupElements
        .where((e) => _elementHasCommand(e, _AltCommand.pyodideRun))
        .toList();
    final answerElements = groupElements
        .where((e) => _elementHasCommand(e, _AltCommand.pyodideAnswer))
        .toList();
    if (codeElements.isEmpty) return null;

    SlideElement? pickGlobalElement(List<SlideElement> candidates) {
      for (final candidate in candidates) {
        final key = _shapeKeyFor(candidate);
        if (consumedGlobalPyodideElementKeys.contains(key)) continue;
        final alreadyInGroup = groupElements.any((g) => _shapeKeyFor(g) == key);
        if (alreadyInGroup) continue;
        return candidate;
      }
      return null;
    }

    if (runElements.isEmpty) {
      final globalRun = pickGlobalElement(globalPyodideRunCandidates);
      if (globalRun != null) runElements.add(globalRun);
    }
    if (answerElements.isEmpty) {
      final globalAnswer = pickGlobalElement(globalPyodideAnswerCandidates);
      if (globalAnswer != null) answerElements.add(globalAnswer);
    }

    final workspaceElementsByKey = <String, SlideElement>{
      for (final e in [...codeElements, ...runElements, ...answerElements])
        _shapeKeyFor(e): e,
    };
    final workspaceElements = workspaceElementsByKey.values.toList();

    for (final e in [...runElements, ...answerElements]) {
      final key = _shapeKeyFor(e);
      final alreadyInGroup = groupElements.any((g) => _shapeKeyFor(g) == key);
      if (!alreadyInGroup) {
        consumedGlobalPyodideElementKeys.add(key);
      }
    }

    final codeTextShapes = codeElements
        .whereType<ShapeElement>()
        .where((shape) => shape.paragraphs.isNotEmpty)
        .toList()
      ..sort((a, b) => a.zOrder.compareTo(b.zOrder));
    final answerTextShapes = answerElements
        .whereType<ShapeElement>()
        .where((shape) => shape.paragraphs.isNotEmpty)
        .toList()
      ..sort((a, b) => a.zOrder.compareTo(b.zOrder));
    final runTextShapes = runElements
        .whereType<ShapeElement>()
        .where((shape) => shape.paragraphs.isNotEmpty)
        .toList()
      ..sort((a, b) => a.zOrder.compareTo(b.zOrder));

    final initialCode = _concatenateCommandTexts(
      codeTextShapes
          .map(_extractOriginalTextPreservingLines)
          .where((text) => text.isNotEmpty)
          .toList(),
    );
    if (initialCode.isEmpty) return null;

    final initialOutput = answerTextShapes.isEmpty
        ? ''
        : _concatenateCommandTexts(
            answerTextShapes
                .map(_extractOriginalTextPreservingLines)
                .where((text) => text.isNotEmpty)
                .toList(),
          );
    final runLabel = runTextShapes.isEmpty
        ? 'Executar'
        : _concatenateCommandTexts(
            runTextShapes
                .map(_extractOriginalTextPreservingLines)
                .where((text) => text.isNotEmpty)
                .toList(),
          );

    final groupBounds = _computeOverlayBounds(workspaceElements);
    final codeBounds = _computeOverlayBounds(codeElements);
    final answerBounds =
        answerElements.isEmpty ? null : _computeOverlayBounds(answerElements);
    final runBounds = runElements.isEmpty
        ? _defaultRunBoundsForPyodide(
            groupBounds: groupBounds,
            codeBounds: codeBounds,
            answerBounds: answerBounds,
          )
        : _computeOverlayBounds(runElements);

    return _CommandOverlaySpec(
      command: _AltCommand.pyodideWorkspace,
      shapeId: shapeId,
      zOrder:
          workspaceElements.map((e) => e.zOrder).reduce(math.max).toDouble(),
      bounds: groupBounds,
      semanticsLabel: workspaceElements
          .map(_elementLabelText)
          .whereType<String>()
          .where((text) => text.isNotEmpty)
          .join(' '),
      hiddenElementKeys: {
        ...groupElements.map(_shapeKeyFor),
        ...workspaceElements.map(_shapeKeyFor),
      },
      pyodideLayout: _PyodideLayoutSpec(
        groupBounds: groupBounds,
        codeBounds: codeBounds,
        runBounds: runBounds,
        answerBounds: answerBounds,
        initialCode: initialCode,
        initialOutput: initialOutput,
        runLabel: runLabel.trim().isEmpty ? 'Executar' : runLabel.trim(),
      ),
    );
  }

  _OverlayBounds _defaultRunBoundsForPyodide({
    required _OverlayBounds groupBounds,
    required _OverlayBounds codeBounds,
    required _OverlayBounds? answerBounds,
  }) {
    const double gap = 25000.0;
    final buttonHeight =
        (codeBounds.cyEmu * 0.10).clamp(90000.0, 220000.0).toDouble();

    final groupBottom = groupBounds.yEmu + groupBounds.cyEmu;
    final belowTop = codeBounds.yEmu + codeBounds.cyEmu + gap;

    // Prefere abaixo do código; se não cabe no grupo, flutua na borda
    // inferior interna do code box (overlay).
    final yEmu = (belowTop + buttonHeight <= groupBottom + gap)
        ? belowTop
        : codeBounds.yEmu + codeBounds.cyEmu - buttonHeight - gap;

    return _OverlayBounds(
      xEmu: codeBounds.xEmu,
      yEmu: yEmu,
      cxEmu: codeBounds.cxEmu,
      cyEmu: buttonHeight,
    );
  }

  bool _elementHasCommand(SlideElement element, _AltCommand command) {
    return _extractCommandsFromElement(element).contains(command);
  }

  bool _shouldHideForCommandOverlay(
    SlideElement element,
    Set<String> hiddenElementKeys,
  ) {
    return hiddenElementKeys.contains(_shapeKeyFor(element));
  }

  Set<_AltCommand> _extractCommandsFromElement(SlideElement element) {
    final sourceText = [
      element.commandText,
      switch (element) {
        ShapeElement() => element.altText,
        ImageElement() => element.altText,
        TableElement() => null,
        ChartElement() => null,
      },
    ].whereType<String>().join(' ');
    return _extractCommands(sourceText);
  }

  Set<_AltCommand> _extractCommands(String? altText) {
    if (altText == null || altText.isEmpty) return const {};
    final commands = <_AltCommand>{};
    for (final match in RegExp(r'\{([^{}]+)\}').allMatches(altText)) {
      switch (match.group(1)?.trim().toLowerCase()) {
        case 'arduino':
          commands.add(_AltCommand.arduino);
        case 'pyodide_code':
          commands.add(_AltCommand.pyodideCode);
        case 'pyodide_run':
          commands.add(_AltCommand.pyodideRun);
        case 'pyodide_awnser':
          commands.add(_AltCommand.pyodideAnswer);
        case 'pyodide_answer':
          commands.add(_AltCommand.pyodideAnswer);
      }
    }
    return commands;
  }

  _OverlayBounds _computeOverlayBounds(List<SlideElement> elements) {
    var left = double.infinity;
    var top = double.infinity;
    var right = double.negativeInfinity;
    var bottom = double.negativeInfinity;

    for (final element in elements) {
      left = math.min(left, element.xEmu);
      top = math.min(top, element.yEmu);
      right = math.max(right, element.xEmu + element.cxEmu);
      bottom = math.max(bottom, element.yEmu + element.cyEmu);
    }

    return _OverlayBounds(
      xEmu: left.isFinite ? left : 0,
      yEmu: top.isFinite ? top : 0,
      cxEmu: left.isFinite && right.isFinite ? right - left : 0,
      cyEmu: top.isFinite && bottom.isFinite ? bottom - top : 0,
    );
  }

  String _extractOriginalTextPreservingLines(ShapeElement shape) {
    final buffer = StringBuffer();
    for (var i = 0; i < shape.paragraphs.length; i++) {
      if (i > 0) buffer.write('\n');
      for (final run in shape.paragraphs[i].runs) {
        buffer.write(run.text);
      }
    }
    return buffer.toString();
  }

  String _concatenateCommandTexts(List<String> parts) {
    final buffer = StringBuffer();
    for (var i = 0; i < parts.length; i++) {
      if (i > 0 &&
          buffer.isNotEmpty &&
          !buffer.toString().endsWith('\n') &&
          !parts[i].startsWith('\n')) {
        buffer.write('\n');
      }
      buffer.write(parts[i]);
    }
    return buffer.toString();
  }

  String _shapeKeyFor(SlideElement element) =>
      '${element.shapeId}:${element.zOrder}:${element.xEmu}:${element.yEmu}:${element.cxEmu}:${element.cyEmu}';

  String? _elementLabelText(SlideElement element) {
    return switch (element) {
      ShapeElement() => element.altText ?? element.commandText,
      ImageElement() => element.altText ?? element.commandText,
      TableElement() => element.commandText,
      ChartElement() => element.commandText,
    };
  }

  // ── Fundo ────────────────────────────────────────────────────────────────

  Widget _buildBackground(double w, double h) => Positioned.fill(
        child: PptxBackgroundView(
          background: slide.background,
          pres: presentation,
        ),
      );

  // ── Despacho de elementos ────────────────────────────────────────────────

  Widget _buildElement(SlideElement el, PresentationData pres) {
    final left = pres.emuToPx(el.xEmu);
    final top = pres.emuToPx(el.yEmu);
    final width = pres.emuToPx(el.cxEmu);
    final height = pres.emuToPx(el.cyEmu);

    // Linhas retas têm largura ou altura zero; só ignora o que não tem
    // nenhuma das duas dimensões.
    if (width <= 0 && height <= 0) return const SizedBox.shrink();
    if (el is! ShapeElement && (width <= 0 || height <= 0)) {
      return const SizedBox.shrink();
    }

    Widget child;
    switch (el) {
      case ShapeElement():
        child = _buildShape(el, width, height, pres);
      case ImageElement():
        child = PptxImageView(el: el, pres: pres, width: width, height: height);
        if (el.flipH || el.flipV) {
          child = Transform(
            alignment: Alignment.center,
            transform: Matrix4.diagonal3Values(
              el.flipH ? -1 : 1,
              el.flipV ? -1 : 1,
              1,
            ),
            child: child,
          );
        }
        final label = el.altText;
        if (label != null && label.trim().isNotEmpty) {
          child = Semantics(label: label.trim(), image: true, child: child);
        }
      case TableElement():
        child = buildTableView(el, pres, width, height);
      case ChartElement():
        child = buildChartView(el, pres, width, height);
    }

    if (el.rotationDeg != null && el.rotationDeg != 0) {
      child = Transform.rotate(
        angle: el.rotationDeg! * math.pi / 180.0,
        child: child,
      );
    }

    return Positioned(
      left: left,
      top: top,
      width: math.max(width, 0),
      height: math.max(height, 0),
      child: AnimatedOpacity(
        opacity: _isVisible(el) ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeIn,
        child: child,
      ),
    );
  }

  bool _isVisible(SlideElement el) {
    final ids = visibleIds;
    if (ids == null) return true;
    if (el.shapeId == 0) {
      return true; // elementos de master/layout sempre visíveis
    }
    return ids.contains(el.shapeId);
  }

  // ── Shape ────────────────────────────────────────────────────────────────

  Widget _buildShape(
    ShapeElement el,
    double width,
    double height,
    PresentationData pres,
  ) {
    // Detecta modo de borda pelo alt text
    final at = (el.altText ?? '').toLowerCase();
    final SelectiveBorder border;
    if (at.contains('border: inferiores') || at.contains('border: inferior')) {
      border = SelectiveBorder.bottom;
    } else if (at.contains('border: superiores') ||
        at.contains('border: superior')) {
      border = SelectiveBorder.top;
    } else if (at.contains('border: left') || at.contains('border: esquerda')) {
      border = SelectiveBorder.left;
    } else if (at.contains('border: right') || at.contains('border: direita')) {
      border = SelectiveBorder.right;
    } else {
      border = SelectiveBorder.all;
    }

    final Widget shapeBody = PptxShapeView(
      el: el,
      pres: pres,
      width: width,
      height: height,
      border: border,
    );
    final label = el.altText;
    if (label != null && label.trim().isNotEmpty) {
      return Semantics(label: label.trim(), child: shapeBody);
    }
    return shapeBody;
  }

  Widget _buildCommandOverlay(_CommandOverlaySpec spec, PresentationData pres) {
    final left = pres.emuToPx(spec.bounds.xEmu);
    final top = pres.emuToPx(spec.bounds.yEmu);
    final width = pres.emuToPx(spec.bounds.cxEmu);
    final height = pres.emuToPx(spec.bounds.cyEmu);

    if (width <= 0 || height <= 0) return const SizedBox.shrink();

    final content = _buildCommandContent(spec);
    final child = spec.command == _AltCommand.pyodideWorkspace
        ? content
        : spec.semanticsLabel.isEmpty
            ? content
            : Semantics(
                label: spec.semanticsLabel, readOnly: true, child: content);

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: AnimatedOpacity(
        opacity: spec.activityId != null ||
                visibleIds == null ||
                visibleIds!.contains(spec.shapeId)
            ? 1.0
            : 0.0,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeIn,
        child: child,
      ),
    );
  }

  Widget _buildCommandContent(_CommandOverlaySpec spec) {
    if (spec.command == _AltCommand.dashboardActivity) {
      return _DashboardPreviewOverlay(
        activityId: spec.activityId!,
        slideId: spec.activitySlideId!,
        activity: spec.dashboardActivity!,
        packageBytes: spec.dashboardPackageBytes,
        onRun: spec.onDashboardExecutionRequested,
        dashboardCoreAvailable: spec.dashboardCoreAvailable,
        dashboardRuntimeAvailable: spec.dashboardRuntimeAvailable,
      );
    }
    if (spec.command == _AltCommand.pyodideWorkspace) {
      final layout = spec.pyodideLayout;
      if (layout == null) return const SizedBox.shrink();
      return _PyodideCommandOverlay(
        layout: layout,
        activityId: spec.activityId,
        slideId: spec.activitySlideId,
        onCodeChanged: spec.onPythonActivityChanged,
        readOnly: spec.readOnly,
      );
    }

    final spans = spec.command == _AltCommand.arduino
        ? _highlightArduinoCode(spec.content)
        : <InlineSpan>[TextSpan(text: spec.content)];

    final icon = spec.command == _AltCommand.arduino
        ? Icons.developer_board
        : Icons.code_rounded;
    final label = spec.command == _AltCommand.arduino ? 'ARDUINO' : 'CÓDIGO';
    final color = spec.command == _AltCommand.arduino
        ? const Color(0xFFFF9500)
        : const Color(0xFF00C7FF);

    return _CodeDisplayWidget(
      spans: spans,
      rawText: spec.content,
      label: label,
      icon: icon,
      color: color,
    );
  }

  List<InlineSpan> _highlightArduinoCode(String source) {
    if (source.isEmpty) return const [TextSpan(text: '')];

    final spans = <InlineSpan>[];
    final tokenPattern = RegExp(
      r'''(//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\b\d+(?:\.\d+)?\b|\b[A-Za-z_][A-Za-z0-9_]*\b|#[A-Za-z_][A-Za-z0-9_]*|\r\n|\r|\n|.)''',
      multiLine: true,
    );

    for (final match in tokenPattern.allMatches(source)) {
      final token = match.group(0)!;
      spans.add(TextSpan(text: token, style: _arduinoTokenStyle(token)));
    }
    return spans;
  }

  TextStyle _arduinoTokenStyle(String token) {
    const base = TextStyle(color: Color(0xFFD4D4D4));

    if (token.startsWith('//') || token.startsWith('/*')) {
      return base.copyWith(
        color: const Color(0xFF6A9955),
        fontStyle: FontStyle.italic,
      );
    }
    if (token.startsWith('"') || token.startsWith('\'')) {
      return base.copyWith(color: const Color(0xFFCE9178));
    }
    if (token.startsWith('#')) {
      return base.copyWith(
        color: const Color(0xFFC586C0),
        fontWeight: FontWeight.w600,
      );
    }
    if (RegExp(r'^\d').hasMatch(token)) {
      return base.copyWith(color: const Color(0xFFB5CEA8));
    }
    if (_arduinoKeywords.contains(token)) {
      return base.copyWith(
        color: const Color(0xFF569CD6),
        fontWeight: FontWeight.w600,
      );
    }
    if (_arduinoTypes.contains(token)) {
      return base.copyWith(
        color: const Color(0xFF4EC9B0),
        fontWeight: FontWeight.w600,
      );
    }
    if (_arduinoConstants.contains(token)) {
      return base.copyWith(
        color: const Color(0xFFDCDCAA),
        fontWeight: FontWeight.w600,
      );
    }
    if (_looksLikeFunctionName(token)) {
      return base.copyWith(color: const Color(0xFFDCDCAA));
    }

    return base;
  }

  bool _looksLikeFunctionName(String token) {
    return RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(token) &&
        !_arduinoKeywords.contains(token) &&
        !_arduinoTypes.contains(token) &&
        !_arduinoConstants.contains(token) &&
        token[0] == token[0].toLowerCase();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Controle de bordas seletivas via alt text
// ─────────────────────────────────────────────────────────────────────────────

enum _AltCommand {
  arduino,
  pyodideWorkspace,
  pyodideCode,
  pyodideRun,
  pyodideAnswer,
  dashboardActivity,
}

class _SlideActivityOverlayData {
  final String id;
  final String slideId;
  final PythonActivity? activity;
  final DashboardActivity? dashboard;
  final Uint8List? packageBytes;

  const _SlideActivityOverlayData._({
    required this.id,
    required this.slideId,
    this.activity,
    this.dashboard,
    this.packageBytes,
  });

  factory _SlideActivityOverlayData.python(
          InteractiveActivity generic, PythonActivity activity) =>
      _SlideActivityOverlayData._(
          id: generic.id, slideId: generic.slideId, activity: activity);

  factory _SlideActivityOverlayData.dashboard(
    InteractiveActivity generic,
    DashboardActivity dashboard,
    Uint8List? packageBytes,
  ) =>
      _SlideActivityOverlayData._(
        id: generic.id,
        slideId: generic.slideId,
        dashboard: dashboard,
        packageBytes: packageBytes,
      );
}

sealed class _RenderableEntry {
  final double zOrder;

  const _RenderableEntry(this.zOrder);
}

class _ElementRenderable extends _RenderableEntry {
  final SlideElement element;

  const _ElementRenderable(super.zOrder, this.element);
}

class _OverlayRenderable extends _RenderableEntry {
  final _CommandOverlaySpec spec;

  const _OverlayRenderable(super.zOrder, this.spec);
}

class _CommandOverlaySpec {
  final _AltCommand command;
  final int shapeId;
  final double zOrder;
  final _OverlayBounds bounds;
  final String content;
  final String semanticsLabel;
  final Set<String> hiddenElementKeys;
  final _PyodideLayoutSpec? pyodideLayout;
  final String? activityId;
  final String? activitySlideId;
  final PythonActivityCodeChanged? onPythonActivityChanged;
  final bool readOnly;
  final DashboardActivity? dashboardActivity;
  final Uint8List? dashboardPackageBytes;
  final DashboardExecutionRequested? onDashboardExecutionRequested;
  final bool dashboardCoreAvailable;
  final bool dashboardRuntimeAvailable;

  const _CommandOverlaySpec({
    required this.command,
    required this.shapeId,
    required this.zOrder,
    required this.bounds,
    this.content = '',
    required this.semanticsLabel,
    required this.hiddenElementKeys,
    this.pyodideLayout,
    this.activityId,
    this.activitySlideId,
    this.onPythonActivityChanged,
    this.readOnly = false,
    this.dashboardActivity,
    this.dashboardPackageBytes,
    this.onDashboardExecutionRequested,
    this.dashboardCoreAvailable = false,
    this.dashboardRuntimeAvailable = false,
  });
}

class _PyodideLayoutSpec {
  final _OverlayBounds groupBounds;
  final _OverlayBounds codeBounds;
  final _OverlayBounds? runBounds;
  final _OverlayBounds? answerBounds;
  final String initialCode;
  final String initialOutput;
  final String runLabel;

  /// Declared runtime preference, dependencies and timeout. Null for legacy
  /// AltText workspaces, which use the defaults (auto, none, 30 s).
  final PythonActivity? activity;

  const _PyodideLayoutSpec({
    required this.groupBounds,
    required this.codeBounds,
    required this.runBounds,
    required this.answerBounds,
    required this.initialCode,
    required this.initialOutput,
    required this.runLabel,
    this.activity,
  });
}

class _OverlayBounds {
  final double xEmu;
  final double yEmu;
  final double cxEmu;
  final double cyEmu;

  const _OverlayBounds({
    required this.xEmu,
    required this.yEmu,
    required this.cxEmu,
    required this.cyEmu,
  });
}

class _DashboardPreviewOverlay extends StatelessWidget {
  final String activityId;
  final String slideId;
  final DashboardActivity activity;
  final Uint8List? packageBytes;
  final DashboardExecutionRequested? onRun;
  final bool dashboardCoreAvailable;
  final bool dashboardRuntimeAvailable;

  const _DashboardPreviewOverlay({
    required this.activityId,
    required this.slideId,
    required this.activity,
    required this.packageBytes,
    required this.onRun,
    required this.dashboardCoreAvailable,
    required this.dashboardRuntimeAvailable,
  });

  @override
  Widget build(BuildContext context) {
    DashboardPackage? package;
    String? error;
    try {
      final bytes = packageBytes;
      if (bytes == null ||
          sha256.convert(bytes).toString() != activity.sha256) {
        throw const FormatException(
            'Recurso do dashboard ausente ou inválido.');
      }
      package = DashboardPackage.decode(bytes);
      if (package.packageId != activity.packageId) {
        throw const FormatException('Identidade do pacote não confere.');
      }
    } catch (exception) {
      error = exception.toString();
    }
    final canRun = package != null &&
        onRun != null &&
        dashboardRuntimeAvailable &&
        (package.mode == 'offline-interactive' ||
            package.mode == 'lasecsimul-core' && dashboardCoreAvailable);
    return Container(
      margin: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFF101820),
        border: Border.all(color: const Color(0xFF334553)),
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Expanded(
            child: package == null
                ? Center(
                    child: Text(error ?? 'Dashboard inválido.',
                        style: const TextStyle(color: Colors.white70)))
                : Image.memory(
                    package.preview!,
                    fit: BoxFit.contain,
                    width: double.infinity,
                    errorBuilder: (_, __, ___) => const Center(
                      child: Text('Prévia indisponível.',
                          style: TextStyle(color: Colors.white70)),
                    ),
                  ),
          ),
          ListTile(
            dense: true,
            title: Text(package?.name ?? 'Dashboard',
                style: const TextStyle(color: Colors.white)),
            subtitle: Text(
              canRun
                  ? 'Pronto para executar no LasecSimul Core'
                  : package?.mode == 'preview-only'
                      ? 'Somente visualização'
                      : package != null &&
                              LasecSimulSimulationGate.blocksMode(package.mode)
                          ? LasecSimulSimulationGate.message
                          : package?.mode == 'lasecsimul-core' &&
                                  !dashboardCoreAvailable
                              ? 'Runtime LasecSimul não encontrado'
                              : onRun == null
                                  ? 'Abra este slide no player para executar'
                                  : !dashboardRuntimeAvailable
                                      ? 'WebView2 não disponível; a prévia continua funcionando'
                                      : 'Provedor local do LasecSimul indisponível',
              style: const TextStyle(color: Colors.white60),
            ),
            trailing: FilledButton.icon(
              onPressed: canRun
                  ? () => onRun!(activityId, slideId, activity, package!)
                  : null,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Executar'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Publishes code typed in any Python editor that is still inside its
/// debounce window. Hosts call this before their window closes (the
/// PowerPoint viewer is closed when the slide changes), so the last edit is
/// not lost.
void flushPendingPythonEdits() {
  for (final editor in List.of(_PyodideCommandOverlayState._live)) {
    editor._flushPendingEdit();
  }
}

class _PyodideCommandOverlay extends StatefulWidget {
  final _PyodideLayoutSpec layout;
  final String? activityId;
  final String? slideId;
  final PythonActivityCodeChanged? onCodeChanged;
  final bool readOnly;

  const _PyodideCommandOverlay({
    required this.layout,
    this.activityId,
    this.slideId,
    this.onCodeChanged,
    this.readOnly = false,
  });

  @override
  State<_PyodideCommandOverlay> createState() => _PyodideCommandOverlayState();
}

class _PyodideCommandOverlayState extends State<_PyodideCommandOverlay> {
  static final Set<_PyodideCommandOverlayState> _live = {};
  static const double _defaultCodeFontSize = 20.0;
  static const double _minCodeFontSize = 12.0;
  static const double _maxCodeFontSize = 36.0;

  late final _PythonHighlightEditingController _codeController;
  late final ScrollController _outputScrollController;
  late final TransformationController _zoomCtrl;
  late final OverlayPortalController _editorFsCtrl;
  late final OverlayPortalController _outputFsCtrl;
  late final PythonRuntime _pythonRuntime;
  Timer? _persistDebounce;

  String _textOutput = '';
  List<String> _plotImages = [];

  /// True only while probing the interpreter after a Run click.
  bool _loadingRuntime = false;

  /// False once a probe found no usable runtime. Nothing is probed on open.
  bool _runtimeReady = true;
  bool _running = false;
  bool _hasError = false;
  double _codeFontSize = _defaultCodeFontSize;
  double _outputFontScale = 1.0;

  @override
  void initState() {
    super.initState();
    _codeController = _PythonHighlightEditingController(
      widget.layout.initialCode,
    );
    _outputScrollController = ScrollController();
    _zoomCtrl = TransformationController();
    _editorFsCtrl = OverlayPortalController();
    _outputFsCtrl = OverlayPortalController();
    _pythonRuntime = python_runtime.createPythonRuntime();
    _codeController.addListener(_onCodeChanged);
    _live.add(this);
    _textOutput = widget.layout.initialOutput;
    // Opening a deck never starts, probes or loads a Python runtime.
  }

  void _onCodeChanged() {
    final callback = widget.onCodeChanged;
    final activityId = widget.activityId;
    final slideId = widget.slideId;
    if (callback == null || activityId == null || slideId == null) return;
    _persistDebounce?.cancel();
    final code = _codeController.text;
    _persistDebounce = Timer(const Duration(milliseconds: 500), () {
      callback(activityId, slideId, code);
    });
  }

  void _flushPendingEdit() {
    final pending = _persistDebounce;
    if (pending == null || !pending.isActive) return;
    pending.cancel();
    final callback = widget.onCodeChanged;
    final activityId = widget.activityId;
    final slideId = widget.slideId;
    if (callback == null || activityId == null || slideId == null) return;
    callback(activityId, slideId, _codeController.text);
  }

  void _showMessage(String message, {bool error = true}) {
    setState(() {
      _running = false;
      _loadingRuntime = false;
      _plotImages = [];
      _textOutput = message;
      _hasError = error;
    });
  }

  Future<void> _runCode() async {
    if (_running || _loadingRuntime) return;
    final code = _codeController.text;
    final PythonActivity policy;
    try {
      final declared = widget.layout.activity;
      policy = PythonActivity(
        code: code,
        runtimePreference: declared?.runtimePreference ?? 'auto',
        dependencies: declared?.dependencies ?? const [],
        timeoutSeconds: declared?.timeoutSeconds ?? 30,
      );
    } on FormatException {
      _showMessage('O código excede o limite de 1 MiB.');
      return;
    }
    final refusal =
        PythonExecutionPolicy.refusalFor(policy, runtimeId: _pythonRuntime.id);
    if (refusal != null) {
      _showMessage(refusal);
      return;
    }

    setState(() => _loadingRuntime = true);
    final probe0 = await _pythonRuntime.probe(policy.dependencies);
    if (!mounted) return;
    setState(() {
      _loadingRuntime = false;
      _runtimeReady = probe0.available;
    });
    if (!probe0.available) {
      _showMessage(probe0.problem ?? 'Python indisponível.');
      return;
    }
    var probe = probe0;
    final missing = probe.missingDependencies;
    if (missing.isNotEmpty) {
      final installer = switch (_pythonRuntime) {
        final PythonDependencyInstaller installer => installer,
        _ => null,
      };
      if (installer == null) {
        _showMessage('Dependências ausentes no Python ${probe.version}: '
            '${missing.join(', ')}.\n\nO SlideFlow não instala pacotes. '
            'Instale-os manualmente, se confiar na origem, por exemplo:\n'
            'py -m pip install ${missing.join(' ')}');
        return;
      }
      final installed = await _installDependencies(
          installer, missing, policy.dependencies);
      if (!mounted || installed == null) return;
      probe = installed;
    }

    // Explicit confirmation for every execution.
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Executar código Python?'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_pythonRuntime.id == 'pyodide') ...[
                const Text(
                  'Esta apresentação contém código executável. Ele rodará no '
                  'Pyodide, isolado num WebView sem acesso aos arquivos do '
                  'tablet, mas pode acessar a rede. Execute somente se '
                  'confiar na origem do arquivo.',
                ),
                const SizedBox(height: 12),
                Text('Python ${probe.version}: ${probe.executable}'),
                Text('Tempo limite: ${policy.timeoutSeconds} s · na primeira '
                    'execução o Pyodide é baixado da internet'),
              ] else ...[
                const Text(
                  'Esta apresentação contém código executável. Ele rodará com '
                  'as suas permissões neste computador e pode ler ou alterar '
                  'arquivos e acessar a rede. Execute somente se confiar na '
                  'origem do arquivo.',
                ),
                const SizedBox(height: 12),
                Text('Python ${probe.version}: ${probe.executable}'),
                Text('Tempo limite: ${policy.timeoutSeconds} s · memória até '
                    '${const PythonRuntimeLimits().memoryBytes ~/ (1024 * 1024)} MiB · '
                    'sem subprocessos'),
              ],
              if (probe.dependencies.isNotEmpty)
                Text(
                    'Dependências: ${probe.dependencies.entries.map((e) => '${e.key} ${e.value}').join(', ')}'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Executar agora'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    setState(() {
      _running = true;
      _hasError = false;
      _plotImages = [];
      _textOutput = '';
    });
    PythonExecutionResult result;
    try {
      result =
          await _pythonRuntime.execute(PythonExecutionRequest.userRequested(
        code: code,
        timeoutSeconds: policy.timeoutSeconds,
        dependencies: policy.dependencies,
      ));
    } catch (error) {
      result = PythonExecutionResult.failure(
          PythonExecutionStatus.crashed, 'Erro ao executar Python: $error');
    }
    if (!mounted) return;
    _showResult(result);
  }

  /// Asks before downloading anything, then installs [missing] and probes
  /// [declared] again. Returns null when nothing should run.
  Future<PythonRuntimeProbe?> _installDependencies(
      PythonDependencyInstaller installer,
      List<String> missing,
      List<String> declared) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Instalar bibliotecas Python?'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Este slide precisa de: ${missing.join(', ')}.'),
              const SizedBox(height: 12),
              Text('Elas serão baixadas do ${installer.packageSource}. '
                  'Instale somente se confiar na origem da apresentação.'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Instalar bibliotecas'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return null;
    setState(() {
      _loadingRuntime = true;
      _plotImages = [];
      _hasError = false;
      _textOutput = 'Instalando ${missing.join(', ')}…';
    });
    PythonRuntimeProbe probe;
    try {
      probe = await installer.installDependencies(declared);
    } catch (error) {
      probe = PythonRuntimeProbe.unavailable('Falha ao instalar: $error');
    }
    if (!mounted) return null;
    setState(() => _loadingRuntime = false);
    if (!probe.available) {
      _showMessage(probe.problem ?? 'Não foi possível instalar.');
      return null;
    }
    final still = probe.missingDependencies;
    if (still.isNotEmpty) {
      _showMessage('Não foi possível instalar: ${still.join(', ')}.');
      return null;
    }
    return probe;
  }

  Future<void> _cancelRun() async {
    if (!_running) return;
    await _pythonRuntime.cancel();
  }

  void _showResult(PythonExecutionResult result) {
    final sections = <String>[
      if (result.stdout.isNotEmpty) result.stdout.trimRight(),
      if (result.stdoutTruncated) '[saída truncada no limite]',
      if (result.stderr.isNotEmpty)
        '--- stderr ---\n${result.stderr.trimRight()}',
      if (result.stderrTruncated) '[stderr truncado no limite]',
      if (result.error != null)
        switch (result.status) {
          PythonExecutionStatus.failed => '[Exceção Python]\n${result.error}',
          _ => result.error!,
        },
    ];
    setState(() {
      _running = false;
      _textOutput = sections.join('\n');
      _plotImages = result.pngOutputs.map(base64Encode).toList();
      _hasError = !result.succeeded;
    });
  }

  @override
  void dispose() {
    // Leaving the slide must not drop the last edit still being debounced.
    _flushPendingEdit();
    _live.remove(this);
    _codeController.removeListener(_onCodeChanged);
    _codeController.dispose();
    _outputScrollController.dispose();
    _zoomCtrl.dispose();
    unawaited(_pythonRuntime.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    final group = layout.groupBounds;

    return OverlayPortal(
      controller: _editorFsCtrl,
      overlayChildBuilder: (_) => _buildEditorFull(),
      child: OverlayPortal(
        controller: _outputFsCtrl,
        overlayChildBuilder: (_) => _buildOutputFull(),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, constraints.maxHeight);
            final s = (size.height / 420.0).clamp(0.4, 3.0);
            final codeRect = _relativeRect(layout.codeBounds, group, size);
            final answerRect = layout.answerBounds == null
                ? null
                : _relativeRect(layout.answerBounds!, group, size);

            return Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                Positioned.fromRect(
                  rect: codeRect,
                  child: _buildEditorPanel(s),
                ),
                if (answerRect != null)
                  Positioned.fromRect(
                    rect: answerRect,
                    child: _buildOutputPanel(s),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Rect _relativeRect(_OverlayBounds target, _OverlayBounds root, Size size) {
    final rootW = root.cxEmu <= 0 ? 1.0 : root.cxEmu;
    final rootH = root.cyEmu <= 0 ? 1.0 : root.cyEmu;
    final left = ((target.xEmu - root.xEmu) / rootW * size.width).clamp(
      0.0,
      size.width,
    );
    final top = ((target.yEmu - root.yEmu) / rootH * size.height).clamp(
      0.0,
      size.height,
    );
    final width = (target.cxEmu / rootW * size.width).clamp(0.0, size.width);
    final height = (target.cyEmu / rootH * size.height).clamp(0.0, size.height);
    return Rect.fromLTWH(left, top, width, height);
  }

  // ── Editor panel ──────────────────────────────────────────────────────────

  Widget _buildEditorPanel(double s) {
    const color = Color(0xFF00C7FF);
    return ClipRRect(
      borderRadius: BorderRadius.circular(12 * s),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: const Color(0xFF0E1621)),
          CustomPaint(painter: _DotGrid()),
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: color.withAlpha(77), width: 1.0),
              borderRadius: BorderRadius.circular(12 * s),
            ),
            child: Column(
              children: [
                _panelHeader(
                  icon: Icons.code_rounded,
                  label: 'CÓDIGO PYTHON',
                  color: color,
                  s: s,
                  actions: [
                    _headerTextBtn(
                      label: 'A-',
                      tooltip: 'Diminuir texto',
                      color: color,
                      s: s,
                      onTap: _decreaseCodeFont,
                    ),
                    SizedBox(width: 2 * s),
                    _headerTextBtn(
                      label: 'A+',
                      tooltip: 'Aumentar texto',
                      color: color,
                      s: s,
                      onTap: _increaseCodeFont,
                    ),
                    SizedBox(width: 4 * s),
                    _headerBtn(
                      icon: Icons.content_copy_rounded,
                      tooltip: 'Copiar',
                      color: color,
                      s: s,
                      onTap: _copyCode,
                    ),
                    SizedBox(width: 4 * s),
                    _headerBtn(
                      icon: Icons.open_in_full_rounded,
                      tooltip: 'Expandir',
                      color: color,
                      s: s,
                      onTap: _editorFsCtrl.show,
                    ),
                  ],
                ),
                Expanded(
                  child: Container(
                    color: const Color(0xFF1E1E1E),
                    child: TextField(
                      controller: _codeController,
                      readOnly: widget.readOnly,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      expands: true,
                      maxLines: null,
                      minLines: null,
                      cursorColor: const Color(0xFF00E5FF),
                      style: TextStyle(
                        fontSize: _codeFontSize,
                        fontFamily: 'Consolas',
                        fontFamilyFallback: const ['Courier New', 'monospace'],
                        height: 1.45,
                        color: const Color(0xFFD4D4D4),
                      ),
                      decoration: InputDecoration(
                        contentPadding: EdgeInsets.all(10 * s),
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(6 * s),
                  child: _buildRunButton(s),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Output panel ──────────────────────────────────────────────────────────

  Widget _buildOutputPanel(double s) {
    final Color borderColor;
    final Color headerColor;
    if (_loadingRuntime) {
      borderColor = Colors.white.withAlpha(20);
      headerColor = Colors.white.withAlpha(100);
    } else if (_hasError) {
      borderColor = const Color(0xFFFF3B30).withAlpha(100);
      headerColor = const Color(0xFFFF3B30);
    } else if (_plotImages.isNotEmpty ||
        (_textOutput.isNotEmpty &&
            _textOutput != widget.layout.initialOutput)) {
      borderColor = const Color(0xFF30D158).withAlpha(80);
      headerColor = const Color(0xFF30D158);
    } else {
      borderColor = Colors.white.withAlpha(20);
      headerColor = Colors.white.withAlpha(120);
    }

    final title = _loadingRuntime
        ? 'INICIALIZANDO...'
        : _runtimeReady
            ? 'SAÍDA'
            : 'SAÍDA (INDISPONÍVEL)';

    return ClipRRect(
      borderRadius: BorderRadius.circular(12 * s),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: const Color(0xFF060E18)),
          CustomPaint(painter: _DotGrid()),
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: borderColor, width: 0.8),
              borderRadius: BorderRadius.circular(12 * s),
            ),
            child: Column(
              children: [
                _panelHeader(
                  icon: Icons.terminal_rounded,
                  label: title,
                  color: headerColor,
                  s: s,
                  actions: [
                    ..._outputActions(headerColor, s),
                    _headerBtn(
                      icon: Icons.open_in_full_rounded,
                      tooltip: 'Expandir',
                      color: headerColor,
                      s: s,
                      onTap: _outputFsCtrl.show,
                    ),
                  ],
                ),
                Expanded(child: _buildOutputContent(s, headerColor)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOutputContent(double s, Color color) {
    if (_plotImages.isNotEmpty) {
      return InteractiveViewer(
        transformationController: _zoomCtrl,
        minScale: 0.1,
        maxScale: 8.0,
        child: SingleChildScrollView(
          padding: EdgeInsets.all(8 * s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_textOutput.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(bottom: 8 * s),
                  child: SelectableText(
                    _textOutput,
                    style: TextStyle(
                      fontSize: 10 * s * _outputFontScale,
                      fontFamily: 'Consolas',
                      fontFamilyFallback: const ['Courier New', 'monospace'],
                      height: 1.4,
                      color: const Color(0xFFD4D4D4),
                    ),
                  ),
                ),
              for (final plot in _plotImages)
                Padding(
                  padding: EdgeInsets.only(bottom: 4 * s),
                  child: Image.memory(
                    base64Decode(plot),
                    fit: BoxFit.contain,
                    errorBuilder: (_, a, e) => Text(
                      '[Erro ao carregar imagem]',
                      style: TextStyle(color: Colors.red, fontSize: 10 * s),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Scrollbar(
      controller: _outputScrollController,
      child: SingleChildScrollView(
        controller: _outputScrollController,
        padding: EdgeInsets.all(10 * s),
        child: SelectableText(
          _textOutput,
          style: TextStyle(
            fontSize: 10 * s * _outputFontScale,
            fontFamily: 'Consolas',
            fontFamilyFallback: const ['Courier New', 'monospace'],
            height: 1.45,
            color: const Color(0xFFD4D4D4),
          ),
        ),
      ),
    );
  }

  // ── Fullscreen overlays (OverlayPortal — cobertura total da tela) ────────

  Widget _buildEditorFull() {
    const color = Color(0xFF00C7FF);
    const s = 2.0;
    return Material(
      color: const Color(0xFF0E1621),
      child: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: _DotGrid()),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: color.withAlpha(60), width: 0.8),
              ),
              child: Column(
                children: [
                  _panelHeader(
                    icon: Icons.code_rounded,
                    label: 'CÓDIGO PYTHON',
                    color: color,
                    s: s,
                    actions: [
                      _headerTextBtn(
                        label: 'A-',
                        tooltip: 'Diminuir texto',
                        color: color,
                        s: s,
                        onTap: _decreaseCodeFont,
                      ),
                      SizedBox(width: 2 * s),
                      _headerTextBtn(
                        label: 'A+',
                        tooltip: 'Aumentar texto',
                        color: color,
                        s: s,
                        onTap: _increaseCodeFont,
                      ),
                      SizedBox(width: 4 * s),
                      _headerBtn(
                        icon: Icons.content_copy_rounded,
                        tooltip: 'Copiar',
                        color: color,
                        s: s,
                        onTap: _copyCode,
                      ),
                      SizedBox(width: 4 * s),
                      _headerBtn(
                        icon: Icons.close_fullscreen_rounded,
                        tooltip: 'Fechar',
                        color: color,
                        s: s,
                        onTap: _editorFsCtrl.hide,
                      ),
                    ],
                  ),
                  Expanded(
                    child: Container(
                      color: const Color(0xFF1E1E1E),
                      child: TextField(
                        controller: _codeController,
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.newline,
                        expands: true,
                        maxLines: null,
                        minLines: null,
                        cursorColor: const Color(0xFF00E5FF),
                        style: TextStyle(
                          fontSize: _codeFontSize,
                          fontFamily: 'Consolas',
                          fontFamilyFallback: const [
                            'Courier New',
                            'monospace',
                          ],
                          height: 1.5,
                          color: const Color(0xFFD4D4D4),
                        ),
                        decoration: const InputDecoration(
                          contentPadding: EdgeInsets.all(16),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                  ),
                  Container(
                    color: const Color(0xFF0E1621),
                    padding: const EdgeInsets.all(12),
                    child: _buildRunButton(s),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOutputFull() {
    final color = _hasError ? const Color(0xFFFF3B30) : const Color(0xFF30D158);
    const s = 2.0;
    final title = _runtimeReady ? 'SAÍDA' : 'SAÍDA (INDISPONÍVEL)';
    return Material(
      color: const Color(0xFF060E18),
      child: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: _DotGrid()),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: color.withAlpha(60), width: 0.8),
              ),
              child: Column(
                children: [
                  _panelHeader(
                    icon: Icons.terminal_rounded,
                    label: title,
                    color: color,
                    s: s,
                    actions: [
                      ..._outputActions(color, s),
                      _headerBtn(
                        icon: Icons.close_fullscreen_rounded,
                        tooltip: 'Fechar',
                        color: color,
                        s: s,
                        onTap: _outputFsCtrl.hide,
                      ),
                    ],
                  ),
                  Expanded(child: _buildOutputContent(s, color)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Output header: the same text tools as the code panel (A-, A+, copy)
  /// and, when the run produced figures, zoom in, out and reset.
  List<Widget> _outputActions(Color color, double s) => [
        _headerTextBtn(
          label: 'A-',
          tooltip: 'Diminuir texto da saída',
          color: color,
          s: s,
          onTap: () => _scaleOutputFont(-1),
        ),
        SizedBox(width: 2 * s),
        _headerTextBtn(
          label: 'A+',
          tooltip: 'Aumentar texto da saída',
          color: color,
          s: s,
          onTap: () => _scaleOutputFont(1),
        ),
        SizedBox(width: 4 * s),
        _headerBtn(
          icon: Icons.content_copy_rounded,
          tooltip: 'Copiar saída',
          color: color,
          s: s,
          onTap: _copyOutput,
        ),
        SizedBox(width: 4 * s),
        if (_plotImages.isNotEmpty) ...[
          _headerBtn(
            icon: Icons.zoom_in_rounded,
            tooltip: 'Zoom + no gráfico',
            color: color,
            s: s,
            onTap: _zoomIn,
          ),
          SizedBox(width: 2 * s),
          _headerBtn(
            icon: Icons.zoom_out_rounded,
            tooltip: 'Zoom - no gráfico',
            color: color,
            s: s,
            onTap: _zoomOut,
          ),
          SizedBox(width: 2 * s),
          _headerBtn(
            icon: Icons.zoom_out_map_rounded,
            tooltip: 'Resetar zoom',
            color: color,
            s: s,
            onTap: _zoomReset,
          ),
          SizedBox(width: 4 * s),
        ],
      ];

  // ── Shared helpers ────────────────────────────────────────────────────────

  Widget _panelHeader({
    required IconData icon,
    required String label,
    required Color color,
    required double s,
    List<Widget> actions = const [],
  }) {
    return Container(
      height: 30 * s,
      padding: EdgeInsets.symmetric(horizontal: 10 * s),
      decoration: BoxDecoration(
        color: color.withAlpha(18),
        border: Border(
          bottom: BorderSide(color: color.withAlpha(46), width: 0.8),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 11 * s),
          SizedBox(width: 6 * s),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 8.5 * s,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.4,
              ),
            ),
          ),
          ...actions,
        ],
      ),
    );
  }

  Widget _headerBtn({
    required IconData icon,
    required String tooltip,
    required Color color,
    required double s,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6 * s),
        onTap: onTap,
        child: SizedBox(
          width: 20 * s,
          height: 20 * s,
          child: Icon(icon, color: color.withAlpha(180), size: 11 * s),
        ),
      ),
    );
  }

  Widget _headerTextBtn({
    required String label,
    required String tooltip,
    required Color color,
    required double s,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6 * s),
        onTap: onTap,
        child: SizedBox(
          width: 24 * s,
          height: 20 * s,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: color.withAlpha(200),
                fontSize: 8.5 * s,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRunButton(double s) {
    final Color bg, fg;
    final String label;
    final Widget leading;

    if (_loadingRuntime) {
      bg = const Color(0xFF111C11);
      fg = const Color(0xFF4A6A4A);
      label = 'Verificando Python...';
      leading = Icon(Icons.hourglass_empty_rounded, color: fg, size: 13 * s);
    } else if (_running) {
      bg = const Color(0xFF1C1C11);
      fg = const Color(0xFFFFCC00);
      label = 'Cancelar';
      leading = SizedBox(
        width: 13 * s,
        height: 13 * s,
        child: CircularProgressIndicator(color: fg, strokeWidth: 1.5),
      );
    } else {
      bg = const Color(0xFF0A2116);
      fg = const Color(0xFF30D158);
      label = widget.layout.runLabel;
      leading = Icon(Icons.play_arrow_rounded, color: fg, size: 15 * s);
    }

    final VoidCallback? onTap = _running
        ? _cancelRun
        : _loadingRuntime
            ? null
            : _runCode;
    return SizedBox(
      height: 34 * s,
      width: double.infinity,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8 * s),
        child: Container(
          decoration: BoxDecoration(
            color: bg,
            border: Border.all(color: fg.withAlpha(80), width: 0.8),
            borderRadius: BorderRadius.circular(8 * s),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              leading,
              SizedBox(width: 7 * s),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11 * s,
                  fontWeight: FontWeight.w700,
                  color: fg,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: _codeController.text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Código copiado.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _increaseCodeFont() {
    setState(() {
      _codeFontSize = (_codeFontSize + 2).clamp(
        _minCodeFontSize,
        _maxCodeFontSize,
      );
    });
  }

  void _decreaseCodeFont() {
    setState(() {
      _codeFontSize = (_codeFontSize - 2).clamp(
        _minCodeFontSize,
        _maxCodeFontSize,
      );
    });
  }

  Future<void> _copyOutput() async {
    final text = _textOutput.trim();
    final message = text.isNotEmpty
        ? 'Saída copiada.'
        : _plotImages.isNotEmpty
            ? 'A saída só tem gráfico; não há texto para copiar.'
            : 'A saída está vazia.';
    if (text.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: _textOutput));
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  void _scaleOutputFont(int step) {
    setState(() {
      _outputFontScale = (_outputFontScale + step * 0.2).clamp(0.6, 3.0);
    });
  }

  void _zoomIn() {
    _zoomCtrl.value = _zoomCtrl.value.clone()
      ..multiply(Matrix4.diagonal3Values(1.25, 1.25, 1.0));
  }

  void _zoomOut() {
    _zoomCtrl.value = _zoomCtrl.value.clone()
      ..multiply(Matrix4.diagonal3Values(0.8, 0.8, 1.0));
  }

  void _zoomReset() {
    _zoomCtrl.value = Matrix4.identity();
  }
}

class _PythonHighlightEditingController extends TextEditingController {
  _PythonHighlightEditingController(String text) : super(text: text);

  static const TextStyle _baseStyle = TextStyle(
    color: Color(0xFFD4D4D4),
    fontFamily: 'Consolas',
    fontFamilyFallback: ['Courier New', 'monospace'],
    height: 1.35,
  );

  static final RegExp _tokenPattern = RegExp(
    r'''(#[^\n]*|"""[\s\S]*?"""|'{3}[\s\S]*?'{3}|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\b\d+(?:\.\d+)?\b|\b[A-Za-z_][A-Za-z0-9_]*\b|\r\n|\r|\n|.)''',
    multiLine: true,
  );

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final spans = <InlineSpan>[];
    for (final match in _tokenPattern.allMatches(text)) {
      final token = match.group(0)!;
      spans.add(TextSpan(text: token, style: _tokenStyle(token)));
    }

    return TextSpan(style: style ?? _baseStyle, children: spans);
  }

  TextStyle _tokenStyle(String token) {
    if (token.startsWith('#')) {
      return _baseStyle.copyWith(
        color: const Color(0xFF6A9955),
        fontStyle: FontStyle.italic,
      );
    }

    if (_isStringToken(token)) {
      return _baseStyle.copyWith(color: const Color(0xFFCE9178));
    }

    if (_pythonKeywords.contains(token)) {
      return _baseStyle.copyWith(
        color: const Color(0xFF569CD6),
        fontWeight: FontWeight.w600,
      );
    }

    if (_pythonBuiltins.contains(token)) {
      return _baseStyle.copyWith(
        color: const Color(0xFF4EC9B0),
        fontWeight: FontWeight.w600,
      );
    }

    if (_pythonConstants.contains(token)) {
      return _baseStyle.copyWith(
        color: const Color(0xFFDCDCAA),
        fontWeight: FontWeight.w600,
      );
    }

    if (RegExp(r'^\d').hasMatch(token)) {
      return _baseStyle.copyWith(color: const Color(0xFFB5CEA8));
    }

    return _baseStyle;
  }

  bool _isStringToken(String token) {
    return token.startsWith('"') || token.startsWith("'");
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Dot-grid background painter (used by Pyodide panels)
// ─────────────────────────────────────────────────────────────────────────────

class _DotGrid extends CustomPainter {
  const _DotGrid();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white.withAlpha(10);
    const spacing = 18.0;
    for (double x = spacing / 2; x < size.width; x += spacing) {
      for (double y = spacing / 2; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), 0.8, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotGrid old) => false;
}

// ─────────────────────────────────────────────────────────────────────────────
// Read-only code display panel with header bar (copy + fullscreen)
// ─────────────────────────────────────────────────────────────────────────────

class _CodeDisplayWidget extends StatefulWidget {
  final List<InlineSpan> spans;
  final String rawText;
  final String label;
  final IconData icon;
  final Color color;

  const _CodeDisplayWidget({
    required this.spans,
    required this.rawText,
    required this.label,
    required this.icon,
    required this.color,
  });

  @override
  State<_CodeDisplayWidget> createState() => _CodeDisplayWidgetState();
}

class _CodeDisplayWidgetState extends State<_CodeDisplayWidget> {
  static const double _defaultCodeFontSize = 20.0;
  static const double _minCodeFontSize = 12.0;
  static const double _maxCodeFontSize = 36.0;

  late final OverlayPortalController _fsCtrl;
  late final ScrollController _panelScrollCtrl;
  late final ScrollController _fsScrollCtrl;
  double _codeFontSize = _defaultCodeFontSize;

  @override
  void initState() {
    super.initState();
    _fsCtrl = OverlayPortalController();
    _panelScrollCtrl = ScrollController();
    _fsScrollCtrl = ScrollController();
  }

  @override
  void dispose() {
    _panelScrollCtrl.dispose();
    _fsScrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal(
      controller: _fsCtrl,
      overlayChildBuilder: (_) => _buildFull(),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final s = (constraints.maxHeight / 420.0).clamp(0.4, 3.0);
          return _buildPanel(s);
        },
      ),
    );
  }

  Widget _buildPanel(double s) {
    final color = widget.color;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12 * s),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: const Color(0xFF0E1621)),
          CustomPaint(painter: _DotGrid()),
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: color.withAlpha(77), width: 1.0),
              borderRadius: BorderRadius.circular(12 * s),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(s: s, isFullscreen: false),
                Expanded(
                  child: Container(
                    width: double.infinity,
                    color: const Color(0xFF1E1E1E),
                    child: Scrollbar(
                      controller: _panelScrollCtrl,
                      thumbVisibility: true,
                      child: SingleChildScrollView(
                        controller: _panelScrollCtrl,
                        padding: EdgeInsets.all(10 * s),
                        child: Text.rich(
                          TextSpan(children: widget.spans),
                          style: TextStyle(
                            fontSize: _codeFontSize,
                            fontFamily: 'Consolas',
                            fontFamilyFallback: const [
                              'Courier New',
                              'monospace',
                            ],
                            height: 1.35,
                            color: const Color(0xFFD4D4D4),
                          ),
                          softWrap: true,
                          overflow: TextOverflow.visible,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFull() {
    final color = widget.color;
    const s = 2.0;
    return Material(
      color: const Color(0xFF0E1621),
      child: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: _DotGrid()),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: color.withAlpha(60), width: 0.8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(s: s, isFullscreen: true),
                  Expanded(
                    child: Container(
                      width: double.infinity,
                      color: const Color(0xFF1E1E1E),
                      child: Scrollbar(
                        controller: _fsScrollCtrl,
                        thumbVisibility: true,
                        child: SingleChildScrollView(
                          controller: _fsScrollCtrl,
                          padding: const EdgeInsets.all(20),
                          child: Text.rich(
                            TextSpan(children: widget.spans),
                            style: TextStyle(
                              fontSize: _codeFontSize,
                              fontFamily: 'Consolas',
                              fontFamilyFallback: const [
                                'Courier New',
                                'monospace',
                              ],
                              height: 1.45,
                              color: const Color(0xFFD4D4D4),
                            ),
                            softWrap: true,
                            overflow: TextOverflow.visible,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader({required double s, required bool isFullscreen}) {
    final color = widget.color;
    return Container(
      height: 30 * s,
      padding: EdgeInsets.symmetric(horizontal: 10 * s),
      decoration: BoxDecoration(
        color: color.withAlpha(18),
        border: Border(
          bottom: BorderSide(color: color.withAlpha(46), width: 0.8),
        ),
      ),
      child: Row(
        children: [
          Icon(widget.icon, color: color, size: 11 * s),
          SizedBox(width: 6 * s),
          Expanded(
            child: Text(
              widget.label,
              style: TextStyle(
                color: color,
                fontSize: 8.5 * s,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.4,
              ),
            ),
          ),
          _headerTextBtn(
            label: 'A-',
            tooltip: 'Diminuir texto',
            color: color,
            s: s,
            onTap: _decreaseCodeFont,
          ),
          SizedBox(width: 2 * s),
          _headerTextBtn(
            label: 'A+',
            tooltip: 'Aumentar texto',
            color: color,
            s: s,
            onTap: _increaseCodeFont,
          ),
          SizedBox(width: 4 * s),
          _headerBtn(
            icon: Icons.content_copy_rounded,
            tooltip: 'Copiar',
            color: color,
            s: s,
            onTap: _copyCode,
          ),
          SizedBox(width: 4 * s),
          _headerBtn(
            icon: isFullscreen
                ? Icons.close_fullscreen_rounded
                : Icons.open_in_full_rounded,
            tooltip: isFullscreen ? 'Fechar' : 'Expandir',
            color: color,
            s: s,
            onTap: isFullscreen ? _fsCtrl.hide : _fsCtrl.show,
          ),
        ],
      ),
    );
  }

  Widget _headerBtn({
    required IconData icon,
    required String tooltip,
    required Color color,
    required double s,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6 * s),
        onTap: onTap,
        child: SizedBox(
          width: 20 * s,
          height: 20 * s,
          child: Icon(icon, color: color.withAlpha(180), size: 11 * s),
        ),
      ),
    );
  }

  Widget _headerTextBtn({
    required String label,
    required String tooltip,
    required Color color,
    required double s,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6 * s),
        onTap: onTap,
        child: SizedBox(
          width: 24 * s,
          height: 20 * s,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: color.withAlpha(200),
                fontSize: 8.5 * s,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: widget.rawText));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Código copiado.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _increaseCodeFont() {
    setState(() {
      _codeFontSize = (_codeFontSize + 2).clamp(
        _minCodeFontSize,
        _maxCodeFontSize,
      );
    });
  }

  void _decreaseCodeFont() {
    setState(() {
      _codeFontSize = (_codeFontSize - 2).clamp(
        _minCodeFontSize,
        _maxCodeFontSize,
      );
    });
  }
}

const Set<String> _arduinoKeywords = {
  'if',
  'else',
  'for',
  'while',
  'do',
  'switch',
  'case',
  'break',
  'continue',
  'return',
  'goto',
  'try',
  'catch',
  'throw',
  'class',
  'struct',
  'enum',
  'namespace',
  'using',
  'typedef',
  'template',
  'public',
  'private',
  'protected',
  'virtual',
  'static',
  'const',
  'constexpr',
  'volatile',
  'signed',
  'unsigned',
  'sizeof',
  'new',
  'delete',
  'this',
  'operator',
};

const Set<String> _pythonKeywords = {
  'False',
  'None',
  'True',
  'and',
  'as',
  'assert',
  'async',
  'await',
  'break',
  'class',
  'continue',
  'def',
  'del',
  'elif',
  'else',
  'except',
  'finally',
  'for',
  'from',
  'global',
  'if',
  'import',
  'in',
  'is',
  'lambda',
  'nonlocal',
  'not',
  'or',
  'pass',
  'raise',
  'return',
  'try',
  'while',
  'with',
  'yield',
};

const Set<String> _pythonBuiltins = {
  'abs',
  'all',
  'any',
  'bool',
  'dict',
  'enumerate',
  'filter',
  'float',
  'int',
  'len',
  'list',
  'map',
  'max',
  'min',
  'print',
  'range',
  'set',
  'sorted',
  'str',
  'sum',
  'tuple',
  'zip',
};

const Set<String> _pythonConstants = {
  '__name__',
  '__main__',
  'NotImplemented',
  'Ellipsis',
};

const Set<String> _arduinoTypes = {
  'void',
  'bool',
  'boolean',
  'byte',
  'char',
  'word',
  'short',
  'int',
  'long',
  'float',
  'double',
  'size_t',
  'String',
  'HardwareSerial',
};

const Set<String> _arduinoConstants = {
  'true',
  'false',
  'HIGH',
  'LOW',
  'INPUT',
  'OUTPUT',
  'INPUT_PULLUP',
  'LED_BUILTIN',
  'HEX',
  'DEC',
  'OCT',
  'BIN',
  'FALLING',
  'RISING',
  'CHANGE',
  'LSBFIRST',
  'MSBFIRST',
  'PI',
  'NULL',
  'nullptr',
  'Serial',
  'Serial1',
  'Serial2',
  'Serial3',
};
