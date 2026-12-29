import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/june_lang.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/main.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/june_standalone_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecrets implements SecretStore {
  String? password;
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
  List<DiscoveredDevice> seed = const <DiscoveredDevice>[];

  @override
  Stream<List<DiscoveredDevice>> get devicesStream => _d.stream;
  @override
  Stream<String> get errorsStream => _e.stream;
  @override
  Future<void> start() async => _d.add(seed);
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

JuneController _standaloneJune(
  RyvoPrefs prefs,
  SecretStore secrets, {
  http.Client? geminiHttp,
}) {
  return JuneController(
    prefs: prefs,
    room: null,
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
  testWidgets(
    'App opens without credentials; Open June works without authentication',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await RyvoPrefs.load();
      final secrets = _MemSecrets();
      final ctrl = RyvoSessionController(
        prefs: prefs,
        secrets: secrets,
        api: RyvoApiClient(
          httpClient: MockClient((_) async => http.Response('Denied', 401)),
        ),
        discovery: _FakeDiscovery(),
      );

      await tester.pumpWidget(
        RyvoApp(controller: ctrl, enableRoomTimers: false),
      );
      await ctrl.boot();
      await tester.pumpAndSettle();

      // 1. Welcoming Split-Arc home with both Ryvo and June visible.
      expect(find.text('RYVO'), findsAtLeastNWidgets(1));
      expect(find.text('JUNE'), findsAtLeastNWidgets(1));
      expect(
        find.byKey(const ValueKey<String>('arc-hit-upper')),
        findsOneWidget,
      );

      // Collapse the arc upward to reveal June's standalone entry.
      await tester.tap(find.byKey(const ValueKey<String>('arc-hit-upper')));
      await tester.pumpAndSettle();

      final openJune = find.text('Open June');
      await tester.ensureVisible(openJune);
      expect(openJune, findsOneWidget);

      // 2. Open June with zero credentials and zero board contact.
      await tester.tap(openJune);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('june-standalone')),
        findsOneWidget,
      );
      expect(find.text('JUNE'), findsOneWidget);
      expect(find.textContaining('NO RYVO CONTROLLER'), findsOneWidget);
      expect(find.textContaining("Hi, I'm June"), findsOneWidget);
      // No authenticated shell was created behind the scenes.
      expect(ctrl.isAuthenticated, isFalse);
      expect(ctrl.node, isNull);
      expect(secrets.password, isNull);

      // 3. Back returns to the untouched sign-in screen.
      await tester.tap(find.byTooltip('Back to Ryvo sign in'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('june-standalone')),
        findsNothing,
      );
      expect(find.text('Open June'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Standalone June settings sheet matches app style: steppers, no sliders, compact',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final raw = await SharedPreferences.getInstance();
      final prefs = RyvoPrefs(raw);

      await tester.pumpWidget(
        MaterialApp(
          theme: RyvoTheme.light(),
          home: JuneStandaloneScreen(
            prefs: prefs,
            secrets: _MemSecrets(),
            enableVoiceServices: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('June settings'));
      await tester.pumpAndSettle();

      expect(find.text('June Settings'), findsOneWidget);
      expect(find.text('VOICE'), findsOneWidget);

      // The Voice card is tall; the remaining sections sit below the fold
      // of the scrollable sheet — scroll them into view.
      final sheetScrollable = find.descendant(
        of: find.byKey(const ValueKey<String>('june-settings-sheet')),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(
        find.text('AI CHAT (GEMINI)'),
        250,
        scrollable: sheetScrollable,
      );
      await tester.scrollUntilVisible(
        find.text('CHAT HISTORY'),
        250,
        scrollable: sheetScrollable,
      );
      await tester.pumpAndSettle();

      expect(find.text('AI CHAT (GEMINI)'), findsOneWidget);
      expect(find.text("JUNE'S MEMORY"), findsOneWidget);
      expect(find.text('CHAT HISTORY'), findsOneWidget);

      // Clean offline Voice settings: no phone voice picker, no pitch/speed/stop box.
      expect(find.byType(Slider), findsNothing);
      expect(find.byType(DropdownButton<String>), findsNothing);
      expect(find.text('SPEED'), findsNothing);
      expect(find.text('PITCH'), findsNothing);
      expect(find.text('PREVIEW PHONE'), findsNothing);
      expect(find.text('SAVE AI SETTINGS'), findsOneWidget);

      // Compact sheet: content-hugging, no giant empty region.
      final sheetRect = tester.getRect(
        find.byKey(const ValueKey<String>('june-settings-sheet')),
      );
      final lastCardRect = tester.getRect(find.text('CHAT HISTORY'));
      expect(sheetRect.bottom - lastCardRect.bottom, lessThan(110));

      // Done closes the sheet.
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('June Settings'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test('June converses, remembers, and answers independently of hardware', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final raw = await SharedPreferences.getInstance();
    final prefs = RyvoPrefs(raw);
    final june = _standaloneJune(prefs, _MemSecrets());
    await june.init();

    // Local NLU conversation with no controller attached.
    await june.send('who made you');
    expect(june.messages.last.fromUser, isFalse);
    expect(june.messages.last.text, contains('Aritra Saha'));

    // Persistent memory works without any hardware.
    await june.send('remember that my keys are in the drawer');
    expect(june.memories, isNotEmpty);
    expect(june.memories.last.text, contains('keys are in the drawer'));

    // Memory survives a full restart: a fresh controller reloads it.
    final june2 = _standaloneJune(prefs, _MemSecrets());
    await june2.init();
    expect(june2.memories.map((m) => m.text), contains('my keys are in the drawer'));
    // So does the conversation history.
    expect(
      june2.messages.map((m) => m.text),
      contains('who made you'),
    );
  });

  test('Device commands are refused in EN/HI/BN without a controller', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final raw = await SharedPreferences.getInstance();
    final prefs = RyvoPrefs(raw);
    final posts = <String>[];
    final june = JuneController(
      prefs: prefs,
      room: null,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(
        prefs: prefs,
        secrets: _MemSecrets(),
        httpClient: MockClient((req) async {
          posts.add('${req.method} ${req.url.path}');
          return http.Response('Not found', 404);
        }),
      ),
    );
    await june.init();

    // English switch command.
    await june.send('turn on the light');
    expect(june.messages.last.text, contains('Ryvo controller'));
    expect(june.messages.last.text, JuneLang.noController('en'));

    // English timer command.
    await june.send('turn off the fan in 5 minutes');
    expect(june.messages.last.text, contains('Ryvo controller'));

    // Hindi switch command gets the Hindi explanation.
    await june.send('पंखा चालू करो');
    expect(june.messages.last.text, contains('रायवो कंट्रोलर'));

    // Bengali timer command gets the Bengali explanation.
    await june.send('পাখা ১০ মিনিট পরে বন্ধ করো');
    expect(june.messages.last.text, contains('রাইভো কন্ট্রোলার'));

    // Nothing was ever attempted against a board.
    expect(posts, isEmpty);

    // All-on never even asks for confirmation without a controller.
    await june.send('turn on all switches');
    expect(june.hasPendingConfirm, isFalse);
    expect(june.messages.last.text, JuneLang.confirmBlockedNoController('en'));
    expect(posts, isEmpty);

    // An explicitly confirmed action still cannot reach hardware.
    final msg = JuneChatMessage(
      fromUser: false,
      text: 'Confirm?',
      atMs: DateTime.now().millisecondsSinceEpoch,
      confirmLabel: 'Turn all 8 on',
      confirmType: 'all_on',
      confirmSeconds: 0,
      confirmExpiresAtMs: DateTime.now().millisecondsSinceEpoch + 60000,
    );
    await june.confirmPending(msg);
    expect(june.messages.last.text, JuneLang.confirmBlockedNoController('en'));
    expect(posts, isEmpty);
  });

  test('Gemini general chat works standalone; hardware tools stay undeclared', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final raw = await SharedPreferences.getInstance();
    final prefs = RyvoPrefs(raw);
    final secrets = _MemSecrets();
    final bodies = <Map<String, dynamic>>[];
    final gemini = RyvoGeminiClient(
      prefs: prefs,
      secrets: secrets,
      httpClient: MockClient((req) async {
        bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode(<String, dynamic>{
            'candidates': <Map<String, dynamic>>[
              <String, dynamic>{
                'content': <String, dynamic>{
                  'parts': <Map<String, dynamic>>[
                    <String, dynamic>{'text': 'The Moon has moonquakes.'},
                  ],
                },
              },
            ],
          }),
          200,
        );
      }),
    );
    await gemini.init();
    await gemini.saveKey('test-key');

    final june = JuneController(
      prefs: prefs,
      room: null,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: gemini,
    );
    await june.init();

    await june.send('tell me a fun fact about the moon');
    expect(june.messages.last.fromUser, isFalse);
    expect(june.messages.last.text, contains('moonquakes'));

    // The API request never declared hardware-control tools.
    expect(bodies, isNotEmpty);
    for (final body in bodies) {
      expect(body.containsKey('tools'), isFalse);
    }
    final sys = bodies.first['systemInstruction'] as Map<String, dynamic>;
    final sysParts = sys['parts'] as List<dynamic>;
    final systemText = (sysParts.first as Map<String, dynamic>)['text'] as String;
    expect(systemText, contains('No Ryvo room controller is connected'));
  });

  test('Gemini keeps hardware tools when a controller IS authenticated', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final raw = await SharedPreferences.getInstance();
    final prefs = RyvoPrefs(raw);
    final secrets = _MemSecrets()..geminiKey = 'test-key';
    final bodies = <Map<String, dynamic>>[];
    final gemini = RyvoGeminiClient(
      prefs: prefs,
      secrets: secrets,
      httpClient: MockClient((req) async {
        bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode(<String, dynamic>{
            'candidates': <Map<String, dynamic>>[
              <String, dynamic>{
                'content': <String, dynamic>{
                  'parts': <Map<String, dynamic>>[
                    <String, dynamic>{'text': 'Done.'},
                  ],
                },
              },
            ],
          }),
          200,
        );
      }),
    );
    await gemini.init();

    final res = await gemini.chat(
      userText: 'hello',
      ctx: GeminiContext(
        names: const <String>['Light', 'Fan'],
        now: DateTime(2026, 12, 26, 12),
        // Default (authenticated main shell) keeps tools declared.
      ),
      runTool: (_) async => <String, dynamic>{'ok': true},
    );
    expect(res.ok, isTrue);
    expect(bodies.single.containsKey('tools'), isTrue);
  });

  test('June keeps working when the board connection drops mid-session', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ryvo_device_url': 'http://192.168.0.225',
      'ryvo_web_username': 'ryvo',
      'ryvo_device_name': 'Ryvo Room 1',
    });
    final raw = await SharedPreferences.getInstance();
    final prefs = RyvoPrefs(raw);
    final secrets = _MemSecrets()..password = 'good-pass';
    var boardUp = true;
    final posts = <String>[];

    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(
        httpClient: MockClient((req) async {
          if (req.method == 'POST') {
            posts.add(req.url.path);
            return boardUp
                ? http.Response('', 200)
                : http.Response('Server error', 500);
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
    expect(session.isAuthenticated, isTrue);

    final room = RyvoRoomController(
      session: session,
      sse: _FakeSse(),
      enableTimers: false,
    );
    final june = JuneController(
      prefs: prefs,
      room: room,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: _MemSecrets()),
    );
    await june.init();
    expect(june.hardwareAvailable, isTrue);

    // Board goes away mid-session.
    boardUp = false;
    await june.send('turn on the light');
    expect(june.messages.last.text, contains('Could not'));
    expect(june.messages.last.text, isNot(contains('Ryvo controller needs')));

    // June's independent functions are unaffected.
    await june.send('remember that my umbrella is red');
    expect(june.memories.map((m) => m.text), contains('my umbrella is red'));
    expect(june.messages.last.text, isNot(contains('Could not')));
    expect(june.messages, isNotEmpty);
  });

  test('Signing in to a controller restores hardware capability', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final raw = await SharedPreferences.getInstance();
    final prefs = RyvoPrefs(raw);
    final secrets = _MemSecrets();
    var relay1On = false;
    final posts = <String>[];

    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(
        httpClient: MockClient((req) async {
          if (req.method == 'POST') {
            posts.add(req.url.path);
            if (req.url.path == '/switch/Relay%201/turn_on') relay1On = true;
            return http.Response('', 200);
          }
          if (req.url.path == '/switch/Relay%201') {
            return http.Response(
              '{"name":"Relay 1","value":$relay1On}',
              200,
            );
          }
          return http.Response('Not found', 404);
        }),
      ),
      discovery: _FakeDiscovery(),
    );

    final room = RyvoRoomController(
      session: session,
      sse: _FakeSse(),
      enableTimers: false,
    );
    final june = JuneController(
      prefs: prefs,
      room: room,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: _MemSecrets()),
    );
    await june.init();

    // No controller yet: refusal, nothing attempted.
    expect(june.hardwareAvailable, isFalse);
    await june.send('turn on the light');
    expect(june.messages.last.text, JuneLang.noController('en'));
    expect(posts, isEmpty);

    // Controller attaches a test session: capability comes back live.
    final ok = await session.attachMockHttpSessionForTest(
      baseUrl: 'http://192.168.0.225',
      username: 'ryvo',
      password: 'good-pass',
    );
    expect(ok, isTrue);
    expect(june.hardwareAvailable, isTrue);

    await june.send('turn on the light');
    expect(posts, contains('/switch/Relay%201/turn_on'));
    expect(june.messages.last.text, isNot(contains('Ryvo controller')));
    expect(posts.where((p) => p.endsWith('/turn_on')), isNotEmpty);
  });

  test('History is shared across the standalone and controller entry points', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final raw = await SharedPreferences.getInstance();
    final prefs = RyvoPrefs(raw);
    final secrets = _MemSecrets();

    // Standalone June (Open June from sign-in).
    final standalone = _standaloneJune(prefs, secrets);
    await standalone.init();
    await standalone.send('hello from the standalone entry point');
    expect(standalone.messages.last.text, isNot(contains('Ryvo controller')));

    // The authenticated shell builds its June with a room controller, but
    // the SAME persisted history and memory layer.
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
    final shellJune = JuneController(
      prefs: prefs,
      room: RyvoRoomController(
        session: session,
        sse: _FakeSse(),
        enableTimers: false,
      ),
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: secrets),
    );
    await shellJune.init();

    expect(
      shellJune.messages.map((m) => m.text),
      contains('hello from the standalone entry point'),
    );
  });
}
