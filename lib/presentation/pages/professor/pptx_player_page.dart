import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../pptx_editor/parsers/pptx_parser.dart';
import '../../../pptx_editor/platform/font_registry.dart';
import '../../../pptx_editor/presentation/domain/presentation_document.dart';
import '../../../pptx_editor/presentation/ui/document_player.dart';

/// Entry of the player edition (Android, or desktop built with
/// `LASEC_EDITION=player`): opens a PPTX and presents it, with quiz, web and
/// Python slides, and no editing or configuration screens.
///
/// The deck is untrusted content: opening it only parses and renders it.
class PptxPlayerPage extends StatefulWidget {
  const PptxPlayerPage({super.key});

  @override
  State<PptxPlayerPage> createState() => _PptxPlayerPageState();
}

class _PptxPlayerPageState extends State<PptxPlayerPage> {
  PresentationDocument? _document;
  String? _name;
  bool _opening = false;
  String? _error;

  bool get _touchDevice =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> _choose() async {
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        // Android file managers often report .pptx with a generic MIME type,
        // so the extension filter is checked here instead.
        type: _touchDevice ? FileType.any : FileType.custom,
        allowedExtensions: _touchDevice ? null : const ['pptx'],
        dialogTitle: 'Abrir apresentação PowerPoint',
        withData: true,
      );
      final file = result?.files.isEmpty ?? true ? null : result!.files.first;
      final bytes = file?.bytes;
      if (file == null || bytes == null || bytes.isEmpty) return;
      if (!file.name.toLowerCase().endsWith('.pptx')) {
        setState(() => _error = 'Escolha um arquivo .pptx.');
        return;
      }
      final presentation = PptxParser().parse(Uint8List.fromList(bytes));
      await PresentationFonts.ensureLoaded(presentation);
      final document = PresentationDocument.fromPresentation(presentation);
      if (document.slides.isEmpty) {
        setState(() => _error = 'A apresentação não tem slides.');
        return;
      }
      if (!mounted) return;
      setState(() {
        _document = document;
        _name = file.name;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Não foi possível abrir o PPTX: $error');
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _present({required bool presenter, int fromSlide = 0}) async {
    final document = _document;
    if (document == null) return;
    if (_touchDevice) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
    try {
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => DocumentPlayer(
          document: document,
          initialSlide: fromSlide,
          presenterMode: presenter,
        ),
      ));
    } finally {
      if (_touchDevice) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        await SystemChrome.setPreferredOrientations(const []);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final document = _document;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('LasecSlideFlow')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.slideshow_rounded, size: 72),
                  const SizedBox(height: 16),
                  Text(
                    document == null
                        ? 'Apresentar um PPTX'
                        : _name ?? 'Apresentação',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    document == null
                        ? 'Abra uma apresentação feita no LasecSlideFlow ou no '
                            'PowerPoint. Slides de quiz, web e Python funcionam '
                            'aqui; a edição fica na versão para Windows.'
                        : '${document.slides.length} slides',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  if (document != null) ...[
                    FilledButton.icon(
                      onPressed:
                          _opening ? null : () => _present(presenter: false),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Apresentar do início'),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.tonalIcon(
                      onPressed:
                          _opening ? null : () => _present(presenter: true),
                      icon: const Icon(Icons.co_present_outlined),
                      label: const Text('Modo apresentador'),
                    ),
                    const SizedBox(height: 12),
                  ],
                  OutlinedButton.icon(
                    onPressed: _opening ? null : _choose,
                    icon: _opening
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.folder_open_rounded),
                    label: Text(document == null
                        ? 'Abrir apresentação'
                        : 'Abrir outra apresentação'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
