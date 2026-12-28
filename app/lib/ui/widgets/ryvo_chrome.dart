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
              height: 36,
              constraints: const BoxConstraints(minWidth: 36),
              padding: const EdgeInsets.symmetric(horizontal: 9),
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
