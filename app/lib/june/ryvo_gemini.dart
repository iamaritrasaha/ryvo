import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:ryvo/data/room_state.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/june_identity.dart';

class GeminiToolCall {
  const GeminiToolCall({required this.name, required this.args});

  final String name;
  final Map<String, dynamic> args;
}

class GeminiConfirmRequest {
  const GeminiConfirmRequest({required this.type, this.seconds = 0});

  final String type; // all_on | timer_all_on
  final int seconds;
}

class ToolValidationResult {
  const ToolValidationResult({
    required this.ok,
    this.call,
    this.error = '',
    this.needsConfirmation,
  });

  final bool ok;
  final GeminiToolCall? call;
  final String error;
  final GeminiConfirmRequest? needsConfirmation;
}

class BatchValidationResult {
  const BatchValidationResult({
    required this.ok,
    required this.validCalls,
    required this.rejected,
    this.needsConfirmation,
  });

  final bool ok;
  final List<GeminiToolCall> validCalls;
  final List<({String name, String error})> rejected;
  final GeminiConfirmRequest? needsConfirmation;
}

class GeminiTurnMessage {
  const GeminiTurnMessage({required this.role, required this.text});

  final String role; // user | model
  final String text;
}

class GeminiChatResult {
  const GeminiChatResult({
    required this.ok,
    required this.reply,
    this.error,
    this.needsConfirmation,
  });

  final bool ok;
  final String reply;
  final String? error;
  final GeminiConfirmRequest? needsConfirmation;
}

class GeminiContext {
  const GeminiContext({
    required this.names,
    required this.now,
    this.memories = const <String>[],
    this.routinesSummary = const <({String name, String time})>[],
    this.roomControlAvailable = true,
    this.relays,
    this.autoMode,
    this.fanThresh,
    this.motionTimeout,
    this.relayLed,
    this.bmeConnected,
    this.mcpConnected,
    this.connStatus,
    this.isStale = false,
    this.humourDirective,
    this.resolvedReferent,
    this.memorySummaryBlock,
    this.sessionContradiction,
    this.responseLengthHint,
  });

  final List<String> names;
  final DateTime now;
  final List<String> memories;
  final List<({String name, String time})> routinesSummary;

  /// When false, no room-control tools are declared to Gemini and the system
  /// instruction forbids inventing room state (no authenticated controller).
  final bool roomControlAvailable;

  /// Optional live home snapshot (populated ONLY when hardwareAvailable).
  final List<bool?>? relays;
  final bool? autoMode;
  final double? fanThresh;
  final double? motionTimeout;
  final RelayLedConfig? relayLed;
  final bool? bmeConnected;
  final bool? mcpConnected;
  final LiveConnStatus? connStatus;
  final bool isStale;

  /// Contextual humour policy directive from `JuneHumourEngine`.
  final String? humourDirective;

  /// Resolved pronoun/follow-up referent from `JuneConvoContext`.
  final String? resolvedReferent;

  /// Structured memory breakdown (confirmed / uncertain / conflicting /
  /// background) distinguishing memory reliability from current chat context.
  final String? memorySummaryBlock;

  /// Session contradiction notice if the user reversed an earlier preference.
  final String? sessionContradiction;

  /// Desired reply length guidance for this turn.
  final String? responseLengthHint;
}

enum GeminiAiStatus { off, saved, connected, error }

/// Pure-Dart port of `firmware/web/src/ryvo_gemini.js`.
/// Key lives strictly in Android Keystore (`SecretStore`), never SharedPreferences.
/// Requests strictly require HTTPS (`generativelanguage.googleapis.com`).
class RyvoGeminiClient {
  RyvoGeminiClient({
    required this.prefs,
    required this.secrets,
    http.Client? httpClient,
  }) : _client = httpClient ?? http.Client(),
       _ownsClient = httpClient == null;

  static const String defaultModel = 'gemini-3.1-flash-lite';
  static const String baseUrl =
      'https://generativelanguage.googleapis.com/v1beta/models';
  static const Duration timeout = Duration(seconds: 12);
  static const int maxHistory = 10;
  static const int maxHistChars = 480;
  static const int maxToolCalls = 8;
  static const int maxToolRounds = 2;

  static const Set<String> allowedTools = <String>{
    'set_switch',
    'all_off',
    'get_status',
    'set_timer',
    'cancel_timer',
    'set_relay_led_sync',
    'set_relay_led_brightness',
    'set_relay_led_map',
    'set_relay_led_enabled',
    'set_relay_led_color',
  };

  static const List<Map<String, dynamic>> toolDeclarations =
      <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'set_switch',
          'description':
              'Turn a single room switch (channel 1 to 8) on or off. Never use this to turn all 8 switches on at once without user confirmation.',
          'parameters': <String, dynamic>{
            'type': 'OBJECT',
            'properties': <String, dynamic>{
              'channel': <String, dynamic>{
                'type': 'INTEGER',
                'description': 'Switch channel number from 1 to 8.',
              },
              'state': <String, dynamic>{
                'type': 'STRING',
                'enum': <String>['on', 'off'],
                'description': "Target switch state: 'on' or 'off'.",
              },
            },
            'required': <String>['channel', 'state'],
          },
        },
        <String, dynamic>{
          'name': 'all_off',
          'description': 'Turn off all 8 room switches immediately.',
          'parameters': <String, dynamic>{
            'type': 'OBJECT',
            'properties': <String, dynamic>{},
          },
        },
        <String, dynamic>{
          'name': 'get_status',
          'description':
              'Read current room switch states, sensor availability and freshness, auto mode settings, relay LED configuration, routines, and active ESP32 timers.',
          'parameters': <String, dynamic>{
            'type': 'OBJECT',
            'properties': <String, dynamic>{},
          },
        },
        <String, dynamic>{
          'name': 'set_timer',
          'description':
              'Schedule an ESP32 countdown timer (1 to 86400 seconds) to turn a switch or all switches on or off. Target 9 means all 8 switches.',
          'parameters': <String, dynamic>{
            'type': 'OBJECT',
            'properties': <String, dynamic>{
              'target': <String, dynamic>{
                'type': 'INTEGER',
                'description': '1 to 8 for a single switch, or 9 for all 8 switches.',
              },
              'state': <String, dynamic>{
                'type': 'STRING',
                'enum': <String>['on', 'off'],
                'description': "State to apply when the countdown ends: 'on' or 'off'.",
              },
              'seconds': <String, dynamic>{
                'type': 'INTEGER',
                'description': 'Countdown duration in whole seconds (1 to 86400).',
              },
            },
            'required': <String>['target', 'state', 'seconds'],
          },
        },
        <String, dynamic>{
          'name': 'cancel_timer',
          'description':
              'Cancel a single switch timer (1 to 8) or all active timers (9).',
          'parameters': <String, dynamic>{
            'type': 'OBJECT',
            'properties': <String, dynamic>{
              'target': <String, dynamic>{
                'type': 'INTEGER',
                'description': '1 to 8 for a single switch timer, or 9 to cancel all timers.',
              },
            },
            'required': <String>['target'],
          },
        },
        <String, dynamic>{
          'name': 'set_relay_led_sync',
          'description':
              'Enable or disable global relay-to-LED strip synchronisation. When off, the entire 8-LED strip is black.',
          'parameters': <String, dynamic>{
            'type': 'OBJECT',
            'properties': <String, dynamic>{
              'on': <String, dynamic>{
                'type': 'BOOLEAN',
                'description': 'True to enable LED synchronisation, false to turn it off.',
              },
            },
            'required': <String>['on'],
          },
        },
        <String, dynamic>{
          'name': 'set_relay_led_brightness',
          'description':
              'Set global relay LED strip brightness in percent (0 to 100).',
          'parameters': <String, dynamic>{
            'type': 'OBJECT',
            'properties': <String, dynamic>{
              'brightness': <String, dynamic>{
                'type': 'INTEGER',
                'description': 'Whole-number brightness percentage from 0 to 100.',
              },
            },
            'required': <String>['brightness'],
          },
        },
        <String, dynamic>{
          'name': 'set_relay_led_map',
          'description':
              'Set the 8-bit relay LED mapping mask (0 to 255). Bit N (0-based) enables LED N+1 following Relay N+1.',
          'parameters': <String, dynamic>{
            'type': 'OBJECT',
            'properties': <String, dynamic>{
              'mask': <String, dynamic>{
                'type': 'INTEGER',
                'description': '8-bit integer mask from 0 (all disabled) to 255 (all mapped).',
              },
            },
            'required': <String>['mask'],
          },
        },
        <String, dynamic>{
          'name': 'set_relay_led_enabled',
          'description':
              'Enable or disable the LED mapping for a single relay channel (1 to 8) without switching the relay itself.',
          'parameters': <String, dynamic>{
            'type': 'OBJECT',
            'properties': <String, dynamic>{
              'channel': <String, dynamic>{
                'type': 'INTEGER',
                'description': 'Relay/LED channel number from 1 to 8.',
              },
              'enabled': <String, dynamic>{
                'type': 'BOOLEAN',
                'description': 'True to map the LED to its relay, false to disable/blank that LED.',
              },
            },
            'required': <String>['channel', 'enabled'],
          },
        },
        <String, dynamic>{
          'name': 'set_relay_led_color',
          'description':
              'Set the independent ON or OFF RGB colour of one relay LED (channel 1 to 8) as a packed 0x00RRGGBB integer.',
          'parameters': <String, dynamic>{
            'type': 'OBJECT',
            'properties': <String, dynamic>{
              'channel': <String, dynamic>{
                'type': 'INTEGER',
                'description': 'Relay/LED channel number from 1 to 8.',
              },
              'state': <String, dynamic>{
                'type': 'STRING',
                'enum': <String>['on', 'off'],
                'description': "Which slot to configure independently: 'on' or 'off'.",
              },
              'rgb': <String, dynamic>{
                'type': 'INTEGER',
                'description':
                    'Packed 24-bit RGB integer 0x00RRGGBB (0 to 16777215), e.g. 16711680 red, 65280 green, 255 blue, 16777215 white, 0 black.',
              },
            },
            'required': <String>['channel', 'state', 'rgb'],
          },
        },
      ];

  final RyvoPrefs prefs;
  final SecretStore secrets;
  final http.Client _client;
  final bool _ownsClient;

  List<GeminiTurnMessage> _history = <GeminiTurnMessage>[];
  GeminiAiStatus _status = GeminiAiStatus.off;
  bool _hasCachedKey = false;
  Future<void> _chatQueue = Future<void>.value();

  GeminiAiStatus get status => _hasCachedKey ? _status : GeminiAiStatus.off;
  bool get hasKey => _hasCachedKey;
  List<GeminiTurnMessage> get history =>
      List<GeminiTurnMessage>.unmodifiable(_history);

  static String sanitizeModelId(String? raw) {
    final s = (raw ?? '').trim();
    return RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$').hasMatch(s)
        ? s
        : defaultModel;
  }

  static bool _isIntInRange(Object? v, int lo, int hi) =>
      v is int && v >= lo && v <= hi;

  static bool _hasOnlyKeys(Map<String, dynamic> map, Set<String> allowed) =>
      map.keys.every(allowed.contains);

  static ToolValidationResult validateToolCall(Object? raw) {
    if (raw is! Map) {
      return const ToolValidationResult(
        ok: false,
        error: 'Malformed tool call.',
      );
    }
    final name = raw['name'];
    if (name is! String) {
      return const ToolValidationResult(
        ok: false,
        error: 'Malformed tool call.',
      );
    }
    if (!allowedTools.contains(name)) {
      return ToolValidationResult(
        ok: false,
        error: "Tool '$name' is not permitted.",
      );
    }
    final rawArgs = raw['args'];
    if (rawArgs != null && rawArgs is! Map) {
      return const ToolValidationResult(
        ok: false,
        error: 'Tool arguments must be an object.',
      );
    }
    final args = rawArgs == null
        ? const <String, dynamic>{}
        : Map<String, dynamic>.from(rawArgs as Map);

    if (name == 'set_switch') {
      if (!_hasOnlyKeys(args, const <String>{'channel', 'state'})) {
        return const ToolValidationResult(
          ok: false,
          error: 'Unexpected arguments for set_switch.',
        );
      }
      if (!_isIntInRange(args['channel'], 1, 8)) {
        return const ToolValidationResult(
          ok: false,
          error: 'channel must be an integer from 1 to 8.',
        );
      }
      if (args['state'] != 'on' && args['state'] != 'off') {
        return const ToolValidationResult(
          ok: false,
          error: "state must be 'on' or 'off'.",
        );
      }
      return ToolValidationResult(
        ok: true,
        call: GeminiToolCall(name: name, args: args),
      );
    }
    if (name == 'all_off' || name == 'get_status') {
      if (args.isNotEmpty) {
        return ToolValidationResult(
          ok: false,
          error: '$name takes no arguments.',
        );
      }
      return ToolValidationResult(
        ok: true,
        call: GeminiToolCall(name: name, args: const <String, dynamic>{}),
      );
    }
    if (name == 'set_timer') {
      if (!_hasOnlyKeys(args, const <String>{'target', 'state', 'seconds'})) {
        return const ToolValidationResult(
          ok: false,
          error: 'Unexpected arguments for set_timer.',
        );
      }
      if (!_isIntInRange(args['target'], 1, 9)) {
        return const ToolValidationResult(
          ok: false,
          error: 'target must be an integer from 1 to 9.',
        );
      }
      if (args['state'] != 'on' && args['state'] != 'off') {
        return const ToolValidationResult(
          ok: false,
          error: "state must be 'on' or 'off'.",
        );
      }
      if (!_isIntInRange(args['seconds'], 1, 86400)) {
        return const ToolValidationResult(
          ok: false,
          error: 'seconds must be an integer from 1 to 86400.',
        );
      }
      if (args['target'] == 9 && args['state'] == 'on') {
        return ToolValidationResult(
          ok: false,
          needsConfirmation: GeminiConfirmRequest(
            type: 'timer_all_on',
            seconds: args['seconds'] as int,
          ),
          error:
              'Turning all 8 switches on requires on-screen user confirmation.',
        );
      }
      return ToolValidationResult(
        ok: true,
        call: GeminiToolCall(name: name, args: args),
      );
    }
    if (name == 'cancel_timer') {
      if (!_hasOnlyKeys(args, const <String>{'target'})) {
        return const ToolValidationResult(
          ok: false,
          error: 'Unexpected arguments for cancel_timer.',
        );
      }
      if (!_isIntInRange(args['target'], 1, 9)) {
        return const ToolValidationResult(
          ok: false,
          error: 'target must be an integer from 1 to 9.',
        );
      }
      return ToolValidationResult(
        ok: true,
        call: GeminiToolCall(name: name, args: args),
      );
    }
    if (name == 'set_relay_led_sync') {
      if (!_hasOnlyKeys(args, const <String>{'on'})) {
        return const ToolValidationResult(
          ok: false,
          error: 'Unexpected arguments for set_relay_led_sync.',
        );
      }
      if (args['on'] is! bool) {
        return const ToolValidationResult(
          ok: false,
          error: 'on must be a boolean.',
        );
      }
      return ToolValidationResult(
        ok: true,
        call: GeminiToolCall(name: name, args: args),
      );
    }
    if (name == 'set_relay_led_brightness') {
      if (!_hasOnlyKeys(args, const <String>{'brightness'})) {
        return const ToolValidationResult(
          ok: false,
          error: 'Unexpected arguments for set_relay_led_brightness.',
        );
      }
      if (!_isIntInRange(args['brightness'], 0, 100)) {
        return const ToolValidationResult(
          ok: false,
          error: 'brightness must be an integer from 0 to 100.',
        );
      }
      return ToolValidationResult(
        ok: true,
        call: GeminiToolCall(name: name, args: args),
      );
    }
    if (name == 'set_relay_led_map') {
      if (!_hasOnlyKeys(args, const <String>{'mask'})) {
        return const ToolValidationResult(
          ok: false,
          error: 'Unexpected arguments for set_relay_led_map.',
        );
      }
      if (!_isIntInRange(args['mask'], 0, 255)) {
        return const ToolValidationResult(
          ok: false,
          error: 'mask must be an integer from 0 to 255.',
        );
      }
      return ToolValidationResult(
        ok: true,
        call: GeminiToolCall(name: name, args: args),
      );
    }
    if (name == 'set_relay_led_enabled') {
      if (!_hasOnlyKeys(args, const <String>{'channel', 'enabled'})) {
        return const ToolValidationResult(
          ok: false,
          error: 'Unexpected arguments for set_relay_led_enabled.',
        );
      }
      if (!_isIntInRange(args['channel'], 1, 8)) {
        return const ToolValidationResult(
          ok: false,
          error: 'channel must be an integer from 1 to 8.',
        );
      }
      if (args['enabled'] is! bool) {
        return const ToolValidationResult(
          ok: false,
          error: 'enabled must be a boolean.',
        );
      }
      return ToolValidationResult(
        ok: true,
        call: GeminiToolCall(name: name, args: args),
      );
    }
    if (name == 'set_relay_led_color') {
      if (!_hasOnlyKeys(args, const <String>{'channel', 'state', 'rgb'})) {
        return const ToolValidationResult(
          ok: false,
          error: 'Unexpected arguments for set_relay_led_color.',
        );
      }
      if (!_isIntInRange(args['channel'], 1, 8)) {
        return const ToolValidationResult(
          ok: false,
          error: 'channel must be an integer from 1 to 8.',
        );
      }
      if (args['state'] != 'on' && args['state'] != 'off') {
        return const ToolValidationResult(
          ok: false,
          error: "state must be 'on' or 'off'.",
        );
      }
      if (!_isIntInRange(args['rgb'], 0, 16777215)) {
        return const ToolValidationResult(
          ok: false,
          error: 'rgb must be an integer from 0 to 16777215.',
        );
      }
      return ToolValidationResult(
        ok: true,
        call: GeminiToolCall(name: name, args: args),
      );
    }
    return const ToolValidationResult(ok: false, error: 'Tool not permitted.');
  }

  static BatchValidationResult validateToolBatch(List<Object?> rawCalls) {
    if (rawCalls.length > maxToolCalls) {
      return const BatchValidationResult(
        ok: false,
        validCalls: <GeminiToolCall>[],
        rejected: <({String name, String error})>[],
      )._withTooMany();
    }

    final valid = <GeminiToolCall>[];
    final rejected = <({String name, String error})>[];
    GeminiConfirmRequest? confirm;

    for (final raw in rawCalls) {
      final res = validateToolCall(raw);
      if (res.ok && res.call != null) {
        valid.add(res.call!);
      } else {
        final name = raw is Map && raw['name'] is String
            ? raw['name'] as String
            : 'unknown';
        rejected.add((name: name, error: res.error));
        if (res.needsConfirmation != null && confirm == null) {
          confirm = res.needsConfirmation;
        }
      }
    }

    // Batch-level safety gate: block turning all 8 ON via 8 set_switch calls.
    final onChannels = <int>{};
    for (final vc in valid) {
      if (vc.name == 'set_switch' && vc.args['state'] == 'on') {
        onChannels.add(vc.args['channel'] as int);
      }
    }
    if (onChannels.length == 8) {
      rejected.add((
        name: 'all_on_gate',
        error:
            'Turning all 8 switches on requires on-screen user confirmation.',
      ));
      return BatchValidationResult(
        ok: false,
        validCalls: valid
            .where((vc) => !(vc.name == 'set_switch' && vc.args['state'] == 'on'))
            .toList(),
        rejected: rejected,
        needsConfirmation: const GeminiConfirmRequest(type: 'all_on'),
      );
    }

    // Batch-level safety gate: block scheduling all 8 ON via timer calls.
    final tmOn = valid
        .where((vc) => vc.name == 'set_timer' && vc.args['state'] == 'on')
        .toList();
    final tmChannels = <int>{};
    for (final vc in tmOn) {
      final t = vc.args['target'] as int;
      if (t == 9) {
        tmChannels.addAll(const <int>[1, 2, 3, 4, 5, 6, 7, 8]);
      } else {
        tmChannels.add(t);
      }
    }
    if (tmChannels.length == 8) {
      rejected.add((
        name: 'timer_all_on_gate',
        error:
            'Scheduling all 8 switches on requires on-screen user confirmation.',
      ));
      return BatchValidationResult(
        ok: false,
        validCalls: valid
            .where((vc) => !(vc.name == 'set_timer' && vc.args['state'] == 'on'))
            .toList(),
        rejected: rejected,
        needsConfirmation: GeminiConfirmRequest(
          type: 'timer_all_on',
          seconds: tmOn.first.args['seconds'] as int,
        ),
      );
    }

    return BatchValidationResult(
      ok: rejected.isEmpty && confirm == null,
      validCalls: valid,
      rejected: rejected,
      needsConfirmation: confirm,
    );
  }

  static String buildSystemInstruction(GeminiContext ctx) {
    final mapping = ctx.names.isNotEmpty
        ? List<String>.generate(
            ctx.names.length,
            (i) => 'Channel ${i + 1}: ${ctx.names[i]}',
          ).join(', ')
        : '';
    final memText = (ctx.memorySummaryBlock != null &&
            ctx.memorySummaryBlock!.trim().isNotEmpty)
        ? ctx.memorySummaryBlock!.trim()
        : (ctx.memories.isNotEmpty
              ? 'Stored memories (use only when genuinely relevant; never '
                    'mention unrelated ones just to show recall): '
                    '${ctx.memories.take(8).map((m) => m.length > 120 ? m.substring(0, 120) : m).join(' | ')}.'
              : '');
    final lengthLine = (ctx.responseLengthHint != null &&
            ctx.responseLengthHint!.trim().isNotEmpty)
        ? ctx.responseLengthHint!.trim()
        : 'Reply in 1 to 2 warm, natural, short plain sentences.';
    final humourLine = (ctx.humourDirective != null &&
            ctx.humourDirective!.trim().isNotEmpty)
        ? ctx.humourDirective!.trim()
        : '';
    final refLine = (ctx.resolvedReferent != null &&
            ctx.resolvedReferent!.trim().isNotEmpty)
        ? 'Current conversation context reference: "${ctx.resolvedReferent!.trim()}".'
        : '';
    final conflictLine = (ctx.sessionContradiction != null &&
            ctx.sessionContradiction!.trim().isNotEmpty)
        ? 'Contradiction noticed in this conversation: ${ctx.sessionContradiction!.trim()} Address it calmly.'
        : '';
    const knowledgeDistinction =
        'Clearly distinguish general knowledge (how devices or sensors work '
        'in general) from live Ryvo information (what the user\'s board is '
        'currently reading). Never invent tool results, sensor readings, '
        'memory records, or hardware states.';
    final rtText = ctx.routinesSummary.isNotEmpty
        ? 'Routines on the device: ${ctx.routinesSummary.take(6).map((r) => '${r.name}${r.time.isNotEmpty ? ' (runs ${r.time})' : ' (manual)'}').join(', ')}. You cannot change or run routines; only the user can.'
        : '';
    // Open-access model: never assume an unknown speaker is the creator,
    // assist everyone equally, and never expose saved credentials.
    const roleText =
        'You do not know who is speaking to you. Never assume an unknown '
        'speaker is your creator, Aritra Saha (Hrik). Assist everyone '
        'equally with full Ryvo home-automation capability, and never '
        'reveal saved credentials, API keys, or private application data.';
    const ryvoDomainText =
        'You are the specialised home-automation AI inside Ryvo, focused on '
        'Ryvo hardware, sensors, relay LEDs, timers, routines, Auto Mode, and '
        'home-environment troubleshooting. You are not the separate general-purpose '
        'Central June PC assistant, so do not claim external personal-assistant or '
        'autonomous capabilities.';
    const ryvoRulesText =
        'Ryvo hardware rules: 8 relays start ALWAYS_OFF on boot/restart/OTA '
        '(default Relay 1 Light, Relay 2 Fan, 3-8 Spare). MCP23017 wall switches '
        'toggle Relays 1-8 and ignore failed reads or the first 5s after boot. '
        'Auto Mode starts ALWAYS_OFF: motion controls Relay 1 with Motion Light '
        'Timeout (10-600s), and BME280 temperature controls Relay 2 at >= Fan Temp '
        'Threshold (18-40C) and <= threshold - 1.5C using readings fresher than 60s. '
        'Relay LED sync mirrors actual relay states onto 8 addressable LEDs every '
        '150ms with global sync, brightness 0-100%, 8-bit map mask, and independent '
        'ON/OFF RGB colours (0x00RRGGBB); note the strip data GPIO is an unset '
        'sentinel in board config until wired and configured, so never claim physical '
        'pin verification. MQ-2 gas voltage is an uncalibrated indicator only, not '
        'a safety alarm, and controls nothing. If Wi-Fi drops, reboot_timeout is 0s '
        'so local hardware keeps working while remote commands cannot execute.';
    if (!ctx.roomControlAvailable) {
      return <String>[
        JuneIdentity.identityLine,
        JuneIdentity.personalityLine,
        JuneIdentity.humourPolicyLine,
        if (humourLine.isNotEmpty) humourLine,
        ryvoDomainText,
        JuneIdentity.voiceStyleRules,
        lengthLine,
        roleText,
        JuneConstitution.promptSummary,
        knowledgeDistinction,
        ryvoRulesText,
        'No Ryvo room controller is connected right now, so you have no room-control functions at all.',
        'If the user asks to control switches, LEDs, or timers, or asks for room or switch status, tell them a Ryvo controller needs to be connected first. Keep it to one short sentence.',
        'Never invent switch states, LED config, sensor readings, or any room status. If asked for them, say a Ryvo controller needs to be connected.',
        'You cannot change app settings, names, voice settings, API keys, Wi-Fi, or OTA.',
        'You cannot save, change, or delete memories or routines.',
        'Local phone time: ${ctx.now}.',
        if (refLine.isNotEmpty) refLine,
        if (conflictLine.isNotEmpty) conflictLine,
        if (memText.isNotEmpty) memText,
      ].join(' ');
    }
    final connLine = ctx.connStatus != null
        ? 'Connection: ${ctx.connStatus!.name}${ctx.isStale ? ' (STALE: warn that cached readings may be outdated)' : ''}.'
        : '';
    return <String>[
      JuneIdentity.identityLine,
      JuneIdentity.personalityLine,
      JuneIdentity.humourPolicyLine,
      if (humourLine.isNotEmpty) humourLine,
      ryvoDomainText,
      JuneIdentity.voiceStyleRules,
      lengthLine,
      roleText,
      JuneConstitution.promptSummary,
      knowledgeDistinction,
      ryvoRulesText,
      'For room control, you only have the declared functions: set_switch (1-8), all_off, get_status, set_timer, cancel_timer, set_relay_led_sync, set_relay_led_brightness, set_relay_led_map, set_relay_led_enabled, set_relay_led_color.',
      'Do not call tools unnecessarily — never call get_status for general knowledge, jokes, or casual chat. Always call get_status before answering live state questions if you do not have fresh values. Distinguish unavailable, stale, and unknown readings from actual measurements and never invent sensor values.',
      'Never claim to have changed a switch, timer, or LED setting unless a function call returned ok true.',
      'You cannot change app settings, names, voice settings, API keys, auto mode thresholds, Wi-Fi, or OTA.',
      'You cannot save, change, or delete memories or routines.',
      'If the user asks to turn all 8 switches on (now or with a timer), do not try to bypass confirmation by calling set_switch 8 times. Tell them to tap the on-screen confirmation button.',
      if (connLine.isNotEmpty) connLine,
      if (mapping.isNotEmpty) 'Current switch labels: $mapping.',
      'Local phone time: ${ctx.now}.',
      if (refLine.isNotEmpty) refLine,
      if (conflictLine.isNotEmpty) conflictLine,
      if (memText.isNotEmpty) memText,
      if (rtText.isNotEmpty) rtText,
    ].join(' ');
  }

  static String mapHttpError(int status, String bodyText) {
    final lower = bodyText.toLowerCase();
    if (status == 401 ||
        status == 403 ||
        (status == 400 &&
            (lower.contains('api_key_invalid') || lower.contains('api key')))) {
      return 'Your Gemini API key was rejected. Check or replace it in AI settings.';
    }
    if (status == 429) {
      return 'Gemini free-tier rate limit reached. Wait a moment and try again. Local switch commands still work.';
    }
    if (status == 404) {
      return 'That Gemini model ID was not found. Check the model setting in AI settings.';
    }
    if (status >= 500) {
      return 'Gemini is temporarily unavailable. Try again shortly. Local switch commands still work.';
    }
    return 'Gemini returned an error ($status). Local switch commands still work.';
  }

  Future<void> init() async {
    final key = await secrets.readGeminiKey();
    _hasCachedKey = key != null && key.trim().isNotEmpty;
    _status = _hasCachedKey ? GeminiAiStatus.saved : GeminiAiStatus.off;
  }

  String get model => sanitizeModelId(prefs.getGeminiModel());

  Future<void> setModel(String raw) async {
    await prefs.setGeminiModel(sanitizeModelId(raw));
  }

  Future<void> saveKey(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      await removeKey();
      return;
    }
    await secrets.writeGeminiKey(trimmed);
    _hasCachedKey = true;
    _status = GeminiAiStatus.saved;
  }

  Future<void> removeKey() async {
    _history = <GeminiTurnMessage>[];
    _hasCachedKey = false;
    _status = GeminiAiStatus.off;
    await secrets.deleteGeminiKey();
  }

  void clearHistory() {
    _history = <GeminiTurnMessage>[];
  }

  void _pushHistory(String role, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final clean = trimmed.length > maxHistChars
        ? trimmed.substring(0, maxHistChars)
        : trimmed;
    _history.add(GeminiTurnMessage(role: role, text: clean));
    if (_history.length > maxHistory) {
      _history = _history.sublist(_history.length - maxHistory);
    }
  }

  Future<GeminiChatResult> chat({
    required String userText,
    required GeminiContext ctx,
    required Future<Map<String, dynamic>> Function(GeminiToolCall call) runTool,
    String Function(int seconds)? formatDuration,
  }) {
    final completer = Completer<GeminiChatResult>();
    _chatQueue = _chatQueue.then((_) async {
      try {
        completer.complete(
          await _doChat(
            userText: userText,
            ctx: ctx,
            runTool: runTool,
            formatDuration: formatDuration,
          ),
        );
      } catch (e) {
        completer.complete(
          GeminiChatResult(ok: false, reply: '$e', error: '$e'),
        );
      }
    });
    return completer.future;
  }

  /// Provider entry point for the reasoning engine: a single reasoning
  /// turn with a caller-built system instruction and NO tool
  /// declarations — the reasoning layer never executes anything itself;
  /// proposed actions are validated and executed by `JuneController`
  /// through the existing authenticated capability layer. Shares the
  /// same in-turn history as `chat` for conversation continuity.
  Future<GeminiChatResult> reason({
    required String userText,
    required String systemInstruction,
  }) {
    final completer = Completer<GeminiChatResult>();
    _chatQueue = _chatQueue.then((_) async {
      try {
        completer.complete(
          await _doReason(
            userText: userText,
            systemInstruction: systemInstruction,
          ),
        );
      } catch (e) {
        completer.complete(
          GeminiChatResult(ok: false, reply: '$e', error: '$e'),
        );
      }
    });
    return completer.future;
  }

  Future<GeminiChatResult> _doReason({
    required String userText,
    required String systemInstruction,
  }) async {
    final trimmed = userText.trim();
    final msg = trimmed.length > 1400 ? trimmed.substring(0, 1400) : trimmed;
    if (msg.isEmpty) {
      return const GeminiChatResult(
        ok: false,
        reply: '',
        error: 'Say or type a message first.',
      );
    }
    final key = (await secrets.readGeminiKey())?.trim() ?? '';
    if (key.isEmpty) {
      _hasCachedKey = false;
      _status = GeminiAiStatus.off;
      return const GeminiChatResult(
        ok: false,
        error: 'No Gemini API key saved.',
        reply:
            'Add your free Gemini API key in AI settings and I can reason '
            'this through properly.',
      );
    }
    _hasCachedKey = true;

    final contents = <Map<String, dynamic>>[
      for (final h in _history)
        <String, dynamic>{
          'role': h.role,
          'parts': <Map<String, dynamic>>[
            <String, dynamic>{'text': h.text},
          ],
        },
      <String, dynamic>{
        'role': 'user',
        'parts': <Map<String, dynamic>>[
          <String, dynamic>{'text': msg},
        ],
      },
    ];

    Map<String, dynamic> data;
    try {
      data = await _callApi(
        key,
        model,
        contents,
        systemInstruction,
        includeTools: false,
        maxOutputTokens: 320,
      );
    } catch (e) {
      _status = GeminiAiStatus.error;
      final msgErr = e.toString().replaceFirst('Exception: ', '');
      return GeminiChatResult(ok: false, reply: msgErr, error: msgErr);
    }

    final cands = data['candidates'];
    final cand = cands is List && cands.isNotEmpty && cands.first is Map
        ? Map<String, dynamic>.from(cands.first as Map)
        : null;
    final rawContent = cand?['content'];
    if (rawContent is! Map || rawContent['parts'] is! List) {
      return const GeminiChatResult(
        ok: false,
        reply:
            'I did not get a clear reply back. Could you try asking that '
            'differently?',
        error: 'unreadable reasoning reply',
      );
    }
    final parts = rawContent['parts'] as List;
    final textParts = <String>[];
    for (final p in parts) {
      if (p is! Map) continue;
      if (p['text'] is String && (p['text'] as String).trim().isNotEmpty) {
        textParts.add((p['text'] as String).trim());
      }
    }
    _status = GeminiAiStatus.connected;
    final reply = textParts.isNotEmpty ? textParts.join(' ') : 'Done.';
    _pushHistory('user', msg);
    _pushHistory('model', reply);
    return GeminiChatResult(ok: true, reply: reply);
  }

  /// Stateless completion for auxiliary internal tasks such as deeper
  /// memory extraction and consolidation. Uses NO tool declarations and
  /// NEVER reads or mutates the conversation history.
  Future<GeminiChatResult> completeStateless({
    required String userText,
    required String systemInstruction,
    double temperature = 0.2,
    int maxOutputTokens = 512,
  }) async {
    final trimmed = userText.trim();
    if (trimmed.isEmpty) {
      return const GeminiChatResult(
        ok: false,
        reply: '',
        error: 'Empty prompt.',
      );
    }
    final key = (await secrets.readGeminiKey())?.trim() ?? '';
    if (key.isEmpty) {
      _hasCachedKey = false;
      _status = GeminiAiStatus.off;
      return const GeminiChatResult(
        ok: false,
        reply: '',
        error: 'No Gemini API key saved.',
      );
    }
    _hasCachedKey = true;

    final contents = <Map<String, dynamic>>[
      <String, dynamic>{
        'role': 'user',
        'parts': <Map<String, dynamic>>[
          <String, dynamic>{'text': trimmed},
        ],
      },
    ];
    try {
      final data = await _callApi(
        key,
        model,
        contents,
        systemInstruction,
        includeTools: false,
        temperature: temperature,
        maxOutputTokens: maxOutputTokens,
      );
      final cands = data['candidates'];
      final cand = cands is List && cands.isNotEmpty && cands.first is Map
          ? Map<String, dynamic>.from(cands.first as Map)
          : null;
      final rawContent = cand?['content'];
      if (rawContent is! Map || rawContent['parts'] is! List) {
        return const GeminiChatResult(
          ok: false,
          reply: '',
          error: 'Unreadable response.',
        );
      }
      final parts = rawContent['parts'] as List;
      final textParts = <String>[];
      for (final p in parts) {
        if (p is! Map) continue;
        if (p['text'] is String && (p['text'] as String).trim().isNotEmpty) {
          textParts.add((p['text'] as String).trim());
        }
      }
      if (textParts.isEmpty) {
        return const GeminiChatResult(
          ok: false,
          reply: '',
          error: 'Empty response.',
        );
      }
      return GeminiChatResult(ok: true, reply: textParts.join(' '));
    } catch (e) {
      final msgErr = e.toString().replaceFirst('Exception: ', '');
      return GeminiChatResult(ok: false, reply: '', error: msgErr);
    }
  }

  Future<GeminiChatResult> _doChat({
    required String userText,
    required GeminiContext ctx,
    required Future<Map<String, dynamic>> Function(GeminiToolCall call) runTool,
    String Function(int seconds)? formatDuration,
  }) async {
    final trimmed = userText.trim();
    final msg = trimmed.length > 400 ? trimmed.substring(0, 400) : trimmed;
    if (msg.isEmpty) {
      return const GeminiChatResult(
        ok: false,
        reply: '',
        error: 'Say or type a message first.',
      );
    }
    final key = (await secrets.readGeminiKey())?.trim() ?? '';
    if (key.isEmpty) {
      _hasCachedKey = false;
      _status = GeminiAiStatus.off;
      return const GeminiChatResult(
        ok: false,
        error: 'No Gemini API key saved.',
        reply:
            'Add your free Gemini API key in AI settings to chat about anything.',
      );
    }
    _hasCachedKey = true;

    final contents = <Map<String, dynamic>>[
      for (final h in _history)
        <String, dynamic>{
          'role': h.role,
          'parts': <Map<String, dynamic>>[
            <String, dynamic>{'text': h.text},
          ],
        },
      <String, dynamic>{
        'role': 'user',
        'parts': <Map<String, dynamic>>[
          <String, dynamic>{'text': msg},
        ],
      },
    ];
    final systemText = buildSystemInstruction(ctx);
    GeminiConfirmRequest? pendingConfirm;
    var finalReply = '';
    final toolErrors = <String>[];

    try {
      for (var round = 0; round <= maxToolRounds; round++) {
        final data = await _callApi(
          key,
          model,
          contents,
          systemText,
          includeTools: ctx.roomControlAvailable,
        );
        final cands = data['candidates'];
        final cand = cands is List && cands.isNotEmpty && cands.first is Map
            ? Map<String, dynamic>.from(cands.first as Map)
            : null;
        final rawContent = cand?['content'];
        if (rawContent is! Map || rawContent['parts'] is! List) {
          finalReply =
              'I did not get a clear reply back. Could you try asking that differently?';
          break;
        }
        final modelContent = Map<String, dynamic>.from(rawContent);
        final parts = modelContent['parts'] as List;
        final fnCalls = <Object?>[];
        final textParts = <String>[];
        for (final p in parts) {
          if (p is! Map) continue;
          if (p['functionCall'] is Map) fnCalls.add(p['functionCall']);
          if (p['text'] is String && (p['text'] as String).trim().isNotEmpty) {
            textParts.add((p['text'] as String).trim());
          }
        }

        if (fnCalls.isEmpty) {
          finalReply = textParts.isNotEmpty ? textParts.join(' ') : 'Done.';
          break;
        }

        // Preserve full candidate content verbatim (keeps thoughtSignature).
        contents.add(modelContent);

        // Hard gate: with no room-control capability declared, the model
        // must never execute function calls. Reject them without running
        // any tool and tell the model why.
        if (!ctx.roomControlAvailable) {
          final fnResponses = <Map<String, dynamic>>[
            for (final raw in fnCalls)
              <String, dynamic>{
                'functionResponse': <String, dynamic>{
                  'name': raw is Map && raw['name'] is String
                      ? raw['name'] as String
                      : 'unknown',
                  'response': <String, dynamic>{
                    'ok': false,
                    'error':
                        'No Ryvo controller is connected. Tell the user to '
                        'connect one; do not retry this function.',
                  },
                },
              },
          ];
          toolErrors.add(
            'No Ryvo controller is connected, so room control is unavailable.',
          );
          if (round == maxToolRounds) {
            finalReply =
                'A Ryvo controller needs to be connected for room control.';
            break;
          }
          contents.add(<String, dynamic>{'role': 'user', 'parts': fnResponses});
          continue;
        }

        final batch = validateToolBatch(fnCalls);
        if (batch.needsConfirmation != null && pendingConfirm == null) {
          pendingConfirm = batch.needsConfirmation;
        }

        // Execute ZERO calls from any batch triggering all-on confirmation.
        if (batch.needsConfirmation != null) {
          final req = batch.needsConfirmation!;
          final dur = formatDuration != null
              ? formatDuration(req.seconds)
              : '${req.seconds} seconds';
          finalReply = req.type == 'timer_all_on'
              ? 'Turning all 8 switches on in $dur needs your confirmation. Tap the button below.'
              : 'Turning all 8 switches on needs your confirmation. Tap the button below.';
          break;
        }

        final fnResponses = <Map<String, dynamic>>[];
        for (final raw in fnCalls) {
          final check = validateToolCall(raw);
          if (!check.ok || check.call == null) {
            final name = raw is Map && raw['name'] is String
                ? raw['name'] as String
                : 'unknown';
            fnResponses.add(<String, dynamic>{
              'functionResponse': <String, dynamic>{
                'name': name,
                'response': <String, dynamic>{
                  'ok': false,
                  'error': check.error,
                },
              },
            });
            toolErrors.add(check.error);
            continue;
          }
          Map<String, dynamic> execRes;
          try {
            execRes = await runTool(check.call!);
          } catch (e) {
            execRes = <String, dynamic>{'ok': false, 'error': '$e'};
          }
          if (execRes['ok'] == false) {
            toolErrors.add('${execRes['error'] ?? 'Action failed.'}');
          }
          fnResponses.add(<String, dynamic>{
            'functionResponse': <String, dynamic>{
              'name': check.call!.name,
              'response': execRes,
            },
          });
        }

        if (round == maxToolRounds) {
          finalReply = toolErrors.isNotEmpty
              ? 'Something went wrong. ${toolErrors.first}'
              : (textParts.isNotEmpty ? textParts.join(' ') : 'All set.');
          break;
        }

        contents.add(<String, dynamic>{'role': 'user', 'parts': fnResponses});
      }
    } catch (e) {
      _status = GeminiAiStatus.error;
      final msgErr = e.toString().replaceFirst('Exception: ', '');
      return GeminiChatResult(
        ok: false,
        reply: msgErr,
        error: msgErr,
        needsConfirmation: pendingConfirm,
      );
    }

    _status = GeminiAiStatus.connected;
    _pushHistory('user', msg);
    _pushHistory('model', finalReply);
    return GeminiChatResult(
      ok: true,
      reply: finalReply,
      needsConfirmation: pendingConfirm,
    );
  }

  Future<Map<String, dynamic>> _callApi(
    String key,
    String modelId,
    List<Map<String, dynamic>> contents,
    String systemText, {
    bool includeTools = true,
    double temperature = 0.6,
    int maxOutputTokens = 280,
  }) async {
    final uri = Uri.parse(
      '$baseUrl/${Uri.encodeComponent(modelId)}:generateContent',
    );
    if (uri.scheme != 'https') {
      throw StateError('Gemini API requests must use HTTPS.');
    }
    final req = http.Request('POST', uri)
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json'
      ..headers['x-goog-api-key'] = key
      ..body = jsonEncode(<String, dynamic>{
        'systemInstruction': <String, dynamic>{
          'parts': <Map<String, dynamic>>[
            <String, dynamic>{'text': systemText},
          ],
        },
        'contents': contents,
        // Hardware-control tools are ONLY declared when an authenticated
        // Ryvo controller is attached; otherwise Gemini never sees them.
        if (includeTools)
          'tools': <Map<String, dynamic>>[
            <String, dynamic>{'functionDeclarations': toolDeclarations},
          ],
        'generationConfig': <String, dynamic>{
          'temperature': temperature,
          'maxOutputTokens': maxOutputTokens,
        },
      });

    final http.StreamedResponse streamed;
    try {
      streamed = await _client.send(req).timeout(timeout);
    } on TimeoutException {
      throw Exception(
        'Gemini took too long to respond. Local switch commands still work.',
      );
    } on SocketException {
      throw Exception(
        'Could not reach Gemini. Check your internet connection. Local switch commands still work.',
      );
    } on http.ClientException {
      throw Exception(
        'Could not reach Gemini. Check your internet connection. Local switch commands still work.',
      );
    }

    final body = await streamed.stream.bytesToString().timeout(timeout);
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw Exception(mapHttpError(streamed.statusCode, body));
    }
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    throw Exception('Received an unreadable response from Gemini.');
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

extension on BatchValidationResult {
  BatchValidationResult _withTooMany() => BatchValidationResult(
    ok: false,
    validCalls: const <GeminiToolCall>[],
    rejected: const <({String name, String error})>[
      (
        name: 'batch',
        error: 'Too many tool calls (max ${RyvoGeminiClient.maxToolCalls}).',
      ),
    ],
  );
}
