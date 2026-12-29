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
                    size: 42,
                    color: c.accent,
                    trackColor: c.line,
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

/// Precision dual-ring spinner with a tapered glowing arc, leading bead,
/// and subtle counter-rotating inner arc. Respects reduced-motion settings.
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
  late final Animation<double> _reverseTurns;
  bool _canAnimate = true;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _reverseTurns = Tween<double>(begin: 0.0, end: -1.0).animate(_ctrl);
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
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          // Static delicate track + soft ambient ring.
          CustomPaint(
            size: Size.square(widget.size),
            painter: _SpinnerTrackPainter(
              color: widget.color,
              trackColor: widget.trackColor,
            ),
          ),
          // Counter-rotating thin inner arc for instrument depth.
          RotationTransition(
            turns: _reverseTurns,
            child: CustomPaint(
              size: Size.square(widget.size),
              painter: _InnerArcPainter(color: widget.color),
            ),
          ),
          // Primary tapered outer arc with leading highlight bead.
          RotationTransition(
            turns: _ctrl,
            child: CustomPaint(
              size: Size.square(widget.size),
              painter: _RingSpinnerPainter(color: widget.color),
            ),
          ),
          // Tiny centered anchor dot.
          Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.color.withValues(alpha: 0.75),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpinnerTrackPainter extends CustomPainter {
  const _SpinnerTrackPainter({required this.color, required this.trackColor});

  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    const outerStroke = 1.6;
    final center = (Offset.zero & size).center;
    final outerRadius = (size.shortestSide - 8.0) / 2;

    // Soft outer hairline track.
    canvas.drawCircle(
      center,
      outerRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = outerStroke
        ..color = trackColor.withValues(alpha: 0.45),
    );

    // Subtle inner hairline track.
    canvas.drawCircle(
      center,
      outerRadius * 0.62,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = trackColor.withValues(alpha: 0.25),
    );
  }

  @override
  bool shouldRepaint(covariant _SpinnerTrackPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.trackColor != trackColor;
}

class _InnerArcPainter extends CustomPainter {
  const _InnerArcPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = (Offset.zero & size).center;
    final radius = ((size.shortestSide - 8.0) / 2) * 0.62;
    final arcRect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawArc(
      arcRect,
      0,
      math.pi * 0.55,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..color = color.withValues(alpha: 0.45),
    );
  }

  @override
  bool shouldRepaint(covariant _InnerArcPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _RingSpinnerPainter extends CustomPainter {
  const _RingSpinnerPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.8;
    const sweep = math.pi * 1.35;
    final center = (Offset.zero & size).center;
    final radius = (size.shortestSide - 8.0) / 2;
    final arcRect = Rect.fromCircle(center: center, radius: radius);

    final sweepPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: sweep,
        colors: <Color>[
          color.withValues(alpha: 0.0),
          color.withValues(alpha: 0.30),
          color,
        ],
        stops: const <double>[0.0, 0.55, 1.0],
      ).createShader(arcRect);
    canvas.drawArc(arcRect, 0, sweep, false, sweepPaint);

    // Soft halo + crisp leading bead at the head of the arc.
    final tip = Offset(
      center.dx + math.cos(sweep) * radius,
      center.dy + math.sin(sweep) * radius,
    );
    canvas.drawCircle(
      tip,
      3.8,
      Paint()..color = color.withValues(alpha: 0.22),
    );
    canvas.drawCircle(
      tip,
      1.8,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _RingSpinnerPainter oldDelegate) =>
      oldDelegate.color != color;
}
