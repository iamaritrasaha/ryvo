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
    final effectiveSplash =
        widget.minSplashDuration ??
        (widget.enableRoomTimers
            ? const Duration(milliseconds: 1600)
            : Duration.zero);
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
                const SizedBox(height: 22),
                RepaintBoundary(
                  child: _RyvoRingSpinner(
                    size: 38,
                    color: c.accent,
                    trackColor: c.lineStrong,
                  ),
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

/// Minimal 8-segment rotary ring echoing Ryvo's 8-switch room plate.
/// Cached on a single GPU layer and rotated smoothly via [RotationTransition]
/// (zero per-frame canvas repaints). Respects reduced-motion settings.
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
  bool _canAnimate = true;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _canAnimate =
        TickerMode.valuesOf(context).enabled &&
        !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);
    if (_canAnimate) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else {
      _ctrl.stop();
    }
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
    const count = 8;
    const stroke = 3.2;
    const gap = 0.28;
    const segSweep = (2 * math.pi / count) - gap;
    final center = (Offset.zero & size).center;
    final radius = (size.shortestSide - stroke) / 2;
    final arcRect = Rect.fromCircle(center: center, radius: radius);

    // Subtle phosphor trail behind the leading segment (clockwise).
    const weights = <double>[1.0, 0.72, 0.46, 0.26, 0.12, 0.0, 0.0, 0.0];
    final baseTrack = trackColor.withValues(alpha: 0.48);

    for (var i = 0; i < count; i++) {
      final startAngle = -math.pi / 2 - i * (2 * math.pi / count) + gap / 2;
      final segColor = Color.lerp(baseTrack, color, weights[i])!;
      canvas.drawArc(
        arcRect,
        startAngle,
        segSweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..color = segColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingSpinnerPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.trackColor != trackColor;
}
