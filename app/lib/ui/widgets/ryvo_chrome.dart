import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

/// Compact bordered icon/text button matching `.tool-btn` in ryvo.css.
class RyvoToolButton extends StatelessWidget {
  const RyvoToolButton({
    super.key,
    required this.onPressed,
    required this.tooltip,
    required this.child,
    this.active = false,
  });

  final VoidCallback? onPressed;
  final String tooltip;
  final Widget child;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final dur = RyvoMotion.of(context, RyvoMotion.quick);
    return Tooltip(
      message: tooltip,
      child: RyvoPressScale(
        scale: 0.92,
        enabled: onPressed != null,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(8),
            child: AnimatedContainer(
              duration: dur,
              curve: RyvoMotion.curve,
              height: 40,
              constraints: const BoxConstraints(minWidth: 40),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: active ? c.accent : c.tile,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: active ? c.accent : c.line),
              ),
              alignment: Alignment.center,
              child: DefaultTextStyle.merge(
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: active ? c.accentInk : c.ink,
                ),
                child: IconTheme.merge(
                  data: IconThemeData(
                    size: 16,
                    color: active ? c.accentInk : c.ink,
                  ),
                  child: AnimatedSwitcher(
                    duration: dur,
                    child: KeyedSubtree(
                      key: ValueKey<String>('$active-${child.runtimeType}'),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Live status dot + monospace label matching `.conn-pill`.
class RyvoStatusPill extends StatelessWidget {
  const RyvoStatusPill({
    super.key,
    required this.label,
    required this.color,
    required this.haloColor,
  });

  final String label;
  final Color color;
  final Color haloColor;

  @override
  Widget build(BuildContext context) {
    final dur = RyvoMotion.of(context, RyvoMotion.standard);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        AnimatedContainer(
          duration: dur,
          curve: RyvoMotion.curve,
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            boxShadow: <BoxShadow>[
              BoxShadow(color: haloColor, spreadRadius: 3),
            ],
          ),
        ),
        const SizedBox(width: 7),
        RyvoAnimatedValue(
          valueKey: label,
          duration: RyvoMotion.quick,
          child: Text(
            label.toUpperCase(),
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

/// Ryvo-styled modal dialog matching the Room Plate & Sheet chrome
/// (14px radius, 1px hairline border, monospace uppercase title) instead of
/// default Material / Google-style rounded alert dialogs.
Future<T?> showRyvoDialog<T>({
  required BuildContext context,
  required String title,
  required Widget content,
  List<Widget> actions = const <Widget>[],
  bool barrierDismissible = true,
  String? eyebrow,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    transitionDuration: RyvoMotion.of(context, RyvoMotion.quick),
    pageBuilder: (ctx, _, _) {
      final c = RyvoColors.of(ctx);
      final inset = MediaQuery.viewInsetsOf(ctx);
      return SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              20,
              20,
              20 + inset.bottom,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Material(
                color: c.plate,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: c.lineStrong),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                      decoration: BoxDecoration(
                        color: c.bgSubtle,
                        border: Border(bottom: BorderSide(color: c.line)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          if (eyebrow != null && eyebrow.isNotEmpty) ...<Widget>[
                            Text(
                              eyebrow.toUpperCase(),
                              style: RyvoTheme.monoBase.copyWith(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                                color: c.ink3,
                              ),
                            ),
                            const SizedBox(height: 3),
                          ],
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                        child: content,
                      ),
                    ),
                    if (actions.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                        decoration: BoxDecoration(
                          border: Border(top: BorderSide(color: c.line)),
                        ),
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: actions,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (ctx, anim, _, child) {
      if (RyvoMotion.of(ctx, RyvoMotion.quick) == Duration.zero) return child;
      final curved = CurvedAnimation(parent: anim, curve: RyvoMotion.curve);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Connection security disclosure panel used on sign-in and connection settings.
class RyvoHttpRiskNotice extends StatelessWidget {
  const RyvoHttpRiskNotice({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: c.bgSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.lineStrong),
      ),
      child: RichText(
        text: TextSpan(
          style: TextStyle(fontSize: 11.5, height: 1.4, color: c.ink2),
          children: <TextSpan>[
            TextSpan(
              text: 'Security note: ',
              style: TextStyle(fontWeight: FontWeight.w700, color: c.warn),
            ),
            TextSpan(text: text),
          ],
        ),
      ),
    );
  }
}
