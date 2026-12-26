import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/routine_codec.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/june_lang.dart';
import 'package:ryvo/june/june_nlu.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/widgets/june_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecrets implements SecretStore {
  String? password = 'good-pass';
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
  final _d = StreamController<void>.broadcast();
  @override
  Stream<SseEvent> get events => _e.stream;
  @override
  Stream<void> get onUnauthorized => _u.stream;
  @override
  Stream<void> get onDisconnected => _d.stream;
  @override
  void connect({required String baseUrl, required String username, required String password}) {}
  @override
  void disconnect() {}
  @override
  void kick() {}
  @override
  void dispose() {
    _e.close();
    _u.close();
    _d.close();
  }
}

JuneNluContext _ctx({
  List<String>? names,
  List<bool?>? relays,
  JuneConvMemory? mem,
  DateTime? now,
}) => JuneNluContext(
  names: names ?? const <String>['Light', 'Fan', 'Spare 3', 'Spare 4', 'Spare 5', 'Spare 6', 'Spare 7', 'Spare 8'],
  relays: relays ?? List<bool?>.filled(8, false),
  timers: const <ActiveTimer>[],
  now: now ?? DateTime(2026, 12, 26, 10, 30),
  memory: mem ?? JuneConvMemory(),
  bmeConnected: true,
  temp: 27.4,
  hum: 58,
  mq2: 1.12,
);

void main() {
  test('JuneNlu handles switches, negations, situational phrases, all-on gate, and routine all-on block', () {
    final r1 = JuneNlu.process('turn on light and fan', _ctx());
    expect(r1.actions.where((a) => a.type == 'switch').map((a) => a.idx), containsAll(<int>[0, 1]));

    // All on requires confirmation (zero actions emitted).
    final rAll = JuneNlu.process('turn on all switches', _ctx());
    expect(rAll.needsConfirmation, isTrue);
    expect(rAll.actions, isEmpty);
    expect(rAll.memory.pendingConfirm?.type, 'all_on');

    // Confirming within 60s executes all_on.
    final rYes = JuneNlu.process('yes', _ctx(mem: rAll.memory, now: DateTime(2026, 12, 26, 10, 30, 20)));
    expect(rYes.actions.single.type, 'all_switches');
    expect(rYes.actions.single.actionStr, 'turn_on');

    // Confirming after 60s expires safely with zero actions.
    final rExp = JuneNlu.process('yes', _ctx(mem: rAll.memory, now: DateTime(2026, 12, 26, 10, 32)));
    expect(rExp.actions, isEmpty);
    expect(rExp.reply.toLowerCase(), contains('expired'));

    // 8 individual switches ON also triggers confirmation.
    final rEight = JuneNlu.process('turn on relays 1 to 8', _ctx());
    expect(rEight.needsConfirmation, isTrue);
    expect(rEight.actions, isEmpty);

    // Negation suppresses situational phrase.
    final rNeg = JuneNlu.process("it's dark in here, don't touch the light", _ctx());
    expect(rNeg.actions, isEmpty);

    // Routines can never encode all-on.
    final rRtBad = JuneNlu.process('create a routine called party: turn on everything', _ctx());
    expect(rRtBad.actions, isEmpty);
    expect(rRtBad.reply.toLowerCase(), contains("can't turn everything on"));

    // MQ-2 always states not a safety alarm.
    final rGas = JuneNlu.process('check mq2 gas', _ctx());
    expect(rGas.reply, contains('not a safety alarm'));

    // Creator attribution.
    final rMaker = JuneNlu.process('who made you', _ctx());
    expect(rMaker.reply, contains('Aritra Saha'));

    // Node clock override.
    final clk = JuneNlu.applyNodeClock(DateTime(2026, 1, 1, 2, 0), '14:25:10');
    expect(clk.hour, 14);
    expect(clk.minute, 25);
  });

  test('JuneLang detects EN/HI/BN, preserves masked switch names, handles চালু না বন্ধ and Bengali timer', () {
    expect(JuneLang.detect('hello').lang, 'en');
    expect(JuneLang.detect('पंखा चालू करो').lang, 'hi');
    expect(JuneLang.detect('পাখা ১০ মিনিট পরে বন্ধ করো').lang, 'bn');
    expect(JuneLang.detect('pakha bondho koro').lang, 'bn');

    // Masked user switch name "পাখি" must NOT be translated to "fan".
    final normMask = JuneLang.toEnglish('পাখি চালু করো', const <String>['Light', 'Fan', 'পাখি']);
    expect(normMask, contains('পাখি'));
    expect(normMask, isNot(contains('fan')));

    // "চালু না বন্ধ?" becomes status question, not negation.
    final qCtx = _ctx(relays: List<bool?>.filled(8, false)..[0] = true);
    final qRoute = JuneLang.route('লাইট চালু না বন্ধ?', qCtx);
    expect(qRoute.meta?.onOffQ, isTrue);
    final qOut = JuneNlu.process(qRoute.text!, qCtx);
    final qRen = JuneLang.render(qOut, qRoute.meta, qCtx, 'bn');
    expect(qRen.text, contains('Light'));

    // Bengali timer command.
    final tRoute = JuneLang.route('পাখা ১০ মিনিট পরে বন্ধ করো', _ctx());
    final tOut = JuneNlu.process(tRoute.text!, _ctx());
    expect(tOut.actions.single.type, 'timer_set');
    expect(tOut.actions.single.target, 2);
    expect(tOut.actions.single.actInt, 0);
    expect(tOut.actions.single.seconds, 600);
    final tRen = JuneLang.render(tOut, tRoute.meta, _ctx(), 'bn');
    expect(tRen.text, contains('Fan'));
  });

  test('JuneMemoryStore refuses EN/HI/BN secrets while allowing plain household notes', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final raw = await SharedPreferences.getInstance();
    final store = JuneMemoryStore(RyvoPrefs(raw));

    expect((await store.add('my keys are in the drawer')).ok, isTrue);
    expect((await store.add('pass the salt')).ok, isTrue);
    expect((await store.add('my boarding pass is A1')).ok, isTrue);

    expect((await store.add('wifi password is secret')).reason, 'secret');
    expect((await store.add('my pass is 1234')).reason, 'secret');
    expect((await store.add('api key AIzaSy123456')).reason, 'secret');
    expect((await store.add('otp is 987654')).reason, 'secret');
    expect((await store.add('আমার পাসওয়ার্ড abc')).reason, 'secret');
    expect((await store.add('मेरा पासवर्ड xyz')).reason, 'secret');
    expect(store.load(), hasLength(3));
  });

  test('RyvoVoice ranks en-IN natural highest and sanitizes symbols/acronyms', () {
    final ranked = RyvoVoice.rankVoices(const <VoiceInfo>[
      VoiceInfo(voiceId: 'nov', name: 'Zarvox', locale: 'en-IN'),
      VoiceInfo(voiceId: 'us', name: 'Samantha', locale: 'en-US'),
      VoiceInfo(voiceId: 'in_nat', name: 'Neerja Neural', locale: 'en-IN', localService: false),
    ]);
    expect(ranked.first.voice.voiceId, 'in_nat');
    expect(ranked[1].voice.voiceId, 'us');
    expect(ranked.last.voice.voiceId, 'nov');

    final spoken = RyvoVoice.sanitizeForSpeech(
      '**Temp**: 27.4°C, 58%, MQ-2 at 1.12V, -60dBm, 1012hPa 😊 [docs](https://x.y)',
    );
    expect(spoken, contains('27.4 degrees'));
    expect(spoken, contains('58 percent'));
    expect(spoken, contains('M Q 2'));
    expect(spoken, contains('1.12 volts'));
    expect(spoken, contains('minus 60 decibels'));
    expect(spoken, contains('1012 hectopascals'));
    expect(spoken, isNot(contains('**')));
    expect(spoken, isNot(contains('😊')));
    expect(spoken, isNot(contains('https')));
  });

  test('RyvoGeminiClient gates all-on batches, preserves thoughtSignature, and stores key ONLY in SecretStore', () async {
    // Allowlist and batch gates.
    expect(RyvoGeminiClient.validateToolCall(<String, dynamic>{'name': 'wipe_all', 'args': <String, dynamic>{}}).ok, isFalse);
    expect(
      RyvoGeminiClient.validateToolCall(<String, dynamic>{
        'name': 'set_timer',
        'args': <String, dynamic>{'target': 9, 'state': 'on', 'seconds': 60},
      }).needsConfirmation?.type,
      'timer_all_on',
    );
    final batch8 = RyvoGeminiClient.validateToolBatch(<Object?>[
      for (var ch = 1; ch <= 8; ch++)
        <String, dynamic>{'name': 'set_switch', 'args': <String, dynamic>{'channel': ch, 'state': 'on'}},
    ]);
    expect(batch8.needsConfirmation?.type, 'all_on');
    expect(batch8.validCalls, isEmpty);

    // Round-trip thoughtSignature preservation + HTTPS check + SecretStore isolation.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final raw = await SharedPreferences.getInstance();
    final secrets = _MemSecrets();
    var callNum = 0;
    Map<String, dynamic>? secondReqBody;
    final gemini = RyvoGeminiClient(
      prefs: RyvoPrefs(raw),
      secrets: secrets,
      httpClient: MockClient((req) async {
        expect(req.url.scheme, 'https');
        expect(req.url.host, 'generativelanguage.googleapis.com');
        expect(req.headers['x-goog-api-key'], 'test-secret-key-999');
        callNum++;
        if (callNum == 1) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'content': <String, dynamic>{
                    'role': 'model',
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'functionCall': <String, dynamic>{
                          'name': 'set_switch',
                          'args': <String, dynamic>{'channel': 1, 'state': 'on'},
                        },
                        'thoughtSignature': 'SIG_XYZ_123',
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        secondReqBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'candidates': <Map<String, dynamic>>[
              <String, dynamic>{
                'content': <String, dynamic>{
                  'role': 'model',
                  'parts': <Map<String, dynamic>>[
                    <String, dynamic>{'text': 'Light is now on.'},
                  ],
                },
              },
            ],
          }),
          200,
        );
      }),
    );

    await gemini.saveKey('test-secret-key-999');
    for (final k in raw.getKeys()) {
      expect('${raw.get(k)}', isNot(contains('test-secret-key-999')));
    }

    var executed = false;
    final res = await gemini.chat(
      userText: 'light please',
      ctx: GeminiContext(names: const <String>['Light', 'Fan'], now: DateTime(2026, 12, 26, 12)),
      runTool: (call) async {
        executed = true;
        expect(call.name, 'set_switch');
        return <String, dynamic>{'ok': true};
      },
    );
    expect(res.ok, isTrue);
    expect(res.reply, 'Light is now on.');
    expect(executed, isTrue);
    final echoedModelParts = ((secondReqBody!['contents'] as List)[1] as Map)['parts'] as List;
    expect((echoedModelParts.first as Map)['thoughtSignature'], 'SIG_XYZ_123');
    gemini.close();
  });

  testWidgets('JuneView enforces on-screen All On confirmation before any relay POST', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(<String, Object>{
      'ryvo_device_url': 'http://192.168.0.225',
      'ryvo_web_username': 'ryvo',
      'ryvo_device_name': 'Ryvo Room 1',
    });
    final raw = await SharedPreferences.getInstance();
    final prefs = RyvoPrefs(raw);
    final secrets = _MemSecrets();
    final posts = <String>[];
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(
        httpClient: MockClient((req) async {
          if (req.method == 'POST') {
            posts.add(req.url.path);
            return http.Response('', 200);
          }
          if (req.url.path == '/switch/Relay%201') {
            return http.Response('{"name":"Relay 1","value":false}', 200);
          }
          return http.Response('Not found', 404);
        }),
      ),
      discovery: _FakeDiscovery(),
    );
    await session.boot();

    final room = RyvoRoomController(session: session, sse: _FakeSse(), enableTimers: false);
    final june = JuneController(
      prefs: prefs,
      room: room,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: secrets),
    );
    await june.init();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JuneView(june: june, room: room),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Turn on all switches');
    await tester.tap(find.byIcon(Icons.arrow_forward));
    await tester.pumpAndSettle();

    expect(find.text('Turn all 8 on'), findsOneWidget);
    expect(posts, isEmpty);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(posts, isEmpty);
    expect(find.text('Cancelled. Nothing changed.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
