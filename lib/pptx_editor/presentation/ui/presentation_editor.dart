import 'dart:math' as math;
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../../models/pptx_models.dart';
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
          exporting ? 'Projeto JSON Â· cÃ³pia portÃ¡til' : 'Abrir projeto JSON',
        ),
        content: SizedBox(
          width: 640,
          child: TextField(
            controller: input,
            readOnly: exporting,
            maxLines: 12,
            decoration: const InputDecoration(
              hintText: 'Cole o conteÃºdo do projeto JSON',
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
      if (bytes == null) throw StateError('NÃ£o foi possÃ­vel ler o arquivo.');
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
      final warnings = result['warnings'] as List? ?? [];
      if (warnings.isNotEmpty && mounted) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Avisos de importaÃ§Ã£o'),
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
      if (image == null) throw const FormatException('Imagem invÃ¡lida.');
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
        dialogTitle: 'Salvar apresentaÃ§Ã£o',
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
        title: Text('${index + 1}. ${cue.effect.name} Â· ${cue.trigger.name}'),
        subtitle: Text('${cue.duration}s + ${cue.delay}s Â· ${cue.elementId}'),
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
              tooltip: 'Remover animaÃ§Ã£o',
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
            existing == null ? 'Adicionar animaÃ§Ã£o' : 'Editar animaÃ§Ã£o',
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
                  decoration: const InputDecoration(labelText: 'DuraÃ§Ã£o (s)'),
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: bus,
        builder: (context, _) => Scaffold(
          appBar: AppBar(
            title: const Text('Editor de apresentaÃ§Ãµes'),
            actions: [
              IconButton(
                tooltip: 'Apresentar documento editado',
                onPressed: bus.document.slides.isEmpty
                    ? null
                    : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => DocumentPlayer(
                              document: bus.document,
                              initialSlide: bus.document.slides.indexOf(
                                bus.currentSlide!,
                              ),
                            ),
                          ),
                        ),
                icon: const Icon(Icons.play_arrow),
              ),
              IconButton(
                tooltip: 'Abrir PPTX ou pacote XML',
                onPressed: _openFile,
                icon: const Icon(Icons.file_open),
              ),
              IconButton(
                tooltip: widget.originalPptx == null
                    ? 'Salvar pacote XML + assets'
                    : 'Salvar PowerPoint (.pptx)',
                onPressed: _saveFile,
                icon: const Icon(Icons.save),
              ),
              IconButton(
                tooltip: 'Abrir projeto JSON',
                onPressed: () => _projectDialog(false),
                icon: const Icon(Icons.folder_open),
              ),
              IconButton(
                tooltip: 'Exportar projeto JSON',
                onPressed: () => _projectDialog(true),
                icon: const Icon(Icons.save_alt),
              ),
              IconButton(
                tooltip: 'Desfazer',
                onPressed: bus.canUndo ? () => _call('history.undo') : null,
                icon: const Icon(Icons.undo),
              ),
              IconButton(
                tooltip: 'Refazer',
                onPressed: bus.canRedo ? () => _call('history.redo') : null,
                icon: const Icon(Icons.redo),
              ),
            ],
          ),
          body: Column(
            children: [
              if (widget.loadError != null)
                Text(widget.loadError!,
                    style: const TextStyle(color: Colors.red)),
              if (widget.autosave != null)
                ListenableBuilder(
                  listenable: widget.autosave!,
                  builder: (context, _) => Text(
                    widget.autosave!.error ??
                        (widget.autosave!.saving
                            ? 'Salvando rascunhoâ€¦'
                            : 'Autosave local Â· exporte o projeto para manter uma cÃ³pia.'),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () {
                        _call('presentation.createSlide');
                        _call('presentation.selectSlide', {
                          'slideId': bus.document.slides.last.id,
                        });
                      },
                      icon: const Icon(Icons.add),
                      label: const Text('Slide'),
                    ),
                    OutlinedButton(
                      onPressed: bus.currentSlide == null
                          ? null
                          : () => _call('presentation.duplicateSlide', {
                                'slideId': bus.currentSlideId,
                              }),
                      child: const Text('Duplicar slide'),
                    ),
                    OutlinedButton(
                      onPressed: bus.currentSlide == null
                          ? null
                          : () => _call('presentation.deleteSlide', {
                                'slideId': bus.currentSlideId,
                              }),
                      child: const Text('Excluir slide'),
                    ),
                    OutlinedButton(
                      onPressed: bus.currentSlide == null
                          ? null
                          : () => _call('text.create', {
                                'slideId': bus.currentSlideId,
                                'text': 'Novo texto',
                                'x': 80,
                                'y': 80,
                                'width': 500,
                                'height': 120,
                              }),
                      child: const Text('Adicionar texto'),
                    ),
                    OutlinedButton(
                      onPressed: bus.currentSlide == null ? null : _insertImage,
                      child: const Text('Inserir imagem'),
                    ),
                    PopupMenuButton<String>(
                      enabled: bus.currentSlide != null,
                      tooltip: 'Inserir forma',
                      onSelected: (geometry) => _call('shape.create', {
                        'slideId': bus.currentSlideId,
                        'geometry': geometry,
                        'color': '#2764E7',
                        'x': 160,
                        'y': 160,
                        'width': 320,
                        'height': 180,
                      }),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'rect', child: Text('RetÃ¢ngulo')),
                        PopupMenuItem(
                          value: 'roundRect',
                          child: Text('RetÃ¢ngulo arredondado'),
                        ),
                        PopupMenuItem(value: 'ellipse', child: Text('Elipse')),
                      ],
                      child: const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text('Inserir forma'),
                      ),
                    ),
                    OutlinedButton(
                      onPressed:
                          bus.currentSlide == null ? null : _chooseBackground,
                      child: const Text('Fundo'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final canvas = RepaintBoundary(
                      key: _previewKey,
                      child: _canvas(),
                    );
                    if (constraints.maxWidth < 900) {
                      return Column(
                        children: [
                          Expanded(child: canvas),
                          SizedBox(height: 260, child: _panels()),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: canvas),
                        SizedBox(width: 340, child: _panels()),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );

  Widget _canvas() {
    final slide = bus.currentSlide;
    if (slide == null) return const Center(child: Text('Adicione um slide.'));
    final p = bus.document.source;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Center(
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

  Widget _panels() => ListView(
        padding: const EdgeInsets.all(12),
        children: [
          ExpansionTile(
            title: const Text('Agente IA'),
            maintainState: true,
            children: [
              PresentationAgentPanel(tools: tools, preview: _capturePreview),
            ],
          ),
          Text('Slides', style: Theme.of(context).textTheme.titleMedium),
          Wrap(
            spacing: 6,
            children: [
              for (var i = 0; i < bus.document.slides.length; i++)
                ChoiceChip(
                  label: Text('${i + 1}'),
                  selected: bus.currentSlideId == bus.document.slides[i].id,
                  onSelected: (_) => _call('presentation.selectSlide', {
                    'slideId': bus.document.slides[i].id,
                  }),
                ),
            ],
          ),
          if (bus.currentSlide != null)
            Wrap(
              spacing: 4,
              runSpacing: 2,
              children: [
                TextButton(
                  onPressed: bus.document.slides.indexOf(bus.currentSlide!) == 0
                      ? null
                      : () => _call('presentation.reorderSlide', {
                            'slideId': bus.currentSlideId,
                            'index':
                                bus.document.slides.indexOf(bus.currentSlide!) -
                                    1,
                          }),
                  child: const Text('Slide antes'),
                ),
                TextButton(
                  onPressed: bus.document.slides.indexOf(bus.currentSlide!) ==
                          bus.document.slides.length - 1
                      ? null
                      : () => _call('presentation.reorderSlide', {
                            'slideId': bus.currentSlideId,
                            'index':
                                bus.document.slides.indexOf(bus.currentSlide!) +
                                    1,
                          }),
                  child: const Text('Slide depois'),
                ),
              ],
            ),
          const Divider(),
          Text(
            'Camadas Â· frente â†’ fundo',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final layer
              in bus.currentSlide?.layers.reversed ?? <PresentationLayer>[])
            ListTile(
              dense: true,
              selected: bus.selection.contains(layer.id),
              leading: Icon(
                layer.locked
                    ? Icons.lock
                    : layer.visible
                        ? Icons.layers
                        : Icons.visibility_off,
              ),
              title: Text(
                layer.text.isEmpty ? layer.label : layer.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => _call('element.select', {'elementId': layer.id}),
            ),
          for (final layer in bus.currentSlide?.layers ?? <PresentationLayer>[])
            if (bus.selection.contains(layer.id)) _properties(layer),
          if (bus.currentSlide != null) ...[
            const Divider(),
            Text(
              'SequÃªncia de apresentaÃ§Ã£o',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (var i = 0; i < bus.currentSlide!.animations.length; i++)
              _animationRow(bus.currentSlide!.animations[i], i),
            const Divider(),
            EditorTextField(
              key: ValueKey('notes-${bus.currentSlideId}'),
              value: bus.currentSlide!.notes,
              label: 'Notas do apresentador',
              onApply: (text) => _call(
                  'notes.set', {'slideId': bus.currentSlideId, 'text': text}),
            ),
          ],
        ],
      );

  Widget _properties(PresentationLayer e) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(),
          Text('Propriedades', style: Theme.of(context).textTheme.titleMedium),
          OutlinedButton(
            onPressed: e.locked ? null : () => _animationDialog(e),
            child: const Text('Adicionar animaÃ§Ã£o'),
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
            title: const Text('VisÃ­vel'),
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
              label: 'Texto Â· usa o estilo do primeiro trecho',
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
              'RotaÃ§Ã£o',
              e.rotation,
              (v) => _call('element.rotate', {..._target(e), 'rotation': v}),
            ),
          _number(
            e,
            'Opacidade (0â€“1)',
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
                child: const Text('Ã€ frente'),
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
                const SnackBar(content: Text('Informe um nÃºmero vÃ¡lido.')),
              );
            } else {
              apply(number);
            }
          },
        ),
      );
}
