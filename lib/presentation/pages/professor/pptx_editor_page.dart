import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../pptx_editor/parsers/pptx_parser.dart';
import '../../../pptx_editor/models/pptx_models.dart';
import '../../../pptx_editor/platform/font_registry.dart';
import '../../../pptx_editor/presentation/ui/presentation_workspace.dart';

/// Entrada do editor PowerPoint do LasecSlideFlow.
/// O PPTX é escolhido localmente e aberto no editor interno, sem envio a rede.
class PptxEditorPage extends StatefulWidget {
  const PptxEditorPage({super.key});

  @override
  State<PptxEditorPage> createState() => _PptxEditorPageState();
}

class _PptxEditorPageState extends State<PptxEditorPage> {
  Uint8List? _initialBytes;
  PresentationData? _initialPresentation;
  bool _opening = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadBlankPresentation();
  }

  Future<void> _loadBlankPresentation() async {
    try {
      final data = await rootBundle.load('assets/blank_presentation.pptx');
      final bytes =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final presentation = PptxParser().parse(bytes);
      if (!mounted) return;
      setState(() {
        _initialBytes = bytes;
        _initialPresentation = presentation;
        _opening = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Não foi possível abrir o editor: $error';
        _opening = false;
      });
    }
  }

  Future<void> _createNew() async {
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      final data = await rootBundle.load('assets/blank_presentation.pptx');
      final bytes =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      await _openWorkspace(bytes, 'Apresentação sem título.pptx');
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Não foi possível criar o PPTX: $error');
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _chooseAndOpen() async {
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pptx'],
        dialogTitle: 'Abrir apresentação PowerPoint',
        withData: true,
      );
      final file = result?.files.isEmpty ?? true ? null : result!.files.first;
      final bytes = file?.bytes;
      if (bytes == null || bytes.isEmpty) {
        return;
      }
      await _openWorkspace(Uint8List.fromList(bytes), file!.name);
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Não foi possível abrir o PPTX: $error');
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _openWorkspace(Uint8List bytes, String sourceName) async {
    final presentation = PptxParser().parse(bytes);
    await PresentationFonts.ensureLoaded(presentation);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PresentationWorkspace(
        initial: presentation,
        originalPptx: bytes,
        sourceName: sourceName,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _initialBytes;
    final presentation = _initialPresentation;
    if (bytes != null && presentation != null) {
      return PresentationWorkspace(
        initial: presentation,
        originalPptx: bytes,
        sourceName: 'Apresentação sem título.pptx',
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Editor de apresentações')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.slideshow_rounded, size: 76),
                const SizedBox(height: 20),
                const Text('Apresentação PowerPoint',
                    style:
                        TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                const Text(
                  'Crie uma apresentação ou abra um PPTX existente. Edite slides e configure o Quiz no próprio arquivo.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _opening ? null : _createNew,
                  icon: _opening
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.note_add_outlined),
                  label: const Text('Nova apresentação'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _opening ? null : _chooseAndOpen,
                  icon: const Icon(Icons.folder_open_rounded),
                  label: const Text('Abrir apresentação existente'),
                ),
                if (_opening) const CircularProgressIndicator(),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(_error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.redAccent)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
