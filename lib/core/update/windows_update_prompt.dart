import 'dart:async';
import 'dart:io' show exit;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'windows_update_service.dart';

class WindowsUpdatePrompt extends StatefulWidget {
  const WindowsUpdatePrompt({
    super.key,
    required this.child,
    required this.navigatorKey,
  });

  final Widget child;

  /// O aviso fica acima do Navigator (no `builder` do MaterialApp), então os
  /// diálogos precisam do contexto do Navigator raiz.
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<WindowsUpdatePrompt> createState() => _WindowsUpdatePromptState();
}

class _WindowsUpdatePromptState extends State<WindowsUpdatePrompt> {
  final _updates = WindowsUpdateService();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_checkForUpdate());
    });
  }

  Future<void> _checkForUpdate() async {
    final release = await _updates.findUpdate();
    if (!mounted || release == null) return;
    final dialogContext = await _navigatorContext();
    if (dialogContext == null || !dialogContext.mounted) return;
    final accepted = await showDialog<bool>(
      context: dialogContext,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.system_update_alt_rounded, size: 34),
        title: Text('Nova versão ${release.version} disponível'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_isAndroid
                    ? 'O Android vai pedir para confirmar a instalação. '
                        'Seus dados no aplicativo são mantidos.'
                    : 'O LasecSlideFlow será fechado durante a instalação e '
                        'reaberto ao final.'),
                if (release.notes.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('Novidades',
                      style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 6),
                  SelectableText(release.notes),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Agora não'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.download_rounded),
            label: const Text('Atualizar'),
          ),
        ],
      ),
    );
    final downloadContext = widget.navigatorKey.currentContext;
    if (accepted == true &&
        mounted &&
        downloadContext != null &&
        downloadContext.mounted) {
      await showDialog<void>(
        context: downloadContext,
        barrierDismissible: false,
        builder: (_) =>
            _UpdateDownloadDialog(release: release, updates: _updates),
      );
    }
  }

  /// Aguarda o Navigator raiz existir (a primeira rota pode ainda estar
  /// sendo montada, ex.: redirecionamento de login).
  Future<BuildContext?> _navigatorContext() async {
    for (var i = 0; i < 50; i++) {
      final ctx = widget.navigatorKey.currentContext;
      if (ctx != null && ctx.mounted) return ctx;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!mounted) return null;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

bool get _isAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

class _UpdateDownloadDialog extends StatefulWidget {
  const _UpdateDownloadDialog({required this.release, required this.updates});

  final WindowsUpdateRelease release;
  final WindowsUpdateService updates;

  @override
  State<_UpdateDownloadDialog> createState() => _UpdateDownloadDialogState();
}

class _UpdateDownloadDialogState extends State<_UpdateDownloadDialog> {
  var _received = 0;
  var _total = 0;
  String? _error;
  bool _needsPermission = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _downloadAndInstall());
  }

  Future<void> _downloadAndInstall() async {
    setState(() {
      _error = null;
      _needsPermission = false;
    });
    try {
      final outcome = await widget.updates.downloadAndInstall(
        widget.release,
        onProgress: (received, total) {
          if (mounted) {
            setState(() {
              _received = received;
              _total = total;
            });
          }
        },
      );
      switch (outcome) {
        case UpdateInstallOutcome.restartForInstall:
          exit(0);
        case UpdateInstallOutcome.installerOpened:
          if (mounted) Navigator.pop(context);
        case UpdateInstallOutcome.needsInstallPermission:
          if (mounted) setState(() => _needsPermission = true);
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_needsPermission) {
      return AlertDialog(
        icon: const Icon(Icons.security_update_good_rounded),
        title: const Text('Permita a instalação'),
        content: const SizedBox(
          width: 420,
          child: Text(
            'Na tela que abriu, ative "Permitir desta fonte" para o '
            'LasecSlideFlow, volte aqui e toque em Instalar. Isso só é '
            'pedido uma vez.',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Agora não')),
          FilledButton.icon(
            onPressed: _downloadAndInstall,
            icon: const Icon(Icons.install_mobile_rounded),
            label: const Text('Instalar'),
          ),
        ],
      );
    }
    final progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null;
    return AlertDialog(
      icon: Icon(
          _error == null ? Icons.downloading_rounded : Icons.error_outline),
      title: Text(_error == null
          ? 'Baixando ${widget.release.version}'
          : 'Falha na atualização'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_error ??
                'O instalador será aberto assim que o download terminar.'),
            if (_error == null) ...[
              const SizedBox(height: 18),
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 8),
              Text(_total > 0
                  ? '${(_received / 1048576).toStringAsFixed(1)} MB de ${(_total / 1048576).toStringAsFixed(1)} MB'
                  : '${(_received / 1048576).toStringAsFixed(1)} MB baixados'),
            ],
          ],
        ),
      ),
      actions: _error == null
          ? null
          : [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Fechar')),
              FilledButton.icon(
                onPressed: _downloadAndInstall,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Tentar novamente'),
              ),
            ],
    );
  }
}
