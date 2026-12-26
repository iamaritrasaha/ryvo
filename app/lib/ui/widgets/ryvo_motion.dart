import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Shared hardware-inspired motion tokens for Ryvo.
/// Every animation is finite and respects `MediaQuery.disableAnimationsOf`.
abstract final class RyvoMotion {
  static const Duration quick = Duration(milliseconds: 140);
  static const Duration standard = Duration(milliseconds: 220);
  static const Duration smooth = Duration(milliseconds: 300);
  static const Curve curve = Curves.easeOutCubic;
  static const Curve emphasized = Curves.easeOutQuart;
  static const Curve snappy = Curves.easeOutBack;

  static Duration of(BuildContext context, Duration base) {
    final mq = MediaQuery.maybeOf(context);
    if (mq != null && mq.disableAnimations) return Duration.zero;
    return base;
  }
}

/// Subtle physical press-down scale used on tiles and buttons.
class RyvoPressScale extends StatefulWidget {
  const RyvoPressScale({
    super.key,
    required this.child,
    this.scale = 0.965,
    this.enabled = true,
  });

  final Widget child;
  final double scale;
  final bool enabled;

  @override
  State<RyvoPressScale> createState() => _RyvoPressScaleState();
}

class _RyvoPressScaleState extends State<RyvoPressScale> {
  bool _down = false;

  void _set(bool v) {
    if (!widget.enabled || _down == v) return;
    setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1.0,
        duration: RyvoMotion.of(
          context,
          _down ? const Duration(milliseconds: 80) : RyvoMotion.quick,
        ),
        curve: _down ? Curves.easeOut : RyvoMotion.snappy,
        child: widget.child,
      ),
    );
  }
}

/// Finite entrance fade + vertical lift with optional short stagger delay.
class RyvoReveal extends StatefulWidget {
  const RyvoReveal({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.offsetY = 12,
    this.duration = RyvoMotion.smooth,
  });

  final Widget child;
  final Duration delay;
  final double offsetY;
  final Duration duration;

  @override
  State<RyvoReveal> createState() => _RyvoRevealState();
}

class _RyvoRevealState extends State<RyvoReveal> {
  bool _shown = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.delay == Duration.zero) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _shown = true);
      });
    } else {
      _timer = Timer(widget.delay, () {
        if (mounted) setState(() => _shown = true);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dur = RyvoMotion.of(context, widget.duration);
    if (dur == Duration.zero) return widget.child;
    return AnimatedOpacity(
      opacity: _shown ? 1.0 : 0.0,
      duration: dur,
      curve: RyvoMotion.curve,
      child: AnimatedSlide(
        offset: _shown ? Offset.zero : Offset(0, widget.offsetY / 100.0),
        duration: dur,
        curve: RyvoMotion.emphasized,
        child: widget.child,
      ),
    );
  }
}

/// Smooth expand/collapse panel without abrupt height jumps.
class RyvoCollapsible extends StatelessWidget {
  const RyvoCollapsible({
    super.key,
    required this.open,
    required this.child,
    this.duration = RyvoMotion.standard,
  });

  final bool open;
  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final dur = RyvoMotion.of(context, duration);
    return AnimatedSize(
      duration: dur,
      curve: RyvoMotion.curve,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: dur,
        switchInCurve: RyvoMotion.curve,
        switchOutCurve: Curves.easeIn,
        child: open
            ? KeyedSubtree(key: const ValueKey<bool>(true), child: child)
            : const SizedBox.shrink(key: ValueKey<bool>(false)),
      ),
    );
  }
}

/// Smooth fade + gentle slide transition for live value updates.
class RyvoAnimatedValue extends StatelessWidget {
  const RyvoAnimatedValue({
    super.key,
    required this.valueKey,
    required this.child,
    this.duration = RyvoMotion.quick,
  });

  final Object valueKey;
  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final dur = RyvoMotion.of(context, duration);
    if (dur == Duration.zero) return child;
    return AnimatedSwitcher(
      duration: dur,
      switchInCurve: RyvoMotion.curve,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (w, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.14),
            end: Offset.zero,
          ).animate(anim),
          child: w,
        ),
      ),
      child: KeyedSubtree(key: ValueKey<Object>(valueKey), child: child),
    );
  }
}

/// Subtle slide + fade page route matching Ryvo's crisp motion feel.
class RyvoPageRoute<T> extends PageRouteBuilder<T> {
  RyvoPageRoute({required WidgetBuilder builder})
    : super(
        transitionDuration: RyvoMotion.smooth,
        reverseTransitionDuration: RyvoMotion.standard,
        pageBuilder: (context, _, _) => builder(context),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          if (RyvoMotion.of(context, RyvoMotion.smooth) == Duration.zero) {
            return child;
          }
          final curved = CurvedAnimation(
            parent: animation,
            curve: RyvoMotion.emphasized,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.06, 0),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      );
}
