import 'package:material_ui/material_ui.dart';

/// Design tokens matching firmware/web/ryvo.css exactly for light and dark modes.
@immutable
class RyvoColors extends ThemeExtension<RyvoColors> {
  const RyvoColors({
    required this.bg,
    required this.bgSubtle,
    required this.plate,
    required this.tile,
    required this.tileHover,
    required this.tileOn,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.line,
    required this.lineStrong,
    required this.accent,
    required this.accentSoft,
    required this.accentInk,
    required this.ok,
    required this.okSoft,
    required this.warn,
    required this.danger,
    required this.dangerSoft,
    required this.dangerLine,
    required this.ledOff,
  });

  final Color bg;
  final Color bgSubtle;
  final Color plate;
  final Color tile;
  final Color tileHover;
  final Color tileOn;
  final Color ink;
  final Color ink2;
  final Color ink3;
  final Color line;
  final Color lineStrong;
  final Color accent;
  final Color accentSoft;
  final Color accentInk;
  final Color ok;
  final Color okSoft;
  final Color warn;
  final Color danger;
  final Color dangerSoft;
  final Color dangerLine;
  final Color ledOff;

  static const RyvoColors light = RyvoColors(
    bg: Color(0xFFF3F0EA),
    bgSubtle: Color(0xFFE9E4DB),
    plate: Color(0xFFFBFAF7),
    tile: Color(0xFFFFFFFF),
    tileHover: Color(0xFFF7F4EE),
    tileOn: Color(0xFFFFF8F3),
    ink: Color(0xFF1A1816),
    ink2: Color(0xFF57524A),
    ink3: Color(0xFF837C71),
    line: Color(0xFFD6CFC3),
    lineStrong: Color(0xFFBFB6A6),
    accent: Color(0xFFD4551F),
    accentSoft: Color(0x1CD4551F),
    accentInk: Color(0xFFFFFFFF),
    ok: Color(0xFF1B7352),
    okSoft: Color(0x1C1B7352),
    warn: Color(0xFFA65400),
    danger: Color(0xFFB42318),
    dangerSoft: Color(0xFFFEF2F1),
    dangerLine: Color(0xFFF2B8B3),
    ledOff: Color(0xFFCDC6BA),
  );

  static const RyvoColors dark = RyvoColors(
    bg: Color(0xFF10110F),
    bgSubtle: Color(0xFF161815),
    plate: Color(0xFF171916),
    tile: Color(0xFF1D201C),
    tileHover: Color(0xFF232721),
    tileOn: Color(0xFF261E17),
    ink: Color(0xFFF1EEE8),
    ink2: Color(0xFFB4AEA3),
    ink3: Color(0xFF7F7A71),
    line: Color(0xFF2B2F29),
    lineStrong: Color(0xFF3E433B),
    accent: Color(0xFFF07B3F),
    accentSoft: Color(0x24F07B3F),
    accentInk: Color(0xFF1A1109),
    ok: Color(0xFF4CC38A),
    okSoft: Color(0x214CC38A),
    warn: Color(0xFFE8A449),
    danger: Color(0xFFFF7B72),
    dangerSoft: Color(0xFF2C1514),
    dangerLine: Color(0xFF6B2926),
    ledOff: Color(0xFF3A3F37),
  );

  static RyvoColors of(BuildContext context) {
    return Theme.of(context).extension<RyvoColors>() ?? light;
  }

  @override
  RyvoColors copyWith({
    Color? bg,
    Color? bgSubtle,
    Color? plate,
    Color? tile,
    Color? tileHover,
    Color? tileOn,
    Color? ink,
    Color? ink2,
    Color? ink3,
    Color? line,
    Color? lineStrong,
    Color? accent,
    Color? accentSoft,
    Color? accentInk,
    Color? ok,
    Color? okSoft,
    Color? warn,
    Color? danger,
    Color? dangerSoft,
    Color? dangerLine,
    Color? ledOff,
  }) {
    return RyvoColors(
      bg: bg ?? this.bg,
      bgSubtle: bgSubtle ?? this.bgSubtle,
      plate: plate ?? this.plate,
      tile: tile ?? this.tile,
      tileHover: tileHover ?? this.tileHover,
      tileOn: tileOn ?? this.tileOn,
      ink: ink ?? this.ink,
      ink2: ink2 ?? this.ink2,
      ink3: ink3 ?? this.ink3,
      line: line ?? this.line,
      lineStrong: lineStrong ?? this.lineStrong,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      accentInk: accentInk ?? this.accentInk,
      ok: ok ?? this.ok,
      okSoft: okSoft ?? this.okSoft,
      warn: warn ?? this.warn,
      danger: danger ?? this.danger,
      dangerSoft: dangerSoft ?? this.dangerSoft,
      dangerLine: dangerLine ?? this.dangerLine,
      ledOff: ledOff ?? this.ledOff,
    );
  }

  @override
  RyvoColors lerp(ThemeExtension<RyvoColors>? other, double t) {
    if (other is! RyvoColors) return this;
    return RyvoColors(
      bg: Color.lerp(bg, other.bg, t)!,
      bgSubtle: Color.lerp(bgSubtle, other.bgSubtle, t)!,
      plate: Color.lerp(plate, other.plate, t)!,
      tile: Color.lerp(tile, other.tile, t)!,
      tileHover: Color.lerp(tileHover, other.tileHover, t)!,
      tileOn: Color.lerp(tileOn, other.tileOn, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      ink2: Color.lerp(ink2, other.ink2, t)!,
      ink3: Color.lerp(ink3, other.ink3, t)!,
      line: Color.lerp(line, other.line, t)!,
      lineStrong: Color.lerp(lineStrong, other.lineStrong, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      accentInk: Color.lerp(accentInk, other.accentInk, t)!,
      ok: Color.lerp(ok, other.ok, t)!,
      okSoft: Color.lerp(okSoft, other.okSoft, t)!,
      warn: Color.lerp(warn, other.warn, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
      dangerLine: Color.lerp(dangerLine, other.dangerLine, t)!,
      ledOff: Color.lerp(ledOff, other.ledOff, t)!,
    );
  }
}

abstract final class RyvoTheme {
  static const TextStyle monoBase = TextStyle(
    fontFamily: 'monospace',
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
  );

  static ThemeData light() => _build(Brightness.light, RyvoColors.light);

  static ThemeData dark() => _build(Brightness.dark, RyvoColors.dark);

  static ThemeData _build(Brightness brightness, RyvoColors c) {
    final onDanger = brightness == Brightness.dark
        ? const Color(0xFF1A0D0C)
        : Colors.white;
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: c.accent,
      onPrimary: c.accentInk,
      secondary: c.ink,
      onSecondary: c.bg,
      error: c.danger,
      onError: onDanger,
      surface: c.plate,
      onSurface: c.ink,
      surfaceContainerHighest: c.bgSubtle,
      outline: c.line,
      outlineVariant: c.lineStrong,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: c.bg,
      canvasColor: c.plate,
      dividerColor: c.line,
      extensions: <ThemeExtension<dynamic>>[c],
      dialogTheme: DialogThemeData(
        backgroundColor: c.plate,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: c.lineStrong),
        ),
        titleTextStyle: TextStyle(
          fontSize: 16.5,
          fontWeight: FontWeight.w700,
          color: c.ink,
        ),
        contentTextStyle: TextStyle(
          fontSize: 13,
          height: 1.45,
          color: c.ink2,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: c.ink,
        contentTextStyle: TextStyle(fontSize: 12.5, color: c.bg),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: c.plate,
        hourMinuteColor: c.bgSubtle,
        hourMinuteTextColor: c.ink,
        dayPeriodColor: c.accentSoft,
        dayPeriodTextColor: c.ink,
        dayPeriodBorderSide: BorderSide(color: c.lineStrong),
        dialBackgroundColor: c.bg,
        dialHandColor: c.accent,
        dialTextColor: c.ink,
        entryModeIconColor: c.ink2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: c.lineStrong),
        ),
        cancelButtonStyle: TextButton.styleFrom(foregroundColor: c.ink2),
        confirmButtonStyle: FilledButton.styleFrom(
          backgroundColor: c.accent,
          foregroundColor: c.accentInk,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.accent,
          foregroundColor: c.accentInk,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.ink,
          side: BorderSide(color: c.lineStrong),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.accent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return c.accent;
          return Colors.transparent;
        }),
        checkColor: WidgetStatePropertyAll<Color>(c.accentInk),
        side: BorderSide(color: c.lineStrong, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return c.accentInk;
          return c.ink2;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return c.accent;
          return c.bgSubtle;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return c.accent;
          return c.lineStrong;
        }),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.tile,
        selectedColor: c.accentSoft,
        side: BorderSide(color: c.lineStrong),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        labelStyle: monoBase.copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: c.ink,
        ),
        secondaryLabelStyle: monoBase.copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: c.accent,
        ),
        checkmarkColor: c.accent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.tile,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        hintStyle: TextStyle(color: c.ink3, fontSize: 13.5),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: c.lineStrong),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: c.accent, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: c.danger),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: c.danger, width: 1.5),
        ),
      ),
    );
  }
}
