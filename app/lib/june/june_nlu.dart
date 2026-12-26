import 'package:ryvo/core/routine_codec.dart' as rc;
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/room_state.dart';

class JunePendingConfirm {
  const JunePendingConfirm({
    required this.type, // all_on | timer_all_on
    required this.expiresAtMs,
    this.seconds = 0,
  });

  final String type;
  final int expiresAtMs;
  final int seconds;

  JunePendingConfirm copy() => JunePendingConfirm(
    type: type,
    expiresAtMs: expiresAtMs,
    seconds: seconds,
  );
}

class JuneConvMemory {
  JuneConvMemory({
    List<int>? lastRelays,
    this.lastAction,
    List<int>? lastTimerRelays,
    List<int>? lastLedChannels,
    this.lastLedOnState,
    this.lastSubject,
    this.pendingConfirm,
    Map<String, int>? lastVariant,
  }) : lastRelays = List<int>.of(lastRelays ?? const <int>[]),
       lastTimerRelays = List<int>.of(lastTimerRelays ?? const <int>[]),
       lastLedChannels = List<int>.of(lastLedChannels ?? const <int>[]),
       lastVariant = Map<String, int>.of(lastVariant ?? const <String, int>{});

  List<int> lastRelays;
  String? lastAction;
  List<int> lastTimerRelays;
  List<int> lastLedChannels;
  bool? lastLedOnState; // true = ON colour, false = OFF colour
  String? lastSubject; // 'relay' | 'led' | 'led_brightness' | 'led_sync' | 'auto_mode'
  JunePendingConfirm? pendingConfirm;
  Map<String, int> lastVariant;

  JuneConvMemory copy() => JuneConvMemory(
    lastRelays: lastRelays.where((i) => i >= 0 && i <= 7).toList(),
    lastAction: lastAction,
    lastTimerRelays: lastTimerRelays.where((i) => i >= 1 && i <= 9).toList(),
    lastLedChannels: lastLedChannels.where((i) => i >= 0 && i <= 7).toList(),
    lastLedOnState: lastLedOnState,
    lastSubject: lastSubject,
    pendingConfirm: pendingConfirm?.copy(),
    lastVariant: lastVariant,
  );
}

class JuneAction {
  const JuneAction({
    required this.type,
    this.idx,
    this.actionStr,
    this.target,
    this.actInt,
    this.seconds,
    this.text,
    this.slot,
    this.name,
    this.steps,
    this.time,
    this.days,
    this.encoded,
    this.flag,
    this.value,
    this.colorName,
  });

  final String type;
  // switch | all_switches | auto_mode | timer_set | timer_cancel |
  // timer_cancel_all | memory_add | memory_del | memory_del_last |
  // memory_correct | memory_recall_subject | memory_review_uncertain |
  // routine_save | routine_delete | routine_run | routine_stop |
  // relay_led_sync | relay_led_brightness | relay_led_map |
  // relay_led_enabled | relay_led_color
  final int? idx;
  final String? actionStr; // turn_on | turn_off | toggle
  final int? target; // 1..8 or 9=all
  final int? actInt; // 0 or 1
  final int? seconds;
  final String? text;
  final int? slot;
  final String? name;
  final List<rc.RoutineStep>? steps;
  final String? time;
  final int? days;
  final String? encoded;
  final bool? flag; // LED sync on | enabled | color isOn
  final int? value; // LED brightness 0-100 | map mask 0-255 | packed 0x00RRGGBB
  final String? colorName;
}

class JuneNluContext {
  const JuneNluContext({
    required this.names,
    required this.relays,
    required this.timers,
    required this.now,
    required this.memory,
    this.autoMode,
    this.bmeConnected,
    this.mcpConnected,
    this.temp,
    this.hum,
    this.press,
    this.mq2,
    this.motion,
    this.rssi,
    this.fanThresh,
    this.motionTimeout,
    this.relayLed,
    this.connStatus,
    this.lastSeen,
    this.gotAnyState,
    this.memories = const <String>[],
    this.routines = const <rc.RoutineDef?>[],
    this.runningRoutine,
  });

  final List<String> names;
  final List<bool?> relays;
  final List<rc.ActiveTimer> timers;
  final DateTime now;
  final JuneConvMemory memory;
  final bool? autoMode;
  final bool? bmeConnected;
  final bool? mcpConnected;
  final double? temp;
  final double? hum;
  final double? press;
  final double? mq2;
  final bool? motion;
  final double? rssi;
  final double? fanThresh;
  final double? motionTimeout;
  final RelayLedConfig? relayLed;
  final LiveConnStatus? connStatus;
  final DateTime? lastSeen;
  final bool? gotAnyState;
  final List<String> memories;
  final List<rc.RoutineDef?> routines;
  final ({int slot, String name})? runningRoutine;

  bool get isDisconnected =>
      connStatus == LiveConnStatus.offline ||
      connStatus == LiveConnStatus.reconnecting;

  bool get isStateStale =>
      isDisconnected ||
      (lastSeen != null &&
          now.difference(lastSeen!) > RyvoConstants.sseStaleAfter);

  String get staleNote {
    if (connStatus == LiveConnStatus.offline) return 'ESP32 is offline';
    if (connStatus == LiveConnStatus.reconnecting) {
      return 'ESP32 is reconnecting';
    }
    final ls = lastSeen;
    if (ls != null) {
      final age = now.difference(ls).inSeconds;
      if (age > 0) return 'last update was ${JuneNlu.formatDuration(age)} ago';
    }
    return 'reading may be stale';
  }
}

class JuneNluResult {
  const JuneNluResult({
    required this.reply,
    required this.actions,
    required this.needsConfirmation,
    required this.confirmLabel,
    required this.memory,
    required this.handled,
  });

  final String reply;
  final List<JuneAction> actions;
  final bool needsConfirmation;
  final String confirmLabel;
  final JuneConvMemory memory;
  final bool handled;
}

/// Pure-Dart port of `firmware/web/src/june_nlu.js`.
/// Shares `RoutineCodec` (exact seconds, bit 0=Mon..bit 6=Sun, 255 B cap, no all-on).
abstract final class JuneNlu {
  static const List<int> _all = <int>[0, 1, 2, 3, 4, 5, 6, 7];
  static const List<String> _months = <String>[
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  static const List<String> _daysFull = <String>[
    'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday',
  ];
  static const List<String> _ord = <String>[
    'first', 'second', 'third', 'fourth', 'fifth', 'sixth', 'seventh', 'eighth',
  ];
  static const List<String> _ordS = <String>[
    '1st', '2nd', '3rd', '4th', '5th', '6th', '7th', '8th',
  ];
  static const List<String> _nw = <String>[
    'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight',
  ];
  static final Map<String, int> _numMap = <String, int>{
    for (var i = 0; i < 8; i++) ...<String, int>{
      _nw[i]: i + 1,
      _ord[i]: i + 1,
      _ordS[i]: i + 1,
    },
  };
  static const Map<String, double> _durWords = <String, double>{
    'a': 1, 'an': 1, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5,
    'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11,
    'twelve': 12, 'fifteen': 15, 'twenty': 20, 'thirty': 30, 'forty': 40,
    'fifty': 50, 'sixty': 60, 'ninety': 90,
  };
  static const Map<String, int> _typoNums = <String, int>{
    'won': 1, 'to': 2, 'too': 2, 'tree': 3, 'free': 3, 'for': 4, 'ate': 8,
  };
  static const Map<String, int> _dayIdx = <String, int>{
    'mon': 0, 'monday': 0, 'tue': 1, 'tues': 1, 'tuesday': 1,
    'wed': 2, 'weds': 2, 'wednesday': 2, 'thu': 3, 'thur': 3, 'thurs': 3,
    'thursday': 3, 'fri': 4, 'friday': 4, 'sat': 5, 'saturday': 5,
    'sun': 6, 'sunday': 6,
  };

  static const String _sw = r'(?:relays?|switch(?:es)?|channels?|sockets?|outlets?|plugs?)';
  static const String _u = r'(?:hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s)';
  static final String _dt =
      '(?:\\d+(?:\\.\\d+)?|${_durWords.keys.join('|')})';
  static final String _db =
      '(?:(?:one|1|an) and a half $_u|an? $_u and a half|(?:a )?(?:half|quarter) (?:of )?(?:an? )?(?:hour|hr|minute|min)|$_dt ?$_u(?: ?(?:,|and)? ?$_dt ?$_u)*)';
  static final String _na = <String>[..._nw, ..._ord, ..._ordS].join('|');

  static final RegExp _rRng = RegExp('\\b$_sw (\\d+) ?(?:to|through|-) ?(\\d+)\\b');
  static final RegExp _rTyp = RegExp(
    '\\b$_sw (won|to|too|tree|free|for|ate)\\b(?! (?:on|off|be|the|me|now|later|bed|work)\\b)(?! $_dt ?$_u\\b)',
  );
  static final RegExp _rOrd = RegExp('\\b(${_ord.join('|')}|${_ordS.join('|')}) $_sw\\b');
  static final RegExp _rLst = RegExp(
    '\\b$_sw ((?:\\d+|$_na)(?: ?(?:,|and|&| ) ?(?:\\d+|$_na))*)',
  );
  static final RegExp _rAll = RegExp(
    '\\b(?:everything|all (?:of them|(?:8|eight)(?: $_sw)?|(?:the )?$_sw|on|off)|every (?:relay|switch|channel|socket|outlet|plug)|whole room)\\b',
  );
  static final RegExp _rDp = RegExp('^$_dt ?$_u(?:\\b|\\d|\$)');
  static final RegExp _rDt = RegExp('\\b($_dt) ?($_u)(?=\\b|\\d|\$)');
  static final RegExp _rSd = RegExp('(\\d ?$_u)(?=\\d)', caseSensitive: false);
  static final RegExp _rIn = RegExp('\\b(?:in|after) ($_db)', caseSensitive: false);
  static final RegExp _rFn = RegExp('($_db) from now\\b', caseSensitive: false);
  static final RegExp _rTm = RegExp('\\b(?:for |of )?($_db)', caseSensitive: false);
  static final RegExp _rDb = RegExp(_db);
  static final RegExp _rLd = RegExp(
    r"\b(?:turn|switch|put|flip|toggle|kill|shut|power|set|change|enable|disable|map|unmap|dim|brighten|increase|decrease|brightness|colou?r|check|show|tell|list|cancel|stop|clear|remove|delete|repeat|do|don'?t|do not|never|leave|keep|what|which|is|are|how|any|temp|humid|press|motion|mq-?2|gas|smoke|wi-?fi|signal|diag|status|timer|auto|manual|time|date|help|on|off|just|instead|only|good ?night|bedtime|leaving)\b",
  );
  static final RegExp _rNeg = RegExp(
    r"^not (?:the |my )?|\b(?:don'?t|do not|never|avoid|skip|no need to|(?:without|stop) turning|(?:would|can|could|will) you(?: mind)? not|please not)\b|\b(?:leave|keep) .+ (?:on|off|alone|be|running|as (?:it|they) (?:is|are))\b",
  );
  static final RegExp _rCan = RegExp(
    r"^(?:no?|nope|nah|cancel|stop|never ?mind|forget it|don'?t|do not|abort|no thanks|wait no)$",
  );
  static final RegExp _rCfm = RegExp(
    r'^(?:y|yes|yeah|yep|yup|sure|ok|okay|confirm(?:ed)?|do it|go ahead|please do|proceed|set it|(?:yes|yeah|ok|okay) (?:please|do it|go ahead))$',
  );
  static final RegExp _rEx = RegExp(
    r'\b(?:except(?: for)?|but not|excluding|other than|apart from|besides)\b(.*)$',
  );

  static const String _oor = 'Room 1 only has relays 1 through 8.';
  static const String _mqNote =
      'indicator only, not a safety alarm, and controls nothing';
  static const String _dc = 'degrees Celsius';
  static const String _uv = 'unavailable';

  /// Supported named colours for Relay LED ON/OFF slots (0x00RRGGBB).
  static const Map<String, int> ledColors = <String, int>{
    'red': 0xFF0000,
    'green': 0x00FF00,
    'blue': 0x0000FF,
    'white': 0xFFFFFF,
    'warm white': 0xFFD7A0,
    'cool white': 0xF0F8FF,
    'yellow': 0xFFFF00,
    'amber': 0xFFBF00,
    'orange': 0xFF8000,
    'cyan': 0x00FFFF,
    'aqua': 0x00FFFF,
    'teal': 0x008080,
    'magenta': 0xFF00FF,
    'pink': 0xFF69B4,
    'purple': 0x800080,
    'violet': 0x8A2BE2,
    'indigo': 0x4B0082,
    'lime': 0x80FF00,
    'gold': 0xFFD700,
    'black': 0x000000,
  };

  /// Parses a colour name (or 'off' -> black in colour context) or hex
  /// (`#RGB`, `#RRGGBB`, `0xRRGGBB`) into a packed 0x00RRGGBB integer.
  static ({int rgb, String name})? parseLedColor(String raw) {
    final s = _norm(raw).replaceAll(RegExp(r'[.!?,;:]+$'), '');
    if (s.isEmpty) return null;
    if (s == 'off') return (rgb: 0x000000, name: 'black');
    final direct = ledColors[s];
    if (direct != null) return (rgb: direct, name: s);
    final hex6 = RegExp(r'^(?:#|0x)([0-9a-f]{6})$').firstMatch(s);
    if (hex6 != null) {
      final v = int.parse(hex6.group(1)!, radix: 16);
      return (rgb: v, name: '#${hex6.group(1)!.toUpperCase()}');
    }
    final hex3 = RegExp(r'^#([0-9a-f]{3})$').firstMatch(s);
    if (hex3 != null) {
      final h = hex3.group(1)!;
      final exp = '${h[0]}${h[0]}${h[1]}${h[1]}${h[2]}${h[2]}';
      final v = int.parse(exp, radix: 16);
      return (rgb: v, name: '#${exp.toUpperCase()}');
    }
    return null;
  }

  /// Formats a packed 0x00RRGGBB colour using actual known data only.
  static String formatLedColor(int? rgb) {
    if (rgb == null) return 'unknown';
    final clamped = rgb & 0xFFFFFF;
    final hex = '#${clamped.toRadixString(16).toUpperCase().padLeft(6, '0')}';
    if (clamped == 0) return 'black/off ($hex)';
    for (final e in ledColors.entries) {
      if (e.value == clamped) return '${e.key} ($hex)';
    }
    return hex;
  }

  /// Concise, TTS-safe description of actual [RelayLedConfig] values.
  /// Never invents defaults for null fields.
  static String describeRelayLedConfig(
    RelayLedConfig? led,
    List<String> names, {
    bool stale = false,
    String? staleReason,
    int? focusChannel,
  }) {
    final prefix = stale
        ? 'Note: ${staleReason ?? 'data may be stale'} (stale), showing last known LED state. '
        : '';
    if (led == null) {
      return '${prefix}LED configuration is unavailable because it has not been received from the board yet.';
    }
    if (focusChannel != null && focusChannel >= 0 && focusChannel < 8) {
      final label = focusChannel < names.length
          ? 'Relay ${focusChannel + 1} (${names[focusChannel]})'
          : 'Relay ${focusChannel + 1}';
      final mapped = led.mapMask == null
          ? 'mapping unknown'
          : (led.mapped(focusChannel) ? 'mapping enabled' : 'mapping disabled');
      final onC = formatLedColor(led.onColors[focusChannel]);
      final offC = formatLedColor(led.offColors[focusChannel]);
      return '$prefix$label LED: $mapped, ON colour $onC, OFF colour $offC.';
    }
    final syncTxt = led.sync == null
        ? 'unknown'
        : (led.sync! ? 'on' : 'off');
    final brTxt = led.brightness == null ? 'unknown' : '${led.brightness}%';
    String mapTxt;
    if (led.mapMask == null) {
      mapTxt = 'mapping unknown';
    } else {
      final disabled = <String>[];
      final enabled = <String>[];
      for (var i = 0; i < 8; i++) {
        if (led.mapped(i)) {
          enabled.add('${i + 1}');
        } else {
          disabled.add('${i + 1}');
        }
      }
      if (disabled.isEmpty) {
        mapTxt = 'all 8 relays mapped (mask ${led.mapMask})';
      } else if (enabled.isEmpty) {
        mapTxt = 'all 8 LEDs disabled (mask 0)';
      } else {
        mapTxt =
            'enabled for relays ${enabled.join(', ')}, disabled for relays ${disabled.join(', ')} (mask ${led.mapMask})';
      }
    }
    final knownColors = <String>[];
    var unknownCount = 0;
    for (var i = 0; i < 8; i++) {
      final onC = led.onColors[i];
      final offC = led.offColors[i];
      if (onC == null && offC == null) {
        unknownCount++;
      } else {
        knownColors.add(
          'R${i + 1} ON ${formatLedColor(onC)} / OFF ${formatLedColor(offC)}',
        );
      }
    }
    final colorTxt = knownColors.isEmpty
        ? 'Per-LED colours are unknown (not yet received).'
        : 'Colours: ${knownColors.join('; ')}${unknownCount > 0 ? '; $unknownCount channel(s) unknown' : ''}.';
    return '${prefix}LED sync is $syncTxt, brightness is $brTxt, $mapTxt. $colorTxt';
  }

  static final RegExp _rLedChannel = RegExp(
    r'\b(?:leds?|relays?|channels?|switch(?:es)?)\s*(?:number\s+|#\s*)?(\d+)\b|\br(\d+)\b|\b('
    '${_ord.join('|')}|${_ordS.join('|')}'
    r')\s+(?:leds?|relays?|channels?|switch(?:es)?)\b|\b(?:leds?|relays?)\s+('
    '${_nw.join('|')}'
    r')\b',
  );

  static ({int rgb, String name, String raw})? _findLedColorInClause(String c) {
    // Check hex codes first.
    final hx = RegExp(r'(#(?:[0-9a-f]{6}|[0-9a-f]{3})|0x[0-9a-f]{6})\b').firstMatch(c);
    if (hx != null) {
      final p = parseLedColor(hx.group(1)!);
      if (p != null) return (rgb: p.rgb, name: p.name, raw: hx.group(1)!);
    }
    // Check multi-word colour names before single words ("warm white" before "white").
    final sortedNames = ledColors.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final name in sortedNames) {
      final re = RegExp('\\b${RegExp.escape(name)}\\b');
      if (re.hasMatch(c)) {
        return (rgb: ledColors[name]!, name: name, raw: name);
      }
    }
    // Allow explicit "to off" / "colour off" / "color off" -> black.
    if (RegExp(r'\b(?:colou?r\s+(?:to\s+)?off|to\s+off)\b').hasMatch(c)) {
      return (rgb: 0, name: 'black', raw: 'off');
    }
    return null;
  }

  static ({
    List<int> xs,
    bool oor,
    ({String t, String n, List<int> c})? ab,
    bool hasPronoun,
    bool mentionsRelay,
    bool singularPronoun,
  })
  _resLedTargets(String c, List<String> ns) {
    final xs = <int>[];
    var oor = false;
    ({String t, String n, List<int> c})? ab;

    // Ranges like "leds 1 to 3" or "relays 2 to 4".
    var w = c.replaceAllMapped(
      RegExp(r'\b(?:leds?|relays?|channels?|switch(?:es)?)\s+(\d+)\s*(?:to|through|-)\s*(\d+)\b'),
      (m) {
        final a = int.parse(m.group(1)!);
        final b = int.parse(m.group(2)!);
        if (a < 1 || a > 8 || b < 1 || b > 8 || b < a) {
          oor = true;
        } else {
          for (var i = a - 1; i < b; i++) {
            xs.add(i);
          }
        }
        return ' ' * m.group(0)!.length;
      },
    );

    // Explicit "LED 5" / "Relay 3" / "3rd LED" / "Relay five".
    for (final m in _rLedChannel.allMatches(w)) {
      final d = m.group(1) ?? m.group(2);
      final o = m.group(3) ?? m.group(4);
      if (d != null) {
        final n = int.parse(d);
        if (n >= 1 && n <= 8) {
          xs.add(n - 1);
        } else {
          oor = true;
        }
      } else if (o != null) {
        final n = _numMap[o];
        if (n != null && n >= 1 && n <= 8) xs.add(n - 1);
      }
    }
    w = w.replaceAll(_rLedChannel, ' ');

    // Also accept "Relay 1 and 2 LEDs" / custom names / light / fan / spare.
    final base = _resB(w, ns);
    xs.addAll(base.xs);
    if (base.oor) oor = true;
    ab = base.ab;

    final seen = <int>{};
    final unique = <int>[for (final x in xs) if (seen.add(x)) x];
    final hasPronoun = RegExp(
      r'\b(?:it|its|that|this|same|them|those)\b',
    ).hasMatch(c);
    final mentionsRelay = RegExp(r'\b(?:relays?|switch(?:es)?)\b').hasMatch(c);
    final singularPronoun = RegExp(
      r'\b(?:it|its|that|this|same)\b',
    ).hasMatch(c) &&
        !RegExp(r'\b(?:them|those|all|both)\b').hasMatch(c);
    return (
      xs: unique,
      oor: oor,
      ab: ab,
      hasPronoun: hasPronoun,
      mentionsRelay: mentionsRelay,
      singularPronoun: singularPronoun,
    );
  }

  static const Map<String, List<String>> _v = <String, List<String>>{
    'empty': <String>['Listening.', 'Go ahead.', 'Ready.'],
    'greet': <String>['Hi, how can I help?', 'Hello, what next?', 'Hey, ready.'],
    'howru': <String>['Doing well, thanks.', 'All good here.', 'Great, thanks.'],
    'tod': <String>['Good {g}, how can I help?', '{G}, need anything?', 'Good {g}, ready.'],
    'thanks': <String>['Welcome.', 'Happy to help.', 'Anytime.'],
    'canC': <String>['Cancelled.', 'Left all as is.', 'Called off.'],
    'exp': <String>['Expired, ask again.', 'Timed out, nothing changed.', 'Too late, nothing changed.'],
    'askOn': <String>['Confirm all eight on?', 'All eight on? Say yes.', 'Yes to turn all on?'],
    'doneOn': <String>['All eight on.', 'Turning all on.', 'Confirmed, all on.'],
    'tAOnD': <String>['All eight on in {d}.', 'Scheduled all on in {d}.', 'All on in {d}.'],
    'allOff': <String>['Turning all off.', 'All off.', 'Everything off.'],
    'sleep': <String>['Good night, all off.', 'Sleep well, room off.', 'Night, all off.'],
    'leave': <String>['See you, all off.', 'Safe trip, all off.', 'Room off.'],
    'on': <String>['Turned {n} on{e}.', 'Okay, {n} on{e}.', '{n} is on{e}.'],
    'off': <String>['Turned {n} off{e}.', 'Okay, {n} off{e}.', '{n} is off{e}.'],
    'tog': <String>['Flipping {n} {w}.', 'Switching {n} {w}.', 'Toggling {n} {w}.'],
    'which': <String>['Which switch to {v}?', 'Name a switch to {v}.', 'Which relay to {v}?'],
    'negA': <String>['Leaving all alone.', 'Touching nothing.', 'All stay as is.'],
    'neg1': <String>['Leaving {n} alone.', 'Not touching {n}.', 'Keeping {n} as is.'],
    'tSet': <String>['Set {n} {a} in {d}{e}.', '{n} {a} in {d}{e}.', 'Scheduled {n} {a} in {d}{e}.'],
    'tAOff': <String>['All eight off in {d}.', 'All off in {d}.', 'Set all off in {d}.'],
    'tCanA': <String>['Cleared all timers.', 'All timers cancelled.', 'Removed all timers.'],
    'tCan1': <String>['Cancelled {n} timer.', 'Stopped {n} timer.', 'Removed {n} timer.'],
    'tNone': <String>['No timers running.', 'Nothing scheduled.', 'No active timers.'],
    'time': <String>['It is {t}.', 'Now {t}.', 'Time is {t}.'],
    'date': <String>['Today is {d}.', 'It is {d}.', 'Date is {d}.'],
    'temp': <String>['Room {v} $_dc.', 'Temp {v} $_dc.', '{v} $_dc.'],
    'fb': <String>['Try a switch, sensor, or timer.', 'Not sure what you mean.', 'Try light on or status.'],
    'madeBy': <String>[
      "I'm June, made by Aritra Saha, who goes by Hrik.",
      'Aritra Saha, who goes by Hrik, made me.',
      "Hrik, also known as Aritra Saha, built me. I'm June.",
    ],
    'memAdd': <String>["I'll remember that {t}.", 'Saved to my memory: {t}.', "Noted, I'll remember that {t}."],
    'memNone': <String>[
      "I don't have any memories yet. Say remember and I'll keep it.",
      'Nothing saved yet. Tell me to remember something.',
    ],
    'memDel': <String>['Okay, I forgot: {t}.', 'Forgotten: {t}.', 'Deleted that memory: {t}.'],
    'memNo': <String>["I don't have a memory like that.", 'No saved memory matches that.'],
    'memWhich': <String>['I remember {n} like that. Say forget with more words, or edit in Settings.'],
    'memRecall': <String>['You asked me to remember that {t}.', 'From my memory: {t}.', 'You told me: {t}.'],
    'rNone': <String>[
      'No routines yet. Say create a routine or add one in Settings.',
      'You have no routines yet.',
    ],
    'rRun': <String>['Running {n}.', 'Started {n}.'],
    'rNoRun': <String>['No routine called {n}.', "I don't have a routine called {n}."],
    'rAllOn': <String>[
      "Routines can't turn everything on. I can switch channels one at a time, or turn all off.",
      "That step isn't allowed: a routine can never turn all 8 on.",
    ],
    'rTooLong': <String>['That routine is too long to save. Use fewer or shorter steps.'],
    'rMany': <String>['Keep a routine to 16 steps or fewer.'],
    'rBad': <String>["I couldn't follow: {c}. Try light off, fan on, or wait 10 minutes."],
    'rName': <String>['What should I call this routine?', 'What name for this routine?'],
    'rWhat': <String>['What should it do? For example: light off, fan on, wait 1 hour, fan off.'],
    'rFull': <String>['All 6 routine slots are full. Delete one first.'],
  };

  static final List<(RegExp, int, String, String)> _sit =
      <(RegExp, int, String, String)>[
        (RegExp(r"\b(?:good ?night|going to (?:sleep|bed)|bedtime|sleep time|i'?m sleepy)\b"), -1, 'turn_off', 'sleep'),
        (RegExp(r"\b(?:leaving the room|heading out|going out|i'?m leaving)\b"), -1, 'turn_off', 'leave'),
        (RegExp(r"\b(?:(?:dark|dim) in here|(?:too|so|really|very) dark|it(?:'s|s| is) dark|can'?t see|cannot see)\b"), 0, 'turn_on', 'on'),
        (RegExp(r'\b(?:(?:too|so|really) bright|blinding)\b'), 0, 'turn_off', 'off'),
        (RegExp(r"\b(?:(?:hot|warm) in here|(?:too|so|really) (?:hot|warm)|it(?:'s|s| is) (?:hot|warm)|stuffy|need air)\b"), 1, 'turn_on', 'on'),
        (RegExp(r'\b(?:cold in here|(?:too|so|really) cold|it(?:' "'" r's|s| is) cold|chilly|freezing)\b'), 1, 'turn_off', 'off'),
      ];

  static bool isConfirmWord(String text) =>
      _rCfm.hasMatch(_stripPunct(text));

  static bool isCancelWord(String text) =>
      _rCan.hasMatch(_stripPunct(text));

  static String _stripPunct(String text) => text
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[.!?,;:\u0964]+$'), '');

  static DateTime applyNodeClock(DateTime d, String? clk) {
    if (clk == null) return d;
    final m = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$').firstMatch(clk.trim());
    if (m == null) return d;
    final h = int.parse(m.group(1)!);
    final mi = int.parse(m.group(2)!);
    final s = m.group(3) != null ? int.parse(m.group(3)!) : 0;
    if (h >= 0 && h < 24 && mi >= 0 && mi < 60 && s >= 0 && s < 60) {
      return DateTime(d.year, d.month, d.day, h, mi, s);
    }
    return d;
  }

  static double _uS(String u) =>
      u.startsWith('h') ? 3600 : (u.startsWith('m') ? 60 : 1);

  static String _norm(String raw) => raw
      .replaceAll(RegExp(r'[\u2018\u2019]'), "'")
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .toLowerCase();

  static String _trm(String s) =>
      s.replaceAll(RegExp(r'^[,.;:!?\s]+|[,.;:!?\s]+$'), '').trim();

  static String _jn(List<String> l) {
    if (l.isEmpty) return '';
    if (l.length == 1) return l.first;
    if (l.length == 2) return '${l[0]} and ${l[1]}';
    return '${l.sublist(0, l.length - 1).join(', ')} and ${l.last}';
  }

  static String _nof(List<int> xs, List<String> ns) =>
      _jn(xs.map((i) => ns[i]).toList());

  static String formatDuration(num sec) => rc.formatDuration(sec.round());

  static int? parseDuration(String raw) {
    var s = _norm(raw).replaceAllMapped(_rSd, (m) => '${m.group(1)} ');
    if (s.isEmpty) return null;
    var total = 0.0;
    var ok = false;

    s = s.replaceAllMapped(
      RegExp(r'\b(?:one|1|an) and a half (hours?|hrs?|minutes?|mins?|seconds?|secs?)\b'),
      (m) {
        total += 1.5 * _uS(m.group(1)!);
        ok = true;
        return ' ';
      },
    );
    s = s.replaceAllMapped(
      RegExp(r'\ban? (hour|hr|minute|min|second|sec) and a half\b'),
      (m) {
        total += 1.5 * _uS(m.group(1)!);
        ok = true;
        return ' ';
      },
    );
    s = s.replaceAllMapped(
      RegExp(r'\b(?:a )?(half|quarter) (?:of )?(?:an? )?(hour|hr|minute|min)\b'),
      (m) {
        total += (m.group(1)!.startsWith('h') ? 0.5 : 0.25) * _uS(m.group(2)!);
        ok = true;
        return ' ';
      },
    );
    for (final m in _rDt.allMatches(s)) {
      final rawNum = m.group(1)!;
      final v = _durWords[rawNum] ?? double.tryParse(rawNum);
      if (v != null && v.isFinite) {
        total += v * _uS(m.group(2)!);
        ok = true;
      }
    }
    if (!ok) return null;
    return total.round().clamp(1, RyvoConstants.routineMaxWaitSeconds);
  }

  static String _pick(
    JuneConvMemory mem,
    String key, [
    Map<String, String>? vars,
  ]) {
    final arr = _v[key]!;
    final idx = ((mem.lastVariant[key] ?? -1) + 1) % arr.length;
    mem.lastVariant[key] = idx;
    var out = arr[idx];
    if (vars != null) {
      out = out.replaceAllMapped(
        RegExp(r'\{(\w+)\}'),
        (m) => vars[m.group(1)!] ?? '',
      );
    }
    return out;
  }

  static ({List<int> xs, bool oor, ({String t, String n, List<int> c})? ab})
  _resB(String t, List<String> ns) {
    var w = ' $t ';
    final xs = <int>[];
    var oor = false;
    ({String t, String n, List<int> c})? ab;

    final by = <String, List<int>>{};
    for (var i = 0; i < ns.length; i++) {
      final k = ns[i].toLowerCase().trim();
      if (k.isNotEmpty && !RegExp(r'^relay \d+$').hasMatch(k)) {
        (by[k] ??= <int>[]).add(i);
      }
    }
    final keys = by.keys.toList()..sort((a, b) => b.length.compareTo(a.length));
    for (final k in keys) {
      final r = RegExp(
        '(?<![\\p{L}\\p{N}\\p{M}])${RegExp.escape(k)}(?![\\p{L}\\p{N}\\p{M}])',
        unicode: true,
      );
      w = w.replaceAllMapped(r, (m) {
        final list = by[k]!;
        if (list.length > 1) {
          ab = (t: 'n', n: ns[list.first], c: list);
        } else {
          xs.add(list.first);
        }
        return ' ' * m.group(0)!.length;
      });
    }

    w = w.replaceAllMapped(_rRng, (m) {
      final a = int.parse(m.group(1)!);
      final b = int.parse(m.group(2)!);
      if (a < 1 || a > 8 || b < 1 || b > 8 || b < a) {
        oor = true;
      } else {
        for (var i = a - 1; i < b; i++) {
          xs.add(i);
        }
      }
      return ' ' * m.group(0)!.length;
    });
    w = w.replaceAllMapped(_rTyp, (m) {
      xs.add(_typoNums[m.group(1)!]! - 1);
      return ' ' * m.group(0)!.length;
    });
    w = w.replaceAllMapped(_rOrd, (m) {
      xs.add(_numMap[m.group(1)!]! - 1);
      return ' ' * m.group(0)!.length;
    });
    w = w.replaceAllMapped(_rLst, (m) {
      final parts = m.group(1)!.split(RegExp(r'[\s,&]+|\band\b'));
      for (final p in parts) {
        if (p.isEmpty) continue;
        final isD = RegExp(r'^\d+$').hasMatch(p);
        final v = isD ? int.parse(p) : (_numMap[p] ?? 0);
        if (v > 0 && v < 9) {
          xs.add(v - 1);
        } else if (isD) {
          oor = true;
        }
      }
      return ' ' * m.group(0)!.length;
    });
    w = w.replaceAllMapped(RegExp(r'\br(\d+)\b'), (m) {
      final n = int.parse(m.group(1)!);
      if (n > 0 && n < 9) {
        xs.add(n - 1);
      } else {
        oor = true;
      }
      return ' ' * m.group(0)!.length;
    });
    w = w.replaceAllMapped(RegExp(r'\b(?:lights?|lamps?|bulbs?|tube ?lights?)\b'), (m) {
      xs.add(0);
      return ' ' * m.group(0)!.length;
    });
    if (RegExp(r'\b(?:fans?|ceiling fans?)\b').hasMatch(w)) xs.add(1);
    if (RegExp(r'\bspares?\b').hasMatch(w)) {
      final spares = <int>[
        for (var i = 0; i < ns.length; i++)
          if (RegExp(r'\bspare\b', caseSensitive: false).hasMatch(ns[i])) i,
      ];
      if (spares.length > 1) {
        ab = (t: 's', n: '', c: spares);
      } else if (spares.length == 1) {
        xs.add(spares.first);
      }
    }

    final seen = <int>{};
    final unique = <int>[for (final x in xs) if (seen.add(x)) x];
    return (xs: unique, oor: oor, ab: ab);
  }

  static ({
    List<int> xs,
    List<int> ex,
    bool all,
    bool oor,
    ({String t, String n, List<int> c})? ab,
    bool bad,
    bool pro,
  })
  _resT(String t, List<String> ns) {
    final em = _rEx.firstMatch(t);
    final mn = em != null ? t.substring(0, em.start) : t;
    var all =
        _rAll.hasMatch(mn) ||
        RegExp(
          r'\b(?:turn|switch|shut|power|kill|put) (?:all (?:on|off)|(?:on|off) all)\b',
        ).hasMatch(mn);
    final base = all
        ? (xs: List<int>.of(_all), oor: false, ab: null)
        : _resB(mn, ns);
    var ex = <int>[];
    var xs = List<int>.of(base.xs);
    if (em != null) {
      final e = _resB(em.group(1)!, ns);
      if (e.ab != null) {
        return (
          xs: const <int>[],
          ex: const <int>[],
          all: false,
          oor: false,
          ab: e.ab,
          bad: false,
          pro: false,
        );
      }
      if (e.xs.isEmpty) {
        return (
          xs: const <int>[],
          ex: const <int>[],
          all: false,
          oor: e.oor,
          ab: null,
          bad: true,
          pro: false,
        );
      }
      ex = e.xs;
      xs = xs.where((i) => !ex.contains(i)).toList();
      all = false;
    }
    return (
      xs: xs,
      ex: ex,
      all: all || (xs.length == 8 && ex.isEmpty),
      oor: base.oor,
      ab: base.ab,
      bad: false,
      pro: RegExp(r'\b(?:it|them|that|those|this|same)\b').hasMatch(mn),
    );
  }

  static String? _getAct(String t) {
    if (RegExp(r'\b(?:toggle|flip)\b').hasMatch(t) &&
        !RegExp(r'\bflip\b.*\b(?:on|off)\b').hasMatch(t)) {
      return 'toggle';
    }
    final bm = RegExp(r'\bback (on|off)\b').firstMatch(t);
    if (bm != null) return 'turn_${bm.group(1)}';
    final on = RegExp(r'\b(?:enable|activate|start|on)\b').hasMatch(t);
    final off = RegExp(
      r'\b(?:kill|disable|deactivate|unplug|shut down|turn out|stop|off)\b',
    ).hasMatch(t);
    if (on && off) {
      return t.lastIndexOf('off') > t.lastIndexOf('on')
          ? 'turn_off'
          : 'turn_on';
    }
    if (off) return 'turn_off';
    if (on) return 'turn_on';
    return null;
  }

  static ({int sec, String rest})? _exDur(String raw) {
    final t = raw.replaceAllMapped(_rSd, (m) => '${m.group(1)} ');
    final patterns = <RegExp?>[
      _rIn,
      _rFn,
      RegExp(r'\btimer|countdown\b').hasMatch(t) ? _rTm : null,
    ];
    for (final r in patterns) {
      if (r == null) continue;
      final m = r.firstMatch(t);
      if (m == null) continue;
      final s = parseDuration(m.group(1)!);
      if (s != null) {
        final rest = '${t.substring(0, m.start)} ${t.substring(m.end)}'
            .replaceAll(RegExp(r' +'), ' ')
            .trim();
        return (sec: s, rest: rest);
      }
    }
    return null;
  }

  static List<({String t, String s})> _splitC(String t) {
    final out = <({String t, String s})>[];
    final st = t.split(
      RegExp(r' ?(?:;|\band then\b|\bthen\b|\balso\b|\bplus\b|\bbut\b(?! not\b)) ?'),
    );
    for (var si = 0; si < st.length; si++) {
      final seg = _trm(st[si]);
      if (seg.isEmpty) continue;
      final ps = <({String t, String s})>[];
      final r = RegExp(r' ?(,|\band\b|\bor\b) ?');
      var last = 0;
      for (final m in r.allMatches(seg)) {
        final l = seg.substring(last, m.start).trim();
        final rt = seg.substring(m.end).trim();
        final d = m.group(1)!;
        if (l.isEmpty ||
            rt.isEmpty ||
            RegExp(r'^(?:except|but not|excluding)\b').hasMatch(rt) ||
            (_rDp.hasMatch(rt) && parseDuration(l) != null) ||
            !_rLd.hasMatch(rt) ||
            (d == 'or' &&
                !RegExp(
                  r'\b(?:is|are|turn|switch|check|set|cancel|stop|just|instead)\b',
                ).hasMatch(rt))) {
          continue;
        }
        ps.add((t: _trm(l), s: d));
        last = m.end;
      }
      final tl = _trm(seg.substring(last));
      if (tl.isNotEmpty) {
        ps.add((t: tl, s: si < st.length - 1 ? 'strong' : ''));
      }
      for (var j = 0; j < ps.length; j++) {
        final p = ps[j];
        if (j == 0 && out.isNotEmpty && !_rLd.hasMatch(p.t)) {
          final prev = out.removeLast();
          out.add((t: '${prev.t} and ${p.t}', s: p.s));
        } else {
          out.add(p);
        }
      }
    }
    return out;
  }

  static ({String? time, int? days, List<String> phrases}) _parseSchedule(
    String raw,
  ) {
    var t = raw;
    var days = 0;
    var dayHit = false;
    var has = false;
    String? time;
    final phrases = <String>[];

    void cut(RegExp re, bool Function(Match m) fn) {
      t = t.replaceAllMapped(re, (m) {
        if (fn(m)) {
          final hit = m.group(0)!.trim();
          if (hit.isNotEmpty) phrases.add(hit.toLowerCase());
          has = true;
        }
        return ' ';
      });
    }

    cut(RegExp(r'\b(?:every ?day|everyday|daily|each day|all days?|every single day)\b', caseSensitive: false), (_) {
      days = 127;
      return true;
    });
    cut(RegExp(r'\bweek ?days?\b', caseSensitive: false), (_) {
      days |= 31;
      return true;
    });
    cut(RegExp(r'\bweek ?ends?\b', caseSensitive: false), (_) {
      days |= 96;
      return true;
    });
    cut(
      RegExp(
        r'\b(mon|tues|wed|weds|thu|thur|thurs|fri|sat|sun)(?:day)?\s*(?:to|through|thru|-|until)\s*(mon|tues|wed|weds|thu|thur|thurs|fri|sat|sun)(?:day)?\b',
        caseSensitive: false,
      ),
      (m) {
        final ia = _dayIdx[m.group(1)!.toLowerCase()];
        final ib = _dayIdx[m.group(2)!.toLowerCase()];
        if (ia == null || ib == null) return false;
        var i = ia;
        do {
          days |= 1 << i;
          i = (i + 1) % 7;
        } while (i != ib);
        days |= 1 << ib;
        dayHit = true;
        return true;
      },
    );
    cut(
      RegExp(
        r'\b(?:mon(?:day)?|tues(?:day)?|tue|wed(?:s|nesday)?|thur(?:s|sday)?|thu|fri(?:day)?|sat(?:urday)?|sun(?:day)?)\b',
        caseSensitive: false,
      ),
      (m) {
        final k = _dayIdx[m.group(0)!.toLowerCase()];
        if (k == null) return false;
        days |= 1 << k;
        dayHit = true;
        return true;
      },
    );
    cut(
      RegExp(r'\b(?:at\s+|around\s+|by\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b', caseSensitive: false),
      (m) {
        var h = int.parse(m.group(1)!);
        final mm = m.group(2) != null ? int.parse(m.group(2)!) : 0;
        final ap = m.group(3)!.toLowerCase();
        if (h < 1 || h > 12 || mm > 59) return false;
        final hh = ap == 'pm' ? (h == 12 ? 12 : h + 12) : (h == 12 ? 0 : h);
        time = '${hh.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}';
        return true;
      },
    );
    if (time == null) {
      cut(RegExp(r'\bat\s+(\d{1,2}):(\d{2})\b', caseSensitive: false), (m) {
        final h = int.parse(m.group(1)!);
        final mm = int.parse(m.group(2)!);
        if (h > 23 || mm > 59) return false;
        time = '${h.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}';
        return true;
      });
    }
    if (time == null) {
      cut(RegExp(r'\b(?:at\s+)?noon\b', caseSensitive: false), (_) {
        time = '12:00';
        return true;
      });
    }
    if (time == null) {
      cut(RegExp(r'\b(?:at\s+)?midnight\b', caseSensitive: false), (_) {
        time = '00:00';
        return true;
      });
    }
    if (time == null) return (time: null, days: null, phrases: phrases);
    return (
      time: time,
      days: (dayHit || has) ? (days != 0 ? days : 127) : 127,
      phrases: phrases,
    );
  }

  static ({List<rc.RoutineStep> steps, List<String> bad, bool allOn})
  _parseRoutineSteps(String body, List<String> ns) {
    final spans = <(int, int)>[
      for (final d in _rDb.allMatches(body)) (d.start, d.end),
    ];
    bool inSp(int i) => spans.any((s) => i >= s.$1 && i < s.$2);
    final parts = <String>[];
    var last = 0;
    for (final m in RegExp(r'[,;]|\bthen\b|\band\b|\bafter that\b').allMatches(body)) {
      if (inSp(m.start)) continue;
      parts.add(body.substring(last, m.start));
      last = m.end;
    }
    parts.add(body.substring(last));

    ({List<rc.RoutineStep>? steps, List<int>? targets, bool allOn})? one(
      String txt,
    ) {
      final seg = _trm(
        txt.replaceFirst(RegExp(r'^(?:and|then|also|please|first|next)\s+'), ''),
      );
      if (seg.isEmpty) return null;
      final seg2 = seg
          .replaceAll(RegExp(r'\bturns\b'), 'turn')
          .replaceAll(RegExp(r'\bswitches\b'), 'switch');
      if (RegExp(r'^(?:wait|hold|pause|delay)\b').hasMatch(seg2)) {
        final w = parseDuration(
          seg2.replaceFirst(RegExp(r'^(?:wait|hold|pause|delay)\s*(?:for\s*)?'), ''),
        );
        return w != null && w <= RyvoConstants.routineMaxWaitSeconds
            ? (steps: <rc.RoutineStep>[rc.RoutineStep.wait(waitSeconds: w)], targets: null, allOn: false)
            : null;
      }
      final dur = _exDur(seg2);
      final rest = dur != null
          ? _trm(dur.rest.replaceFirst(RegExp(r'\b(?:after|in|within|later)\b\s*$'), ''))
          : seg2;
      final t = _resT(rest, ns);
      final a = _getAct(rest);
      if (a != null && a != 'toggle' && (t.xs.isNotEmpty || t.all)) {
        if (t.all && a == 'turn_on') {
          return (steps: null, targets: null, allOn: true);
        }
        final out = <rc.RoutineStep>[
          if (dur != null)
            rc.RoutineStep.wait(
              waitSeconds: dur.sec.clamp(1, RyvoConstants.routineMaxWaitSeconds),
            ),
        ];
        if (t.all) {
          out.add(const rc.RoutineStep.allOff());
        } else {
          for (final x in t.xs) {
            out.add(rc.RoutineStep.switchAction(channel: x + 1, turnOn: a == 'turn_on'));
          }
        }
        return (steps: out, targets: null, allOn: false);
      }
      if (a == null && t.xs.isNotEmpty) {
        return (steps: null, targets: t.xs, allOn: false);
      }
      if (dur != null && rest.isEmpty) {
        return (
          steps: <rc.RoutineStep>[
            rc.RoutineStep.wait(
              waitSeconds: dur.sec.clamp(1, RyvoConstants.routineMaxWaitSeconds),
            ),
          ],
          targets: null,
          allOn: false,
        );
      }
      final pure = parseDuration(seg2);
      if (pure != null) {
        final rem = _trm(
          seg2
              .replaceAll(_rDb, ' ')
              .replaceAll(RegExp(r'\b(?:for|of|wait|hold|pause|delay)\b'), ' '),
        );
        if (rem.isEmpty) {
          return (
            steps: <rc.RoutineStep>[
              rc.RoutineStep.wait(
                waitSeconds: pure.clamp(1, RyvoConstants.routineMaxWaitSeconds),
              ),
            ],
            targets: null,
            allOn: false,
          );
        }
      }
      return null;
    }

    final steps = <rc.RoutineStep>[];
    final bad = <String>[];
    var allOn = false;
    for (var i = 0; i < parts.length; i++) {
      final r = one(parts[i]);
      if (r != null && r.targets != null && i + 1 < parts.length) {
        final r2 = one('${parts[i]} and ${parts[i + 1]}');
        if (r2 != null && r2.steps != null) {
          steps.addAll(r2.steps!);
          i++;
          continue;
        }
      }
      if (r != null && r.allOn) {
        allOn = true;
        continue;
      }
      if (r != null && r.steps != null) {
        steps.addAll(r.steps!);
      } else if (_trm(parts[i]).isNotEmpty) {
        final s = _trm(parts[i]);
        bad.add(s.length > 40 ? s.substring(0, 40) : s);
      }
    }
    return (steps: steps, bad: bad, allOn: allOn);
  }

  static String _askA(({String t, String n, List<int> c}) a) => a.t == 's'
      ? 'Which spare channel? ${_jn(a.c.map((i) => 'Spare ${i + 1}').toList())}.'
      : 'Multiple named ${a.n}. Which relay?';

  static String _describeSteps(List<rc.RoutineStep> steps, List<String> ns) => steps
      .map((s) => s.describe(ns))
      .join(', ');

  static String _fmt12(String hhmm) {
    final p = hhmm.split(':');
    final h = int.parse(p[0]);
    final m = int.parse(p[1]);
    return '${h % 12 == 0 ? 12 : h % 12}:${m.toString().padLeft(2, '0')} ${h >= 12 ? 'PM' : 'AM'}';
  }

  static JuneNluResult process(String rawText, JuneNluContext ctx) {
    final ns = List<String>.generate(
      RyvoConstants.switchCount,
      (i) => i < ctx.names.length && ctx.names[i].trim().isNotEmpty
          ? ctx.names[i].trim()
          : RyvoConstants.defaultSwitchNames[i],
    );
    final rl = List<bool?>.generate(
      RyvoConstants.switchCount,
      (i) => i < ctx.relays.length ? ctx.relays[i] : null,
    );
    final tm = ctx.timers;
    final now = ctx.now;
    final ms = now.millisecondsSinceEpoch;
    final mem = ctx.memory.copy();
    final memL = ctx.memories.map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    final rtL = List<rc.RoutineDef?>.generate(
      RyvoConstants.routineSlotCount,
      (i) => i < ctx.routines.length ? ctx.routines[i] : null,
    );
    final rtN = rtL.whereType<rc.RoutineDef>().toList();

    int rtIdx(String rawQ) {
      final q = _norm(rawQ)
          .replaceAll(RegExp(r'\broutines?\b'), ' ')
          .replaceAll(RegExp('["\']'), '')
          .trim();
      if (q.isEmpty) return -1;
      for (var i = 0; i < 6; i++) {
        final r = rtL[i];
        if (r != null && _norm(r.name) == q) return i;
      }
      if (q.length < 3) return -1;
      for (var i = 0; i < 6; i++) {
        final r = rtL[i];
        if (r != null && _norm(r.name).contains(q)) return i;
      }
      return -1;
    }

    var actions = <JuneAction>[];
    var rep = <String>[];
    var needsConfirmation = false;
    var confirmLabel = '';
    var fbHit = false;

    String tNm(int ch) => ch == 9 ? 'all switches' : ns[ch - 1];
    void pSay(String key, [Map<String, String>? vars]) =>
        rep.add(_pick(mem, key, vars));
    void sw(int idx, String a) =>
        actions.add(JuneAction(type: 'switch', idx: idx, actionStr: a));
    void aSw(String a) =>
        actions.add(JuneAction(type: 'all_switches', actionStr: a));
    void tc(int t) => actions.add(JuneAction(type: 'timer_cancel', target: t));
    void ts(int t, int a, int s) => actions.add(
      JuneAction(type: 'timer_set', target: t, actInt: a, seconds: s),
    );
    void sL(List<int> xs, String a) {
      mem.lastRelays = List<int>.of(xs);
      mem.lastAction = a;
    }

    JuneNluResult done([String? r, bool handled = true]) => JuneNluResult(
      reply: r ?? rep.join(' '),
      actions: actions,
      needsConfirmation: needsConfirmation,
      confirmLabel: confirmLabel,
      memory: mem,
      handled: handled,
    );

    String askAll(String type, [int sec = 0]) {
      needsConfirmation = true;
      confirmLabel = sec > 0 ? 'Schedule all 8 on' : 'Turn all 8 on';
      mem.pendingConfirm = JunePendingConfirm(
        type: type,
        expiresAtMs: ms + 60000,
        seconds: sec,
      );
      return sec > 0
          ? 'Confirm all eight on in ${formatDuration(sec)}?'
          : _pick(mem, 'askOn');
    }

    String bmeRead(String k, double? v, String Function(double) fmt) {
      if (ctx.bmeConnected == false) {
        return 'BME280 is not connected, cannot read $k.';
      }
      if (v == null) return '$k $_uv (no reading received yet).';
      if (ctx.isStateStale) {
        return 'Last known $k was ${fmt(v).replaceFirst(RegExp(r'\.$'), '')}, but it is stale (${ctx.staleNote}).';
      }
      return fmt(v);
    }

    final cl = _norm(rawText);
    if (cl.isEmpty) return done(_pick(mem, 'empty'));
    final hadQ = cl.contains('?');
    var st = _trm(cl);
    final wk0 = st.replaceFirst(RegExp(r'^(?:(?:hey|hi|hello|ok|okay) )?june\b[,! ]*'), '');
    st = _trm(wk0.replaceFirst(RegExp(r', please$'), ''));

    if (mem.pendingConfirm != null) {
      final p = mem.pendingConfirm!;
      mem.pendingConfirm = null;
      if (_rCan.hasMatch(st)) return done(_pick(mem, 'canC'));
      if (_rCfm.hasMatch(st)) {
        if (ms > p.expiresAtMs) return done(_pick(mem, 'exp'));
        if (p.type == 'timer_all_on') {
          mem.lastTimerRelays = <int>[9];
          ts(9, 1, p.seconds);
          return done(_pick(mem, 'tAOnD', <String, String>{'d': formatDuration(p.seconds)}));
        }
        sL(_all, 'all_on');
        aSw('turn_on');
        return done(_pick(mem, 'doneOn'));
      }
    }

    if (RegExp(r'^(?:never ?mind|forget it|scratch that)$').hasMatch(st)) {
      return done(_pick(mem, 'canC'));
    }
    st = st.replaceFirst(RegExp(r'^(?:no,? wait|wait,? no|actually,? no)[,! ]*'), '');
    if (st.isEmpty && wk0 != cl) return done(_pick(mem, 'greet'));
    if (RegExp(r'\b(?:never ?mind|forget it)$').hasMatch(st) &&
        st.split(' ').length > 2) {
      return done(_pick(mem, 'canC'));
    }

    // Routine creation.
    if (RegExp(
      r'\b(?:create|make|set up|add|build)\b.*\broutines?\b|\broutines?\b.*\b(?:create|make|set up|add|build)\b|\bnew\s+routines?\b|\broutines?\s+(?:called|named)\b',
    ).hasMatch(st)) {
      var name = '';
      var body = '';
      final km = RegExp(
        r'(?:called|named)\s+([^:,;]+?)(?=\s*[:,]|\s+(?:that|where|which|with)\b|$)',
      ).firstMatch(st);
      if (km != null) {
        name = _trm(km.group(1)!);
        body = st.substring(km.end);
      } else {
        final km2 = RegExp(
          r'\b(?:create|make|set up|add|build|new)\b(?:\s+(?:a|an|the|my))?\s+(.+?)\s+routines?\b',
        ).firstMatch(st);
        if (km2 != null) {
          name = _trm(km2.group(1)!);
          body = st.substring(km2.end);
        } else {
          body = st.replaceFirst(RegExp(r'^.*?\broutines?\b'), '');
        }
      }
      body = _trm(
        body
            .replaceFirst(RegExp(r'^[\s:,]+'), '')
            .replaceFirst(RegExp(r'^(?:that|where|which)\s+'), '')
            .replaceAll(RegExp(r'\bturns\b'), 'turn')
            .replaceAll(RegExp(r'\bswitches\b'), 'switch'),
      );
      final sched = _parseSchedule(body);
      for (final p in sched.phrases) {
        body = _trm(body.split(p).join(' '));
      }
      name = name
          .replaceAll(RegExp(r'\broutines?\b'), '')
          .replaceAll(RegExp('["\']'), '')
          .replaceFirst(RegExp(r'^(?:a|an|the|my)\s+'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (name.length > 24) name = name.substring(0, 24);
      name = name.replaceFirst(RegExp(r'^(?:a|an|the|my)$'), '');

      if (name.isEmpty) {
        pSay('rName');
      } else if (body.isEmpty) {
        pSay('rWhat');
      } else {
        final pr = _parseRoutineSteps(body, ns);
        if (pr.allOn) {
          pSay('rAllOn');
        } else if (pr.bad.isNotEmpty) {
          pSay('rBad', <String, String>{'c': pr.bad.first});
        } else if (pr.steps.isEmpty) {
          pSay('rWhat');
        } else if (pr.steps.length > RyvoConstants.routineMaxSteps) {
          pSay('rMany');
        } else {
          final encRes = rc.RoutineCodec.encode(
            name: name,
            steps: pr.steps,
            time: sched.time,
            daysMask: sched.days,
          );
          if (encRes.encoded == null) {
            pSay('rTooLong');
          } else {
            var slot = -1;
            for (var i = 0; i < 6; i++) {
              if (rtL[i] != null && _norm(rtL[i]!.name) == _norm(name)) {
                slot = i;
                break;
              }
            }
            if (slot < 0) {
              for (var i = 0; i < 6; i++) {
                if (rtL[i] == null) {
                  slot = i;
                  break;
                }
              }
            }
            if (slot < 0) {
              pSay('rFull');
            } else {
              actions.add(
                JuneAction(
                  type: 'routine_save',
                  slot: slot,
                  name: name,
                  steps: pr.steps,
                  time: sched.time,
                  days: sched.days,
                  encoded: encRes.encoded,
                ),
              );
              final tail = sched.time != null
                  ? ' It runs ${rc.RoutineCodec.describeDays(sched.days ?? 127)} at ${_fmt12(sched.time!)}.'
                  : ' Say run $name to use it.';
              rep.add('Saved routine $name: ${_describeSteps(pr.steps, ns)}.$tail');
            }
          }
        }
      }
      return done();
    }

    final cls = _splitC(st);
    final neg = <int>{};
    final sitU = <({int idx, String action, int repIdx})>[];
    var pNeg = false;
    List<int>? pend;

    for (var i = 0; i < cls.length; i++) {
      final rawClause = cls[i].t;
      final sep = i > 0 ? cls[i - 1].s : '';
      final c = _trm(
        rawClause
            .replaceFirst(RegExp(r'^(?:please|kindly|just|actually|instead|and|or) '), '')
            .replaceFirst(RegExp(r' please$'), ''),
      );
      if (c.isEmpty) continue;
      bool h(RegExp r) => r.hasMatch(c);

      if (pNeg &&
          (sep == 'and' || sep == 'or') &&
          !RegExp(r'\b(?:just|instead|only|actually)\b').hasMatch(rawClause) &&
          !_rNeg.hasMatch(c)) {
        final t = _resT(c, ns);
        neg.addAll(t.xs);
        rep.add(t.xs.isNotEmpty ? 'Leaving ${_nof(t.xs, ns)} alone too.' : 'Leaving that alone too.');
        continue;
      }
      if (_rNeg.hasMatch(c)) {
        pNeg = true;
        final nt = _resT(c, ns);
        if (nt.all) {
          pSay('negA');
        } else if (h(RegExp(r'\bauto(?:matic)? ?mode\b'))) {
          rep.add('Leaving auto mode as is.');
        } else if (h(RegExp(r'\bleds?\b|\bbrightness\b|\bsync(?:hroni[sz]ation)?\b'))) {
          rep.add('Leaving the LED settings as they are.');
        } else if (nt.xs.isNotEmpty) {
          neg.addAll(nt.xs);
          final x = nt.xs.first;
          var extra = '';
          if (nt.xs.length == 1) {
            if (h(RegExp(r'\bkeep\b.*\bon\b')) && rl[x] == false) extra = ' It is off.';
            if (h(RegExp(r'\bleave\b.*\boff\b')) && rl[x] == true) extra = ' It is on.';
          }
          rep.add('${_pick(mem, 'neg1', <String, String>{'n': _nof(nt.xs, ns)})}$extra');
        } else {
          rep.add('Leaving that alone.');
        }
        continue;
      }
      pNeg = false;

      if (h(RegExp(r"^(?:hi|hello|hey|yo|greetings|good (?:morning|afternoon|evening)|how are you|what'?s up)(?: there)?$"))) {
        final m = RegExp(r'(morning|afternoon|evening)').firstMatch(c);
        if (m != null) {
          final g = m.group(1)!;
          pSay('tod', <String, String>{'g': g, 'G': '${g[0].toUpperCase()}${g.substring(1)}'});
        } else {
          pSay(h(RegExp(r'how')) ? 'howru' : 'greet');
        }
        continue;
      }
      if (h(RegExp(r'^(?:thanks|thank you|awesome|cool|great)(?: june)?$'))) {
        pSay('thanks');
        continue;
      }
      if (h(RegExp(r'\b(?:help|what can you do|commands|examples)\b'))) {
        rep.add('Speak naturally, chain actions, say turn it off for context, set timers, check sensors, or use negations like do not touch the light. I ask before turning all eight on.');
        continue;
      }
      if (h(RegExp(r'\bwho (?:made|created|built|developed|wrote|programmed|coded|designed)\b.*\byou\b|\byour (?:maker|creator|developer|author|designer)\b|who made june\b'))) {
        pSay('madeBy');
        continue;
      }
      if (h(RegExp(r'\b(?:review|show|list|check|which)\b.*\buncertain\s+memor(?:y|ies)\b')) ||
          h(RegExp(r'\buncertain\s+memor(?:y|ies)\b'))) {
        actions.add(const JuneAction(type: 'memory_review_uncertain'));
        rep.add('Checking uncertain memories.');
        continue;
      }
      final corrM = RegExp(
        r'\b(?:correct|update|edit|change)\s+(?:my\s+|the\s+)?memor(?:y|ies)(?:\s+about)?\s+(.+?)\s+(?:to|with)\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(c);
      if (corrM != null) {
        final targetQ = _trm(corrM.group(1)!);
        final nextVal = _trm(corrM.group(2)!);
        if (targetQ.isNotEmpty && nextVal.isNotEmpty) {
          actions.add(
            JuneAction(
              type: 'memory_correct',
              name: targetQ,
              text: nextVal.length > 300 ? nextVal.substring(0, 300) : nextVal,
            ),
          );
          rep.add('Updating my memory about $targetQ.');
          continue;
        }
      }
      final recallSubjM = RegExp(
        r'\b(?:what\s+do\s+you\s+(?:remember|know)\s+about|tell\s+me\s+what\s+you\s+remember\s+about|recall\s+(?:memories\s+)?about)\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(c);
      if (recallSubjM != null) {
        final subj = _trm(recallSubjM.group(1)!);
        if (subj.isNotEmpty) {
          actions.add(JuneAction(type: 'memory_recall_subject', text: subj));
          rep.add('Checking what I remember about $subj.');
          continue;
        }
      }
      if (h(RegExp(r'\bwhat do you (?:remember|know)\b')) ||
          h(RegExp(r'\bdo you remember\b')) ||
          h(RegExp(r'\b(?:list|show|tell) me?(?: my| the)? memories?\b')) ||
          h(RegExp(r'\bmy memories\b'))) {
        if (memL.isNotEmpty) {
          final items = <String>[
            for (var k = 0; k < memL.length && k < 10; k++) '${k + 1}) ${memL[k]}',
          ].join('; ');
          final more = memL.length > 10 ? ' (and ${memL.length - 10} more)' : '';
          rep.add('I remember ${memL.length} ${memL.length == 1 ? 'thing' : 'things'}: $items$more. You can edit them in Settings.');
        } else {
          pSay('memNone');
        }
        continue;
      }
      if (h(RegExp(r'\b(?:remember|note|keep in mind)\b')) &&
          !h(RegExp(r'\b(?:what|which|list|show|tell)\b.*\b(?:remember|memories)\b'))) {
        final rm = RegExp(
          r'(?:remember|note|keep in mind)\b(?:\s+(?:that|this|it))?\s*[:,]?\s*(.+)$',
          caseSensitive: false,
        ).firstMatch(c);
        final txt = rm != null ? _trm(rm.group(1)!) : '';
        if (txt.isEmpty) {
          rep.add('Remember what?');
          continue;
        }
        final trimmed = txt.length > 300 ? txt.substring(0, 300) : txt;
        actions.add(JuneAction(type: 'memory_add', text: trimmed));
        pSay('memAdd', <String, String>{'t': trimmed});
        continue;
      }
      if (h(RegExp(r'\bforget\b')) ||
          (h(RegExp(r'\b(?:delete|remove|clear)\b')) && h(RegExp(r'\bmemor(?:y|ies)\b')))) {
        final fq = _trm(
          c
              .replaceFirst(RegExp(r'^.*?\b(?:forget|delete|remove|clear)\b'), '')
              .replaceAll(RegExp(r'\b(?:that|this|it|memory|memories|memorized|saved|about|the|my|from|thing)\b'), ' '),
        );
        if (memL.isEmpty) {
          pSay('memNone');
        } else if (fq.isEmpty) {
          actions.add(const JuneAction(type: 'memory_del_last'));
          pSay('memDel', <String, String>{'t': memL.last});
        } else {
          final toks = fq.split(RegExp(r'\s+')).where((w) => w.length >= 3).toList();
          final hits = <int>[
            for (var k = 0; k < memL.length; k++)
              if (toks.any((w) => memL[k].toLowerCase().contains(w))) k,
          ];
          if (hits.length == 1) {
            actions.add(JuneAction(type: 'memory_del', idx: hits.first));
            pSay('memDel', <String, String>{'t': memL[hits.first]});
          } else if (hits.length > 1) {
            pSay('memWhich', <String, String>{'n': '${hits.length}'});
          } else {
            pSay('memNo');
          }
        }
        continue;
      }
      if (memL.isNotEmpty &&
          (h(RegExp(r'^where\b')) || h(RegExp(r'\bwhere\b')) || h(RegExp(r'^why\b')) || h(RegExp(r'^what\b'))) &&
          !h(RegExp(r'\b(?:turn|switch|put|flip|toggle|kill|shut|cancel|stop|timer|time|date|temp|humid|press|motion|mq|gas|status|auto|on|off|routine)\b'))) {
        final qs = c.replaceAll(RegExp(r'\b(?:where|what|why|is|are|was|were|the|a|an|my|me|did|i|you|do|does|know|tell|about|again|please|it)\b'), ' ');
        final toks = qs.split(RegExp(r'\s+')).where((w) => w.length >= 3).toList();
        if (toks.isNotEmpty) {
          var bi = -1;
          var bs = 0;
          for (var k = 0; k < memL.length; k++) {
            final xl = memL[k].toLowerCase();
            final sc = toks.where(xl.contains).length;
            if (sc > bs) {
              bs = sc;
              bi = k;
            }
          }
          if (bi >= 0 && bs >= 1) {
            pSay('memRecall', <String, String>{'t': memL[bi]});
            continue;
          }
        }
      }

      if (h(RegExp(r'\broutines?\b'))) {
        if (h(RegExp(r'\b(?:what|which|list|show|tell|how many)\b')) &&
            !h(RegExp(r'\b(?:create|make|add|new|delete|remove|erase|drop|run|build)\b'))) {
          rep.add(
            rtN.isNotEmpty
                ? 'You have ${rtN.length} routine${rtN.length == 1 ? '' : 's'}. ${rtN.map((r) => '${r.name}: ${_describeSteps(r.steps, ns)}${r.time != null ? ' (runs ${rc.RoutineCodec.describeDays(r.daysMask ?? 127)} at ${_fmt12(r.time!)})' : ''}').join('; ')}.'
                : 'No routines yet. Say create a routine or add one in Settings.',
          );
          continue;
        }
        if (h(RegExp(r'\b(?:stop|cancel|abort|end|halt)\b'))) {
          if (ctx.runningRoutine != null) {
            actions.add(const JuneAction(type: 'routine_stop'));
            rep.add('Stopped ${ctx.runningRoutine!.name.isNotEmpty ? ctx.runningRoutine!.name : 'the routine'}.');
          } else {
            rep.add('No routine is running.');
          }
          continue;
        }
        if (h(RegExp(r'\b(?:delete|remove|erase|drop|clear)\b'))) {
          final q = _trm(c.replaceFirst(RegExp(r'^.*?\b(?:delete|remove|erase|drop|clear)\b'), '').replaceAll(RegExp(r'\broutines?\b'), ' '));
          final idx = rtIdx(q);
          if (idx >= 0) {
            actions.add(JuneAction(type: 'routine_delete', slot: idx));
            rep.add('Deleted routine ${rtL[idx]!.name}.');
          } else {
            rep.add(rtN.isNotEmpty
                ? 'No routine called ${q.isNotEmpty ? q : 'that'}. You have: ${rtN.map((r) => r.name).join(', ')}.'
                : 'No routines to delete.');
          }
          continue;
        }
        if (h(RegExp(r'\b(?:run|trigger|launch|execute|play|start|begin)\b'))) {
          if (rtN.isEmpty) {
            pSay('rNone');
            continue;
          }
          final q = _trm(c.replaceFirst(RegExp(r'^.*?\b(?:run|trigger|launch|execute|play|start|begin)\b'), '').replaceAll(RegExp(r'\b(?:the|my|please|now|up)\b'), ' '));
          if (q.isEmpty) {
            rep.add('Run which routine? You have: ${rtN.map((r) => r.name).join(', ')}.');
            continue;
          }
          final idx = rtIdx(q);
          if (idx >= 0) {
            actions.add(JuneAction(type: 'routine_run', slot: idx));
            pSay('rRun', <String, String>{'n': rtL[idx]!.name});
          } else {
            rep.add('${_pick(mem, 'rNoRun', <String, String>{'n': q})} You have: ${rtN.map((r) => r.name).join(', ')}.');
          }
          continue;
        }
      }
      if (h(RegExp(r'\b(?:run|trigger|launch|execute|play)\b')) && rtN.isNotEmpty) {
        final q = _trm(c.replaceFirst(RegExp(r'^.*?\b(?:run|trigger|launch|execute|play)\b'), '').replaceAll(RegExp(r'\b(?:the|my|please|now|routine)\b'), ' '));
        if (q.isEmpty) {
          rep.add('Run which routine? You have: ${rtN.map((r) => r.name).join(', ')}.');
        } else {
          final idx = rtIdx(q);
          if (idx >= 0) {
            actions.add(JuneAction(type: 'routine_run', slot: idx));
            pSay('rRun', <String, String>{'n': rtL[idx]!.name});
          } else {
            rep.add('${_pick(mem, 'rNoRun', <String, String>{'n': q})} You have: ${rtN.map((r) => r.name).join(', ')}.');
          }
        }
        continue;
      }

      // Situational phrases.
      ({RegExp re, int idx, String a, String k})? sit;
      for (final s in _sit) {
        if (s.$1.hasMatch(c)) {
          sit = (re: s.$1, idx: s.$2, a: s.$3, k: s.$4);
          break;
        }
      }
      if (sit != null) {
        if (sit.idx < 0) {
          aSw('turn_off');
          sL(_all, 'all_off');
          pSay(sit.k);
        } else {
          sw(sit.idx, sit.a);
          sL(<int>[sit.idx], sit.a);
          pSay(sit.k, <String, String>{'n': ns[sit.idx], 'e': ''});
          sitU.add((idx: sit.idx, action: sit.a, repIdx: rep.length - 1));
        }
        continue;
      }

      if (h(RegExp(r'^(?:do (?:that|it) again|repeat(?: that)?|same again|again)$'))) {
        final la = mem.lastAction;
        final lr = mem.lastRelays;
        if (la == null) {
          rep.add('Nothing to repeat.');
        } else if (la == 'all_on' || (la == 'turn_on' && lr.length == 8)) {
          rep.add(askAll('all_on'));
        } else if (la == 'all_off') {
          aSw('turn_off');
          rep.add('All off again.');
        } else if (lr.isNotEmpty) {
          for (final x in lr) {
            sw(x, la);
          }
          rep.add('Repeating for ${_nof(lr, ns)}.');
        } else {
          rep.add('Which switch?');
        }
        continue;
      }

      // Cancel timer.
      if (h(RegExp(r'\b(?:cancel|stop|clear|remove|delete|abort)\b')) &&
          (h(RegExp(r'\b(?:timers?|countdowns?)\b')) ||
              (h(RegExp(r'\b(?:it|that|this)\b')) &&
                  mem.lastTimerRelays.isNotEmpty &&
                  !h(RegExp(r'\b(?:turn|switch)\b'))))) {
        if (h(RegExp(r'\b(?:all|everything|every)\b')) || h(RegExp(r'^clear timers?$'))) {
          actions.add(const JuneAction(type: 'timer_cancel_all'));
          mem.lastTimerRelays = <int>[];
          pSay('tCanA');
        } else {
          final rs = c.replaceAll(RegExp(r'\b(?:cancel|stop|clear|remove|delete|abort|the|my|timers?|countdowns?|for|on|active|running)\b'), ' ').trim();
          final t = rs.isNotEmpty ? _resT(rs, ns) : (xs: <int>[], ex: <int>[], all: false, oor: false, ab: null, bad: false, pro: false);
          final lt = mem.lastTimerRelays;
          if (t.ab != null) {
            rep.add(_askA(t.ab!));
          } else if (t.all) {
            tc(9);
            mem.lastTimerRelays = <int>[];
            rep.add('Cancelled all-switch timer.');
          } else if (t.xs.isNotEmpty) {
            for (final x in t.xs) {
              tc(x + 1);
            }
            mem.lastTimerRelays = t.xs.map((x) => x + 1).toList();
            pSay('tCan1', <String, String>{'n': _nof(t.xs, ns)});
          } else if (lt.isNotEmpty) {
            for (final x in lt) {
              tc(x);
            }
            rep.add('Cancelled ${_jn(lt.map(tNm).toList())} timer.');
            mem.lastTimerRelays = <int>[];
          } else if (tm.length == 1) {
            tc(tm.first.channel);
            rep.add('Cancelled ${tNm(tm.first.channel)} timer.');
          } else {
            rep.add(tm.isNotEmpty
                ? 'Timers on ${_jn(tm.map((x) => tNm(x.channel)).toList())}. Which one?'
                : 'No active timers.');
          }
        }
        continue;
      }

      final dur = _exDur(c);
      if (h(RegExp(r'\b(?:timers?|countdowns?|how long(?: is)? left|time left|when (?:does|will))\b')) &&
          dur == null) {
        final qt = _resT(
          c.replaceAll(RegExp(r'\b(?:timers?|countdowns?|active|running|any|my|list|show|status|check|left|remaining|on|for|is|are|there|the|when|does|will|turn|off)\b'), ' '),
          ns,
        );
        if (qt.ab != null) {
          rep.add(_askA(qt.ab!));
        } else if (qt.xs.length == 1) {
          final q = qt.xs.first;
          rc.ActiveTimer? found;
          for (final t in tm) {
            if (t.channel == q + 1) {
              found = t;
              break;
            }
          }
          mem.lastRelays = <int>[q];
          if (found != null) {
            mem.lastTimerRelays = <int>[q + 1];
            rep.add('${ns[q]} turns ${found.action == 1 ? 'on' : 'off'} in ${formatDuration(found.remainingSeconds)}.');
          } else {
            rep.add('No timer for ${ns[q]}.');
          }
        } else if (tm.isEmpty) {
          pSay('tNone');
        } else {
          if (tm.length == 1) mem.lastTimerRelays = <int>[tm.first.channel];
          rep.add('${tm.map((x) => '${tNm(x.channel)} turns ${x.action == 1 ? 'on' : 'off'} in ${formatDuration(x.remainingSeconds)}').join('. ')}.');
        }
        continue;
      }

      if (dur != null) {
        final dA = _getAct(dur.rest);
        final tr = _resT(dur.rest.replaceAll(RegExp(r'\b(?:set|schedule|timer|countdown|for)\b'), ' '), ns);
        if (tr.oor || tr.ab != null || tr.bad || dA == null || dA == 'toggle') {
          rep.add(tr.oor ? _oor : (tr.ab != null ? _askA(tr.ab!) : (tr.bad ? 'Which switch to exclude?' : 'Turn it on or off?')));
          continue;
        }
        final b = dA == 'turn_on' ? 1 : 0;
        final dT = formatDuration(dur.sec);
        if (tr.all) {
          if (b == 1) {
            rep.add(askAll('timer_all_on', dur.sec));
          } else {
            ts(9, 0, dur.sec);
            mem.lastTimerRelays = <int>[9];
            pSay('tAOff', <String, String>{'d': dT});
          }
        } else {
          final xs = tr.xs.isNotEmpty ? tr.xs : (tr.pro ? mem.lastRelays : const <int>[]);
          if (xs.isEmpty) {
            rep.add('Which switch?');
          } else {
            for (final x in xs) {
              ts(x + 1, b, dur.sec);
            }
            mem.lastTimerRelays = xs.map((x) => x + 1).toList();
            mem.lastRelays = List<int>.of(xs);
            pSay('tSet', <String, String>{
              'n': tr.ex.isNotEmpty && xs.length == 8 - tr.ex.length ? 'everything' : _nof(xs, ns),
              'a': b == 1 ? 'on' : 'off',
              'd': dT,
              'e': tr.ex.isNotEmpty ? ' except ${_nof(tr.ex, ns)}' : '',
            });
          }
        }
        continue;
      }

      if (h(RegExp(r"\b(?:what time|what(?:'s|s| is) the time|tell me the time|current time)\b|^(?:the )?time$"))) {
        final hr = now.hour;
        final mn = now.minute;
        pSay('time', <String, String>{
          't': '${hr % 12 == 0 ? 12 : hr % 12}:${mn < 10 ? '0$mn' : '$mn'} ${hr >= 12 ? 'PM' : 'AM'}',
        });
        continue;
      }
      if (h(RegExp(r"\b(?:what day is it|what(?:'s|s| is) the date|today'?s? date|current date)\b|^(?:the )?date$"))) {
        pSay('date', <String, String>{
          'd': '${_daysFull[now.weekday % 7]}, ${_months[now.month - 1]} ${now.day}',
        });
        continue;
      }
      // -----------------------------------------------------------------
      // Ryvo hardware/automation knowledge (read-only, zero actions).
      // -----------------------------------------------------------------
      if (h(RegExp(r'\b(?:what does|how does)\b.*\bled\s+sync(?:hroni[sz]ation)?\b|\bexplain\b.*\bhow\s+led\s+sync\b'))) {
        rep.add(
          'Relay LED Sync mirrors Relays 1 through 8 onto an 8-LED addressable strip every 150 milliseconds using each relay\'s actual state. '
          'Each channel has independent ON and OFF colours, a mapping enable bit, and global brightness from 0 to 100 percent. '
          'When sync is off or a channel is unmapped, its LED stays black. '
          'Note that the strip data pin is kept unset as a sentinel in the board config until configured.',
        );
        continue;
      }
      if (h(RegExp(r"\b(?:how does|what does)\b.*\bauto(?:matic)?\s*mode\b|\bwhy\s+(?:didn'?t|did not|isn'?t|is not)\b.*\bfan\b.*\bauto"))) {
        final amTxt = ctx.autoMode == null
            ? 'unknown'
            : (ctx.autoMode! ? 'on' : 'off');
        final bmeTxt = ctx.bmeConnected == false
            ? 'BME280 is not connected'
            : (ctx.bmeConnected == true ? 'BME280 is connected' : 'BME280 status is unknown');
        final threshTxt = ctx.fanThresh != null
            ? '${ctx.fanThresh!.toStringAsFixed(1)} $_dc (off at ${(ctx.fanThresh! - 1.5).toStringAsFixed(1)} $_dc)'
            : 'unknown threshold';
        final motTxt = ctx.motionTimeout != null
            ? formatDuration(ctx.motionTimeout!.round())
            : 'unknown timeout';
        final staleTail = ctx.isStateStale ? ' Note: ${ctx.staleNote}.' : '';
        rep.add(
          'Auto mode is currently $amTxt. When on, motion turns Relay 1 (Light) on and turns it off after the motion timeout ($motTxt), '
          'and BME280 temperature turns Relay 2 (Fan) on at or above $threshTxt with 1.5 degree hysteresis, skipping readings older than 60 seconds. '
          '$bmeTxt.$staleTail',
        );
        continue;
      }
      if (h(RegExp(r'\bwhat\s+happens\s+(?:if|when)\b.*\b(?:esp32|ryvo|board)\b.*\b(?:wi-?fi|disconnect|offline)'))) {
        rep.add(
          'If Wi-Fi drops, the ESP32 does not reboot (reboot timeout is 0 seconds). Local wall switches, timers, routines, and auto mode keep running on the board, '
          'but remote app and voice commands cannot execute while it is disconnected.',
        );
        continue;
      }
      if (h(RegExp(r'\b(?:how do|what do)\b.*\bwall\s+switch(?:es)?\b'))) {
        final mcpTxt = ctx.mcpConnected == true
            ? 'MCP23017 is currently connected.'
            : (ctx.mcpConnected == false
                  ? 'MCP23017 is not connected right now.'
                  : 'MCP23017 connection status is unknown.');
        rep.add(
          'Wall switches 1 through 8 read through the MCP23017 I2C expander and toggle Relays 1 through 8. '
          'If the expander fails or during the first 5 seconds after boot, wall switch reads are ignored. $mcpTxt',
        );
        continue;
      }

      // -----------------------------------------------------------------
      // Relay LED intelligence (sync, brightness, map, enable, ON/OFF
      // colour, configuration explanation, follow-ups & clarification).
      // -----------------------------------------------------------------
      final isLedMention = h(
        RegExp(
          r'\bleds?\b|\bbrightness\b|\bsync(?:hroni[sz]ation)?\b|\bled\s+map\b|\bled\s+mask\b',
        ),
      );
      final isLedFollowUpColor =
          !isLedMention &&
          h(RegExp(r'\b(?:colou?rs?|on\s+colou?r|off\s+colou?r)\b')) &&
          (mem.lastSubject == 'led' || mem.lastLedChannels.isNotEmpty);
      final isBareColorFollowUp =
          !isLedMention &&
          !isLedFollowUpColor &&
          h(RegExp(r'^(?:make|change|set|paint|turn)\s+(?:it|that|this|the same(?: one)?)(?:\s+colou?r)?\s+(?:to\s+)?[a-z0-9#]+(?:\s+[a-z0-9]+)?$')) &&
          _findLedColorInClause(c) != null;
      final isBareBrightFollowUp =
          !isLedMention &&
          h(RegExp(r'^(?:make\s+(?:it|them|that|this)\s+(?:brighter|dimmer|darker)|brighter|dimmer|dim\s+(?:it|them|that|this)|turn\s+(?:it|them)\s+(?:up|down)|(?:increase|decrease|raise|lower)\s+(?:it|the\s+brightness))$'));

      if (isLedMention || isLedFollowUpColor || isBareColorFollowUp || isBareBrightFollowUp) {
        // Guard broad preference/hypothetical/advice statements so they
        // never accidentally trigger LED hardware writes.
        final isAdviceOrHypo = h(
          RegExp(
            r'^(?:should\s+i|would\s+it|could\s+(?:i|we)\s+hypothetically|what\s+(?:if|about)\b.*\b(?:should|would)\b|i\s+(?:love|like|hate|prefer|want\s+to\s+know|think)\b|my\s+favou?rite\b)',
          ),
        );
        if (isAdviceOrHypo) {
          rep.add('I will not change the LED settings from a question or preference. Tell me directly if you want me to change them.');
          continue;
        }
        // Guard pure educational questions ("tell me about LED strips").
        if (h(RegExp(r'\b(?:tell me about|what is a|what are)\b.*\bled\s+strips?\b'))) {
          rep.add('Ryvo supports an 8-LED addressable strip synced 1-to-1 with Relays 1 through 8, with global sync, brightness, per-channel mapping, and independent ON and OFF colours.');
          continue;
        }

        final isLedReadQ =
            h(RegExp(r'\b(?:explain|describe|show|list|summary|summarize|status|config(?:uration)?|settings?|how\s+(?:is|are))\b')) &&
            !h(RegExp(r'\b(?:set|change|make|turn|switch|enable|disable|map|unmap|dim|brighten|increase|decrease|raise|lower|paint|update)\b'));
        final isSyncQ =
            h(RegExp(r'\bsync(?:hroni[sz]ation)?\b')) &&
            (hadQ || h(RegExp(r'^(?:is|are|check|what)\b'))) &&
            !h(RegExp(r'\b(?:turn|switch|enable|disable|set|toggle|flip)\b'));
        final isBrightQ =
            h(RegExp(r'\bbrightness\b|\bhow\s+bright\b')) &&
            (hadQ || h(RegExp(r'^(?:what|how|check|is|tell|show)\b'))) &&
            !h(RegExp(r'\b(?:set|change|make|turn|dim|brighten|increase|decrease|raise|lower)\b|\d+\s*(?:%|percent)'));
        final isMapQ =
            h(RegExp(r'\b(?:map(?:ping)?|mask|enabled|mapped|disabled)\b')) &&
            (hadQ || h(RegExp(r'^(?:is|are|what|which|check|show)\b'))) &&
            !h(RegExp(r'\b(?:set|change|enable|disable|map|unmap|turn|switch)\b'));
        final isColorQ =
            (h(RegExp(r'\bcolou?rs?\b')) || h(RegExp(r'^what\s+about\b'))) &&
            (hadQ || h(RegExp(r'^(?:what|which|check|show|tell)\b'))) &&
            !h(RegExp(r'\b(?:set|change|make|paint|update|turn)\b'));

        // 1) Read-only LED queries / explanation.
        if (isBrightQ) {
          mem.lastSubject = 'led_brightness';
          final b = ctx.relayLed?.brightness;
          if (b == null) {
            rep.add('Current LED brightness is unavailable (not yet received from the board).');
          } else if (ctx.isStateStale) {
            rep.add('Last known LED brightness was $b%, but it is stale (${ctx.staleNote}).');
          } else {
            rep.add('Current LED brightness is $b%.');
          }
          continue;
        }
        if (isSyncQ) {
          mem.lastSubject = 'led_sync';
          final s = ctx.relayLed?.sync;
          if (s == null) {
            rep.add('LED synchronisation status is unavailable (not yet received from the board).');
          } else if (ctx.isStateStale) {
            rep.add('Last known LED synchronisation was ${s ? 'on' : 'off'}, but it is stale (${ctx.staleNote}).');
          } else {
            rep.add('LED synchronisation is ${s ? 'on' : 'off'}.');
          }
          continue;
        }
        if (isLedReadQ || isMapQ || isColorQ) {
          final lt = _resLedTargets(c, ns);
          if (lt.oor) {
            rep.add('Room 1 only has relays 1 through 8 and LEDs 1 through 8.');
            continue;
          }
          if (lt.ab != null) {
            rep.add(_askA(lt.ab!));
            continue;
          }
          int? focus;
          if (lt.xs.length == 1) {
            focus = lt.xs.first;
            mem.lastLedChannels = <int>[focus];
            mem.lastRelays = <int>[focus];
          } else if (lt.hasPronoun && !lt.mentionsRelay && mem.lastLedChannels.length == 1) {
            focus = mem.lastLedChannels.first;
          } else if (lt.hasPronoun && lt.mentionsRelay && mem.lastRelays.length == 1) {
            focus = mem.lastRelays.first;
          }
          mem.lastSubject = 'led';
          rep.add(
            describeRelayLedConfig(
              ctx.relayLed,
              ns,
              stale: ctx.isStateStale,
              staleReason: ctx.staleNote,
              focusChannel: focus,
            ),
          );
          continue;
        }

        // 2) Brightness (explicit percentage or relative brighter/dimmer).
        final isBrightCmd =
            isBareBrightFollowUp ||
            h(RegExp(r'\b(?:brightness|brighter|dimmer|dim|brighten)\b')) ||
            (h(RegExp(r'\b(?:increase|decrease|raise|lower)\b')) && h(RegExp(r'\bleds?\b')));
        if (isBrightCmd) {
          final isRelUp = h(RegExp(r'\b(?:brighter|brighten|increase|raise|turn.*up|more bright)\b'));
          final isRelDown = h(RegExp(r'\b(?:dimmer|darker|decrease|lower|turn.*down|less bright)\b')) ||
              (h(RegExp(r'\bdim\b')) && !h(RegExp(r'\bto\s+-?\d')));
          final numM = RegExp(r'(?:to|at|brightness)\s+(-?\d+(?:\.\d+)?)\s*(?:%|percent)?\b|(-?\d+(?:\.\d+)?)\s*(?:%|percent)\b').firstMatch(c);

          if ((isRelUp || isRelDown) && !h(RegExp(r'\bto\s+-?\d'))) {
            if (isBareBrightFollowUp &&
                mem.lastSubject != 'led' &&
                mem.lastSubject != 'led_brightness' &&
                mem.lastSubject != 'led_sync') {
              rep.add('Do you mean the Relay LED strip brightness? Room lights are relay on or off only, so tell me if you want to adjust the LED brightness.');
              continue;
            }
            if (ctx.isStateStale) {
              rep.add('Current LED brightness is stale (${ctx.staleNote}), so I cannot adjust it relatively. Give me an exact percentage from 0 to 100.');
              continue;
            }
            final cur = ctx.relayLed?.brightness;
            if (cur == null) {
              rep.add('Current LED brightness is unknown, so I cannot adjust it relatively. Give me an exact percentage from 0 to 100.');
              continue;
            }
            final byM = RegExp(r'\bby\s+(\d+(?:\.\d+)?)\s*(?:%|percent)?\b').firstMatch(c);
            final step = byM != null ? double.parse(byM.group(1)!).round() : 20;
            final delta = isRelUp ? step : -step;
            final next = (cur + delta).clamp(0, RyvoConstants.relayLedBrightnessMax);
            if (next == cur) {
              rep.add('LED brightness is already at $cur%.');
              continue;
            }
            mem.lastSubject = 'led_brightness';
            actions.add(JuneAction(type: 'relay_led_brightness', value: next));
            rep.add('Setting LED brightness to $next%.');
            continue;
          }

          int? targetPct;
          if (numM != null) {
            final rawN = numM.group(1) ?? numM.group(2);
            final parsed = double.tryParse(rawN ?? '');
            if (parsed != null) targetPct = parsed.round();
          } else if (h(RegExp(r'\b(?:max(?:imum)?|full)\b'))) {
            targetPct = 100;
          } else if (h(RegExp(r'\b(?:half|mid(?:dle)?)\b'))) {
            targetPct = 50;
          } else if (h(RegExp(r'\b(?:min(?:imum)?|zero)\b'))) {
            targetPct = 0;
          }
          if (targetPct == null) {
            rep.add('What brightness percentage (0 to 100) should I set for the LEDs?');
            continue;
          }
          if (targetPct < 0 || targetPct > RyvoConstants.relayLedBrightnessMax) {
            rep.add('LED brightness must be between 0% and 100%.');
            continue;
          }
          mem.lastSubject = 'led_brightness';
          actions.add(JuneAction(type: 'relay_led_brightness', value: targetPct));
          rep.add('Setting LED brightness to $targetPct%.');
          continue;
        }

        // 3) Global LED synchronisation switch.
        if (h(RegExp(r'\bsync(?:hroni[sz]ation|ing)?\b'))) {
          final act = _getAct(c);
          if (act == null) {
            rep.add('Turn LED synchronisation on or off?');
            continue;
          }
          mem.lastSubject = 'led_sync';
          if (act == 'toggle') {
            final cur = ctx.relayLed?.sync;
            if (cur == null) {
              rep.add('Current LED sync state is unknown. Say turn LED synchronisation on or off.');
              continue;
            }
            actions.add(JuneAction(type: 'relay_led_sync', flag: !cur));
            rep.add('Turning LED synchronisation ${!cur ? 'on' : 'off'}.');
          } else {
            final on = act == 'turn_on';
            actions.add(JuneAction(type: 'relay_led_sync', flag: on));
            rep.add('Turning LED synchronisation ${on ? 'on' : 'off'}.');
          }
          continue;
        }

        // 4) Whole LED map mask (`set LED map to 170`, `enable/disable all LED mappings`).
        final mapNumM = RegExp(r'\b(?:led\s+)?(?:map|mask)(?:\s+value)?\s*(?:to|=|is)?\s*(-?\d+)\b').firstMatch(c);
        if (mapNumM != null) {
          final mask = int.tryParse(mapNumM.group(1)!);
          if (mask == null || mask < 0 || mask > 255) {
            rep.add('LED map mask must be a whole number from 0 to 255.');
            continue;
          }
          mem.lastSubject = 'led';
          actions.add(JuneAction(type: 'relay_led_map', value: mask));
          rep.add('Setting LED map mask to $mask.');
          continue;
        }
        if (h(RegExp(r'\b(?:all|every)\b.*\bled\s+(?:map(?:ping)?s?|links?)\b|\b(?:map|unmap)\s+all\s+(?:relays?|leds?)\b|\b(?:enable|disable)\s+all\s+leds?\b'))) {
          final enableAll = !h(RegExp(r'\b(?:disable|unmap|off|clear|none)\b'));
          final mask = enableAll ? 255 : 0;
          mem.lastSubject = 'led';
          actions.add(JuneAction(type: 'relay_led_map', value: mask));
          rep.add(enableAll ? 'Enabling LED mapping for all 8 relays.' : 'Disabling LED mapping for all 8 relays.');
          continue;
        }

        // 5) Colour configuration (independent ON and OFF slots).
        final foundColor = _findLedColorInClause(c);
        final hasExplicitOnSlot = h(RegExp(r'\bon\s+colou?rs?\b|\bon\s+state\b|\bwhen\s+(?:it(?:\x27s|s|\s+is)\s+)?on\b|\bled\s+on\b'));
        final hasExplicitOffSlot = h(RegExp(r'\boff\s+colou?rs?\b|\boff\s+state\b|\bwhen\s+(?:it(?:\x27s|s|\s+is)\s+)?off\b|\bled\s+off\b'));
        final looksLikeColorCmd =
            foundColor != null ||
            hasExplicitOnSlot ||
            hasExplicitOffSlot ||
            h(RegExp(r'\bcolou?rs?\b')) ||
            h(RegExp(r'\b(?:set|change|make|paint|update)\b.*\bleds?\b.*\bto\s+[a-z0-9#]'));

        if (looksLikeColorCmd && (foundColor != null || h(RegExp(r'\b(?:set|change|make|paint|update)\b.*\bto\s+')))) {
          // Reject unknown colour names honestly instead of guessing.
          if (foundColor == null) {
            final rawColM = RegExp(r'\bto\s+([a-z0-9#][a-z0-9# ]{0,24})$').firstMatch(c);
            final badCol = rawColM != null ? _trm(rawColM.group(1)!) : '';
            if (badCol.isNotEmpty) {
              rep.add(
                'I do not recognise the LED colour "$badCol". Try red, green, blue, white, warm white, yellow, orange, amber, purple, cyan, pink, black, or a hex code like #00FF88.',
              );
              continue;
            }
          }
          if (foundColor != null) {
            if (isBareColorFollowUp &&
                mem.lastSubject != 'led' &&
                mem.lastSubject != 'led_brightness' &&
                mem.lastSubject != 'led_sync') {
              rep.add('Which relay LED should I change to ${foundColor.name}?');
              continue;
            }
            final lt = _resLedTargets(c, ns);
            if (lt.oor) {
              rep.add('Room 1 only has relays 1 through 8 and LEDs 1 through 8.');
              continue;
            }
            if (lt.ab != null) {
              rep.add(_askA(lt.ab!));
              continue;
            }
            List<int> chs = lt.xs;
            if (chs.isEmpty && (lt.hasPronoun || isLedFollowUpColor || isBareColorFollowUp)) {
              final primary = lt.mentionsRelay ? mem.lastRelays : mem.lastLedChannels;
              final secondary = lt.mentionsRelay ? mem.lastLedChannels : mem.lastRelays;
              final chosen = primary.isNotEmpty ? primary : secondary;
              if (lt.singularPronoun && chosen.length > 1) {
                rep.add('Which relay LED do you mean? ${_jn(chosen.map((x) => 'Relay ${x + 1} (${ns[x]})').toList())}.');
                continue;
              }
              chs = List<int>.of(chosen);
            }
            if (chs.isEmpty) {
              rep.add('Which relay LED should I change to ${foundColor.name}?');
              continue;
            }
            final bool isOnSlot;
            if (hasExplicitOffSlot && !hasExplicitOnSlot) {
              isOnSlot = false;
            } else if (hasExplicitOnSlot && !hasExplicitOffSlot) {
              isOnSlot = true;
            } else if (isBareColorFollowUp && mem.lastLedOnState != null) {
              isOnSlot = mem.lastLedOnState!;
            } else {
              isOnSlot = true; // e.g. "Change Relay 1 LED to blue." -> ON colour.
            }
            mem.lastLedChannels = List<int>.of(chs);
            mem.lastRelays = List<int>.of(chs);
            mem.lastLedOnState = isOnSlot;
            mem.lastSubject = 'led';
            for (final ch in chs) {
              actions.add(
                JuneAction(
                  type: 'relay_led_color',
                  idx: ch,
                  flag: isOnSlot,
                  value: foundColor.rgb,
                  colorName: foundColor.name,
                ),
              );
            }
            final slotLbl = isOnSlot ? 'ON' : 'OFF';
            final namesLbl = _jn(chs.map((ch) => 'Relay ${ch + 1} (${ns[ch]})').toList());
            rep.add('Setting $namesLbl LED $slotLbl colour to ${foundColor.name}.');
            continue;
          }
        }

        // 6) Per-relay LED mapping enable/disable (never flips the relay!).
        final enableHit = h(RegExp(r'\b(?:enable|map|activate|turn\s+on|switch\s+on|link|on)\b'));
        final disableHit = h(RegExp(r'\b(?:disable|unmap|deactivate|turn\s+off|switch\s+off|unlink|off)\b'));
        if (enableHit || disableHit) {
          final enabled = enableHit && !disableHit
              ? true
              : (disableHit && !enableHit
                    ? false
                    : c.lastIndexOf(RegExp(r'\b(?:enable|map|on)\b')) > c.lastIndexOf(RegExp(r'\b(?:disable|unmap|off)\b')));
          final lt = _resLedTargets(c, ns);
          if (lt.oor) {
            rep.add('Room 1 only has relays 1 through 8 and LEDs 1 through 8.');
            continue;
          }
          if (lt.ab != null) {
            rep.add(_askA(lt.ab!));
            continue;
          }
          List<int> chs = lt.xs;
          if (chs.isEmpty && lt.hasPronoun) {
            final primary = lt.mentionsRelay ? mem.lastRelays : mem.lastLedChannels;
            final secondary = lt.mentionsRelay ? mem.lastLedChannels : mem.lastRelays;
            final chosen = primary.isNotEmpty ? primary : secondary;
            if (lt.singularPronoun && chosen.length > 1) {
              rep.add('Which relay LED do you mean? ${_jn(chosen.map((x) => 'Relay ${x + 1} (${ns[x]})').toList())}.');
              continue;
            }
            chs = List<int>.of(chosen);
          }
          if (chs.isEmpty) {
            rep.add('Which relay LED should I ${enabled ? 'enable' : 'disable'}?');
            continue;
          }
          mem.lastLedChannels = List<int>.of(chs);
          mem.lastRelays = List<int>.of(chs);
          mem.lastSubject = 'led';
          for (final ch in chs) {
            actions.add(JuneAction(type: 'relay_led_enabled', idx: ch, flag: enabled));
          }
          final namesLbl = _jn(chs.map((ch) => 'Relay ${ch + 1} (${ns[ch]})').toList());
          rep.add('${enabled ? 'Enabling' : 'Disabling'} LED mapping for $namesLbl.');
          continue;
        }

        // Unspecified LED request: clarify instead of guessing.
        rep.add('What would you like me to do with the relay LEDs? You can control sync, brightness (0 to 100%), mapping per relay, or ON and OFF colours.');
        continue;
      }
      if (h(RegExp(r'\b(?:auto(?:matic)?|manual) ?mode\b'))) {
        final am = ctx.autoMode;
        mem.lastSubject = 'auto_mode';
        if ((hadQ || h(RegExp(r'\b(?:is|status|check)\b'))) &&
            !h(RegExp(r'\b(?:turn|switch|enable|disable|set|toggle|flip)\b'))) {
          if (am == null) {
            rep.add('Auto mode status is $_uv (not yet received from the board).');
          } else if (ctx.isStateStale) {
            rep.add('Last known auto mode was ${am ? 'on' : 'off'}, but it is stale (${ctx.staleNote}).');
          } else {
            rep.add('Auto mode is ${am ? 'on' : 'off'}.');
          }
        } else if (h(RegExp(r'\b(?:toggle|flip)\b'))) {
          actions.add(const JuneAction(type: 'auto_mode', actionStr: 'toggle'));
          rep.add('Toggling auto mode.');
        } else {
          final isOn = !h(RegExp(r'\b(?:manual|off|disable)\b'));
          if (!isOn || h(RegExp(r'\b(?:on|enable)\b'))) {
            actions.add(JuneAction(type: 'auto_mode', actionStr: isOn ? 'turn_on' : 'turn_off'));
            rep.add('Auto mode ${isOn ? 'on' : 'off'}.');
          } else {
            rep.add('Turn auto mode on or off?');
          }
        }
        continue;
      }

      if (h(RegExp(r'\bfan\s+(?:temp(?:erature)?\s+)?threshold\b'))) {
        final ft = ctx.fanThresh;
        if (ft == null) {
          rep.add('Fan temperature threshold is $_uv (not yet received from the board).');
        } else if (ctx.isStateStale) {
          rep.add('Last known fan temperature threshold was ${ft.toStringAsFixed(1)} $_dc, but it is stale (${ctx.staleNote}).');
        } else {
          rep.add('Fan temperature threshold is ${ft.toStringAsFixed(1)} $_dc (turns fan off at ${(ft - 1.5).toStringAsFixed(1)} $_dc).');
        }
        continue;
      }
      if (h(RegExp(r'\bmotion\s+(?:light\s+)?timeout\b'))) {
        final mt = ctx.motionTimeout;
        if (mt == null) {
          rep.add('Motion light timeout is $_uv (not yet received from the board).');
        } else if (ctx.isStateStale) {
          rep.add('Last known motion light timeout was ${formatDuration(mt.round())}, but it is stale (${ctx.staleNote}).');
        } else {
          rep.add('Motion light timeout is ${formatDuration(mt.round())}.');
        }
        continue;
      }

      if (h(RegExp(r'\b(?:mq-?2|mq 2|gas|smoke)\b'))) {
        if (ctx.mq2 == null) {
          rep.add('MQ-2 reading is $_uv (no reading received yet). Note: $_mqNote.');
        } else if (ctx.isStateStale) {
          rep.add('Last known MQ-2 reading was ${ctx.mq2!.toStringAsFixed(2)} volts, but it is stale (${ctx.staleNote}). Note: $_mqNote.');
        } else {
          rep.add('MQ-2 reads ${ctx.mq2!.toStringAsFixed(2)} volts. Note: $_mqNote.');
        }
        continue;
      }
      if (h(RegExp(r'\b(?:temp(?:erature)?|how (?:hot|warm|cold)|degrees)\b'))) {
        rep.add(bmeRead('temperature', ctx.temp, (v) => _pick(mem, 'temp', <String, String>{'v': v.toStringAsFixed(1)})));
        continue;
      }
      if (h(RegExp(r'\bhumid'))) {
        rep.add(bmeRead('humidity', ctx.hum, (v) => 'Humidity is ${v.round()} percent.'));
        continue;
      }
      if (h(RegExp(r'\b(?:pressure|baromet|hpa)'))) {
        rep.add(bmeRead('pressure', ctx.press, (v) => 'Pressure is ${v.round()} hectopascals.'));
        continue;
      }
      if (h(RegExp(r'\b(?:motion|movement|pir|occupancy)\b'))) {
        if (ctx.motion == null) {
          rep.add('Motion status is $_uv (no reading received yet).');
        } else if (ctx.isStateStale) {
          rep.add('Last known motion state was ${ctx.motion! ? 'motion detected' : 'no motion'}, but it is stale (${ctx.staleNote}).');
        } else {
          rep.add(ctx.motion! ? 'Motion detected.' : 'No motion.');
        }
        continue;
      }
      if (h(RegExp(r'\b(?:diag(?:nostic)?s?|hardware|health|bme(?:280)?|mcp(?:23017)?|wi-?fi|signal|rssi|sensors?)\b'))) {
        final b = <String>[];
        final allD = h(RegExp(r'\b(?:diag|hardware|health)'));
        final sen = h(RegExp(r'\bsensors?\b'));
        String cs(bool? v) => v == true ? 'connected' : (v == false ? 'not connected' : 'unknown');
        if (allD || sen || h(RegExp(r'\bbme'))) b.add('BME280 is ${cs(ctx.bmeConnected)}');
        if (allD || sen || h(RegExp(r'\bmcp'))) b.add('MCP23017 is ${cs(ctx.mcpConnected)}');
        if (allD || h(RegExp(r'\b(?:wi-?fi|signal|rssi)'))) {
          final ri = ctx.rssi;
          b.add(ri != null
              ? 'Wi-Fi ${ri >= -60 ? 'strong' : (ri >= -70 ? 'good' : (ri >= -80 ? 'fair' : 'weak'))} at ${ri < 0 ? 'minus ${ri.abs().round()}' : '${ri.round()}'} decibels'
              : 'Wi-Fi $_uv');
        }
        if (sen) {
          if (ctx.bmeConnected == true && ctx.temp != null) b.add('${ctx.temp!.toStringAsFixed(1)} $_dc');
          if (ctx.bmeConnected == true && ctx.hum != null) b.add('${ctx.hum!.round()} percent humidity');
          b.add('${ctx.mq2 != null ? 'MQ-2 ${ctx.mq2!.toStringAsFixed(2)} volts, ' : ''}$_mqNote');
        }
        if (ctx.isStateStale) {
          b.add('Note: readings may be stale (${ctx.staleNote})');
        }
        rep.add('${b.join('. ')}.');
        continue;
      }

      if (h(RegExp(r"^(?:status|room status|summary|report)$|\b(?:what(?:'s|s| is) (?:currently |now |right now )?(?:on|off)|which (?:switches|relays) are (?:currently |now |right now )?(?:on|off)|what (?:switches|relays) are (?:currently |now |right now )?(?:on|off)|anything (?:currently )?on|are any (?:switches|relays) (?:currently )?on|show (?:relay|switch) status)\b"))) {
        final on = <String>[];
        final off = <String>[];
        final unk = <String>[];
        for (var x = 0; x < 8; x++) {
          if (rl[x] == true) {
            on.add(ns[x]);
          } else if (rl[x] == false) {
            off.add(ns[x]);
          } else {
            unk.add(ns[x]);
          }
        }
        final known = on.length + off.length;
        final stalePrefix = ctx.isStateStale
            ? 'Note: ${ctx.staleNote}, showing last known state. '
            : '';
        final unkTail = unk.isNotEmpty && known > 0
            ? ' Unknown: ${_jn(unk)}.'
            : '';
        if (h(RegExp(r'\boff\b'))) {
          rep.add(
            known == 0
                ? '${stalePrefix}Switch states $_uv (not yet received from the board).'
                : (off.isNotEmpty
                      ? '${stalePrefix}Off: ${_jn(off)}.$unkTail'
                      : '${stalePrefix}All known relays are on.$unkTail'),
          );
        } else if (h(RegExp(r'\bon\b'))) {
          rep.add(
            known == 0
                ? '${stalePrefix}Switch states $_uv (not yet received from the board).'
                : (on.isNotEmpty
                      ? '${stalePrefix}On: ${_jn(on)}.$unkTail'
                      : '${stalePrefix}All known switches are off.$unkTail'),
          );
        } else {
          final led = ctx.relayLed;
          final p = <String>[
            known == 0
                ? 'Switch states $_uv'
                : (on.isNotEmpty ? 'On: ${_jn(on)}' : 'All known switches off'),
            if (unk.isNotEmpty && known > 0) 'unknown: ${_jn(unk)}',
            if (ctx.autoMode != null) 'auto mode is ${ctx.autoMode! ? 'on' : 'off'}',
            if (ctx.bmeConnected == false)
              'BME280 is not connected'
            else if (ctx.temp != null)
              '${ctx.temp!.toStringAsFixed(1)} $_dc',
            if (led?.sync != null) 'LED sync is ${led!.sync! ? 'on' : 'off'}',
            if (led?.brightness != null) 'LED brightness ${led!.brightness}%',
            if (tm.isNotEmpty) '${tm.length} timer${tm.length == 1 ? '' : 's'} active',
          ];
          rep.add('$stalePrefix${p.join('. ')}.');
        }
        continue;
      }

      final tgt = _resT(c, ns);
      final isQ =
          h(RegExp(r'^(?:is|are|check(?: the)?)\b')) ||
          (hadQ && !h(RegExp(r"\b(?:turn|switch|put|flip|toggle|kill|shut|power|can|could|would|will|please|let'?s)\b")));
      if (isQ && (tgt.xs.isNotEmpty || tgt.ab != null || tgt.oor)) {
        if (tgt.oor) {
          rep.add(_oor);
        } else if (tgt.ab != null) {
          rep.add(_askA(tgt.ab!));
        } else {
          mem.lastRelays = List<int>.of(tgt.xs);
          mem.lastSubject = 'relay';
          final stalePrefix = ctx.isStateStale
              ? 'Note: ${ctx.staleNote}. Last known: '
              : '';
          rep.add('$stalePrefix${tgt.xs.map((x) => '${ns[x]} is ${rl[x] == true ? 'on' : (rl[x] == false ? 'off' : _uv)}').join(', ')}.');
        }
        continue;
      }
      if (isQ && tgt.pro && mem.lastRelays.isNotEmpty && h(RegExp(r'^what\s+about\b'))) {
        final stalePrefix = ctx.isStateStale
            ? 'Note: ${ctx.staleNote}. Last known: '
            : '';
        mem.lastSubject = 'relay';
        rep.add('$stalePrefix${mem.lastRelays.map((x) => '${ns[x]} is ${rl[x] == true ? 'on' : (rl[x] == false ? 'off' : _uv)}').join(', ')}.');
        continue;
      }
      if (tgt.oor || tgt.ab != null || tgt.bad) {
        rep.add(tgt.oor ? _oor : (tgt.ab != null ? _askA(tgt.ab!) : 'Which switch to exclude?'));
        continue;
      }
      final act = _getAct(c);
      if (act != null) {
        if (tgt.all) {
          if (act == 'turn_on') {
            rep.add(askAll('all_on'));
          } else if (act == 'turn_off') {
            aSw('turn_off');
            sL(_all, 'all_off');
            mem.lastSubject = 'relay';
            pSay('allOff');
          } else {
            rep.add('I can turn all off or ask before all on.');
          }
          continue;
        }
        final own = tgt.xs.isNotEmpty ? tgt.xs : (tgt.pro ? mem.lastRelays : const <int>[]);
        final ef = pend != null && pend.isNotEmpty && sep == 'and'
            ? <int>{...pend, ...own}.toList()
            : List<int>.of(own);
        pend = null;
        if (ef.isEmpty) {
          pSay('which', <String, String>{'v': act.replaceAll('_', ' ')});
          continue;
        }
        for (final x in ef) {
          sw(x, act);
        }
        sL(ef, act);
        mem.lastSubject = 'relay';
        final e = tgt.ex.isNotEmpty ? ' except ${_nof(tgt.ex, ns)}' : '';
        final n = tgt.ex.isNotEmpty && ef.length == 8 - tgt.ex.length ? 'everything' : _nof(ef, ns);
        if (act == 'toggle') {
          if (ef.length == 1 && rl[ef.first] != null) {
            pSay('tog', <String, String>{'n': n, 'w': rl[ef.first]! ? 'off' : 'on'});
          } else {
            rep.add('Toggling $n.');
          }
        } else {
          pSay(act == 'turn_on' ? 'on' : 'off', <String, String>{'n': n, 'e': e});
        }
        continue;
      }
      if (tgt.xs.isNotEmpty) {
        mem.lastRelays = List<int>.of(tgt.xs);
        pend = pend != null ? <int>{...pend, ...tgt.xs}.toList() : List<int>.of(tgt.xs);
        continue;
      }
      pSay('fb');
      fbHit = true;
    }

    if (pend != null && pend.isNotEmpty) {
      mem.lastRelays = List<int>.of(pend);
      rep.add('Turn ${_nof(pend, ns)} on or off?');
    }

    // Apply situational negation suppression.
    if (neg.isNotEmpty && sitU.isNotEmpty) {
      final sup = sitU.where((u) => neg.contains(u.idx)).toList();
      if (sup.isNotEmpty) {
        actions = actions.where((a) {
          if (a.type != 'switch' || !neg.contains(a.idx)) return true;
          return !sup.any((u) => u.idx == a.idx && u.action == a.actionStr);
        }).toList();
        for (final u in sup) {
          rep[u.repIdx] = 'Leaving ${ns[u.idx]} alone.';
        }
        mem.lastRelays = mem.lastRelays.where((x) => !neg.contains(x)).toList();
      }
    }

    // Hard safety gates: never allow 8 switches ON (now or via timers) without confirm.
    final onChannels = <int>{
      for (final a in actions)
        if (a.type == 'switch' &&
            (a.actionStr == 'turn_on' ||
                (a.actionStr == 'toggle' && rl[a.idx!] != true)))
          a.idx!,
    };
    final tmOn = actions.where((a) => a.type == 'timer_set' && a.actInt == 1).toList();
    final tmSet = <int>{
      for (final a in tmOn)
        if (a.target == 9) ..._all else a.target! - 1,
    };

    if (needsConfirmation) {
      actions = <JuneAction>[];
      final p = mem.pendingConfirm;
      rep = <String>[
        p != null && p.type == 'timer_all_on'
            ? 'Confirm all eight on in ${formatDuration(p.seconds)}?'
            : _pick(mem, 'askOn'),
      ];
    } else if (onChannels.length == 8) {
      actions = <JuneAction>[];
      rep = <String>[askAll('all_on')];
    } else if (tmSet.length == 8) {
      actions = <JuneAction>[];
      rep = <String>[askAll('timer_all_on', tmOn.first.seconds ?? 0)];
    }

    final handled = !(fbHit && rep.length == 1 && actions.isEmpty && !needsConfirmation);
    return done(null, handled);
  }
}
