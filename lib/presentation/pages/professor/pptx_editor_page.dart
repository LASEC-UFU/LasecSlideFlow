import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../pptx_editor/parsers/pptx_parser.dart';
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
  bool _opening = false;
  String? _error;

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
      final presentation = PptxParser().parse(Uint8List.fromList(bytes));
      // Registra as fontes usadas (embutidas e de nuvem do Office) antes de
      // desenhar, para o texto sair com as mesmas métricas do PowerPoint.
      await PresentationFonts.ensureLoaded(presentation);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PresentationWorkspace(
          initial: presentation,
          originalPptx: Uint8List.fromList(bytes),
          sourceName: file!.name,
        ),
      ));
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Não foi possível abrir o PPTX: $error');
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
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
                  const Text('Abrir apresentação PowerPoint',
                      style:
                          TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  const Text(
                    'Edite slides, textos, imagens e a configuração invisível de quiz no próprio LasecSlideFlow.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _opening ? null : _chooseAndOpen,
                    icon: _opening
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.folder_open_rounded),
                    label: const Text('Escolher arquivo .pptx'),
                  ),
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
