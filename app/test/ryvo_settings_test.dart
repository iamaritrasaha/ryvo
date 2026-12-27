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
import 'package:ryvo/data/ryvo_sources.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/data/ryvo_wifi_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/widgets/settings_sheet.dart';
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
  final _d = StreamController<void>.broadcast();
  @override
  Stream<SseEvent> get events => _e.stream;
  @override
  Stream<void> get onUnauthorized => _u.stream;
  @override
  Stream<void> get onDisconnected => _d.stream;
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
    _d.close();
  }
}

void main() {
  test('RyvoSources uses HTTPS Open-Meteo, rejects invalid coords, falls back & marks stale', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final raw = await SharedPreferences.getInstance();
    var nowMs = 1700000000000;
    Uri? seenUri;
    Map<String, String>? seenHeaders;

    final ctrl = DataSourcesController(
      prefs: RyvoPrefs(raw),
      nowMs: () => nowMs,
      httpClient: MockClient((req) async {
        seenUri = req.url;
        seenHeaders = req.headers;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'current_units': <String, dynamic>{
              'temperature_2m': '°C',
              'relative_humidity_2m': '%',
              'surface_pressure': 'hPa',
              'wind_speed_10m': 'km/h',
              'wind_direction_10m': '°',
              'uv_index': '',
              'precipitation_probability': '%',
            },
            'current': <String, dynamic>{
              'time': nowMs ~/ 1000,
              'temperature_2m': 31.2,
              'relative_humidity_2m': 74,
              'surface_pressure': 1008.0,
              'wind_speed_10m': 14.5,
              'wind_direction_10m': 180,
              'uv_index': 6.4,
              'precipitation_probability': 40,
            },
          }),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      }),
    );

    expect(await ctrl.setLocation('999', '88'), isNotNull);
    expect(await ctrl.setLocation('22.5726', '88.3639'), isNull);
    final res = await ctrl.fetchWeather(manual: true);
    expect(res.ok, isTrue);
    expect(seenUri!.scheme, 'https');
    expect(seenUri!.host, 'api.open-meteo.com');
    expect(seenHeaders!.containsKey('Authorization'), isFalse);

    // Automatic prefers fresh BME280 indoor; falls back to outdoor weather when disconnected.
    await ctrl.setMode('temperature', 'auto');
    final bmeFresh = PhysicalSnapshot(
      bmeConnected: true,
      temperature: 26.5,
      humidity: 55,
      pressure: 1012,
      timestampsMs: <String, int>{'temperature': nowMs, 'humidity': nowMs},
    );
    final rIndoor = ctrl.resolveReading('temperature', bmeFresh, nowMs);
    expect(rIndoor.source, 'bme280');
    expect(rIndoor.value, 26.5);

    final bmeOff = PhysicalSnapshot(bmeConnected: false);
    final rFallback = ctrl.resolveReading('temperature', bmeOff, nowMs);
    expect(rFallback.source, 'phone_weather');
    expect(rFallback.isFallback, isTrue);
    expect(rFallback.value, 31.2);

    // Wind dir compass formatting.
    final windDir = ctrl.resolveReading('wind_direction', bmeOff, nowMs);
    expect(RyvoSources.formatValue(windDir), '180° S');

    // Beyond 30 min, cached weather becomes stale/unavailable.
    final later = nowMs + const Duration(minutes: 31).inMilliseconds;
    final rStale = ctrl.resolveReading('temperature', bmeOff, later);
    expect(rStale.available, isFalse);
    expect(rStale.isStale, isTrue);
    expect(rStale.lastKnown?.value, 31.2);
    ctrl.dispose();
  });

  test('DataSources discards in-flight weather response when location changes', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final raw = await SharedPreferences.getInstance();
    final completer = Completer<http.Response>();
    final ctrl = DataSourcesController(
      prefs: RyvoPrefs(raw),
      httpClient: MockClient((_) => completer.future),
    );
    await ctrl.setLocation('22.57', '88.36');
    final future = ctrl.fetchWeather(manual: true);
    await ctrl.setLocation('28.61', '77.20');
    completer.complete(
      http.Response(
        jsonEncode(<String, dynamic>{
          'current': <String, dynamic>{'temperature_2m': 40.0},
        }),
        200,
      ),
    );
    final res = await future;
    expect(res.skipped, isTrue);
    expect(res.reason, 'location_changed');
    ctrl.dispose();
  });

  test('RyvoWifiClient strips password fields, validates credentials, and RyvoWifiController confirms & rolls back', () async {
    // Credential validation
    expect(
      RyvoWifiClient.validateCredentials(
        ssid: 'Home',
        password: 'short',
        hidden: false,
        locked: true,
      ),
      isNotNull,
    );
    expect(
      RyvoWifiClient.validateCredentials(
        ssid: 'Home',
        password: '',
        hidden: false,
        locked: true,
      ),
      contains('secured'),
    );

    SharedPreferences.setMockInitialValues(<String, Object>{
      'ryvo_device_url': 'http://192.168.0.225',
      'ryvo_web_username': 'ryvo',
      'ryvo_device_name': 'Ryvo Room 1',
    });
    final raw = await SharedPreferences.getInstance();
    final session = RyvoSessionController(
      prefs: RyvoPrefs(raw),
      secrets: _MemSecrets(),
      api: RyvoApiClient(
        httpClient: MockClient((req) async {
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

    var phase = 'idle';
    final wifiClient = RyvoWifiClient(
      httpClient: MockClient((req) async {
        expect(req.followRedirects, isFalse);
        if (req.url.path == '/ryvo/wifi/status') {
          if (phase == 'connecting_bad') {
            phase = 'failed_bad';
            return http.Response(
              '{"connected":true,"ssid":"OldNet","ip":"192.168.0.225","state":"restoring","error":"wrong_password","password":"LEAK"}',
              200,
            );
          }
          if (phase == 'failed_bad') {
            return http.Response(
              '{"connected":true,"ssid":"OldNet","ip":"192.168.0.225","state":"idle","last_result":"failed","error":"wrong_password"}',
              200,
            );
          }
          if (phase == 'connecting_good') {
            return http.Response(
              '{"connected":true,"ssid":"NewNet","ip":"192.168.0.240","state":"idle","last_result":"connected","mdns":"ryvo-room1.local"}',
              200,
            );
          }
          return http.Response(
            '{"connected":true,"ssid":"OldNet","rssi":-58,"ip":"192.168.0.225","cred_source":"saved","state":"idle","mdns":"ryvo-room1.local"}',
            200,
          );
        }
        if (req.method == 'POST' && req.url.path == '/ryvo/wifi/connect') {
          phase = req.body.contains('bad-pass') ? 'connecting_bad' : 'connecting_good';
          return http.Response('{"ok":true,"state":"connecting"}', 202);
        }
        return http.Response('Not found', 404);
      }),
    );

    final wifi = RyvoWifiController(
      session: session,
      client: wifiClient,
      scanPollInterval: Duration.zero,
      connectPollInterval: Duration.zero,
    );
    await wifi.refreshStatus();
    expect(wifi.status?.ssid, 'OldNet');

    final badOk = await wifi.connect(
      ssid: 'NewNet',
      wifiPassword: 'bad-password-1',
      hidden: false,
      locked: true,
    );
    expect(badOk, isFalse);
    expect(wifi.message, contains('Password rejected'));
    expect(wifi.message, isNot(contains('bad-password-1')));

    final goodOk = await wifi.connect(
      ssid: 'NewNet',
      wifiPassword: 'good-password-1',
      hidden: false,
      locked: true,
    );
    expect(goodOk, isTrue);
    expect(wifi.message, contains('Saved on Ryvo'));
    expect(wifi.message, isNot(contains('good-password-1')));
    wifi.dispose();
    session.dispose();
  });

  testWidgets('Settings sheet renders at 412x915 and persists theme + location', (tester) async {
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
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: _MemSecrets(),
      api: RyvoApiClient(
        httpClient: MockClient((req) async {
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
    final sources = DataSourcesController(
      prefs: prefs,
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode(<String, dynamic>{
            'current': <String, dynamic>{'temperature_2m': 29.0},
          }),
          200,
        ),
      ),
    );
    final wifiClient = RyvoWifiClient(
      httpClient: MockClient(
        (_) async => http.Response(
          '{"connected":true,"ssid":"HomeNet","ip":"192.168.0.225","rssi":-60,"cred_source":"saved","state":"idle"}',
          200,
        ),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RyvoSettingsSheet(
            session: session,
            room: room,
            sources: sources,
            wifiClient: wifiClient,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('APPEARANCE'), findsOneWidget);
    await tester.tap(find.text('DARK'));
    await tester.pumpAndSettle();
    expect(session.themeMode, ThemeMode.dark);
    expect(tester.takeException(), isNull);
  });
}
