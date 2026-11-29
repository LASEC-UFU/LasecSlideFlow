import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../../models/pptx_models.dart';
import '../../platform/font_registry.dart';
import '../../widgets/slide_renderer.dart';
import '../application/presentation_command_bus.dart';
import '../application/presentation_tools.dart';
import '../domain/presentation_document.dart';
import '../infrastructure/legacy_adapter.dart';
import '../infrastructure/project_store.dart';
import '../domain/animation_cue.dart';
import 'document_player.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'dart:ui' as ui;
import '../../../core/utils/pptx_quiz_marker.dart';
import 'agent_panel.dart';
import 'editor_text_field.dart';
import '../infrastructure/write_package.dart';
import '../infrastructure/pptx_document_writer.dart';

/// First editor increment: in-memory editing over the rich imported model.
class PresentationEditor extends StatefulWidget {
  final PresentationCommandBus bus;
  final PresentationAutosave? autosave;
  final String? loadError;
  final Uint8List? originalPptx;
  final String sourceName;
  const PresentationEditor({
    super.key,
    required this.bus,
    this.autosave,
    this.loadError,
    this.originalPptx,
    this.sourceName = 'apresentacao.pptx',
  });
  @override
  State<PresentationEditor> createState() => _PresentationEditorState();
}

class _PresentationEditorState extends State<PresentationEditor> {
  PresentationCommandBus get bus => widget.bus;
  late final tools = PresentationTools(bus);
  Offset? _dragStart;
  Offset? _pointerStart;
  final _canvasSpaceKey = GlobalKey();
  Offset _dragDelta = Offset.zero;
  final _previewKey = GlobalKey();

  Future<String?> _capturePreview() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return null;
    final boundary = _previewKey.currentContext?.findRenderObject()
        as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final image = await boundary.toImage(pixelRatio: 1.5);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return bytes == null ? null : base64Encode(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  }

  void _call(String name, [Map<String, Object?> args = const {}]) {
    final result = tools.call(name, args, origin: CommandOrigin.ui);
    if (result['ok'] == false) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result['message'] as String)));
    }
  }

  Map<String, Object?> _target(PresentationLayer e) => {
        'slideId': bus.currentSlideId,
        'elementId': e.id,
      };

  Future<void> _projectDialog(bool exporting) async {
    final input = TextEditingController(
      text: exporting
          ? tools.call('project.export', {})['project'] as String
          : '',
    );
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          exporting ? 'Projeto JSON · cópia portátil' : 'Abrir projeto JSON',
        ),
        content: SizedBox(
          width: 640,
          child: TextField(
            controller: input,
            readOnly: exporting,
            maxLines: 12,
            decoration: const InputDecoration(
              hintText: 'Cole o conteúdo do projeto JSON',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Fechar'),
          ),
          FilledButton(
            onPressed: () async {
              if (exporting) {
                await Clipboard.setData(ClipboardData(text: input.text));
              } else {
                final result = tools.call(
                    'project.open',
                    {
                      'project': input.text,
                    },
                    origin: CommandOrigin.ui);
                if (result['ok'] != true) {
                  if (dialogContext.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(result['message'] as String)),
                    );
                  }
                  return;
                }
              }
              if (dialogContext.mounted) Navigator.pop(dialogContext);
            },
            child: Text(exporting ? 'Copiar JSON' : 'Abrir'),
          ),
        ],
      ),
    );
    // Dialog exit animation may still reference its controller.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    input.dispose();
  }

  Future<void> _openFile() async {
    try {
      final selected = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['presentation', 'pptx', 'xml', 'json'],
        withData: true,
      );
      if (!mounted || selected == null) return;
      final file = selected.files.single;
      final bytes = file.bytes;
      if (bytes == null) throw StateError('Não foi possível ler o arquivo.');
      final ext = file.extension?.toLowerCase();
      final result = tools.call(
        ext == 'pptx'
            ? 'import.pptx'
            : ext == 'xml'
                ? 'import.xml'
                : ext == 'json'
                    ? 'project.open'
                    : 'import.package',
        ext == 'xml'
            ? {'xml': utf8.decode(bytes)}
            : ext == 'json'
                ? {'project': utf8.decode(bytes)}
                : {'base64': base64Encode(bytes)},
        origin: CommandOrigin.ui,
      );
      if (result['ok'] != true) throw StateError(result['message'] as String);
      await PresentationFonts.ensureLoaded(bus.document.source);
      final warnings = {...(result['warnings'] as List? ?? const [])}.toList();
      if (warnings.isNotEmpty && mounted) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Avisos de importação'),
            content: SingleChildScrollView(
              child: SelectableText(warnings.join('\n')),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Entendi'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _insertImage() async {
    final slideId = bus.currentSlideId;
    if (slideId == null) return;
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
        withData: true,
      );
      if (!mounted || picked == null) return;
      final file = picked.files.single;
      final bytes = file.bytes;
      if (bytes == null) return;
      final image = img.decodeImage(bytes);
      if (image == null) throw const FormatException('Imagem inválida.');
      final width = math.min(600.0, bus.document.source.canvasWidth * 0.6);
      _call('image.create', {
        'slideId': slideId,
        'base64': base64Encode(bytes),
        'mimeType': file.extension == 'png'
            ? 'image/png'
            : file.extension == 'webp'
                ? 'image/webp'
                : 'image/jpeg',
        'description': file.name,
        'x': 100,
        'y': 100,
        'width': width,
        'height': width * image.height / image.width,
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _chooseBackground() async {
    final input = TextEditingController(text: '#FFFFFF');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cor do fundo'),
        content: TextField(
          controller: input,
          decoration: const InputDecoration(labelText: '#RRGGBB'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final result = tools.call(
                  'slide.setBackground',
                  {
                    'slideId': bus.currentSlideId,
                    'color': input.text,
                  },
                  origin: CommandOrigin.ui);
              if (result['ok'] == true) {
                Navigator.pop(ctx);
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(result['message'] as String)),
                );
              }
            },
            child: const Text('Aplicar'),
          ),
        ],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    input.dispose();
  }

  Future<void> _saveFile() async {
    try {
      final original = widget.originalPptx;
      if (original != null) {
        final bytes = PptxDocumentWriter().write(
          original: original,
          document: bus.document,
        );
        final name = widget.sourceName.toLowerCase().endsWith('.pptx')
            ? widget.sourceName
            : '${widget.sourceName}.pptx';
        final path = await FilePicker.platform.saveFile(
          dialogTitle: 'Salvar PowerPoint editado',
          fileName: name,
          type: FileType.custom,
          allowedExtensions: const ['pptx'],
          bytes: bytes,
        );
        await writePackageFile(path, bytes);
        return;
      }
      final result = tools.call('export.package', {}, origin: CommandOrigin.ui);
      final bytes = base64Decode(result['base64'] as String);
      if (kIsWeb) {
        await writePackageFile('apresentacao.presentation', bytes);
        return;
      }
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Salvar apresentação',
        fileName: 'apresentacao.presentation',
        type: FileType.custom,
        allowedExtensions: ['presentation'],
        bytes: bytes,
      );
      await writePackageFile(path, bytes);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Falha ao salvar: $e')));
      }
    }
  }

  Widget _animationRow(AnimationCue cue, int index) => ListTile(
        onTap: () => _animationDialog(
          bus.currentSlide!.layers.firstWhere((e) => e.id == cue.elementId),
          existing: cue,
        ),
        title: Text('${index + 1}. ${cue.effect.name} · ${cue.trigger.name}'),
        subtitle: Text('${cue.duration}s + ${cue.delay}s · ${cue.elementId}'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Antecipar',
              onPressed: index == 0
                  ? null
                  : () => _call('animation.reorder', {
                        'slideId': bus.currentSlideId,
                        'animationId': cue.id,
                        'index': index - 1,
                      }),
              icon: const Icon(Icons.arrow_upward),
            ),
            IconButton(
              tooltip: 'Remover animação',
              onPressed: () => _call('animation.remove', {
                'slideId': bus.currentSlideId,
                'animationId': cue.id,
              }),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      );

  Future<void> _animationDialog(
    PresentationLayer layer, {
    AnimationCue? existing,
  }) async {
    var effect = existing?.effect ?? AnimationEffect.fadeIn;
    var trigger = existing?.trigger ?? AnimationTrigger.onClick;
    final duration = TextEditingController(
      text: '${existing?.duration ?? 0.5}',
    );
    final delay = TextEditingController(text: '${existing?.delay ?? 0}');
    final value = TextEditingController(text: '${existing?.value ?? 100}');
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(
            existing == null ? 'Adicionar animação' : 'Editar animação',
          ),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButton<AnimationEffect>(
                  value: effect,
                  isExpanded: true,
                  items: AnimationEffect.values
                      .map(
                        (v) => DropdownMenuItem(value: v, child: Text(v.name)),
                      )
                      .toList(),
                  onChanged: (v) => update(() => effect = v!),
                ),
                DropdownButton<AnimationTrigger>(
                  value: trigger,
                  isExpanded: true,
                  items: AnimationTrigger.values
                      .map(
                        (v) => DropdownMenuItem(value: v, child: Text(v.name)),
                      )
                      .toList(),
                  onChanged: (v) => update(() => trigger = v!),
                ),
                TextField(
                  controller: duration,
                  decoration: const InputDecoration(labelText: 'Duração (s)'),
                ),
                TextField(
                  controller: delay,
                  decoration: const InputDecoration(labelText: 'Atraso (s)'),
                ),
                TextField(
                  controller: value,
                  decoration: const InputDecoration(
                    labelText: 'Deslocamento em px / escala / opacidade',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                final result = tools.call(
                  existing == null ? 'animation.add' : 'animation.update',
                  {
                    ..._target(layer),
                    if (existing != null) 'animationId': existing.id,
                    'effect': effect.name,
                    'trigger': trigger.name,
                    'duration': double.tryParse(duration.text),
                    'delay': double.tryParse(delay.text),
                    'value': double.tryParse(value.text),
                  },
                  origin: CommandOrigin.ui,
                );
                if (result['ok'] == true) {
                  Navigator.pop(dialogContext);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(result['message'] as String)),
                  );
                }
              },
              child: Text(existing == null ? 'Adicionar' : 'Aplicar'),
            ),
          ],
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    duration.dispose();
    delay.dispose();
    value.dispose();
  }

  Future<void> _quizDialog(PresentationLayer layer) async {
    final description = switch (layer.content) {
      ShapeElement(:final altText) => altText ?? '',
      ImageElement(:final altText) => altText ?? '',
      _ => '',
    };
    final current = PptxQuizMarker.parse(description);
    final package = TextEditingController(
      text: current?.option(['package', 'quiz_package']) ?? '',
    );
    final quizId = TextEditingController(
      text: current?.option(['id', 'quiz_id']) ?? '',
    );
    final seconds = TextEditingController(
      text: current?.option(['tempo', 'seconds']) ?? '30',
    );
    var enabled = current != null;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (_, setDialogState) => AlertDialog(
          title: const Text('Interação de quiz'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: enabled,
                onChanged: (value) => setDialogState(() => enabled = value),
                title: const Text('Este objeto abre um quiz'),
                subtitle: const Text('A marca fica invisível no slide.'),
              ),
              TextField(
                controller: package,
                decoration: InputDecoration(
                  labelText: 'Pacote .slideflow',
                  suffixIcon: IconButton(
                    tooltip: 'Escolher pacote .slideflow',
                    icon: const Icon(Icons.folder_open_outlined),
                    onPressed: () async {
                      final picked = await FilePicker.platform.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: const ['slideflow'],
                      );
                      if (picked == null || picked.files.isEmpty) return;
                      // A referência é só o nome: mantenha o .pptx e o
                      // .slideflow juntos para que possam ser movidos juntos.
                      package.text = picked.files.single.name;
                    },
                  ),
                ),
              ),
              TextField(
                controller: quizId,
                decoration:
                    const InputDecoration(labelText: 'Identificador do quiz'),
              ),
              TextField(
                controller: seconds,
                keyboardType: TextInputType.number,
                decoration:
                    const InputDecoration(labelText: 'Tempo (segundos)'),
              ),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                final marker = enabled
                    ? '{QUIZ}\nquiz_package=${package.text.trim()}\nquiz_id=${quizId.text.trim()}\nquiz_tempo=${seconds.text.trim()}'
                    : '';
                _call('element.setQuizMarker', {
                  ..._target(layer),
                  'marker': marker,
                });
                Navigator.pop(dialogContext);
              },
              child: const Text('Aplicar'),
            ),
          ],
        ),
      ),
    );
    package.dispose();
    quizId.dispose();
    seconds.dispose();
  }

  // ── Layout no estilo PowerPoint ───────────────────────────────────────────

  static const _accent = Color(0xFFC43E1C);
  static const _workspace = Color(0xFFE6E6E6);
  int _ribbonTab = 1;
  bool _showNotes = true;
  bool _showSidePane = true;
  int _sideTab = 0;

  int get _currentIndex {
    final s = bus.currentSlide;
    return s == null ? -1 : bus.document.slides.indexOf(s);
  }

  ThemeData _officeTheme(BuildContext context) {
    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: ColorScheme.fromSeed(
        seedColor: _accent,
        brightness: Brightness.light,
      ).copyWith(primary: _accent, surface: Colors.white),
      scaffoldBackgroundColor: _workspace,
      fontFamily: 'Segoe UI',
      visualDensity: VisualDensity.compact,
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: const Color(0xFF262626),
        displayColor: const Color(0xFF262626),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        isDense: true,
        border: OutlineInputBorder(),
      ),
    );
  }

  void _play({required bool fromStart, bool presenter = false}) {
    if (bus.document.slides.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DocumentPlayer(
          document: bus.document,
          initialSlide: fromStart ? 0 : math.max(0, _currentIndex),
          presenterMode: presenter,
        ),
      ),
    );
  }

  void _newSlide() {
    _call('presentation.createSlide');
    _call('presentation.selectSlide', {
      'slideId': bus.document.slides.last.id,
    });
  }

  void _insertText() => _call('text.create', {
        'slideId': bus.currentSlideId,
        'text': 'Novo texto',
        'x': 80,
        'y': 80,
        'width': 500,
        'height': 120,
      });

  void _insertShape(String geometry) => _call('shape.create', {
        'slideId': bus.currentSlideId,
        'geometry': geometry,
        'color': '#4472C4',
        'x': 160,
        'y': 160,
        'width': 320,
        'height': 180,
      });

  void _moveSlide(int delta) {
    final i = _currentIndex;
    final target = i + delta;
    if (i < 0 || target < 0 || target >= bus.document.slides.length) return;
    _call('presentation.reorderSlide', {
      'slideId': bus.currentSlideId,
      'index': target,
    });
  }

  void _deleteSelection() {
    for (final id in bus.selection.toList()) {
      final layer =
          bus.currentSlide?.layers.where((l) => l.id == id).firstOrNull;
      if (layer == null || layer.locked) continue;
      _call('element.delete', _target(layer));
    }
  }

  bool get _editingText {
    final focus = FocusManager.instance.primaryFocus;
    return focus?.context?.widget is EditableText;
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: _officeTheme(context),
        child: ListenableBuilder(
          listenable: bus,
          builder: (context, _) => CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.f5): () =>
                  _play(fromStart: true),
              const SingleActivator(LogicalKeyboardKey.f5, shift: true): () =>
                  _play(fromStart: false),
              const SingleActivator(LogicalKeyboardKey.f5, alt: true): () =>
                  _play(fromStart: false, presenter: true),
              const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
                  () {
                if (!_editingText && bus.canUndo) _call('history.undo');
              },
              const SingleActivator(LogicalKeyboardKey.keyY, control: true):
                  () {
                if (!_editingText && bus.canRedo) _call('history.redo');
              },
              const SingleActivator(LogicalKeyboardKey.keyM, control: true):
                  _newSlide,
              const SingleActivator(LogicalKeyboardKey.keyS, control: true):
                  _saveFile,
              const SingleActivator(LogicalKeyboardKey.delete): () {
                if (!_editingText) _deleteSelection();
              },
              const SingleActivator(LogicalKeyboardKey.pageDown): () {
                if (_editingText) return;
                final i = _currentIndex + 1;
                if (i > 0 && i < bus.document.slides.length) {
                  bus.selectSlide(bus.document.slides[i].id);
                }
              },
              const SingleActivator(LogicalKeyboardKey.pageUp): () {
                if (_editingText) return;
                final i = _currentIndex - 1;
                if (i >= 0) bus.selectSlide(bus.document.slides[i].id);
              },
            },
            child: Focus(
              autofocus: true,
              child: Scaffold(
                body: Column(
                  children: [
                    _titleBar(),
                    _ribbon(),
                    if (widget.loadError != null)
                      MaterialBanner(
                        content: Text(widget.loadError!),
                        backgroundColor: const Color(0xFFFFF4CE),
                        actions: const [SizedBox.shrink()],
                      ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final wide = constraints.maxWidth >= 1100;
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                width: constraints.maxWidth < 800 ? 130 : 210,
                                child: _thumbnails(),
                              ),
                              Expanded(
                                child: Column(
                                  children: [
                                    Expanded(
                                      child: RepaintBoundary(
                                        key: _previewKey,
                                        child: _canvas(),
                                      ),
                                    ),
                                    if (_showNotes && bus.currentSlide != null)
                                      _notesPane(),
                                  ],
                                ),
                              ),
                              if (_showSidePane &&
                                  (wide || bus.selection.isNotEmpty))
                                SizedBox(
                                  width: wide ? 330 : 290,
                                  child: _sidePane(),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                    _statusBar(),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Widget _titleBar() => Container(
        color: _accent,
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Voltar',
              color: Colors.white,
              icon: const Icon(Icons.arrow_back, size: 20),
              onPressed: () => Navigator.maybePop(context),
            ),
            IconButton(
              tooltip: 'Salvar (Ctrl+S)',
              color: Colors.white,
              icon: const Icon(Icons.save_outlined, size: 20),
              onPressed: _saveFile,
            ),
            IconButton(
              tooltip: 'Desfazer (Ctrl+Z)',
              color: Colors.white,
              disabledColor: Colors.white38,
              icon: const Icon(Icons.undo, size: 20),
              onPressed: bus.canUndo ? () => _call('history.undo') : null,
            ),
            IconButton(
              tooltip: 'Refazer (Ctrl+Y)',
              color: Colors.white,
              disabledColor: Colors.white38,
              icon: const Icon(Icons.redo, size: 20),
              onPressed: bus.canRedo ? () => _call('history.redo') : null,
            ),
            IconButton(
              tooltip: 'Do começo (F5)',
              color: Colors.white,
              icon: const Icon(Icons.slideshow_outlined, size: 20),
              onPressed: () => _play(fromStart: true),
            ),
            Expanded(
              child: Text(
                '${widget.sourceName} - LasecSlideFlow',
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
            const SizedBox(width: 160),
          ],
        ),
      );

  static const _tabs = [
    'Arquivo',
    'Página Inicial',
    'Inserir',
    'Design',
    'Apresentação de Slides',
    'Exibir',
  ];

  Widget _ribbon() => Material(
        color: Colors.white,
        elevation: 1,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: const Color(0xFFF3F3F3),
              height: 32,
              child: Row(
                children: [
                  for (var i = 0; i < _tabs.length; i++)
                    InkWell(
                      onTap: () => setState(() => _ribbonTab = i),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: i == 0
                              ? _accent
                              : i == _ribbonTab
                                  ? Colors.white
                                  : null,
                          border: i == _ribbonTab && i != 0
                              ? const Border(
                                  bottom: BorderSide(color: _accent, width: 3),
                                )
                              : null,
                        ),
                        child: Text(
                          _tabs[i],
                          style: TextStyle(
                            fontSize: 13,
                            color: i == 0 ? Colors.white : null,
                            fontWeight: i == _ribbonTab
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(
              height: 92,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _ribbonGroups(),
                ),
              ),
            ),
            const Divider(height: 1, color: Color(0xFFD6D6D6)),
          ],
        ),
      );

  List<Widget> _ribbonGroups() {
    final hasSlide = bus.currentSlide != null;
    switch (_ribbonTab) {
      case 0:
        return [
          _RibbonGroup('Arquivo', [
            _RibbonButton(Icons.file_open_outlined, 'Abrir', _openFile),
            _RibbonButton(
              Icons.save_outlined,
              widget.originalPptx == null ? 'Salvar pacote' : 'Salvar .pptx',
              _saveFile,
            ),
          ]),
          _RibbonGroup('Projeto', [
            _RibbonButton(Icons.folder_open_outlined, 'Abrir projeto',
                () => _projectDialog(false)),
            _RibbonButton(Icons.ios_share_outlined, 'Exportar projeto',
                () => _projectDialog(true)),
          ]),
        ];
      case 2:
        return [
          _RibbonGroup('Slides', [
            _RibbonButton(Icons.add_box_outlined, 'Novo Slide', _newSlide),
          ]),
          _RibbonGroup('Imagens', [
            _RibbonButton(
                Icons.image_outlined, 'Imagem', hasSlide ? _insertImage : null),
          ]),
          _RibbonGroup('Ilustrações', [
            _RibbonButton(Icons.crop_square, 'Retângulo',
                hasSlide ? () => _insertShape('rect') : null),
            _RibbonButton(Icons.rounded_corner, 'Arredondado',
                hasSlide ? () => _insertShape('roundRect') : null),
            _RibbonButton(Icons.circle_outlined, 'Elipse',
                hasSlide ? () => _insertShape('ellipse') : null),
          ]),
          _RibbonGroup('Texto', [
            _RibbonButton(Icons.text_fields, 'Caixa de Texto',
                hasSlide ? _insertText : null),
          ]),
        ];
      case 3:
        return [
          _RibbonGroup('Personalizar', [
            _RibbonButton(Icons.format_color_fill, 'Formatar Plano de Fundo',
                hasSlide ? _chooseBackground : null),
          ]),
        ];
      case 4:
        return [
          _RibbonGroup('Iniciar Apresentação de Slides', [
            _RibbonButton(Icons.play_circle_outline, 'Do Começo',
                () => _play(fromStart: true)),
            _RibbonButton(Icons.slideshow_outlined, 'Do Slide Atual',
                () => _play(fromStart: false)),
          ]),
          _RibbonGroup('Monitores', [
            _RibbonButton(
                Icons.co_present_outlined,
                'Modo de Exibição do Apresentador',
                () => _play(fromStart: false, presenter: true)),
          ]),
        ];
      case 5:
        return [
          _RibbonGroup('Mostrar', [
            _RibbonButton(
              _showNotes ? Icons.check_box : Icons.check_box_outline_blank,
              'Anotações',
              () => setState(() => _showNotes = !_showNotes),
            ),
            _RibbonButton(
              _showSidePane ? Icons.check_box : Icons.check_box_outline_blank,
              'Painel Formatar',
              () => setState(() => _showSidePane = !_showSidePane),
            ),
          ]),
          _RibbonGroup('Painéis', [
            _RibbonButton(Icons.layers_outlined, 'Seleção', () {
              setState(() {
                _showSidePane = true;
                _sideTab = 1;
              });
            }),
            _RibbonButton(Icons.animation, 'Animações', () {
              setState(() {
                _showSidePane = true;
                _sideTab = 2;
              });
            }),
            _RibbonButton(Icons.auto_awesome_outlined, 'Agente IA', () {
              setState(() {
                _showSidePane = true;
                _sideTab = 3;
              });
            }),
          ]),
        ];
      default:
        return [
          _RibbonGroup('Área de Transferência', [
            _RibbonButton(
                Icons.copy_all_outlined,
                'Duplicar',
                bus.selection.isEmpty
                    ? null
                    : () {
                        for (final id in bus.selection.toList()) {
                          final l = bus.currentSlide!.layers
                              .where((e) => e.id == id)
                              .firstOrNull;
                          if (l != null) _call('element.duplicate', _target(l));
                        }
                      }),
          ]),
          _RibbonGroup('Slides', [
            _RibbonButton(Icons.add_box_outlined, 'Novo Slide', _newSlide),
            _RibbonButton(
              Icons.control_point_duplicate,
              'Duplicar Slide',
              hasSlide
                  ? () => _call('presentation.duplicateSlide', {
                        'slideId': bus.currentSlideId,
                      })
                  : null,
            ),
            _RibbonButton(
              Icons.delete_outline,
              'Excluir Slide',
              hasSlide
                  ? () => _call('presentation.deleteSlide', {
                        'slideId': bus.currentSlideId,
                      })
                  : null,
            ),
          ]),
          _RibbonGroup('Desenho', [
            _RibbonButton(Icons.text_fields, 'Caixa de Texto',
                hasSlide ? _insertText : null),
            _RibbonButton(Icons.crop_square, 'Forma',
                hasSlide ? () => _insertShape('rect') : null),
            _RibbonButton(
                Icons.image_outlined, 'Imagem', hasSlide ? _insertImage : null),
          ]),
          _RibbonGroup('Organizar', [
            _RibbonButton(
              Icons.flip_to_front,
              'Trazer para Frente',
              _selectedLayer == null
                  ? null
                  : () => _call('element.changeLayer', {
                        ..._target(_selectedLayer!),
                        'index': bus.currentSlide!.layers.length - 1,
                      }),
            ),
            _RibbonButton(
              Icons.flip_to_back,
              'Enviar para Trás',
              _selectedLayer == null
                  ? null
                  : () => _call('element.changeLayer', {
                        ..._target(_selectedLayer!),
                        'index': 0,
                      }),
            ),
          ]),
          _RibbonGroup('Apresentar', [
            _RibbonButton(Icons.play_circle_outline, 'Do Começo',
                () => _play(fromStart: true)),
            _RibbonButton(Icons.co_present_outlined, 'Apresentador',
                () => _play(fromStart: false, presenter: true)),
          ]),
        ];
    }
  }

  PresentationLayer? get _selectedLayer {
    final slide = bus.currentSlide;
    if (slide == null || bus.selection.isEmpty) return null;
    return slide.layers.where((l) => bus.selection.contains(l.id)).firstOrNull;
  }

  Widget _thumbnails() {
    final slides = bus.document.slides;
    final p = bus.document.source;
    return Container(
      color: const Color(0xFFF3F3F3),
      child: ReorderableListView.builder(
        buildDefaultDragHandles: false,
        padding: const EdgeInsets.fromLTRB(4, 10, 10, 10),
        itemCount: slides.length,
        onReorder: (from, to) {
          if (to > from) to--;
          if (from == to) return;
          bus.selectSlide(slides[from].id);
          _call('presentation.reorderSlide', {
            'slideId': slides[from].id,
            'index': to,
          });
        },
        itemBuilder: (context, i) {
          final slide = slides[i];
          final selected = slide.id == bus.currentSlideId;
          return ReorderableDelayedDragStartListener(
            key: ValueKey(slide.id),
            index: i,
            child: GestureDetector(
              onTap: () => _call('presentation.selectSlide', {
                'slideId': slide.id,
              }),
              onSecondaryTapDown: (d) {
                _call('presentation.selectSlide', {'slideId': slide.id});
                _slideContextMenu(d.globalPosition);
              },
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 26,
                      child: Text(
                        '${i + 1}',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 12,
                          color: selected ? _accent : const Color(0xFF555555),
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.normal,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: AspectRatio(
                        aspectRatio: p.canvasWidth / p.canvasHeight,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            border: Border.all(
                              color:
                                  selected ? _accent : const Color(0xFFC8C8C8),
                              width: selected ? 2.5 : 1,
                            ),
                          ),
                          child: RepaintBoundary(
                            child: IgnorePointer(
                              child: Opacity(
                                // Slides ocultos aparecem esmaecidos, como no
                                // PowerPoint.
                                opacity: slide.source.hidden ? 0.45 : 1,
                                child: FittedBox(
                                  child: DocumentCanvas(
                                    document: bus.document,
                                    slide: slide,
                                    time: 1e6,
                                    clickTimes: List<double>.filled(
                                      slide.animations.length,
                                      0,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _slideContextMenu(Offset position) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        position & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: const [
        PopupMenuItem(value: 'new', child: Text('Novo Slide')),
        PopupMenuItem(value: 'dup', child: Text('Duplicar Slide')),
        PopupMenuItem(value: 'del', child: Text('Excluir Slide')),
        PopupMenuDivider(),
        PopupMenuItem(value: 'up', child: Text('Mover para cima')),
        PopupMenuItem(value: 'down', child: Text('Mover para baixo')),
        PopupMenuDivider(),
        PopupMenuItem(value: 'bg', child: Text('Formatar Plano de Fundo…')),
        PopupMenuItem(value: 'play', child: Text('Apresentar deste slide')),
      ],
    );
    switch (choice) {
      case 'new':
        _newSlide();
      case 'dup':
        _call('presentation.duplicateSlide', {'slideId': bus.currentSlideId});
      case 'del':
        _call('presentation.deleteSlide', {'slideId': bus.currentSlideId});
      case 'up':
        _moveSlide(-1);
      case 'down':
        _moveSlide(1);
      case 'bg':
        await _chooseBackground();
      case 'play':
        _play(fromStart: false);
    }
  }

  Widget _canvas() {
    final slide = bus.currentSlide;
    if (slide == null) {
      return Center(
        child: TextButton.icon(
          onPressed: _newSlide,
          icon: const Icon(Icons.add),
          label: const Text('Clique para adicionar o primeiro slide'),
        ),
      );
    }
    final p = bus.document.source;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => bus.selectElements(const []),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Center(
          child: AspectRatio(
            aspectRatio: p.canvasWidth / p.canvasHeight,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x40000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: FittedBox(
                child: SizedBox(
                  width: p.canvasWidth,
                  key: _canvasSpaceKey,
                  height: p.canvasHeight,
                  child: Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      IgnorePointer(
                        child: SlideRenderer(
                          presentation: p,
                          slide: SlideData(
                            index: 0,
                            elements: const [],
                            background: slide.source.background,
                          ),
                        ),
                      ),
                      for (var i = 0; i < slide.layers.length; i++)
                        if (slide.layers[i].visible) _layer(slide.layers[i], i),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _notesPane() => Container(
        height: 110,
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFD6D6D6))),
        ),
        child: _NotesField(
          key: ValueKey('notes-${bus.currentSlideId}'),
          value: bus.currentSlide!.notes,
          onChanged: (text) => _call('notes.set', {
            'slideId': bus.currentSlideId,
            'text': text,
          }),
        ),
      );

  Widget _statusBar() {
    final total = bus.document.slides.length;
    return Container(
      height: 26,
      color: const Color(0xFFF3F3F3),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: DefaultTextStyle.merge(
        style: const TextStyle(fontSize: 12, color: Color(0xFF444444)),
        child: Row(
          children: [
            Text(total == 0
                ? 'Sem slides'
                : 'Slide ${_currentIndex + 1} de $total'),
            const SizedBox(width: 18),
            if (widget.autosave != null)
              ListenableBuilder(
                listenable: widget.autosave!,
                builder: (context, _) => Text(
                  widget.autosave!.error ??
                      (widget.autosave!.saving
                          ? 'Salvando rascunho…'
                          : 'Rascunho salvo localmente'),
                  style: TextStyle(
                    color: widget.autosave!.error != null ? Colors.red : null,
                  ),
                ),
              ),
            const Spacer(),
            _StatusButton(
              icon: Icons.notes,
              label: 'Anotações',
              active: _showNotes,
              onTap: () => setState(() => _showNotes = !_showNotes),
            ),
            _StatusButton(
              icon: Icons.co_present_outlined,
              label: 'Apresentador',
              onTap: () => _play(fromStart: false, presenter: true),
            ),
            _StatusButton(
              icon: Icons.slideshow,
              label: 'Apresentar',
              onTap: () => _play(fromStart: false),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sidePane() {
    const titles = ['Formatar', 'Seleção', 'Animações', 'Agente IA'];
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(left: BorderSide(color: Color(0xFFD6D6D6))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    titles[_sideTab],
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Fechar painel',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => setState(() => _showSidePane = false),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (var i = 0; i < titles.length; i++)
                  ChoiceChip(
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      titles[i],
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: _sideTab == i,
                    onSelected: (_) => setState(() => _sideTab = i),
                  ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: IndexedStack(
              index: _sideTab,
              children: [
                _formatTab(),
                _selectionTab(),
                _animationsTab(),
                SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: PresentationAgentPanel(
                    tools: tools,
                    preview: _capturePreview,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _formatTab() {
    final layer = _selectedLayer;
    if (layer == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text(
          'Selecione um objeto no slide para formatá-lo.',
          style: TextStyle(color: Color(0xFF666666)),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      children: [_properties(layer)],
    );
  }

  Widget _selectionTab() => ListView(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Text(
              'Objetos neste slide (frente → fundo)',
              style: TextStyle(fontSize: 12, color: Color(0xFF666666)),
            ),
          ),
          for (final layer
              in bus.currentSlide?.layers.reversed ?? <PresentationLayer>[])
            ListTile(
              dense: true,
              selected: bus.selection.contains(layer.id),
              selectedTileColor: const Color(0xFFFBE3DC),
              title: Text(
                layer.text.isEmpty ? layer.label : layer.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => _call('element.select', {'elementId': layer.id}),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: layer.visible ? 'Ocultar' : 'Mostrar',
                    icon: Icon(
                      layer.visible ? Icons.visibility : Icons.visibility_off,
                      size: 18,
                    ),
                    onPressed: layer.locked
                        ? null
                        : () => _call('element.setVisible', {
                              ..._target(layer),
                              'visible': !layer.visible,
                            }),
                  ),
                  IconButton(
                    tooltip: layer.locked ? 'Desbloquear' : 'Bloquear',
                    icon: Icon(
                      layer.locked ? Icons.lock : Icons.lock_open,
                      size: 18,
                    ),
                    onPressed: () => _call('element.setLocked', {
                      ..._target(layer),
                      'locked': !layer.locked,
                    }),
                  ),
                ],
              ),
            ),
        ],
      );

  Widget _animationsTab() {
    final slide = bus.currentSlide;
    if (slide == null) return const SizedBox.shrink();
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      children: [
        if (_selectedLayer != null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: OutlinedButton.icon(
              onPressed: _selectedLayer!.locked
                  ? null
                  : () => _animationDialog(_selectedLayer!),
              icon: const Icon(Icons.add),
              label: const Text('Adicionar animação ao objeto selecionado'),
            ),
          ),
        if (slide.animations.isEmpty)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'Nenhuma animação neste slide.',
              style: TextStyle(color: Color(0xFF666666)),
            ),
          ),
        for (var i = 0; i < slide.animations.length; i++)
          _animationRow(slide.animations[i], i),
      ],
    );
  }

  Widget _layer(PresentationLayer layer, int index) {
    final p = bus.document.source;
    final selected = bus.selection.contains(layer.id);
    final visual = selected && _dragStart != null
        ? layer.copyWith(
            x: _dragStart!.dx + _dragDelta.dx,
            y: _dragStart!.dy + _dragDelta.dy,
          )
        : layer;
    return Stack(
      children: [
        IgnorePointer(
          child: Opacity(
            opacity: layer.opacity,
            child: SlideRenderer(
              presentation: p,
              slide: SlideData(
                index: 0,
                elements: [materializeLayer(visual, p, index)],
              ),
              drawBackground: false,
              interpretCommands: false,
            ),
          ),
        ),
        Positioned(
          left: visual.x,
          top: visual.y,
          width: math.max(1, visual.width),
          height: math.max(1, visual.height),
          child: Transform.rotate(
            angle: visual.rotation * math.pi / 180,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _call('element.select', {'elementId': layer.id}),
              onPanStart: layer.locked
                  ? null
                  : (details) {
                      _call('element.select', {'elementId': layer.id});
                      final box = _canvasSpaceKey.currentContext!
                          .findRenderObject() as RenderBox;
                      setState(() {
                        _pointerStart = box.globalToLocal(
                          details.globalPosition,
                        );
                        _dragStart = Offset(layer.x, layer.y);
                        _dragDelta = Offset.zero;
                      });
                    },
              onPanUpdate: layer.locked
                  ? null
                  : (details) {
                      final box = _canvasSpaceKey.currentContext!
                          .findRenderObject() as RenderBox;
                      setState(() {
                        _dragDelta = box.globalToLocal(details.globalPosition) -
                            _pointerStart!;
                      });
                    },
              onPanEnd: layer.locked
                  ? null
                  : (_) {
                      final start = _dragStart;
                      if (start == null) return;
                      final end = start + _dragDelta;
                      setState(() {
                        _dragStart = null;
                        _dragDelta = Offset.zero;
                      });
                      _call('element.move', {
                        ..._target(layer),
                        'x': end.dx,
                        'y': end.dy,
                      });
                    },
              onPanCancel: () => setState(() {
                _dragStart = null;
                _dragDelta = Offset.zero;
              }),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: selected
                      ? Border.all(color: Colors.blue, width: 3)
                      : null,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _properties(PresentationLayer e) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(),
          Text('Propriedades', style: Theme.of(context).textTheme.titleMedium),
          OutlinedButton(
            onPressed: e.locked ? null : () => _animationDialog(e),
            child: const Text('Adicionar animação'),
          ),
          if (e.content is ShapeElement || e.content is ImageElement)
            OutlinedButton.icon(
              onPressed: e.locked ? null : () => _quizDialog(e),
              icon: const Icon(Icons.quiz_outlined),
              label: Text(PptxQuizMarker.parse(switch (e.content) {
                        ShapeElement(:final altText) => altText ?? '',
                        ImageElement(:final altText) => altText ?? '',
                        _ => '',
                      }) ==
                      null
                  ? 'Associar quiz'
                  : 'Editar quiz associado'),
            ),
          SwitchListTile(
            title: const Text('Visível'),
            value: e.visible,
            onChanged: e.locked
                ? null
                : (v) =>
                    _call('element.setVisible', {..._target(e), 'visible': v}),
          ),
          SwitchListTile(
            title: const Text('Bloqueada'),
            value: e.locked,
            onChanged: (v) =>
                _call('element.setLocked', {..._target(e), 'locked': v}),
          ),
          if (e.content is ShapeElement)
            EditorTextField(
              key: ValueKey('${e.id}-text'),
              value: e.text,
              enabled: !e.locked,
              label: 'Texto · usa o estilo do primeiro trecho',
              onApply: (text) =>
                  _call('text.update', {..._target(e), 'text': text}),
            ),
          if (e.content is ShapeElement &&
              (e.content as ShapeElement).paragraphs.isNotEmpty)
            _textStyle(e),
          _number(
            e,
            'X',
            e.x,
            (v) => _call('element.move', {..._target(e), 'x': v, 'y': e.y}),
          ),
          _number(
            e,
            'Y',
            e.y,
            (v) => _call('element.move', {..._target(e), 'x': e.x, 'y': v}),
          ),
          _number(
            e,
            'Largura',
            e.width,
            (v) => _call('element.resize', {
              ..._target(e),
              'width': v,
              'height': e.height,
            }),
          ),
          _number(
            e,
            'Altura',
            e.height,
            (v) => _call('element.resize', {
              ..._target(e),
              'width': e.width,
              'height': v,
            }),
          ),
          if (e.content is! TableElement)
            _number(
              e,
              'Rotação',
              e.rotation,
              (v) => _call('element.rotate', {..._target(e), 'rotation': v}),
            ),
          _number(
            e,
            'Opacidade (0–1)',
            e.opacity,
            (v) =>
                _call('element.changeOpacity', {..._target(e), 'opacity': v}),
          ),
          Wrap(
            spacing: 4,
            children: [
              TextButton(
                onPressed: e.locked
                    ? null
                    : () => _call('element.duplicate', _target(e)),
                child: const Text('Duplicar'),
              ),
              TextButton(
                onPressed:
                    e.locked ? null : () => _call('element.delete', _target(e)),
                child: const Text('Excluir'),
              ),
              TextButton(
                onPressed: e.locked
                    ? null
                    : () => _call('element.changeLayer', {
                          ..._target(e),
                          'index': bus.currentSlide!.layers.length - 1,
                        }),
                child: const Text('À frente'),
              ),
              TextButton(
                onPressed: e.locked
                    ? null
                    : () => _call(
                        'element.changeLayer', {..._target(e), 'index': 0}),
                child: const Text('Ao fundo'),
              ),
            ],
          ),
        ],
      );

  Widget _textStyle(PresentationLayer layer) {
    final props = (layer.content as ShapeElement)
            .paragraphs
            .first
            .runs
            .firstOrNull
            ?.props ??
        RunProperties.empty;
    final color =
        '#${(props.color?.toARGB32() ?? 0xff000000).toRadixString(16).padLeft(8, '0').substring(2)}';
    void apply({double? size, String? nextColor, bool? bold}) =>
        _call('text.changeStyle', {
          ..._target(layer),
          'fontSize': size ?? props.fontSizePt ?? 32,
          'color': nextColor ?? color,
          'bold': bold ?? props.bold,
        });
    return Column(
      children: [
        _number(
          layer,
          'Fonte (pt)',
          props.fontSizePt ?? 32,
          (v) => apply(size: v),
        ),
        TextFormField(
          key: ValueKey('${layer.id}-color-$color'),
          initialValue: color,
          enabled: !layer.locked,
          decoration: const InputDecoration(
            labelText: 'Cor do texto (#RRGGBB)',
          ),
          onFieldSubmitted: (v) => apply(nextColor: v),
        ),
        SwitchListTile(
          title: const Text('Negrito'),
          value: props.bold,
          onChanged: layer.locked ? null : (v) => apply(bold: v),
        ),
      ],
    );
  }

  Widget _number(
    PresentationLayer e,
    String label,
    double value,
    ValueChanged<double> apply,
  ) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: TextFormField(
          key: ValueKey('${e.id}-$label-$value'),
          initialValue: '$value',
          enabled: !e.locked,
          decoration: InputDecoration(labelText: label),
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          onFieldSubmitted: (text) {
            final number = double.tryParse(text.replaceAll(',', '.'));
            if (number == null || !number.isFinite) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Informe um número válido.')),
              );
            } else {
              apply(number);
            }
          },
        ),
      );
}

class _RibbonGroup extends StatelessWidget {
  final String label;
  final List<Widget> children;
  const _RibbonGroup(this.label, this.children);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: const BoxDecoration(
          border: Border(right: BorderSide(color: Color(0xFFE1E1E1))),
        ),
        child: Column(
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                label,
                style: const TextStyle(fontSize: 11, color: Color(0xFF666666)),
              ),
            ),
          ],
        ),
      );
}

class _RibbonButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  const _RibbonButton(this.icon, this.label, this.onTap);

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final color = enabled ? const Color(0xFF333333) : const Color(0xFFB0B0B0);
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(3),
        hoverColor: const Color(0xFFE5E5E5),
        child: Container(
          width: 74,
          padding: const EdgeInsets.fromLTRB(2, 6, 2, 2),
          child: Column(
            children: [
              Icon(icon,
                  size: 28, color: enabled ? const Color(0xFFC43E1C) : color),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: color, height: 1.15),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _StatusButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          color: active ? const Color(0xFFDCDCDC) : null,
          child: Row(
            children: [
              Icon(icon, size: 15, color: const Color(0xFF444444)),
              const SizedBox(width: 4),
              Text(label),
            ],
          ),
        ),
      );
}

/// Painel de anotações que grava enquanto digita (como no PowerPoint).
class _NotesField extends StatefulWidget {
  final String value;
  final ValueChanged<String> onChanged;
  const _NotesField({super.key, required this.value, required this.onChanged});

  @override
  State<_NotesField> createState() => _NotesFieldState();
}

class _NotesFieldState extends State<_NotesField> {
  late final _controller = TextEditingController(text: widget.value);
  final _focus = FocusNode();
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _flush();
    });
  }

  void _flush() {
    _debounce?.cancel();
    _debounce = null;
    if (_controller.text != widget.value) widget.onChanged(_controller.text);
  }

  @override
  void didUpdateWidget(_NotesField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus && widget.value != _controller.text) {
      _controller.text = widget.value;
    }
  }

  @override
  void dispose() {
    if (_debounce != null) _flush();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _controller,
        focusNode: _focus,
        expands: true,
        maxLines: null,
        style: const TextStyle(fontSize: 14),
        decoration: const InputDecoration(
          hintText: 'Clique para adicionar anotações',
          border: InputBorder.none,
          contentPadding: EdgeInsets.fromLTRB(20, 12, 20, 12),
        ),
        onChanged: (_) {
          _debounce?.cancel();
          _debounce = Timer(const Duration(milliseconds: 800), _flush);
        },
      );
}
