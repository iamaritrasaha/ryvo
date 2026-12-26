import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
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
  String? junePass;
  @override
  Future<String?> readJunePrincipalPasscode() async => junePass;
  @override
  Future<void> writeJunePrincipalPasscode(String p) async => junePass = p;
  @override
  Future<void> deleteJunePrincipalPasscode() async => junePass = null;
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
  Duration confirmTimeout = const Duration(milliseconds: 350),
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'ryvo_device_url': 'http://192.168.0.225',
    'ryvo_web_username': 'ryvo',
    'ryvo_device_name': 'Ryvo Room 1',
  });
  final prefs = RyvoPrefs(await SharedPreferences.getInstance());
  final secrets = _MemSecrets()..pw = 'secret';
  final session = RyvoSessionController(
    prefs: prefs,
    secrets: secrets,
    api: RyvoApiClient(httpClient: MockClient(handler)),
    discovery: _NoopDiscovery(),
  );
  await session.boot();
  final sse = _FakeSse();
  final room = RyvoRoomController(
    session: session,
    sse: sse,
    confirmTimeout: confirmTimeout,
    enableTimers: false,
  );
  room.start();
  return (session, room, sse);
}

void main() {
  test('never flips switch state until board confirms', () async {
    final calls = <String>[];
    var boardRelay1 = false;
    final (session, room, sse) = await _setup(
      handler: (req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.url.path == '/switch/Relay%201' && req.method == 'GET') {
          return http.Response(
            '{"name":"Relay 1","value":$boardRelay1}',
            200,
          );
        }
        if (req.url.path == '/switch/Relay%201/turn_on' &&
            req.method == 'POST') {
          // Simulate board accepting HTTP 200 WITHOUT changing state yet!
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

    final failRes = await room.toggleRelay(0);
    expect(failRes.ok, isFalse);
    expect(room.state.relays[0], isFalse);
    expect(room.errorMessage, contains('did not confirm'));

    // Now simulate board confirming via SSE after HTTP 200.
    boardRelay1 = true;
    final okFuture = room.toggleRelay(0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    sse.pushState('switch/Relay 1', <String, dynamic>{'value': true});
    final okRes = await okFuture;
    expect(okRes.ok, isTrue);
    expect(room.state.relays[0], isTrue);
  });

  test('All On refuses execution unless confirmed: true', () async {
    final posts = <String>[];
    final (session, room, sse) = await _setup(
      handler: (req) async {
        if (req.method == 'POST') posts.add(req.url.path);
        if (req.url.path == '/switch/Relay%201') {
          return http.Response('{"name":"Relay 1","value":false}', 200);
        }
        return http.Response('Not found', 404);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    final res = await room.setAllRelays(turnOn: true);
    expect(res.ok, isFalse);
    expect(posts, isEmpty);
  });

  test('All Off presses Routine Stop FIRST, confirms idle, then turns all 8 off', () async {
    final postOrder = <String>[];
    final relayStates = List<bool>.filled(8, true);
    var routineRunning = true;
    var queued = 2;

    final (session, room, sse) = await _setup(
      handler: (req) async {
        final p = req.url.path;
        if (req.method == 'POST') {
          postOrder.add(p);
          expect(req.headers['Content-Length'], '0');
          if (p == '/button/Routine%20Stop/press') {
            routineRunning = false;
            queued = 0;
            return http.Response('', 200);
          }
          final m = RegExp(r'^/switch/Relay%20([1-8])/turn_off$').firstMatch(p);
          if (m != null) {
            relayStates[int.parse(m.group(1)!) - 1] = false;
            return http.Response('', 200);
          }
        }
        if (p == '/text_sensor/Routine%20State') {
          final body = routineRunning
              ? '{"sync":1,"clk":"12:00:00","q":$queued,"run":{"slot":0,"name":"night"}}'
              : '{"sync":1,"clk":"12:00:01","q":0,"run":null}';
          return http.Response(jsonEncode(<String, String>{'state': body}), 200);
        }
        final gm = RegExp(r'^/switch/Relay%20([1-8])$').firstMatch(p);
        if (gm != null) {
          final idx = int.parse(gm.group(1)!) - 1;
          return http.Response(
            '{"name":"Relay ${idx + 1}","value":${relayStates[idx]}}',
            200,
          );
        }
        return http.Response('Not found', 404);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    final res = await room.setAllRelays(turnOn: false);
    expect(res.ok, isTrue);
    expect(res.routinesStopConfirmed, isTrue);
    expect(postOrder.first, '/button/Routine%20Stop/press');
    expect(postOrder.length, 9);
    expect(room.state.relays.every((v) => v == false), isTrue);
    expect(room.noticeMessage, contains('routines stopped'));
  });

  test('All Off still turns relays off if Routine Stop fails, reporting loudly', () async {
    final relayStates = List<bool>.filled(8, true);
    final (session, room, sse) = await _setup(
      handler: (req) async {
        final p = req.url.path;
        if (req.method == 'POST') {
          if (p == '/button/Routine%20Stop/press') {
            return http.Response('Error', 500);
          }
          final m = RegExp(r'^/switch/Relay%20([1-8])/turn_off$').firstMatch(p);
          if (m != null) {
            relayStates[int.parse(m.group(1)!) - 1] = false;
            return http.Response('', 200);
          }
        }
        final gm = RegExp(r'^/switch/Relay%20([1-8])$').firstMatch(p);
        if (gm != null) {
          final idx = int.parse(gm.group(1)!) - 1;
          return http.Response(
            '{"name":"Relay ${idx + 1}","value":${relayStates[idx]}}',
            200,
          );
        }
        return http.Response('Not found', 404);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    final res = await room.setAllRelays(turnOn: false);
    expect(res.ok, isFalse);
    expect(res.routinesStopConfirmed, isFalse);
    expect(room.state.relays.every((v) => v == false), isTrue);
    expect(room.errorMessage, contains('Routine Stop could not be confirmed'));
  });

  test('saveSwitchNames enforces 200-byte UTF-8 cap and detects silent drop', () async {
    var postCount = 0;
    var boardNames = 'Light|Fan|Spare 3|Spare 4|Spare 5|Spare 6|Spare 7|Spare 8';
    final (session, room, sse) = await _setup(
      handler: (req) async {
        if (req.url.path == '/switch/Relay%201') {
          return http.Response('{"name":"Relay 1","value":false}', 200);
        }
        if (req.method == 'POST' && req.url.path == '/text/Switch%20Names/set') {
          postCount++;
          // Simulate ESPHome returning 200 while silently dropping the value.
          return http.Response('', 200);
        }
        if (req.method == 'GET' && req.url.path == '/text/Switch%20Names') {
          return http.Response(
            jsonEncode(<String, String>{'state': boardNames}),
            200,
          );
        }
        return http.Response('Not found', 404);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    final tooLong = await room.saveSwitchNames(List<String>.filled(8, 'আলোকিতবাতি'));
    expect(tooLong.ok, isFalse);
    expect(postCount, 0);

    final dropped = await room.saveSwitchNames(
      <String>['Lamp', ...RyvoConstants.defaultSwitchNames.skip(1)],
    );
    expect(dropped.ok, isFalse);
    expect(postCount, 1);
    expect(room.state.names[0], 'Light');
  });
}
