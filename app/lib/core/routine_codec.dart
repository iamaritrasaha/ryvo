import 'dart:convert';

import 'package:ryvo/core/ryvo_constants.dart';

/// Active countdown timer entry published by `text_sensor/Active Timers`.
class ActiveTimer {
  const ActiveTimer({
    required this.channel,
    required this.action,
    required this.remainingSeconds,
  });

  final int channel; // 1..8
  final int action; // 0 = off, 1 = on
  final int remainingSeconds;

  bool get isOn => action == 1;

  static List<ActiveTimer> parseList(String raw) {
    if (raw.trim().isEmpty) return const <ActiveTimer>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <ActiveTimer>[];
      final out = <ActiveTimer>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final ch = item['ch'];
        final act = item['act'];
        final rem = item['rem'];
        if (ch is num &&
            ch.isFinite &&
            act is num &&
            act.isFinite &&
            rem is num &&
            rem.isFinite) {
          final c = ch.round();
          final a = act.round();
          final r = rem.round();
          if (c >= 1 && c <= RyvoConstants.switchCount && (a == 0 || a == 1) && r > 0) {
            out.add(ActiveTimer(channel: c, action: a, remainingSeconds: r));
          }
        }
      }
      return out;
    } catch (_) {
      return const <ActiveTimer>[];
    }
  }
}

enum RoutineStepKind { switchAction, allOff, wait }

/// Single step in a Ryvo routine. There is NO all-on step type by design.
class RoutineStep {
  const RoutineStep.switchAction({
    required this.channel,
    required this.turnOn,
  }) : kind = RoutineStepKind.switchAction,
       waitSeconds = 0;

  const RoutineStep.allOff()
    : kind = RoutineStepKind.allOff,
      channel = 0,
      turnOn = false,
      waitSeconds = 0;

  const RoutineStep.wait({required this.waitSeconds})
    : kind = RoutineStepKind.wait,
      channel = 0,
      turnOn = false;

  final RoutineStepKind kind;
  final int channel; // 1..8 for switchAction
  final bool turnOn; // true=1, false=0
  final int waitSeconds; // 1..86400 for wait

  String toWireToken() {
    return switch (kind) {
      RoutineStepKind.wait => 'w$waitSeconds',
      RoutineStepKind.allOff => '0:0',
      RoutineStepKind.switchAction => '$channel:${turnOn ? 1 : 0}',
    };
  }

  String describe(List<String> names) {
    return switch (kind) {
      RoutineStepKind.wait => 'wait ${formatDuration(waitSeconds)}',
      RoutineStepKind.allOff => 'everything off',
      RoutineStepKind.switchAction =>
        '${channel >= 1 && channel <= names.length ? names[channel - 1] : 'Switch $channel'} '
            '${turnOn ? 'on' : 'off'}',
    };
  }
}

/// Decoded routine definition matching firmware/modules/routines.yaml.
///
/// Day mask uses canonical order matching ESPHome's `routines.yaml`:
/// bit 0 = Mon, bit 1 = Tue, bit 2 = Wed, bit 3 = Thu, bit 4 = Fri,
/// bit 5 = Sat, bit 6 = Sun.
class RoutineDef {
  const RoutineDef({
    required this.name,
    required this.steps,
    this.time,
    this.daysMask,
  });

  final String name;
  final List<RoutineStep> steps;
  final String? time; // "HH:MM" (24h) or null for manual only
  final int? daysMask; // 1..127 when time != null

  bool get isScheduled => time != null && daysMask != null && daysMask! > 0;

  String scheduleSummary() {
    if (!isScheduled) return 'Manual';
    return '${RoutineCodec.describeDays(daysMask!)} ${RoutineCodec.format12h(time!)}';
  }

  String stepsSummary(List<String> switchNames) {
    return steps.map((s) => s.describe(switchNames)).join(', ');
  }
}

/// Strict encoder/decoder for Ryvo routine wire format `name|sched|steps`.
abstract final class RoutineCodec {
  static const List<String> dayAbbreviations = <String>[
    'Mo',
    'Tu',
    'We',
    'Th',
    'Fr',
    'Sa',
    'Su',
  ];

  static const List<String> _dayLabels = <String>[
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  static final RegExp _unsafeNameChars = RegExp(
    r'[\u0000-\u001F\u007F\u200B-\u200F\u202A-\u202E\u2060-\u206F\uFEFF|"/\\]',
  );
  static final RegExp _time24 = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$');
  static final RegExp _timeWire = RegExp(r'^([01]\d|2[0-3])([0-5]\d)$');
  static final RegExp _dayBits = RegExp(r'^[01]{7}$');
  static final RegExp _waitTok = RegExp(r'^w(\d{1,5})$');
  static final RegExp _swTok = RegExp(r'^([1-8]):([01])$');

  static String cleanName(String raw) {
    final cleaned = raw
        .replaceAll(_unsafeNameChars, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.length <= RyvoConstants.routineMaxNameChars) return cleaned;
    return cleaned.substring(0, RyvoConstants.routineMaxNameChars).trim();
  }

  /// Validates and encodes a routine. Returns `(encoded, errorMessage)`.
  static ({String? encoded, String? error}) encode({
    required String name,
    required List<RoutineStep> steps,
    String? time,
    int? daysMask,
  }) {
    final clean = cleanName(name);
    if (clean.isEmpty) {
      return (encoded: null, error: 'Give the routine a name.');
    }
    if (steps.isEmpty) {
      return (encoded: null, error: 'Add at least one step.');
    }
    if (steps.length > RyvoConstants.routineMaxSteps) {
      return (
        encoded: null,
        error: 'Keep a routine to ${RyvoConstants.routineMaxSteps} steps or fewer.',
      );
    }

    final tokens = <String>[];
    for (final s in steps) {
      switch (s.kind) {
        case RoutineStepKind.wait:
          if (s.waitSeconds < 1 ||
              s.waitSeconds > RyvoConstants.routineMaxWaitSeconds) {
            return (
              encoded: null,
              error: 'Wait durations must be between 1 and 86400 seconds.',
            );
          }
        case RoutineStepKind.switchAction:
          if (s.channel < 1 || s.channel > RyvoConstants.switchCount) {
            return (encoded: null, error: 'Switch channel must be 1 to 8.');
          }
        case RoutineStepKind.allOff:
          break;
      }
      tokens.add(s.toWireToken());
    }

    var sched = '-';
    if (time != null && time.isNotEmpty) {
      if (!_time24.hasMatch(time)) {
        return (encoded: null, error: 'Pick a valid schedule time.');
      }
      final mask = (daysMask ?? 0) & 0x7F;
      if (mask == 0) {
        return (
          encoded: null,
          error: 'Pick at least one day for the schedule.',
        );
      }
      final bits = StringBuffer();
      for (var i = 0; i < 7; i++) {
        bits.write((mask & (1 << i)) != 0 ? '1' : '0');
      }
      sched = '${time.replaceAll(':', '')};$bits';
    }

    final encoded = '$clean|$sched|${tokens.join(',')}';
    final bytes = utf8.encode(encoded).length;
    if (bytes > RyvoConstants.routineMaxBytes) {
      return (
        encoded: null,
        error:
            'That routine is too long for Ryvo ($bytes / ${RyvoConstants.routineMaxBytes} bytes). '
            'Use a shorter name or fewer steps.',
      );
    }
    return (encoded: encoded, error: null);
  }

  /// Decodes a wire string from `Routine Slot 1..6`. Returns null if empty/invalid.
  static RoutineDef? decode(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parts = trimmed.split('|');
    if (parts.length != 3) return null;

    final name = parts[0].trim();
    if (name.isEmpty || name.length > RyvoConstants.routineMaxNameChars) {
      return null;
    }

    String? time;
    int? daysMask;
    if (parts[1] != '-') {
      final q = parts[1].split(';');
      if (q.length != 2) return null;
      final tm = _timeWire.firstMatch(q[0]);
      if (tm == null || !_dayBits.hasMatch(q[1])) return null;
      time = '${tm.group(1)}:${tm.group(2)}';
      var mask = 0;
      for (var i = 0; i < 7; i++) {
        if (q[1].codeUnitAt(i) == 0x31) mask |= (1 << i);
      }
      if (mask == 0) return null;
      daysMask = mask;
    }

    if (parts[2].isEmpty) return null;
    final steps = <RoutineStep>[];
    for (final tok in parts[2].split(',')) {
      if (tok == '0:0') {
        steps.add(const RoutineStep.allOff());
        continue;
      }
      final wm = _waitTok.firstMatch(tok);
      if (wm != null) {
        final w = int.parse(wm.group(1)!);
        if (w < 1 || w > RyvoConstants.routineMaxWaitSeconds) return null;
        steps.add(RoutineStep.wait(waitSeconds: w));
        continue;
      }
      final sm = _swTok.firstMatch(tok);
      if (sm != null) {
        steps.add(
          RoutineStep.switchAction(
            channel: int.parse(sm.group(1)!),
            turnOn: sm.group(2) == '1',
          ),
        );
        continue;
      }
      return null;
    }

    if (steps.isEmpty || steps.length > RyvoConstants.routineMaxSteps) {
      return null;
    }
    return RoutineDef(
      name: name,
      steps: List<RoutineStep>.unmodifiable(steps),
      time: time,
      daysMask: daysMask,
    );
  }

  static String describeDays(int mask) {
    final m = mask & 0x7F;
    if (m == 0x7F) return 'Every day';
    if (m == 0x1F) return 'Weekdays';
    if (m == 0x60) return 'Weekends';
    final labels = <String>[];
    for (var i = 0; i < 7; i++) {
      if ((m & (1 << i)) != 0) labels.add(_dayLabels[i]);
    }
    return labels.join(', ');
  }

  static String format12h(String hhmm) {
    final parts = hhmm.split(':');
    if (parts.length != 2) return hhmm;
    final h = int.tryParse(parts[0]) ?? 0;
    final m = int.tryParse(parts[1]) ?? 0;
    final ap = h >= 12 ? 'PM' : 'AM';
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '$h12:${m.toString().padLeft(2, '0')} $ap';
  }
}

/// Formats seconds cleanly as `1h 05m 30s`, `9m 42s`, or `45s`.
String formatDuration(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final r = s % 60;
  if (h > 0) return '${h}h ${m}m ${r}s';
  if (m > 0) return '${m}m ${r.toString().padLeft(2, '0')}s';
  return '${r}s';
}
