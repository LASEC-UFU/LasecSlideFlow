import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../infrastructure/dashboard_packer.dart';
import '../infrastructure/dashboard_project_path.dart';

/// Asks for a web project and returns it packed, ready for
/// `dashboard.insert` / `dashboard.import`, or null if cancelled or refused.
///
/// The author picks the project's `index.html` (an HTML/JS/CSS folder or
/// the `build/web` of `flutter build web --wasm`), a .zip of the project or
/// a .lazecdashboard. Packing is the same as `tool/pack_dashboard.dart`,
/// with the same checks; errors are listed and block, warnings can be
/// accepted. Nothing in the project runs while packing.
Future<Uint8List?> pickWebProject(BuildContext context) async {
  final picked = await FilePicker.platform.pickFiles(
    dialogTitle: kIsWeb
        ? 'Projeto web (.zip com o index.html)'
        : 'Escolha o index.html do projeto (ou um .zip)',
    type: FileType.custom,
    allowedExtensions: kIsWeb
        ? const ['zip', 'lazecdashboard']
        : const ['html', 'htm', 'zip', 'lazecdashboard'],
    withData: kIsWeb,
  );
  final file = picked?.files.single;
  if (file == null || !context.mounted) return null;

  DashboardPackResult? result;
  if (!kIsWeb && file.path != null) {
    result = await _withProgress(context, packDashboardProjectAt(file.path!));
  } else if (file.bytes != null) {
    final bytes = file.bytes!;
    if (file.name.toLowerCase().endsWith('.zip')) {
      final zip = DashboardPacker.filesFromZip(bytes);
      final base = file.name.substring(0, file.name.length - 4);
      result = DashboardPacker.packProject(zip.files,
          folderName: zip.folder ?? base);
    } else {
      result = DashboardPacker.validatePackage(bytes);
    }
  }
  if (result == null || !context.mounted) return null;
  return confirmPackResult(context, result);
}

Future<T> _withProgress<T>(BuildContext context, Future<T> work) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AlertDialog(
      content: Row(children: [
        SizedBox(width: 22, height: 22, child: CircularProgressIndicator()),
        SizedBox(width: 16),
        Text('Preparando o projeto...'),
      ]),
    ),
  );
  try {
    return await work;
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}

/// Shows why a project was refused, or its warnings for confirmation.
/// The missing preview warning alone is not asked about: a simple preview
/// is generated and the slide works the same.
Future<Uint8List?> confirmPackResult(
    BuildContext context, DashboardPackResult result) async {
  if (!result.ok) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('O projeto não pode ser incorporado'),
        content: _IssueList(
          intro: 'Corrija no projeto e tente de novo:',
          issues: result.errors,
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(context), child: const Text('OK')),
        ],
      ),
    );
    return null;
  }
  final warnings =
      result.warnings.where((w) => w.path != 'preview.png').toList();
  if (warnings.isEmpty) return result.bytes;
  final accepted = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Avisos do projeto'),
      content: _IssueList(
        intro: 'Isto pode não funcionar no slide (sem internet, em sandbox):',
        issues: warnings,
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar')),
        FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Inserir mesmo assim')),
      ],
    ),
  );
  return accepted == true ? result.bytes : null;
}

class _IssueList extends StatelessWidget {
  const _IssueList({required this.intro, required this.issues});

  final String intro;
  final List<DashboardPackIssue> issues;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(intro),
            const SizedBox(height: 10),
            for (final issue in issues)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SelectableText.rich(TextSpan(children: [
                  TextSpan(
                      text: '${issue.path}: ',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(text: issue.message),
                ])),
              ),
          ],
        ),
      ),
    );
  }
}
