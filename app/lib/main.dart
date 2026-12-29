import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/june_identity_manager.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/main_shell_screen.dart';
import 'package:ryvo/ui/sign_in_screen.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await RyvoPrefs.load();
  final secrets = FlutterSecretStore();
  // App-level June identity: shared across standalone June and the
  // authenticated Ryvo shell for optional creator recognition without
  // gating access to June.
  final juneIdentity = JuneIdentityManager(secrets);
  await juneIdentity.init();
  final controller = RyvoSessionController(
    prefs: prefs,
    secrets: secrets,
    api: RyvoApiClient(),
    discovery: AndroidNsdDiscovery(),
  );
  runApp(
    RyvoApp(controller: controller, juneIdentity: juneIdentity),
  );
  unawaited(controller.boot());
}

class RyvoApp extends StatefulWidget {
  const RyvoApp({
    super.key,
    required this.controller,
    this.sseFactory,
    this.enableRoomTimers = true,
    this.minSplashDuration,
    this.juneIdentity,
  });

  final RyvoSessionController controller;
  final RyvoEventStream Function()? sseFactory;
  final bool enableRoomTimers;
  final Duration? minSplashDuration;

  /// Central June identity manager (principal / guest scoping). Null in
  /// tests: June then runs in legacy open mode, exactly as before the
  /// identity core existed.
  final JuneIdentityManager? juneIdentity;

  @override
  State<RyvoApp> createState() => _RyvoAppState();
}

class _RyvoAppState extends State<RyvoApp> {
  @override
  void dispose() {
    widget.controller.dispose();
    widget.juneIdentity?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveSplash = widget.minSplashDuration ?? Duration.zero;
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
            minSplashDuration: effectiveSplash,
            juneIdentity: widget.juneIdentity,
          ),
        );
      },
    );
  }
}

class _RyvoHomeGate extends StatefulWidget {
  const _RyvoHomeGate({
    required this.controller,
    this.sseFactory,
    this.enableRoomTimers = true,
    this.minSplashDuration = Duration.zero,
    this.juneIdentity,
  });

  final RyvoSessionController controller;
  final RyvoEventStream Function()? sseFactory;
  final bool enableRoomTimers;
  final Duration minSplashDuration;
  final JuneIdentityManager? juneIdentity;

  @override
  State<_RyvoHomeGate> createState() => _RyvoHomeGateState();
}

class _RyvoHomeGateState extends State<_RyvoHomeGate> {
  bool _splashHeld = false;
  Timer? _splashTimer;

  @override
  void initState() {
    super.initState();
    if (widget.minSplashDuration > Duration.zero) {
      _splashHeld = true;
      _splashTimer = Timer(widget.minSplashDuration, () {
        if (mounted) setState(() => _splashHeld = false);
      });
    }
  }

  @override
  void dispose() {
    _splashTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget screen;
    if (widget.controller.booting || _splashHeld) {
      final c = RyvoColors.of(context);
      screen = Scaffold(
        key: const ValueKey<String>('gate-boot'),
        backgroundColor: c.bg,
        body: Center(
          child: RyvoReveal(
            offsetY: 8,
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
                const SizedBox(height: 18),
                _RyvoRingSpinner(
                  size: 28,
                  color: c.accent,
                  trackColor: c.line,
                ),
              ],
            ),
          ),
        ),
      );
    } else if (widget.controller.isAuthenticated) {
      screen = MainShellScreen(
        key: const ValueKey<String>('gate-main'),
        controller: widget.controller,
        sseFactory: widget.sseFactory,
        enableRoomTimers: widget.enableRoomTimers,
        juneIdentity: widget.juneIdentity,
      );
    } else {
      screen = SignInScreen(
        key: const ValueKey<String>('gate-signin'),
        controller: widget.controller,
        juneIdentity: widget.juneIdentity,
      );
    }

    return AnimatedSwitcher(
      duration: RyvoMotion.of(context, RyvoMotion.smooth),
      switchInCurve: RyvoMotion.emphasized,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.985, end: 1.0).animate(anim),
          child: child,
        ),
      ),
      child: screen,
    );
  }
}

/// Crisp custom ring spinner with a soft track and tapered rounded arc.
class _RyvoRingSpinner extends StatefulWidget {
  const _RyvoRingSpinner({
    required this.size,
    required this.color,
    required this.trackColor,
  });

  final double size;
  final Color color;
  final Color trackColor;

  @override
  State<_RyvoRingSpinner> createState() => _RyvoRingSpinnerState();
}

class _RyvoRingSpinnerState extends State<_RyvoRingSpinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: RotationTransition(
        turns: _ctrl,
        child: CustomPaint(
          painter: _RingSpinnerPainter(
            color: widget.color,
            trackColor: widget.trackColor,
          ),
        ),
      ),
    );
  }
}

class _RingSpinnerPainter extends CustomPainter {
  const _RingSpinnerPainter({required this.color, required this.trackColor});

  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.6;
    final rect = Offset.zero & size;
    final center = rect.center;
    final radius = (size.shortestSide - stroke) / 2;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = trackColor.withValues(alpha: 0.45),
    );

    final arcRect = Rect.fromCircle(center: center, radius: radius);
    final sweepPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi * 1.45,
        colors: <Color>[
          color.withValues(alpha: 0.0),
          color.withValues(alpha: 0.35),
          color,
        ],
        stops: const <double>[0.0, 0.45, 1.0],
      ).createShader(arcRect);
    canvas.drawArc(arcRect, 0, math.pi * 1.45, false, sweepPaint);
  }

  @override
  bool shouldRepaint(covariant _RingSpinnerPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.trackColor != trackColor;
}
