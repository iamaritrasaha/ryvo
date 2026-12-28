import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/routine_codec.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_ota_client.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';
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
  String? password;
  String? geminiKey;
  String? pairKeyHex;

  @override
  Future<String?> readPassword() async => password;
  @override
  Future<void> writePassword(String p) async => password = p;
  @override
  Future<void> deletePassword() async => password = null;
  @override
  Future<String?> readGeminiKey() async => geminiKey;
  @override
  Future<void> writeGeminiKey(String k) async => geminiKey = k;
  @override
  Future<void> deleteGeminiKey() async => geminiKey = null;
  @override
  Future<String?> readPairKeyHex() async => pairKeyHex;
  @override
  Future<void> writePairKeyHex(String k) async => pairKeyHex = k;
  @override
  Future<void> deletePairKeyHex() async => pairKeyHex = null;
  @override
  Future<void> deleteLegacyJunePrincipalPasscode() async {}
}

class _FakeDiscovery implements RyvoDiscoveryService {
  final _devCtrl = StreamController<List<DiscoveredDevice>>.broadcast();
  final _errCtrl = StreamController<String>.broadcast();
  @override
  Stream<List<DiscoveredDevice>> get devicesStream => _devCtrl.stream;
  @override
  Stream<String> get errorsStream => _errCtrl.stream;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  void dispose() {
    unawaited(_devCtrl.close());
    unawaited(_errCtrl.close());
  }
}

class _FakeSse implements RyvoEventStream {
  final _events = StreamController<SseEvent>.broadcast();
  final _unauth = StreamController<void>.broadcast();
  final _disc = StreamController<void>.broadcast();
  bool connected = false;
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
  }) {
    connected = true;
  }

  void emit(SseEvent e) => _events.add(e);
  @override
  void kick() {}
  @override
  void disconnect() => connected = false;
  @override
  void dispose() {
    unawaited(_events.close());
    unawaited(_unauth.close());
    unawaited(_disc.close());
  }
}

class _FakeCrypto implements RyvoCryptoBackend {
  Uint8List _hash(Uint8List a, Uint8List b) {
    final out = Uint8List(32);
    var acc = 0x5A;
    for (var i = 0; i < a.length; i++) {
      acc = (acc * 31 + a[i] + i) & 0xFF;
      out[i % 32] ^= acc;
    }
    for (var i = 0; i < b.length; i++) {
      acc = (acc * 17 + b[i] + 7) & 0xFF;
      out[(i + 13) % 32] ^= acc;
    }
    return out;
  }

  @override
  Future<EcdhKeyPair> generateEcdhP256() async {
    final pub = Uint8List(65)..[0] = 0x04;
    return EcdhKeyPair(privPkcs8: Uint8List.fromList(<int>[1, 2]), pubSec1: pub);
  }

  @override
  Future<Uint8List> ecdhShared(Uint8List privPkcs8, Uint8List peerPubSec1) async =>
      Uint8List(32);

  @override
  Future<Uint8List> hmacSha256(Uint8List key, Uint8List msg) async => _hash(key, msg);

  @override
  Future<Uint8List> aesGcmEncrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List aad,
    required Uint8List plaintext,
  }) async {
    final stream = _hash(key, RyvoPairingCrypto.concat(<Uint8List>[nonce, aad]));
    final out = Uint8List(plaintext.length + 16);
    for (var i = 0; i < plaintext.length; i++) {
      out[i] = plaintext[i] ^ stream[i % 32];
    }
    final tag = _hash(
      stream,
      RyvoPairingCrypto.concat(<Uint8List>[aad, out.sublist(0, plaintext.length)]),
    );
    out.setRange(plaintext.length, out.length, tag.sublist(0, 16));
    return out;
  }

  @override
  Future<Uint8List?> aesGcmDecrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List aad,
    required Uint8List ciphertextAndTag,
  }) async {
    if (ciphertextAndTag.length < 16) return null;
    final ctLen = ciphertextAndTag.length - 16;
    final ct = ciphertextAndTag.sublist(0, ctLen);
    final gotTag = ciphertextAndTag.sublist(ctLen);
    final stream = _hash(key, RyvoPairingCrypto.concat(<Uint8List>[nonce, aad]));
    final expTag = _hash(stream, RyvoPairingCrypto.concat(<Uint8List>[aad, ct]));
    if (!RyvoPairingCrypto.ctEqual(gotTag, expTag.sublist(0, 16))) return null;
    final out = Uint8List(ctLen);
    for (var i = 0; i < ctLen; i++) {
      out[i] = ct[i] ^ stream[i % 32];
    }
    return out;
  }

  @override
  Future<Uint8List> sha256Bytes(Uint8List bytes) async => _hash(bytes, Uint8List(0));
  @override
  Future<Uint8List> sha256File(String path) async =>
      _hash(await File(path).readAsBytes(), Uint8List(0));
  @override
  Future<bool> requestCameraPermission() async => false;
}

class _FakeBoardPairedClient extends RyvoPairedClient {
  _FakeBoardPairedClient({
    required super.crypto,
    this.withRelayLeds = true,
  }) {
    state = _baseState(withRelayLeds: withRelayLeds);
  }

  final bool withRelayLeds;
  late Map<String, dynamic> state;
  final List<(String op, Map<String, dynamic> args)> cmds =
      <(String, Map<String, dynamic>)>[];
  bool failUnauthorized = false;
  bool failUnreachable = false;
  bool failUpload = false;
  bool clearUpdStatusAfterFirstPoll = false;
  int ensureCalls = 0;
  String nextUploadVer = '1.3.0';
  int uploadCalls = 0;
  String? nextScanResultJson;
  String boardId = '0123456789abcdef0123456789abcdef';
  PairedBoardSession? _fakeSess;

  static Map<String, dynamic> _baseState({required bool withRelayLeds}) =>
      <String, dynamic>{
        'relays': <bool>[false, false, false, false, false, false, false, false],
        'auto_mode': false,
        'fan_temp_threshold': 28.0,
        'motion_light_timeout': 60,
        'hidden_switches': 0,
        'switch_names': 'Light|Fan|Lamp|Plug|S5|S6|S7|S8',
        'active_timers': '[]',
        'routine_state': '{"sync":1,"clk":"10:00","q":0,"run":null}',
        'routines': <String>['', '', '', '', '', ''],
        'temp': 26.5,
        'hum': 54,
        'press': 1012,
        'mq2': 0.85,
        'rssi': -58,
        'motion': false,
        'bme_connected': true,
        'mcp_connected': true,
        'uptime_s': 420,
        'board_id': '0123456789abcdef0123456789abcdef',
        'friendly_name': 'Ryvo Room 1',
        'upd_status': '',
        'upd_progress': null,
        'cur_ver': '1.1.0',
        'lat_ver': '1.1.0',
        'upd_title': '',
        'rel_summary': '',
        'rel_url': '',
        'upd_avail': false,
        'relay_led': withRelayLeds
            ? <String, dynamic>{
                'sync': true,
                'brightness': 80,
                'map': 255,
                'on': List<int>.filled(8, 0x00FF00),
                'off': List<int>.filled(8, 0x000000),
              }
            : null,
        'wifi': <String, dynamic>{
          'connected': true,
          'ssid': 'HomeWiFi',
          'rssi': -58,
          'ip': '192.168.0.225',
          'mdns': 'ryvo-room1.local',
          'ap_active': false,
          'ap_ssid': 'ryvo-room1-setup',
          'cred_source': 'saved',
          'saved_ssid': 'HomeWiFi',
          'has_saved': true,
          'state': 'connected',
          'scanning': false,
          'target_ssid': '',
          'error': '',
          'last_result': 'connected',
        },
      };

  @override
  PairedBoardSession? get activeSession => _fakeSess;

  @override
  void clearSession() {
    _fakeSess = null;
  }

  @override
  Future<PairedBoardSession> ensureSession({bool forceNew = false}) async {
    ensureCalls++;
    if (failUnauthorized) {
      throw const PairedApiException('Revoked', statusCode: 401);
    }
    if (failUnreachable) {
      throw const SocketException('unreachable');
    }
    _fakeSess = PairedBoardSession(
      sid8: Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]),
      sidHex: '0102030405060708',
      sKey: Uint8List.fromList(List<int>.filled(32, 0x22)),
      boardId: boardId,
      friendlyName: '${state['friendly_name']}',
      fwVersion: '${state['cur_ver']}',
      expiresAt: DateTime.now().add(const Duration(minutes: 10)),
    );
    return _fakeSess!;
  }

  @override
  Future<Map<String, dynamic>> getState() async {
    if (failUnauthorized) {
      throw const PairedApiException('Revoked', statusCode: 401);
    }
    if (failUnreachable) {
      throw const SocketException('unreachable');
    }
    final cur = Map<String, dynamic>.from(state);
    if (clearUpdStatusAfterFirstPoll) {
      clearUpdStatusAfterFirstPoll = false;
      state['upd_status'] = '';
    }
    return cur;
  }

  @override
  Future<Map<String, dynamic>> sendCmd(
    String op, [
    Map<String, dynamic> args = const <String, dynamic>{},
  ]) async {
    if (failUnauthorized) {
      throw const PairedApiException('Revoked', statusCode: 401);
    }
    if (failUnreachable) {
      throw const SocketException('unreachable');
    }
    cmds.add((op, Map<String, dynamic>.from(args)));
    switch (op) {
      case 'set_relay':
        final relays = List<bool>.of(state['relays'] as List<bool>);
        relays[(args['ch'] as int) - 1] = args['state'] as bool;
        state['relays'] = relays;
      case 'all_off':
        state['relays'] = List<bool>.filled(8, false);
        state['routine_state'] = '{"sync":1,"clk":"10:00","q":0,"run":null}';
      case 'set_auto_mode':
        state['auto_mode'] = args['state'] as bool;
      case 'set_threshold':
        if (args['which'] == 'fan_temp') {
          state['fan_temp_threshold'] = args['value'];
        } else {
          state['motion_light_timeout'] = args['value'];
        }
      case 'timer_cmd':
        final parts = '${args['cmd']}'.split('|');
        final t = int.parse(parts[0]);
        final act = int.parse(parts[1]);
        final sec = int.parse(parts[2]);
        if (sec == 0) {
          state['active_timers'] = '[]';
        } else {
          state['active_timers'] = jsonEncode(<Map<String, dynamic>>[
            if (t == 9)
              for (var ch = 1; ch <= 8; ch++) <String, dynamic>{'ch': ch, 'act': act, 'rem': sec}
            else
              <String, dynamic>{'ch': t, 'act': act, 'rem': sec},
          ]);
        }
      case 'timer_cancel_all':
        state['active_timers'] = '[]';
      case 'routine_set':
        final slots = List<String>.of(state['routines'] as List<String>);
        slots[(args['slot'] as int) - 1] = '${args['value']}';
        state['routines'] = slots;
      case 'routine_run':
        final idx = (args['slot'] as int) - 1;
        state['routine_state'] =
            '{"sync":1,"clk":"10:00","q":0,"run":{"slot":$idx,"name":"Evening","step":1,"of":1,"wait":0}}';
      case 'routine_stop':
        state['routine_state'] = '{"sync":1,"clk":"10:00","q":0,"run":null}';
      case 'routine_queue_cancel':
        state['routine_state'] = '{"sync":1,"clk":"10:00","q":0,"run":null}';
      case 'save_switches':
        if (args.containsKey('names')) state['switch_names'] = args['names'];
        if (args.containsKey('hidden')) state['hidden_switches'] = args['hidden'];
      case 'set_relay_led_sync':
        final led = Map<String, dynamic>.from(state['relay_led'] as Map);
        led['sync'] = args['state'] as bool;
        state['relay_led'] = led;
      case 'set_relay_led_brightness':
        final led = Map<String, dynamic>.from(state['relay_led'] as Map);
        led['brightness'] = args['value'];
        state['relay_led'] = led;
      case 'set_relay_led_map':
        final led = Map<String, dynamic>.from(state['relay_led'] as Map);
        led['map'] = args['mask'];
        state['relay_led'] = led;
      case 'set_relay_led_color':
        final led = Map<String, dynamic>.from(state['relay_led'] as Map);
        final key = (args['on'] as bool) ? 'on' : 'off';
        final list = List<int>.of(led[key] as List<int>);
        list[(args['ch'] as int) - 1] = args['rgb'] as int;
        led[key] = list;
        state['relay_led'] = led;
      case 'update_check':
        state['upd_avail'] = true;
        state['lat_ver'] = '1.2.0';
        state['upd_title'] = 'Ryvo 1.2.0';
      case 'update_install':
        state['upd_status'] = 'Installing - restarting';
        state['cur_ver'] = '1.2.0';
        state['upd_avail'] = false;
        state['uptime_s'] = 65;
        clearUpdStatusAfterFirstPoll = true;
      case 'wifi_scan':
        return <String, dynamic>{'ok': true, 'scanning': true};
      case 'wifi_scan_results':
        if (nextScanResultJson != null) {
          return jsonDecode(nextScanResultJson!) as Map<String, dynamic>;
        }
        return <String, dynamic>{
          'scanning': false,
          'error': '',
          'hidden_count': 1,
          'networks': <Map<String, dynamic>>[
            <String, dynamic>{
              'ssid': 'HomeWiFi',
              'rssi': -52,
              'lock': true,
              'channel': 6,
            },
          ],
        };
      case 'wifi_connect':
        final w = Map<String, dynamic>.from(state['wifi'] as Map);
        w['ssid'] = args['ssid'];
        w['ip'] = '192.168.0.230';
        w['state'] = 'connected';
        w['last_result'] = 'connected';
        w['connected'] = true;
        state['wifi'] = w;
        return <String, dynamic>{'ok': true, 'state': 'connecting'};
      case 'wifi_cancel':
        return <String, dynamic>{'ok': true};
    }
    return <String, dynamic>{'ok': true};
  }

  @override
  Future<Map<String, dynamic>> uploadFirmwareBin(
    String filePath, {
    void Function(int sent, int total)? onProgress,
    bool retried = false,
  }) async {
    uploadCalls++;
    if (failUpload) {
      return <String, dynamic>{'ok': false, 'error': 'sha256_mismatch'};
    }
    onProgress?.call(1024, 1024);
    state['cur_ver'] = nextUploadVer;
    state['uptime_s'] = 65;
    return <String, dynamic>{'ok': true, 'restarting': true};
  }

  @override
  Future<List<PairedDeviceInfo>> listPairedDevices() async =>
      const <PairedDeviceInfo>[
        PairedDeviceInfo(keyId: 1, label: 'My Phone', pairedAtS: 100),
      ];
}

class _FakeFilePicker implements FirmwareFilePicker {
  _FakeFilePicker(this.file);
  final PickedFirmwareFile file;
  @override
  Future<PickedFirmwareFile?> pickBinFile() async => file;
  @override
  Future<void> cleanup(PickedFirmwareFile file) async {}
}

String _hexKey32() => List<String>.filled(32, 'aa').join();

Future<({
  RyvoPrefs prefs,
  _MemSecrets secrets,
  _FakeBoardPairedClient paired,
  RyvoSessionController session,
  _FakeSse sse,
  RyvoRoomController room,
})> _makePairedRig({bool withRelayLeds = true}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final prefs = await RyvoPrefs.load();
  final secrets = _MemSecrets();
  final crypto = RyvoPairingCrypto(_FakeCrypto());
  final paired = _FakeBoardPairedClient(
    crypto: crypto,
    withRelayLeds: withRelayLeds,
  );
  final session = RyvoSessionController(
    prefs: prefs,
    secrets: secrets,
    api: RyvoApiClient(httpClient: MockClient((_) async => http.Response('{}', 500))),
    discovery: _FakeDiscovery(),
    pairedClient: paired,
  );
  final ok = await session.activatePairedSession(
    baseUrl: 'http://192.168.0.225',
    boardId: paired.boardId,
    keyId: 1,
    pairKeyHex: _hexKey32(),
    deviceName: 'Ryvo Room 1',
    projectVersion: '1.1.0',
  );
  expect(ok, isTrue);
  final sse = _FakeSse();
  final room = RyvoRoomController(
    session: session,
    sse: sse,
    enableTimers: false,
    confirmTimeout: const Duration(milliseconds: 500),
  );
  return (
    prefs: prefs,
    secrets: secrets,
    paired: paired,
    session: session,
    sse: sse,
    room: room,
  );
}

void main() {
  test('RyvoSessionController paired boot, reverify, disconnect, and forget', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final secrets = _MemSecrets()..pairKeyHex = _hexKey32();
    await prefs.savePairingMeta(
      baseUrl: 'http://192.168.0.225',
      deviceName: 'Ryvo Room 1',
      boardId: '0123456789abcdef0123456789abcdef',
      keyId: 2,
      projectVersion: '1.1.0',
    );
    final crypto = RyvoPairingCrypto(_FakeCrypto());
    final paired = _FakeBoardPairedClient(crypto: crypto);
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(httpClient: MockClient((_) async => http.Response('{}', 500))),
      discovery: _FakeDiscovery(),
      pairedClient: paired,
    );

    await session.boot();
    expect(session.isAuthenticated, isTrue);
    expect(session.isPairedMode, isTrue);
    expect(session.pairKeyId, 2);
    expect(session.node?.deviceName, 'Ryvo Room 1');
    expect(session.node?.projectVersion, '1.1.0');

    expect(await session.reverifySession(), isTrue);

    // Disconnect keeps pairing credentials stored for quick reconnect.
    await session.signOut();
    expect(session.isAuthenticated, isFalse);
    expect(session.hasStoredPairing, isTrue);
    expect(await secrets.readPairKeyHex(), isNotNull);

    // Forget wipes pairing metadata and stored phone key.
    await session.signOut(forgetDevice: true);
    expect(session.isPairedMode, isFalse);
    expect(session.hasStoredPairing, isFalse);
    expect(await secrets.readPairKeyHex(), isNull);
    session.dispose();
  });

  test('PairedRyvoSseClient decrypts strictly increasing frames and rejects replay', () async {
    final crypto = RyvoPairingCrypto(_FakeCrypto());
    final paired = _FakeBoardPairedClient(crypto: crypto);
    paired.configure(
      baseUrl: 'http://192.168.0.225',
      keyId: 1,
      pairKeyHex: _hexKey32(),
      expectedBoardId: paired.boardId,
    );
    final sess = await paired.ensureSession();

    Future<String> frame(int n, String json) async {
      final nonce = RyvoPairingCrypto.buildNonce(0x45, sess.sid8, n);
      final aad = Uint8List.fromList(utf8.encode('E\n${sess.sidHex}\n$n'));
      final ct = await crypto.backend.aesGcmEncrypt(
        key: sess.sKey,
        nonce: nonce,
        aad: aad,
        plaintext: Uint8List.fromList(utf8.encode(json)),
      );
      return 'event: state\ndata: {"n":$n,"ct":"${base64Encode(ct)}"}\n\n';
    }

    final payload1 = await frame(1, '{"relays":[true,false]}');
    final replay1 = await frame(1, '{"relays":[false,true]}');
    final payload2 = await frame(2, '{"relays":[true,true]}');

    final sse = PairedRyvoSseClient(
      pairedClient: paired,
      clientFactory: () => MockClient.streaming((req, body) async {
        expect(req.url.path, '/ryvo/v1/events');
        expect(req.headers['X-Ryvo-Session'], sess.sidHex);
        final ctrl = StreamController<List<int>>();
        ctrl.add(utf8.encode(payload1));
        ctrl.add(utf8.encode(replay1));
        ctrl.add(utf8.encode(payload2));
        unawaited(ctrl.close());
        return http.StreamedResponse(ctrl.stream, 200);
      }),
    );

    final received = <String>[];
    final sub = sse.events.listen((e) {
      expect(e.event, 'paired_state');
      received.add(e.data);
    });
    sse.connect(baseUrl: 'http://192.168.0.225', username: '', password: '');
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(received, <String>['{"relays":[true,false]}', '{"relays":[true,true]}']);
    await sub.cancel();
    sse.dispose();
  });

  test('RyvoRoomController executes every paired room feature with readback confirmation', () async {
    final rig = await _makePairedRig(withRelayLeds: true);
    rig.room.start();
    expect(rig.sse.connected, isTrue);

    await rig.room.sequentialFallbackRefresh();
    expect(rig.room.state.gotAnyState, isTrue);
    expect(rig.room.state.temp, 26.5);
    expect(rig.room.state.relayLed?.brightness, 80);

    // Switches + all-on confirmation guard + all-off stopping routines
    expect((await rig.room.toggleRelay(0)).ok, isTrue);
    expect(rig.room.state.relays[0], isTrue);
    expect((await rig.room.setAllRelays(turnOn: true, confirmed: false)).ok, isFalse);
    expect((await rig.room.setAllRelays(turnOn: true, confirmed: true)).ok, isTrue);
    expect(rig.room.state.relays.every((r) => r == true), isTrue);
    expect((await rig.room.setAllRelays(turnOn: false)).ok, isTrue);
    expect(rig.room.state.relays.every((r) => r == false), isTrue);

    // Auto mode & thresholds
    expect((await rig.room.setAutoMode(on: true)).ok, isTrue);
    expect(rig.room.state.autoMode, isTrue);
    expect(
      (await rig.room.adjustNumber(
        entityName: RyvoConstants.entityFanThreshold,
        delta: 1.0,
        minVal: 20,
        maxVal: 40,
      )).ok,
      isTrue,
    );
    expect(rig.room.state.fanThresh, 29.0);

    // Timers
    expect((await rig.room.setTimer(target: 2, turnOn: true, seconds: 120)).ok, isTrue);
    expect(rig.room.state.timers.single.channel, 2);
    expect((await rig.room.cancelTimer(2)).ok, isTrue);
    expect(rig.room.state.timers, isEmpty);
    expect((await rig.room.setTimer(target: 1, turnOn: false, seconds: 60)).ok, isTrue);
    expect((await rig.room.cancelAllTimers()).ok, isTrue);
    expect(rig.room.state.timers, isEmpty);

    // Routines
    expect(
      (await rig.room.saveRoutine(
        slot: 0,
        name: 'Evening',
        steps: const <RoutineStep>[
          RoutineStep.switchAction(channel: 1, turnOn: true),
        ],
      )).ok,
      isTrue,
    );
    expect((await rig.room.runRoutine(0)).ok, isTrue);
    expect(rig.room.state.routineStatus?.isRunning, isTrue);
    expect((await rig.room.stopRoutines()).ok, isTrue);
    expect(rig.room.state.routineStatus?.isRunning, isFalse);
    expect((await rig.room.cancelRoutineQueue()).ok, isTrue);
    expect((await rig.room.deleteRoutine(0)).ok, isTrue);

    // Switch names & hidden mask
    expect(
      (await rig.room.saveSwitchNames(
        <String>['Desk', 'Fan', 'Lamp', 'Plug', 'S5', 'S6', 'S7', 'S8'],
      )).ok,
      isTrue,
    );
    expect(rig.room.state.names[0], 'Desk');
    expect(
      (await rig.room.saveHiddenSwitches(
        <bool>[false, false, false, false, false, false, false, true],
      )).ok,
      isTrue,
    );
    expect(rig.room.state.hidden[7], isTrue);

    // Relay LEDs (all 5 operations)
    expect((await rig.room.setRelayLedSync(on: false)).ok, isTrue);
    expect(rig.room.state.relayLed?.sync, isFalse);
    expect((await rig.room.setRelayLedBrightness(60)).ok, isTrue);
    expect(rig.room.state.relayLed?.brightness, 60);
    expect((await rig.room.setRelayLedEnabled(4, enabled: false)).ok, isTrue);
    expect(rig.room.state.relayLed?.mapped(4), isFalse);
    expect((await rig.room.setRelayLedMap(0xFF)).ok, isTrue);
    expect(rig.room.state.relayLed?.mapMask, 0xFF);
    expect((await rig.room.setRelayLedColor(2, on: true, rgb: 0xFF0000)).ok, isTrue);
    expect(rig.room.state.relayLed?.onColors[2], 0xFF0000);

    // Null relay_led clears honestly
    rig.paired.state['relay_led'] = null;
    await rig.room.sequentialFallbackRefresh();
    expect(rig.room.state.relayLed, isNull);

    rig.room.dispose();
    rig.sse.dispose();
    rig.session.dispose();
  });

  test('RyvoWifiController and RyvoOtaController run cleanly over paired transport', () async {
    final rig = await _makePairedRig(withRelayLeds: false);
    final wifi = RyvoWifiController(
      session: rig.session,
      scanPollInterval: const Duration(milliseconds: 5),
      connectPollInterval: const Duration(milliseconds: 5),
    );
    await wifi.refreshStatus();
    expect(wifi.status?.ssid, 'HomeWiFi');
    await wifi.startScan();
    expect(wifi.networks.single.ssid, 'HomeWiFi');
    expect(
      await wifi.connect(
        ssid: 'NewNet',
        wifiPassword: 'password123',
        hidden: false,
        locked: true,
      ),
      isTrue,
    );
    expect(wifi.status?.ssid, 'NewNet');
    await wifi.cancel();
    wifi.dispose();

    final tempFile = File('${Directory.systemTemp.path}/ryvo_paired_ota_test.bin');
    await tempFile.writeAsBytes(List<int>.filled(1024, 0xE9));
    final manifestBody = <String, dynamic>{
      'name': 'Ryvo 1.2.0',
      'version': '1.2.0',
      'project_name': 'ryvo.room1',
      'proto_ver': 1,
      'min_app_ver': '1.1.0',
      'signed': true,
      'builds': <Map<String, dynamic>>[
        <String, dynamic>{
          'chipFamily': 'ESP32',
          'ota': <String, dynamic>{
            'path': 'ryvo-room1.ota.bin',
            'md5': '0123456789abcdef0123456789abcdef',
            'sha256': List<String>.filled(64, '0').join(),
            'summary': 'Paired rig build',
            'release_url': 'https://github.com/iamaritrasaha/ryvo/releases',
          },
        },
      ],
    };
    final binBytes = Uint8List.fromList(List<int>.generate(2048, (i) => 0xE9));
    final ota = RyvoOtaController(
      session: rig.session,
      client: RyvoOtaClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/manifest.json') {
            return http.Response(jsonEncode(manifestBody), 200);
          }
          if (req.url.path == '/ryvo-room1.ota.bin') {
            return http.Response.bytes(binBytes, 200);
          }
          return http.Response('Not found', 404);
        }),
        manifestUrl: Uri.parse('https://releases.test/manifest.json'),
      ),
      filePicker: _FakeFilePicker(
        PickedFirmwareFile(name: 'fw.bin', sizeBytes: 1024, path: tempFile.path),
      ),
      reconnectPollInterval: const Duration(milliseconds: 5),
      uptimeGetter: () => (rig.paired.state['uptime_s'] as int),
      fileHasher: (path) async => Uint8List(32),
    );
    await ota.refreshStatus();
    expect(ota.phase, OtaPhase.idle);
    await ota.checkForUpdates();
    expect(ota.phase, OtaPhase.available);
    expect(ota.info?.title, 'Ryvo 1.2.0');
    final preEnsures = rig.paired.ensureCalls;
    rig.paired.nextUploadVer = '1.2.0';
    await ota.installUpdate();
    expect(ota.phase, OtaPhase.updated);
    expect(rig.paired.ensureCalls, greaterThan(preEnsures));

    rig.paired.state['uptime_s'] = 500;
    rig.paired.nextUploadVer = '1.3.0';
    await ota.pickBinFile();
    await ota.uploadSelectedFile();
    // One app-driven install upload + one manual file upload.
    expect(rig.paired.uploadCalls, 2);
    expect(ota.phase, OtaPhase.updated);
    expect(ota.info?.currentVersion, '1.3.0');

    if (await tempFile.exists()) await tempFile.delete();
    ota.dispose();
    rig.room.dispose();
    rig.sse.dispose();
    rig.session.dispose();
  });

  testWidgets('RyvoSettingsSheet shows paired encrypted controls instead of Basic Auth notice', (
    tester,
  ) async {
    final rig = await _makePairedRig(withRelayLeds: false);
    final sources = DataSourcesController(prefs: rig.prefs);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RyvoSettingsSheet(
            session: rig.session,
            room: rig.room,
            sources: sources,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final listView = find.byType(ListView).first;
    await tester.dragUntilVisible(
      find.text('PAIRED PHONES'),
      listView,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();

    expect(find.text('Encrypted'), findsOneWidget);
    expect(find.text('PAIRED PHONES'), findsOneWidget);
    expect(find.text('DISCONNECT'), findsOneWidget);
    expect(find.text('Forget paired board & phone key'), findsOneWidget);
    expect(find.text('USERNAME'), findsNothing);
    expect(find.text(RyvoConstants.pairedSecurityNote), findsNothing);

    sources.dispose();
    rig.room.dispose();
    rig.sse.dispose();
    rig.session.dispose();
  });
}
