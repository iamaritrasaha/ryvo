import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/routine_codec.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/room_state.dart';
import 'package:ryvo/june/june_conversation.dart';
import 'package:ryvo/june/june_identity_manager.dart';
import 'package:ryvo/june/june_lang.dart';
import 'package:ryvo/june/june_nlu.dart';
import 'package:ryvo/june/june_reasoning.dart';
import 'package:ryvo/june/offline_model_manifest.dart';
import 'package:ryvo/june/offline_model_manager.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/june/sherpa_offline_engine.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';

enum JuneSttUiState { idle, listening, transcribing, modelMissing, error }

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
///
/// June's intelligence (conversation, memory, NLU, voice, Gemini chat) is
/// fully independent of hardware. `room` is the OPTIONAL Ryvo capability:
/// when it is null (independent June entry point) or its session is not
/// authenticated, every room-control request is answered with a clear
/// explanation and nothing is ever executed, claimed, or invented.
/// All device commands flow strictly through `RyvoRoomController`
/// confirmation gates when a controller IS available.
///
/// Identity: `identity` is the central `JuneIdentityManager` (who is
/// talking to June). It decides whether this session operates in the
/// principal context (persistent memories + history, the app's
/// historical single-user behaviour) or an isolated, ephemeral guest
/// context. When null, the controller uses an open-mode manager, which
/// is behaviourally identical to the app before the identity core
/// existed — every pre-existing construction and test keeps working.
/// Lightweight snapshot of live microphone meter state pushed at ~15 Hz
/// via [JuneController.micMeter] without rebuilding the full June screen.
class JuneMicMeterState {
  const JuneMicMeterState({
    this.amplitude = 0.0,
    this.levels = const <double>[],
    this.seconds = 0,
  });

  final double amplitude;
  final List<double> levels;
  final int seconds;
}

class JuneController extends ChangeNotifier {
  JuneController({
    required this.prefs,
    this.room,
    required this.memoryStore,
    required this.voice,
    required this.gemini,
    this.offlineModels,
    this.offlineTts,
    this.offlineStt,
    this.greeting,
    JuneIdentityManager? identity,
    DateTime Function()? nowFn,
  }) : identity = identity ?? JuneIdentityManager.openMode(),
       _nowFn = nowFn ?? DateTime.now {
    // One manager, shared by controller and store: the scope decision is
    // never duplicated.
    memoryStore.bindIdentity(this.identity);
    memoryStore.bindAiProvider(GeminiMemoryAiProvider(gemini));
    this.identity.addListener(_onIdentityChanged);
    offlineModels?.addListener(_onOfflineModelsChanged);
    _loadHistory();
    _memories = memoryStore.load();
    _lastMemoryScope = this.identity.memoryScope;
    _loadOfflineVoicePrefs();
  }

  static const int maxMessages = 50;

  /// Central identity manager: who is interacting with June and which
  /// context (principal / guest) this session may touch.
  final JuneIdentityManager identity;

  /// First message shown when no history exists yet. Defaults to the
  /// room-assistant intro; the independent June entry point uses its own.
  final String? greeting;

  /// Action types that require an authenticated Ryvo controller.
  static const Set<String> _hardwareActionTypes = <String>{
    'switch',
    'all_switches',
    'auto_mode',
    'timer_set',
    'timer_cancel',
    'timer_cancel_all',
    'routine_save',
    'routine_delete',
    'routine_run',
    'routine_stop',
    'relay_led_sync',
    'relay_led_brightness',
    'relay_led_map',
    'relay_led_enabled',
    'relay_led_color',
  };

  final RyvoPrefs prefs;

  /// Optional hardware capability. Null when June runs independently.
  final RyvoRoomController? room;
  final JuneMemoryStore memoryStore;
  final RyvoVoice voice;
  final RyvoGeminiClient gemini;
  final OfflineModelManager? offlineModels;
  final OfflineTtsEngine? offlineTts;
  final OfflineSttEngine? offlineStt;
  final DateTime Function() _nowFn;

  /// June's reasoning engine (V1.0): provider-independent, Gemini-
  /// backed initially. Gated by `gemini.hasKey` at routing time.
  late final JuneReasoningEngine _reasoningEngine = JuneReasoningEngine(
    provider: GeminiReasoningProvider(gemini),
  );

  /// True only when a room controller is attached AND its ESP32 session is
  /// verified (board-confirmed node + in-memory password present).
  /// Mirrors the exact precondition `RyvoRoomController` enforces on every
  /// hardware call, so June never advertises a capability it cannot use.
  bool get hardwareAvailable {
    final r = room;
    if (r == null) return false;
    return r.session.isAuthenticated && r.session.sessionPassword != null;
  }

  OfflineVoicePrefs _offlineVoicePrefs = const OfflineVoicePrefs();
  String _ttsStatusNote = 'Phone voice (fallback)';
  bool _previewingVoice = false;
  bool _transcribing = false;
  JuneSttUiState _sttUiState = JuneSttUiState.idle;
  String _sttError = '';
  bool _micPermissionDenied = false;
  bool _speaking = false;
  static const int micLevelSamples = 24;
  double _micAmplitude = 0.0;
  List<double> _micLevels = List<double>.filled(micLevelSamples, 0.0);
  final ValueNotifier<JuneMicMeterState> micMeter =
      ValueNotifier<JuneMicMeterState>(
        JuneMicMeterState(
          levels: List<double>.filled(micLevelSamples, 0.0),
        ),
      );
  String _lastHeardTranscript = '';
  int _recordingSeconds = 0;
  Timer? _micPollTimer;
  bool _micPollInFlight = false;
  DateTime? _recordStartedAt;
  int _speakGen = 0;

  OfflineVoicePrefs get offlineVoicePrefs => _offlineVoicePrefs;
  String get ttsStatusNote => _ttsStatusNote;
  bool get previewingVoice => _previewingVoice;
  bool get transcribing => _transcribing;
  JuneSttUiState get sttUiState => _sttUiState;
  String get sttError => _sttError;
  bool get micPermissionDenied => _micPermissionDenied;
  bool get speaking => _speaking;
  double get micAmplitude => _micAmplitude;
  List<double> get micLevels => List<double>.unmodifiable(_micLevels);
  String get lastHeardTranscript => _lastHeardTranscript;
  int get recordingSeconds => _recordingSeconds;

  /// Latest assistant reply text while June is actively speaking (empty when idle).
  String get activeSpeakingText {
    if (!_speaking) return '';
    for (var i = _messages.length - 1; i >= 0; i--) {
      if (!_messages[i].fromUser) return _messages[i].text;
    }
    return '';
  }

  void _startMicPolling() {
    _stopMicPolling();
    _recordStartedAt = _nowFn();
    _recordingSeconds = 0;
    _micAmplitude = 0.0;
    _micLevels = List<double>.filled(micLevelSamples, 0.0);
    _micPollInFlight = false;
    micMeter.value = JuneMicMeterState(
      amplitude: 0.0,
      levels: List<double>.filled(micLevelSamples, 0.0),
      seconds: 0,
    );
    _micPollTimer = Timer.periodic(const Duration(milliseconds: 66), (_) async {
      if (!_listening || _disposed) {
        _stopMicPolling();
        return;
      }
      if (_micPollInFlight) return;
      _micPollInFlight = true;
      try {
        final rawAmp = await offlineStt?.getMicAmplitude() ?? 0.0;
        if (!_listening || _disposed) return;
        final amp = rawAmp.clamp(0.0, 1.0);
        final elapsed = _nowFn()
            .difference(_recordStartedAt ?? _nowFn())
            .inSeconds;
        _micAmplitude = amp;
        _recordingSeconds = elapsed;
        for (var i = 0; i < micLevelSamples - 1; i++) {
          _micLevels[i] = _micLevels[i + 1];
        }
        _micLevels[micLevelSamples - 1] = amp;
        // Push only to the lightweight meter notifier so the full June screen
        // and chat list do not rebuild on every mic tick.
        micMeter.value = JuneMicMeterState(
          amplitude: amp,
          levels: List<double>.from(_micLevels, growable: false),
          seconds: elapsed,
        );
      } finally {
        _micPollInFlight = false;
      }
    });
  }

  void _stopMicPolling() {
    _micPollTimer?.cancel();
    _micPollTimer = null;
    _micPollInFlight = false;
    _micAmplitude = 0.0;
    _recordingSeconds = 0;
    _micLevels = List<double>.filled(micLevelSamples, 0.0);
    _recordStartedAt = null;
    if (!_disposed) {
      micMeter.value = JuneMicMeterState(
        amplitude: 0.0,
        levels: List<double>.filled(micLevelSamples, 0.0),
        seconds: 0,
      );
    }
  }

  Future<bool> openMicSettings() async {
    return await offlineStt?.openAppSettings() ?? false;
  }

  OfflineModelSpec? get currentSttSpec =>
      OfflineModelManifest.sttForLang(_offlineVoicePrefs.sttLang);

  OfflineModelSpec? get missingSttModel {
    final spec = currentSttSpec;
    if (spec == null) return null;
    if (hasOfflineSttFor(_offlineVoicePrefs.sttLang)) return null;
    return spec;
  }

  bool hasOfflineTtsFor(String lang) =>
      _offlineVoicePrefs.enabled && (offlineTts?.canSpeak(lang) ?? false);

  bool hasOfflineSttFor(String lang) =>
      offlineStt?.canTranscribe(lang) ?? false;

  bool get pushToTalkAvailable => offlineStt != null;

  void _onOfflineModelsChanged() {
    if (_disposed) return;
    if (_sttUiState == JuneSttUiState.modelMissing &&
        hasOfflineSttFor(_offlineVoicePrefs.sttLang)) {
      _sttUiState = JuneSttUiState.idle;
      _sttError = '';
    }
    _refreshTtsStatusNote();
    notifyListeners();
  }

  List<JuneChatMessage> _messages = <JuneChatMessage>[];
  List<JuneMemoryEntry> _memories = <JuneMemoryEntry>[];
  JuneConvMemory _convMem = JuneConvMemory();

  /// Fine-grained memory scope the live context was built for; identity-
  /// change listener compares against it so switching between principal,
  /// guest, and isolated authorized-user scopes always swaps cleanly.
  String _lastMemoryScope = 'principal';

  /// Short-term conversational context: live topic, persona variant
  /// rotation. Distinct from long-term memory and persisted history.
  final JuneConvoContext _convoCtx = JuneConvoContext();
  bool _busy = false;
  bool _listening = false;
  bool _disposed = false;
  DateTime? _lastRoutineStateSeen;

  List<JuneChatMessage> get messages => List<JuneChatMessage>.unmodifiable(_messages);
  List<JuneMemoryEntry> get memories => List<JuneMemoryEntry>.unmodifiable(_memories);
  List<JuneMemoryEntry> get uncertainMemories =>
      List<JuneMemoryEntry>.unmodifiable(memoryStore.loadUncertain());
  List<JuneMemoryEntry> get archivedMemories =>
      List<JuneMemoryEntry>.unmodifiable(memoryStore.loadArchived());
  List<JuneMemoryEntry> get supersededMemories =>
      List<JuneMemoryEntry>.unmodifiable(memoryStore.loadSuperseded());
  bool get busy => _busy;
  bool get listening => _listening;
  bool get hasPendingConfirm => _convMem.pendingConfirm != null;

  Future<void> init() async {
    await identity.init();
    await gemini.init();
    // Migrate legacy V1.0 memory arrays non-destructively and run offline
    // lifecycle maintenance (expiration, archival, dedup, link refresh).
    final scope = identity.memoryScope;
    if (scope != _lastMemoryScope) {
      _lastMemoryScope = scope;
      _loadHistory();
    }
    await memoryStore.migrateIfNeeded();
    await memoryStore.runLifecycleMaintenance();
    _memories = memoryStore.load();
    await offlineModels?.init();
    final hasAnyOfflineTts =
        _offlineVoicePrefs.enabled &&
        (hasOfflineTtsFor('en') ||
            hasOfflineTtsFor('hi') ||
            hasOfflineTtsFor('bn'));
    if (!hasAnyOfflineTts) {
      await voice.refreshVoices();
    }
    // June's voice identity: report honestly when no verified female
    // phone voice exists — never silently present a male/unverified
    // voice as her own.
    _refreshTtsStatusNote();
    if (!_disposed) notifyListeners();
  }

  /// Reacts to identity changes (enrol, verify, lock, guest claim).
  /// When the context SCOPE changed, the live context is swapped so a
  /// guest never sees principal history or memories and a verified
  /// principal gets theirs back — including every cross-context
  /// residue: Gemini's in-turn history, the live topic, and any pending
  /// hardware confirmation. A pure role-label change (e.g. an explicit
  /// guest claim within the same scope) leaves the context untouched.
  void _onIdentityChanged() {
    if (_disposed) return;
    final memScope = identity.memoryScope;
    if (memScope != _lastMemoryScope) {
      _lastMemoryScope = memScope;
      _loadHistory();
      _memories = memoryStore.load();
      gemini.clearHistory();
      _convoCtx.clearAll();
      _convMem = JuneConvMemory();
      _clearConfirmButtons();
    }
    if (!_disposed) notifyListeners();
  }

  void _loadHistory() {
    // Guest scope: isolated and ephemeral. The principal's persisted
    // conversation is never read into a guest session.
    if (!identity.isPersistentContext) {
      _messages = <JuneChatMessage>[
        JuneChatMessage(
          fromUser: false,
          text: greeting ??
              "Hi, I'm June. Ask me to switch things, set a timer, manage a "
              'routine, or chat in English, Hindi, or Bengali.',
          atMs: _nowFn().millisecondsSinceEpoch,
        ),
      ];
      return;
    }
    final raw = prefs.getJuneHistoryJson();
    if (raw == null || raw.isEmpty) {
      _messages = <JuneChatMessage>[
        JuneChatMessage(
          fromUser: false,
          text: greeting ??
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
    // Guest scope: conversation history stays in memory only.
    if (!identity.isPersistentContext) return;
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
    // A guest clearing "their" history must never wipe the principal's
    // persisted conversation.
    if (identity.isPersistentContext) {
      await prefs.setJuneHistoryJson(null);
    }
    if (!_disposed) notifyListeners();
  }

  /// NLU context built from live room state when a controller is attached,
  /// or from an all-unknown snapshot when June runs independently — June
  /// never invents switch states, timers, or sensor readings.
  JuneNluContext _buildCtx() {
    final rs = room?.state ?? RoomState();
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
      fanThresh: rs.fanThresh,
      motionTimeout: rs.motionTimeout,
      relayLed: rs.relayLed,
      connStatus: room != null ? rs.connStatus : null,
      lastSeen: room != null ? rs.lastSeen : null,
      gotAnyState: room != null ? rs.gotAnyState : null,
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

      // Conversation layer: tone/seriousness analysis, contradiction
      // detection, adaptive humour, topic context, and follow-ups. Runs
      // BEFORE the device NLU but never hijacks device commands — social
      // intents are whole-utterance matches, and confirmations skip this
      // layer entirely.
      final toneInfo = JuneConvo.analyzeTone(text, normalized: routed.text);
      final sessionContradiction = JuneConvo.detectSessionContradiction(
        text,
        _convoCtx,
        now: _nowFn(),
      );
      final resolvedRef = _convoCtx.resolveReference(text);

      if (_convMem.pendingConfirm == null) {
        final convoIntent = JuneConvo.classify(
          raw: text,
          normalized: routed.text,
          ctx: _convoCtx,
        );
        final route = JuneConvo.plan(convoIntent, geminiHasKey: gemini.hasKey);
        final humourDecision = JuneHumourEngine.evaluate(
          raw: text,
          intent: convoIntent,
          tone: toneInfo.tone,
          seriousness: toneInfo.seriousness,
          ctx: _convoCtx,
          lang: lang,
        );
        final lengthHint = JuneConvo.responseLengthHint(text, convoIntent.kind);

        if (route == JuneConvoRoute.talk) {
          _convoCtx.recordUserTurn(
            text,
            tone: toneInfo.tone,
            seriousness: toneInfo.seriousness,
            kind: convoIntent.kind,
            now: _nowFn(),
          );
          if (convoIntent.kind == JuneConvoKind.generalQuestion ||
              convoIntent.kind == JuneConvoKind.complexRequest) {
            _convoCtx.rememberTopic(text);
          }
          final relevantMemoryNote =
              (convoIntent.kind == JuneConvoKind.generalQuestion ||
                  convoIntent.kind == JuneConvoKind.complexRequest)
              ? _selectOfflineMemoryNote(text)
              : null;
          final replyMeta = JunePersona.replyWithMeta(
            convoIntent,
            lang,
            _convoCtx,
            hardwareAvailable: hardwareAvailable,
            geminiHasKey: gemini.hasKey,
            memoryCount: _memories.length,
            humourDecision: humourDecision,
            sessionContradiction: sessionContradiction,
            relevantMemoryNote: relevantMemoryNote,
          );
          _convoCtx.recordAssistantTurn(
            replyMeta.text,
            usedHumour: replyMeta.usedHumour,
            humourKey: replyMeta.humourKey,
            now: _nowFn(),
          );
          if (convoIntent.kind == JuneConvoKind.farewell) {
            _convoCtx.clearTopic();
          }
          await _appendMessage(
            JuneChatMessage(
              fromUser: false,
              text: replyMeta.text,
              atMs: _nowFn().millisecondsSinceEpoch,
              sourceTag: 'local',
            ),
          );
          _speakSafe(replyMeta.text, lang);
          return;
        }
        if (route == JuneConvoRoute.gemini) {
          _convoCtx.recordUserTurn(
            text,
            tone: toneInfo.tone,
            seriousness: toneInfo.seriousness,
            kind: convoIntent.kind,
            now: _nowFn(),
          );
          final refForPrompt =
              convoIntent.kind == JuneConvoKind.followUp && resolvedRef.resolved
              ? resolvedRef.referent
              : null;
          if (convoIntent.kind == JuneConvoKind.generalQuestion) {
            _convoCtx.rememberTopic(text);
          }
          final replyText = await _handleGemini(
            text,
            lang,
            humourDecision: humourDecision,
            resolvedReferent: refForPrompt,
            sessionContradiction: sessionContradiction,
            responseLengthHint: lengthHint,
          );
          _convoCtx.recordAssistantTurn(
            replyText,
            usedHumour: humourDecision.allow,
            now: _nowFn(),
          );
          await _observeMemoryTurnSafe(text);
          return;
        }
        if (route == JuneConvoRoute.reasoning) {
          _convoCtx.recordUserTurn(
            text,
            tone: toneInfo.tone,
            seriousness: toneInfo.seriousness,
            kind: convoIntent.kind,
            now: _nowFn(),
          );
          final priorTopic = _convoCtx.hasLiveTopic
              ? _convoCtx.lastTopic
              : null;
          _convoCtx.rememberTopic(text);
          final replyText = await _handleReasoning(
            text,
            lang,
            priorTopic: priorTopic,
            humourDecision: humourDecision,
            resolvedReferent: resolvedRef.resolved ? resolvedRef.referent : null,
            sessionContradiction: sessionContradiction,
          );
          _convoCtx.recordAssistantTurn(
            replyText,
            usedHumour: humourDecision.allow,
            now: _nowFn(),
          );
          await _observeMemoryTurnSafe(text);
          return;
        }
        // JuneConvoRoute.defer: continue into the device NLU below.
      }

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
        _convoCtx.recordUserTurn(
          text,
          tone: toneInfo.tone,
          seriousness: toneInfo.seriousness,
          kind: JuneConvoKind.generalQuestion,
          now: _nowFn(),
        );
        final fallbackHumour = JuneHumourEngine.evaluate(
          raw: text,
          intent: const JuneConvoIntent(JuneConvoKind.generalQuestion),
          tone: toneInfo.tone,
          seriousness: toneInfo.seriousness,
          ctx: _convoCtx,
          lang: lang,
        );
        final replyText = await _handleGemini(
          text,
          lang,
          humourDecision: fallbackHumour,
          resolvedReferent: resolvedRef.resolved ? resolvedRef.referent : null,
          sessionContradiction: sessionContradiction,
          responseLengthHint: JuneConvo.responseLengthHint(
            text,
            JuneConvoKind.generalQuestion,
          ),
        );
        _convoCtx.recordAssistantTurn(
          replyText,
          usedHumour: fallbackHumour.allow,
          now: _nowFn(),
        );
        await _observeMemoryTurnSafe(text);
        return;
      }

      // Record command/local turn without resetting playful context wrongly.
      _convoCtx.recordUserTurn(
        text,
        tone: nluOut.handled ? JuneTone.command : toneInfo.tone,
        seriousness: toneInfo.seriousness,
        kind: JuneConvoKind.none,
        now: _nowFn(),
      );

      if (nluOut.needsConfirmation && _convMem.pendingConfirm != null) {
        // Hardware-unavailable gate: never ask to confirm an action that
        // cannot be executed. Explain instead, and clear the pending confirm
        // so a later "yes" cannot resurrect it.
        if (!hardwareAvailable) {
          _convMem.pendingConfirm = null;
          _clearConfirmButtons();
          final blocked = JuneLang.confirmBlockedNoController(lang);
          await _appendMessage(
            JuneChatMessage(
              fromUser: false,
              text: blocked,
              atMs: _nowFn().millisecondsSinceEpoch,
              sourceTag: 'local',
            ),
          );
          _speakSafe(blocked, lang);
          return;
        }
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
        if (exec.memSecretBlocked) {
          replyText = JuneLang.secretRefusal(lang);
        } else if (exec.hardwareConfirmed.isNotEmpty) {
          replyText =
              'Confirmed: ${exec.hardwareConfirmed.join('; ')}. '
              'Failed: ${exec.failed.join(' ')}';
        } else {
          replyText = exec.failed.length == 1
              ? exec.failed.first
              : exec.failed.join(' ');
        }
      } else if (exec.memoryReply != null && exec.memoryReply!.isNotEmpty) {
        replyText = exec.memoryReply!;
      } else if (lang == 'en' && exec.hardwareConfirmed.isNotEmpty) {
        replyText = 'Confirmed: ${exec.hardwareConfirmed.join('; ')}.';
      } else if (!nluOut.handled && !gemini.hasKey) {
        // The device NLU could not resolve it and no Gemini brain is
        // connected: answer honestly, in character, instead of a terse
        // device-only hint.
        replyText = JunePersona.unhandled(lang, _convoCtx);
      } else {
        replyText = lang == 'en'
            ? nluOut.reply
            : JuneLang.render(nluOut, routed.meta, ctx, lang).text;
      }

      // Autonomous local memory formation: runs strictly offline without
      // requiring Gemini. Memory commands, secrets, greetings, questions,
      // device imperatives, and identity claims are filtered inside.
      if (!exec.memSecretBlocked && !nluOut.actions.any((a) => a.type.startsWith('memory_'))) {
        await _observeMemoryTurnSafe(text);
      }

      // Never send an empty bubble: unmapped input (typically Hindi or
      // Bengali outside the device vocabulary) still deserves an answer.
      if (replyText.trim().isEmpty) {
        replyText = JunePersona.unhandled(lang, _convoCtx);
      }

      final langTag = lang == 'hi' ? 'hi-IN' : (lang == 'bn' ? 'bn-IN' : null);
      if (langTag != null &&
          voice.isSupported &&
          !voice.voicePrefs.muted &&
          voice.rankedVoices.isNotEmpty &&
          !voice.hasVoiceFor(langTag)) {
        replyText = '$replyText ${JuneLang.voiceNote(lang)}';
      } else if (langTag != null &&
          voice.isSupported &&
          !voice.voicePrefs.muted &&
          voice.hasVoiceFor(langTag) &&
          !voice.hasFemaleVoiceFor(langTag)) {
        // The language has voices, but none verify as female: June still
        // speaks, and honestly notes the limitation instead of
        // pretending her female voice is in use.
        replyText = '$replyText ${JuneLang.femaleVoiceNote(lang)}';
      }

      _convoCtx.recordAssistantTurn(
        replyText,
        usedHumour: false,
        now: _nowFn(),
      );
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

  Future<void> _observeMemoryTurnSafe(String userText) async {
    try {
      final res = await memoryStore.observeTurn(userText);
      if (res.changed) {
        _memories = memoryStore.load();
      }
    } catch (_) {}
  }

  /// Formats a short offline note when a stored memory is genuinely relevant
  /// to an offline general/complex question (never mentions unrelated notes).
  String? _selectOfflineMemoryNote(String userText) {
    _memories = memoryStore.load();
    final recall = memoryStore.recall(userText, maxResults: 2);
    if (recall.direct.isEmpty) return null;
    final top = recall.direct.first.entry;
    if (top.hasContradiction || recall.contradictions.isNotEmpty) {
      return 'From memory, I have conflicting notes involving "${top.text}".';
    }
    if (top.isUncertain) {
      return 'I also have an uncertain note you may want to verify: "${top.text}".';
    }
    return 'For reference, I have a saved note: "${top.text}".';
  }

  /// Selects a compact, identity-scoped memory slice for plain Gemini chat,
  /// distinguishing confirmed memories, uncertain memories, conflicting
  /// memories, and linked context. Falls back to at most 3 recent explicit
  /// active memories in the SAME scope labeled as background context (so
  /// Gemini never forces them into unrelated replies).
  ({List<String> texts, String? summaryBlock}) _selectCompactChatMemories(
    String userText, {
    List<String>? retrievedIdsOut,
  }) {
    _memories = memoryStore.load();
    final recall = memoryStore.recall(userText, maxResults: 5);
    if (!recall.isEmpty) {
      final items = recall.combined;
      if (retrievedIdsOut != null) {
        retrievedIdsOut.addAll(
          items.map((i) => i.entry.id).where((id) => id.isNotEmpty),
        );
      }
      final confirmed = <String>[];
      final uncertain = <String>[];
      final conflicting = <String>[];
      for (final i in items) {
        final e = i.entry;
        if (e.hasContradiction) {
          conflicting.add(e.text);
        } else if (e.isUncertain) {
          uncertain.add(e.text);
        } else {
          confirmed.add(e.text);
        }
      }
      final sections = <String>[];
      if (confirmed.isNotEmpty) {
        sections.add('Confirmed memories: ${confirmed.join(' | ')}.');
      }
      if (uncertain.isNotEmpty) {
        sections.add(
          'Uncertain memories (flag uncertainty before relying on): ${uncertain.join(' | ')}.',
        );
      }
      if (conflicting.isNotEmpty || recall.contradictions.isNotEmpty) {
        final pairs = recall.contradictions
            .take(2)
            .map((p) => '"${p.a.text}" vs "${p.b.text}"')
            .join('; ');
        sections.add(
          'Contradictory memories${pairs.isNotEmpty ? ' ($pairs)' : ''}: '
          '${conflicting.join(' | ')}. Note the conflict instead of picking one silently.',
        );
      }
      sections.add(
        'Mention stored memories only when genuinely relevant to this turn.',
      );
      return (
        texts: items.map((i) => i.entry.text).toList(),
        summaryBlock: sections.join(' '),
      );
    }
    final activeScope = identity.memoryScope;
    final explicitRecent = _memories
        .where(
          (e) =>
              e.identityScope == activeScope &&
              e.status == JuneMemoryStatus.active &&
              e.source == JuneMemorySource.explicitUser,
        )
        .toList();
    if (explicitRecent.isEmpty) {
      return (texts: const <String>[], summaryBlock: null);
    }
    final tail = explicitRecent.length > 3
        ? explicitRecent.sublist(explicitRecent.length - 3)
        : explicitRecent;
    if (retrievedIdsOut != null) {
      retrievedIdsOut.addAll(
        tail.map((e) => e.id).where((id) => id.isNotEmpty),
      );
    }
    final texts = tail.map((e) => e.text).toList();
    return (
      texts: texts,
      summaryBlock:
          'Background user notes (do NOT bring these up unless genuinely '
          'relevant to the current topic): ${texts.join(' | ')}.',
    );
  }

  Future<String> _handleGemini(
    String userText,
    String lang, {
    JuneHumourDecision? humourDecision,
    String? resolvedReferent,
    String? sessionContradiction,
    String? responseLengthHint,
  }) async {
    final hwReady = hardwareAvailable;
    final rs = hwReady ? room!.state : RoomState();
    final retrievedIds = <String>[];
    final memSelection = _selectCompactChatMemories(
      userText,
      retrievedIdsOut: retrievedIds,
    );
    if (retrievedIds.isNotEmpty) {
      await memoryStore.recordRetrieval(retrievedIds);
      _memories = memoryStore.load();
    }
    final isStale =
        hwReady &&
        (rs.connStatus == LiveConnStatus.offline ||
            rs.connStatus == LiveConnStatus.reconnecting ||
            (rs.lastSeen != null &&
                _nowFn().difference(rs.lastSeen!) >
                    RyvoConstants.sseStaleAfter));
    final ctx = GeminiContext(
      // Never advertise switch labels or routines from an unavailable
      // controller; Gemini must not see (or invent) room state.
      names: hwReady ? rs.names : const <String>[],
      now: _nowFn(),
      memories: memSelection.texts,
      routinesSummary: hwReady
          ? rs.routines
                .whereType<RoutineDef>()
                .map(
                  (r) => (
                    name: r.name,
                    time: r.time != null
                        ? '${RoutineCodec.describeDays(r.daysMask ?? 127)} ${r.time}'
                        : '',
                  ),
                )
                .toList()
          : const <({String name, String time})>[],
      roomControlAvailable: hwReady,
      relays: hwReady ? rs.relays : null,
      autoMode: hwReady ? rs.autoMode : null,
      fanThresh: hwReady ? rs.fanThresh : null,
      motionTimeout: hwReady ? rs.motionTimeout : null,
      relayLed: hwReady ? rs.relayLed : null,
      bmeConnected: hwReady ? rs.bmeConnected : null,
      mcpConnected: hwReady ? rs.mcpConnected : null,
      connStatus: hwReady ? rs.connStatus : null,
      isStale: isStale,
      humourDirective: humourDecision?.promptDirective,
      resolvedReferent: resolvedReferent,
      memorySummaryBlock: memSelection.summaryBlock,
      sessionContradiction: sessionContradiction,
      responseLengthHint: responseLengthHint,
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
      return res.reply;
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
    return res.reply;
  }

  /// Reasoning pipeline entry: complex requests (planning, comparison,
  /// decisions, troubleshooting) run through June's staged reasoning
  /// engine. Memories passed in are already scope-filtered (guest vs
  /// principal); actions are validated and executed ONLY through the
  /// existing authenticated capability layer with verified results.
  Future<String> _handleReasoning(
    String userText,
    String lang, {
    String? priorTopic,
    JuneHumourDecision? humourDecision,
    String? resolvedReferent,
    String? sessionContradiction,
  }) async {
    final hwReady = hardwareAvailable;
    final rs = hwReady ? room!.state : null;
    final constraints = <String>[];
    if (hwReady && rs != null) {
      if (_isRoomStateStale(rs)) {
        constraints.add(
          'Cached room state is stale (${rs.connStatus.name}); warn before relying on it',
        );
      }
      if (rs.bmeConnected == false) {
        constraints.add('BME280 environmental sensor is disconnected');
      }
      if (RegExp(r'\b(?:gas|mq-?2|smoke|air)\b', caseSensitive: false)
          .hasMatch(userText)) {
        constraints.add(
          'MQ-2 gas reading is an uncalibrated indicator only, never a safety alarm',
        );
      }
    }
    _memories = memoryStore.load();
    final retrievedIds = <String>[];
    final outcome = await _reasoningEngine.run(
      request: userText,
      lang: lang,
      topic: priorTopic,
      memories: _memories.map((m) => m.text).toList(),
      structuredMemories: _memories,
      activeIdentityScope: identity.memoryScope,
      onMemoriesRetrieved: retrievedIds.addAll,
      hardwareAvailable: hwReady,
      switchNames: hwReady ? room!.state.names : const <String>[],
      now: _nowFn(),
      humourDirective: humourDecision?.promptDirective,
      resolvedReferent: resolvedReferent,
      sessionContradiction: sessionContradiction,
      constraints: constraints,
      execute: (actions, l) async {
        final r = await _executeActions(actions, l);
        return (failed: r.failed, memSecretBlocked: r.memSecretBlocked);
      },
    );
    if (retrievedIds.isNotEmpty) {
      await memoryStore.recordRetrieval(retrievedIds);
      _memories = memoryStore.load();
    }
    await _appendMessage(
      JuneChatMessage(
        fromUser: false,
        text: outcome.reply,
        atMs: _nowFn().millisecondsSinceEpoch,
        sourceTag: 'ai',
      ),
    );
    _speakSafe(outcome.reply, lang);
    return outcome.reply;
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

      // Capability gate: a pending confirmation must re-verify that an
      // authenticated controller is available before executing anything.
      // (The board layer re-checks credentials on every call as well.)
      final hw = room;
      if (hw == null || !hardwareAvailable) {
        await _appendMessage(
          JuneChatMessage(
            fromUser: false,
            text: JuneLang.confirmBlockedNoController('en'),
            atMs: _nowFn().millisecondsSinceEpoch,
            sourceTag: 'local',
          ),
        );
        return;
      }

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
        final res = await hw.setTimer(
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
        final res = await hw.setAllRelays(turnOn: true, confirmed: true);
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

  /// Routes NLU actions. Hardware actions require an authenticated Ryvo
  /// controller — without one they are answered with a clear explanation,
  /// never attempted, never reported as done. Memory actions are independent.
  Future<
    ({
      List<String> failed,
      List<String> hardwareConfirmed,
      bool memSecretBlocked,
      String? memoryReply,
    })
  >
  _executeActions(
    List<JuneAction> actions,
    String lang,
  ) async {
    final failed = <String>[];
    final hardwareConfirmed = <String>[];
    var secretBlocked = false;
    String? memoryReply;
    for (final a in actions) {
      if (_hardwareActionTypes.contains(a.type)) {
        final outcome = await _executeHardwareAction(a, lang);
        if (outcome.error != null) {
          failed.add(outcome.error!);
        } else if (outcome.confirmedText != null) {
          hardwareConfirmed.add(outcome.confirmedText!);
        }
        continue;
      }
      switch (a.type) {
        case 'memory_add':
          final res = await memoryStore.rememberExplicit(a.text);
          if (res.ok) {
            _memories = res.list;
            if (res.conflicts.isNotEmpty) {
              memoryReply =
                  'Saved "${res.text}", though it conflicts with an earlier memory: '
                  '"${res.conflicts.first.text}". Both are kept so you can review them in Settings.';
            }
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
        case 'memory_correct':
          final res = await memoryStore.correctMemory(
            query: a.name,
            newContent: a.text ?? '',
          );
          if (res.ok) {
            _memories = res.list;
            memoryReply =
                'Updated my memory from "${res.superseded?.text ?? ''}" to "${res.text}".';
          } else if (res.reason == 'secret') {
            secretBlocked = true;
            failed.add(JuneLang.secretRefusal(lang));
          } else if (res.reason == 'ambiguous') {
            failed.add(
              'More than one memory matches "${a.name}". Edit the right one in Settings.',
            );
          } else {
            failed.add("I couldn't find a memory about ${a.name} to correct.");
          }
        case 'memory_recall_subject':
          final subject = a.text ?? '';
          final recall = memoryStore.recall(subject, maxResults: 5);
          if (!recall.isEmpty) {
            await memoryStore.recordRetrieval(
              recall.combined
                  .map((item) => item.entry.id)
                  .where((id) => id.isNotEmpty)
                  .toList(),
            );
            _memories = memoryStore.load();
          }
          memoryReply = memoryStore.describeRecall(subject);
        case 'memory_review_uncertain':
          final uncertain = memoryStore.loadUncertain();
          if (uncertain.isEmpty) {
            memoryReply = 'No uncertain or conflicting memories need review right now.';
          } else {
            final shown = uncertain
                .take(5)
                .map(
                  (e) =>
                      '${e.text}${e.hasContradiction ? ' (conflict)' : ' (low confidence)'}',
                )
                .join('; ');
            final more = uncertain.length > 5
                ? ' (and ${uncertain.length - 5} more)'
                : '';
            memoryReply =
                'I have ${uncertain.length} uncertain '
                '${uncertain.length == 1 ? 'memory' : 'memories'} to review: '
                '$shown$more. Confirm or edit them in Settings.';
          }
      }
    }
    return (
      failed: failed,
      hardwareConfirmed: hardwareConfirmed,
      memSecretBlocked: secretBlocked,
      memoryReply: memoryReply,
    );
  }

  /// True when cached [RoomState] is disconnected or older than `sseStaleAfter`.
  bool _isRoomStateStale(RoomState rs) {
    if (rs.connStatus == LiveConnStatus.offline ||
        rs.connStatus == LiveConnStatus.reconnecting) {
      return true;
    }
    final ls = rs.lastSeen;
    if (ls != null &&
        _nowFn().difference(ls) > RyvoConstants.sseStaleAfter) {
      return true;
    }
    return false;
  }

  /// Clarifies unreachable/timeout/disconnected failures so ESP32 errors
  /// always explain plainly that the command could not be executed.
  String _formatHardwareError(String raw, {required String fallback}) {
    final msg = raw.trim().isEmpty ? fallback : raw.trim();
    final lower = msg.toLowerCase();
    final conn = room?.state.connStatus;
    final connDown =
        conn == LiveConnStatus.offline || conn == LiveConnStatus.reconnecting;
    if (connDown ||
        lower.contains('network error') ||
        lower.contains('timed out') ||
        lower.contains('unreachable') ||
        lower.contains('could not reach') ||
        lower.contains('http 502') ||
        lower.contains('http 503') ||
        lower.contains('http 504')) {
      return 'Could not execute that command because the ESP32 appears disconnected or unreachable. $msg';
    }
    return msg;
  }

  /// Executes one hardware action strictly through the authenticated,
  /// board-confirmed `RyvoRoomController` layer. Returns `{error, confirmedText}`
  /// — never reports success until the controller confirms readback.
  Future<({String? error, String? confirmedText})> _executeHardwareAction(
    JuneAction a,
    String lang,
  ) async {
    final hw = room;
    // Capability gate: June runs independently; room control does not.
    if (hw == null || !hardwareAvailable) {
      return (error: JuneLang.noController(lang), confirmedText: null);
    }
    final stale = _isRoomStateStale(hw.state);
    switch (a.type) {
      case 'switch':
        final idx = a.idx!;
        final cur = hw.state.relays[idx];
        ActionResult r;
        if (a.actionStr == 'toggle') {
          r = await hw.toggleRelay(idx);
        } else {
          final wantOn = a.actionStr == 'turn_on';
          if (!stale && cur == wantOn) {
            r = const ActionResult(ok: true);
          } else {
            r = await hw.setRelay(idx, turnOn: wantOn);
          }
        }
        if (!r.ok) {
          return (
            error: _formatHardwareError(
              r.message ?? '',
              fallback: 'Could not update switch.',
            ),
            confirmedText: null,
          );
        }
        return (error: null, confirmedText: null);
      case 'all_switches':
        ActionResult r;
        if (a.actionStr == 'turn_on') {
          // Only reachable after explicit confirmation flow.
          r = await hw.setAllRelays(turnOn: true, confirmed: true);
        } else {
          r = await hw.setAllRelays(turnOn: false);
        }
        return r.ok
            ? (error: null, confirmedText: null)
            : (
                error: _formatHardwareError(
                  r.message ?? '',
                  fallback: 'Could not turn all switches.',
                ),
                confirmedText: null,
              );
      case 'auto_mode':
        final cur = hw.state.autoMode;
        ActionResult r;
        if (a.actionStr == 'toggle') {
          r = await hw.toggleAutoMode();
        } else {
          final wantOn = a.actionStr == 'turn_on';
          if (!stale && cur == wantOn) {
            r = const ActionResult(ok: true);
          } else {
            r = await hw.setAutoMode(on: wantOn);
          }
        }
        return r.ok
            ? (error: null, confirmedText: null)
            : (
                error: _formatHardwareError(
                  r.message ?? '',
                  fallback: 'Could not change Auto Mode.',
                ),
                confirmedText: null,
              );
      case 'timer_set':
        final r = await hw.setTimer(
          target: a.target!,
          turnOn: a.actInt == 1,
          seconds: a.seconds!,
          confirmed: a.target == 9 && a.actInt == 1,
        );
        return r.ok
            ? (error: null, confirmedText: null)
            : (
                error: _formatHardwareError(
                  r.message ?? '',
                  fallback: 'Could not set timer.',
                ),
                confirmedText: null,
              );
      case 'timer_cancel':
        final r = await hw.cancelTimer(a.target!);
        return r.ok
            ? (error: null, confirmedText: null)
            : (
                error: _formatHardwareError(
                  r.message ?? '',
                  fallback: 'Could not cancel timer.',
                ),
                confirmedText: null,
              );
      case 'timer_cancel_all':
        final r = await hw.cancelAllTimers();
        return r.ok
            ? (error: null, confirmedText: null)
            : (
                error: _formatHardwareError(
                  r.message ?? '',
                  fallback: 'Could not cancel timers.',
                ),
                confirmedText: null,
              );
      case 'routine_save':
        final r = await hw.saveRoutine(
          slot: a.slot!,
          name: a.name!,
          steps: a.steps!,
          time: a.time,
          daysMask: a.days,
        );
        return r.ok
            ? (error: null, confirmedText: null)
            : (
                error: _formatHardwareError(
                  r.message ?? '',
                  fallback: 'Could not save routine.',
                ),
                confirmedText: null,
              );
      case 'routine_delete':
        final r = await hw.deleteRoutine(a.slot!);
        return r.ok
            ? (error: null, confirmedText: null)
            : (
                error: _formatHardwareError(
                  r.message ?? '',
                  fallback: 'Could not delete routine.',
                ),
                confirmedText: null,
              );
      case 'routine_run':
        final r = await hw.runRoutine(a.slot!);
        return r.ok
            ? (error: null, confirmedText: null)
            : (
                error: _formatHardwareError(
                  r.message ?? '',
                  fallback: 'Could not start routine.',
                ),
                confirmedText: null,
              );
      case 'routine_stop':
        final r = await hw.stopRoutines();
        return r.ok
            ? (error: null, confirmedText: null)
            : (
                error: _formatHardwareError(
                  r.message ?? '',
                  fallback: 'Could not stop routine.',
                ),
                confirmedText: null,
              );
      case 'relay_led_sync':
        final wantOn = a.flag == true;
        final r = await hw.setRelayLedSync(on: wantOn);
        if (!r.ok) {
          return (
            error: _formatHardwareError(
              r.message ?? '',
              fallback: 'Could not update Relay LED Sync.',
            ),
            confirmedText: null,
          );
        }
        final actual = hw.state.relayLed?.sync;
        if (actual != wantOn) {
          return (
            error: 'Board did not confirm Relay LED Sync ${wantOn ? 'ON' : 'OFF'}.',
            confirmedText: null,
          );
        }
        return (
          error: null,
          confirmedText: 'LED synchronisation is ${actual! ? 'on' : 'off'}',
        );
      case 'relay_led_brightness':
        final want = a.value!;
        final r = await hw.setRelayLedBrightness(want);
        if (!r.ok) {
          return (
            error: _formatHardwareError(
              r.message ?? '',
              fallback: 'Could not update LED brightness.',
            ),
            confirmedText: null,
          );
        }
        final actual = hw.state.relayLed?.brightness;
        if (actual != want) {
          return (
            error: 'Board did not confirm LED brightness = $want%.',
            confirmedText: null,
          );
        }
        return (error: null, confirmedText: 'LED brightness is $actual%');
      case 'relay_led_map':
        final want = a.value!;
        final r = await hw.setRelayLedMap(want);
        if (!r.ok) {
          return (
            error: _formatHardwareError(
              r.message ?? '',
              fallback: 'Could not update Relay LED Map.',
            ),
            confirmedText: null,
          );
        }
        final actual = hw.state.relayLed?.mapMask;
        if (actual != want) {
          return (
            error: 'Board did not confirm Relay LED Map = $want.',
            confirmedText: null,
          );
        }
        return (error: null, confirmedText: 'LED map mask is $actual');
      case 'relay_led_enabled':
        final ch = a.idx!;
        final want = a.flag == true;
        final r = await hw.setRelayLedEnabled(ch, enabled: want);
        if (!r.ok) {
          return (
            error: _formatHardwareError(
              r.message ?? '',
              fallback: 'Could not update LED mapping for Relay ${ch + 1}.',
            ),
            confirmedText: null,
          );
        }
        final led = hw.state.relayLed;
        if (led?.mapMask == null || led!.mapped(ch) != want) {
          return (
            error:
                'Board did not confirm LED mapping ${want ? 'enabled' : 'disabled'} for Relay ${ch + 1}.',
            confirmedText: null,
          );
        }
        final label = ch < hw.state.names.length
            ? 'Relay ${ch + 1} (${hw.state.names[ch]})'
            : 'Relay ${ch + 1}';
        return (
          error: null,
          confirmedText:
              '$label LED mapping is ${want ? 'enabled' : 'disabled'} (mask ${led.mapMask})',
        );
      case 'relay_led_color':
        final ch = a.idx!;
        final isOn = a.flag != false;
        final rgb = a.value!;
        final r = await hw.setRelayLedColor(ch, on: isOn, rgb: rgb);
        if (!r.ok) {
          return (
            error: _formatHardwareError(
              r.message ?? '',
              fallback:
                  'Could not update Relay ${ch + 1} LED ${isOn ? 'ON' : 'OFF'} colour.',
            ),
            confirmedText: null,
          );
        }
        final led = hw.state.relayLed;
        final actual = isOn ? led?.onColors[ch] : led?.offColors[ch];
        if (actual != rgb) {
          return (
            error:
                'Board did not confirm Relay ${ch + 1} LED ${isOn ? 'ON' : 'OFF'} colour.',
            confirmedText: null,
          );
        }
        final label = ch < hw.state.names.length
            ? 'Relay ${ch + 1} (${hw.state.names[ch]})'
            : 'Relay ${ch + 1}';
        return (
          error: null,
          confirmedText:
              '$label LED ${isOn ? 'ON' : 'OFF'} colour is ${JuneNlu.formatLedColor(actual)}',
        );
    }
    return (error: 'Action not supported.', confirmedText: null);
  }

  Future<Map<String, dynamic>> _executeGeminiTool(GeminiToolCall call) async {
    // Defense in depth: Gemini never receives hardware tools without a
    // controller, and any tool call is refused before touching hardware.
    final hw = room;
    if (hw == null || !hardwareAvailable) {
      return <String, dynamic>{
        'ok': false,
        'error': 'No Ryvo controller is connected.',
      };
    }
    final rs = hw.state;
    final stale = _isRoomStateStale(rs);
    switch (call.name) {
      case 'set_switch':
        final ch = call.args['channel'] as int;
        final wantOn = call.args['state'] == 'on';
        final r = await hw.setRelay(ch - 1, turnOn: wantOn);
        return r.ok
            ? <String, dynamic>{
                'ok': true,
                'channel': ch,
                'name': rs.names[ch - 1],
                'state': hw.state.relays[ch - 1] == true ? 'on' : 'off',
              }
            : <String, dynamic>{
                'ok': false,
                'error': _formatHardwareError(
                  r.message ?? '',
                  fallback: 'Command failed.',
                ),
              };
      case 'all_off':
        final r = await hw.setAllRelays(turnOn: false);
        return r.ok
            ? <String, dynamic>{'ok': true, 'all_switches': 'off'}
            : <String, dynamic>{
                'ok': false,
                'error': _formatHardwareError(
                  r.message ?? '',
                  fallback: 'All off failed.',
                ),
              };
      case 'get_status':
        final led = rs.relayLed;
        final bmeFreshOk = rs.bmeConnected == true && !stale;
        final tempStatus = rs.bmeConnected == false
            ? 'not_connected'
            : (stale
                  ? 'stale'
                  : (rs.temp == null ? 'unknown' : 'ok'));
        final humStatus = rs.bmeConnected == false
            ? 'not_connected'
            : (stale
                  ? 'stale'
                  : (rs.hum == null ? 'unknown' : 'ok'));
        final pressStatus = rs.bmeConnected == false
            ? 'not_connected'
            : (stale
                  ? 'stale'
                  : (rs.press == null ? 'unknown' : 'ok'));
        final motionStatus = stale
            ? 'stale'
            : (rs.motion == null ? 'unknown' : 'ok');
        final run = rs.routineStatus;
        return <String, dynamic>{
          'ok': true,
          'connection': <String, dynamic>{
            'status': rs.connStatus.name,
            'stale': stale,
            'last_seen_ms': rs.lastSeen?.millisecondsSinceEpoch,
          },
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
          'auto_mode_config': <String, dynamic>{
            'fan_temp_threshold_c': rs.fanThresh,
            'fan_off_threshold_c': rs.fanThresh != null
                ? rs.fanThresh! - 1.5
                : null,
            'motion_light_timeout_s': rs.motionTimeout,
          },
          'sensors': <String, dynamic>{
            'bme280': rs.bmeConnected == true
                ? 'connected'
                : (rs.bmeConnected == false ? 'not connected' : 'unknown'),
            'mcp23017': rs.mcpConnected == true
                ? 'connected'
                : (rs.mcpConnected == false ? 'not connected' : 'unknown'),
            'temperature_c': bmeFreshOk ? rs.temp : null,
            'temperature_status': tempStatus,
            'humidity_pct': bmeFreshOk ? rs.hum : null,
            'humidity_status': humStatus,
            'pressure_hpa': bmeFreshOk ? rs.press : null,
            'pressure_status': pressStatus,
            'motion': !stale ? rs.motion : null,
            'motion_status': motionStatus,
            'mq2_voltage_v': !stale ? rs.mq2 : null,
            'mq2_note':
                'uncalibrated indicator only, not a safety alarm, controls nothing',
            'wifi_rssi_dbm': !stale ? rs.rssi : null,
          },
          'relay_led': led == null
              ? null
              : <String, dynamic>{
                  'sync': led.sync,
                  'brightness': led.brightness,
                  'map_mask': led.mapMask,
                  'channels': List<Map<String, dynamic>>.generate(
                    RyvoConstants.switchCount,
                    (i) => <String, dynamic>{
                      'channel': i + 1,
                      'mapped': led.mapMask != null ? led.mapped(i) : null,
                      'on_rgb': led.onColors[i],
                      'on_color': JuneNlu.formatLedColor(led.onColors[i]),
                      'off_rgb': led.offColors[i],
                      'off_color': JuneNlu.formatLedColor(led.offColors[i]),
                    },
                  ),
                },
          'routines': <String, dynamic>{
            'count': rs.routines.whereType<RoutineDef>().length,
            'running': run?.runningSlot != null
                ? <String, dynamic>{
                    'slot': run!.runningSlot,
                    'name': run.runningName,
                  }
                : null,
            'queued': run?.queuedCount ?? 0,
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
        final r = await hw.setTimer(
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
                'error': _formatHardwareError(
                  r.message ?? '',
                  fallback: 'Timer failed.',
                ),
              };
      case 'cancel_timer':
        final target = call.args['target'] as int;
        final r = target == 9
            ? await hw.cancelAllTimers()
            : await hw.cancelTimer(target);
        return r.ok
            ? <String, dynamic>{'ok': true, 'target': target, 'cancelled': true}
            : <String, dynamic>{
                'ok': false,
                'error': _formatHardwareError(
                  r.message ?? '',
                  fallback: 'Cancel timer failed.',
                ),
              };
      case 'set_relay_led_sync':
        final on = call.args['on'] as bool;
        final r = await hw.setRelayLedSync(on: on);
        if (!r.ok) {
          return <String, dynamic>{
            'ok': false,
            'error': _formatHardwareError(
              r.message ?? '',
              fallback: 'Could not update Relay LED Sync.',
            ),
          };
        }
        return <String, dynamic>{
          'ok': true,
          'sync': hw.state.relayLed?.sync,
        };
      case 'set_relay_led_brightness':
        final br = call.args['brightness'] as int;
        final r = await hw.setRelayLedBrightness(br);
        if (!r.ok) {
          return <String, dynamic>{
            'ok': false,
            'error': _formatHardwareError(
              r.message ?? '',
              fallback: 'Could not update Relay LED Brightness.',
            ),
          };
        }
        return <String, dynamic>{
          'ok': true,
          'brightness': hw.state.relayLed?.brightness,
        };
      case 'set_relay_led_map':
        final mask = call.args['mask'] as int;
        final r = await hw.setRelayLedMap(mask);
        if (!r.ok) {
          return <String, dynamic>{
            'ok': false,
            'error': _formatHardwareError(
              r.message ?? '',
              fallback: 'Could not update Relay LED Map.',
            ),
          };
        }
        return <String, dynamic>{
          'ok': true,
          'map_mask': hw.state.relayLed?.mapMask,
        };
      case 'set_relay_led_enabled':
        final ch = call.args['channel'] as int;
        final enabled = call.args['enabled'] as bool;
        final r = await hw.setRelayLedEnabled(ch - 1, enabled: enabled);
        if (!r.ok) {
          return <String, dynamic>{
            'ok': false,
            'error': _formatHardwareError(
              r.message ?? '',
              fallback: 'Could not update Relay LED mapping.',
            ),
          };
        }
        final led = hw.state.relayLed;
        return <String, dynamic>{
          'ok': true,
          'channel': ch,
          'enabled': led?.mapMask != null ? led!.mapped(ch - 1) : null,
          'map_mask': led?.mapMask,
        };
      case 'set_relay_led_color':
        final ch = call.args['channel'] as int;
        final isOn = call.args['state'] == 'on';
        final rgb = call.args['rgb'] as int;
        final r = await hw.setRelayLedColor(ch - 1, on: isOn, rgb: rgb);
        if (!r.ok) {
          return <String, dynamic>{
            'ok': false,
            'error': _formatHardwareError(
              r.message ?? '',
              fallback: 'Could not update Relay LED colour.',
            ),
          };
        }
        final led = hw.state.relayLed;
        final actual = isOn ? led?.onColors[ch - 1] : led?.offColors[ch - 1];
        return <String, dynamic>{
          'ok': true,
          'channel': ch,
          'state': isOn ? 'on' : 'off',
          'rgb': actual,
          'color': JuneNlu.formatLedColor(actual),
        };
      default:
        return const <String, dynamic>{'ok': false, 'error': 'Tool not allowed.'};
    }
  }

  /// Starts offline sherpa-onnx push-to-talk capture (interrupting any active
  /// speech first). Never uses Google speech recognition.
  /// If the selected language's speech model isn't downloaded yet, transitions
  /// to [JuneSttUiState.modelMissing] so the UI prompts to download it.
  Future<void> startPushToTalk() async {
    if (_listening || _transcribing || _busy) return;
    await stopAllVoice();
    final lang = _offlineVoicePrefs.sttLang;
    final offStt = offlineStt;
    final spec = OfflineModelManifest.sttForLang(lang);
    if (offStt == null) {
      _sttUiState = JuneSttUiState.error;
      _sttError = 'Offline speech recognition is unavailable on this screen.';
      if (!_disposed) notifyListeners();
      return;
    }
    if (!offStt.canTranscribe(lang)) {
      _sttUiState = JuneSttUiState.modelMissing;
      _sttError =
          'Download ${spec?.displayName ?? lang.toUpperCase()} speech model to use push-to-talk offline.';
      if (!_disposed) notifyListeners();
      return;
    }
    final started = await offStt.startRecording();
    if (!started.ok) {
      _sttUiState = JuneSttUiState.error;
      _micPermissionDenied = started.permissionDenied;
      _sttError = started.error.isNotEmpty
          ? started.error
          : 'Could not start microphone recording.';
      if (!_disposed) notifyListeners();
      return;
    }
    _listening = true;
    _micPermissionDenied = false;
    _lastHeardTranscript = '';
    _sttUiState = JuneSttUiState.listening;
    _sttError = '';
    _startMicPolling();
    if (!_disposed) notifyListeners();
  }

  /// Stops push-to-talk capture, transcribes locally with sherpa-onnx, and
  /// routes the text through [send] so all switch confirmations apply.
  Future<void> stopPushToTalk() async {
    if (!_listening) return;
    final offStt = offlineStt;
    final lang = _offlineVoicePrefs.sttLang;
    _listening = false;
    _stopMicPolling();
    if (offStt == null) {
      _sttUiState = JuneSttUiState.error;
      _sttError = 'Offline speech recognition is unavailable.';
      if (!_disposed) notifyListeners();
      return;
    }
    _transcribing = true;
    _sttUiState = JuneSttUiState.transcribing;
    _sttError = '';
    if (!_disposed) notifyListeners();
    try {
      final res = await offStt.stopAndTranscribe(lang);
      _transcribing = false;
      final spoken = res.text?.trim() ?? '';
      if (spoken.isEmpty) {
        _sttUiState = JuneSttUiState.error;
        _sttError = res.error.isNotEmpty
            ? res.error
            : "Didn't catch any speech. Hold the mic while speaking.";
        if (!_disposed) notifyListeners();
        return;
      }
      _sttUiState = JuneSttUiState.idle;
      _sttError = '';
      _lastHeardTranscript = spoken;
      if (!_disposed) notifyListeners();
      await send(spoken);
      _lastHeardTranscript = '';
      if (!_disposed) notifyListeners();
    } catch (e) {
      _transcribing = false;
      _lastHeardTranscript = '';
      _sttUiState = JuneSttUiState.error;
      _sttError = 'Offline transcription failed: $e';
      if (!_disposed) notifyListeners();
    }
  }

  /// Cancels an active push-to-talk recording without sending anything.
  Future<void> cancelPushToTalk() async {
    _listening = false;
    _stopMicPolling();
    _micPermissionDenied = false;
    _lastHeardTranscript = '';
    _sttUiState = JuneSttUiState.idle;
    _sttError = '';
    await offlineStt?.cancel();
    if (!_disposed) notifyListeners();
  }

  void dismissSttError() {
    if (_sttUiState == JuneSttUiState.idle && _sttError.isEmpty) return;
    _sttUiState = JuneSttUiState.idle;
    _sttError = '';
    _micPermissionDenied = false;
    if (!_disposed) notifyListeners();
  }

  Future<bool> downloadMissingSttModel() async {
    final models = offlineModels;
    final spec = currentSttSpec;
    if (models == null || spec == null) return false;
    final ok = await models.downloadAndInstall(spec);
    if (ok) {
      _sttUiState = JuneSttUiState.idle;
      _sttError = '';
    } else {
      final st = models.statusOf(spec.id);
      if (st.state == OfflineModelState.error && st.error.isNotEmpty) {
        _sttUiState = JuneSttUiState.error;
        _sttError = st.error;
      }
    }
    if (!_disposed) notifyListeners();
    return ok;
  }

  Future<MemoryOpResult> addMemory(String text) async {
    final res = await memoryStore.rememberExplicit(text);
    if (res.ok) {
      _memories = res.list;
      notifyListeners();
    }
    return res;
  }

  Future<MemoryOpResult> rememberThis(
    String text, {
    JuneMemoryCategory? category,
  }) async {
    final res = await memoryStore.rememberExplicit(text, category: category);
    if (res.ok) {
      _memories = res.list;
      if (!_disposed) notifyListeners();
    }
    return res;
  }

  Future<MemoryOpResult> forgetMemoryByQuery(String query) async {
    final res = await memoryStore.forgetByQuery(query);
    if (res.ok) {
      _memories = res.list;
      if (!_disposed) notifyListeners();
    }
    return res;
  }

  Future<MemoryOpResult> correctMemory({
    String? id,
    String? query,
    required String newContent,
  }) async {
    final res = await memoryStore.correctMemory(
      id: id,
      query: query,
      newContent: newContent,
    );
    if (res.ok) {
      _memories = res.list;
      if (!_disposed) notifyListeners();
    }
    return res;
  }

  Future<MemoryOpResult> confirmMemory(
    String id, {
    bool supersedeConflicts = false,
  }) async {
    final res = await memoryStore.confirmMemory(
      id,
      supersedeConflicts: supersedeConflicts,
    );
    if (res.ok) {
      _memories = res.list;
      if (!_disposed) notifyListeners();
    }
    return res;
  }

  Future<MemoryOpResult> restoreArchivedMemory(String id) async {
    final res = await memoryStore.restoreArchived(id);
    if (res.ok) {
      _memories = res.list;
      if (!_disposed) notifyListeners();
    }
    return res;
  }

  Future<JuneMemoryRecallResult> recallAbout(
    String subject, {
    int maxResults = 5,
  }) async {
    final res = memoryStore.recall(subject, maxResults: maxResults);
    if (!res.isEmpty) {
      await memoryStore.recordRetrieval(
        res.combined
            .map((i) => i.entry.id)
            .where((id) => id.isNotEmpty)
            .toList(),
      );
      _memories = memoryStore.load();
      if (!_disposed) notifyListeners();
    }
    return res;
  }

  Future<String> describeRecallAbout(String subject) async {
    await recallAbout(subject);
    return memoryStore.describeRecall(subject);
  }

  Future<void> deleteMemory(int index) async {
    final res = await memoryStore.removeAt(index);
    if (res.ok) {
      _memories = res.list;
      if (!_disposed) notifyListeners();
    }
  }

  Future<MemoryOpResult> deleteMemoryById(String id) async {
    final res = await memoryStore.removeById(id);
    if (res.ok) {
      _memories = res.list;
      if (!_disposed) notifyListeners();
    }
    return res;
  }

  Future<MemoryOpResult> deleteMemoriesByIds(Set<String> ids) async {
    final res = await memoryStore.removeByIds(ids);
    if (res.ok) {
      _memories = res.list;
      if (!_disposed) notifyListeners();
    }
    return res;
  }

  Future<JuneMemoryLifecycleReport> runMemoryMaintenance() async {
    final report = await memoryStore.runLifecycleMaintenance();
    _memories = memoryStore.load();
    if (!_disposed) notifyListeners();
    return report;
  }

  Future<JuneMemoryLifecycleReport> consolidateMemoriesWithAi() async {
    final report = await memoryStore.consolidateWithAi();
    _memories = memoryStore.load();
    if (!_disposed) notifyListeners();
    return report;
  }

  Future<JuneMemoryFormationResult> extractMemoriesWithAi(String text) async {
    final res = await memoryStore.extractWithAi(text);
    if (res.changed) {
      _memories = memoryStore.load();
      if (!_disposed) notifyListeners();
    }
    return res;
  }

  Future<void> clearMemories() async {
    await memoryStore.clear();
    _memories = const <JuneMemoryEntry>[];
    if (!_disposed) notifyListeners();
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
    if (!_disposed) notifyListeners();
  }

  void _loadOfflineVoicePrefs() {
    final raw = prefs.getOfflineVoicePrefsJson();
    if (raw != null && raw.isNotEmpty) {
      try {
        _offlineVoicePrefs = OfflineVoicePrefs.fromJson(jsonDecode(raw));
      } catch (_) {}
    }
    _refreshTtsStatusNote();
  }

  void _refreshTtsStatusNote() {
    final readyLangs = <String>[
      if (hasOfflineTtsFor('en')) 'EN',
      if (hasOfflineTtsFor('hi')) 'HI',
      if (hasOfflineTtsFor('bn')) 'BN',
    ];
    if (_offlineVoicePrefs.enabled && readyLangs.isNotEmpty) {
      _ttsStatusNote =
          'Offline voice ready (${readyLangs.join(', ')}) · phone fallback';
    } else if (voice.isSupported && !voice.hasFemaleVoiceFor('en-IN')) {
      _ttsStatusNote = 'Phone voice (no verified female voice)';
    } else {
      _ttsStatusNote = 'Phone voice (fallback)';
    }
  }

  Future<void> setOfflineVoicePrefs(OfflineVoicePrefs next) async {
    _offlineVoicePrefs = next;
    await prefs.setOfflineVoicePrefsJson(jsonEncode(next.toJson()));
    if (_sttUiState == JuneSttUiState.modelMissing ||
        _sttUiState == JuneSttUiState.error) {
      _sttUiState = JuneSttUiState.idle;
      _sttError = '';
    }
    _refreshTtsStatusNote();
    if (!_disposed) notifyListeners();
  }

  Future<void> previewOfflineVoice(String lang) async {
    final sample = switch (lang) {
      'hi' => 'नमस्ते, मैं जून हूँ। जब भी ज़रूरत हो, मुझे बताइए।',
      'bn' => 'নমস্কার, আমি জুন। যখন দরকার হবে, আমাকে বলুন।',
      _ => RyvoVoice.previewText,
    };
    await stopAllVoice();
    final gen = _speakGen;
    _previewingVoice = true;
    notifyListeners();
    try {
      final tag = lang == 'hi' ? 'hi-IN' : (lang == 'bn' ? 'bn-IN' : 'en-IN');
      final offTts = offlineTts;
      var ok = false;
      if (_offlineVoicePrefs.enabled &&
          offTts != null &&
          offTts.canSpeak(lang)) {
        ok = await offTts.speak(
          text: sample,
          lang: lang,
          speed: voice.voicePrefs.rate.clamp(0.7, 1.4),
        );
      }
      if (!ok && gen == _speakGen && !_disposed) {
        await voice.speak(sample, force: true, langTag: tag);
      }
    } finally {
      _previewingVoice = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Stops active speech playback and cancels any ongoing recording/mic polling
  /// when the app enters the background.
  Future<void> handleAppPaused() async {
    if (_disposed) return;
    if (_listening) {
      await cancelPushToTalk();
    } else {
      _stopMicPolling();
    }
    await stopAllVoice();
  }

  Future<void> stopAllVoice() async {
    _speakGen++;
    final wasSpeaking = _speaking || _previewingVoice;
    _speaking = false;
    _previewingVoice = false;
    await offlineTts?.stop();
    await voice.stop();
    if (wasSpeaking && !_disposed) notifyListeners();
  }

  void _speakSafe(String text, String lang) {
    if (voice.voicePrefs.muted) return;
    final clean = RyvoVoice.sanitizeForSpeech(text);
    if (clean.isEmpty) return;
    final gen = ++_speakGen;
    final tag = lang == 'hi' ? 'hi-IN' : (lang == 'bn' ? 'bn-IN' : 'en-IN');
    final offTts = offlineTts;
    if (_offlineVoicePrefs.enabled && offTts != null && offTts.canSpeak(lang)) {
      _ttsStatusNote = 'Offline voice (${lang.toUpperCase()})';
      _speaking = true;
      if (!_disposed) notifyListeners();
      unawaited(() async {
        await voice.stop();
        if (gen != _speakGen || _disposed) return;
        final ok = await offTts.speak(
          text: clean,
          lang: lang,
          speed: voice.voicePrefs.rate.clamp(0.7, 1.4),
        );
        // Only fall back to the phone voice if offline synthesis failed and
        // was NOT interrupted by the user.
        if (!ok && gen == _speakGen && !_disposed && !voice.voicePrefs.muted) {
          _ttsStatusNote = 'Phone voice (fallback)';
          await voice.speak(text, langTag: tag);
        }
        if (gen == _speakGen) {
          _speaking = false;
          if (!_disposed) notifyListeners();
        }
      }());
      return;
    }
    _ttsStatusNote = 'Phone voice (fallback)';
    _speaking = true;
    if (!_disposed) notifyListeners();
    unawaited(() async {
      await voice.speak(text, langTag: tag);
      if (gen == _speakGen) {
        _speaking = false;
        if (!_disposed) notifyListeners();
      }
    }());
  }

  @override
  void dispose() {
    _disposed = true;
    _speakGen++;
    _stopMicPolling();
    micMeter.dispose();
    identity.removeListener(_onIdentityChanged);
    offlineModels?.removeListener(_onOfflineModelsChanged);
    offlineTts?.stop();
    offlineTts?.dispose();
    offlineStt?.cancel();
    voice.stop();
    gemini.close();
    super.dispose();
  }
}
