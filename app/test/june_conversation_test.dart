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
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecrets implements SecretStore {
  String? password;
  String? geminiKey;
  String? pairKey;

  @override
  Future<void> deleteGeminiKey() async => geminiKey = null;
  @override
  Future<void> deletePairKeyHex() async => pairKey = null;
  String? junePass;
  @override
  Future<String?> readJunePrincipalPasscode() async => junePass;
  @override
  Future<void> writeJunePrincipalPasscode(String p) async => junePass = p;
  @override
  Future<void> deleteJunePrincipalPasscode() async => junePass = null;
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

JuneController _june(
  RyvoPrefs prefs,
  SecretStore secrets, {
  http.Client? geminiHttp,
  RyvoRoomController? room,
}) {
  return JuneController(
    prefs: prefs,
    room: room,
    memoryStore: JuneMemoryStore(prefs),
    voice: RyvoVoice(prefs),
    gemini: RyvoGeminiClient(
      prefs: prefs,
      secrets: secrets,
      httpClient: geminiHttp,
    ),
  );
}

void main() {
  test('Greetings: personality voice, variation, no support-bot filler', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final june = _june(prefs, _MemSecrets());
    await june.init();

    await june.send('Hello');
    final r1 = june.messages.last.text;
    expect(r1, isNotEmpty);
    // Persona voice, not the old terse NLU string.
    expect(r1, isNot(equals('Hi, how can I help?')));
    expect(r1, isNot(contains('Of course')));
    expect(r1, isNot(contains('Absolutely')));
    expect(r1, isNot(contains('Certainly!')));

    // Second greeting must differ (variant rotation, never repetitive).
    await june.send('Hi');
    final r2 = june.messages.last.text;
    expect(r2, isNot(equals(r1)));

    // Time-of-day greeting.
    await june.send('Good morning');
    expect(june.messages.last.text.toLowerCase(), contains('morning'));

    // How are you.
    await june.send('How are you?');
    final how = june.messages.last.text;
    expect(how, isNotEmpty);
    expect(how, isNot(contains('Of course')));

    // Thanks: composed, not gushing.
    await june.send('Thank you');
    final t1 = june.messages.last.text;
    await june.send('Thanks');
    final t2 = june.messages.last.text;
    expect(t1, isNot(equals(t2)));

    // Farewell ends the conversation in character.
    await june.send('Bye');
    expect(june.messages.last.text, isNotEmpty);
  });

  test('Identity: who are you / what can you do, honest and contextual', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final june = _june(prefs, _MemSecrets());
    await june.init();

    await june.send('Who are you?');
    final who = june.messages.last.text;
    expect(who, contains('June'));
    expect(who, contains('Ryvo'));

    // Capabilities without controller and without Gemini: honest, no
    // exaggeration, points at how to enable the rest.
    await june.send('What can you do?');
    final capsOff = june.messages.last.text;
    expect(capsOff, isNot(contains('I can run your room')));
    expect(capsOff, contains('Gemini'));

    // A memory makes the capability answer personal.
    await june.send('remember that my keys are in the drawer');
    await june.send('What can you do?');
    expect(june.messages.last.text, contains('1'));
  });

  test('Capabilities stay honest when a controller IS connected', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ryvo_device_url': 'http://192.168.0.225',
      'ryvo_web_username': 'ryvo',
      'ryvo_device_name': 'Ryvo Room 1',
    });
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final secrets = _MemSecrets()..password = 'good-pass';
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(
        httpClient: MockClient(
          (_) async => http.Response('{"name":"Relay 1","value":false}', 200),
        ),
      ),
      discovery: _FakeDiscovery(),
    );
    await session.boot();
    expect(session.isAuthenticated, isTrue);

    final june = _june(
      prefs,
      _MemSecrets(),
      room: RyvoRoomController(
        session: session,
        sse: _FakeSse(),
        enableTimers: false,
      ),
    );
    await june.init();

    await june.send('What can you do?');
    final caps = june.messages.last.text;
    expect(caps, contains('switches, timers'));
    // Still honest about what needs a key.
    expect(caps, contains('Gemini'));
  });

  test('Context: offline general questions are honest, follow-ups clarify', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final june = _june(prefs, _MemSecrets());
    await june.init();

    // The old bug: this was hijacked into "Room temperature unavailable."
    await june.send('Tell me about temperature sensors');
    final g = june.messages.last.text;
    expect(g, isNot(contains('Room temperature unavailable')));
    expect(g, isNot(contains('unavailable')));
    expect(g, contains('Gemini'));

    // Topic was remembered: the follow-up acknowledges it, offline-honest.
    await june.send('Which one is cheaper?');
    final follow = june.messages.last.text;
    expect(follow, contains('temperature sensors'));
    expect(follow, isNot(contains('Room temperature unavailable')));

    // A follow-up with NO topic asks for clarification instead of guessing.
    final june2 = _june(prefs, _MemSecrets());
    await june2.init();
    await june2.send('What about it?');
    final clarify = june2.messages.last.text;
    expect(clarify, isNotEmpty);
    expect(clarify, contains('?'));
  });

  test('Context: Gemini follow-ups keep the conversation thread', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final secrets = _MemSecrets();
    final bodies = <String>[];
    var n = 0;
    final june = _june(
      prefs,
      secrets,
      geminiHttp: MockClient((req) async {
        bodies.add(req.body);
        n++;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'candidates': <Map<String, dynamic>>[
              <String, dynamic>{
                'content': <String, dynamic>{
                  'parts': <Map<String, dynamic>>[
                    <String, dynamic>{'text': 'Gemini answer number $n.'},
                  ],
                },
              },
            ],
          }),
          200,
        );
      }),
    );
    await june.init();
    await june.gemini.saveKey('test-key');

    await june.send('Tell me about temperature sensors');
    expect(june.messages.last.text, contains('Gemini answer number 1'));

    await june.send('Which one is cheaper?');
    expect(june.messages.last.text, contains('Gemini answer number 2'));

    // The follow-up request carried the earlier exchange: Gemini could
    // resolve "which one" from its own conversation history.
    expect(bodies, hasLength(2));
    expect(bodies[1].toLowerCase(), contains('temperature sensors'));
    expect(bodies[1].toLowerCase(), contains('which one is cheaper'));
  });

  test('Hindi and Bengali social conversation works with personality', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final june = _june(prefs, _MemSecrets());
    await june.init();

    await june.send('नमस्ते');
    final hi = june.messages.last.text;
    expect(RegExp(r'[\u0900-\u097F]').hasMatch(hi), isTrue,
        reason: 'Hindi greeting must be answered in Hindi: $hi');

    await june.send('कैसे हो');
    expect(RegExp(r'[\u0900-\u097F]').hasMatch(june.messages.last.text),
        isTrue);

    await june.send('ধন্যবাদ');
    final bn = june.messages.last.text;
    // Regression: unmapped Bengali social phrases used to reply EMPTY.
    expect(bn, isNotEmpty);
    expect(RegExp(r'[\u0980-\u09FF]').hasMatch(bn), isTrue,
        reason: 'Bengali thanks must be answered in Bengali: $bn');

    await june.send('কেমন আছো');
    expect(RegExp(r'[\u0980-\u09FF]').hasMatch(june.messages.last.text),
        isTrue);

    await june.send('তুমি কী করতে পারো');
    expect(RegExp(r'[\u0980-\u09FF]').hasMatch(june.messages.last.text),
        isTrue);
  });

  test('Device commands still route to the hardware NLU, never to persona', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final posts = <String>[];
    final june = _june(
      prefs,
      _MemSecrets(),
      geminiHttp: MockClient((req) async {
        posts.add(req.url.path);
        return http.Response('Not found', 404);
      }),
    );
    await june.init();

    await june.send('turn on the light');
    expect(june.messages.last.text, contains('Ryvo controller'));

    // Greeting with a trailing device command still reaches the NLU.
    await june.send('hello, turn on the light');
    expect(june.messages.last.text, contains('Ryvo controller'));
    expect(posts, isEmpty);

    // Nonsense gets an in-character honest answer, never an empty bubble.
    await june.send('xyzzy blorp');
    final nonsense = june.messages.last.text;
    expect(nonsense, isNotEmpty);
    expect(nonsense, isNot(contains('Ryvo controller')));

    // Good night remains a device intent (room off), not a farewell.
    await june.send('good night');
    expect(june.messages.last.text, isNot(contains('Until next time')));
  });

  test('JuneConvoContext: topics expire and persona rotation is stable', () {
    final ctx = JuneConvoContext();
    expect(ctx.hasLiveTopic, isFalse);
    ctx.rememberTopic('temperature sensors');
    expect(ctx.hasLiveTopic, isTrue);
    ctx.clearTopic();
    expect(ctx.hasLiveTopic, isFalse);

    // Stale topic no longer counts as live.
    ctx.rememberTopic('old topic');
    ctx.lastTopicAt = DateTime.now().subtract(JuneConvoContext.topicTtl * 2);
    expect(ctx.hasLiveTopic, isFalse);

    // Classifier sanity: no device hijack, conservative general cues.
    final i1 = JuneConvo.classify(
      raw: 'what is the temperature',
      normalized: 'what is the temperature',
      ctx: ctx,
    );
    expect(i1.kind, JuneConvoKind.none);
    final i2 = JuneConvo.classify(
      raw: 'what is a temperature sensor',
      normalized: 'what is a temperature sensor',
      ctx: ctx,
    );
    expect(i2.kind, JuneConvoKind.generalQuestion);
  });
}
