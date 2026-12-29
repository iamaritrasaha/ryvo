import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/june_conversation.dart';
import 'package:ryvo/june/june_identity.dart';
import 'package:ryvo/june/june_identity_manager.dart';
import 'package:ryvo/june/june_lang.dart';
import 'package:ryvo/june/june_nlu.dart';
import 'package:ryvo/june/june_reasoning.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecrets implements SecretStore {
  String? password = 'good-pass';
  String? geminiKey;
  String? pairKey;

  @override
  Future<void> deleteGeminiKey() async => geminiKey = null;
  @override
  Future<void> deletePairKeyHex() async => pairKey = null;
  @override
  Future<void> deleteLegacyJunePrincipalPasscode() async {}
  @override
  Future<void> deletePassword() async => password = null;
  @override
  Future<String?> readGeminiKey() async => geminiKey;
  @override
  Future<String?> readPairKeyHex() async => pairKey;
  @override
  Future<String?> readPassword() async => password;
  @override
  Future<void> writeGeminiKey(String apiKey) async => geminiKey = apiKey;
  @override
  Future<void> writePairKeyHex(String k) async => pairKey = k;
  @override
  Future<void> writePassword(String pw) async => password = pw;
}

class _FakeDiscovery implements RyvoDiscoveryService {
  final _d = StreamController<List<DiscoveredDevice>>.broadcast();
  final _e = StreamController<String>.broadcast();
  @override
  Stream<List<DiscoveredDevice>> get devicesStream => _d.stream;
  @override
  Stream<String> get errorsStream => _e.stream;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  void dispose() {
    _d.close();
    _e.close();
  }
}

class _FakeSse implements RyvoEventStream {
  final _e = StreamController<SseEvent>.broadcast();
  final _u = StreamController<void>.broadcast();
  final _disc = StreamController<void>.broadcast();
  @override
  Stream<SseEvent> get events => _e.stream;
  @override
  Stream<void> get onUnauthorized => _u.stream;
  @override
  Stream<void> get onDisconnected => _disc.stream;
  @override
  void connect({
    required String baseUrl,
    required String username,
    required String password,
  }) {}
  @override
  void disconnect() {}
  @override
  void kick() {}
  @override
  void dispose() {
    _e.close();
    _u.close();
    _disc.close();
  }
}

Map<String, dynamic> _geminiTextBody(String text) => <String, dynamic>{
  'candidates': <Map<String, dynamic>>[
    <String, dynamic>{
      'content': <String, dynamic>{
        'parts': <Map<String, dynamic>>[
          <String, dynamic>{'text': text},
        ],
      },
    },
  ],
};

JuneController _makeJune(
  RyvoPrefs prefs,
  _MemSecrets secrets, {
  http.Client? geminiHttp,
  RyvoRoomController? room,
  JuneIdentityManager? identity,
  DateTime Function()? nowFn,
}) {
  return JuneController(
    prefs: prefs,
    room: room,
    identity: identity,
    memoryStore: JuneMemoryStore(prefs),
    voice: RyvoVoice(prefs),
    gemini: RyvoGeminiClient(
      prefs: prefs,
      secrets: secrets,
      httpClient: geminiHttp,
    ),
    nowFn: nowFn,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Contextual follow-ups & multi-turn continuity', () {
    test('Multi-turn topic stack resolves current, ordinal, and earlier references', () {
      final ctx = JuneConvoContext();
      expect(ctx.resolveReference('what about it?').resolved, isFalse);

      ctx.rememberTopic('BME280 temperature sensors');
      ctx.rememberTopic('LED strip diffusers');

      final rCurrent = ctx.resolveReference('tell me more');
      expect(rCurrent.resolved, isTrue);
      expect(rCurrent.referent, 'LED strip diffusers');
      expect(rCurrent.relation, 'topic');

      final rOrdinal = ctx.resolveReference('which one is cheaper?');
      expect(rOrdinal.resolved, isTrue);
      expect(rOrdinal.referent, 'LED strip diffusers');
      expect(rOrdinal.relation, 'ordinal');

      final rEarlier = ctx.resolveReference('what about the earlier one?');
      expect(rEarlier.resolved, isTrue);
      expect(rEarlier.referent, 'BME280 temperature sensors');
      expect(rEarlier.relation, 'earlier_topic');
    });

    test('Follow-up passes resolved referent and conversation history to Gemini', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = RyvoPrefs(await SharedPreferences.getInstance());
      final secrets = _MemSecrets()..geminiKey = 'test-key';
      final bodies = <Map<String, dynamic>>[];

      final june = _makeJune(
        prefs,
        secrets,
        geminiHttp: MockClient((req) async {
          bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode(_geminiTextBody('Clear comparison answer.')),
            200,
          );
        }),
      );
      await june.init();

      await june.send('Tell me about passive cooling methods');
      await june.send('Any downsides?');

      expect(bodies, hasLength(2));
      final sys2 = ((bodies[1]['systemInstruction'] as Map)['parts'] as List)
          .first['text'] as String;
      expect(sys2, contains('passive cooling methods'));
      expect(jsonEncode(bodies[1]['contents']), contains('passive cooling methods'));

      // Topic recall works offline without spending a Gemini call.
      await june.send('what were we talking about');
      expect(bodies, hasLength(2));
      expect(june.messages.last.text.toLowerCase(), contains('passive cooling methods'));
      june.dispose();
    });

    test('Switching identity scope clears turn history, humour state, and topics', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = RyvoPrefs(await SharedPreferences.getInstance());
      final secrets = _MemSecrets();
      final mgr = JuneIdentityManager(secrets);
      await mgr.init();

      final june = _makeJune(prefs, secrets, identity: mgr);
      await june.init();

      await june.send('Tell me about acoustic panels');
      await june.send('what were we talking about');
      expect(june.messages.last.text, contains('acoustic panels'));

      // Switching to guest clears live conversational context completely.
      mgr.lock();
      await june.send('what were we talking about');
      expect(june.messages.last.text, isNot(contains('acoustic panels')));
      june.dispose();
    });
  });

  group('Ambiguous requests & contradiction detection', () {
    test('Follow-up with no live topic asks a crisp clarifying question', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = RyvoPrefs(await SharedPreferences.getInstance());
      final june = _makeJune(prefs, _MemSecrets());
      await june.init();

      await june.send('any downsides?');
      expect(june.messages.last.text, contains('?'));
      june.dispose();
    });

    test('Session contradiction detector notices reversed preferences calmly', () {
      final ctx = JuneConvoContext();
      final t0 = DateTime(2026, 12, 29, 10, 0);

      final first = JuneConvo.detectSessionContradiction(
        'I prefer warm lighting',
        ctx,
        now: t0,
      );
      expect(first, isNull);

      final second = JuneConvo.detectSessionContradiction(
        'Actually I hate warm lighting',
        ctx,
        now: t0.add(const Duration(minutes: 2)),
      );
      expect(second, isNotNull);
      expect(second!.toLowerCase(), contains('i prefer warm lighting'));
      expect(second.toLowerCase(), contains('actually i hate warm lighting'));
    });

    test('Session contradiction reaches Gemini when user reverses a preference', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = RyvoPrefs(await SharedPreferences.getInstance());
      final secrets = _MemSecrets()..geminiKey = 'test-key';
      final bodies = <Map<String, dynamic>>[];

      final june = _makeJune(
        prefs,
        secrets,
        geminiHttp: MockClient((req) async {
          bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode(_geminiTextBody('Got it — cool lighting it is.')),
            200,
          );
        }),
      );
      await june.init();

      await june.send('I like bright white lights');
      await june.send('Actually I dislike bright white lights, explain why');

      expect(bodies, isNotEmpty);
      final sys = ((bodies.last['systemInstruction'] as Map)['parts'] as List)
          .first['text'] as String;
      expect(sys, contains('Contradiction noticed'));
      expect(sys.toLowerCase(), contains('i like bright white lights'));
      june.dispose();
    });
  });

  group('Selective memory retrieval & distinction', () {
    test('Reasoning memory block distinguishes confirmed, uncertain, and contradictory memories', () {
      final nowMs = DateTime(2026, 12, 29, 12, 0).millisecondsSinceEpoch;
      final a = JuneMemoryEntry(
        id: 'm1',
        text: 'study desk faces the north window',
        atMs: nowMs - 86400000 * 5,
        confidence: 0.95,
        status: JuneMemoryStatus.active,
        topics: const <String>['study', 'desk'],
      );
      final b = JuneMemoryEntry(
        id: 'm2',
        text: 'user might move study desk to east wall',
        atMs: nowMs - 86400000,
        confidence: 0.45,
        status: JuneMemoryStatus.uncertain,
        topics: const <String>['study', 'desk'],
      );
      final c1 = JuneMemoryEntry(
        id: 'm3',
        text: 'I prefer cool desk lamps',
        atMs: nowMs - 86400000 * 3,
        confidence: 0.85,
        status: JuneMemoryStatus.active,
        topics: const <String>['desk', 'lamp'],
        relations: <JuneMemoryRelation>[
          JuneMemoryRelation(
            targetId: 'm4',
            type: JuneMemoryRelationType.contradicts,
            strength: 0.9,
            createdAtMs: nowMs,
          ),
        ],
      );
      final c2 = JuneMemoryEntry(
        id: 'm4',
        text: 'I dislike cool desk lamps',
        atMs: nowMs - 3600000,
        confidence: 0.85,
        status: JuneMemoryStatus.active,
        topics: const <String>['desk', 'lamp'],
        relations: <JuneMemoryRelation>[
          JuneMemoryRelation(
            targetId: 'm3',
            type: JuneMemoryRelationType.contradicts,
            strength: 0.9,
            createdAtMs: nowMs,
          ),
        ],
      );
      final unrelated = JuneMemoryEntry(
        id: 'm5',
        text: 'cat food is in the pantry',
        atMs: nowMs - 3600000,
        confidence: 0.95,
        status: JuneMemoryStatus.active,
        topics: const <String>['cat', 'pantry'],
      );

      final ctx = JuneReasoningEngine.retrieveMemoryContext(
        'help me plan my study desk lighting',
        <JuneMemoryEntry>[a, b, c1, c2, unrelated],
        activeIdentityScope: 'principal',
        nowMs: nowMs,
      );
      final block = ctx.toPromptBlock();
      expect(block, contains('Confirmed memories:'));
      expect(block, contains('Uncertain memories'));
      expect(block, contains('Contradictory memories:'));
      expect(block, isNot(contains('cat food')));
    });

    test('Offline general question surfaces only relevant memory, never unrelated ones', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = RyvoPrefs(await SharedPreferences.getInstance());
      final june = _makeJune(prefs, _MemSecrets());
      await june.init();

      await june.send('remember that my spare bulb is warm white');
      await june.send('remember that my bicycle pump is in the garage');

      await june.send('tell me about warm white bulb color temperature');
      final reply = june.messages.last.text;
      expect(reply, contains('spare bulb is warm white'));
      expect(reply, isNot(contains('bicycle pump')));
      june.dispose();
    });

    test('Irrelevant explicit memories are marked as background context in Gemini chat', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = RyvoPrefs(await SharedPreferences.getInstance());
      final secrets = _MemSecrets()..geminiKey = 'test-key';
      final bodies = <Map<String, dynamic>>[];

      final june = _makeJune(
        prefs,
        secrets,
        geminiHttp: MockClient((req) async {
          bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode(_geminiTextBody('A concise astronomy answer.')),
            200,
          );
        }),
      );
      await june.init();

      await june.send('remember that my umbrella is blue');
      await june.send('explain how tides work');

      final sys = ((bodies.last['systemInstruction'] as Map)['parts'] as List)
          .first['text'] as String;
      expect(sys, contains('Background user notes'));
      expect(sys, contains('do NOT bring these up unless genuinely relevant'));
      june.dispose();
    });
  });

  group('Adaptive humour engine', () {
    test('Serious, emergency, sensitive, frustrated, and troubleshooting turns suppress humour', () {
      final ctx = JuneConvoContext()..playfulMomentum = 3;

      for (final msg in <String>[
        'I smell gas in the kitchen',
        'there is smoke coming from the switchboard',
        "I'm feeling really stressed and overwhelmed today",
        'why won\'t this work? so annoying!',
        'troubleshoot why my router keeps dropping',
      ]) {
        final tone = JuneConvo.analyzeTone(msg);
        final intent = JuneConvo.classify(raw: msg, normalized: msg, ctx: ctx);
        final decision = JuneHumourEngine.evaluate(
          raw: msg,
          intent: intent,
          tone: tone.tone,
          seriousness: tone.seriousness,
          ctx: ctx,
          lang: 'en',
        );
        expect(
          decision.allow,
          isFalse,
          reason: '"$msg" must suppress humour (got ${decision.reason})',
        );
        expect(decision.style, JuneHumourStyle.none);
      }
    });

    test('Emergency hazard gives calm safety reply with MQ-2 disclaimer and zero jokes', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = RyvoPrefs(await SharedPreferences.getInstance());
      final june = _makeJune(prefs, _MemSecrets());
      await june.init();

      await june.send('I smell gas in the room');
      final reply = june.messages.last.text;
      expect(reply.toLowerCase(), contains('ventilation'));
      expect(reply.toLowerCase(), contains('uncalibrated indicator'));
      expect(reply.toLowerCase(), contains('never a safety alarm'));
      expect(reply.toLowerCase(), isNot(contains('joke')));

      // Status query about MQ-2 must NOT be misclassified as an emergency.
      final statusIntent = JuneConvo.classify(
        raw: 'check mq2 gas',
        normalized: 'check mq2 gas',
        ctx: JuneConvoContext(),
      );
      expect(statusIntent.kind, isNot(JuneConvoKind.emergency));
      june.dispose();
    });

    test('Playful conversation allows humour and avoids immediate repetition', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = RyvoPrefs(await SharedPreferences.getInstance());
      final june = _makeJune(prefs, _MemSecrets());
      await june.init();

      final jokes = <String>{};
      for (var i = 0; i < 4; i++) {
        await june.send('tell me a joke');
        jokes.add(june.messages.last.text);
      }
      // All 4 jokes from the EN pool are distinct — no back-to-back repeats.
      expect(jokes, hasLength(4));

      // Cooldown blocks unsolicited humour on an ordinary greeting immediately
      // after a joke.
      final ctx = JuneConvoContext()
        ..totalTurns = 4
        ..lastHumourTurn = 3;
      final d = JuneHumourEngine.evaluate(
        raw: 'hello',
        intent: const JuneConvoIntent(JuneConvoKind.greeting),
        tone: JuneTone.casual,
        seriousness: JuneSeriousness.low,
        ctx: ctx,
        lang: 'en',
      );
      expect(d.allow, isFalse);
      expect(d.reason, 'humour_cooldown');
      june.dispose();
    });

    test('Playful humour works naturally in Hindi and Bengali without mechanical translations', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = RyvoPrefs(await SharedPreferences.getInstance());
      final june = _makeJune(prefs, _MemSecrets());
      await june.init();

      await june.send('एक जोक सुनाओ');
      final hiJoke = june.messages.last.text;
      expect(RegExp(r'[\u0900-\u097F]').hasMatch(hiJoke), isTrue);
      expect(hiJoke, isNot(contains('ups and downs')));

      await june.send('একটা জোক বলো');
      final bnJoke = june.messages.last.text;
      expect(RegExp(r'[\u0980-\u09FF]').hasMatch(bnJoke), isTrue);
      expect(bnJoke, isNot(contains('ups and downs')));

      // Offline Hindi phrasing consistently uses female verb forms.
      final hiUnhandled = JuneLang.render(
        JuneNluResult(
          reply: '',
          actions: const <JuneAction>[],
          needsConfirmation: false,
          confirmLabel: '',
          memory: JuneConvMemory(),
          handled: false,
        ),
        null,
        JuneNluContext(
          names: const <String>['Light', 'Fan'],
          relays: List<bool?>.filled(8, false),
          timers: const [],
          now: DateTime(2026, 12, 29, 12, 0),
          memory: JuneConvMemory(),
        ),
        'hi',
      );
      expect(hiUnhandled.text, contains('पाई'));
      expect(hiUnhandled.text, isNot(contains('पाया')));
      june.dispose();
    });

    test('Wellbeing message suppresses humour online and offline', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = RyvoPrefs(await SharedPreferences.getInstance());
      final secrets = _MemSecrets()..geminiKey = 'test-key';
      final bodies = <Map<String, dynamic>>[];

      final june = _makeJune(
        prefs,
        secrets,
        geminiHttp: MockClient((req) async {
          bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode(_geminiTextBody('Take things one step at a time.')),
            200,
          );
        }),
      );
      await june.init();

      await june.send("I'm feeling really exhausted and having a rough day");
      final sys = ((bodies.last['systemInstruction'] as Map)['parts'] as List)
          .first['text'] as String;
      expect(sys, contains('SERIOUS/SENSITIVE CONTEXT'));
      expect(sys, contains('humour is suppressed'));
      june.dispose();
    });
  });

  group('Consistent personality, provider behaviour & safety', () {
    test('Gemini chat and reasoning share consistent personality, humour policy, and no-fabrication rules', () {
      final chatSys = RyvoGeminiClient.buildSystemInstruction(
        GeminiContext(
          names: const <String>['Light', 'Fan'],
          now: DateTime(2026, 12, 29, 12, 0),
          roomControlAvailable: true,
        ),
      );
      final reasoningSys = JuneReasoningEngine(
        provider: GeminiReasoningProvider(
          RyvoGeminiClient(
            prefs: RyvoPrefs(_NullPrefs()),
            secrets: _MemSecrets(),
          ),
        ),
      ).buildSystemInstruction(
        lang: 'en',
        hardwareAvailable: true,
        type: JuneProblemType.comparison,
        switchNames: const <String>['Light', 'Fan'],
      );

      for (final sys in <String>[chatSys, reasoningSys]) {
        expect(sys, contains(JuneIdentity.identityLine));
        expect(sys, contains(JuneIdentity.personalityLine));
        expect(sys, contains(JuneIdentity.humourPolicyLine));
        expect(sys, contains(JuneIdentity.voiceStyleRules));
        expect(sys, contains('general knowledge'));
        expect(sys, contains('live Ryvo information'));
        expect(sys.toLowerCase(), contains('never fabricate'));
        expect(
          RegExp(RegExp.escape(JuneIdentity.humourPolicyLine))
              .allMatches(sys)
              .length,
          1,
          reason: 'humour policy should appear exactly once in system prompt',
        );
      }
      expect(chatSys, contains('Do not call tools unnecessarily'));
      expect(reasoningSys, contains('Never reveal or claim to expose hidden internal chain-of-thought'));
    });

    test('Troubleshooting reasoning prompt enforces zero jokes', () {
      final sys = JuneReasoningEngine(
        provider: GeminiReasoningProvider(
          RyvoGeminiClient(
            prefs: RyvoPrefs(_NullPrefs()),
            secrets: _MemSecrets(),
          ),
        ),
      ).buildSystemInstruction(
        lang: 'en',
        hardwareAvailable: true,
        type: JuneProblemType.troubleshooting,
        switchNames: const <String>['Light', 'Fan'],
        humourDirective: 'Playful banter is welcome!',
      );
      expect(sys, contains('SERIOUS/TROUBLESHOOTING: humour is OFF'));
      expect(sys, isNot(contains('Playful banter is welcome!')));
    });

    test('Hardware commands remain deterministic and all-on stays confirmation-gated', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'ryvo_device_url': 'http://192.168.0.225',
        'ryvo_web_username': 'ryvo',
        'ryvo_device_name': 'Ryvo Room 1',
      });
      final prefs = RyvoPrefs(await SharedPreferences.getInstance());
      final secrets = _MemSecrets()..password = 'good-pass';
      final posts = <String>[];
      var relay1 = false;
      final session = RyvoSessionController(
        prefs: prefs,
        secrets: secrets,
        api: RyvoApiClient(
          httpClient: MockClient((req) async {
            if (req.method == 'POST') {
              posts.add(req.url.path);
              if (req.url.path.endsWith('/turn_on')) relay1 = true;
              return http.Response('', 200);
            }
            if (req.url.path == '/switch/Relay%201') {
              return http.Response('{"name":"Relay 1","value":$relay1}', 200);
            }
            return http.Response('Not found', 404);
          }),
        ),
        discovery: _FakeDiscovery(),
      );
      await session.attachMockHttpSessionForTest(
        baseUrl: 'http://192.168.0.225',
        username: 'ryvo',
        password: 'good-pass',
        deviceName: 'Ryvo Room 1',
      );
      final room = RyvoRoomController(
        session: session,
        sse: _FakeSse(),
        enableTimers: false,
      );
      final june = _makeJune(prefs, _MemSecrets()..geminiKey = 'test-key', room: room);
      await june.init();

      // Even after playful banter, hardware command executes deterministically.
      await june.send('tell me a joke');
      await june.send('turn on the light');
      expect(posts, contains('/switch/Relay%201/turn_on'));

      // All-on still demands explicit confirmation and never fires POSTs directly.
      posts.clear();
      await june.send('turn on all switches');
      expect(june.hasPendingConfirm, isTrue);
      expect(posts, isEmpty);

      june.dispose();
      room.dispose();
      session.dispose();
    });

    test('Reasoning conversation history keeps more than 6 turns', () {
      expect(RyvoGeminiClient.maxHistory, greaterThanOrEqualTo(10));
    });
  });
}

class _NullPrefs implements SharedPreferences {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
