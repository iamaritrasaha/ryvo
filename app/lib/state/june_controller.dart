import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/routine_codec.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/june/june_lang.dart';
import 'package:ryvo/june/june_nlu.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_gemini_tts.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';

class JuneChatMessage {
  const JuneChatMessage({
    required this.fromUser,
    required this.text,
    required this.atMs,
    this.confirmLabel = '',
    this.cancelLabel = '',
    this.confirmType = '',
    this.confirmSeconds = 0,
    this.confirmExpiresAtMs = 0,
    this.sourceTag = '',
  });

  final bool fromUser;
  final String text;
  final int atMs;
  final String confirmLabel;
  final String cancelLabel;
  final String confirmType; // all_on | timer_all_on
  final int confirmSeconds;
  final int confirmExpiresAtMs;
  final String sourceTag; // '' | 'local' | 'ai'

  bool get hasPendingConfirm => confirmType.isNotEmpty;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'u': fromUser,
    't': text,
    'at': atMs,
    if (sourceTag.isNotEmpty) 's': sourceTag,
  };

  static JuneChatMessage? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final t = raw['t'];
    if (t is! String || t.trim().isEmpty) return null;
    return JuneChatMessage(
      fromUser: raw['u'] == true,
      text: t,
      atMs: raw['at'] is num ? (raw['at'] as num).round() : 0,
      sourceTag: raw['s'] is String ? raw['s'] as String : '',
    );
  }
}

/// Orchestrates June: local EN/HI/BN NLU -> native Android TTS/STT -> optional Gemini.
/// All device commands flow strictly through `RyvoRoomController` confirmation gates.
class JuneController extends ChangeNotifier {
  JuneController({
    required this.prefs,
    required this.room,
    required this.memoryStore,
    required this.voice,
    required this.gemini,
    this.geminiTts,
    this.stt,
    DateTime Function()? nowFn,
  }) : _nowFn = nowFn ?? DateTime.now {
    _loadHistory();
    _memories = memoryStore.load();
    _loadGeminiTtsPrefs();
  }

  static const int maxMessages = 50;

  final RyvoPrefs prefs;
  final RyvoRoomController room;
  final JuneMemoryStore memoryStore;
  final RyvoVoice voice;
  final RyvoGeminiClient gemini;
  final RyvoGeminiTtsClient? geminiTts;
  final RyvoSttBackend? stt;
  final DateTime Function() _nowFn;

  GeminiTtsPrefs _geminiTtsPrefs = const GeminiTtsPrefs();
  String _ttsStatusNote = 'Phone voice (offline)';
  bool _previewingVoice = false;

  GeminiTtsPrefs get geminiTtsPrefs => _geminiTtsPrefs;
  String get ttsStatusNote => _ttsStatusNote;
  bool get previewingVoice => _previewingVoice;

  List<JuneChatMessage> _messages = <JuneChatMessage>[];
  List<JuneMemoryEntry> _memories = <JuneMemoryEntry>[];
  JuneConvMemory _convMem = JuneConvMemory();
  bool _busy = false;
  bool _listening = false;
  bool _disposed = false;
  DateTime? _lastRoutineStateSeen;
  bool _sttAvailable = false;

  List<JuneChatMessage> get messages => List<JuneChatMessage>.unmodifiable(_messages);
  List<JuneMemoryEntry> get memories => List<JuneMemoryEntry>.unmodifiable(_memories);
  bool get busy => _busy;
  bool get listening => _listening;
  bool get sttAvailable => _sttAvailable;
  bool get hasPendingConfirm => _convMem.pendingConfirm != null;

  Future<void> init() async {
    await gemini.init();
    await voice.refreshVoices();
    if (stt != null) {
      _sttAvailable = await stt!.isAvailable();
    }
    if (!_disposed) notifyListeners();
  }

  void _loadHistory() {
    final raw = prefs.getJuneHistoryJson();
    if (raw == null || raw.isEmpty) {
      _messages = <JuneChatMessage>[
        JuneChatMessage(
          fromUser: false,
          text:
              "Hi, I'm June. Ask me to switch things, set a timer, manage a "
              'routine, or chat in English, Hindi, or Bengali.',
          atMs: _nowFn().millisecondsSinceEpoch,
        ),
      ];
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final out = <JuneChatMessage>[];
      for (final item in decoded) {
        final m = JuneChatMessage.fromJson(item);
        if (m != null) out.add(m);
      }
      _messages = out.length > maxMessages
          ? out.sublist(out.length - maxMessages)
          : out;
    } catch (_) {}
  }

  Future<void> _saveHistory() async {
    final trimmed = _messages.length > maxMessages
        ? _messages.sublist(_messages.length - maxMessages)
        : _messages;
    await prefs.setJuneHistoryJson(
      jsonEncode(trimmed.map((m) => m.toJson()).toList()),
    );
  }

  Future<void> clearHistory() async {
    _messages = <JuneChatMessage>[];
    gemini.clearHistory();
    _convMem = JuneConvMemory();
    await prefs.setJuneHistoryJson(null);
    if (!_disposed) notifyListeners();
  }

  JuneNluContext _buildCtx() {
    final rs = room.state;
    final now = _nowFn();
    DateTime effectiveNow = now;
    if (rs.routineStatus?.synced == true && rs.routineStatus!.clock.isNotEmpty) {
      final seen = rs.lastSeen ?? _lastRoutineStateSeen;
      if (seen == null || now.difference(seen).inSeconds < 120) {
        effectiveNow = JuneNlu.applyNodeClock(now, rs.routineStatus!.clock);
      }
    }
    _lastRoutineStateSeen = rs.lastSeen;
    final run = rs.routineStatus;
    return JuneNluContext(
      names: rs.names,
      relays: rs.relays,
      timers: rs.currentTimers(now),
      now: effectiveNow,
      memory: _convMem,
      autoMode: rs.autoMode,
      bmeConnected: rs.bmeConnected,
      mcpConnected: rs.mcpConnected,
      temp: rs.temp,
      hum: rs.hum,
      press: rs.press,
      mq2: rs.mq2,
      motion: rs.motion,
      rssi: rs.rssi,
      memories: _memories.map((m) => m.text).toList(),
      routines: rs.routines,
      runningRoutine: run != null && run.runningSlot != null
          ? (slot: run.runningSlot!, name: run.runningName)
          : null,
    );
  }

  Future<void> _appendMessage(JuneChatMessage msg) async {
    _messages = <JuneChatMessage>[..._messages, msg];
    if (_messages.length > maxMessages) {
      _messages = _messages.sublist(_messages.length - maxMessages);
    }
    await _saveHistory();
    if (!_disposed) notifyListeners();
  }

  void _clearConfirmButtons() {
    _messages = _messages
        .map(
          (m) => m.hasPendingConfirm
              ? JuneChatMessage(
                  fromUser: m.fromUser,
                  text: m.text,
                  atMs: m.atMs,
                  sourceTag: m.sourceTag,
                )
              : m,
        )
        .toList();
  }

  Future<void> send(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || _busy) return;
    _busy = true;
    await _appendMessage(
      JuneChatMessage(
        fromUser: true,
        text: text,
        atMs: _nowFn().millisecondsSinceEpoch,
      ),
    );

    try {
      final ctx = _buildCtx();
      final routed = JuneLang.route(text, ctx);
      final lang = routed.lang;

      // Run local NLU first (always offline, zero API key needed).
      final nluOut = routed.text != null
          ? JuneNlu.process(routed.text!, ctx)
          : JuneNluResult(
              reply: '',
              actions: const <JuneAction>[],
              needsConfirmation: false,
              confirmLabel: '',
              memory: _convMem,
              handled: false,
            );
      _convMem = nluOut.memory;

      // If local NLU didn't handle it and Gemini has a saved key, ask Gemini.
      if (!nluOut.handled &&
          routed.meta?.creator != true &&
          routed.meta?.recall != true &&
          routed.meta?.memList != true &&
          routed.meta?.routineList != true &&
          routed.meta?.status != true &&
          routed.meta?.onOffQ != true &&
          routed.meta?.time != true &&
          gemini.hasKey) {
        await _handleGemini(text, lang);
        return;
      }

      if (nluOut.needsConfirmation && _convMem.pendingConfirm != null) {
        _clearConfirmButtons();
        final pc = _convMem.pendingConfirm!;
        final rendered = lang == 'en'
            ? LangRenderResult(
                text: nluOut.reply,
                confirmLabel: nluOut.confirmLabel,
                cancelLabel: 'Cancel',
              )
            : JuneLang.render(nluOut, routed.meta, ctx, lang);
        await _appendMessage(
          JuneChatMessage(
            fromUser: false,
            text: rendered.text,
            atMs: _nowFn().millisecondsSinceEpoch,
            confirmLabel: rendered.confirmLabel.isNotEmpty
                ? rendered.confirmLabel
                : nluOut.confirmLabel,
            cancelLabel: rendered.cancelLabel.isNotEmpty
                ? rendered.cancelLabel
                : 'Cancel',
            confirmType: pc.type,
            confirmSeconds: pc.seconds,
            confirmExpiresAtMs: pc.expiresAtMs,
            sourceTag: 'local',
          ),
        );
        _speakSafe(rendered.text, lang);
        return;
      }

      final exec = await _executeActions(nluOut.actions, lang);
      _clearConfirmButtons();

      String replyText;
      if (exec.failed.isNotEmpty) {
        replyText = exec.memSecretBlocked
            ? JuneLang.secretRefusal(lang)
            : exec.failed.first;
      } else {
        replyText = lang == 'en'
            ? nluOut.reply
            : JuneLang.render(nluOut, routed.meta, ctx, lang).text;
      }

      final langTag = lang == 'hi' ? 'hi-IN' : (lang == 'bn' ? 'bn-IN' : null);
      if (langTag != null &&
          voice.isSupported &&
          !voice.voicePrefs.muted &&
          voice.rankedVoices.isNotEmpty &&
          !voice.hasVoiceFor(langTag)) {
        replyText = '$replyText ${JuneLang.voiceNote(lang)}';
      }

      await _appendMessage(
        JuneChatMessage(
          fromUser: false,
          text: replyText,
          atMs: _nowFn().millisecondsSinceEpoch,
          sourceTag: 'local',
        ),
      );
      _speakSafe(replyText, lang);
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _handleGemini(String userText, String lang) async {
    final rs = room.state;
    final ctx = GeminiContext(
      names: rs.names,
      now: _nowFn(),
      memories: _memories.map((m) => m.text).toList(),
      routinesSummary: rs.routines
          .whereType<RoutineDef>()
          .map(
            (r) => (
              name: r.name,
              time: r.time != null
                  ? '${RoutineCodec.describeDays(r.daysMask ?? 127)} ${r.time}'
                  : '',
            ),
          )
          .toList(),
    );

    final res = await gemini.chat(
      userText: userText,
      ctx: ctx,
      formatDuration: JuneNlu.formatDuration,
      runTool: _executeGeminiTool,
    );

    _clearConfirmButtons();
    if (res.needsConfirmation != null) {
      final req = res.needsConfirmation!;
      final exp = _nowFn().millisecondsSinceEpoch + 60000;
      _convMem.pendingConfirm = JunePendingConfirm(
        type: req.type,
        expiresAtMs: exp,
        seconds: req.seconds,
      );
      await _appendMessage(
        JuneChatMessage(
          fromUser: false,
          text: res.reply,
          atMs: _nowFn().millisecondsSinceEpoch,
          confirmLabel: req.type == 'timer_all_on'
              ? 'Schedule all 8 on'
              : 'Turn all 8 on',
          cancelLabel: 'Cancel',
          confirmType: req.type,
          confirmSeconds: req.seconds,
          confirmExpiresAtMs: exp,
          sourceTag: 'ai',
        ),
      );
      _speakSafe(res.reply, lang);
      return;
    }

    await _appendMessage(
      JuneChatMessage(
        fromUser: false,
        text: res.reply,
        atMs: _nowFn().millisecondsSinceEpoch,
        sourceTag: 'ai',
      ),
    );
    _speakSafe(res.reply, lang);
  }

  Future<void> confirmPending(JuneChatMessage msg) async {
    if (!msg.hasPendingConfirm || _busy) return;
    _busy = true;
    _clearConfirmButtons();
    final pc = _convMem.pendingConfirm;
    _convMem.pendingConfirm = null;
    notifyListeners();

    try {
      final nowMs = _nowFn().millisecondsSinceEpoch;
      if (pc == null || nowMs > msg.confirmExpiresAtMs) {
        await _appendMessage(
          JuneChatMessage(
            fromUser: false,
            text: 'Confirmation expired. Nothing changed.',
            atMs: nowMs,
            sourceTag: 'local',
          ),
        );
        return;
      }

      if (msg.confirmType == 'timer_all_on') {
        final res = await room.setTimer(
          target: 9,
          turnOn: true,
          seconds: msg.confirmSeconds,
          confirmed: true,
        );
        await _appendMessage(
          JuneChatMessage(
            fromUser: false,
            text: res.ok
                ? 'Confirmed: all 8 switches scheduled ON in ${JuneNlu.formatDuration(msg.confirmSeconds)}.'
                : (res.message ?? 'Could not schedule all 8 on.'),
            atMs: _nowFn().millisecondsSinceEpoch,
            sourceTag: 'local',
          ),
        );
      } else {
        final res = await room.setAllRelays(turnOn: true, confirmed: true);
        await _appendMessage(
          JuneChatMessage(
            fromUser: false,
            text: res.ok
                ? 'Confirmed: all 8 switches ON.'
                : (res.message ?? 'Could not turn all 8 on.'),
            atMs: _nowFn().millisecondsSinceEpoch,
            sourceTag: 'local',
          ),
        );
      }
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> cancelPending() async {
    _convMem.pendingConfirm = null;
    _clearConfirmButtons();
    await _appendMessage(
      JuneChatMessage(
        fromUser: false,
        text: 'Cancelled. Nothing changed.',
        atMs: _nowFn().millisecondsSinceEpoch,
        sourceTag: 'local',
      ),
    );
  }

  Future<({List<String> failed, bool memSecretBlocked})> _executeActions(
    List<JuneAction> actions,
    String lang,
  ) async {
    final failed = <String>[];
    var secretBlocked = false;
    for (final a in actions) {
      switch (a.type) {
        case 'switch':
          final idx = a.idx!;
          final cur = room.state.relays[idx];
          ActionResult r;
          if (a.actionStr == 'toggle') {
            r = await room.toggleRelay(idx);
          } else {
            final wantOn = a.actionStr == 'turn_on';
            if (cur == wantOn) {
              r = const ActionResult(ok: true);
            } else {
              r = await room.setRelay(idx, turnOn: wantOn);
            }
          }
          if (!r.ok) failed.add(r.message ?? 'Could not update switch.');
        case 'all_switches':
          if (a.actionStr == 'turn_on') {
            // Only reachable after explicit confirmation flow.
            final r = await room.setAllRelays(turnOn: true, confirmed: true);
            if (!r.ok) failed.add(r.message ?? 'Could not turn all on.');
          } else {
            final r = await room.setAllRelays(turnOn: false);
            if (!r.ok) failed.add(r.message ?? 'Could not turn all off.');
          }
        case 'auto_mode':
          final cur = room.state.autoMode;
          ActionResult r;
          if (a.actionStr == 'toggle' ||
              (a.actionStr == 'turn_on' && cur != true) ||
              (a.actionStr == 'turn_off' && cur != false)) {
            r = await room.toggleAutoMode();
          } else {
            r = const ActionResult(ok: true);
          }
          if (!r.ok) failed.add(r.message ?? 'Could not change Auto Mode.');
        case 'timer_set':
          final r = await room.setTimer(
            target: a.target!,
            turnOn: a.actInt == 1,
            seconds: a.seconds!,
            confirmed: a.target == 9 && a.actInt == 1,
          );
          if (!r.ok) failed.add(r.message ?? 'Could not set timer.');
        case 'timer_cancel':
          final r = await room.cancelTimer(a.target!);
          if (!r.ok) failed.add(r.message ?? 'Could not cancel timer.');
        case 'timer_cancel_all':
          final r = await room.cancelAllTimers();
          if (!r.ok) failed.add(r.message ?? 'Could not cancel timers.');
        case 'memory_add':
          final res = await memoryStore.add(a.text);
          if (res.ok) {
            _memories = res.list;
          } else {
            if (res.reason == 'secret') secretBlocked = true;
            failed.add(
              res.reason == 'secret'
                  ? JuneLang.secretRefusal(lang)
                  : (res.reason == 'full'
                        ? 'My memory is full (50 max). Delete one in Settings.'
                        : "Couldn't save that memory."),
            );
          }
        case 'memory_del':
          final res = await memoryStore.removeAt(a.idx!);
          if (res.ok) {
            _memories = res.list;
          } else {
            failed.add("Couldn't delete that memory.");
          }
        case 'memory_del_last':
          final res = await memoryStore.removeLast();
          if (res.ok) {
            _memories = res.list;
          } else {
            failed.add('Nothing to forget.');
          }
        case 'routine_save':
          final r = await room.saveRoutine(
            slot: a.slot!,
            name: a.name!,
            steps: a.steps!,
            time: a.time,
            daysMask: a.days,
          );
          if (!r.ok) failed.add(r.message ?? 'Could not save routine.');
        case 'routine_delete':
          final r = await room.deleteRoutine(a.slot!);
          if (!r.ok) failed.add(r.message ?? 'Could not delete routine.');
        case 'routine_run':
          final r = await room.runRoutine(a.slot!);
          if (!r.ok) failed.add(r.message ?? 'Could not start routine.');
        case 'routine_stop':
          final r = await room.stopRoutines();
          if (!r.ok) failed.add(r.message ?? 'Could not stop routine.');
      }
    }
    return (failed: failed, memSecretBlocked: secretBlocked);
  }

  Future<Map<String, dynamic>> _executeGeminiTool(GeminiToolCall call) async {
    final rs = room.state;
    switch (call.name) {
      case 'set_switch':
        final ch = call.args['channel'] as int;
        final wantOn = call.args['state'] == 'on';
        final r = await room.setRelay(ch - 1, turnOn: wantOn);
        return r.ok
            ? <String, dynamic>{
                'ok': true,
                'channel': ch,
                'name': rs.names[ch - 1],
                'state': call.args['state'],
              }
            : <String, dynamic>{
                'ok': false,
                'error': r.message ?? 'Command failed.',
              };
      case 'all_off':
        final r = await room.setAllRelays(turnOn: false);
        return r.ok
            ? <String, dynamic>{'ok': true, 'all_switches': 'off'}
            : <String, dynamic>{
                'ok': false,
                'error': r.message ?? 'All off failed.',
              };
      case 'get_status':
        return <String, dynamic>{
          'ok': true,
          'switches': List<Map<String, dynamic>>.generate(
            RyvoConstants.switchCount,
            (i) => <String, dynamic>{
              'channel': i + 1,
              'name': rs.names[i],
              'state': rs.relays[i] == true
                  ? 'on'
                  : (rs.relays[i] == false ? 'off' : 'unknown'),
            },
          ),
          'auto_mode': rs.autoMode == true
              ? 'on'
              : (rs.autoMode == false ? 'off' : 'unknown'),
          'sensors': <String, dynamic>{
            'bme280': rs.bmeConnected == true ? 'connected' : 'not connected',
            'mcp23017': rs.mcpConnected == true ? 'connected' : 'not connected',
            'temperature_c': rs.bmeConnected == true ? rs.temp : null,
            'humidity_pct': rs.bmeConnected == true ? rs.hum : null,
            'motion': rs.motion,
            'mq2_voltage_v': rs.mq2,
            'mq2_note':
                'uncalibrated indicator only, not a safety alarm, controls nothing',
          },
          'active_timers': rs
              .currentTimers(_nowFn())
              .map(
                (t) => <String, dynamic>{
                  'channel': t.channel,
                  'action': t.action == 1 ? 'on' : 'off',
                  'remaining_seconds': t.remainingSeconds,
                },
              )
              .toList(),
        };
      case 'set_timer':
        final target = call.args['target'] as int;
        final wantOn = call.args['state'] == 'on';
        final sec = call.args['seconds'] as int;
        final r = await room.setTimer(
          target: target,
          turnOn: wantOn,
          seconds: sec,
        );
        return r.ok
            ? <String, dynamic>{
                'ok': true,
                'target': target,
                'state': call.args['state'],
                'seconds': sec,
              }
            : <String, dynamic>{
                'ok': false,
                'error': r.message ?? 'Timer failed.',
              };
      case 'cancel_timer':
        final target = call.args['target'] as int;
        final r = target == 9
            ? await room.cancelAllTimers()
            : await room.cancelTimer(target);
        return r.ok
            ? <String, dynamic>{'ok': true, 'target': target, 'cancelled': true}
            : <String, dynamic>{
                'ok': false,
                'error': r.message ?? 'Cancel timer failed.',
              };
      default:
        return const <String, dynamic>{'ok': false, 'error': 'Tool not allowed.'};
    }
  }

  Future<void> listenWithMic({String locale = 'en-IN'}) async {
    final engine = stt;
    if (engine == null || _listening || _busy) return;
    _listening = true;
    notifyListeners();
    try {
      final spoken = await engine.listen(localeId: locale);
      if (spoken != null && spoken.trim().isNotEmpty) {
        await send(spoken);
      }
    } finally {
      _listening = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<MemoryOpResult> addMemory(String text) async {
    final res = await memoryStore.add(text);
    if (res.ok) {
      _memories = res.list;
      notifyListeners();
    }
    return res;
  }

  Future<void> deleteMemory(int index) async {
    final res = await memoryStore.removeAt(index);
    if (res.ok) {
      _memories = res.list;
      notifyListeners();
    }
  }

  Future<void> clearMemories() async {
    await memoryStore.clear();
    _memories = const <JuneMemoryEntry>[];
    notifyListeners();
  }

  Future<void> setVoicePrefs(VoicePrefs next) async {
    await voice.setPrefs(next);
    if (!_disposed) notifyListeners();
  }

  Future<void> saveGeminiSettings({
    required String modelId,
    String? apiKey,
  }) async {
    await gemini.setModel(modelId);
    if (apiKey != null && apiKey.trim().isNotEmpty) {
      await gemini.saveKey(apiKey);
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> removeGeminiKey() async {
    await gemini.removeKey();
    geminiTts?.clearCache();
    if (_geminiTtsPrefs.enabled) {
      _ttsStatusNote = 'Phone voice (no Gemini key)';
    }
    if (!_disposed) notifyListeners();
  }

  void _loadGeminiTtsPrefs() {
    final raw = prefs.getGeminiTtsPrefsJson();
    if (raw == null || raw.isEmpty) return;
    try {
      _geminiTtsPrefs = GeminiTtsPrefs.fromJson(jsonDecode(raw));
    } catch (_) {}
    _ttsStatusNote = _geminiTtsPrefs.enabled
        ? 'Gemini voice (${_geminiTtsPrefs.voiceName})'
        : 'Phone voice (offline)';
  }

  Future<void> setGeminiTtsPrefs(GeminiTtsPrefs next) async {
    _geminiTtsPrefs = next;
    await prefs.setGeminiTtsPrefsJson(jsonEncode(next.toJson()));
    _ttsStatusNote = next.enabled
        ? (gemini.hasKey
              ? 'Gemini voice (${next.voiceName})'
              : 'Phone voice (no Gemini key)')
        : 'Phone voice (offline)';
    if (!_disposed) notifyListeners();
  }

  Future<void> previewGeminiVoice({
    required String voiceName,
    required String langKey,
  }) async {
    final sample =
        RyvoGeminiTtsClient.previewLanguages[langKey]?.sample ??
        RyvoGeminiTtsClient.previewLanguages['en']!.sample;
    await stopAllVoice();
    final ttsClient = geminiTts;
    if (ttsClient == null || !gemini.hasKey) {
      _ttsStatusNote = 'Phone voice (no Gemini key)';
      if (!_disposed) notifyListeners();
      final tag = langKey == 'hi' ? 'hi-IN' : (langKey == 'bn' ? 'bn-IN' : 'en-IN');
      await voice.speak(sample, force: true, langTag: tag);
      return;
    }
    _previewingVoice = true;
    _ttsStatusNote = 'Previewing $voiceName…';
    if (!_disposed) notifyListeners();
    final res = await ttsClient.speakAndPlay(
      text: sample,
      voiceName: voiceName,
      model: _geminiTtsPrefs.model,
      useCache: true,
    );
    _previewingVoice = false;
    if (res.ok) {
      _ttsStatusNote = 'Gemini voice ($voiceName)';
    } else {
      _ttsStatusNote = res.message.isNotEmpty ? res.message : 'Phone voice fallback';
      final tag = langKey == 'hi' ? 'hi-IN' : (langKey == 'bn' ? 'bn-IN' : 'en-IN');
      await voice.speak(sample, force: true, langTag: tag);
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> stopAllVoice() async {
    await voice.stop();
    await geminiTts?.stop();
    if (_previewingVoice) {
      _previewingVoice = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _speakSafe(String text, String lang) {
    if (voice.voicePrefs.muted) return;
    final tag = lang == 'hi' ? 'hi-IN' : (lang == 'bn' ? 'bn-IN' : null);
    final ttsClient = geminiTts;
    if (_geminiTtsPrefs.enabled && ttsClient != null && gemini.hasKey) {
      final clean = RyvoVoice.sanitizeForSpeech(text);
      if (clean.isEmpty) return;
      ttsClient
          .speakAndPlay(
            text: clean,
            voiceName: _geminiTtsPrefs.voiceName,
            model: _geminiTtsPrefs.model,
          )
          .then((res) {
            if (res.ok) {
              _ttsStatusNote = 'Gemini voice (${_geminiTtsPrefs.voiceName})';
            } else {
              _ttsStatusNote = res.message.isNotEmpty
                  ? res.message
                  : 'Phone voice (fallback)';
              voice.speak(text, langTag: tag);
            }
            if (!_disposed) notifyListeners();
          });
      return;
    }
    _ttsStatusNote = 'Phone voice (offline)';
    voice.speak(text, langTag: tag);
  }

  @override
  void dispose() {
    _disposed = true;
    voice.stop();
    geminiTts?.close();
    gemini.close();
    super.dispose();
  }
}
