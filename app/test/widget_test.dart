import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/main.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemorySecretStore implements SecretStore {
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
  final _devicesCtrl = StreamController<List<DiscoveredDevice>>.broadcast();
  final _errorsCtrl = StreamController<String>.broadcast();
  List<DiscoveredDevice> seed = const <DiscoveredDevice>[];

  @override
  Stream<List<DiscoveredDevice>> get devicesStream => _devicesCtrl.stream;
  @override
  Stream<String> get errorsStream => _errorsCtrl.stream;
  @override
  Future<void> start() async => _devicesCtrl.add(seed);
  @override
  Future<void> stop() async {}
  @override
  void dispose() {
    _devicesCtrl.close();
    _errorsCtrl.close();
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

  void push(String event, Map<String, dynamic> payload) {
    eventsCtrl.add(SseEvent(event: event, data: jsonEncode(payload)));
  }
}

void main() {
  testWidgets(
    'Stage 2 login, live SSE Room Plate, All On confirm, All Off Routine Stop',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final rawPrefs = await SharedPreferences.getInstance();
      final prefs = RyvoPrefs(rawPrefs);
      final secrets = _MemorySecretStore();
      final discovery = _FakeDiscovery();
      final validAuth = 'Basic ${base64Encode(utf8.encode('ryvo:good-pass'))}';
      final relays = List<bool>.filled(8, false)..[0] = true;
      final postPaths = <String>[];
      _FakeSse? activeSse;

      final mockHttp = MockClient((req) async {
        if (req.headers['Authorization'] != validAuth) {
          return http.Response('Unauthorized', 401);
        }
        final p = req.url.path;
        if (req.method == 'POST') {
          postPaths.add(p);
          if (p == '/button/Routine%20Stop/press') {
            return http.Response('', 200);
          }
          final onM = RegExp(r'^/switch/Relay%20([1-8])/turn_on$').firstMatch(p);
          if (onM != null) {
            relays[int.parse(onM.group(1)!) - 1] = true;
            return http.Response('', 200);
          }
          final offM = RegExp(r'^/switch/Relay%20([1-8])/turn_off$').firstMatch(p);
          if (offM != null) {
            relays[int.parse(offM.group(1)!) - 1] = false;
            return http.Response('', 200);
          }
          return http.Response('', 200);
        }
        if (p == '/text_sensor/Routine%20State') {
          return http.Response(
            '{"state":"{\\"sync\\":1,\\"clk\\":\\"12:00:00\\",\\"q\\":0,\\"run\\":null}"}',
            200,
          );
        }
        final gM = RegExp(r'^/switch/Relay%20([1-8])$').firstMatch(p);
        if (gM != null) {
          final idx = int.parse(gM.group(1)!) - 1;
          return http.Response(
            '{"name":"Relay ${idx + 1}","value":${relays[idx]}}',
            200,
          );
        }
        if (p == '/update/Firmware%20Update') {
          return http.Response(
            '{"current_version":"1.0.0","state":"NO UPDATE"}',
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      discovery.seed = const <DiscoveredDevice>[
        DiscoveredDevice(
          serviceName: 'ryvo-room1',
          ip: '192.168.0.225',
          httpPort: 80,
          friendlyName: 'Ryvo Room 1',
          projectName: 'ryvo.room1',
          projectVersion: '1.0.0',
        ),
      ];

      final ctrl = RyvoSessionController(
        prefs: prefs,
        secrets: secrets,
        api: RyvoApiClient(httpClient: mockHttp),
        discovery: discovery,
      );

      await tester.pumpWidget(
        RyvoApp(
          controller: ctrl,
          enableRoomTimers: false,
          sseFactory: () {
            activeSse = _FakeSse();
            return activeSse!;
          },
        ),
      );
      await ctrl.boot();
      await tester.pumpAndSettle();

      // Lower the arc to reveal the Ryvo connect & sign-in panel.
      await tester.tap(find.byKey(const ValueKey<String>('arc-hit-lower')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ryvo Room 1'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(2), 'good-pass');
      await tester.ensureVisible(find.text('SIGN IN & VERIFY'));
      await tester.tap(find.text('SIGN IN & VERIFY'));
      await tester.pumpAndSettle();

      // Password persisted ONLY in SecretStore.
      expect(secrets.password, 'good-pass');
      for (final k in rawPrefs.getKeys()) {
        expect('${rawPrefs.get(k)}', isNot(contains('good-pass')));
      }

      // Push live SSE ping + sensor + hidden-mask + relay states.
      activeSse!.push('ping', <String, dynamic>{
        'title': 'Ryvo Room 1',
        'uptime': 15120,
      });
      activeSse!.push('state', <String, dynamic>{
        'name_id': 'number/Hidden Switches',
        'value': 0xF0, // hide spares 5..8
      });
      activeSse!.push('state', <String, dynamic>{
        'name_id': 'binary_sensor/BME280 Connected',
        'value': true,
      });
      activeSse!.push('state', <String, dynamic>{
        'name_id': 'sensor/Room Temperature',
        'value': 27.4,
      });
      activeSse!.push('state', <String, dynamic>{
        'name_id': 'sensor/Room Humidity',
        'value': 58,
      });
      activeSse!.push('state', <String, dynamic>{
        'name_id': 'sensor/MQ-2 Voltage',
        'value': 1.12,
      });
      for (var i = 1; i <= 8; i++) {
        activeSse!.push('state', <String, dynamic>{
          'name_id': 'switch/Relay $i',
          'value': relays[i - 1],
        });
      }
      await tester.pumpAndSettle();

      expect(find.text('LIVE · SSE'), findsOneWidget);
      expect(find.text('27.4 °C'), findsOneWidget);
      expect(find.text('58%'), findsOneWidget);
      expect(find.text('1.12 V'), findsOneWidget);
      expect(find.text('Not a safety alarm'), findsOneWidget);
      expect(find.text('1 / 4 ON'), findsOneWidget);
      expect(find.text('Spare 5'), findsNothing);

      // All On requires confirmation first (zero POSTs sent).
      await tester.ensureVisible(find.text('ALL ON'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ALL ON'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Turn on all 8 switches?'),
        findsOneWidget,
      );
      expect(postPaths, isEmpty);

      await tester.ensureVisible(find.text('CANCEL'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CANCEL'));
      await tester.pumpAndSettle();
      expect(postPaths, isEmpty);

      // All Off presses Routine Stop first, then turns all 8 off.
      await tester.ensureVisible(find.text('ALL OFF'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ALL OFF'));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(postPaths.first, '/button/Routine%20Stop/press');
      expect(find.text('0 / 4 ON'), findsOneWidget);
      expect(
        find.text('Confirmed: routines stopped & all 8 OFF'),
        findsOneWidget,
      );

      // Toggle light/dark theme.
      final before = ctrl.themeMode;
      await tester.tap(find.byTooltip('Toggle light or dark mode'));
      await tester.pumpAndSettle();
      expect(ctrl.themeMode, isNot(before));

      // Sign out wipes password from SecretStore.
      await tester.tap(find.byTooltip('Connection & security'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SIGN OUT'));
      await tester.pumpAndSettle();
      expect(secrets.password, isNull);
    },
  );

  testWidgets(
    'Saved credentials failing with 401 never enter main screen',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'ryvo_device_url': 'http://192.168.0.225',
        'ryvo_web_username': 'ryvo',
        'ryvo_device_name': 'Ryvo Room 1',
      });
      final rawPrefs = await SharedPreferences.getInstance();
      final secrets = _MemorySecretStore()..password = 'stale-pass';
      final ctrl = RyvoSessionController(
        prefs: RyvoPrefs(rawPrefs),
        secrets: secrets,
        api: RyvoApiClient(
          httpClient: MockClient((_) async => http.Response('Denied', 401)),
        ),
        discovery: _FakeDiscovery(),
      );

      await tester.pumpWidget(RyvoApp(controller: ctrl, enableRoomTimers: false));
      await ctrl.boot();
      await tester.pumpAndSettle();

      expect(find.text('SIGN IN & VERIFY'), findsOneWidget);
      expect(
        find.text('Login rejected. Check your Ryvo username and password.'),
        findsOneWidget,
      );
      expect(find.text('LIVE · SSE'), findsNothing);
    },
  );

  testWidgets(
    'Stage 3 renders active timer, SNTP warning, and confirms all-on timer',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues(<String, Object>{
        'ryvo_device_url': 'http://192.168.0.225',
        'ryvo_web_username': 'ryvo',
        'ryvo_device_name': 'Ryvo Room 1',
      });
      final rawPrefs = await SharedPreferences.getInstance();
      final secrets = _MemorySecretStore()..password = 'good-pass';
      final timerPosts = <String>[];
      _FakeSse? activeSse;

      final ctrl = RyvoSessionController(
        prefs: RyvoPrefs(rawPrefs),
        secrets: secrets,
        api: RyvoApiClient(
          httpClient: MockClient((req) async {
            if (req.method == 'POST' &&
                req.url.path == '/text/Timer%20Command/set') {
              timerPosts.add('${req.url.queryParameters['value']}');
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

      await tester.pumpWidget(
        RyvoApp(
          controller: ctrl,
          enableRoomTimers: false,
          sseFactory: () {
            activeSse = _FakeSse();
            return activeSse!;
          },
        ),
      );
      await ctrl.boot();
      await tester.pumpAndSettle();

      activeSse!.push('state', <String, dynamic>{
        'name_id': 'text_sensor/Active Timers',
        'state': '[{"ch":2,"act":0,"rem":582}]',
      });
      activeSse!.push('state', <String, dynamic>{
        'name_id': 'text_sensor/Routine State',
        'state': '{"sync":0,"clk":"","q":0,"run":null}',
      });
      activeSse!.push('state', <String, dynamic>{
        'name_id': 'text/Routine Slot 1',
        'state': 'sleep|-|1:0,w30,0:0',
      });
      await tester.pumpAndSettle();

      expect(find.text('ACTIVE ESP32 TIMERS'), findsOneWidget);
      expect(find.textContaining('Fan OFF in'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Time not synced'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Time not synced'), findsOneWidget);
      expect(find.text('sleep'), findsOneWidget);

      // Two-tap armed delete starts at Confirm? without sending anything yet.
      await tester.scrollUntilVisible(
        find.text('Delete'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm?'), findsOneWidget);

      // Open Timer sheet, pick All 8 switches + TURN ON -> asks confirmation.
      await tester.scrollUntilVisible(
        find.text('TIMER'),
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('TIMER'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('TIMER'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<int>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('All 8 switches').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('TURN ON'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SET TIMER'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Schedule all 8 switches ON'),
        findsOneWidget,
      );
      expect(timerPosts, isEmpty);
    },
  );

  testWidgets('Launch splash holds for at least 1.6s before transitioning', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final ctrl = RyvoSessionController(
      prefs: prefs,
      secrets: _MemorySecretStore(),
      api: RyvoApiClient(
        httpClient: MockClient((_) async => http.Response('{}', 401)),
      ),
      discovery: _FakeDiscovery(),
    );

    await tester.pumpWidget(
      RyvoApp(
        controller: ctrl,
        enableRoomTimers: false,
        minSplashDuration: const Duration(milliseconds: 1600),
      ),
    );
    await ctrl.boot();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey<String>('gate-boot')), findsOneWidget);
    final rot1 = tester.widget<RotationTransition>(
      find.byType(RotationTransition).first,
    ).turns.value;
    await tester.pump(const Duration(milliseconds: 600));
    final rot2 = tester.widget<RotationTransition>(
      find.byType(RotationTransition).first,
    ).turns.value;
    expect(rot2, isNot(equals(rot1)));
    expect(find.byKey(const ValueKey<String>('arc-hit-upper')), findsNothing);

    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey<String>('arc-hit-upper')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('arc-hit-lower')), findsOneWidget);
  });
}
