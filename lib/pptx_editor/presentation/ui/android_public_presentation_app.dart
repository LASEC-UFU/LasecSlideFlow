import 'package:flutter/material.dart';

import '../domain/dashboard_runtime_bridge.dart';
import '../domain/presentation_session.dart';
import '../infrastructure/presentation_package.dart';
import '../infrastructure/presentation_payload_file.dart';
import '../infrastructure/presentation_window_bridge.dart';
import 'document_player.dart';

/// Root of the audience engine Android shows on an external display
/// (`android.app.Presentation`). Like the desktop public window it holds
/// only the audience canvas; the tablet keeps controls and speaker notes.
/// The presenter closes it, so this side never tears the display down.
class AndroidPublicPresentationApp extends StatefulWidget {
  const AndroidPublicPresentationApp({
    super.key,
    required this.presentationPath,
    this.quizServerUrl = '',
  });

  final String presentationPath;
  final String quizServerUrl;

  @override
  State<AndroidPublicPresentationApp> createState() =>
      _AndroidPublicPresentationAppState();
}

class _AndroidPublicPresentationAppState
    extends State<AndroidPublicPresentationApp> {
  PresentationSession? _session;
  PresentationWindowBridge? _bridge;
  Object? _error;
  final DashboardPresentationCommandBus _dashboardCommands =
      DashboardPresentationCommandBus();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await readPresentationPayload(widget.presentationPath);
      final document = PresentationPackage().decode(bytes);
      final session = PresentationSession(document);
      final bridge = PresentationWindowBridge(
        session,
        onClose: _release,
        onDashboardCommand: _dashboardCommands.dispatch,
      );
      await bridge.attach();
      if (!mounted) {
        await bridge.detach();
        session.dispose();
        return;
      }
      setState(() {
        _session = session;
        _bridge = bridge;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  /// Unmounts the player (and its WebViews) before the presenter destroys
  /// this engine.
  Future<void> _release() async {
    final session = _session;
    if (mounted) {
      setState(() => _session = null);
      await WidgetsBinding.instance.endOfFrame;
    }
    await _bridge?.detach();
    _bridge = null;
    session?.dispose();
  }

  @override
  void dispose() {
    _bridge?.detach();
    _session?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    if (session != null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        home: DocumentPlayer(
          document: session.document,
          quizServerUrl: widget.quizServerUrl,
          session: session,
          audienceMode: true,
          dashboardCommandBus: _dashboardCommands,
          onDashboardCommand: (command) =>
              _bridge!.sendDashboardCommand(command),
          // Nobody touches the projector: the tablet ends the show.
          onExit: () {},
        ),
      );
    }
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator(color: Colors.white)
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Não foi possível abrir a apresentação.\n$_error',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
        ),
      ),
    );
  }
}
