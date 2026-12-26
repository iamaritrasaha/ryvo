import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_hotspot_service.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/ryvo_setup_client.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/main.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/state/ryvo_setup_controller.dart';
import 'package:ryvo/ui/setup_wizard_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemorySecretStore implements SecretStore {
  String? password;
  String? geminiKey;

  @override
  Future<void> deleteGeminiKey() async => geminiKey = null;
  @override
  Future<void> deletePassword() async => password = null;
  @override
  Future<String?> readGeminiKey() async => geminiKey;
  @override
  Future<String?> readPassword() async => password;
  @override
  Future<void> writeGeminiKey(String apiKey) async => geminiKey = apiKey;
  @override
  Future<void> writePassword(String pw) async => password = pw;
}

class _FakeDiscovery implements RyvoDiscoveryService {
  final _devicesCtrl = StreamController<List<DiscoveredDevice>>.broadcast();
  final _errorsCtrl = StreamController<String>.broadcast();
  List<DiscoveredDevice> seed = const <DiscoveredDevice>[];
  int starts = 0;

  @override
  Stream<List<DiscoveredDevice>> get devicesStream => _devicesCtrl.stream;
  @override
  Stream<String> get errorsStream => _errorsCtrl.stream;
  @override
  Future<void> start() async {
    starts++;
    _devicesCtrl.add(seed);
  }

  @override
  Future<void> stop() async {}
  @override
  void dispose() {
    _devicesCtrl.close();
    _errorsCtrl.close();
  }
}

class _FakeHotspot implements HotspotService {
  HotspotJoinResult nextJoin = HotspotJoinResult.joined;
  int joinCalls = 0;
  int leaveCalls = 0;
  String? lastSsid;
  String? lastPass;

  @override
  Future<HotspotJoinResult> joinHotspot({
    required String ssid,
    required String passphrase,
  }) async {
    joinCalls++;
    lastSsid = ssid;
    lastPass = passphrase;
    return nextJoin;
  }

  @override
  Future<void> leaveHotspot() async {
    leaveCalls++;
  }

  @override
  Future<bool> openWifiSettings() async => true;
}

class _FakeSse implements RyvoEventStream {
  final _events = StreamController<SseEvent>.broadcast();
  final _unauth = StreamController<void>.broadcast();
  final _disc = StreamController<void>.broadcast();

  @override
  Stream<SseEvent> get events => _events.stream;
  @override
  Stream<void> get onUnauthorized => _unauth.stream;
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
    _events.close();
    _unauth.close();
    _disc.close();
  }
}

Future<({
  SharedPreferences rawPrefs,
  _MemorySecretStore secrets,
  _FakeDiscovery discovery,
  RyvoSessionController session,
})> _makeSession({
  required Future<http.Response> Function(http.Request req) apiHandler,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final rawPrefs = await SharedPreferences.getInstance();
  final secrets = _MemorySecretStore();
  final discovery = _FakeDiscovery();
  final session = RyvoSessionController(
    prefs: RyvoPrefs(rawPrefs),
    secrets: secrets,
    api: RyvoApiClient(httpClient: MockClient(apiHandler)),
    discovery: discovery,
  );
  return (
    rawPrefs: rawPrefs,
    secrets: secrets,
    discovery: discovery,
    session: session,
  );
}

void main() {
  test('DiscoveredDeviceRegistry recognizes and merges _ryvo._tcp.', () {
    final reg = DiscoveredDeviceRegistry();
    final changed = reg.upsert(
      serviceName: 'ryvo-room1',
      serviceType: '_ryvo._tcp.',
      ip: '192.168.0.210',
      port: 8080,
      txt: const <String, String>{
        'friendly_name': 'Ryvo Room 1',
        'project_name': 'ryvo.room1',
        'project_version': '2.0.0',
        'mac': 'AA:BB:CC:DD:EE:FF',
        'board': 'esp32dev',
      },
    );
    expect(changed, isTrue);
    expect(reg.devices, hasLength(1));
    final d = reg.devices.first;
    expect(d.baseUrl, 'http://192.168.0.210:8080');
    expect(d.friendlyName, 'Ryvo Room 1');
    expect(d.mac, 'AA:BB:CC:DD:EE:FF');
    expect(d.board, 'esp32dev');

    // Non-local IP is still rejected.
    expect(
      reg.upsert(
        serviceName: 'evil-ryvo',
        serviceType: '_ryvo._tcp.',
        ip: '8.8.8.8',
        port: 80,
        txt: const <String, String>{},
      ),
      isFalse,
    );
    expect(reg.devices, hasLength(1));
  });

  test('RyvoSetupClient parses scan dedup/sort, posts connect form, maps errors without leaking secrets', () async {
    String? postedBody;
    final client = RyvoSetupClient(
      httpClient: MockClient((req) async {
        expect(req.followRedirects, isFalse);
        if (req.method == 'GET' && req.url.path == '/setup/status') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'connected': false,
              'ap_ssid': 'ryvo-room1-fallback',
              'state': 'idle',
              'setup_capable': true,
              'claimed': false,
              'friendly_name': 'Ryvo Room 1',
              'mac': 'AA:BB:CC:DD:EE:01',
              'mdns': 'ryvo-room1.local',
            }),
            200,
          );
        }
        if (req.method == 'GET' && req.url.path == '/setup/scan') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'scanning': false,
              'hidden_count': 2,
              'networks': <Map<String, dynamic>>[
                <String, dynamic>{'ssid': 'HomeWiFi', 'rssi': -72, 'lock': true, 'channel': 1},
                <String, dynamic>{'ssid': 'HomeWiFi', 'rssi': -54, 'lock': true, 'channel': 6},
                <String, dynamic>{'ssid': 'AlphaNet', 'rssi': -61, 'lock': false, 'channel': 11},
                <String, dynamic>{'ssid': '   ', 'rssi': -30, 'lock': false, 'channel': 1},
              ],
            }),
            200,
          );
        }
        if (req.method == 'POST' && req.url.path == '/setup/connect') {
          postedBody = req.body;
          if (req.body.contains('wrong_wifi_pw')) {
            return http.Response('{"error":"wrong_password"}', 400);
          }
          if (req.body.contains('claimed_board')) {
            return http.Response('{"error":"already_claimed"}', 409);
          }
          if (req.body.contains('lan_peer')) {
            return http.Response('{"error":"hotspot_only"}', 403);
          }
          return http.Response('{"ok":true,"state":"connecting"}', 202);
        }
        return http.Response('Not found', 404);
      }),
    );

    final status = await client.getStatus();
    expect(status.setupCapable, isTrue);
    expect(status.claimed, isFalse);
    expect(status.mac, 'AA:BB:CC:DD:EE:01');

    final scan = await client.getScan();
    expect(scan.hiddenCount, 2);
    expect(scan.networks.map((n) => n.ssid).toList(), <String>['HomeWiFi', 'AlphaNet']);
    expect(scan.networks.first.rssi, -54);

    await client.connectAndClaim(
      ssid: 'HomeWiFi',
      wifiPassword: 'super-wifi-password',
      hidden: true,
      ownerUsername: 'alice',
      ownerPassword: 'my-owner-password',
    );
    expect(postedBody, contains('ssid=HomeWiFi'));
    expect(postedBody, contains('password=super-wifi-password'));
    expect(postedBody, contains('hidden=1'));
    expect(postedBody, contains('owner_user=alice'));
    expect(postedBody, contains('owner_pass=my-owner-password'));

    await expectLater(
      client.connectAndClaim(
        ssid: 'HomeWiFi',
        wifiPassword: 'wrong_wifi_pw',
        hidden: false,
        ownerUsername: 'alice',
        ownerPassword: 'my-secret-owner-pw',
      ),
      throwsA(
        isA<SetupClientException>()
            .having((e) => e.code, 'code', 'wrong_password')
            .having((e) => e.message, 'msg', isNot(contains('wrong_wifi_pw')))
            .having((e) => e.message, 'msg', isNot(contains('my-secret-owner-pw'))),
      ),
    );

    await expectLater(
      client.connectAndClaim(
        ssid: 'claimed_board',
        wifiPassword: 'good-wifi-password',
        hidden: false,
      ),
      throwsA(
        isA<SetupClientException>().having((e) => e.code, 'code', 'already_claimed'),
      ),
    );

    await expectLater(
      client.connectAndClaim(
        ssid: 'lan_peer',
        wifiPassword: 'good-wifi-password',
        hidden: false,
      ),
      throwsA(
        isA<SetupClientException>().having((e) => e.code, 'code', 'hotspot_only'),
      ),
    );

    await expectLater(
      client.getStatus(baseUrl: 'http://evil.example.com'),
      throwsA(
        isA<SetupClientException>().having((e) => e.code, 'code', 'invalid_url'),
      ),
    );
  });

  test('RyvoSetupController handles wrong Wi-Fi password retry then atomic claim & auto sign-in', () async {
    final connectPayloads = <Map<String, String>>[];
    var attempt = 0;
    var statusPoll = 0;
    final env = await _makeSession(
      apiHandler: (req) async {
        final expected = 'Basic ${base64Encode(utf8.encode('aritra:OwnerPass99!'))}';
        if (req.url.path == '/switch/Relay%201' &&
            req.headers['Authorization'] == expected) {
          return http.Response('{"name":"Relay 1","value":false}', 200);
        }
        return http.Response('Unauthorized', 401);
      },
    );
    env.discovery.seed = const <DiscoveredDevice>[
      DiscoveredDevice(
        serviceName: 'ryvo-room1',
        ip: '192.168.0.215',
        httpPort: 80,
        friendlyName: 'Ryvo Room 1',
        mac: 'AA:BB:CC:DD:EE:01',
      ),
    ];

    final setupClient = RyvoSetupClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/setup/status') {
          if (attempt == 0) {
            return http.Response(
              jsonEncode(<String, dynamic>{
                'connected': false,
                'ap_ssid': 'ryvo-room1-fallback',
                'state': 'idle',
                'setup_capable': true,
                'claimed': false,
                'friendly_name': 'Ryvo Room 1',
                'mac': 'AA:BB:CC:DD:EE:01',
                'mdns': 'ryvo-room1.local',
              }),
              200,
            );
          }
          if (attempt == 1) {
            statusPoll++;
            if (statusPoll == 1) {
              return http.Response(
                '{"connected":false,"state":"connecting","claimed":false}',
                200,
              );
            }
            return http.Response(
              '{"connected":false,"state":"idle","last_result":"failed","error":"wrong_password","claimed":false}',
              200,
            );
          }
          // Attempt 2: board connected, SoftAP closes!
          return http.Response('gone', 503);
        }
        if (req.method == 'POST' && req.url.path == '/setup/scan') {
          return http.Response('{"ok":true,"scanning":true}', 202);
        }
        if (req.method == 'GET' && req.url.path == '/setup/scan') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'scanning': false,
              'hidden_count': 0,
              'networks': <Map<String, dynamic>>[
                <String, dynamic>{'ssid': 'HomeNet', 'rssi': -48, 'lock': true, 'channel': 6},
              ],
            }),
            200,
          );
        }
        if (req.method == 'POST' && req.url.path == '/setup/connect') {
          attempt++;
          connectPayloads.add(Uri.splitQueryString(req.body));
          return http.Response('{"ok":true,"state":"connecting"}', 202);
        }
        return http.Response('Not found', 404);
      }),
    );

    final hotspot = _FakeHotspot();
    final ctrl = RyvoSetupController(
      session: env.session,
      setupClient: setupClient,
      hotspot: hotspot,
      pollInterval: Duration.zero,
      findingInterval: Duration.zero,
      maxFindingAttempts: 2,
    );

    await ctrl.joinAndProbeHotspot(
      ssid: 'ryvo-room1-fallback',
      hotspotPassword: 'UniqueBoardPass1',
    );
    expect(hotspot.joinCalls, 1);
    expect(ctrl.step, SetupStep.wifi);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.networks.single.ssid, 'HomeNet');

    // First attempt: wrong Wi-Fi password.
    await ctrl.submitWifiChoice(
      ssid: 'HomeNet',
      wifiPassword: 'bad-wifi-password',
      hidden: false,
    );
    expect(ctrl.step, SetupStep.owner);
    await ctrl.submitOwnerAndConnect(
      ownerUsername: 'aritra',
      ownerPassword: 'OwnerPass99!',
      confirmPassword: 'OwnerPass99!',
    );
    expect(ctrl.step, SetupStep.wifi);
    expect(ctrl.error, contains('Password rejected'));
    expect(env.secrets.password, isNull);
    expect(env.session.isAuthenticated, isFalse);

    // Retry with corrected Wi-Fi password; owner credentials remain ready.
    await ctrl.submitWifiChoice(
      ssid: 'HomeNet',
      wifiPassword: 'correct-wifi-password',
      hidden: false,
    );
    expect(ctrl.step, SetupStep.owner);
    await ctrl.submitOwnerAndConnect(
      ownerUsername: 'aritra',
      ownerPassword: 'OwnerPass99!',
      confirmPassword: 'OwnerPass99!',
    );

    expect(connectPayloads, hasLength(2));
    expect(connectPayloads[0]['owner_user'], 'aritra');
    expect(connectPayloads[1]['password'], 'correct-wifi-password');
    expect(connectPayloads[1]['owner_pass'], 'OwnerPass99!');
    expect(hotspot.leaveCalls, greaterThanOrEqualTo(1));
    expect(ctrl.step, SetupStep.done);
    expect(env.session.isAuthenticated, isTrue);
    expect(env.secrets.password, 'OwnerPass99!');
    for (final k in env.rawPrefs.getKeys()) {
      expect('${env.rawPrefs.get(k)}', isNot(contains('OwnerPass99!')));
      expect('${env.rawPrefs.get(k)}', isNot(contains('correct-wifi-password')));
    }
    ctrl.dispose();
  });

  test('Already claimed board skips owner step and omits owner credentials', () async {
    Map<String, String>? sentForm;
    final env = await _makeSession(
      apiHandler: (_) async => http.Response('nope', 401),
    );
    final setupClient = RyvoSetupClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/setup/status') {
          if (sentForm == null) {
            return http.Response(
              '{"connected":false,"ap_ssid":"ryvo-room1-fallback","state":"idle","setup_capable":true,"claimed":true,"friendly_name":"Ryvo Room 1"}',
              200,
            );
          }
          return http.Response(
            '{"connected":true,"ip":"192.168.0.220","state":"idle","last_result":"connected","claimed":true}',
            200,
          );
        }
        if (req.method == 'POST' && req.url.path == '/setup/scan') {
          return http.Response('{"ok":true,"scanning":true}', 202);
        }
        if (req.method == 'GET' && req.url.path == '/setup/scan') {
          return http.Response('{"scanning":false,"networks":[]}', 200);
        }
        if (req.method == 'POST' && req.url.path == '/setup/connect') {
          sentForm = Uri.splitQueryString(req.body);
          return http.Response('{"ok":true,"state":"connecting"}', 202);
        }
        return http.Response('Not found', 404);
      }),
    );

    final hotspot = _FakeHotspot();
    final ctrl = RyvoSetupController(
      session: env.session,
      setupClient: setupClient,
      hotspot: hotspot,
      pollInterval: Duration.zero,
    );

    await ctrl.joinAndProbeHotspot(
      ssid: 'ryvo-room1-fallback',
      hotspotPassword: 'UniqueBoardPass1',
    );
    expect(ctrl.isAlreadyClaimed, isTrue);
    await ctrl.submitWifiChoice(
      ssid: 'NewHome',
      wifiPassword: 'new-wifi-password',
      hidden: false,
    );
    expect(sentForm, isNotNull);
    expect(sentForm!.containsKey('owner_user'), isFalse);
    expect(sentForm!.containsKey('owner_pass'), isFalse);
    expect(ctrl.step, SetupStep.done);
    expect(env.session.isAuthenticated, isFalse);
    ctrl.dispose();
  });

  test('Finding timeout fails honestly without saving password', () async {
    final env = await _makeSession(
      apiHandler: (_) async => http.Response('unreachable', 503),
    );
    final setupClient = RyvoSetupClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/setup/status') {
          return http.Response('{"connected":false,"state":"idle","claimed":false}', 200);
        }
        return http.Response('{"scanning":false,"networks":[]}', 200);
      }),
    );
    final ctrl = RyvoSetupController(
      session: env.session,
      setupClient: setupClient,
      hotspot: _FakeHotspot(),
      findingInterval: Duration.zero,
      maxFindingAttempts: 2,
    );

    await ctrl.findAndSignIn();
    expect(ctrl.findingTimedOut, isTrue);
    expect(ctrl.step, SetupStep.finding);
    expect(ctrl.error, contains('Could not find'));
    expect(env.secrets.password, isNull);
    expect(env.session.isAuthenticated, isFalse);
    ctrl.dispose();
  });

  testWidgets('Setup wizard flows cleanly from SignInScreen to MainShellScreen at 412x915', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _makeSession(
      apiHandler: (req) async {
        final expected = 'Basic ${base64Encode(utf8.encode('owner1:StrongPass123'))}';
        if (req.url.path == '/switch/Relay%201' &&
            req.headers['Authorization'] == expected) {
          return http.Response('{"name":"Relay 1","value":false}', 200);
        }
        return http.Response('Unauthorized', 401);
      },
    );
    env.discovery.seed = const <DiscoveredDevice>[
      DiscoveredDevice(
        serviceName: 'ryvo-room1',
        ip: '192.168.0.225',
        httpPort: 80,
        friendlyName: 'Ryvo Room 1',
        mac: '11:22:33:44:55:66',
      ),
    ];

    var connectedPosted = false;
    final setupClient = RyvoSetupClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/setup/status') {
          if (!connectedPosted) {
            return http.Response(
              '{"connected":false,"ap_ssid":"ryvo-room1-fallback","state":"idle","setup_capable":true,"claimed":false,"friendly_name":"Ryvo Room 1","mac":"11:22:33:44:55:66","mdns":"ryvo-room1.local"}',
              200,
            );
          }
          return http.Response(
            '{"connected":true,"ip":"192.168.0.225","state":"idle","last_result":"connected","claimed":true,"mac":"11:22:33:44:55:66"}',
            200,
          );
        }
        if (req.method == 'POST' && req.url.path == '/setup/scan') {
          return http.Response('{"ok":true,"scanning":true}', 202);
        }
        if (req.method == 'GET' && req.url.path == '/setup/scan') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'scanning': false,
              'hidden_count': 0,
              'networks': <Map<String, dynamic>>[
                <String, dynamic>{'ssid': 'StudioWiFi', 'rssi': -45, 'lock': true, 'channel': 1},
              ],
            }),
            200,
          );
        }
        if (req.method == 'POST' && req.url.path == '/setup/connect') {
          connectedPosted = true;
          return http.Response('{"ok":true,"state":"connecting"}', 202);
        }
        return http.Response('Not found', 404);
      }),
    );

    await tester.pumpWidget(
      RyvoApp(
        controller: env.session,
        enableRoomTimers: false,
        sseFactory: _FakeSse.new,
      ),
    );
    await env.session.boot();
    await tester.pumpAndSettle();

    // Open SetupWizardScreen via injected client/hotspot to verify clean navigation & pop.
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    expect(find.text('ADD DEVICE (FIRST-TIME SETUP)'), findsOneWidget);
    unawaited(
      nav.push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => SetupWizardScreen(
            session: env.session,
            setupClient: setupClient,
            hotspot: _FakeHotspot(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Step 1: Hotspot
    expect(find.text('Join the board setup hotspot'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(1), 'BoardWpa2Pass123');
    await tester.ensureVisible(find.text('JOIN HOTSPOT'));
    await tester.tap(find.text('JOIN HOTSPOT'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    // Step 2: Wi-Fi
    expect(find.text('Choose home Wi-Fi'), findsOneWidget);
    expect(find.text('StudioWiFi'), findsOneWidget);
    await tester.tap(find.text('StudioWiFi'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), 'StudioPassword9');
    await tester.ensureVisible(find.text('NEXT: CREATE OWNER LOGIN'));
    await tester.tap(find.text('NEXT: CREATE OWNER LOGIN'));
    await tester.pumpAndSettle();

    // Step 3: Owner login
    expect(find.text('Create owner login'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'owner1');
    await tester.enterText(find.byType(TextField).at(1), 'StrongPass123');
    await tester.enterText(find.byType(TextField).at(2), 'StrongPass123');
    await tester.ensureVisible(find.text('CONNECT & CLAIM'));
    await tester.tap(find.text('CONNECT & CLAIM'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    // Pops cleanly straight onto MainShellScreen with password stored only in SecretStore.
    expect(find.text('Add Ryvo Device'), findsNothing);
    expect(env.session.isAuthenticated, isTrue);
    expect(env.secrets.password, 'StrongPass123');
    expect(tester.takeException(), isNull);
  });
}
