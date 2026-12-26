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
import 'package:ryvo/core/routine_codec.dart';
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
}

Future<(RyvoSessionController, RyvoRoomController, _FakeSse)> _setup({
  required Future<http.Response> Function(http.Request req) handler,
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
    confirmTimeout: const Duration(milliseconds: 350),
    enableTimers: false,
  );
  room.start();
  return (session, room, sse);
}

void main() {
  test('all-on timer refuses without confirmed: true and sends atomic command when confirmed', () async {
    final posts = <String>[];
    var activeJson = '[]';
    final (session, room, sse) = await _setup(
      handler: (req) async {
        final full = '${req.url.path}${req.url.hasQuery ? '?${req.url.query}' : ''}';
        if (req.url.path == '/switch/Relay%201') {
          return http.Response('{"name":"Relay 1","value":false}', 200);
        }
        if (req.method == 'POST' && req.url.path == '/text/Timer%20Command/set') {
          posts.add(full);
          final val = req.url.queryParameters['value']!;
          final parts = val.split('|');
          final t = int.parse(parts[0]);
          final a = int.parse(parts[1]);
          final s = int.parse(parts[2]);
          if (s == 0) {
            activeJson = '[]';
          } else if (t == 9) {
            activeJson = jsonEncode(<Map<String, int>>[
              for (var ch = 1; ch <= 8; ch++) <String, int>{'ch': ch, 'act': a, 'rem': s},
            ]);
          } else {
            activeJson = '[{"ch":$t,"act":$a,"rem":$s}]';
          }
          return http.Response('', 200);
        }
        if (req.method == 'POST' && req.url.path == '/button/Timer%20Cancel%20All/press') {
          posts.add(req.url.path);
          activeJson = '[]';
          return http.Response('', 200);
        }
        if (req.method == 'GET' && req.url.path == '/text_sensor/Active%20Timers') {
          return http.Response(jsonEncode(<String, String>{'state': activeJson}), 200);
        }
        return http.Response('Not found', 404);
      },
    );
    addTearDown(() {
      room.dispose();
      session.dispose();
      sse.dispose();
    });

    final refused = await room.setTimer(target: 9, turnOn: true, seconds: 300);
    expect(refused.ok, isFalse);
    expect(posts, isEmpty);

    final fanOff = await room.setTimer(target: 2, turnOn: false, seconds: 600);
    expect(fanOff.ok, isTrue);
    expect(posts.last, '/text/Timer%20Command/set?value=2%7C0%7C600');
    expect(room.state.timers.single.channel, 2);

    final cancelled = await room.cancelTimer(2);
    expect(cancelled.ok, isTrue);
    expect(posts.last, '/text/Timer%20Command/set?value=2%7C0%7C0');
    expect(room.state.timers, isEmpty);

    final allOnOk = await room.setTimer(
      target: 9,
      turnOn: true,
      seconds: 120,
      confirmed: true,
    );
    expect(allOnOk.ok, isTrue);
    expect(room.state.timers, hasLength(8));

    final cancelAll = await room.cancelAllTimers();
    expect(cancelAll.ok, isTrue);
    expect(room.state.timers, isEmpty);
  });

  test('routine save detects silent HTTP-200 drop, run/stop/queue cancel confirm cleanly', () async {
    var slot1 = '';
    var dropNextSave = true;
    var runningSlot = -1;
    var queued = 0;

    final (session, room, sse) = await _setup(
      handler: (req) async {
        final p = req.url.path;
        if (p == '/switch/Relay%201') {
          return http.Response('{"name":"Relay 1","value":false}', 200);
        }
        if (req.method == 'POST' && p == '/text/Routine%20Slot%201/set') {
          if (!dropNextSave) {
            slot1 = req.url.queryParameters['value'] ?? '';
          }
          return http.Response('', 200);
        }
        if (req.method == 'GET' && p == '/text/Routine%20Slot%201') {
          return http.Response(jsonEncode(<String, String>{'state': slot1}), 200);
        }
        if (req.method == 'POST' && p == '/button/Routine%20Run%201/press') {
          runningSlot = 0;
          return http.Response('', 200);
        }
        if (req.method == 'POST' && p == '/button/Routine%20Queue%20Cancel/press') {
          queued = 0;
          return http.Response('', 200);
        }
        if (req.method == 'POST' && p == '/button/Routine%20Stop/press') {
          runningSlot = -1;
          queued = 0;
          return http.Response('', 200);
        }
        if (req.method == 'GET' && p == '/text_sensor/Routine%20State') {
          final runJson = runningSlot >= 0
              ? '{"slot":$runningSlot,"name":"good night","step":0,"of":2,"wait":0}'
              : 'null';
          return http.Response(
            jsonEncode(<String, String>{
              'state': '{"sync":0,"clk":"","q":$queued,"run":$runJson}',
            }),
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

    final dropped = await room.saveRoutine(
      slot: 0,
      name: 'good night',
      steps: const <RoutineStep>[
        RoutineStep.switchAction(channel: 1, turnOn: false),
        RoutineStep.wait(waitSeconds: 30),
      ],
    );
    expect(dropped.ok, isFalse);

    dropNextSave = false;
    final saved = await room.saveRoutine(
      slot: 0,
      name: 'good night',
      steps: const <RoutineStep>[
        RoutineStep.switchAction(channel: 1, turnOn: false),
        RoutineStep.wait(waitSeconds: 30),
      ],
    );
    expect(saved.ok, isTrue);
    expect(room.state.routines[0]?.name, 'good night');

    final ran = await room.runRoutine(0);
    expect(ran.ok, isTrue);
    expect(room.state.routineStatus?.runningSlot, 0);

    queued = 2;
    final qCleared = await room.cancelRoutineQueue();
    expect(qCleared.ok, isTrue);
    expect(room.state.routineStatus?.queuedCount, 0);

    final stopped = await room.stopRoutines();
    expect(stopped.ok, isTrue);
    expect(room.state.routineStatus?.isRunning, isFalse);

    final deleted = await room.deleteRoutine(0);
    expect(deleted.ok, isTrue);
    expect(room.state.routines[0], isNull);
  });
}
