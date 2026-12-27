// Relay LED Synchronisation (Ryvo Relay-Sync LED V1.0) tests.
//
// Covers the Flutter half of the feature:
//   - SSE state mapping into RelayLedConfig (sync, brightness, map
//     mask, per-LED ON/OFF colours),
//   - the authenticated write methods (the capability layer the
//     settings UI and June must use) posting the exact REST paths,
//   - clamping, mask bit toggling, confirmation readback,
//   - honest failures: no HTTP at all when unauthenticated, loud
//     ok:false when the board does not confirm or is unreachable,
//   - the sequential REST fallback populating the whole config.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/room_state.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecrets implements SecretStore {
  String? pw;
  String? gk;
  String? pk;
  @override
  Future<void> deleteGeminiKey() async => gk = null;
  @override
  Future<void> deletePairKeyHex() async => pk = null;
  @override
  Future<void> deleteLegacyJunePrincipalPasscode() async {}
  @override
  Future<void> deletePassword() async => pw = null;
  @override
  Future<String?> readGeminiKey() async => gk;
  @override
  Future<String?> readPairKeyHex() async => pk;
  @override
  Future<String?> readPassword() async => pw;
  @override
  Future<void> writeGeminiKey(String apiKey) async => gk = apiKey;
  @override
  Future<void> writePairKeyHex(String k) async => pk = k;
  @override
  Future<void> writePassword(String password) async => pw = password;
}

class _NoopDiscovery implements RyvoDiscoveryService {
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
  final eventsCtrl = StreamController<SseEvent>.broadcast();
  final unauthCtrl = StreamController<void>.broadcast();
  final discCtrl = StreamController<void>.broadcast();

  @override
  Stream<SseEvent> get events => eventsCtrl.stream;
  @override
  Stream<void> get onUnauthorized => unauthCtrl.stream;
  @override
  Stream<void> get onDisconnected => discCtrl.stream;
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
    eventsCtrl.close();
    unauthCtrl.close();
    discCtrl.close();
  }

  void pushState(String nameId, Map<String, dynamic> body) {
    eventsCtrl.add(
      SseEvent(
        event: 'state',
        data: jsonEncode(<String, dynamic>{...body, 'name_id': nameId}),
      ),
    );
  }
}

Future<(RyvoSessionController, RyvoRoomController, _FakeSse)> _setup({
  required Future<http.Response> Function(http.Request req) handler,
  bool authenticated = true,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    if (authenticated) ...<String, Object>{
      'ryvo_device_url': 'http://192.168.0.225',
      'ryvo_web_username': 'ryvo',
      'ryvo_device_name': 'Ryvo Room 1',
    },
  });
  final prefs = RyvoPrefs(await SharedPreferences.getInstance());
  final secrets = _MemSecrets()..pw = authenticated ? 'secret' : null;
  final session = RyvoSessionController(
    prefs: prefs,
    secrets: secrets,
    // boot()'s verifyLogin probes GET /switch/Relay%201 before the saved
    // session restores; answer it here so the test handler only sees the
    // traffic its scenario cares about.
    api: RyvoApiClient(
      httpClient: MockClient((req) async {
        if (authenticated &&
            req.method == 'GET' &&
            req.url.path == RyvoConstants.relay1Path) {
          return http.Response('{"name":"Relay 1","value":false}', 200);
        }
        return handler(req);
      }),
    ),
    discovery: _NoopDiscovery(),
  );
  if (authenticated) {
    await session.attachMockHttpSessionForTest(
      baseUrl: 'http://192.168.0.225',
      username: 'ryvo',
      password: 'good-pass',
      deviceName: 'Ryvo Room 1',
    );
  } else {
    await session.boot();
  }
  final sse = _FakeSse();
  final room = RyvoRoomController(
    session: session,
    sse: sse,
    confirmTimeout: const Duration(milliseconds: 350),
    enableTimers: false,
  );
  room.start();
  return (session, room, sse);
}

void main() {
  test('RelayLedConfig value semantics: map bits and colour writes',
      () async {
    final led = RelayLedConfig(
      sync: true,
      brightness: 100,
      mapMask: 255,
    );
    for (var i = 0; i < 8; i++) {
      expect(led.mapped(i), isTrue, reason: 'LED ${i + 1} mapped by default');
    }
    final masked = led.copyWith(mapMask: 0);
    for (var i = 0; i < 8; i++) {
      expect(masked.mapped(i), isFalse);
    }
    expect(RelayLedConfig.mapBit(170, 0), isFalse); // 170 = 0b10101010
    expect(RelayLedConfig.mapBit(170, 1), isTrue);
    expect(RelayLedConfig.mapBit(170, 7), isTrue);

    // withColor writes exactly one slot and leaves the others null.
    final coloured = led.withColor(2, on: true, rgb: 0xFF4488);
    expect(coloured.onColors[2], 0xFF4488);
    expect(coloured.onColors[0], isNull);
    expect(coloured.offColors[2], isNull);
    final off = coloured.withColor(2, on: false, rgb: 0x202040);
    expect(off.offColors[2], 0x202040);
    expect(off.onColors[2], 0xFF4488, reason: 'ON colour untouched');

    // copyWith sentinel: omitted fields stay, explicit null clears.
    expect(led.copyWith().brightness, 100);
    expect(led.copyWith(brightness: null).brightness, isNull);

    // Out-of-range colour writes are ignored by withColor.
    final safe = led.withColor(9, on: true, rgb: 1).withColor(-1, on: true, rgb: 1);
    expect(safe.onColors.every((v) => v == null), isTrue);
  });

  test('SSE applies the complete LED config into RelayLedConfig', () async {
    final (session, room, sse) = await _setup(
      handler: (req) async => http.Response('Not found', 404),
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });
    expect(room.state.relayLed, isNull);

    sse.pushState(
      'switch/${RyvoConstants.entityRelayLedSync}',
      <String, dynamic>{'value': true},
    );
    sse.pushState(
      'number/${RyvoConstants.entityRelayLedBrightness}',
      <String, dynamic>{'value': 60.0},
    );
    sse.pushState(
      'number/${RyvoConstants.entityRelayLedMap}',
      <String, dynamic>{'value': 170.0},
    );
    sse.pushState('number/Relay LED 3 ON', <String, dynamic>{'value': 16729224});
    sse.pushState('number/Relay LED 3 OFF', <String, dynamic>{'value': 131586});
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final led = room.state.relayLed;
    expect(led, isNotNull);
    expect(led!.sync, isTrue);
    expect(led.brightness, 60);
    expect(led.mapMask, 170);
    expect(led.onColors[2], 16729224);
    expect(led.offColors[2], 131586);
    // Unreported colours stay unknown - never invented defaults.
    expect(led.onColors[0], isNull);
    expect(led.offColors[7], isNull);
    // 170 = 0b10101010: odd-numbered LEDs (bit 1,3,5,7) mapped.
    expect(led.mapped(0), isFalse);
    expect(led.mapped(1), isTrue);
  });

  test('setRelayLedColor posts the exact authenticated path and confirms',
      () async {
    final posts = <String>[];
    final (session, room, sse) = await _setup(
      handler: (req) async {
        if (req.method == 'POST') {
          posts.add('${req.url.path}${req.url.query.isNotEmpty ? '?${req.url.query}' : ''}');
          return http.Response('', 200);
        }
        return http.Response('Not found', 404);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    final res = room.setRelayLedColor(2, on: true, rgb: 0xFF4488);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    sse.pushState('number/Relay LED 3 ON', <String, dynamic>{'value': 0xFF4488});
    final ok = await res;

    expect(ok.ok, isTrue);
    expect(posts, <String>['/number/Relay%20LED%203%20ON/set?value=16729224']);
    expect(room.state.relayLed!.onColors[2], 0xFF4488);
  });

  test('colour writes clamp to 0x00RRGGBB before posting', () async {
    final posts = <String>[];
    final (session, room, sse) = await _setup(
      handler: (req) async {
        if (req.method == 'POST') {
          posts.add('${req.url.path}?${req.url.query}');
          return http.Response('', 200);
        }
        return http.Response('Not found', 404);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    final res = room.setRelayLedColor(0, on: false, rgb: 99999999);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    sse.pushState('number/Relay LED 1 OFF', <String, dynamic>{'value': 16777215});
    final ok = await res;

    expect(ok.ok, isTrue);
    expect(posts.single, '/number/Relay%20LED%201%20OFF/set?value=16777215');
  });

  test('setRelayLedBrightness posts the clamped percent and confirms',
      () async {
    final posts = <String>[];
    final (session, room, sse) = await _setup(
      handler: (req) async {
        if (req.method == 'POST') {
          posts.add('${req.url.path}?${req.url.query}');
          return http.Response('', 200);
        }
        return http.Response('Not found', 404);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    var res = room.setRelayLedBrightness(60);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    sse.pushState(
      'number/${RyvoConstants.entityRelayLedBrightness}',
      <String, dynamic>{'value': 60.0},
    );
    expect((await res).ok, isTrue);

    res = room.setRelayLedBrightness(500); // clamped to 100
    await Future<void>.delayed(const Duration(milliseconds: 50));
    sse.pushState(
      'number/${RyvoConstants.entityRelayLedBrightness}',
      <String, dynamic>{'value': 100.0},
    );
    expect((await res).ok, isTrue);

    expect(posts, <String>[
      '/number/Relay%20LED%20Brightness/set?value=60',
      '/number/Relay%20LED%20Brightness/set?value=100',
    ]);
    expect(room.state.relayLed!.brightness, 100);
  });

  test('setRelayLedEnabled toggles exactly one map bit', () async {
    final posts = <String>[];
    final (session, room, sse) = await _setup(
      handler: (req) async {
        if (req.method == 'POST') {
          posts.add('${req.url.path}?${req.url.query}');
          return http.Response('', 200);
        }
        return http.Response('Not found', 404);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    // Seed map = 255 via SSE, then unmap LED 3 (bit 2): 255 -> 251.
    sse.pushState(
      'number/${RyvoConstants.entityRelayLedMap}',
      <String, dynamic>{'value': 255.0},
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));

    var res = room.setRelayLedEnabled(2, enabled: false);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    sse.pushState(
      'number/${RyvoConstants.entityRelayLedMap}',
      <String, dynamic>{'value': 251.0},
    );
    expect((await res).ok, isTrue);
    expect(room.state.relayLed!.mapMask, 251);
    expect(room.state.relayLed!.mapped(2), isFalse);

    // Remap from a clean 0: enabling LED 3 sets bit 2 -> 4.
    sse.pushState(
      'number/${RyvoConstants.entityRelayLedMap}',
      <String, dynamic>{'value': 0.0},
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    res = room.setRelayLedEnabled(2, enabled: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    sse.pushState(
      'number/${RyvoConstants.entityRelayLedMap}',
      <String, dynamic>{'value': 4.0},
    );
    expect((await res).ok, isTrue);
    expect(room.state.relayLed!.mapMask, 4);

    expect(posts, <String>[
      '/number/Relay%20LED%20Map/set?value=251',
      '/number/Relay%20LED%20Map/set?value=4',
    ]);

    // Invalid channel is rejected without any HTTP traffic.
    posts.clear();
    final bad = await room.setRelayLedEnabled(8, enabled: true);
    expect(bad.ok, isFalse);
    expect(posts, isEmpty);
  });

  test('setRelayLedSync posts the switch action and confirms', () async {
    final posts = <String>[];
    final (session, room, sse) = await _setup(
      handler: (req) async {
        if (req.method == 'POST') {
          posts.add(req.url.path);
          return http.Response('', 200);
        }
        return http.Response('Not found', 404);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    final res = room.setRelayLedSync(on: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    sse.pushState(
      'switch/${RyvoConstants.entityRelayLedSync}',
      <String, dynamic>{'value': true},
    );
    final ok = await res;

    expect(ok.ok, isTrue);
    expect(posts.single, '/switch/Relay%20LED%20Sync/turn_on');
    expect(room.state.relayLed!.sync, isTrue);
  });

  test('unconfirmed LED writes never report success', () async {
    final (session, room, sse) = await _setup(
      handler: (req) async {
        // Board accepts the POST but never changes state.
        if (req.method == 'POST') return http.Response('', 200);
        return http.Response('{"value": false}', 200);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    final res = await room.setRelayLedSync(on: true);
    expect(res.ok, isFalse);
    expect(room.errorMessage, contains('did not confirm'));
    // No optimistic flip: displayed state stays at the board's true value
    // until confirmation (controller safety rule 4).
    expect(room.state.relayLed?.sync, isFalse);
  });

  test('unreachable boards report honest failures', () async {
    final (session, room, sse) = await _setup(
      handler: (req) async => http.Response('Service down', 503),
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    final res = await room.setRelayLedBrightness(60);
    expect(res.ok, isFalse);
    expect(room.errorMessage, contains('Could not update'));
  });

  test('without an authenticated session LED writes are honest no-ops',
      () async {
    var httpCalls = 0;
    final (session, room, sse) = await _setup(
      authenticated: false,
      handler: (req) async {
        httpCalls++;
        return http.Response('Not found', 404);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    expect(session.isAuthenticated, isFalse);

    final results = <ActionResult>[
      await room.setRelayLedSync(on: true),
      await room.setRelayLedBrightness(60),
      await room.setRelayLedMap(255),
      await room.setRelayLedEnabled(0, enabled: true),
      await room.setRelayLedColor(0, on: true, rgb: 65280),
    ];
    for (final r in results) {
      expect(r.ok, isFalse, reason: r.message);
      expect(r.message, 'Not connected to Ryvo.');
    }
    expect(httpCalls, 0, reason: 'no HTTP traffic without credentials');
    expect(room.state.relayLed, isNull, reason: 'no fake config invented');
  });

  test('sequential REST fallback populates the whole RelayLedConfig',
      () async {
    final (session, room, sse) = await _setup(
      handler: (req) async {
        final p = req.url.path;
        if (req.method != 'GET') return http.Response('', 200);
        if (p == '/switch/${Uri.encodeComponent(RyvoConstants.entityRelayLedSync)}') {
          return http.Response('{"name":"Relay LED Sync","value":true}', 200);
        }
        if (p == '/number/${Uri.encodeComponent(RyvoConstants.entityRelayLedBrightness)}') {
          return http.Response('{"value":60.0}', 200);
        }
        if (p == '/number/${Uri.encodeComponent(RyvoConstants.entityRelayLedMap)}') {
          return http.Response('{"value":170.0}', 200);
        }
        final cm = RegExp(
          r'^/number/Relay%20LED%20([1-8])%20(ON|OFF)$',
        ).firstMatch(p);
        if (cm != null) {
          final ch = int.parse(cm.group(1)!) - 1;
          final isOn = cm.group(2) == 'ON';
          // Distinct per-LED values so slot mapping is verifiable.
          final v = isOn ? 65280 + ch : ch * 0x010101;
          return http.Response('{"value":$v.0}', 200);
        }
        if (p.startsWith('/switch/') || p.startsWith('/binary_sensor/')) {
          return http.Response('{"value":false}', 200);
        }
        if (p.startsWith('/text')) {
          return http.Response('{"state":""}', 200);
        }
        return http.Response('{"value":0.0}', 200);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    await room.sequentialFallbackRefresh();

    final led = room.state.relayLed;
    expect(led, isNotNull);
    expect(led!.sync, isTrue);
    expect(led.brightness, 60);
    expect(led.mapMask, 170);
    for (var i = 0; i < 8; i++) {
      expect(led.onColors[i], 65280 + i, reason: 'LED ${i + 1} ON slot');
      expect(led.offColors[i], i * 0x010101, reason: 'LED ${i + 1} OFF slot');
    }
  });
}
