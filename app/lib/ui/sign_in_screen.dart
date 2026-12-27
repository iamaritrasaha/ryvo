import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/local_http_policy.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/june/june_identity_manager.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/june_standalone_screen.dart';
import 'package:ryvo/ui/pair_wizard_screen.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

enum _ArcState { split, up, down }

/// Welcoming dual-world entry screen separating **Ryvo** (room controller)
/// and **June** (standalone AI companion) with a smooth, GPU-friendly arc.
///
/// Gesture semantics (Literal Push):
///  - Tap the **upper** half (Ryvo side) -> arc glides **up** into a compact
///    Ryvo cap, opening June full-stage below.
///  - Tap the **lower** half (June side) -> arc glides **down** into a compact
///    June dock, opening Ryvo pairing & sign-in above.
///  - Tap the collapsed cap, collapsed dock, arc handle, or Reset button ->
///    arc springs smoothly back to the balanced split welcome view.
///  - Drag vertically on the arc handle, cap, or dock to scrub and snap.
class SignInScreen extends StatefulWidget {
  const SignInScreen({
    super.key,
    required this.controller,
    this.juneIdentity,
  });

  final RyvoSessionController controller;

  /// Optional June identity manager forwarded to the standalone June
  /// screen (never gates opening or using June).
  final JuneIdentityManager? juneIdentity;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  late final AnimationController _arcCtrl;
  late final ValueNotifier<double> _arcPos;

  bool _obscurePassword = true;
  bool _urlEditedByUser = false;
  DiscoveredDevice? _selectedDevice;

  // Normalized arc progress in [0.0, 1.0]:
  //   0.0 = collapsed UP   (June open)
  //   0.5 = balanced SPLIT (welcome)
  //   1.0 = collapsed DOWN (Ryvo open)
  _ArcState _arcState = _ArcState.split;
  double _animFrom = 0.5;
  double _animTo = 0.5;
  bool _dragging = false;
  String? _lastAuthErrorSeen;

  static const double _posUp = 0.0;
  static const double _posSplit = 0.5;
  static const double _posDown = 1.0;
  static const Cubic _arcCurve = Cubic(0.22, 1.0, 0.36, 1.0);

  static double _posOf(_ArcState s) => switch (s) {
    _ArcState.up => _posUp,
    _ArcState.split => _posSplit,
    _ArcState.down => _posDown,
  };

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: widget.controller.savedUrl);
    _userCtrl = TextEditingController(text: widget.controller.savedUsername);
    _passCtrl = TextEditingController();

    _lastAuthErrorSeen = widget.controller.authError;
    final startDown = widget.controller.authError != null;
    if (startDown) {
      _arcState = _ArcState.down;
      _animFrom = _posDown;
      _animTo = _posDown;
    }
    _arcPos = ValueNotifier<double>(startDown ? _posDown : _posSplit);
    _arcCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    )..addListener(_onArcTick);

    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _arcCtrl.removeListener(_onArcTick);
    _arcCtrl.dispose();
    _arcPos.dispose();
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.clear();
    _passCtrl.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final err = widget.controller.authError;
    if (err != null && err != _lastAuthErrorSeen) {
      _lastAuthErrorSeen = err;
      if (_arcState != _ArcState.down) {
        _animateTo(_ArcState.down);
      }
    } else if (err == null) {
      _lastAuthErrorSeen = null;
    }
  }

  /// Updates ONLY the ValueNotifier (zero Scaffold/content rebuilds per frame).
  void _onArcTick() {
    if (_dragging) return;
    final t = _arcCurve.transform(_arcCtrl.value);
    _arcPos.value = _animFrom + (_animTo - _animFrom) * t;
  }

  void _animateTo(_ArcState next) {
    FocusScope.of(context).unfocus();
    final target = _posOf(next);
    final dur = RyvoMotion.of(context, const Duration(milliseconds: 380));
    _animFrom = _arcPos.value;
    _animTo = target;
    if (_arcState != next) {
      setState(() => _arcState = next);
    }
    if (dur == Duration.zero) {
      _arcCtrl.stop();
      _arcPos.value = target;
      return;
    }
    _arcCtrl
      ..duration = dur
      ..forward(from: 0.0);
  }

  void _onDragStart(DragStartDetails _) {
    _arcCtrl.stop();
    _dragging = true;
  }

  void _onDragUpdate(DragUpdateDetails details, double travel) {
    _arcPos.value = (_arcPos.value + details.delta.dy / travel).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details) {
    _dragging = false;
    final vy = details.primaryVelocity ?? 0.0;
    final pos = _arcPos.value;
    final _ArcState target;
    if (vy < -320) {
      target = _ArcState.up;
    } else if (vy > 320) {
      target = _ArcState.down;
    } else if (pos < 0.30) {
      target = _ArcState.up;
    } else if (pos > 0.70) {
      target = _ArcState.down;
    } else {
      target = _ArcState.split;
    }
    _animateTo(target);
  }

  bool _resolveIsDark(BuildContext context, ThemeMode mode) {
    if (mode == ThemeMode.dark) return true;
    if (mode == ThemeMode.light) return false;
    return MediaQuery.platformBrightnessOf(context) == Brightness.dark;
  }

  Future<void> _toggleTheme(BuildContext context) async {
    final isDark = _resolveIsDark(context, widget.controller.themeMode);
    await widget.controller.setThemeMode(
      isDark ? ThemeMode.light : ThemeMode.dark,
    );
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final ok = await widget.controller.signIn(
      baseUrl: _urlCtrl.text,
      username: _userCtrl.text,
      password: _passCtrl.text,
      deviceName: _selectedDevice?.friendlyName,
      mac: _selectedDevice?.mac,
    );
    if (ok && mounted) {
      _passCtrl.clear();
    }
  }

  void _selectDevice(DiscoveredDevice device) {
    setState(() {
      _selectedDevice = device;
      _urlEditedByUser = false;
      _urlCtrl.text = device.baseUrl;
    });
  }

  Widget _buildAuthErrorBanner(RyvoColors c, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: c.dangerSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.dangerLine),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          color: c.danger,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  void _openJune() {
    Navigator.of(context).push(
      RyvoPageRoute<void>(
        builder: (_) => JuneStandaloneScreen(
          prefs: widget.controller.prefs,
          secrets: widget.controller.secrets,
          juneIdentity: widget.juneIdentity,
        ),
      ),
    );
  }

  void _openPairWizard() {
    Navigator.of(context).push(
      RyvoPageRoute<bool>(
        builder: (_) => PairWizardScreen(
          prefs: widget.controller.prefs,
          secrets: widget.controller.secrets,
          onActivatePairedSession: widget.controller.activatePairedSession,
          readAuthError: () => widget.controller.authError,
          onToggleTheme: () => _toggleTheme(context),
        ),
      ),
    );
  }

  static String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final isDark = _resolveIsDark(context, ctrl.themeMode);
        final media = MediaQuery.of(context);

        // Preserve dramatic high contrast across the arc in BOTH themes by
        // inverting polarity:
        //   - Light mode: warm cream Ryvo (top)  / deep obsidian June (bottom)
        //   - Dark mode:  deep obsidian Ryvo (top) / warm alabaster June (bottom)
        final c = isDark ? RyvoColors.dark : RyvoColors.light;
        final ryvoTop = isDark ? const Color(0xFF141613) : c.plate;
        final ryvoBot = isDark
            ? const Color(0xFF0C0D0B)
            : const Color(0xFFECE6DA);
        final juneTop = isDark
            ? const Color(0xFFEFEAE1)
            : const Color(0xFF23201D);
        final juneBot = isDark
            ? const Color(0xFFE2DBCF)
            : const Color(0xFF181614);
        final juneInk = isDark
            ? const Color(0xFF1A1816)
            : const Color(0xFFF5F1EA);
        final juneInk2 = isDark
            ? const Color(0xFF4D473F)
            : const Color(0xFFC2BCB0);
        final juneInk3 = isDark
            ? const Color(0xFF736C61)
            : const Color(0xFF8C867B);
        final juneCard = isDark
            ? Colors.white.withValues(alpha: 0.72)
            : Colors.white.withValues(alpha: 0.06);
        final juneLine = isDark
            ? const Color(0xFF1A1816).withValues(alpha: 0.14)
            : const Color(0xFFF5F1EA).withValues(alpha: 0.13);
        final juneAccent = isDark ? RyvoColors.light.accent : c.accent;
        final juneAccentInk = isDark ? Colors.white : c.accentInk;
        final handleFill = isDark
            ? const Color(0xFF1A1816)
            : const Color(0xFF23201D);

        return Theme(
          data: isDark ? RyvoTheme.dark() : RyvoTheme.light(),
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: isDark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark,
            child: Scaffold(
              key: ValueKey<String>(
                'sign-in-theme-${isDark ? 'dark' : 'light'}',
              ),
              backgroundColor: ryvoTop,
              body: LayoutBuilder(
              builder: (context, constraints) {
                final h = constraints.maxHeight;
                final w = constraints.maxWidth;
                final topPad = media.padding.top;
                final botPad = media.padding.bottom;

                final upSideY = math.max(topPad + 76.0, 96.0);
                final splitSideY = h * 0.525;
                final downSideY = h - math.max(botPad + 76.0, 92.0);
                final travel = math.max(1.0, downSideY - upSideY);
                final splitApexY = splitSideY - 39.0; // bow=78 -> apex = sideY - 39

                final panelDur = RyvoMotion.of(
                  context,
                  const Duration(milliseconds: 220),
                );
                final showSplit = _arcState == _ArcState.split;
                final showUp = _arcState == _ArcState.up;
                final showDown = _arcState == _ArcState.down;

                // Cached June layer: built once per state/theme change, NOT per frame!
                final cachedJuneLayer = RepaintBoundary(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[juneTop, juneBot],
                      ),
                    ),
                    child: Stack(
                      children: <Widget>[
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: const Alignment(0.42, 0.55),
                                radius: 0.9,
                                colors: <Color>[
                                  juneAccent.withValues(
                                    alpha: isDark ? 0.14 : 0.18,
                                  ),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: const Alignment(-0.55, 0.25),
                                radius: 0.75,
                                colors: <Color>[
                                  c.ok.withValues(
                                    alpha: isDark ? 0.07 : 0.09,
                                  ),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: splitSideY - 10,
                          left: 0,
                          right: 0,
                          bottom: botPad + 20,
                          child: IgnorePointer(
                            ignoring: !showSplit,
                            child: AnimatedOpacity(
                              opacity: showSplit ? 1.0 : 0.0,
                              duration: panelDur,
                              curve: RyvoMotion.curve,
                              child: _buildJuneSplitHero(
                                juneAccent: juneAccent,
                                juneInk: juneInk,
                                juneInk2: juneInk2,
                                juneInk3: juneInk3,
                                juneCard: juneCard,
                                juneLine: juneLine,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: upSideY + 12,
                          left: 0,
                          right: 0,
                          bottom: botPad + 14,
                          child: IgnorePointer(
                            ignoring: !showUp,
                            child: AnimatedOpacity(
                              opacity: showUp ? 1.0 : 0.0,
                              duration: panelDur,
                              curve: RyvoMotion.curve,
                              child: _buildJuneExpanded(
                                context,
                                isDark: isDark,
                                juneAccent: juneAccent,
                                juneAccentInk: juneAccentInk,
                                juneInk: juneInk,
                                juneInk2: juneInk2,
                                juneInk3: juneInk3,
                                juneCard: juneCard,
                                juneLine: juneLine,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: botPad,
                          height: math.max(64.0, h - (downSideY - 13.0) - botPad),
                          child: IgnorePointer(
                            ignoring: !showDown,
                            child: AnimatedOpacity(
                              opacity: showDown ? 1.0 : 0.0,
                              duration: panelDur,
                              curve: RyvoMotion.curve,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 22,
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Container(
                                      width: 10,
                                      height: 10,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: juneAccent,
                                      ),
                                    ),
                                    const SizedBox(width: 9),
                                    Text(
                                      'JUNE',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 2.8,
                                        color: juneInk,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '· Voice & memory',
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: juneInk3,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      'Pull up ↑',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: juneAccent,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );

                return Stack(
                  children: <Widget>[
                    // 1. Static Ryvo upper world background
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: <Color>[ryvoTop, ryvoBot],
                            ),
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: const Alignment(-0.55, -0.68),
                                radius: 0.95,
                                colors: <Color>[
                                  c.accent.withValues(
                                    alpha: isDark ? 0.16 : 0.10,
                                  ),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // 2. Split-state upper Ryvo hero content (below header bar)
                    Positioned(
                      top: topPad + 64,
                      left: 0,
                      right: 0,
                      bottom: math.max(0.0, h - (splitApexY - 8)),
                      child: IgnorePointer(
                        ignoring: !showSplit,
                        child: RepaintBoundary(
                          child: AnimatedOpacity(
                            opacity: showSplit ? 1.0 : 0.0,
                            duration: panelDur,
                            curve: RyvoMotion.curve,
                            child: _buildRyvoSplitHero(c: c, ctrl: ctrl),
                          ),
                        ),
                      ),
                    ),

                    // 3. Expanded Ryvo connect/pairing/sign-in panel (DOWN state)
                    Positioned(
                      top: topPad + 8,
                      left: 0,
                      right: 0,
                      bottom: math.max(0.0, h - (downSideY - 24)),
                      child: IgnorePointer(
                        ignoring: !showDown,
                        child: RepaintBoundary(
                          child: AnimatedOpacity(
                            opacity: showDown ? 1.0 : 0.0,
                            duration: panelDur,
                            curve: RyvoMotion.curve,
                            child: _buildRyvoExpanded(
                              context,
                              c: c,
                              isDark: isDark,
                              ctrl: ctrl,
                            ),
                          ),
                        ),
                      ),
                    ),

                    // 4. Collapsed top Ryvo cap visuals (UP state)
                    Positioned(
                      top: topPad + 2,
                      left: 0,
                      right: 0,
                      height: math.max(58.0, (upSideY - 14.0) - topPad - 2),
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: showUp ? 1.0 : 0.0,
                          duration: panelDur,
                          curve: RyvoMotion.curve,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 22),
                            child: Row(
                              children: <Widget>[
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: ctrl.discovered.isNotEmpty
                                        ? c.ok
                                        : c.accent,
                                  ),
                                ),
                                const SizedBox(width: 9),
                                Text(
                                  'RYVO',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 2.8,
                                    color: c.ink,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    ctrl.discovered.isNotEmpty
                                        ? '· ${ctrl.discovered.first.friendlyName}'
                                        : '· Tap to return',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: c.ink3,
                                    ),
                                  ),
                                ),
                                Text(
                                  'Pull down ↓',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: c.accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                    // 5. Arc-clipped June layer (ONLY clipper updates per frame!)
                    Positioned.fill(
                      child: ValueListenableBuilder<double>(
                        valueListenable: _arcPos,
                        child: cachedJuneLayer,
                        builder: (context, pos, child) {
                          final g = _arcGeometry(
                            pos,
                            upSideY,
                            splitSideY,
                            downSideY,
                          );
                          return ClipPath(
                            clipper: _JuneArcClipper(
                              sideY: g.sideY,
                              ctrlY: g.ctrlY,
                            ),
                            child: child,
                          );
                        },
                      ),
                    ),

                    // 6. Fast GPU-friendly arc seam + handle (NO MaskFilter.blur!)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: ValueListenableBuilder<double>(
                            valueListenable: _arcPos,
                            builder: (context, pos, _) {
                              final g = _arcGeometry(
                                pos,
                                upSideY,
                                splitSideY,
                                downSideY,
                              );
                              return CustomPaint(
                                painter: _ArcSeamPainter(
                                  sideY: g.sideY,
                                  ctrlY: g.ctrlY,
                                  seamColor: c.accent,
                                  handleFill: handleFill,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),

                    // 7. Split tap zones: zero dead strip along the arc!
                    if (showSplit) ...<Widget>[
                      Positioned(
                        top: topPad + 66,
                        left: 0,
                        right: 0,
                        height: math.max(0.0, splitApexY - (topPad + 66)),
                        child: GestureDetector(
                          key: const ValueKey<String>('arc-hit-upper'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _animateTo(_ArcState.up),
                          onVerticalDragStart: _onDragStart,
                          onVerticalDragUpdate: (d) => _onDragUpdate(d, travel),
                          onVerticalDragEnd: _onDragEnd,
                          child: const SizedBox.expand(),
                        ),
                      ),
                      Positioned(
                        top: splitApexY,
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: GestureDetector(
                          key: const ValueKey<String>('arc-hit-lower'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _animateTo(_ArcState.down),
                          onVerticalDragStart: _onDragStart,
                          onVerticalDragUpdate: (d) => _onDragUpdate(d, travel),
                          onVerticalDragEnd: _onDragEnd,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ],

                    // 8. Split header bar (greeting + LOCAL + theme toggle):
                    // placed ABOVE split tap zones so theme toggle is NEVER blocked!
                    if (showSplit)
                      Positioned(
                        top: topPad + 10,
                        left: 22,
                        right: 22,
                        child: _buildSplitHeader(
                          context,
                          c: c,
                          isDark: isDark,
                        ),
                      ),

                    // 9. Collapsed top cap hit zone (UP state)
                    if (showUp)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: upSideY + 8,
                        child: GestureDetector(
                          key: const ValueKey<String>('arc-cap-ryvo'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _animateTo(_ArcState.split),
                          onVerticalDragStart: _onDragStart,
                          onVerticalDragUpdate: (d) => _onDragUpdate(d, travel),
                          onVerticalDragEnd: _onDragEnd,
                          child: const SizedBox.expand(),
                        ),
                      ),

                    // 10. Collapsed bottom dock hit zone (DOWN state)
                    if (showDown)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: downSideY - 24,
                        bottom: 0,
                        child: GestureDetector(
                          key: const ValueKey<String>('arc-dock-june'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _animateTo(_ArcState.split),
                          onVerticalDragStart: _onDragStart,
                          onVerticalDragUpdate: (d) => _onDragUpdate(d, travel),
                          onVerticalDragEnd: _onDragEnd,
                          child: const SizedBox.expand(),
                        ),
                      ),

                    // 11. Center arc handle (tracks live arc position via ValueListenable)
                    ValueListenableBuilder<double>(
                      valueListenable: _arcPos,
                      builder: (context, pos, _) {
                        final g = _arcGeometry(
                          pos,
                          upSideY,
                          splitSideY,
                          downSideY,
                        );
                        return Positioned(
                          top: g.apexY - 24,
                          left: (w - 140) / 2,
                          width: 140,
                          height: 48,
                          child: GestureDetector(
                            key: const ValueKey<String>('arc-handle'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _animateTo(
                              _arcState == _ArcState.split
                                  ? _ArcState.up
                                  : _ArcState.split,
                            ),
                            onVerticalDragStart: _onDragStart,
                            onVerticalDragUpdate: (d) =>
                                _onDragUpdate(d, travel),
                            onVerticalDragEnd: _onDragEnd,
                            child: const SizedBox.expand(),
                          ),
                        );
                      },
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        );
      },
    );
  }

  static ({double sideY, double ctrlY, double apexY}) _arcGeometry(
    double pos,
    double upSideY,
    double splitSideY,
    double downSideY,
  ) {
    final double sideY;
    final double bow;
    if (pos <= 0.5) {
      final t = pos / 0.5;
      sideY = upSideY + (splitSideY - upSideY) * t;
      bow = 28.0 + (78.0 - 28.0) * t;
    } else {
      final t = (pos - 0.5) / 0.5;
      sideY = splitSideY + (downSideY - splitSideY) * t;
      bow = 78.0 + (26.0 - 78.0) * t;
    }
    final ctrlY = sideY - bow;
    final apexY = 0.5 * sideY + 0.5 * ctrlY;
    return (sideY: sideY, ctrlY: ctrlY, apexY: apexY);
  }

  Widget _buildSplitHeader(
    BuildContext context, {
    required RyvoColors c,
    required bool isDark,
  }) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                _greeting().toUpperCase(),
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.9,
                  color: c.ink3,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Welcome home',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: c.okSoft,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(shape: BoxShape.circle, color: c.ok),
              ),
              const SizedBox(width: 5),
              Text(
                'LOCAL',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.7,
                  color: c.ok,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        RyvoToolButton(
          key: const ValueKey<String>('sign-in-theme-toggle'),
          tooltip: 'Toggle light or dark mode',
          onPressed: () => _toggleTheme(context),
          child: Icon(
            isDark ? Icons.wb_sunny_outlined : Icons.dark_mode_outlined,
          ),
        ),
      ],
    );
  }

  Widget _buildRyvoSplitHero({
    required RyvoColors c,
    required RyvoSessionController ctrl,
  }) {
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: c.tile,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: c.line),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        _MiniKey(fill: c.accent, border: c.accent),
                        const SizedBox(width: 6),
                        _MiniKey(fill: c.accentSoft, border: c.line),
                        const SizedBox(width: 6),
                        _MiniKey(fill: c.bg, border: c.line),
                        const SizedBox(width: 6),
                        _MiniKey(fill: c.bg, border: c.line),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        _MiniKey(fill: c.bg, border: c.line),
                        const SizedBox(width: 6),
                        _MiniKey(fill: c.bg, border: c.line),
                        const SizedBox(width: 6),
                        _MiniKey(fill: c.okSoft, border: c.ok),
                        const SizedBox(width: 6),
                        _MiniKey(fill: c.bg, border: c.line),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'RYVO',
                style: TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 8,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                'Your room, calm and local.',
                style: TextStyle(
                  fontSize: 12.5,
                  letterSpacing: 0.3,
                  color: c.ink2,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: c.tile,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: c.line),
                ),
                child: Text(
                  ctrl.discovered.isNotEmpty
                      ? '↑ Tap upper arc · ${ctrl.discovered.length} board found'
                      : '↑ Tap upper arc to lift',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: ctrl.discovered.isNotEmpty ? c.ok : c.ink2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildJuneSplitHero({
    required Color juneAccent,
    required Color juneInk,
    required Color juneInk2,
    required Color juneInk3,
    required Color juneCard,
    required Color juneLine,
  }) {
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _JuneOrb(accent: juneAccent, size: 80),
              const SizedBox(height: 14),
              Text(
                'JUNE',
                style: TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 8,
                  color: juneInk,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                'Always here to listen, think & remember.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  letterSpacing: 0.2,
                  color: juneInk2,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: juneCard,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: juneLine),
                ),
                child: Text(
                  '↓ Tap lower arc to lower',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: juneInk2,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'EN · HI · BN · OFFLINE READY',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.4,
                  color: juneInk3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildJuneExpanded(
    BuildContext context, {
    required bool isDark,
    required Color juneAccent,
    required Color juneAccentInk,
    required Color juneInk,
    required Color juneInk2,
    required Color juneInk3,
    required Color juneCard,
    required Color juneLine,
  }) {
    const starters = <String>[
      '"What do you remember about my projects?"',
      '"Help me plan my study room lighting"',
      '"Review my uncertain memories"',
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              _JuneOrb(accent: juneAccent, size: 40),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'JUNE',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 3.5,
                        color: juneInk,
                      ),
                    ),
                    Text(
                      'Standalone · No controller needed',
                      style: TextStyle(fontSize: 12, color: juneInk3),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Toggle light or dark mode',
                onPressed: () => _toggleTheme(context),
                icon: Icon(
                  isDark ? Icons.wb_sunny_outlined : Icons.dark_mode_outlined,
                  size: 18,
                  color: juneInk2,
                ),
              ),
              TextButton(
                key: const ValueKey<String>('arc-reset-june'),
                onPressed: () => _animateTo(_ArcState.split),
                style: TextButton.styleFrom(
                  foregroundColor: juneInk2,
                  backgroundColor: juneCard,
                  side: BorderSide(color: juneLine),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                child: const Text(
                  'Reset',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: juneCard,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(6),
                topRight: Radius.circular(18),
                bottomLeft: Radius.circular(18),
                bottomRight: Radius.circular(18),
              ),
              border: Border.all(color: juneLine),
            ),
            child: Text(
              "Hi, I'm June. I can talk things through, remember what matters, "
              'and speak English, Hindi, or Bengali, even without your Ryvo '
              'board connected.',
              style: TextStyle(fontSize: 13.5, height: 1.48, color: juneInk),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'START WITH',
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: juneInk3,
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: <Widget>[
                for (final prompt in starters)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: juneCard,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: juneLine),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: _openJune,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  prompt,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: juneInk2,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '→',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: juneAccent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 48,
            child: RyvoPressScale(
              child: FilledButton.icon(
                onPressed: _openJune,
                style: FilledButton.styleFrom(
                  backgroundColor: juneAccent,
                  foregroundColor: juneAccentInk,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.forum_outlined, size: 18),
                label: const Text(
                  'Open June',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRyvoExpanded(
    BuildContext context, {
    required RyvoColors c,
    required bool isDark,
    required RyvoSessionController ctrl,
  }) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          'RYVO',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 3.0,
                            color: c.ink,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: c.okSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'LOCAL',
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                              color: c.ok,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Choose how you want to connect',
                      style: TextStyle(fontSize: 12, color: c.ink2),
                    ),
                  ],
                ),
              ),
              RyvoToolButton(
                tooltip: 'Toggle light or dark mode',
                onPressed: () => _toggleTheme(context),
                child: Icon(
                  isDark ? Icons.wb_sunny_outlined : Icons.dark_mode_outlined,
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                key: const ValueKey<String>('arc-reset-ryvo'),
                onPressed: () => _animateTo(_ArcState.split),
                style: TextButton.styleFrom(
                  foregroundColor: c.ink2,
                  backgroundColor: c.tile,
                  side: BorderSide(color: c.line),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                child: const Text(
                  'Reset',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: c.tile,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  'FOUND ON WI-FI',
                                  style: RyvoTheme.monoBase.copyWith(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.8,
                                    color: c.ink3,
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: ctrl.startDiscovery,
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  foregroundColor: c.accent,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                ),
                                icon: Icon(
                                  ctrl.scanning ? Icons.radar : Icons.refresh,
                                  size: 14,
                                ),
                                label: Text(
                                  ctrl.scanning ? 'Scanning…' : 'Scan',
                                  style: RyvoTheme.monoBase.copyWith(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          if (ctrl.discovered.isEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: c.bg,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: c.line),
                              ),
                              child: Text(
                                ctrl.discoveryError ??
                                    (ctrl.scanning
                                        ? 'Looking for Ryvo boards on your Wi-Fi… You can also enter the address below.'
                                        : 'No Ryvo boards found automatically. Enter the IP address below.'),
                                style: TextStyle(fontSize: 12, color: c.ink3),
                              ),
                            )
                          else
                            ...ctrl.discovered.map((device) {
                              final selected =
                                  _selectedDevice?.serviceName ==
                                      device.serviceName ||
                                  _urlCtrl.text.trim() == device.baseUrl;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 7),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => _selectDevice(device),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: selected ? c.accentSoft : c.bg,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: selected ? c.accent : c.line,
                                        width: selected ? 1.5 : 1,
                                      ),
                                    ),
                                    child: Row(
                                      children: <Widget>[
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: <Widget>[
                                              Text(
                                                device.friendlyName,
                                                style: TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: c.ink,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                device.subtitle,
                                                style: RyvoTheme.monoBase
                                                    .copyWith(
                                                      fontSize: 11,
                                                      color: c.ink2,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (selected)
                                          Text(
                                            'SELECTED',
                                            style: RyvoTheme.monoBase.copyWith(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: c.accent,
                                            ),
                                          )
                                        else
                                          Container(
                                            width: 30,
                                            height: 30,
                                            decoration: BoxDecoration(
                                              color: c.accentSoft,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Icon(
                                              Icons.arrow_forward_rounded,
                                              size: 16,
                                              color: c.accent,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                          const SizedBox(height: 4),
                          Text(
                            'Manual IP (e.g. 192.168.0.225) or hotspot '
                            '${RyvoConstants.fallbackApIp}.',
                            style: TextStyle(fontSize: 11.5, color: c.ink3),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (ctrl.hasStoredPairing) ...<Widget>[
                      SizedBox(
                        height: 48,
                        child: RyvoPressScale(
                          child: FilledButton.icon(
                            onPressed: ctrl.signingIn
                                ? null
                                : () {
                                    final typed = _urlCtrl.text.trim();
                                    final host =
                                        Uri.tryParse(
                                              typed.contains('://')
                                                  ? typed
                                                  : 'http://$typed',
                                            )?.host
                                            .toLowerCase() ??
                                        '';
                                    final isLocalIpv4 =
                                        RegExp(
                                          r'^\d{1,3}(\.\d{1,3}){3}$',
                                        ).hasMatch(host) &&
                                        LocalHttpPolicy.isLocalHost(host);
                                    final pairHost =
                                        ctrl.pairHostname?.toLowerCase() ?? '';
                                    final matchesPairHost =
                                        pairHost.isNotEmpty &&
                                        (_selectedDevice?.localHostname
                                                .toLowerCase() ==
                                            pairHost ||
                                            host == pairHost);
                                    final override =
                                        (typed.isNotEmpty &&
                                            ((_urlEditedByUser &&
                                                    isLocalIpv4) ||
                                                matchesPairHost))
                                        ? typed
                                        : null;
                                    ctrl.reconnectSavedPairing(
                                      overrideBaseUrl: override,
                                    );
                                  },
                            style: FilledButton.styleFrom(
                              backgroundColor: c.ok,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            icon: const Icon(Icons.lock_rounded, size: 18),
                            label: Text(
                              ctrl.signingIn
                                  ? 'Connecting…'
                                  : 'Reconnect paired Ryvo',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (ctrl.authError != null) ...<Widget>[
                        const SizedBox(height: 8),
                        _buildAuthErrorBanner(c, ctrl.authError!),
                      ],
                      const SizedBox(height: 10),
                    ],
                    SizedBox(
                      height: 48,
                      child: RyvoPressScale(
                        child: FilledButton.icon(
                          onPressed: _openPairWizard,
                          style: FilledButton.styleFrom(
                            backgroundColor: c.accent,
                            foregroundColor: c.accentInk,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: const Icon(Icons.qr_code_2, size: 19),
                          label: const Text(
                            'Pair a Ryvo board',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: c.plate,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  'MANUAL SIGN IN',
                                  style: RyvoTheme.monoBase.copyWith(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.8,
                                    color: c.ink2,
                                  ),
                                ),
                              ),
                              Text(
                                'Legacy Basic Auth',
                                style: TextStyle(fontSize: 11, color: c.ink3),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          const _FieldLabel('Device Address'),
                          const SizedBox(height: 5),
                          TextField(
                            controller: _urlCtrl,
                            keyboardType: TextInputType.url,
                            autocorrect: false,
                            enableSuggestions: false,
                            textInputAction: TextInputAction.next,
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 13,
                              color: c.ink,
                            ),
                            decoration: const InputDecoration(
                              hintText: 'http://ryvo-room1.local',
                            ),
                            onChanged: (_) {
                              _urlEditedByUser = true;
                              if (_selectedDevice != null) {
                                setState(() => _selectedDevice = null);
                              }
                            },
                          ),
                          const SizedBox(height: 10),
                          const _FieldLabel('Username'),
                          const SizedBox(height: 5),
                          TextField(
                            controller: _userCtrl,
                            autocorrect: false,
                            enableSuggestions: false,
                            textInputAction: TextInputAction.next,
                            style: TextStyle(fontSize: 14, color: c.ink),
                            decoration: const InputDecoration(hintText: 'ryvo'),
                          ),
                          const SizedBox(height: 10),
                          const _FieldLabel('Password'),
                          const SizedBox(height: 5),
                          TextField(
                            controller: _passCtrl,
                            obscureText: _obscurePassword,
                            autocorrect: false,
                            enableSuggestions: false,
                            textInputAction: TextInputAction.done,
                            style: TextStyle(fontSize: 14, color: c.ink),
                            onSubmitted: (_) => _submit(),
                            decoration: InputDecoration(
                              hintText: 'Ryvo web password',
                              suffixIcon: TextButton(
                                onPressed: () => setState(
                                  () => _obscurePassword = !_obscurePassword,
                                ),
                                child: Text(
                                  _obscurePassword ? 'SHOW' : 'HIDE',
                                  style: RyvoTheme.monoBase.copyWith(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: c.ink3,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (ctrl.authError != null &&
                              !ctrl.hasStoredPairing) ...<Widget>[
                            const SizedBox(height: 10),
                            _buildAuthErrorBanner(c, ctrl.authError!),
                          ],
                          const SizedBox(height: 13),
                          SizedBox(
                            height: 44,
                            child: RyvoPressScale(
                              enabled: !ctrl.signingIn,
                              child: FilledButton(
                                onPressed: ctrl.signingIn ? null : _submit,
                                style: FilledButton.styleFrom(
                                  backgroundColor: c.ink,
                                  foregroundColor: c.plate,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                child: ctrl.signingIn
                                    ? SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: c.plate,
                                        ),
                                      )
                                    : Text(
                                        'SIGN IN & VERIFY',
                                        style: RyvoTheme.monoBase.copyWith(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.9,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    const RyvoHttpRiskNotice(
                      text: RyvoConstants.localHttpRiskNote,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Legacy Basic Auth above is for private ryvo-room1-full builds. '
                      'Paired-only boards use QR / pairing code with encrypted /ryvo/v1/.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11.5, color: c.ink3),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _JuneArcClipper extends CustomClipper<Path> {
  const _JuneArcClipper({required this.sideY, required this.ctrlY});

  final double sideY;
  final double ctrlY;

  @override
  Path getClip(Size size) {
    return Path()
      ..moveTo(0, sideY)
      ..quadraticBezierTo(size.width / 2, ctrlY, size.width, sideY)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  bool shouldReclip(covariant _JuneArcClipper oldClipper) =>
      oldClipper.sideY != sideY || oldClipper.ctrlY != ctrlY;
}

/// Renders the glowing terracotta arc seam using fast layered translucent
/// strokes instead of an expensive per-frame `MaskFilter.blur` pass.
class _ArcSeamPainter extends CustomPainter {
  const _ArcSeamPainter({
    required this.sideY,
    required this.ctrlY,
    required this.seamColor,
    required this.handleFill,
  });

  final double sideY;
  final double ctrlY;
  final Color seamColor;
  final Color handleFill;

  @override
  void paint(Canvas canvas, Size size) {
    final midX = size.width / 2;
    final apexY = 0.5 * sideY + 0.5 * ctrlY;

    final path = Path()
      ..moveTo(0, sideY)
      ..quadraticBezierTo(midX, ctrlY, size.width, sideY);

    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14
        ..strokeCap = StrokeCap.round
        ..color = seamColor.withValues(alpha: 0.08),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round
        ..color = seamColor.withValues(alpha: 0.18),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = seamColor,
    );

    final handleRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(midX, apexY), width: 52, height: 10),
      const Radius.circular(5),
    );
    canvas.drawRRect(handleRect, Paint()..color = handleFill);
    canvas.drawRRect(
      handleRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = seamColor,
    );
    canvas.drawLine(
      Offset(midX - 10, apexY),
      Offset(midX + 10, apexY),
      Paint()
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFFF5F1EA).withValues(alpha: 0.85),
    );
  }

  @override
  bool shouldRepaint(covariant _ArcSeamPainter oldDelegate) =>
      oldDelegate.sideY != sideY ||
      oldDelegate.ctrlY != ctrlY ||
      oldDelegate.seamColor != seamColor ||
      oldDelegate.handleFill != handleFill;
}

class _JuneOrb extends StatelessWidget {
  const _JuneOrb({required this.accent, required this.size});

  final Color accent;
  final double size;

  @override
  Widget build(BuildContext context) {
    final coreSize = size * 0.60;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: accent.withValues(alpha: 0.28),
                width: 1.2,
              ),
            ),
          ),
          Container(
            width: size * 0.80,
            height: size * 0.80,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: accent.withValues(alpha: 0.50),
                width: 1.2,
              ),
            ),
          ),
          Container(
            width: coreSize,
            height: coreSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                center: const Alignment(-0.3, -0.35),
                colors: <Color>[
                  const Color(0xFFFFB58A),
                  accent,
                  const Color(0xFF7D2D0E),
                ],
                stops: const <double>[0.0, 0.62, 1.0],
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: accent.withValues(alpha: 0.36),
                  blurRadius: size * 0.32,
                  spreadRadius: 2,
                ),
              ],
            ),
            alignment: Alignment.center,
            child: Container(
              width: coreSize * 0.26,
              height: coreSize * 0.26,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFFFFF7F0).withValues(alpha: 0.90),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniKey extends StatelessWidget {
  const _MiniKey({required this.fill, required this.border});

  final Color fill;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: border),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Text(
      text.toUpperCase(),
      style: RyvoTheme.monoBase.copyWith(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.7,
        color: c.ink2,
      ),
    );
  }
}
