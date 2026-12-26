import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';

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
  });

  final List<String> names;
  final DateTime now;
  final List<String> memories;
  final List<({String name, String time})> routinesSummary;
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
  static const int maxHistory = 6;
  static const int maxHistChars = 360;
  static const int maxToolCalls = 8;
  static const int maxToolRounds = 2;

  static const Set<String> allowedTools = <String>{
    'set_switch',
    'all_off',
    'get_status',
    'set_timer',
    'cancel_timer',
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
              'Read current room switch states, sensor availability, auto mode, and active ESP32 timers.',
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
    final mapping = List<String>.generate(
      ctx.names.length,
      (i) => 'Channel ${i + 1}: ${ctx.names[i]}',
    ).join(', ');
    final memText = ctx.memories.isNotEmpty
        ? 'Things the user asked you to remember: ${ctx.memories.take(8).map((m) => m.length > 120 ? m.substring(0, 120) : m).join(' | ')}.'
        : '';
    final rtText = ctx.routinesSummary.isNotEmpty
        ? 'Routines on the device: ${ctx.routinesSummary.take(6).map((r) => '${r.name}${r.time.isNotEmpty ? ' (runs ${r.time})' : ' (manual)'}').join(', ')}. You cannot change or run routines; only the user can.'
        : '';
    return <String>[
      'You are June, a warm, natural, brief room assistant made by Aritra Saha, who goes by Hrik.',
      'Reply in 1 to 2 warm, natural, short plain sentences. Never use emojis, markdown, asterisks, or bullet lists because your replies are read aloud.',
      'You can chat naturally about anything.',
      'Always reply in the same language the user used. If they wrote Hindi or Bengali in native script, reply in that script. If they wrote Hinglish or Banglish, reply in that language using its native script.',
      'For room control, you only have the declared functions: set_switch (1-8), all_off, get_status, set_timer, cancel_timer.',
      'Never claim to have changed a switch or timer unless a function call returned ok true.',
      'You cannot change app settings, names, voice settings, API keys, auto mode thresholds, Wi-Fi, or OTA.',
      'You cannot save, change, or delete memories or routines.',
      'If the user asks to turn all 8 switches on (now or with a timer), do not try to bypass confirmation by calling set_switch 8 times. Tell them to tap the on-screen confirmation button.',
      'The MQ-2 gas voltage sensor is an uncalibrated indicator only, not a safety alarm, and controls nothing. Missing sensors must be described as not connected.',
      if (mapping.isNotEmpty) 'Current switch labels: $mapping.',
      'Local phone time: ${ctx.now}.',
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
        final data = await _callApi(key, model, contents, systemText);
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
    String systemText,
  ) async {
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
        'tools': <Map<String, dynamic>>[
          <String, dynamic>{'functionDeclarations': toolDeclarations},
        ],
        'generationConfig': <String, dynamic>{
          'temperature': 0.6,
          'maxOutputTokens': 220,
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
