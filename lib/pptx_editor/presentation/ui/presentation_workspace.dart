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
import 'dart:convert';
import 'package:crypto/crypto.dart';

class PresentationWorkspace extends StatefulWidget {
  final PresentationData initial;
  final Uint8List? originalPptx;
  final String sourceName;
  const PresentationWorkspace({
    super.key,
    required this.initial,
    this.originalPptx,
    this.sourceName = 'apresentacao.pptx',
  });
  @override
  State<PresentationWorkspace> createState() => _PresentationWorkspaceState();
}

class _PresentationWorkspaceState extends State<PresentationWorkspace>
    with WidgetsBindingObserver {
  PresentationCommandBus? _bus;
  PresentationAutosave? _autosave;
  String? _loadError;

  void _documentOpened(PresentationDocument document) {
    final hash = sha256.convert(
      utf8.encode(jsonEncode(encodeNative(document.source))),
    );
    _autosave?.switchStore(
      FilePresentationProjectStore('presentation-project-v1-$hash'),
    );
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

  Future<void> _load() async {
    // Stable content key keeps drafts of different imported decks separate.
    final hash = sha256.convert(
      utf8.encode(jsonEncode(encodeNative(widget.initial))),
    );
    PresentationProjectStore store =
        FilePresentationProjectStore('presentation-project-v1-$hash');
    var document = PresentationDocument.fromPresentation(widget.initial);
    var restored = false;
    try {
      final saved = await store.read();
      if (saved != null) {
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
    await PresentationFonts.ensureLoaded(document.source);
    if (!mounted) return;
    final bus = PresentationCommandBus(document);
    setState(() {
      _bus = bus;
      _autosave = PresentationAutosave(bus, store, restored: restored);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
        originalPptx: widget.originalPptx,
        sourceName: widget.sourceName,
        onDocumentOpened: _documentOpened,
      ),
    );
  }
}
