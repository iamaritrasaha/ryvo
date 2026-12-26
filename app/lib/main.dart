import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/main_shell_screen.dart';
import 'package:ryvo/ui/sign_in_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await RyvoPrefs.load();
  final controller = RyvoSessionController(
    prefs: prefs,
    secrets: FlutterSecretStore(),
    api: RyvoApiClient(),
    discovery: AndroidNsdDiscovery(),
  );
  runApp(RyvoApp(controller: controller));
  unawaited(controller.boot());
}

class RyvoApp extends StatefulWidget {
  const RyvoApp({
    super.key,
    required this.controller,
    this.sseFactory,
    this.enableRoomTimers = true,
  });

  final RyvoSessionController controller;
  final RyvoEventStream Function()? sseFactory;
  final bool enableRoomTimers;

  @override
  State<RyvoApp> createState() => _RyvoAppState();
}

class _RyvoAppState extends State<RyvoApp> {
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'Ryvo',
          debugShowCheckedModeBanner: false,
          theme: RyvoTheme.light(),
          darkTheme: RyvoTheme.dark(),
          themeMode: widget.controller.themeMode,
          home: _RyvoHomeGate(
            controller: widget.controller,
            sseFactory: widget.sseFactory,
            enableRoomTimers: widget.enableRoomTimers,
          ),
        );
      },
    );
  }
}

class _RyvoHomeGate extends StatelessWidget {
  const _RyvoHomeGate({
    required this.controller,
    this.sseFactory,
    this.enableRoomTimers = true,
  });

  final RyvoSessionController controller;
  final RyvoEventStream Function()? sseFactory;
  final bool enableRoomTimers;

  @override
  Widget build(BuildContext context) {
    if (controller.booting) {
      final c = RyvoColors.of(context);
      return Scaffold(
        backgroundColor: c.bg,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                'RYVO',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 3.2,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: c.accent,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (controller.isAuthenticated) {
      return MainShellScreen(
        controller: controller,
        sseFactory: sseFactory,
        enableRoomTimers: enableRoomTimers,
      );
    }
    return SignInScreen(controller: controller);
  }
}
