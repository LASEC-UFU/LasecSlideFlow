import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../models/pptx_models.dart';
import '../../platform/font_registry.dart';
import '../application/presentation_command_bus.dart';
import '../domain/presentation_document.dart';
import '../infrastructure/native_codec.dart';
import '../infrastructure/project_codec.dart';
import '../infrastructure/presentation_package.dart';
import '../infrastructure/project_store.dart';
import '../infrastructure/file_project_store.dart';
import 'presentation_editor.dart';
import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class PresentationWorkspace extends StatefulWidget {
  final PresentationData initial;
  final Uint8List? originalPptx;
  final String sourceName;

  /// Reopen the presentation (and slide) the user had open last time,
  /// instead of [initial]. Used by the editor's start screen.
  final bool restoreLastSession;
  const PresentationWorkspace({
    super.key,
    required this.initial,
    this.originalPptx,
    this.sourceName = 'apresentacao.pptx',
    this.restoreLastSession = false,
  });
  @override
  State<PresentationWorkspace> createState() => _PresentationWorkspaceState();
}

class _PresentationWorkspaceState extends State<PresentationWorkspace>
    with WidgetsBindingObserver {
  PresentationCommandBus? _bus;
  PresentationAutosave? _autosave;
  String? _loadError;
  String? _draftKey;
  late Uint8List? _originalPptx = widget.originalPptx;
  late String _sourceName = widget.sourceName;
  String? _savedSlideId;
  Timer? _saveSlideTimer;

  static const _lastDraftKey = 'presentation.lastDraftKey';
  static const _lastSourceNameKey = 'presentation.lastSourceName';
  // Set while a just-opened presentation is settling. If the system closes
  // the app in that window (out of memory), the next start does not reopen
  // the same presentation and crash again.
  static const _unstableKey = 'presentation.openingUnstable';
  static const _settleTime = Duration(seconds: 20);
  Timer? _settleTimer;

  Future<void> _markUnstable() async {
    _settleTimer?.cancel();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_unstableKey, true);
    } catch (_) {
      return;
    }
    _settleTimer = Timer(_settleTime, () async {
      try {
        await (await SharedPreferences.getInstance()).remove(_unstableKey);
      } catch (_) {
        // Next start just skips restoring once.
      }
    });
  }

  static String _lastSlideKey(String draftKey) =>
      'presentation.lastSlide.$draftKey';

  void _documentOpened(PresentationDocument document, Uint8List? original) {
    final hash = nativeContentHash(document.source);
    final key = 'presentation-project-v1-$hash';
    final store = FilePresentationProjectStore(key);
    _draftKey = key;
    _originalPptx = original;
    _autosave?.switchStore(store);
    unawaited(_markUnstable());
    unawaited(() async {
      try {
        if (original != null) await store.writeSource(original);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_lastDraftKey, key);
        await prefs.setString(_lastSourceNameKey, _sourceName);
      } catch (_) {
        // Remembering the last session is a convenience; editing goes on.
      }
    }());
    _rememberSlide();
  }

  void _sourceNameChanged(String name) {
    _sourceName = name;
    unawaited(SharedPreferences.getInstance()
        .then((prefs) => prefs.setString(_lastSourceNameKey, name))
        .catchError((_) => false));
  }

  /// Saves the selected slide shortly after it changes, so reopening the
  /// app returns to it.
  void _rememberSlide() {
    final bus = _bus;
    final key = _draftKey;
    if (bus == null || key == null || bus.isLoading) return;
    final slideId = bus.currentSlideId;
    if (slideId == null || slideId == _savedSlideId) return;
    _saveSlideTimer?.cancel();
    _saveSlideTimer = Timer(const Duration(milliseconds: 400), () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_lastSlideKey(key), slideId);
        _savedSlideId = slideId;
      } catch (_) {
        // See above.
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (_autosave?.dirty ?? false) {
        _autosave?.flush();
      }
    }
  }

  /// The presentation open when the app was last closed, if its draft is
  /// still readable.
  Future<(String, FilePresentationProjectStore, PresentationDocument)?>
      _lastSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = prefs.getString(_lastDraftKey);
      if (key == null) return null;
      if (prefs.getBool(_unstableKey) ?? false) {
        // The app closed right after this presentation was opened.
        await prefs.remove(_unstableKey);
        await prefs.remove(_lastDraftKey);
        _loadError = 'O app fechou logo depois de abrir '
            '"${prefs.getString(_lastSourceNameKey) ?? 'a apresentação'}", '
            'por isso ela não foi reaberta automaticamente. O rascunho '
            'continua salvo; abra o arquivo de novo se quiser.';
        return null;
      }
      await _markUnstable();
      final store = FilePresentationProjectStore(key);
      final PresentationProjectStore generic = store;
      if (generic is! BinaryPresentationProjectStore) return null;
      final document =
          await (generic as BinaryPresentationProjectStore).readDocument();
      if (document == null) return null;
      _sourceName = prefs.getString(_lastSourceNameKey) ?? _sourceName;
      _originalPptx = await store.readSource();
      return (key, store, document);
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    final last = widget.restoreLastSession ? await _lastSession() : null;
    if (last != null) {
      final (key, store, document) = last;
      return _open(key, store, document, restored: true);
    }
    // Stable content key keeps drafts of different imported decks separate.
    final hash = nativeContentHash(widget.initial);
    final key = 'presentation-project-v1-$hash';
    PresentationProjectStore store = FilePresentationProjectStore(key);
    var document = PresentationDocument.fromPresentation(widget.initial);
    var restored = false;
    try {
      final binary = store is BinaryPresentationProjectStore
          ? await (store as BinaryPresentationProjectStore).readDocument()
          : null;
      final saved = binary == null ? await store.read() : null;
      if (binary != null) {
        document = binary;
        restored = true;
      } else if (saved != null) {
        document = saved.startsWith('{')
            ? PresentationProjectCodec().decode(saved)
            : PresentationPackage().decode(base64Decode(saved));
        restored = true;
      }
    } catch (e) {
      _loadError = 'Não foi possível recuperar o rascunho: $e';
      // Keep the unreadable original intact for recovery/export inspection.
      store = FilePresentationProjectStore(
        'presentation-project-v1-$hash-recovery-${DateTime.now().microsecondsSinceEpoch}',
      );
      _loadError =
          '$_loadError O original foi preservado; esta sessão usa outro rascunho.';
    }
    return _open(key, store, document, restored: restored);
  }

  Future<void> _open(
    String key,
    PresentationProjectStore store,
    PresentationDocument document, {
    required bool restored,
  }) async {
    await PresentationFonts.ensureLoaded(document.source);
    String? lastSlide;
    try {
      lastSlide =
          (await SharedPreferences.getInstance()).getString(_lastSlideKey(key));
    } catch (_) {
      lastSlide = null;
    }
    if (!mounted) return;
    final bus = PresentationCommandBus(document);
    if (lastSlide != null && document.slides.any((s) => s.id == lastSlide)) {
      bus.selectSlide(lastSlide);
      _savedSlideId = lastSlide;
    }
    bus.addListener(_rememberSlide);
    _draftKey = key;
    setState(() {
      _bus = bus;
      _autosave = PresentationAutosave(bus, store, restored: restored);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveSlideTimer?.cancel();
    _settleTimer?.cancel();
    _bus?.removeListener(_rememberSlide);
    _autosave?.dispose();
    _bus?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bus = _bus;
    if (bus == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _autosave!.flush();
        if (!context.mounted) return;
        if (_autosave!.error != null) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(_autosave!.error!)));
          return;
        }
        // Sem tela anterior, sair daqui deixaria só uma tela preta.
        if (Navigator.of(context).canPop()) Navigator.of(context).pop();
      },
      child: PresentationEditor(
        bus: bus,
        autosave: _autosave,
        loadError: _loadError,
        originalPptx: _originalPptx,
        sourceName: _sourceName,
        onDocumentOpened: _documentOpened,
        onSourceNameChanged: _sourceNameChanged,
      ),
    );
  }
}
