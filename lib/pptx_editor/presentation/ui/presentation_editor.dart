import 'quiz_question_bank.dart';
import 'quiz_moodle_connection.dart';
import 'quiz_slide_surface.dart';
import 'web_project_picker.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';
import '../../models/pptx_models.dart';
import '../../render/ooxml_geometry.dart';
import '../../platform/font_registry.dart';
import '../../widgets/slide_renderer.dart';
import '../application/presentation_command_bus.dart';
import '../application/presentation_tools.dart';
import '../domain/presentation_document.dart';
import '../domain/dashboard_runtime_bridge.dart';
import '../domain/interactive_activity.dart';
import '../infrastructure/legacy_adapter.dart';
import '../infrastructure/project_store.dart';
import '../domain/animation_cue.dart';
import 'document_player.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';
import 'dart:ui' as ui;
import '../../../core/utils/pptx_quiz_marker.dart';
import '../../../core/utils/pptx_quiz_definition.dart';
import 'agent_panel.dart';
import 'editor_text_field.dart';
import '../infrastructure/write_package.dart';
import '../infrastructure/pptx_document_writer.dart';
import '../infrastructure/pptx_output_validator.dart';
import '../infrastructure/presentation_package.dart';
import '../infrastructure/dashboard_package.dart';
import '../infrastructure/dashboard_core_provider_stub.dart'
    if (dart.library.io) '../infrastructure/dashboard_core_provider.dart';
import 'dashboard_runtime_view.dart';
import '../infrastructure/presentation_window_bridge.dart';
import '../infrastructure/android_presentation_displays.dart';
import '../infrastructure/presentation_payload_file.dart';
import '../infrastructure/public_display_placement.dart';
import '../domain/presentation_session.dart';
import '../../../presentation/controllers/auth_controller.dart';
import '../../../presentation/controllers/professor_controller.dart';
import '../domain/lasecsimul_simulation_gate.dart';

/// First editor increment: in-memory editing over the rich imported model.
class PresentationEditor extends StatefulWidget {
  final PresentationCommandBus bus;
  final PresentationAutosave? autosave;
  final String? loadError;
  final Uint8List? originalPptx;
  final String sourceName;

  /// A new source was opened: the document and, for a PPTX, its bytes.
  final void Function(PresentationDocument document, Uint8List? original)?
      onDocumentOpened;

  /// The file name shown in the title changed (a file was opened).
  final ValueChanged<String>? onSourceNameChanged;
  const PresentationEditor({
    super.key,
    required this.bus,
    this.autosave,
    this.loadError,
    this.originalPptx,
    this.sourceName = 'apresentacao.pptx',
    this.onDocumentOpened,
    this.onSourceNameChanged,
  });
  @override
  State<PresentationEditor> createState() => _PresentationEditorState();
}

class _PresentationEditorState extends State<PresentationEditor> {
  PresentationCommandBus get bus => widget.bus;
  late final tools = PresentationTools(bus,
      originalPptx: widget.originalPptx,
      onRuntimeCommand: _quizRuntimeCommand, onBeforeSourceChanged: () {
    widget.autosave?.flush();
  }, onSourceChanged: (original) {
    if (!mounted) return;
    widget.onDocumentOpened?.call(bus.document, original);
    setState(() {
      _originalPptx = original;
      _sourceName =
          original == null ? 'apresentacao.presentation' : 'apresentacao.pptx';
    });
  });
  late Uint8List? _originalPptx = widget.originalPptx;

  Future<Map<String, Object?>> _quizRuntimeCommand(
      String name, Map<String, Object?> input) async {
    final prof = context.read<ProfessorController>();
    switch (name) {
      case 'presentation.openFile':
      case 'quiz.importXmlFile':
        final previous = bus.document;
        if (name == 'presentation.openFile') {
          await _openFile();
        } else {
          await _importQuizXml();
        }
        final changed = !identical(previous, bus.document);
        return {
          'ok': changed,
          'changed': changed,
          'message': changed
              ? 'Documento atualizado.'
              : 'Nenhuma alteração foi aplicada; confira cancelamento ou erro na interface.'
        };
      case 'presentation.saveFile':
        return _saveFile();
      case 'presentation.startShow':
        if (bus.document.slides.isEmpty) {
          throw StateError(
              'Crie ou abra uma apresentação antes de apresentar.');
        }
        await _play(
            fromStart: input['fromStart'] as bool,
            presenter: input['presenter'] as bool);
        return {'ok': true, 'presentationEnded': true};
      case 'presentation.chooseAudienceDisplay':
        await _chooseAudienceMonitor();
        return {'ok': true, 'selectedDisplayId': _preferredAudienceDisplayId};
      case 'quiz.connectMoodle':
      case 'quiz.editQuestion':
        final slide = bus.document.slides
            .where((s) => s.id == input['slideId'])
            .firstOrNull;
        final layer = _quizLayer(slide);
        if (layer == null || slide == null) {
          throw StateError('Este slide não contém Quiz.');
        }
        bus.selectSlide(slide.id);
        final previous = bus.document;
        if (name == 'quiz.connectMoodle') {
          await _setCurrentQuizMode('moodle');
        } else {
          await _quizDialog(layer);
        }
        return {
          'ok': !identical(previous, bus.document),
          'changed': !identical(previous, bus.document)
        };
      case 'quiz.openSession':
        final slide = bus.document.slides
            .where((s) => s.id == input['slideId'])
            .firstOrNull;
        final layer = _quizLayer(slide);
        if (layer == null) throw StateError('Este slide não contém Quiz.');
        final definition = _definitionFor(layer);
        await prof.activateSlideQuiz(definition);
      case 'quiz.releaseQuestion':
        final index = input['index'] as int;
        if (index < 0 || index >= prof.questions.length) {
          throw RangeError.index(index, prof.questions);
        }
        await prof.releaseQuestion(prof.questions[index]);
      case 'quiz.closeQuestion':
        await prof.stopQuestion();
      case 'quiz.resetSession':
        await prof.resetQuiz();
      case 'quiz.finishSession':
        await prof.finishQuiz();
      case 'quiz.getPendingReviews':
        return {'ok': true, 'answers': await prof.pendingReviews()};
      case 'quiz.gradeAnswer':
        await prof.gradeReview(input['answerId'] as int, input['score'] as int);
      case 'quiz.setStudentPassword':
        final password = (input['password'] as String).trim();
        if (password.length < 6) {
          throw const FormatException('Use ao menos seis caracteres.');
        }
        // A senha é configuração local do professor; nunca vai para o PPTX.
        final auth = context.read<AuthController>();
        await auth
            .saveSettings(auth.settings.copyWith(studentPassword: password));
    }
    return {
      'ok': true,
      'status': prof.quizState.status.name,
      'questionCount': prof.questions.length,
      'currentSlot': prof.quizState.currentSlot,
      'serverUrl': prof.serverUrl,
      'serverRunning': prof.serverRunning,
      'participants': [
        for (final student in prof.students)
          {'id': student.id, 'name': student.name}
      ],
    };
  }

  late String _sourceName = widget.sourceName;
  String? _preferredAudienceDisplayId;
  Offset? _dragStart;
  Set<String>? _dragTargetIds;
  Offset? _pointerStart;
  Offset? _selectionStart;
  Offset? _selectionEnd;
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

  bool get _extendSelection =>
      HardwareKeyboard.instance.isShiftPressed ||
      HardwareKeyboard.instance.isControlPressed;

  Set<String> _selectionForLayer(String id, {bool forceChild = false}) {
    final slide = bus.currentSlide;
    final layer = slide?.layers.where((item) => item.id == id).firstOrNull;
    if (layer == null ||
        forceChild ||
        HardwareKeyboard.instance.isAltPressed ||
        layer.content.groupIds.isEmpty) {
      return {id};
    }
    final outerGroupId = layer.content.groupIds.last;
    return slide!.layers
        .where((item) => item.content.groupIds.contains(outerGroupId))
        .map((item) => item.id)
        .toSet();
  }

  bool _canDragLayer(PresentationLayer layer) {
    if (layer.locked) return false;
    if (HardwareKeyboard.instance.isAltPressed ||
        layer.content.groupIds.isEmpty) {
      return true;
    }
    final members = _selectionForLayer(layer.id);
    return !(bus.currentSlide?.layers
            .any((item) => members.contains(item.id) && item.locked) ??
        false);
  }

  void _selectLayer(String id, {bool forceChild = false}) {
    final ids = bus.selection.toSet();
    final target = _selectionForLayer(id, forceChild: forceChild);
    if (_extendSelection) {
      if (ids.containsAll(target)) {
        ids.removeAll(target);
      } else {
        ids.addAll(target);
      }
    } else {
      ids
        ..clear()
        ..addAll(target);
    }
    _call('element.selectMany', {'elementIds': ids.toList()});
  }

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
                setState(() {
                  _originalPptx = null;
                  _sourceName = 'projeto.json';
                });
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

  /// "Abrindo…" aparece assim que o arquivo é escolhido (no Android o
  /// sistema ainda copia o arquivo antes de entregá-lo ao app).
  bool _openingFile = false;

  void _setOpeningFile(bool value) {
    if (mounted && _openingFile != value) {
      setState(() => _openingFile = value);
    }
  }

  Future<void> _openFile() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['presentation', 'pptx', 'xml', 'json'],
        onFileLoading: (status) =>
            _setOpeningFile(status == FilePickerStatus.picking),
      );
      if (!mounted || file == null) return _setOpeningFile(false);
      _setOpeningFile(true);
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final ext = file.extension?.toLowerCase();
      final result = ext == 'pptx'
          ? await tools.importPptxProgressive(
              bytes,
              origin: CommandOrigin.ui,
              onSkeleton: (skeleton) async {
                // Todos os slides já aparecem, em branco; daqui em diante a
                // barra de progresso mostra os que faltam desenhar.
                _setOpeningFile(false);
                if (mounted) {
                  setState(() {
                    _originalPptx = bytes;
                    _sourceName = file.name;
                  });
                }
                await PresentationFonts.ensureLoaded(skeleton.source);
              },
            )
          : tools.call(
              ext == 'xml'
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
      if (result['code'] == 'cancelled') return;
      if (result['ok'] != true) throw StateError(result['message'] as String);
      if (!mounted) return;
      setState(() {
        _originalPptx = ext == 'pptx' ? bytes : null;
        _sourceName = file.name;
      });
      widget.onSourceNameChanged?.call(file.name);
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
    } finally {
      _setOpeningFile(false);
    }
  }

  Widget _loadingBar() {
    final total = bus.loadingTotal;
    final drawing = bus.isLoading && total > 0;
    return Container(
      color: const Color(0xFFFFF4CE),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            drawing
                ? 'Abrindo apresentação: ${bus.loadingDone} de $total slides '
                    'prontos. Toque num slide para vê-lo primeiro.'
                : 'Abrindo apresentação…',
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 4),
          LinearProgressIndicator(
            value: drawing ? bus.loadingDone / total : null,
          ),
        ],
      ),
    );
  }

  Future<void> _importDashboardPackage() async {
    final slideId = bus.currentSlideId;
    if (slideId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Selecione um slide antes de importar.')),
      );
      return;
    }
    final bytes = await pickWebProject(context);
    if (!mounted || bytes == null) return;
    final currentActivity = bus.document.metadata.activities
        .where((activity) =>
            activity.type == 'dashboard' && activity.slideId == slideId)
        .firstOrNull;
    final result = tools.call(
      'dashboard.import',
      {
        'slideId': slideId,
        'base64': base64Encode(bytes),
        if (currentActivity != null) 'replaceActivityId': currentActivity.id,
      },
      origin: CommandOrigin.ui,
    );
    if (result['ok'] != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(result['message'] as String? ??
                'Falha ao importar dashboard.')),
      );
      return;
    }
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(currentActivity == null
              ? 'Projeto web importado.'
              : 'Dashboard atualizado. A atividade e o vínculo com o slide foram preservados.')),
    );
  }

  InteractiveActivity? _currentDashboardActivity() {
    final slideId = bus.currentSlideId;
    if (slideId == null) return null;
    return bus.document.metadata.activities
        .where((activity) =>
            activity.type == 'dashboard' && activity.slideId == slideId)
        .firstOrNull;
  }

  bool _hasOrphanDashboardPreview() {
    final slideId = bus.currentSlideId;
    return slideId != null &&
        bus.document.orphanDashboardPreviewSlideIds.contains(slideId);
  }

  DashboardPackage? _currentDashboardPackage() {
    final activity = _currentDashboardActivity();
    if (activity == null) return null;
    final hash = activity.data['sha256'];
    final bytes = hash is String ? bus.document.dashboardPackages[hash] : null;
    if (bytes == null) return null;
    try {
      final package = DashboardPackage.decode(bytes);
      if (sha256.convert(bytes).toString() != hash ||
          package.packageId != activity.data['packageId']) {
        return null;
      }
      return package;
    } catch (_) {
      return null;
    }
  }

  Future<void> _showDashboardDetails() async {
    final activity = _currentDashboardActivity();
    if (activity == null) {
      if (!_hasOrphanDashboardPreview()) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Preview copiado sem o pacote Dashboard'),
          content: const Text(
            'O PowerPoint copiou a imagem estática, mas não transferiu os dados do Dashboard armazenados no PPTX original. O preview continua visível, porém este slide não pode executar o conteúdo interativo. Reimporte o pacote original para restaurar a interatividade.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Fechar'),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(dialogContext);
                unawaited(_importDashboardPackage());
              },
              icon: const Icon(Icons.file_open_outlined),
              label: const Text('Reimportar pacote'),
            ),
          ],
        ),
      );
      return;
    }
    final package = _currentDashboardPackage();
    final hash = activity.data['sha256'];
    final webViewAvailable = await DashboardRuntimeView.isRuntimeAvailable();
    final coreAvailable = package?.mode != 'lasecsimul-core' ||
        await DashboardCoreProvider.isRuntimeAvailable();
    final simulationSuspended =
        package != null && LasecSimulSimulationGate.blocksMode(package.mode);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Diagnóstico do Dashboard'),
        content: SizedBox(
          width: 480,
          child: SelectableText([
            'Integridade: ${package == null ? 'inválido ou ausente' : 'válida'}',
            'Pacote: ${package?.name ?? activity.data['packageId'] ?? 'desconhecido'}',
            'Modo: ${package?.mode ?? 'indisponível'}',
            'Versão: ${package?.manifest['version'] ?? 'indisponível'}',
            'SHA-256: ${hash is String ? hash : 'inválido'}',
            'WebView2: ${webViewAvailable ? 'disponível' : 'não encontrado'}',
            'Core LasecSimul: ${simulationSuspended ? 'simulação desativada nesta versão' : package?.mode != 'lasecsimul-core' ? 'não requerido' : coreAvailable ? 'executável encontrado' : 'não encontrado'}',
            'Sandbox: ${package?.allowsWebAssembly == true ? 'WebAssembly (Flutter Web)' : 'estrito'}',
            'Bridge: ${package == null ? 'indisponível' : 'será criado com token de sessão ao executar'}',
            'Atividade: ${activity.id}',
          ].join('\n')),
        ),
        actions: [
          TextButton(
            onPressed: package == null
                ? null
                : () => showDialog<void>(
                      context: context,
                      builder: (context) => Dialog(
                        child: InteractiveViewer(
                          child: Image.memory(package.preview!,
                              fit: BoxFit.contain),
                        ),
                      ),
                    ),
            child: const Text('Abrir preview'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  Future<void> _removeCurrentDashboard() async {
    final activity = _currentDashboardActivity();
    if (activity == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remover Dashboard?'),
        content: const Text(
            'O Dashboard e seu preview serão removidos deste slide. Pacotes ainda usados por outros slides serão preservados.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Remover')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final result = tools.call('activity.remove', {'activityId': activity.id},
        origin: CommandOrigin.ui);
    if (result['ok'] != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(result['message'] as String? ??
                'Não foi possível remover o Dashboard.')),
      );
      return;
    }
    setState(() {});
  }

  Future<void> _studentPasswordDialog() async {
    final auth = context.read<AuthController>();
    final password = TextEditingController(text: auth.settings.studentPassword);
    var error = '';
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Senha dos alunos'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'A senha fica salva somente neste computador e não é gravada '
                  'no arquivo PPTX. A senha inicial é 123456. Para manter a '
                  'senha atual, feche este diálogo sem salvar.',
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: password,
                  autofocus: true,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Senha compartilhada',
                    prefixIcon: Icon(Icons.lock_outline),
                  ),
                ),
                if (error.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(error,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () async {
                final value = password.text.trim();
                if (value.length < 6) {
                  setDialogState(() => error = 'Use ao menos 6 caracteres.');
                  return;
                }
                // Salva somente neste computador; o deck não recebe a senha.
                await auth.saveSettings(
                    auth.settings.copyWith(studentPassword: value));
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Senha dos alunos salva.')),
                  );
                }
              },
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    password.dispose();
  }

  Future<void> _insertImage() async {
    final slideId = bus.currentSlideId;
    if (slideId == null) return;
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
      );
      if (!mounted || file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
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

  Future<void> _replaceImage(PresentationLayer layer) async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
      );
      if (!mounted || file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      _call('image.replace', {
        ..._target(layer),
        'base64': base64Encode(bytes),
        'mimeType': file.extension == 'png'
            ? 'image/png'
            : file.extension == 'webp'
                ? 'image/webp'
                : 'image/jpeg',
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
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

  Future<void> _chooseTransition() async {
    final source = bus.currentSlide?.source;
    if (source == null) return;
    var type = source.transitionType;
    var advanceOnClick = source.advanceOnClick;
    final duration = TextEditingController(text: '${source.transitionMs}');
    final advanceAfter =
        TextEditingController(text: '${source.advanceAfterMs}');
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Transição do slide'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: 'Efeito'),
                  items: const [
                    DropdownMenuItem(value: 'none', child: Text('Nenhuma')),
                    DropdownMenuItem(value: 'fade', child: Text('Dissolver')),
                    DropdownMenuItem(value: 'wipe', child: Text('Revelar')),
                    DropdownMenuItem(value: 'push', child: Text('Empurrar')),
                  ],
                  onChanged: (value) {
                    if (value != null) update(() => type = value);
                  },
                ),
                TextField(
                  controller: duration,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Duração (ms)'),
                ),
                SwitchListTile(
                  title: const Text('Avançar ao clicar'),
                  value: advanceOnClick,
                  onChanged: (value) => update(() => advanceOnClick = value),
                ),
                TextField(
                  controller: advanceAfter,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'Avançar automaticamente após (ms)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar')),
            FilledButton(
              onPressed: () {
                final result = tools.call(
                  'slide.setTransition',
                  {
                    'slideId': bus.currentSlideId,
                    'type': type,
                    'durationMs': int.tryParse(duration.text),
                    'advanceOnClick': advanceOnClick,
                    'advanceAfterMs': int.tryParse(advanceAfter.text),
                  },
                  origin: CommandOrigin.ui,
                );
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
      ),
    );
    duration.dispose();
    advanceAfter.dispose();
  }

  /// A file path when the picker saved to disk, else the content URI
  /// (Android storage access framework).
  static String _displayPath(Uri saved) =>
      saved.scheme == 'file' ? saved.toFilePath() : saved.toString();

  Future<Map<String, Object?>> _saveFile() async {
    try {
      final original = _originalPptx;
      if (original != null) {
        final bytes = PptxDocumentWriter().write(
          original: original,
          document: bus.document,
        );
        PptxOutputValidator().validate(
          bytes,
          expectedSlides: bus.document.slides.length,
        );
        final name = _sourceName.toLowerCase().endsWith('.pptx')
            ? _sourceName
            : '$_sourceName.pptx';
        // file_picker writes the bytes itself (a download on the web).
        final saved = await FilePicker.saveFile(
          dialogTitle: 'Salvar PowerPoint editado',
          fileName: name,
          mimeType: 'application/vnd.openxmlformats-officedocument.'
              'presentationml.presentation',
          allowedExtensions: const ['pptx'],
          bytes: bytes,
        );
        if (kIsWeb) return {'ok': true, 'downloadRequested': true};
        if (saved == null) return {'ok': false, 'cancelled': true};
        return {'ok': true, 'path': _displayPath(saved)};
      }
      final result = tools.call('export.package', {}, origin: CommandOrigin.ui);
      final bytes = base64Decode(result['base64'] as String);
      if (kIsWeb) {
        await writePackageFile('apresentacao.presentation', bytes);
        return {'ok': true, 'downloadRequested': true};
      }
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Salvar apresentação',
        fileName: 'apresentacao.presentation',
        allowedExtensions: ['presentation'],
        bytes: bytes,
      );
      if (saved == null) return {'ok': false, 'cancelled': true};
      return {'ok': true, 'path': _displayPath(saved)};
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Falha ao salvar: $e')));
      }
      return {'ok': false, 'message': 'Falha ao salvar: $e'};
    }
  }

  Widget _animationRow(AnimationCue cue, int index) => ListTile(
        key: ValueKey('animation-${cue.id}'),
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
            ReorderableDragStartListener(
              index: index,
              child: const Tooltip(
                message: 'Arrastar para mudar a ordem',
                child: Padding(
                  padding: EdgeInsets.all(8),
                  child: Icon(Icons.drag_handle),
                ),
              ),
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
                if (_originalPptx != null && existing?.timingId != null)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text(
                      'Animação importada: atraso e objeto alvo podem ser '
                      'alterados no PPTX. Duração pode ser alterada para '
                      'esmaecimento. A ordem de grupos simples também pode '
                      'ser alterada. Trocar efeito ou gatilho ainda não é '
                      'compatível.',
                    ),
                  ),
                if (_originalPptx != null &&
                    existing?.timingId == null &&
                    (trigger != AnimationTrigger.onClick ||
                        !const {
                          AnimationEffect.appear,
                          AnimationEffect.disappear,
                          AnimationEffect.fadeIn,
                          AnimationEffect.fadeOut,
                        }.contains(effect)))
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text(
                      'Para exportar em PPTX, use aparecer, desaparecer '
                      'ou esmaecer com acionamento por clique.',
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
    final next = await editQuizQuestionBank(context, _definitionFor(layer));
    if (next == null || !mounted) return;
    _saveQuizDefinition(layer, next);
  }

  Future<void> _openQuizSettings() async {
    final layer = _quizLayer(bus.currentSlide);
    if (layer == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:
            Text('Use "Inserir Slide de Quiz" nesta aba para criar um Quiz.'),
      ));
      return;
    }
    await _quizDialog(layer);
  }

  PresentationLayer? _quizLayer(PresentationSlide? slide) {
    if (slide == null) return null;
    return slide.layers
        .where((layer) => _quizLayerForLayer(layer) != null)
        .firstOrNull;
  }

  PptxQuizMarker? _quizLayerForLayer(PresentationLayer layer) {
    final description = switch (layer.content) {
      ShapeElement(:final altText) => altText,
      ImageElement(:final altText) => altText,
      _ => null,
    };
    return PptxQuizMarker.parse(description ?? '');
  }

  Future<void> _insertQuizSlide() async {
    final index =
        _currentIndex < 0 ? bus.document.slides.length : _currentIndex + 1;
    const definition = PptxQuizDefinition();
    final result = tools.call(
        'quiz.insert', {'marker': definition.toMarker(), 'index': index},
        origin: CommandOrigin.ui);
    if (result['ok'] != true) return;
    bus.selectSlide(bus.document.slides[index].id);
  }

  int get _insertionIndex =>
      _currentIndex < 0 ? bus.document.slides.length : _currentIndex + 1;

  Future<void> _insertPythonSlide() async {
    final result = tools.call('python.insert', {'index': _insertionIndex},
        origin: CommandOrigin.ui);
    if (result['ok'] == true) bus.selectSlide(result['slideId'] as String);
  }

  Future<void> _insertWebSlide() async {
    final bytes = await pickWebProject(context);
    if (!mounted || bytes == null) return;
    final result = tools.call('dashboard.insert',
        {'index': _insertionIndex, 'base64': base64Encode(bytes)},
        origin: CommandOrigin.ui);
    if (result['ok'] == true) {
      bus.selectSlide(result['slideId'] as String);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Não foi possível inserir o projeto: ${result['error'] ?? result}')));
    }
  }

  Future<void> _importQuizXml() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['xml'],
    );
    if (picked == null || !mounted) return;
    final bytes = await picked.readAsBytes();
    if (!mounted) return;
    try {
      final index =
          _currentIndex < 0 ? bus.document.slides.length : _currentIndex + 1;
      final result = tools.call(
          'quiz.importXml', {'xml': utf8.decode(bytes), 'index': index},
          origin: CommandOrigin.ui);
      if (result['ok'] != true) throw FormatException('${result['message']}');
      bus.selectSlide(bus.document.slides[index].id);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  Future<void> _setCurrentQuizMode(String mode) async {
    final layer = _quizLayer(bus.currentSlide);
    if (layer == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Insira um Slide de Quiz antes de escolher o modo.'),
      ));
      return;
    }
    if (mode == 'moodle') {
      final connection = await _connectMoodleDialog(layer);
      if (connection == null || !mounted) return;
      final definition = _definitionFor(layer).copyWith(
        mode: 'moodle',
        moodleBaseUrl: connection.baseUrl,
        moodleCourseId: connection.courseId,
        moodleQuizId: connection.quizId,
        question: connection.quizName,
      );
      _saveQuizDefinition(layer, definition);
      return;
    }
    _saveQuizDefinition(layer, _definitionFor(layer).copyWith(mode: 'local'));
  }

  PptxQuizDefinition _definitionFor(PresentationLayer layer) {
    final description = switch (layer.content) {
      ShapeElement(:final altText) => altText,
      ImageElement(:final altText) => altText,
      _ => '',
    };
    return PptxQuizDefinition.fromMarker(description);
  }

  void _saveQuizDefinition(
    PresentationLayer layer,
    PptxQuizDefinition definition,
  ) {
    final description = switch (layer.content) {
      ShapeElement(:final altText) => altText ?? '',
      ImageElement(:final altText) => altText ?? '',
      _ => '',
    };
    _call('element.setQuizMarker', {
      ..._target(layer),
      'marker': definition.toMarker(existingDescription: description),
    });
  }

  Future<({String baseUrl, int courseId, int quizId, String quizName})?>
      _connectMoodleDialog(PresentationLayer layer) =>
          connectQuizMoodle(context, _definitionFor(layer));

  // ── Layout no estilo PowerPoint ───────────────────────────────────────────

  static const _accent = Color(0xFFC43E1C);
  static const _workspace = Color(0xFFE6E6E6);
  int _ribbonTab = 1;
  bool _showNotes = true;
  bool _showSidePane = true;
  bool _thumbsCollapsed = false;
  int _sideTab = 0;

  /// Faixa fina na borda de um painel lateral com um botão de recolher /
  /// expandir. A faixa inteira é clicável para ser fácil de tocar no celular.
  Widget _collapseHandle({
    required bool pointLeft,
    required String tooltip,
    required VoidCallback onTap,
  }) =>
      Material(
        color: const Color(0xFFF3F3F3),
        child: Tooltip(
          message: tooltip,
          child: InkWell(
            onTap: onTap,
            child: Container(
              width: 18,
              decoration: const BoxDecoration(
                border: Border.symmetric(
                  vertical: BorderSide(color: Color(0xFFD6D6D6)),
                ),
              ),
              alignment: Alignment.center,
              child: Icon(
                pointLeft ? Icons.chevron_left : Icons.chevron_right,
                size: 18,
                color: Colors.black54,
              ),
            ),
          ),
        ),
      );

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

  /// Starts the slideshow; a failure is reported instead of a silent tap.
  Future<void> _play({required bool fromStart, bool presenter = false}) async {
    if (bus.isLoading) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Aguarde a apresentação terminar de abrir.'),
      ));
      return;
    }
    try {
      await _startPresentation(fromStart: fromStart, presenter: presenter);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Não foi possível iniciar a apresentação: $error'),
      ));
    }
  }

  Future<void> _startPresentation(
      {required bool fromStart, bool presenter = false}) async {
    if (bus.document.slides.isEmpty) return;
    final quizServerUrl = context.read<ProfessorController>().serverUrl;
    final session = PresentationSession(
      bus.document,
      initialSlide: fromStart ? 0 : math.max(0, _currentIndex),
    );
    final dashboardCommands = DashboardPresentationCommandBus();
    late final PresentationWindowBridge bridge;
    bridge = PresentationWindowBridge(session, onClose: () async {
      if (mounted) await Navigator.of(context).maybePop();
    }, onDashboardCommand: dashboardCommands.dispatch);
    await bridge.attach();
    var publicOpened = false;
    String? androidPayload;
    if (_isAndroidHost) {
      try {
        final displays = await AndroidPresentationDisplays.list();
        if (displays.isNotEmpty) {
          final display = displays
                  .where((d) => d.id == _preferredAudienceDisplayId)
                  .firstOrNull ??
              displays.first;
          androidPayload = await writePresentationPayload(
              PresentationPackage().encode(bus.document));
          await AndroidPresentationDisplays.open(
            displayId: display.id,
            arguments: {
              'presentationPath': androidPayload,
              'quizServerUrl': quizServerUrl,
            },
          );
          publicOpened = true;
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Não foi possível abrir a tela externa: $error'),
          ));
        }
      }
    } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      try {
        final displays = await screenRetriever.getAllDisplays();
        if (displays.length > 1) {
          final primary = await screenRetriever.getPrimaryDisplay();
          final placement = choosePublicDisplay(
            displays,
            primary,
            _preferredAudienceDisplayId ?? '',
          );
          final presentationId =
              'presentation-window-v1-${DateTime.now().microsecondsSinceEpoch}';
          final payload =
              base64Encode(PresentationPackage().encode(bus.document));
          await LocalPresentationProjectStore(presentationId).write(payload);
          await PresentationWindowBridge.openPublicWindow(
            presentationId: presentationId,
            displayId: placement.displayId,
            displayBounds: placement.bounds,
            quizServerUrl: quizServerUrl,
          );
          publicOpened = true;
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'N\u00e3o foi poss\u00edvel abrir a tela p\u00fablica: $error',
              ),
            ),
          );
        }
      }
    }
    if (!mounted) {
      await bridge.closePeer();
      await bridge.detach();
      if (androidPayload != null) await _closeAndroidAudience(androidPayload);
      session.dispose();
      return;
    }
    bool? initialFullScreen;
    // The desktop window follows the presenter role; a tablet stays as is.
    final windowFollowsRole = publicOpened &&
        !kIsWeb &&
        defaultTargetPlatform != TargetPlatform.android;
    if (windowFollowsRole) {
      try {
        initialFullScreen = await windowManager.isFullScreen();
      } catch (_) {
        initialFullScreen = false;
      }
    }
    var lastRole = session.presenterOnPublic;
    Future<void> pendingWindowChange = Future<void>.value();
    void syncMainWindowRole() {
      final role = session.presenterOnPublic;
      if (role == lastRole) return;
      lastRole = role;
      pendingWindowChange = pendingWindowChange.then((_) async {
        try {
          await windowManager.setFullScreen(role ? true : initialFullScreen!);
        } catch (_) {
          // Keep navigation usable if Windows changes display topology here.
        }
      });
    }

    if (windowFollowsRole) session.addListener(syncMainWindowRole);
    if (_isAndroidHost) await _enterTouchPresentation();
    try {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DocumentPlayer(
            document: bus.document,
            onQuizChanged: (slideId, definition) {
              final slide =
                  bus.document.slides.where((s) => s.id == slideId).firstOrNull;
              final layer = _quizLayer(slide);
              if (layer == null) return;
              final existing = switch (layer.content) {
                ShapeElement(:final altText) => altText,
                ImageElement(:final altText) => altText,
                _ => null,
              };
              tools.call(
                  'quiz.configure',
                  {
                    'slideId': slideId,
                    'marker':
                        definition.toMarker(existingDescription: existing),
                  },
                  origin: CommandOrigin.ui);
            },
            onPythonActivityChanged: (activityId, slideId, code) {
              final activity = bus.document.metadata.activities
                  .where((item) => item.id == activityId)
                  .firstOrNull;
              if (activity == null || activity.slideId != slideId) return;
              tools.call(
                'activity.upsert',
                {
                  'activityId': activity.id,
                  'slideId': activity.slideId,
                  'type': activity.type,
                  'schemaVersion': activity.schemaVersion,
                  'data': {...activity.data, 'code': code},
                },
                origin: CommandOrigin.ui,
              );
            },
            initialSlide: fromStart ? 0 : math.max(0, _currentIndex),
            presenterMode: publicOpened || presenter,
            pairedWindow: publicOpened,
            session: session,
            dashboardCommandBus: dashboardCommands,
            onDashboardCommand: publicOpened
                ? (command) => bridge.sendDashboardCommand(command)
                : null,
          ),
        ),
      );
    } finally {
      if (_isAndroidHost) await _leaveTouchPresentation();
      if (windowFollowsRole) {
        session.removeListener(syncMainWindowRole);
        await pendingWindowChange;
        try {
          await windowManager.setFullScreen(initialFullScreen!);
        } catch (_) {
          // Closing the presentation still releases the peer window/session.
        }
      }
      try {
        await bridge.closePeer();
        await bridge.detach();
        if (androidPayload != null) {
          await _closeAndroidAudience(androidPayload);
        }
      } finally {
        session.dispose();
      }
    }
  }

  static bool get _isAndroidHost =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> _closeAndroidAudience(String payloadPath) async {
    try {
      await AndroidPresentationDisplays.close();
    } catch (_) {
      // The external display may already be gone.
    }
    await deletePresentationPayload(payloadPath);
  }

  /// A tablet presents in landscape without the system bars.
  static Future<void> _enterTouchPresentation() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  static Future<void> _leaveTouchPresentation() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations(const []);
  }

  Future<void> _chooseAudienceMonitor() async {
    if (_isAndroidHost) return _chooseAndroidAudienceDisplay();
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    try {
      final displays = await screenRetriever.getAllDisplays();
      final primary = await screenRetriever.getPrimaryDisplay();
      final secondary = displays.where((d) => d.id != primary.id).toList();
      if (!mounted) return;
      if (secondary.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Conecte um segundo monitor ou projetor.'),
        ));
        return;
      }
      final selected = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Monitor para a apresentação pública'),
          children: [
            for (var i = 0; i < secondary.length; i++)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, secondary[i].id),
                child: Text(
                  '${secondary[i].name ?? 'Monitor ${i + 2}'} · '
                  '${secondary[i].size.width.round()} × '
                  '${secondary[i].size.height.round()} · '
                  '${secondary[i].scaleFactor ?? 1}×',
                ),
              ),
          ],
        ),
      );
      if (mounted && selected != null) {
        setState(() => _preferredAudienceDisplayId = selected);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Não foi possível listar as telas: $error')),
        );
      }
    }
  }

  Future<void> _chooseAndroidAudienceDisplay() async {
    try {
      final displays = await AndroidPresentationDisplays.list();
      if (!mounted) return;
      if (displays.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Conecte um projetor ou monitor (HDMI, USB-C ou '
              'tela sem fio) ao tablet.'),
        ));
        return;
      }
      final selected = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Tela para a apresentação pública'),
          children: [
            for (final display in displays)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, display.id),
                child: Text(display.label),
              ),
          ],
        ),
      );
      if (mounted && selected != null) {
        setState(() => _preferredAudienceDisplayId = selected);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Não foi possível listar as telas: $error')),
        );
      }
    }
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

  void _insertConnector(String kind,
          {String startArrow = 'none', String endArrow = 'none'}) =>
      _call('connector.create', {
        'slideId': bus.currentSlideId,
        'kind': kind,
        'color': '#4472C4',
        'widthPt': 2,
        'dash': 'solid',
        'startArrow': startArrow,
        'endArrow': endArrow,
        'x': 160,
        'y': 160,
        'width': 320,
        'height': 160,
      });

  void _insertShape(String geometry) {
    final connector = switch (geometry) {
      'line' => 'line',
      'straightConnector1' => 'straight',
      'bentConnector3' => 'bent',
      'curvedConnector3' => 'curved',
      _ => null,
    };
    if (connector != null) {
      _insertConnector(connector);
      return;
    }
    _call('shape.create', {
      'slideId': bus.currentSlideId,
      'geometry': geometry,
      'color': '#4472C4',
      'x': 160,
      'y': 160,
      'width': 320,
      'height': 180,
    });
  }

  Future<void> _insertTable() async {
    var rowCount = 3;
    var columnCount = 3;
    final size = await showDialog<(int, int)>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Inserir tabela'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              initialValue: '3',
              onChanged: (value) => rowCount = int.tryParse(value) ?? 0,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Linhas (1 a 30)'),
            ),
            TextFormField(
              initialValue: '3',
              onChanged: (value) => columnCount = int.tryParse(value) ?? 0,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Colunas (1 a 30)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (rowCount < 1 ||
                  rowCount > 30 ||
                  columnCount < 1 ||
                  columnCount > 30) {
                return;
              }
              Navigator.pop(dialogContext, (rowCount, columnCount));
            },
            child: const Text('Inserir'),
          ),
        ],
      ),
    );
    if (!mounted || size == null) return;
    _call('table.create', {
      'slideId': bus.currentSlideId,
      'rows': size.$1,
      'columns': size.$2,
      'x': 160,
      'y': 160,
      'width': 480,
      'height': 240,
    });
  }

  Future<void> _chooseShape() async {
    var filter = '';
    const labels = <String, String>{
      'rect': 'Retângulo',
      'roundRect': 'Retângulo arredondado',
      'ellipse': 'Elipse',
      'triangle': 'Triângulo',
      'rtTriangle': 'Triângulo retângulo',
      'diamond': 'Losango',
      'pentagon': 'Pentágono',
      'hexagon': 'Hexágono',
      'star5': 'Estrela de 5 pontas',
      'star6': 'Estrela de 6 pontas',
      'rightArrow': 'Seta para direita',
      'leftArrow': 'Seta para esquerda',
      'leftRightArrow': 'Seta dupla',
      'chevron': 'Divisa',
      'heart': 'Coração',
      'cloud': 'Nuvem',
      'flowChartProcess': 'Fluxograma: processo',
      'flowChartDecision': 'Fluxograma: decisão',
    };
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) {
          final names = OoxmlGeometry.presetNames.where((name) {
            final query = filter.toLowerCase();
            return name.toLowerCase().contains(query) ||
                (labels[name]?.toLowerCase().contains(query) ?? false);
          }).toList();
          return AlertDialog(
            title: const Text('Inserir forma'),
            content: SizedBox(
              width: 460,
              height: 470,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      labelText: 'Buscar forma',
                    ),
                    onChanged: (value) => refresh(() => filter = value),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: names.length,
                      itemBuilder: (context, index) {
                        final name = names[index];
                        return ListTile(
                          dense: true,
                          title: Text(labels[name] ?? name),
                          subtitle:
                              labels.containsKey(name) ? Text(name) : null,
                          onTap: () => Navigator.pop(context, name),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar'),
              ),
            ],
          );
        },
      ),
    );
    if (choice != null && mounted) _insertShape(choice);
  }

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
              const SingleActivator(LogicalKeyboardKey.keyC, control: true):
                  () {
                if (!_editingText) _call('element.copySelection');
              },
              const SingleActivator(LogicalKeyboardKey.keyX, control: true):
                  () {
                if (!_editingText) _call('element.cutSelection');
              },
              const SingleActivator(LogicalKeyboardKey.keyV, control: true):
                  () {
                if (!_editingText) _call('element.pasteSelection');
              },
              const SingleActivator(LogicalKeyboardKey.keyG, control: true):
                  () {
                if (!_editingText && bus.selection.length >= 2) {
                  _call('element.groupSelection');
                }
              },
              const SingleActivator(LogicalKeyboardKey.keyG,
                  control: true, shift: true): () {
                if (!_editingText &&
                    _selectedLayer?.content.groupIds.isNotEmpty == true) {
                  _call('element.ungroupSelection');
                }
              },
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
                // No Android (edge-to-edge) a barra de título ficava sob a
                // barra de status do sistema, que engolia os toques no botão
                // de apresentar. A faixa do sistema fica na cor da barra.
                backgroundColor: _accent,
                body: SafeArea(
                  bottom: false,
                  child: ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: SafeArea(
                      top: false,
                      child: Column(
                        children: [
                          _titleBar(),
                          if (_openingFile || bus.isLoading) _loadingBar(),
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
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (!_thumbsCollapsed)
                                      SizedBox(
                                        width: constraints.maxWidth < 800
                                            ? 130
                                            : 210,
                                        child: _thumbnails(),
                                      ),
                                    _collapseHandle(
                                      pointLeft: !_thumbsCollapsed,
                                      tooltip: _thumbsCollapsed
                                          ? 'Mostrar miniaturas'
                                          : 'Ocultar miniaturas',
                                      onTap: () => setState(() =>
                                          _thumbsCollapsed = !_thumbsCollapsed),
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
                                          if (_showNotes &&
                                              bus.currentSlide != null)
                                            _notesPane(),
                                        ],
                                      ),
                                    ),
                                    if (_showSidePane &&
                                        (wide || bus.selection.isNotEmpty)) ...[
                                      _collapseHandle(
                                        pointLeft: false,
                                        tooltip: 'Ocultar painel',
                                        onTap: () => setState(
                                            () => _showSidePane = false),
                                      ),
                                      SizedBox(
                                        width: wide ? 330 : 290,
                                        child: _sidePane(),
                                      ),
                                    ] else if (!_showSidePane)
                                      _collapseHandle(
                                        pointLeft: true,
                                        tooltip: 'Mostrar painel',
                                        onTap: () => setState(
                                            () => _showSidePane = true),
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
            // O editor costuma ser a tela raiz: voltar dali só deixava uma
            // tela preta. A seta aparece apenas quando há para onde voltar.
            if (Navigator.of(context).canPop())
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
                '$_sourceName - LasecSlideFlow',
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
      );

  static const _tabs = [
    'Arquivo',
    'P\u00e1gina Inicial',
    'Inserir',
    'Desenhar',
    'Design',
    'Transi\u00e7\u00f5es',
    'Anima\u00e7\u00f5es',
    'Apresenta\u00e7\u00e3o de Slides',
    'Registro',
    'Revis\u00e3o',
    'Exibir',
    'LasecFlow',
    'Dashboard',
    'Ajuda',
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
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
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
                                    bottom:
                                        BorderSide(color: _accent, width: 3),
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
              _originalPptx == null ? 'Salvar pacote' : 'Salvar .pptx',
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
            _RibbonButton(
              bus.currentSlide?.source.hidden == true
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              bus.currentSlide?.source.hidden == true
                  ? 'Mostrar Slide'
                  : 'Ocultar Slide',
              hasSlide
                  ? () => _call('slide.setHidden', {
                        'slideId': bus.currentSlideId,
                        'hidden': !(bus.currentSlide?.source.hidden ?? false),
                      })
                  : null,
            ),
          ]),
          _RibbonGroup('Imagens', [
            _RibbonButton(
                Icons.image_outlined, 'Imagem', hasSlide ? _insertImage : null),
          ]),
          _RibbonGroup('Tabelas', [
            _RibbonButton(Icons.table_chart_outlined, 'Tabela',
                hasSlide ? _insertTable : null),
          ]),
          _RibbonGroup('Ilustrações', [
            _RibbonButton(Icons.crop_square, 'Retângulo',
                hasSlide ? () => _insertShape('rect') : null),
            _RibbonButton(Icons.rounded_corner, 'Arredondado',
                hasSlide ? () => _insertShape('roundRect') : null),
            _RibbonButton(Icons.circle_outlined, 'Elipse',
                hasSlide ? () => _insertShape('ellipse') : null),
            _RibbonButton(Icons.category_outlined, 'Mais Formas',
                hasSlide ? _chooseShape : null),
          ]),
          _RibbonGroup('Linhas e conectores', [
            _RibbonButton(Icons.horizontal_rule, 'Linha',
                hasSlide ? () => _insertConnector('line') : null),
            _RibbonButton(
                Icons.trending_flat,
                'Seta',
                hasSlide
                    ? () => _insertConnector('line', endArrow: 'triangle')
                    : null),
            _RibbonButton(
                Icons.compare_arrows,
                'Seta dupla',
                hasSlide
                    ? () => _insertConnector('line',
                        startArrow: 'triangle', endArrow: 'triangle')
                    : null),
            _RibbonButton(Icons.polyline, 'Angular',
                hasSlide ? () => _insertConnector('bent') : null),
            _RibbonButton(Icons.multiline_chart, 'Curvo',
                hasSlide ? () => _insertConnector('curved') : null),
          ]),
          _RibbonGroup('Texto', [
            _RibbonButton(Icons.text_fields, 'Caixa de Texto',
                hasSlide ? _insertText : null),
          ]),
        ];
      case 3:
        return [
          _RibbonGroup('Desenho', [
            _RibbonButton(
                Icons.crop_square, 'Forma', hasSlide ? _chooseShape : null),
            _RibbonButton(Icons.horizontal_rule, 'Linha',
                hasSlide ? () => _insertConnector('line') : null),
          ]),
        ];
      case 4:
        return [
          _RibbonGroup('Personalizar', [
            _RibbonButton(Icons.format_color_fill, 'Formatar Plano de Fundo',
                hasSlide ? _chooseBackground : null),
            _RibbonButton(Icons.animation, 'Transição',
                hasSlide ? _chooseTransition : null),
          ]),
        ];
      case 5:
        return [
          _RibbonGroup('Transição para este slide', [
            _RibbonButton(Icons.animation, 'Opções de Transição',
                hasSlide ? _chooseTransition : null),
          ]),
        ];
      case 6:
        return [
          _RibbonGroup('Animações', [
            _RibbonButton(Icons.animation, 'Abrir painel de Animações', () {
              setState(() {
                _showSidePane = true;
                _sideTab = 2;
              });
            }),
          ]),
        ];
      case 7:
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
            _RibbonButton(Icons.monitor_outlined, 'Escolher projetor',
                _chooseAudienceMonitor),
          ]),
        ];
      case 8:
        return [
          _RibbonGroup('Registro', [
            _RibbonButton(
                Icons.fiber_manual_record, 'Gravar apresenta??o', null),
            _RibbonButton(
                Icons.play_circle_outline, 'Reproduzir grava??o', null),
          ]),
        ];
      case 9:
        return [
          _RibbonGroup('Revisão', [
            _RibbonButton(Icons.notes_outlined, 'Anotações do apresentador',
                () => setState(() => _showNotes = !_showNotes)),
          ]),
        ];
      case 10:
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
      case 11:
        return [
          _RibbonGroup('Slides de Quiz', [
            _RibbonButton(
                Icons.add_to_queue_rounded, 'Inserir Quiz', _insertQuizSlide),
            _RibbonButton(Icons.file_open_outlined, 'Importar questões XML',
                _importQuizXml),
            _RibbonButton(
              Icons.edit_note_rounded,
              'Configurar Quiz',
              hasSlide && _quizLayer(bus.currentSlide) != null
                  ? _openQuizSettings
                  : null,
            ),
          ]),
          _RibbonGroup('Slides interativos', [
            _RibbonButton(
                Icons.terminal_rounded, 'Inserir Python', _insertPythonSlide,
                tooltip:
                    'Insere um slide com editor de código Python e resultado. A execução usa o Python instalado neste computador e pede confirmação a cada vez.'),
            _RibbonButton(
                Icons.web_rounded, 'Inserir projeto web', _insertWebSlide,
                tooltip:
                    'Insere um slide com um projeto HTML/JS/CSS ou Flutter Web (WASM): escolha o index.html do projeto (ou o build/web do Flutter), um .zip ou um .lazecdashboard. O projeto vai para dentro do arquivo e roda offline, em sandbox.'),
          ]),
          _RibbonGroup('Acesso dos alunos', [
            _RibbonButton(Icons.password_rounded, 'Senha dos alunos',
                _studentPasswordDialog),
          ]),
          _RibbonGroup('Origem das questões', [
            _RibbonButton(
              Icons.computer_rounded,
              'Local',
              hasSlide && _quizLayer(bus.currentSlide) != null
                  ? () => _setCurrentQuizMode('local')
                  : null,
            ),
            _RibbonButton(
              Icons.cloud_outlined,
              'Moodle / Remoto',
              hasSlide && _quizLayer(bus.currentSlide) != null
                  ? () => _setCurrentQuizMode('moodle')
                  : null,
            ),
          ]),
        ];
      case 12:
        final hasDashboard = _currentDashboardActivity() != null;
        final hasOrphanPreview = !hasDashboard && _hasOrphanDashboardPreview();
        return [
          _RibbonGroup('Visualização e execução', [
            _RibbonButton(
              Icons.play_arrow,
              'Executar no player',
              hasDashboard && hasSlide ? () => _play(fromStart: false) : null,
              tooltip:
                  'Abre o player no slide selecionado. A execução do Core ainda exige confirmação explícita.',
            ),
            _RibbonButton(
              Icons.file_open_outlined,
              hasDashboard
                  ? 'Atualizar pacote'
                  : hasOrphanPreview
                      ? 'Reimportar pacote'
                      : 'Importar pacote web',
              hasSlide ? _importDashboardPackage : null,
              tooltip:
                  'Importe um .lazecdashboard (HTML/JS/CSS ou Flutter Web WASM, gerado por tool/pack_dashboard.dart). O pacote fica armazenado dentro do PPTX e roda offline, em sandbox. Para atualizar, gere o pacote de novo e reimporte.',
            ),
            _RibbonButton(
              Icons.info_outline,
              'Integridade e preview',
              hasDashboard || hasOrphanPreview ? _showDashboardDetails : null,
              tooltip: hasOrphanPreview
                  ? 'A cópia do PowerPoint preservou o preview, mas não transferiu os dados internos do Dashboard. Reimporte o pacote original para executar.'
                  : 'Verifica hash e estrutura e abre a imagem de preview.',
            ),
            _RibbonButton(
              Icons.delete_outline,
              'Remover Dashboard',
              hasDashboard ? _removeCurrentDashboard : null,
            ),
          ]),
        ];
      case 13:
        return [
          _RibbonGroup('Ajuda', [
            _RibbonButton(Icons.help_outline, 'Sobre o Editor', () {
              showAboutDialog(
                context: context,
                applicationName: 'LasecSlideFlow',
                applicationVersion: 'PowerPoint Editor',
              );
            }),
          ]),
        ];
      default:
        return [
          _RibbonGroup('Ãrea de Transferência', [
            _RibbonButton(
                Icons.copy_outlined,
                'Copiar',
                bus.selection.isEmpty
                    ? null
                    : () => _call('element.copySelection')),
            _RibbonButton(
                Icons.content_cut,
                'Recortar',
                bus.selection.isEmpty
                    ? null
                    : () => _call('element.cutSelection')),
            _RibbonButton(Icons.content_paste, 'Colar',
                () => _call('element.pasteSelection')),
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
            _RibbonButton(
                Icons.crop_square, 'Forma', hasSlide ? _chooseShape : null),
            _RibbonButton(
                Icons.trending_flat,
                'Seta',
                hasSlide
                    ? () => _insertConnector('line', endArrow: 'triangle')
                    : null),
            _RibbonButton(
                Icons.image_outlined, 'Imagem', hasSlide ? _insertImage : null),
          ]),
          _RibbonGroup('Organizar', [
            _RibbonButton(
                Icons.group_work_outlined,
                'Agrupar',
                bus.selection.length >= 2
                    ? () => _call('element.groupSelection')
                    : null),
            _RibbonButton(
                Icons.workspaces_outline,
                'Desagrupar',
                _selectedLayer?.content.groupIds.isNotEmpty == true
                    ? () => _call('element.ungroupSelection')
                    : null),
            _RibbonButton(
              Icons.flip_to_front,
              'Trazer para Frente',
              bus.selection.isEmpty
                  ? null
                  : () => _call('element.changeLayer', {
                        ..._target(_selectedLayer!),
                        'index': bus.currentSlide!.layers.length - 1,
                      }),
            ),
            _RibbonButton(
              Icons.flip_to_back,
              'Enviar para Trás',
              bus.selection.isEmpty
                  ? null
                  : () => _call('element.changeLayer', {
                        ..._target(_selectedLayer!),
                        'index': 0,
                      }),
            ),
            PopupMenuButton<String>(
              enabled: bus.selection.length >= 2,
              tooltip: 'Alinhar objetos selecionados',
              onSelected: (mode) =>
                  _call('element.alignSelection', {'mode': mode}),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'left', child: Text('Alinhar à esquerda')),
                PopupMenuItem(
                    value: 'center', child: Text('Centralizar na horizontal')),
                PopupMenuItem(
                    value: 'right', child: Text('Alinhar Ã  direita')),
                PopupMenuItem(value: 'top', child: Text('Alinhar ao topo')),
                PopupMenuItem(
                    value: 'middle', child: Text('Centralizar na vertical')),
                PopupMenuItem(value: 'bottom', child: Text('Alinhar Ã  base')),
              ],
              child: _RibbonMenuLabel(Icons.align_horizontal_left, 'Alinhar',
                  enabled: bus.selection.length >= 2),
            ),
            PopupMenuButton<String>(
              enabled: bus.selection.length >= 3,
              tooltip: 'Distribuir objetos selecionados',
              onSelected: (axis) =>
                  _call('element.distributeSelection', {'axis': axis}),
              itemBuilder: (_) => const [
                PopupMenuItem(
                    value: 'horizontal',
                    child: Text('Distribuir horizontalmente')),
                PopupMenuItem(
                    value: 'vertical', child: Text('Distribuir verticalmente')),
              ],
              child: _RibbonMenuLabel(Icons.space_bar, 'Distribuir',
                  enabled: bus.selection.length >= 3),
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

  List<PresentationLayer> get _selectedGroupMembers {
    final selected = _selectedLayer;
    final slide = bus.currentSlide;
    if (selected == null ||
        slide == null ||
        selected.content.groupIds.isEmpty) {
      return const [];
    }
    final outerId = selected.content.groupIds.last;
    final members = slide.layers
        .where((layer) => layer.content.groupIds.contains(outerId))
        .toList();
    return members.length > 1 &&
            members.length == bus.selection.length &&
            members.every((layer) => bus.selection.contains(layer.id))
        ? members
        : const [];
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
        onReorderItem: (from, target) {
          if (from == target) return;
          bus.selectSlide(slides[from].id);
          _call('presentation.reorderSlide', {
            'slideId': slides[from].id,
            'index': target,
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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '${i + 1}',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 12,
                              color:
                                  selected ? _accent : const Color(0xFF555555),
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.normal,
                            ),
                          ),
                          // Touch screens have no right click: the slide
                          // menu opens from this button.
                          if (selected && _isAndroidHost)
                            Builder(
                              builder: (buttonContext) => IconButton(
                                tooltip: 'Opções do slide',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                    width: 26, height: 32),
                                iconSize: 20,
                                icon: const Icon(Icons.more_vert),
                                onPressed: () {
                                  final box = buttonContext.findRenderObject()
                                      as RenderBox;
                                  _slideContextMenu(box.localToGlobal(
                                      box.size.center(Offset.zero)));
                                },
                              ),
                            ),
                        ],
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
                                    renderPythonActivities: false,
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
      items: [
        const PopupMenuItem(value: 'new', child: Text('Novo Slide')),
        const PopupMenuItem(value: 'dup', child: Text('Duplicar Slide')),
        const PopupMenuItem(value: 'del', child: Text('Excluir Slide')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'up', child: Text('Mover para cima')),
        const PopupMenuItem(value: 'down', child: Text('Mover para baixo')),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'hidden',
          child: Text(bus.currentSlide?.source.hidden == true
              ? 'Mostrar Slide'
              : 'Ocultar Slide'),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(
            value: 'bg', child: Text('Formatar Plano de Fundo…')),
        const PopupMenuItem(
            value: 'play', child: Text('Apresentar deste slide')),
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
      case 'hidden':
        _call('slide.setHidden', {
          'slideId': bus.currentSlideId,
          'hidden': !(bus.currentSlide?.source.hidden ?? false),
        });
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
    final quiz = _quizLayer(slide);
    if (quiz != null) {
      final source = bus.document.source;
      return Center(
          child: AspectRatio(
              aspectRatio: source.canvasWidth / source.canvasHeight,
              child: ClipRect(
                  child: QuizSlideSurface(
                key: ValueKey(slide.id),
                definition: _definitionFor(quiz),
                onChanged: (definition) =>
                    _saveQuizDefinition(quiz, definition),
                onConfigure: () => _quizDialog(quiz),
                onPassword: _studentPasswordDialog,
                onMoodle: () => _setCurrentQuizMode('moodle'),
              ))));
    }
    final p = bus.document.source;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => bus.selectElements(const []),
      onPanStart: (details) {
        final box = _canvasSpaceKey.currentContext?.findRenderObject();
        if (box is! RenderBox) return;
        final point = box.globalToLocal(details.globalPosition);
        if (!(Offset.zero & box.size).contains(point)) return;
        setState(() {
          _selectionStart = point;
          _selectionEnd = point;
        });
      },
      onPanUpdate: (details) {
        if (_selectionStart == null) return;
        final box = _canvasSpaceKey.currentContext?.findRenderObject();
        if (box is! RenderBox) return;
        final point = box.globalToLocal(details.globalPosition);
        setState(() {
          _selectionEnd = Offset(
            point.dx.clamp(0, box.size.width),
            point.dy.clamp(0, box.size.height),
          );
        });
      },
      onPanEnd: (_) {
        final start = _selectionStart;
        final end = _selectionEnd;
        setState(() {
          _selectionStart = null;
          _selectionEnd = null;
        });
        if (start == null || end == null) return;
        final area = Rect.fromPoints(start, end);
        final ids = _extendSelection ? bus.selection.toSet() : <String>{};
        for (final layer in slide.layers.where((layer) => layer.visible)) {
          final bounds =
              Rect.fromLTWH(layer.x, layer.y, layer.width, layer.height);
          if (area.overlaps(bounds)) ids.addAll(_selectionForLayer(layer.id));
        }
        _call('element.selectMany', {'elementIds': ids.toList()});
      },
      onPanCancel: () => setState(() {
        _selectionStart = null;
        _selectionEnd = null;
      }),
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
                      if (_selectionStart != null && _selectionEnd != null)
                        Positioned.fromRect(
                          rect:
                              Rect.fromPoints(_selectionStart!, _selectionEnd!),
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: const Color(0x332196F3),
                                border: Border.all(color: Colors.blue),
                              ),
                            ),
                          ),
                        ),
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
                          : widget.autosave!.dirty
                              ? 'Alterações ainda não salvas'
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
      child: Material(
        color: Colors.white,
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
    final groupMembers = _selectedGroupMembers;
    if (groupMembers.length > 1) {
      final left = groupMembers.map((item) => item.x).reduce(math.min);
      final top = groupMembers.map((item) => item.y).reduce(math.min);
      final right =
          groupMembers.map((item) => item.x + item.width).reduce(math.max);
      final bottom =
          groupMembers.map((item) => item.y + item.height).reduce(math.max);
      void applyFrame({double? x, double? y, double? width, double? height}) =>
          _call('element.setGroupFrame', {
            ..._target(layer),
            'x': x ?? left,
            'y': y ?? top,
            'width': width ?? right - left,
            'height': height ?? bottom - top,
          });
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Text('Grupo com ${groupMembers.length} objetos',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(groupMembers.any((member) => member.locked)
              ? 'Desbloqueie todos os membros para mover o grupo. '
                  'Use Alt+clique no slide ou escolha um objeto abaixo para editá-lo.'
              : 'Arraste qualquer membro para mover o grupo. '
                  'Use Alt+clique no slide ou escolha um objeto abaixo para editá-lo.'),
          if (groupMembers.every((member) => !member.locked)) ...[
            _number(layer, 'Grupo X', left, (value) => applyFrame(x: value)),
            _number(layer, 'Grupo Y', top, (value) => applyFrame(y: value)),
            _number(layer, 'Largura do grupo', right - left,
                (value) => applyFrame(width: value)),
            _number(layer, 'Altura do grupo', bottom - top,
                (value) => applyFrame(height: value)),
            if (layer.content.groupIds.length == 1)
              TextFormField(
                key: ValueKey(
                    '${layer.id}-group-rotate-${groupMembers.map((member) => member.rotation).join('-')}'),
                initialValue: '0',
                decoration: const InputDecoration(
                    labelText: 'Girar grupo (graus relativos)'),
                keyboardType: const TextInputType.numberWithOptions(
                    decimal: true, signed: true),
                onFieldSubmitted: (text) {
                  final delta = double.tryParse(text.replaceAll(',', '.'));
                  if (delta != null && delta.isFinite) {
                    _call('element.rotateGroup', {
                      ..._target(layer),
                      'deltaDeg': delta,
                    });
                  }
                },
              ),
          ],
          const SizedBox(height: 8),
          for (final member in groupMembers)
            OutlinedButton(
              onPressed: () => _selectLayer(member.id, forceChild: true),
              child: Text('Editar: ${member.label}'),
            ),
        ],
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
            Material(
              color: Colors.transparent,
              child: ListTile(
                dense: true,
                selected: bus.selection.contains(layer.id),
                selectedTileColor: const Color(0xFFFBE3DC),
                title: Text(
                  layer.text.isEmpty ? layer.label : layer.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _selectLayer(layer.id),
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
            ),
        ],
      );

  Widget _animationsTab() {
    final slide = bus.currentSlide;
    if (slide == null) return const SizedBox.shrink();
    return ReorderableListView(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      buildDefaultDragHandles: false,
      onReorderItem: (oldIndex, target) {
        _call('animation.reorder', {
          'slideId': bus.currentSlideId,
          'animationId': slide.animations[oldIndex].id,
          'index': target,
        });
      },
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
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
        ],
      ),
      children: [
        for (var i = 0; i < slide.animations.length; i++)
          _animationRow(slide.animations[i], i),
      ],
    );
  }

  Widget _layer(PresentationLayer layer, int index) {
    final p = bus.document.source;
    final selected =
        _dragTargetIds?.contains(layer.id) ?? bus.selection.contains(layer.id);
    final visual = selected && !layer.locked && _dragStart != null
        ? layer.copyWith(
            x: layer.x + _dragDelta.dx,
            y: layer.y + _dragDelta.dy,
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
              onTap: () => _selectLayer(layer.id),
              onPanDown: layer.locked
                  ? null
                  : (details) {
                      final box = _canvasSpaceKey.currentContext!
                          .findRenderObject() as RenderBox;
                      _pointerStart = box.globalToLocal(details.globalPosition);
                    },
              onPanStart: layer.locked
                  ? null
                  : (details) {
                      if (!_canDragLayer(layer)) {
                        _pointerStart = null;
                        return;
                      }
                      final target = _selectionForLayer(layer.id);
                      final current = bus.selection.toSet();
                      final dragIds = HardwareKeyboard.instance.isAltPressed
                          ? target
                          : current.containsAll(target)
                              ? current
                              : target;
                      final box = _canvasSpaceKey.currentContext!
                          .findRenderObject() as RenderBox;
                      setState(() {
                        _dragTargetIds = dragIds;
                        _pointerStart ??=
                            box.globalToLocal(details.globalPosition);
                        _dragStart = Offset(layer.x, layer.y);
                        _dragDelta = Offset.zero;
                      });
                    },
              onPanUpdate: layer.locked
                  ? null
                  : (details) {
                      if (_dragStart == null) return;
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
                      if (_dragStart == null) {
                        _pointerStart = null;
                        return;
                      }
                      final delta = _dragDelta;
                      final ids = _dragTargetIds?.toList() ?? [layer.id];
                      setState(() {
                        _dragStart = null;
                        _dragTargetIds = null;
                        _pointerStart = null;
                        _dragDelta = Offset.zero;
                      });
                      _call('element.selectMany', {'elementIds': ids});
                      if (delta != Offset.zero) {
                        _call('element.moveSelection', {
                          'dx': delta.dx,
                          'dy': delta.dy,
                        });
                      }
                    },
              onPanCancel: () => setState(() {
                _dragStart = null;
                _dragTargetIds = null;
                _pointerStart = null;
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

  List<Widget> _imageCropFields(PresentationLayer layer) {
    final crop = (layer.content as ImageElement).crop ??
        RelativeRect.fromLTRB(0, 0, 0, 0);
    return [
      for (var side = 0; side < 4; side++)
        _number(
          layer,
          'Recorte ${const [
            'esquerdo',
            'superior',
            'direito',
            'inferior'
          ][side]} (%)',
          [crop.left, crop.top, crop.right, crop.bottom][side] * 100,
          (value) => _call('image.setCrop', {
            ..._target(layer),
            'left': side == 0 ? value / 100 : crop.left,
            'top': side == 1 ? value / 100 : crop.top,
            'right': side == 2 ? value / 100 : crop.right,
            'bottom': side == 3 ? value / 100 : crop.bottom,
          }),
        ),
    ];
  }

  List<Widget> _imageBorderFields(PresentationLayer layer) {
    final outline = (layer.content as ImageElement).outline;
    final color = outline?.color;
    final hex = color == null
        ? '#000000'
        : '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0')}';
    return [
      TextFormField(
        key: ValueKey('${layer.id}-image-border-$hex'),
        initialValue: hex,
        enabled: !layer.locked,
        decoration: const InputDecoration(labelText: 'Cor da borda (#RRGGBB)'),
        onFieldSubmitted: (value) => _call('image.setBorder', {
          ..._target(layer),
          'color': value,
          'widthPt': outline?.widthPt ?? 1,
        }),
      ),
      _number(
        layer,
        'Espessura da borda (pt)',
        outline?.widthPt ?? 1,
        (value) => _call('image.setBorder', {
          ..._target(layer),
          'color': hex,
          'widthPt': value,
        }),
      ),
    ];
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
              label: 'Texto completo · usa o estilo do primeiro trecho',
              onApply: (text) =>
                  _call('text.update', {..._target(e), 'text': text}),
            ),
          if (e.content is ShapeElement &&
              (e.content as ShapeElement)
                  .paragraphs
                  .any((paragraph) => paragraph.runs.isNotEmpty))
            _richTextFields(e),
          if (e.content is TableElement) _tableCellFields(e),
          if (e.content is ShapeElement &&
              (e.content as ShapeElement).paragraphs.isNotEmpty)
            _textStyle(e),
          if (e.content is ShapeElement &&
              (e.content as ShapeElement).paragraphs.isNotEmpty)
            _textLayout(e),
          if (e.content is ShapeElement &&
              (e.content as ShapeElement).paragraphs.isNotEmpty)
            ..._paragraphFormatFields(e),
          if (e.content is ShapeElement &&
              !(e.content as ShapeElement).isConnector)
            TextFormField(
              key: ValueKey('${e.id}-fill-${(e.content as ShapeElement).fill}'),
              initialValue: switch ((e.content as ShapeElement).fill) {
                SolidFill(:final color) =>
                  '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0')}',
                _ => '#FFFFFF',
              },
              enabled: !e.locked,
              decoration:
                  const InputDecoration(labelText: 'Cor sólida (#RRGGBB)'),
              onFieldSubmitted: (color) =>
                  _call('shape.setFill', {..._target(e), 'color': color}),
            ),
          if (e.content is ShapeElement &&
              (e.content as ShapeElement).fill is SolidFill &&
              !(e.content as ShapeElement).isConnector)
            _number(
              e,
              'Opacidade do preenchimento (0 a 1)',
              ((e.content as ShapeElement).fill as SolidFill).color.a,
              (alpha) => _call('shape.setFillAlpha', {
                ..._target(e),
                'alpha': alpha,
              }),
            ),
          if (e.content is ShapeElement &&
              !(e.content as ShapeElement).isConnector &&
              (e.content as ShapeElement).fill is! GradientFill)
            OutlinedButton.icon(
              onPressed: e.locked
                  ? null
                  : () {
                      final current = (e.content as ShapeElement).fill;
                      final start = current is SolidFill
                          ? current.color
                          : const Color(0xFF4472C4);
                      _call('shape.setGradient', {
                        ..._target(e),
                        'startColor':
                            '#${(start.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0')}',
                        'endColor': '#FFFFFF',
                        'angleDeg': 0,
                      });
                    },
              icon: const Icon(Icons.gradient),
              label: const Text('Aplicar gradiente'),
            ),
          if (e.content case ShapeElement(fill: GradientFill gradient)) ...[
            if (gradient.kind == 'linear')
              _number(
                  e,
                  'Ângulo do gradiente',
                  gradient.angleDeg,
                  (angle) => _call('shape.setGradientAngle', {
                        ..._target(e),
                        'angleDeg': angle,
                      })),
            for (var i = 0; i < gradient.stops.length; i++) ...[
              TextFormField(
                key: ValueKey('${e.id}-gradient-$i-${gradient.stops[i].color}'),
                initialValue:
                    '#${(gradient.stops[i].color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0')}',
                enabled: !e.locked,
                decoration:
                    InputDecoration(labelText: 'Cor da parada ${i + 1}'),
                onFieldSubmitted: (color) => _call('shape.setGradientStop', {
                  ..._target(e),
                  'stopIndex': i,
                  'color': color,
                  'position': gradient.stops[i].position,
                }),
              ),
              _number(e, 'Posição da parada ${i + 1} (0 a 1)',
                  gradient.stops[i].position, (position) {
                final color = gradient.stops[i].color;
                _call('shape.setGradientStop', {
                  ..._target(e),
                  'stopIndex': i,
                  'color':
                      '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0')}',
                  'position': position,
                });
              }),
            ],
          ],
          if (e.content is ShapeElement || e.content is ImageElement)
            _outerShadowFields(e),
          if (e.content is ShapeElement)
            TextFormField(
              key: ValueKey(
                  '${e.id}-outline-${(e.content as ShapeElement).outline?.color}'),
              initialValue: () {
                final color = (e.content as ShapeElement).outline?.color;
                return color == null
                    ? '#000000'
                    : '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0')}';
              }(),
              enabled: !e.locked,
              decoration:
                  const InputDecoration(labelText: 'Cor do contorno (#RRGGBB)'),
              onFieldSubmitted: (color) => _call('shape.setOutline', {
                ..._target(e),
                'color': color,
                'widthPt': (e.content as ShapeElement).outline?.widthPt ?? 1,
              }),
            ),
          if (e.content is ShapeElement)
            _number(
              e,
              'Espessura do contorno (pt)',
              (e.content as ShapeElement).outline?.widthPt ?? 1,
              (width) => _call('shape.setOutline', {
                ..._target(e),
                'color': () {
                  final color = (e.content as ShapeElement).outline?.color;
                  return color == null
                      ? '#000000'
                      : '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0')}';
                }(),
                'widthPt': width,
              }),
            ),
          if (e.content is ShapeElement)
            DropdownButtonFormField<String>(
              initialValue: const {'solid', 'dot', 'dash', 'lgDash', 'dashDot'}
                      .contains((e.content as ShapeElement).outline?.dash)
                  ? (e.content as ShapeElement).outline!.dash
                  : 'solid',
              decoration: const InputDecoration(labelText: 'Estilo da linha'),
              items: const [
                DropdownMenuItem(value: 'solid', child: Text('Contínua')),
                DropdownMenuItem(value: 'dot', child: Text('Pontilhada')),
                DropdownMenuItem(value: 'dash', child: Text('Tracejada')),
                DropdownMenuItem(value: 'lgDash', child: Text('Traços longos')),
                DropdownMenuItem(
                    value: 'dashDot', child: Text('Traço e ponto')),
              ],
              onChanged: e.locked
                  ? null
                  : (v) {
                      if (v != null) _setOutlineStyle(e, dash: v);
                    },
            ),
          if (e.content is ShapeElement &&
              (e.content as ShapeElement).isConnector) ...[
            _arrowEndField(e, start: true),
            _arrowEndField(e, start: false),
            ..._connectorAttachmentFields(e),
          ],
          if (e.content is ImageElement) ..._imageCropFields(e),
          if (e.content is ImageElement) ..._imageBorderFields(e),
          if (e.content is ImageElement)
            OutlinedButton.icon(
              onPressed: e.locked ? null : () => _replaceImage(e),
              icon: const Icon(Icons.image_search),
              label: const Text('Substituir imagem'),
            ),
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
          if (e.content is ImageElement)
            _number(
              e,
              'Opacidade da imagem (0 a 1)',
              (e.content as ImageElement).adjustments?.alpha ?? 1,
              (v) => _call('image.setAlpha', {..._target(e), 'alpha': v}),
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

  Widget _richTextFields(PresentationLayer layer) {
    final shape = layer.content as ShapeElement;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Editar trechos sem perder estilos e links'),
        ),
        for (var p = 0; p < shape.paragraphs.length; p++)
          for (var r = 0; r < shape.paragraphs[p].runs.length; r++)
            Column(
              children: [
                EditorTextField(
                  key: ValueKey('${layer.id}-p$p-r$r'),
                  value: shape.paragraphs[p].runs[r].text,
                  enabled: !layer.locked,
                  label: 'Parágrafo ${p + 1}, trecho ${r + 1}',
                  onApply: (text) => _call('text.updateRun', {
                    ..._target(layer),
                    'paragraphIndex': p,
                    'runIndex': r,
                    'text': text,
                  }),
                ),
                EditorTextField(
                  key: ValueKey('${layer.id}-p$p-r$r-link'),
                  value:
                      shape.paragraphs[p].runs[r].props.hyperlinkTarget ?? '',
                  enabled: !layer.locked,
                  label: 'Link do trecho (URL; vazio remove)',
                  onApply: (url) => _call('text.setHyperlink', {
                    ..._target(layer),
                    'paragraphIndex': p,
                    'runIndex': r,
                    'url': url,
                  }),
                ),
              ],
            ),
      ],
    );
  }

  Future<void> _mergeTableCells(
      PresentationLayer layer, int rowIndex, int cellIndex) async {
    final table = layer.content as TableElement;
    final availableRows = table.rows.length - rowIndex;
    final availableColumns = table.rows
        .skip(rowIndex)
        .map((row) => row.cells.length - cellIndex)
        .reduce(math.min);
    if (availableRows * availableColumns < 2) return;
    var rowSpan = availableColumns > 1 ? 1 : 2;
    var columnSpan = availableColumns > 1 ? 2 : 1;
    final size = await showDialog<(int, int)>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Mesclar a partir de L${rowIndex + 1} C${cellIndex + 1}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Linhas'),
              DropdownButton<int>(
                value: rowSpan,
                items: [
                  for (var n = 1; n <= availableRows; n++)
                    DropdownMenuItem(value: n, child: Text('$n')),
                ],
                onChanged: (value) =>
                    setDialogState(() => rowSpan = value ?? rowSpan),
              ),
              const Text('Colunas'),
              DropdownButton<int>(
                value: columnSpan,
                items: [
                  for (var n = 1; n <= availableColumns; n++)
                    DropdownMenuItem(value: n, child: Text('$n')),
                ],
                onChanged: (value) =>
                    setDialogState(() => columnSpan = value ?? columnSpan),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: rowSpan * columnSpan < 2
                  ? null
                  : () => Navigator.pop(dialogContext, (rowSpan, columnSpan)),
              child: const Text('Mesclar'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || size == null) return;
    _call('table.mergeCells', {
      ..._target(layer),
      'rowIndex': rowIndex,
      'cellIndex': cellIndex,
      'rowSpan': size.$1,
      'columnSpan': size.$2,
    });
  }

  Widget _tableRunStyleFields(
      PresentationLayer layer, int row, int cell, int paragraph, int run) {
    final props = (layer.content as TableElement)
        .rows[row]
        .cells[cell]
        .paragraphs[paragraph]
        .runs[run]
        .props;
    void apply(Map<String, Object?> style) => _call(
          'table.changeCellRunStyle',
          {
            ..._target(layer),
            'rowIndex': row,
            'cellIndex': cell,
            'paragraphIndex': paragraph,
            'runIndex': run,
            ...style,
          },
        );
    final color = props.color == null
        ? '#000000'
        : '#${(props.color!.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0')}';
    return ExpansionTile(
      key: ValueKey('${layer.id}-cell-$row-$cell-p$paragraph-r$run-style'),
      title: Text('Formatar L${row + 1} C${cell + 1}, trecho ${run + 1}'),
      children: [
        _number(
          layer,
          'L${row + 1} C${cell + 1}, tamanho da fonte (pt)',
          props.fontSizePt ?? 18,
          (size) => apply({'fontSize': size}),
        ),
        TextFormField(
          key: ValueKey(
              '${layer.id}-cell-$row-$cell-family-${props.fontFamily}'),
          initialValue: props.fontFamily ?? '',
          enabled: !layer.locked,
          decoration: const InputDecoration(labelText: 'Família da fonte'),
          onFieldSubmitted: (value) => apply({'fontFamily': value}),
        ),
        TextFormField(
          key: ValueKey('${layer.id}-cell-$row-$cell-color-$color'),
          initialValue: color,
          enabled: !layer.locked,
          decoration:
              const InputDecoration(labelText: 'Cor do texto (#RRGGBB)'),
          onFieldSubmitted: (value) => apply({'color': value}),
        ),
        Wrap(
          spacing: 6,
          children: [
            FilterChip(
              label: const Text('Negrito'),
              selected: props.bold,
              onSelected:
                  layer.locked ? null : (value) => apply({'bold': value}),
            ),
            FilterChip(
              label: const Text('Itálico'),
              selected: props.italic,
              onSelected:
                  layer.locked ? null : (value) => apply({'italic': value}),
            ),
            FilterChip(
              label: const Text('Sublinhado'),
              selected: props.underline,
              onSelected:
                  layer.locked ? null : (value) => apply({'underline': value}),
            ),
            FilterChip(
              label: const Text('Tachado'),
              selected: props.strikethrough,
              onSelected: layer.locked
                  ? null
                  : (value) => apply({'strikethrough': value}),
            ),
          ],
        ),
      ],
    );
  }

  Widget _tableCellFields(PresentationLayer layer) {
    final table = layer.content as TableElement;
    final canRestructure = !table.rows.any((row) => row.cells.any((cell) =>
        cell.gridSpan != 1 || cell.rowSpan != 1 || cell.hMerge || cell.vMerge));
    final canChangeColumns = canRestructure &&
        table.colWidthsEmu.isNotEmpty &&
        table.rows
            .every((row) => row.cells.length == table.colWidthsEmu.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Texto das células da tabela'),
        ),
        for (var row = 0; row < table.rows.length; row++)
          Wrap(
            spacing: 8,
            children: [
              Text('Linha ${row + 1}'),
              TextButton(
                onPressed:
                    layer.locked || !canRestructure || table.rows.length >= 30
                        ? null
                        : () => _call('table.insertRow', {
                              ..._target(layer),
                              'index': row + 1,
                            }),
                child: const Text('Inserir linha abaixo'),
              ),
              TextButton(
                onPressed:
                    layer.locked || !canRestructure || table.rows.length <= 1
                        ? null
                        : () => _call('table.deleteRow', {
                              ..._target(layer),
                              'index': row,
                            }),
                child: const Text('Excluir linha'),
              ),
            ],
          ),
        for (var column = 0; column < table.colWidthsEmu.length; column++)
          Wrap(
            spacing: 8,
            children: [
              Text('Coluna ${column + 1}'),
              TextButton(
                onPressed: layer.locked ||
                        !canChangeColumns ||
                        table.colWidthsEmu.length >= 30
                    ? null
                    : () => _call('table.insertColumn', {
                          ..._target(layer),
                          'index': column + 1,
                        }),
                child: const Text('Inserir coluna à direita'),
              ),
              TextButton(
                onPressed: layer.locked ||
                        !canChangeColumns ||
                        table.colWidthsEmu.length <= 1
                    ? null
                    : () => _call('table.deleteColumn', {
                          ..._target(layer),
                          'index': column,
                        }),
                child: const Text('Excluir coluna'),
              ),
            ],
          ),
        for (var row = 0; row < table.rows.length; row++)
          for (var cell = 0; cell < table.rows[row].cells.length; cell++)
            if (!table.rows[row].cells[cell].hMerge &&
                !table.rows[row].cells[cell].vMerge)
              Wrap(
                spacing: 8,
                children: [
                  Text('L${row + 1} C${cell + 1}'),
                  if (table.rows[row].cells[cell].gridSpan > 1 ||
                      table.rows[row].cells[cell].rowSpan > 1)
                    TextButton(
                      onPressed: layer.locked
                          ? null
                          : () => _call('table.unmergeCell', {
                                ..._target(layer),
                                'rowIndex': row,
                                'cellIndex': cell,
                              }),
                      child: const Text('Separar células'),
                    )
                  else if (row < table.rows.length - 1 ||
                      cell < table.rows[row].cells.length - 1)
                    TextButton(
                      onPressed: layer.locked
                          ? null
                          : () => _mergeTableCells(layer, row, cell),
                      child: const Text('Mesclar células'),
                    ),
                ],
              ),
        for (var row = 0; row < table.rows.length; row++)
          for (var cell = 0; cell < table.rows[row].cells.length; cell++)
            if (!table.rows[row].cells[cell].hMerge &&
                !table.rows[row].cells[cell].vMerge) ...[
              TextFormField(
                key: ValueKey(
                    '${layer.id}-cell-$row-$cell-fill-${table.rows[row].cells[cell].fill}'),
                initialValue: switch (table.rows[row].cells[cell].fill) {
                  SolidFill(:final color) =>
                    '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0')}',
                  _ => '#FFFFFF',
                },
                enabled: !layer.locked,
                decoration: InputDecoration(
                    labelText: 'L${row + 1} C${cell + 1}, cor (#RRGGBB)'),
                onFieldSubmitted: (color) => _call('table.setCellFill', {
                  ..._target(layer),
                  'rowIndex': row,
                  'cellIndex': cell,
                  'color': color,
                }),
              ),
              if (table.rows[row].cells[cell].fill is SolidFill)
                _number(
                  layer,
                  'L${row + 1} C${cell + 1}, opacidade (0 a 1)',
                  (table.rows[row].cells[cell].fill as SolidFill).color.a,
                  (alpha) => _call('table.setCellFillAlpha', {
                    ..._target(layer),
                    'rowIndex': row,
                    'cellIndex': cell,
                    'alpha': alpha,
                  }),
                ),
            ],
        for (var row = 0; row < table.rows.length; row++)
          for (var cell = 0; cell < table.rows[row].cells.length; cell++)
            if (!table.rows[row].cells[cell].hMerge &&
                !table.rows[row].cells[cell].vMerge)
              if (table.rows[row].cells[cell].paragraphs
                  .every((paragraph) => paragraph.runs.isEmpty))
                EditorTextField(
                  key: ValueKey('${layer.id}-cell-$row-$cell-empty'),
                  value: '',
                  enabled: !layer.locked,
                  label: 'Linha ${row + 1}, célula ${cell + 1}',
                  onApply: (text) => _call('table.fillEmptyCell', {
                    ..._target(layer),
                    'rowIndex': row,
                    'cellIndex': cell,
                    'text': text,
                  }),
                )
              else
                for (var p = 0;
                    p < table.rows[row].cells[cell].paragraphs.length;
                    p++)
                  for (var r = 0;
                      r < table.rows[row].cells[cell].paragraphs[p].runs.length;
                      r++)
                    Column(
                      children: [
                        EditorTextField(
                          key: ValueKey('${layer.id}-cell-$row-$cell-p$p-r$r'),
                          value: table
                              .rows[row].cells[cell].paragraphs[p].runs[r].text,
                          enabled: !layer.locked,
                          label:
                              'L${row + 1} C${cell + 1}, parágrafo ${p + 1}, trecho ${r + 1}',
                          onApply: (text) => _call('table.updateCellRun', {
                            ..._target(layer),
                            'rowIndex': row,
                            'cellIndex': cell,
                            'paragraphIndex': p,
                            'runIndex': r,
                            'text': text,
                          }),
                        ),
                        _tableRunStyleFields(layer, row, cell, p, r),
                      ],
                    ),
      ],
    );
  }

  void _setOutlineStyle(PresentationLayer layer,
      {String? dash, String? startArrow, String? endArrow}) {
    final outline = (layer.content as ShapeElement).outline;
    final color = outline?.color;
    _call('shape.setOutline', {
      ..._target(layer),
      'color': color == null
          ? '#000000'
          : '#${(color.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0')}',
      'widthPt': outline?.widthPt ?? 1,
      if (dash != null) 'dash': dash,
      if (startArrow != null) 'startArrow': startArrow,
      if (endArrow != null) 'endArrow': endArrow,
    });
  }

  Widget _arrowEndField(PresentationLayer layer, {required bool start}) {
    final outline = (layer.content as ShapeElement).outline;
    final value = (start ? outline?.headEnd : outline?.tailEnd)?.type ?? 'none';
    const choices = <String, String>{
      'none': 'Nenhuma',
      'triangle': 'Triângulo',
      'stealth': 'Flecha',
      'diamond': 'Losango',
      'oval': 'Oval',
      'arrow': 'Seta',
    };
    return DropdownButtonFormField<String>(
      initialValue: choices.containsKey(value) ? value : 'none',
      decoration:
          InputDecoration(labelText: start ? 'Ponta inicial' : 'Ponta final'),
      items: [
        for (final entry in choices.entries)
          DropdownMenuItem(value: entry.key, child: Text(entry.value)),
      ],
      onChanged: layer.locked
          ? null
          : (next) {
              if (next == null) return;
              _setOutlineStyle(layer,
                  startArrow: start ? next : null,
                  endArrow: start ? null : next);
            },
    );
  }

  List<Widget> _connectorAttachmentFields(PresentationLayer connector) {
    final shape = connector.content as ShapeElement;
    final candidates = bus.currentSlide?.layers
            .where((layer) =>
                layer.id != connector.id &&
                layer.content is ShapeElement &&
                !(layer.content as ShapeElement).isConnector)
            .toList() ??
        const <PresentationLayer>[];
    String targetId(ConnectorAttachment? connection) {
      if (connection == null) return '';
      if (connection.layerId != null &&
          candidates.any((layer) => layer.id == connection.layerId)) {
        return connection.layerId!;
      }
      return candidates
              .where((layer) => layer.content.shapeId == connection.shapeId)
              .firstOrNull
              ?.id ??
          '';
    }

    final startId = targetId(shape.startConnection);
    final endId = targetId(shape.endConnection);
    if ((shape.startConnection != null && startId.isEmpty) ||
        (shape.endConnection != null && endId.isEmpty)) {
      return [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('Este conector tem uma ligação nativa que não pode ser '
              'editada neste painel. Ela será preservada ao salvar.'),
        ),
      ];
    }
    final startSite = shape.startConnection?.siteIndex ?? 3;
    final endSite = shape.endConnection?.siteIndex ?? 1;
    void apply({String? start, String? end, int? startIndex, int? endIndex}) {
      _call('connector.attach', {
        ..._target(connector),
        'startElementId': start ?? startId,
        'endElementId': end ?? endId,
        'startSiteIndex': startIndex ?? startSite,
        'endSiteIndex': endIndex ?? endSite,
      });
    }

    Widget targetField(bool start) => DropdownButtonFormField<String>(
          key: ValueKey('${connector.id}-${start ? 'start' : 'end'}-target'),
          initialValue: start ? startId : endId,
          decoration: InputDecoration(
              labelText: start ? 'Forma inicial' : 'Forma final'),
          items: [
            const DropdownMenuItem(value: '', child: Text('Livre')),
            for (final candidate in candidates)
              DropdownMenuItem(
                value: candidate.id,
                child: Text(
                  '${candidate.label} · X ${candidate.x.round()}, Y ${candidate.y.round()}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: connector.locked
              ? null
              : (value) {
                  if (value == null) return;
                  if (start) {
                    apply(start: value);
                  } else {
                    apply(end: value);
                  }
                },
        );

    Widget siteField(bool start) {
      final current = start ? startSite : endSite;
      final choices = {
        ...[0, 1, 2, 3],
        current
      }.toList()
        ..sort();
      return DropdownButtonFormField<int>(
        key: ValueKey('${connector.id}-${start ? 'start' : 'end'}-site'),
        initialValue: current,
        decoration:
            InputDecoration(labelText: start ? 'Ponto inicial' : 'Ponto final'),
        items: [
          for (final index in choices)
            DropdownMenuItem(value: index, child: Text('Ãndice $index')),
        ],
        onChanged: connector.locked
            ? null
            : (value) {
                if (value == null) return;
                if (start) {
                  apply(startIndex: value);
                } else {
                  apply(endIndex: value);
                }
              },
      );
    }

    return [
      targetField(true),
      siteField(true),
      targetField(false),
      siteField(false)
    ];
  }

  Widget _textLayout(PresentationLayer layer) {
    final shape = layer.content as ShapeElement;
    final body = shape.bodyProps;
    final horizontal = switch (shape.paragraphs.first.props.alignment) {
      TextAlign.start => 'left',
      TextAlign.end => 'right',
      final alignment => alignment.name,
    };
    void apply(String key, Object value) =>
        _call('text.setLayout', {..._target(layer), key: value});
    return Column(
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey('${layer.id}-horizontal-$horizontal'),
          initialValue: horizontal,
          decoration:
              const InputDecoration(labelText: 'Alinhamento horizontal'),
          items: const [
            DropdownMenuItem(value: 'left', child: Text('Esquerda')),
            DropdownMenuItem(value: 'center', child: Text('Centro')),
            DropdownMenuItem(value: 'right', child: Text('Direita')),
            DropdownMenuItem(value: 'justify', child: Text('Justificado')),
          ],
          onChanged: layer.locked
              ? null
              : (value) {
                  if (value != null) apply('horizontal', value);
                },
        ),
        DropdownButtonFormField<String>(
          key: ValueKey('${layer.id}-vertical-${body.vertAlign.name}'),
          initialValue: body.vertAlign.name,
          decoration: const InputDecoration(labelText: 'Alinhamento vertical'),
          items: const [
            DropdownMenuItem(value: 'top', child: Text('Superior')),
            DropdownMenuItem(value: 'middle', child: Text('Centro')),
            DropdownMenuItem(value: 'bottom', child: Text('Inferior')),
          ],
          onChanged: layer.locked
              ? null
              : (value) {
                  if (value != null) apply('vertical', value);
                },
        ),
        DropdownButtonFormField<String>(
          key: ValueKey('${layer.id}-orientation-${body.vert}'),
          initialValue: const {'horz', 'vert', 'vert270'}.contains(body.vert)
              ? body.vert
              : null,
          decoration: const InputDecoration(labelText: 'Orientação do texto'),
          items: const [
            DropdownMenuItem(value: 'horz', child: Text('Horizontal')),
            DropdownMenuItem(value: 'vert', child: Text('Vertical 90°')),
            DropdownMenuItem(value: 'vert270', child: Text('Vertical 270°')),
          ],
          onChanged: layer.locked
              ? null
              : (value) {
                  if (value != null) apply('orientation', value);
                },
        ),
        SwitchListTile(
          title: const Text('Quebrar texto na caixa'),
          value: body.wordWrap,
          onChanged: layer.locked ? null : (value) => apply('wrap', value),
        ),
        for (final (label, key, emu) in [
          ('Margem esquerda (pt)', 'marginLeftPt', body.insetLeftEmu),
          ('Margem direita (pt)', 'marginRightPt', body.insetRightEmu),
          ('Margem superior (pt)', 'marginTopPt', body.insetTopEmu),
          ('Margem inferior (pt)', 'marginBottomPt', body.insetBottomEmu),
        ])
          _number(layer, label, emu / 12700, (value) => apply(key, value)),
      ],
    );
  }

  List<Widget> _paragraphFormatFields(PresentationLayer layer) {
    final paragraphs = (layer.content as ShapeElement).paragraphs;
    return [
      for (var index = 0; index < paragraphs.length; index++)
        ExpansionTile(
          key: ValueKey('${layer.id}-paragraph-$index'),
          title: Text('Parágrafo ${index + 1}'),
          children: [
            Builder(builder: (context) {
              final props = paragraphs[index].props;
              final bullet = props.bullet;
              final bulletStyle = bullet == null
                  ? 'none'
                  : bullet.isAutoNum
                      ? 'number'
                      : 'char';
              void apply(String field, Object value) =>
                  _call('text.setParagraphFormat', {
                    ..._target(layer),
                    'paragraphIndex': index,
                    field: value,
                  });
              return Column(children: [
                for (final (label, field, value) in [
                  ('Antes (pt)', 'spaceBeforePt', props.spaceBeforePt ?? 0),
                  ('Depois (pt)', 'spaceAfterPt', props.spaceAfterPt ?? 0),
                  (
                    'Entre linhas (pt)',
                    'lineSpacingPt',
                    props.lineSpacingPt ?? 18
                  ),
                  (
                    'Recuo esquerdo (pt)',
                    'leftIndentPt',
                    (props.marLeftEmu ?? 0) / 12700
                  ),
                  (
                    'Recuo da primeira linha (pt)',
                    'firstLineIndentPt',
                    (props.indentEmu ?? 0) / 12700
                  ),
                ])
                  _number(layer, 'Parágrafo ${index + 1}: $label', value,
                      (next) => apply(field, next)),
                _number(
                    layer,
                    'Parágrafo ${index + 1}: Nível da lista',
                    props.level.toDouble(),
                    (value) => apply('level', value.round())),
                if (props.spaceBeforePct != null ||
                    props.spaceAfterPct != null ||
                    props.lineSpacingPct != null)
                  const Text(
                    'O arquivo usa espaçamento percentual; editar um campo em pontos substitui somente esse valor.',
                  ),
                DropdownButtonFormField<String>(
                  key: ValueKey('${layer.id}-bullet-$index-$bulletStyle'),
                  initialValue: bulletStyle,
                  decoration: const InputDecoration(labelText: 'Marcador'),
                  items: const [
                    DropdownMenuItem(
                        value: 'none', child: Text('Sem marcador')),
                    DropdownMenuItem(value: 'char', child: Text('Marcador')),
                    DropdownMenuItem(value: 'number', child: Text('Numeração')),
                  ],
                  onChanged: layer.locked
                      ? null
                      : (value) {
                          if (value != null) apply('bulletStyle', value);
                        },
                ),
                if (bulletStyle == 'char')
                  TextFormField(
                    key: ValueKey(
                        '${layer.id}-bullet-char-$index-${bullet?.char}'),
                    initialValue: bullet?.char ?? '•',
                    enabled: !layer.locked,
                    decoration: const InputDecoration(
                        labelText: 'Caractere do marcador'),
                    onFieldSubmitted: (value) => apply('bulletChar', value),
                  ),
                if (bulletStyle == 'number')
                  DropdownButtonFormField<String>(
                    key: ValueKey(
                        '${layer.id}-number-scheme-$index-${bullet?.autoNumScheme}'),
                    initialValue: bullet?.autoNumScheme ?? 'arabicPeriod',
                    decoration:
                        const InputDecoration(labelText: 'Estilo da numeração'),
                    items: [
                      const DropdownMenuItem(
                          value: 'arabicPeriod', child: Text('1. 2. 3.')),
                      const DropdownMenuItem(
                          value: 'arabicParenR', child: Text('1) 2) 3)')),
                      const DropdownMenuItem(
                          value: 'romanUcPeriod', child: Text('I. II. III.')),
                      const DropdownMenuItem(
                          value: 'romanLcPeriod', child: Text('i. ii. iii.')),
                      const DropdownMenuItem(
                          value: 'alphaUcPeriod', child: Text('A. B. C.')),
                      const DropdownMenuItem(
                          value: 'alphaLcPeriod', child: Text('a. b. c.')),
                      if (bullet?.autoNumScheme != null &&
                          !const {
                            'arabicPeriod',
                            'arabicParenR',
                            'romanUcPeriod',
                            'romanLcPeriod',
                            'alphaUcPeriod',
                            'alphaLcPeriod',
                          }.contains(bullet!.autoNumScheme))
                        DropdownMenuItem(
                          value: bullet.autoNumScheme,
                          child: const Text('Padrão do arquivo'),
                        ),
                    ],
                    onChanged: layer.locked
                        ? null
                        : (value) {
                            if (value != null &&
                                value != bullet?.autoNumScheme) {
                              apply('numberScheme', value);
                            }
                          },
                  ),
                if (bulletStyle == 'number')
                  _number(
                      layer,
                      'Parágrafo ${index + 1}: Início da numeração',
                      (bullet?.startAt ?? 1).toDouble(),
                      (value) => apply('numberStart', value.round())),
              ]);
            }),
          ],
        ),
    ];
  }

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
    void apply(
            {double? size,
            String? nextColor,
            bool? bold,
            bool? italic,
            bool? underline,
            bool? strikethrough,
            String? fontFamily}) =>
        _call('text.changeStyle', {
          ..._target(layer),
          if (size != null) 'fontSize': size,
          if (nextColor != null) 'color': nextColor,
          if (bold != null) 'bold': bold,
          if (italic != null) 'italic': italic,
          if (underline != null) 'underline': underline,
          if (strikethrough != null) 'strikethrough': strikethrough,
          if (fontFamily != null) 'fontFamily': fontFamily,
        });
    return Column(
      children: [
        TextFormField(
          key: ValueKey('${layer.id}-family-${props.fontFamily}'),
          initialValue: props.fontFamily ?? '',
          enabled: !layer.locked,
          decoration: const InputDecoration(labelText: 'Família da fonte'),
          onFieldSubmitted: (v) => apply(fontFamily: v),
        ),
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
        SwitchListTile(
          title: const Text('Itálico'),
          value: props.italic,
          onChanged: layer.locked ? null : (v) => apply(italic: v),
        ),
        SwitchListTile(
          title: const Text('Sublinhado'),
          value: props.underline,
          onChanged: layer.locked ? null : (v) => apply(underline: v),
        ),
        SwitchListTile(
          title: const Text('Tachado'),
          value: props.strikethrough,
          onChanged: layer.locked ? null : (v) => apply(strikethrough: v),
        ),
      ],
    );
  }

  Widget _outerShadowFields(PresentationLayer layer) {
    final shadow = layer.content.effects?.outerShadow;
    final color = shadow?.color ?? const Color(0x80000000);
    String hex(Color value) =>
        '#${(value.toARGB32() & 0x00ffffff).toRadixString(16).padLeft(6, '0')}';
    void apply(
            {Color? nextColor,
            double? alpha,
            double? blurPt,
            double? distancePt,
            double? angleDeg}) =>
        _call('element.setOuterShadow', {
          ..._target(layer),
          'color': hex(nextColor ?? color),
          'alpha': alpha ?? color.a,
          'blurPt': blurPt ?? (shadow?.blurEmu ?? 63500) / 12700,
          'distancePt': distancePt ?? (shadow?.distEmu ?? 38100) / 12700,
          'angleDeg': angleDeg ?? shadow?.dirDeg ?? 45,
        });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Text('Sombra externa', style: Theme.of(context).textTheme.titleSmall),
        if (shadow == null)
          OutlinedButton(
            onPressed: layer.locked ? null : () => apply(),
            child: const Text('Adicionar sombra'),
          )
        else ...[
          TextFormField(
            key: ValueKey('${layer.id}-shadow-color-${color.toARGB32()}'),
            initialValue: hex(color),
            enabled: !layer.locked,
            decoration:
                const InputDecoration(labelText: 'Cor da sombra (#RRGGBB)'),
            onFieldSubmitted: (value) {
              final digits = value.replaceFirst('#', '');
              final parsed = int.tryParse(digits, radix: 16);
              if (digits.length == 6 && parsed != null) {
                apply(nextColor: Color(0xFF000000 | parsed));
              }
            },
          ),
          _number(layer, 'Opacidade da sombra (0 a 1)', color.a,
              (value) => apply(alpha: value)),
          _number(layer, 'Desfoque da sombra (pt)', shadow.blurEmu / 12700,
              (value) => apply(blurPt: value)),
          _number(layer, 'Distância da sombra (pt)', shadow.distEmu / 12700,
              (value) => apply(distancePt: value)),
          _number(layer, 'Direção da sombra (graus)', shadow.dirDeg,
              (value) => apply(angleDeg: value)),
          TextButton(
            onPressed: layer.locked
                ? null
                : () => _call('element.removeOuterShadow', _target(layer)),
            child: const Text('Remover sombra'),
          ),
        ],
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

class _RibbonMenuLabel extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool enabled;
  const _RibbonMenuLabel(this.icon, this.label, {required this.enabled});

  @override
  Widget build(BuildContext context) {
    final color = enabled ? const Color(0xFF333333) : const Color(0xFFB0B0B0);
    return SizedBox(
      width: 74,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(2, 6, 2, 2),
        child: Column(
          children: [
            Icon(icon,
                size: 28, color: enabled ? const Color(0xFFC43E1C) : color),
            const SizedBox(height: 4),
            Text(label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: color, height: 1.15)),
          ],
        ),
      ),
    );
  }
}

class _RibbonButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final String? tooltip;
  const _RibbonButton(this.icon, this.label, this.onTap, {this.tooltip});

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final color = enabled ? const Color(0xFF333333) : const Color(0xFFB0B0B0);
    return Tooltip(
      message: tooltip ?? label,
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
