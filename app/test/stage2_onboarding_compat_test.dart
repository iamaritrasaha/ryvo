import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_compat.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_ota_client.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/ryvo_softap.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/pair_wizard_screen.dart';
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
  _FakeDiscovery({this.onStart});
  final void Function(_FakeDiscovery self)? onStart;
  final _d = StreamController<List<DiscoveredDevice>>.broadcast();
  final _e = StreamController<String>.broadcast();
  void emitDevices(List<DiscoveredDevice> list) => _d.add(list);
  @override
  Stream<List<DiscoveredDevice>> get devicesStream => _d.stream;
  @override
  Stream<String> get errorsStream => _e.stream;
  @override
  Future<void> start() async {
    onStart?.call(this);
  }
  @override
  Future<void> stop() async {}
  @override
  void dispose() {
    unawaited(_d.close());
    unawaited(_e.close());
  }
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
  void kick() {}
  @override
  void disconnect() {}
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

class _FakeSoftAp implements SoftApConnector {
  int connectCalls = 0;
  int disconnectCalls = 0;
  String? lastSsid;
  SoftApResult nextResult = const SoftApResult(ok: true);

  @override
  Future<SoftApResult> connect({
    required String ssid,
    required String password,
  }) async {
    connectCalls++;
    lastSsid = ssid;
    return nextResult;
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls++;
  }
}

class _SimBoard {
  _SimBoard({
    required this.boardId,
    required this.hostname,
    required this.apSsid,
    required this.code,
  });

  final String boardId;
  final String hostname;
  final String apSsid;
  final String code;
  final int protoVer = 1;
  final String minAppVer = '1.1.0';
  String roomName = 'Living Room';
  String fwVer = '1.1.0';
  String latVer = '1.1.0';
  bool updAvail = false;
  String updSummary = '';
}

String _hexKey32() => List<String>.filled(32, 'aa').join();

void main() {
  test('RyvoCompat enforces strict semver and protocol version checks', () {
    expect(RyvoCompat.isNewerSemver('1.2.0', '1.1.0'), isTrue);
    expect(RyvoCompat.isNewerSemver('v1.1.1', '1.1.0'), isTrue);
    expect(RyvoCompat.isNewerSemver('1.1.0', '1.1.0'), isFalse);
    expect(RyvoCompat.isNewerSemver('1.0.9', '1.1.0'), isFalse);
    expect(RyvoCompat.isNewerSemver('bad', '1.1.0'), isFalse);

    expect(RyvoCompat.checkBoardCompat(protoVer: 1, minAppVer: '1.1.0'), isNull);
    expect(
      RyvoCompat.checkBoardCompat(protoVer: 2, minAppVer: '1.1.0'),
      contains('newer version'),
    );
    expect(
      RyvoCompat.checkBoardCompat(protoVer: 1, minAppVer: '2.0.0'),
      contains('v2.0.0'),
    );
  });

  test('Two-board simulation: connects strictly to scanned board, never ryvo-room1.local', () async {
    final boardA = _SimBoard(
      boardId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      hostname: 'ryvo-aaaaaa.local',
      apSsid: 'ryvo-aaaaaa-setup',
      code: 'AAAA-BBBB-CCCC-DDDD-EEEE',
    );
    final boardB = _SimBoard(
      boardId: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      hostname: 'ryvo-bbbbbb.local',
      apSsid: 'ryvo-bbbbbb-setup',
      code: '1111-2222-3333-4444-5555',
    );

    final crypto = RyvoPairingCrypto(_FakeCrypto());
    final pairKeyBytes = RyvoPairingCrypto.fromHex(_hexKey32())!;
    final attemptedHosts = <String>[];
    var serveWrongBoard = true;

    final mockHttp = MockClient((req) async {
      attemptedHosts.add(req.url.host);
      if (req.url.host == RyvoConstants.defaultHostname) {
        fail('Must NEVER fall back to fixed ryvo-room1.local');
      }
      final b = serveWrongBoard ? boardB : boardA;
      if (req.url.path == '/ryvo/v1/auth/hello') {
        final j = jsonDecode(req.body) as Map<String, dynamic>;
        final cNonceHex = '${j['c_nonce']}';
        final cNonce = RyvoPairingCrypto.fromHex(cNonceHex)!;
        const sidHex = '0102030405060708';
        final bNonce = Uint8List.fromList(List<int>.filled(16, 0x33));
        final bNonceHex = RyvoPairingCrypto.toHex(bNonce);
        final sKey = await crypto.deriveSessionKey(
          pairKey: pairKeyBytes,
          cNonce: cNonce,
          bNonce: bNonce,
          boardIdHex: b.boardId,
          keyId: 1,
          sessionIdHex: sidHex,
        );
        final proof = await crypto.computeHmacHex(
          sKey,
          'board|$sidHex|$cNonceHex|$bNonceHex',
        );
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'session_id': sidHex,
            'b_nonce': bNonceHex,
            'board_id': b.boardId,
            'hostname': b.hostname,
            'ap_ssid': b.apSsid,
            'proto_ver': b.protoVer,
            'min_app_ver': b.minAppVer,
            'friendly_name': b.roomName,
            'fw_version': b.fwVer,
            'fw_ver': b.fwVer,
            'expires_in_s': 900,
            'board_proof': proof,
          }),
          200,
        );
      }
      if (req.url.path == '/ryvo/v1/state') {
        const sidHex = '0102030405060708';
        final sid8 = RyvoPairingCrypto.fromHex(sidHex)!;
        final seq = int.parse(req.headers['X-Ryvo-Seq']!);
        final sKey = await crypto.deriveSessionKey(
          pairKey: pairKeyBytes,
          cNonce: Uint8List(16), // unused in this direct check
          bNonce: Uint8List(16),
          boardIdHex: b.boardId,
          keyId: 1,
          sessionIdHex: sidHex,
        );
        final _ = (sid8, seq, sKey);
      }
      return http.Response('{"ok":false,"error":"not_found"}', 404);
    });

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final secrets = _MemSecrets();
    final pairedClient = RyvoPairedClient(crypto: crypto, httpClient: mockHttp);
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(httpClient: MockClient((_) async => http.Response('{}', 500))),
      discovery: _FakeDiscovery(),
      pairedClient: pairedClient,
    );

    // Board B answers on Board A's scanned URL -> rejected with board_mismatch.
    final okWrong = await session.activatePairedSession(
      baseUrl: 'http://192.168.0.101',
      boardId: boardA.boardId,
      keyId: 1,
      pairKeyHex: _hexKey32(),
      hostname: boardA.hostname,
      apSsid: boardA.apSsid,
    );
    expect(okWrong, isFalse);
    expect(session.authError, contains('unexpected board ID'));
    expect(attemptedHosts, isNot(contains(RyvoConstants.defaultHostname)));

    // Unreachable board with no hostname still never falls back to ryvo-room1.local.
    attemptedHosts.clear();
    serveWrongBoard = false;
    final okNoHost = await session.activatePairedSession(
      baseUrl: 'http://192.168.0.199',
      boardId: boardA.boardId,
      keyId: 1,
      pairKeyHex: _hexKey32(),
    );
    expect(okNoHost, isFalse);
    expect(attemptedHosts, isNot(contains(RyvoConstants.defaultHostname)));

    session.dispose();
  });

  test('NSD fallback resolves matching .local board IPv4 and ignores other boards', () async {
    final targetBoardId = '7d210600000000000000000000000001';
    final targetHost = 'ryvo-7d2106.local';
    final pairKeyHex = _hexKey32();
    final pairKey = RyvoPairingCrypto.fromHex(pairKeyHex)!;
    final crypto = RyvoPairingCrypto(_FakeCrypto());
    final attemptedHosts = <String>[];
    final sid8 = Uint8List.fromList(List<int>.generate(8, (i) => i + 11));
    final sidHex = RyvoPairingCrypto.toHex(sid8);
    Uint8List? sKey;

    final mockHttp = MockClient((req) async {
      attemptedHosts.add(req.url.host);
      if (req.url.host.endsWith('.local')) {
        throw const SocketException('Failed host lookup');
      }
      if (req.url.host == '192.168.0.225' && req.url.path == '/ryvo/v1/auth/hello') {
        final b = jsonDecode(req.body) as Map<String, dynamic>;
        final cNonceHex = '${b['c_nonce']}';
        final bNonce = Uint8List.fromList(List<int>.filled(16, 0x22));
        final bNonceHex = RyvoPairingCrypto.toHex(bNonce);
        sKey = await crypto.deriveSessionKey(
          pairKey: pairKey,
          cNonce: RyvoPairingCrypto.fromHex(cNonceHex)!,
          bNonce: bNonce,
          boardIdHex: targetBoardId,
          sessionIdHex: sidHex,
          keyId: 1,
        );
        final boardProof = await crypto.computeHmacHex(
          sKey!,
          'board|$sidHex|$cNonceHex|$bNonceHex',
        );
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'session_id': sidHex,
            'b_nonce': bNonceHex,
            'board_proof': boardProof,
            'board_id': targetBoardId,
            'hostname': targetHost,
            'ap_ssid': 'ryvo-7d2106-setup',
            'proto_ver': 1,
            'min_app_ver': '1.1.0',
            'friendly_name': 'Ryvo Room 1',
            'fw_version': '1.1.0',
            'expires_in_s': 600,
          }),
          200,
        );
      }
      if (req.url.host == '192.168.0.225' && req.url.path == '/ryvo/v1/state') {
        final seq = int.parse(req.headers['X-Ryvo-Seq']!);
        final plain = jsonEncode(<String, dynamic>{
          'ok': true,
          'proto_ver': 1,
          'min_app_ver': '1.1.0',
          'hostname': targetHost,
          'ap_ssid': 'ryvo-7d2106-setup',
          'friendly_name': 'Ryvo Room 1',
          'room_name': 'Ryvo Room 1',
          'fw_ver': '1.1.0',
          'relays': <bool>[false, false, false, false, false, false, false, false],
          'wifi': <String, dynamic>{
            'ip': '192.168.0.225',
            'ssid': 'Hrik',
            'mdns': targetHost,
          },
        });
        final nonce = RyvoPairingCrypto.buildNonce(0x52, sid8, seq);
        final aad = Uint8List.fromList(utf8.encode('R\n/ryvo/v1/state\n$sidHex\n$seq\n200'));
        final ct = await crypto.backend.aesGcmEncrypt(
          key: sKey!,
          nonce: nonce,
          aad: aad,
          plaintext: Uint8List.fromList(utf8.encode(plain)),
        );
        return http.Response(jsonEncode(<String, dynamic>{'ct': base64Encode(ct)}), 200);
      }
      return http.Response('{"ok":false,"error":"not_found"}', 404);
    });

    final fakeDisc = _FakeDiscovery(
      onStart: (self) {
        Future<void>.delayed(const Duration(milliseconds: 20), () {
          // Emit a different board first to verify strict hostname isolation.
          self.emitDevices(<DiscoveredDevice>[
            const DiscoveredDevice(
              serviceName: 'ryvo-other9',
              ip: '192.168.0.230',
              httpPort: 80,
              friendlyName: 'Other Room',
              projectName: 'ryvo.room1',
            ),
            const DiscoveredDevice(
              serviceName: 'ryvo-7d2106',
              ip: '192.168.0.225',
              httpPort: 80,
              friendlyName: 'Ryvo Room 1',
              projectName: 'ryvo.room1',
            ),
          ]);
        });
      },
    );

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final secrets = _MemSecrets();
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(httpClient: MockClient((_) async => http.Response('{}', 500))),
      discovery: fakeDisc,
      pairedClient: RyvoPairedClient(crypto: crypto, httpClient: mockHttp),
      discoveryResolveTimeout: const Duration(seconds: 2),
    );

    final ok = await session.activatePairedSession(
      baseUrl: 'http://$targetHost',
      boardId: targetBoardId,
      keyId: 1,
      pairKeyHex: pairKeyHex,
      hostname: targetHost,
      apSsid: 'ryvo-7d2106-setup',
    );
    expect(ok, isTrue);
    expect(attemptedHosts, contains('192.168.0.225'));
    expect(attemptedHosts, isNot(contains('192.168.0.230')));
    expect(session.node?.baseUrl, 'http://192.168.0.225');
    expect(session.pairHostname, targetHost);
    expect(prefs.getDeviceUrl(), 'http://192.168.0.225');
    expect(prefs.getPairHostname(), targetHost);

    session.dispose();
  });

  test('LAN probe fallback skips routers and wrong boards, verifies matching board_id', () async {
    final targetBoardId = '7d210600000000000000000000000002';
    final otherBoardId = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    final targetHost = 'ryvo-7d2106.local';
    final pairKeyHex = _hexKey32();
    final pairKey = RyvoPairingCrypto.fromHex(pairKeyHex)!;
    final crypto = RyvoPairingCrypto(_FakeCrypto());
    final sid8 = Uint8List.fromList(List<int>.generate(8, (i) => i + 21));
    final sidHex = RyvoPairingCrypto.toHex(sid8);
    Uint8List? sKey;
    final attempted = <String>[];

    final mockHttp = MockClient((req) async {
      attempted.add(req.url.host);
      if (req.url.host.endsWith('.local')) {
        throw const SocketException('Failed host lookup');
      }
      if (req.url.host == '192.168.0.1') {
        return http.Response('<html>router admin</html>', 200);
      }
      if (req.url.host == '192.168.0.230' && req.url.path == '/ryvo/v1/auth/hello') {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'session_id': sidHex,
            'b_nonce': RyvoPairingCrypto.toHex(Uint8List(16)),
            'board_proof': RyvoPairingCrypto.toHex(Uint8List(32)),
            'board_id': otherBoardId,
            'hostname': 'ryvo-other.local',
            'proto_ver': 1,
            'min_app_ver': '1.1.0',
          }),
          200,
        );
      }
      if (req.url.host == '192.168.0.225' && req.url.path == '/ryvo/v1/auth/hello') {
        final b = jsonDecode(req.body) as Map<String, dynamic>;
        final cNonceHex = '${b['c_nonce']}';
        final bNonce = Uint8List.fromList(List<int>.filled(16, 0x44));
        final bNonceHex = RyvoPairingCrypto.toHex(bNonce);
        sKey = await crypto.deriveSessionKey(
          pairKey: pairKey,
          cNonce: RyvoPairingCrypto.fromHex(cNonceHex)!,
          bNonce: bNonce,
          boardIdHex: targetBoardId,
          sessionIdHex: sidHex,
          keyId: 1,
        );
        final boardProof = await crypto.computeHmacHex(
          sKey!,
          'board|$sidHex|$cNonceHex|$bNonceHex',
        );
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'session_id': sidHex,
            'b_nonce': bNonceHex,
            'board_proof': boardProof,
            'board_id': targetBoardId,
            'hostname': targetHost,
            'ap_ssid': 'ryvo-7d2106-setup',
            'proto_ver': 1,
            'min_app_ver': '1.1.0',
            'friendly_name': 'Ryvo Room 1',
            'fw_version': '1.1.0',
            'expires_in_s': 600,
          }),
          200,
        );
      }
      if (req.url.host == '192.168.0.225' && req.url.path == '/ryvo/v1/state') {
        final seq = int.parse(req.headers['X-Ryvo-Seq']!);
        final plain = jsonEncode(<String, dynamic>{
          'ok': true,
          'proto_ver': 1,
          'min_app_ver': '1.1.0',
          'hostname': targetHost,
          'ap_ssid': 'ryvo-7d2106-setup',
          'friendly_name': 'Ryvo Room 1',
          'room_name': 'Ryvo Room 1',
          'fw_ver': '1.1.0',
          'relays': <bool>[false, false, false, false, false, false, false, false],
          'wifi': <String, dynamic>{'ip': '192.168.0.225', 'ssid': 'Hrik', 'mdns': targetHost},
        });
        final nonce = RyvoPairingCrypto.buildNonce(0x52, sid8, seq);
        final aad = Uint8List.fromList(utf8.encode('R\n/ryvo/v1/state\n$sidHex\n$seq\n200'));
        final ct = await crypto.backend.aesGcmEncrypt(
          key: sKey!,
          nonce: nonce,
          aad: aad,
          plaintext: Uint8List.fromList(utf8.encode(plain)),
        );
        return http.Response(jsonEncode(<String, dynamic>{'ct': base64Encode(ct)}), 200);
      }
      return http.Response('{"ok":false,"error":"not_found"}', 404);
    });

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: _MemSecrets(),
      api: RyvoApiClient(httpClient: MockClient((_) async => http.Response('{}', 500))),
      discovery: _FakeDiscovery(),
      pairedClient: RyvoPairedClient(crypto: crypto, httpClient: mockHttp),
      discoveryResolveTimeout: Duration.zero,
      lanProbe: () async => const <String>[
        'http://192.168.0.1',
        'http://192.168.0.230',
        'http://192.168.0.225',
      ],
    );

    final ok = await session.activatePairedSession(
      baseUrl: 'http://$targetHost',
      boardId: targetBoardId,
      keyId: 1,
      pairKeyHex: pairKeyHex,
      hostname: targetHost,
    );
    expect(ok, isTrue);
    expect(attempted, containsAll(<String>['192.168.0.1', '192.168.0.230', '192.168.0.225']));
    expect(session.node?.baseUrl, 'http://192.168.0.225');
    expect(prefs.getDeviceUrl(), 'http://192.168.0.225');
    session.dispose();
  });

  test('Encrypted SoftAP 2.4 GHz Wi-Fi scan uses Q/A nonces and rejects tampering', () async {
    final crypto = RyvoPairingCrypto(_FakeCrypto());
    final pairIdHex = '0102030405060708';
    final pairId8 = RyvoPairingCrypto.fromHex(pairIdHex)!;
    final confirmKey = Uint8List.fromList(List<int>.filled(32, 0x42));
    var tamperReply = false;

    final client = RyvoPairedClient(
      crypto: crypto,
      httpClient: MockClient((req) async {
        expect(req.url.path, '/ryvo/v1/pair/wifi');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final seq = body['seq'] as int;
        final ctBytes = base64Decode('${body['ct']}');
        final reqNonce = RyvoPairingCrypto.buildNonce(0x51, pairId8, seq);
        final reqAad = Uint8List.fromList(utf8.encode('Q\n$pairIdHex\n$seq'));
        final pt = await crypto.backend.aesGcmDecrypt(
          key: confirmKey,
          nonce: reqNonce,
          aad: reqAad,
          ciphertextAndTag: ctBytes,
        );
        expect(pt, isNotNull);
        final inner = jsonDecode(utf8.decode(pt!)) as Map<String, dynamic>;
        final plainResp = inner['action'] == 'scan'
            ? '{"ok":true,"scanning":true}'
            : '{"scanning":false,"error":"","hidden_count":0,"networks":[{"ssid":"Home24","rssi":-50,"lock":true,"channel":1}]}';
        final respNonce = RyvoPairingCrypto.buildNonce(0x41, pairId8, seq);
        final respAad = Uint8List.fromList(utf8.encode('A\n$pairIdHex\n$seq\n200'));
        final encResp = await crypto.backend.aesGcmEncrypt(
          key: confirmKey,
          nonce: respNonce,
          aad: respAad,
          plaintext: Uint8List.fromList(utf8.encode(plainResp)),
        );
        if (tamperReply) encResp[0] ^= 0xFF;
        return http.Response(jsonEncode(<String, dynamic>{'ct': base64Encode(encResp)}), 200);
      }),
    );

    final hs = ActivePairingHandshake(
      baseUrl: 'http://192.168.4.1',
      mode: 'ap',
      boardId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      keyId: 1,
      pairIdHex: pairIdHex,
      pairId8: pairId8,
      cNonceHex: '00' * 16,
      bNonceHex: '11' * 16,
      pairKey: Uint8List(32),
      confirmKey: confirmKey,
      friendlyName: 'Ryvo',
      fwVersion: '1.1.0',
      hostname: 'ryvo-aaaaaa.local',
      apSsid: 'ryvo-aaaaaa-setup',
    );

    expect((await client.sendPairWifiOp(hs, 'scan'))['scanning'], isTrue);
    final results = await client.sendPairWifiOp(hs, 'results');
    expect((results['networks'] as List).single['ssid'], 'Home24');
    expect(hs.wifiScanSeq, 2);

    tamperReply = true;
    expect(
      () => client.sendPairWifiOp(hs, 'results'),
      throwsA(isA<PairedApiException>().having((e) => e.code, 'code', 'bad_resp_mac')),
    );
    client.close();
  });

  test('RyvoOtaController blocks downgrades and runs silent autoCheckIfDue cooldown', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final secrets = _MemSecrets();
    final crypto = RyvoPairingCrypto(_FakeCrypto());
    var manifestFetches = 0;

    final paired = _MiniPairedClient(
      crypto: crypto,
      onCmd: (op, args) async => <String, dynamic>{'ok': true},
      state: <String, dynamic>{
        'cur_ver': '1.1.0',
        'lat_ver': '1.0.9',
        'upd_avail': true,
        'upd_status': '',
        'upd_progress': null,
      },
    );
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(httpClient: MockClient((_) async => http.Response('{}', 500))),
      discovery: _FakeDiscovery(),
      pairedClient: paired,
    );
    await session.activatePairedSession(
      baseUrl: 'http://192.168.0.105',
      boardId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      keyId: 1,
      pairKeyHex: _hexKey32(),
      hostname: 'ryvo-aaaaaa.local',
    );

    final ota = RyvoOtaController(
      session: session,
      client: RyvoOtaClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/manifest.json') {
            manifestFetches++;
            // Downgrade manifest: 1.0.9 < the board's 1.1.0.
            return http.Response(
              jsonEncode(<String, dynamic>{
                'name': 'Ryvo 1.0.9',
                'version': '1.0.9',
                'project_name': 'ryvo.room1',
                'proto_ver': 1,
                'min_app_ver': '1.0.0',
                'signed': true,
                'builds': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'chipFamily': 'ESP32',
                    'ota': <String, dynamic>{
                      'path': 'ryvo-room1.ota.bin',
                      'md5': '0123456789abcdef0123456789abcdef',
                      'sha256': '00' * 32,
                    },
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 500);
        }),
        manifestUrl: Uri.parse('https://releases.test/manifest.json'),
      ),
      autoCheckCooldown: const Duration(hours: 6),
    );
    await ota.refreshStatus();
    expect(ota.phase, OtaPhase.idle);
    await ota.checkForUpdates();
    // Downgrade manifest (1.0.9 < 1.1.0) must never become available.
    expect(ota.phase, OtaPhase.upToDate);
    expect(ota.canInstall, isFalse);

    await ota.autoCheckIfDue();
    await ota.autoCheckIfDue();
    // Cooldown suppressed the second silent auto-check.
    expect(manifestFetches, 2);

    ota.dispose();
    session.dispose();
  });

  test('RyvoRoomController.setRoomName saves and confirms via readback', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final secrets = _MemSecrets();
    final state = <String, dynamic>{
      'relays': List<bool>.filled(8, false),
      'room_name': 'Ryvo Room 1',
      'friendly_name': 'Ryvo Room 1',
      'fw_ver': '1.1.0',
      'proto_ver': 1,
      'min_app_ver': '1.1.0',
    };
    final paired = _MiniPairedClient(
      crypto: RyvoPairingCrypto(_FakeCrypto()),
      state: state,
      onCmd: (op, args) async {
        if (op == 'set_room_name') {
          state['room_name'] = args['name'];
          state['friendly_name'] = args['name'];
        }
        return <String, dynamic>{'ok': true};
      },
    );
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(httpClient: MockClient((_) async => http.Response('{}', 500))),
      discovery: _FakeDiscovery(),
      pairedClient: paired,
    );
    await session.activatePairedSession(
      baseUrl: 'http://192.168.0.105',
      boardId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      keyId: 1,
      pairKeyHex: _hexKey32(),
      hostname: 'ryvo-aaaaaa.local',
    );
    final room = RyvoRoomController(
      session: session,
      sse: _FakeSse(),
      enableTimers: false,
      confirmTimeout: const Duration(milliseconds: 500),
    );
    expect((await room.setRoomName('Study Room')).ok, isTrue);
    expect(room.state.roomTitle, 'Study Room');
    room.dispose();
    session.dispose();
  });

  testWidgets('PairWizardScreen resumes at room/switch naming and clears pending flag', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    await prefs.setOnboardingNamingPending(true);
    final secrets = _MemSecrets();
    final softAp = _FakeSoftAp();
    String? savedRoom;
    List<String>? savedSwitches;

    await tester.pumpWidget(
      MaterialApp(
        home: PairWizardScreen(
          prefs: prefs,
          secrets: secrets,
          softAp: softAp,
          resumeAtNaming: true,
          initialRoomName: 'Master Bedroom',
          onSaveRoomAndSwitches: (roomName, switchNames) async {
            savedRoom = roomName;
            savedSwitches = switchNames;
            return null;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Name your room & switches'), findsOneWidget);
    await tester.ensureVisible(find.text('SAVE & FINISH SETUP'));
    await tester.tap(find.text('SAVE & FINISH SETUP'));
    await tester.pumpAndSettle();

    expect(savedRoom, 'Master Bedroom');
    expect(savedSwitches, hasLength(8));
    expect(prefs.isOnboardingNamingPending(), isFalse);
  });

  testWidgets('PairWizardScreen releases SoftAP when closed mid-setup', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final secrets = _MemSecrets();
    final softAp = _FakeSoftAp();

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () {
                Navigator.of(ctx).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PairWizardScreen(
                      prefs: prefs,
                      secrets: secrets,
                      softAp: softAp,
                    ),
                  ),
                );
              },
              child: const Text('OPEN'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();
    // Simulate popping the wizard abruptly (app closing / user cancelling).
    Navigator.of(tester.element(find.byType(PairWizardScreen))).pop();
    await tester.pumpAndSettle();
    expect(softAp.connectCalls, 0);
  });
}

class _MiniPairedClient extends RyvoPairedClient {
  _MiniPairedClient({
    required super.crypto,
    required this.state,
    required this.onCmd,
  });

  final Map<String, dynamic> state;
  final Future<Map<String, dynamic>> Function(
    String op,
    Map<String, dynamic> args,
  ) onCmd;

  @override
  Future<PairedBoardSession> ensureSession({bool forceNew = false}) async =>
      PairedBoardSession(
        sid8: Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]),
        sidHex: '0102030405060708',
        sKey: Uint8List(32),
        boardId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        friendlyName: '${state['room_name'] ?? 'Ryvo'}',
        fwVersion: '${state['cur_ver'] ?? '1.1.0'}',
        hostname: 'ryvo-aaaaaa.local',
        apSsid: 'ryvo-aaaaaa-setup',
        protoVer: 1,
        minAppVer: '1.1.0',
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      );

  @override
  Future<Map<String, dynamic>> getState() async =>
      Map<String, dynamic>.from(state);

  @override
  Future<Map<String, dynamic>> sendCmd(
    String op, [
    Map<String, dynamic> args = const <String, dynamic>{},
  ]) => onCmd(op, args);
}
