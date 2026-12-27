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
import 'package:ryvo/june/june_identity_manager.dart';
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
  Future<void> deletePassword() async => password = null;
  @override
  Future<void> deleteLegacyJunePrincipalPasscode() async {}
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
  final _dd = StreamController<void>.broadcast();
  @override
  Stream<SseEvent> get events => _e.stream;
  @override
  Stream<void> get onUnauthorized => _u.stream;
  @override
  Stream<void> get onDisconnected => _dd.stream;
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
    _dd.close();
  }
}

Map<String, dynamic> _geminiTextBody(String text) =>
    <String, dynamic>{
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Complex requests are classified for the reasoning pipeline', () {
    final ctx = JuneConvoContext();
    for (final s in <String>[
      'help me plan my study room setup',
      'should I buy a ceiling fan for the bedroom',
      'pros and cons of smart bulbs vs regular bulbs',
      'help me decide between two laptops',
      'recommend a study schedule for my exams',
      'troubleshoot why my wifi drops at night',
    ]) {
      expect(
        JuneConvo.classify(raw: s, normalized: s, ctx: ctx).kind,
        JuneConvoKind.complexRequest,
        reason: '"$s" should be a complex request',
      );
    }
    // The engine routes them to reasoning when a provider is available,
    // and answers honestly (talk) offline.
    const intent = JuneConvoIntent(JuneConvoKind.complexRequest);
    expect(
      JuneConvo.plan(intent, geminiHasKey: true),
      JuneConvoRoute.reasoning,
    );
    expect(
      JuneConvo.plan(intent, geminiHasKey: false),
      JuneConvoRoute.talk,
    );

    // Direct device commands are NEVER hijacked into reasoning.
    for (final s in <String>[
      'turn on the light',
      'set a timer for 5 minutes',
      'turn off the fan in 5 minutes',
      'create a routine called party: turn on the light',
      'पंखा चालू करो',
      'পাখা ১০ মিনিট পরে বন্ধ করো',
    ]) {
      expect(
        JuneConvo.classify(raw: s, normalized: s, ctx: ctx).kind,
        isNot(JuneConvoKind.complexRequest),
        reason: '"$s" must stay with the device NLU',
      );
    }

    // Greetings and social talk never enter the pipeline.
    for (final s in <String>['hello', 'good morning', 'thanks', 'bye']) {
      expect(
        JuneConvo.classify(raw: s, normalized: s, ctx: ctx).kind,
        isNot(JuneConvoKind.complexRequest),
      );
    }
  });

  test('Memory retrieval is relevance-scored, not a memory dump', () {
    final memories = <String>[
      'my projector is on the top shelf',
      'my keys are in the drawer',
      'projector remote needs two AA batteries',
      'my project aurora notes are in the blue folder',
      'I prefer warm lighting in the evening',
    ];
    final relevant = JuneReasoningEngine.retrieveRelevantMemories(
      'help me figure out my projector remote problem',
      memories,
    );
    expect(relevant, isNotEmpty);
    expect(relevant.length, lessThanOrEqualTo(4));
    // Projector-related memories come first; the keys memory is not
    // relevant to the request and is not retrieved.
    expect(relevant.any((m) => m.contains('projector')), isTrue);
    expect(relevant.any((m) => m.contains('keys are in the drawer')), isFalse);

    // No overlap at all -> nothing retrieved (never a blind dump).
    expect(
      JuneReasoningEngine.retrieveRelevantMemories(
        'plan my travel itinerary for goa',
        memories,
      ),
      isEmpty,
    );
  });

  test('Problem classification shapes the reasoning prompt', () {
    expect(
      JuneReasoningEngine.classifyProblem('compare led and cfl bulbs'),
      JuneProblemType.comparison,
    );
    expect(
      JuneReasoningEngine.classifyProblem('help me plan my week'),
      JuneProblemType.plan,
    );
    expect(
      JuneReasoningEngine.classifyProblem('should I buy this phone'),
      JuneProblemType.decision,
    );
    expect(
      JuneReasoningEngine.classifyProblem('my router is not working, help fix'),
      JuneProblemType.troubleshooting,
    );
    expect(
      JuneReasoningEngine.classifyProblem('explain how sensors work'),
      JuneProblemType.explanation,
    );
  });

  test('Greetings bypass reasoning; device commands stay with the NLU; complex requests reason', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final secrets = _MemSecrets()..geminiKey = 'test-key';
    var providerCalls = 0;
    final june = JuneController(
      prefs: prefs,
      room: null,
      identity: JuneIdentityManager.openMode(),
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(
        prefs: prefs,
        secrets: secrets,
        httpClient: MockClient((req) async {
          providerCalls++;
          return http.Response(
            jsonEncode(_geminiTextBody('Here is my short reasoning answer.')),
            200,
          );
        }),
      ),
    );
    await june.init();

    // Greeting: persona reply, provider untouched.
    await june.send('hello');
    expect(providerCalls, 0);
    expect(june.messages.last.text, isNotEmpty);

    // Device command: NLU handles it (no controller -> clear refusal),
    // provider untouched.
    await june.send('turn on the light');
    expect(providerCalls, 0);
    expect(june.messages.last.text, contains('Ryvo controller'));

    // Complex request: the reasoning pipeline runs.
    await june.send('help me plan my study room lighting setup');
    expect(providerCalls, 1);
    expect(june.messages.last.text, contains('reasoning answer'));
    expect(june.messages.last.sourceTag, 'ai');
    june.dispose();
  });

  test('Reasoning works without ESP32; proposed device actions are blocked honestly', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final secrets = _MemSecrets()..geminiKey = 'test-key';
    final bodies = <String>[];
    final june = JuneController(
      prefs: prefs,
      room: null,
      identity: JuneIdentityManager.openMode(),
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(
        prefs: prefs,
        secrets: secrets,
        httpClient: MockClient((req) async {
          bodies.add(req.body);
          return http.Response(
            jsonEncode(
              _geminiTextBody(
                'Warm diffuse light works best. '
                    '[[RYVO-ACTIONS]] '
                    '{"actions":[{"do":"switch_on","name":"Light"}]}',
              ),
            ),
            200,
          );
        }),
      ),
    );
    await june.init();

    await june.send('help me plan my study room lighting setup');
    expect(bodies, hasLength(1));

    // The prompt honestly tells the provider there is no controller.
    final body = jsonDecode(bodies.single) as Map<String, dynamic>;
    final sys = ((body['systemInstruction'] as Map)['parts'] as List)
        .first as Map;
    expect(sys['text'] as String, contains('No Ryvo controller is connected'));

    // The reply reports the block honestly — never claims execution.
    final reply = june.messages.last.text;
    expect(reply, contains('Warm diffuse light'));
    expect(reply, isNot(contains('Done:')));
    expect(reply, contains('No Ryvo controller is connected'));
    june.dispose();
  });

  test('Actions execute through the authenticated layer and are verified before success', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ryvo_device_url': 'http://192.168.0.225',
      'ryvo_web_username': 'ryvo',
      'ryvo_device_name': 'Ryvo Room 1',
    });
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final secrets = _MemSecrets()..geminiKey = 'test-key';
    final posts = <String>[];
    // Stateful board mock: POSTs flip relay state, GETs report it, so
    // `RyvoRoomController`'s board-confirmation polling can succeed.
    final relayState = <String, bool>{};
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: _MemSecrets(),
      api: RyvoApiClient(
        httpClient: MockClient((req) async {
          if (req.method == 'POST') {
            posts.add(req.url.path);
            final on = req.url.path.endsWith('/turn_on');
            final off = req.url.path.endsWith('/turn_off');
            if (on || off) {
              relayState['/switch/Relay%201'] = on && !off;
            }
            return http.Response('', 200);
          }
          if (req.url.path == '/switch/Relay%201') {
            return http.Response(
              jsonEncode(<String, dynamic>{
                'name': 'Relay 1',
                'value': relayState['/switch/Relay%201'] ?? false,
              }),
              200,
            );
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
    expect(session.isAuthenticated, isTrue);

    final room = RyvoRoomController(
      session: session,
      sse: _FakeSse(),
      enableTimers: false,
    );
    final june = JuneController(
      prefs: prefs,
      room: room,
      identity: JuneIdentityManager.openMode(),
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(
        prefs: prefs,
        secrets: secrets,
        httpClient: MockClient(
          (req) async => http.Response(
            jsonEncode(
              _geminiTextBody(
                'Here is the plan for your study room. '
                    '[[RYVO-ACTIONS]] '
                    '{"actions":[{"do":"switch_on","name":"Light"}]}',
              ),
            ),
            200,
          ),
        ),
      ),
    );
    await june.init();
    expect(june.hardwareAvailable, isTrue);

    await june.send('help me plan my study room lighting setup');
    final reply = june.messages.last.text;

    // The action went through the authenticated controller and the
    // board confirmed it — only then is success reported.
    expect(posts, isNotEmpty);
    expect(reply, contains('Done:'));
    expect(reply, contains('verified each one with the board'));
    june.dispose();
    room.dispose();
    session.dispose();
  });

  test('Failed actions are reported honestly, never claimed as done', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ryvo_device_url': 'http://192.168.0.225',
      'ryvo_web_username': 'ryvo',
      'ryvo_device_name': 'Ryvo Room 1',
    });
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final secrets = _MemSecrets()..geminiKey = 'test-key';
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: _MemSecrets(),
      api: RyvoApiClient(
        httpClient: MockClient((req) async {
          if (req.method == 'POST') {
            return http.Response('Board error', 500);
          }
          if (req.url.path == '/switch/Relay%201') {
            return http.Response('{"name":"Relay 1","value":false}', 200);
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
    final june = JuneController(
      prefs: prefs,
      room: room,
      identity: JuneIdentityManager.openMode(),
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(
        prefs: prefs,
        secrets: secrets,
        httpClient: MockClient(
          (req) async => http.Response(
            jsonEncode(
              _geminiTextBody(
                'Here is the plan. '
                    '[[RYVO-ACTIONS]] '
                    '{"actions":[{"do":"switch_on","name":"Light"}]}',
              ),
            ),
            200,
          ),
        ),
      ),
    );
    await june.init();

    await june.send('help me plan my study room lighting setup');
    final reply = june.messages.last.text;

    // The board FAILED the action: June says so honestly and never
    // claims success.
    expect(reply, isNot(contains('Done:')));
    expect(reply, isNot(contains('verified each one with the board')));
    expect(reply, contains('Here is the plan'));
    june.dispose();
    room.dispose();
    session.dispose();
  });

  test('Provider failure is handled honestly', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final secrets = _MemSecrets()..geminiKey = 'test-key';
    final june = JuneController(
      prefs: prefs,
      room: null,
      identity: JuneIdentityManager.openMode(),
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(
        prefs: prefs,
        secrets: secrets,
        httpClient: MockClient((req) async {
          throw http.ClientException('no network');
        }),
      ),
    );
    await june.init();

    await june.send('help me plan my study room lighting setup');
    final reply = june.messages.last.text;
    // Honest failure — no fabricated reasoning, no fake success.
    expect(reply, contains('Could not reach Gemini'));
    expect(reply, isNot(contains('Here is my plan')));
    june.dispose();
  });

  test('Guest reasoning never sees principal memories', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final secrets = _MemSecrets()..geminiKey = 'test-key';
    final mgr = JuneIdentityManager(secrets);
    await mgr.init();

    final bodies = <String>[];

    // Principal saves a private memory.
    final principal = JuneController(
      prefs: prefs,
      room: null,
      identity: mgr,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: secrets),
    );
    await principal.init();
    await principal.send('remember that project aurora is mine');

    // Guest session: isolated context.
    mgr.lock();
    final guest = JuneController(
      prefs: prefs,
      room: null,
      identity: mgr,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(
        prefs: prefs,
        secrets: secrets,
        httpClient: MockClient((req) async {
          bodies.add(req.body);
          return http.Response(
            jsonEncode(_geminiTextBody('Reasoned answer for the guest.')),
            200,
          );
        }),
      ),
    );
    await guest.init();
    await guest.send('remember that guest marker zebra');
    await guest.send('help me plan my zebra workshop evening');

    expect(bodies, isNotEmpty);
    final last = jsonDecode(bodies.last) as Map<String, dynamic>;
    final sys = ((last['systemInstruction'] as Map)['parts'] as List)
        .first as Map;
    expect(sys['text'] as String, contains('Never assume an unknown speaker is your creator'));

    // The guest's own relevant memory IS used; the principal's private
    // memory never enters the request.
    expect(bodies.last, contains('zebra'));
    expect(bodies.last, isNot(contains('aurora')));
    principal.dispose();
    guest.dispose();
  });

  test('Action whitelist blocks all-on proposals and malformed actions', () {
    final names = <String>['Light', 'Fan', 'Spare 3', 'Spare 4', 'Spare 5', 'Spare 6', 'Spare 7', 'Spare 8'];

    // All-8-on needs the existing confirmation flow: never proposable.
    final allOn = JuneReasoningEngine.parseActions(
      '{"actions":[{"do":"switch_on","name":"Light"},{"do":"all_on"}]}',
      switchNames: names,
    );
    expect(allOn.blocked, isNotEmpty);
    expect(allOn.blocked.first, contains('not allowed'));
    expect(allOn.valid, hasLength(1));

    // Malformed JSON is rejected honestly, not executed.
    final bad = JuneReasoningEngine.parseActions(
      'not json at all',
      switchNames: names,
    );
    expect(bad.valid, isEmpty);
    expect(bad.blocked, isNotEmpty);

    // Unknown switch names are blocked, not guessed.
    final unknown = JuneReasoningEngine.parseActions(
      '{"actions":[{"do":"switch_on","name":"Disco Ball"}]}',
      switchNames: names,
    );
    expect(unknown.valid, isEmpty);
    expect(unknown.blocked, isNotEmpty);

    // Valid timers pass validation with correct fields.
    final timer = JuneReasoningEngine.parseActions(
      '{"actions":[{"do":"timer","name":"Fan","state":"off","seconds":600}]}',
      switchNames: names,
    );
    expect(timer.valid, hasLength(1));
    expect(timer.valid.single.type, 'timer_set');
    expect(timer.valid.single.target, 2);
    expect(timer.valid.single.seconds, 600);

    // Splitting the answer from the action block.
    final (answer, raw) = JuneReasoningEngine.splitActionBlock(
      'Plan first. [[RYVO-ACTIONS]] {"actions":[]}',
    );
    expect(answer, 'Plan first.');
    expect(raw, '{"actions":[]}');
  });
}
