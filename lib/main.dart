import 'dart:convert';
import 'dart:ui' show DartPluginRegistrant;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';

import 'core/bootstrap/dashboard_pack_command.dart';
import 'core/bootstrap/default_app_factory.dart';
import 'core/bootstrap/embedded_quiz_host.dart';
import 'core/bootstrap/embedded_dashboard_host.dart';
import 'core/bootstrap/embedded_python_host.dart';
import 'pptx_editor/presentation/ui/android_public_presentation_app.dart';
import 'pptx_editor/presentation/ui/public_presentation_app.dart';

/// Entry point of the audience engine that MainActivity runs on an external
/// Android display (Presentation API). Not used on other platforms.
@pragma('vm:entry-point')
Future<void> publicPresentationMain(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  var path = '';
  var quizServerUrl = '';
  try {
    final decoded = jsonDecode(arguments.isEmpty ? '{}' : arguments.first);
    if (decoded is Map) {
      if (decoded['presentationPath'] is String) {
        path = decoded['presentationPath'] as String;
      }
      if (decoded['quizServerUrl'] is String) {
        quizServerUrl = decoded['quizServerUrl'] as String;
      }
    }
  } catch (_) {
    // An empty path shows the error screen below.
  }
  runApp(AndroidPublicPresentationApp(
    presentationPath: path,
    quizServerUrl: quizServerUrl,
  ));
}

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (arguments.isNotEmpty && arguments.first == 'multi_window') {
    // Initialize Dart plugins in this engine as well as native plugins from
    // the desktop_multi_window window-created callback.
    DartPluginRegistrant.ensureInitialized();
    // Let native registration finish before this engine invokes plugins.
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }
  // Command line packing for the PowerPoint add-in; exits, no window.
  if (await runDashboardPackCommand(arguments)) return;
  final embeddedHost = await buildEmbeddedQuizHost(arguments);
  if (embeddedHost != null) {
    runApp(embeddedHost);
    return;
  }
  final embeddedPython = await buildEmbeddedPythonHost(arguments);
  if (embeddedPython != null) {
    runApp(embeddedPython);
    return;
  }
  final embeddedDashboard = await buildEmbeddedDashboardHost(arguments);
  if (embeddedDashboard != null) {
    runApp(embeddedDashboard);
    return;
  }
  try {
    final controller = await WindowController.fromCurrentEngine();
    final arguments = jsonDecode(controller.arguments);
    if (arguments is Map && arguments['role'] == 'publicPresentation') {
      final id = arguments['presentationId'];
      final displayId = arguments['displayId'];
      final bounds = arguments['bounds'];
      if (id is String &&
          id.isNotEmpty &&
          displayId is String &&
          bounds is List &&
          bounds.length == 4 &&
          bounds.every((v) => v is num)) {
        runApp(PublicPresentationApp(
          presentationId: id,
          quizServerUrl: arguments['quizServerUrl'] is String
              ? arguments['quizServerUrl'] as String
              : '',
          displayId: displayId,
          displayBounds: Rect.fromLTWH(
            (bounds[0] as num).toDouble(),
            (bounds[1] as num).toDouble(),
            (bounds[2] as num).toDouble(),
            (bounds[3] as num).toDouble(),
          ),
        ));
        return;
      }
    }
  } catch (_) {
    // The initial application engine is not a desktop_multi_window child.
  }
  runApp(const _BootstrapApp());
}

class _BootstrapApp extends StatefulWidget {
  const _BootstrapApp();

  @override
  State<_BootstrapApp> createState() => _BootstrapAppState();
}

class _BootstrapAppState extends State<_BootstrapApp> {
  late Future<Widget> _application;

  @override
  void initState() {
    super.initState();
    _application = buildDefaultApp();
  }

  void _retry() {
    setState(() => _application = buildDefaultApp());
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Widget>(
      future: _application,
      builder: (context, snapshot) {
        if (snapshot.hasData) return snapshot.data!;
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: snapshot.hasError
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.error_outline, size: 48),
                          const SizedBox(height: 16),
                          const Text(
                            'Não foi possível iniciar o LasecSlideFlow.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '${snapshot.error}',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            onPressed: _retry,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Tentar novamente'),
                          ),
                        ],
                      )
                    : const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 16),
                          Text('Iniciando LasecSlideFlow…'),
                        ],
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}
