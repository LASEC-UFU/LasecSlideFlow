import 'dart:convert';
import 'dart:io';

import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';

import '../../pptx_editor/models/pptx_models.dart';
import '../../pptx_editor/presentation/domain/interactive_activity.dart';
import '../../pptx_editor/presentation/domain/presentation_metadata_store.dart';
import '../../pptx_editor/presentation/domain/python_activity.dart';
import '../../pptx_editor/widgets/slide_renderer.dart';

/// PowerPoint COM starts this isolated viewer for the selected Python slide,
/// in the normal (editing) view and in the slide show. It renders the slide's
/// single Python Activity with the same widget SlideFlow uses: code editor,
/// output, explicit confirmation for every run and cancellation. Python runs
/// in its own sandboxed process (LocalPythonRuntime), never in PowerPoint.
///
/// Code edits are written next to the state file as
/// `<state>.python-result-<n>`; the add-in stores them in the Activity inside
/// the PPTX (the single source of truth) and refreshes the native preview.
Future<Widget?> buildEmbeddedPythonHost(List<String> arguments) async {
  final flag = arguments.indexOf('--python-state');
  if (flag < 0) return null;
  if (flag + 1 >= arguments.length) {
    throw const FormatException('Arquivo de estado do Python ausente.');
  }
  final stateFile = File(arguments[flag + 1]);
  final state =
      EmbeddedPythonState.parse(jsonDecode(await stateFile.readAsString()));
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(),
    home: EmbeddedPythonSlide(state: state, stateFile: stateFile),
  );
}

class EmbeddedPythonState {
  final String nativeSlide;
  final String activityId;
  final String slideId;
  final PythonActivity activity;

  const EmbeddedPythonState({
    required this.nativeSlide,
    required this.activityId,
    required this.slideId,
    required this.activity,
  });

  factory EmbeddedPythonState.parse(Object? raw) {
    if (raw is! Map ||
        raw['slide'] is! String ||
        raw['activityId'] is! String ||
        raw['slideId'] is! String ||
        raw['activity'] is! Map) {
      throw const FormatException('Estado do Python inválido.');
    }
    final activity = raw['activity'] as Map;
    final data = activity['data'];
    if (data is! Map) {
      throw const FormatException('Activity Python inválida.');
    }
    return EmbeddedPythonState(
      nativeSlide: raw['slide'] as String,
      activityId: raw['activityId'] as String,
      slideId: raw['slideId'] as String,
      activity: PythonActivity.fromActivity(InteractiveActivity(
        id: raw['activityId'] as String,
        slideId: raw['slideId'] as String,
        type: activity['type'] as String? ?? '',
        schemaVersion: activity['schemaVersion'] as int? ?? 0,
        data: Map<String, Object?>.from(data),
      )),
    );
  }
}

class EmbeddedPythonSlide extends StatefulWidget {
  final EmbeddedPythonState state;
  final File stateFile;
  const EmbeddedPythonSlide(
      {super.key, required this.state, required this.stateFile});

  @override
  State<EmbeddedPythonSlide> createState() => _EmbeddedPythonSlideState();
}

class _EmbeddedPythonSlideState extends State<EmbeddedPythonSlide> {
  int _sequence = 0;

  /// The add-in closes this window (WM_CLOSE) as soon as another slide is
  /// selected; publish the edit still waiting for the typing debounce.
  late final AppLifecycleListener _exit = AppLifecycleListener(
    onExitRequested: () async {
      flushPendingPythonEdits();
      return AppExitResponse.exit;
    },
  );

  @override
  void initState() {
    super.initState();
    _exit;
  }

  @override
  void dispose() {
    _exit.dispose();
    super.dispose();
  }

  late final PresentationData _presentation = PresentationData(
    slides: const [],
    slideWidthEmu: 1280,
    slideHeightEmu: 720,
    theme: OOXMLTheme.defaultTheme,
    lazecMetadata: {
      'metadataStore': PresentationMetadataStore(
        presentationId: 'powerpoint-host',
        activities: [
          widget.state.activity.toActivity(
              id: widget.state.activityId, slideId: widget.state.slideId),
        ],
      ).toJson(),
    },
  );

  /// The renderer already debounces typing; each settled edit is published
  /// atomically (temporary file + rename) for the add-in to pick up.
  void _changed(String activityId, String slideId, String code) {
    final target =
        File('${widget.stateFile.path}.python-result-$pid-${_sequence++}');
    final temporary = File('${target.path}.tmp');
    temporary.writeAsStringSync(
        jsonEncode({
          'slide': widget.state.nativeSlide,
          'activityId': widget.state.activityId,
          'code': code,
        }),
        flush: true);
    temporary.renameSync(target.path);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xff0f1a24),
        // The add-in sizes this window to the slide area; scale the 16:9
        // slide canvas up or down to it (tight constraints: a FittedBox under
        // loose ones would only ever shrink), like the SlideFlow player does.
        body: SizedBox.expand(
          child: FittedBox(
            child: SlideRenderer(
              presentation: _presentation,
              slide: SlideData(
                  index: 0,
                  persistentId: widget.state.slideId,
                  elements: const []),
              onPythonActivityChanged: _changed,
            ),
          ),
        ),
      );
}
