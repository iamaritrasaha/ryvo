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
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: c.accent,
      onPrimary: c.accentInk,
      secondary: c.ink,
      onSecondary: c.bg,
      error: c.danger,
      onError: Colors.white,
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
