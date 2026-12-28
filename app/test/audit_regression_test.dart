import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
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
import 'package:ryvo/ui/sign_in_screen.dart';
import 'package:ryvo/ui/widgets/paired_devices_sheet.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';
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
  final _d = StreamController<List<DiscoveredDevice>>.broadcast();
  final _e = StreamController<String>.broadcast();
  int startCalls = 0;
  int stopCalls = 0;
  @override
  Stream<List<DiscoveredDevice>> get devicesStream => _d.stream;
  @override
  Stream<String> get errorsStream => _e.stream;
  @override
  Future<void> start() async {
    startCalls++;
  }
  @override
  Future<void> stop() async {
    stopCalls++;
  }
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

class _ThrowingWindowClient extends RyvoPairedClient {
  _ThrowingWindowClient({required super.crypto});

  @override
  Future<List<PairedDeviceInfo>> listPairedDevices() async =>
      const <PairedDeviceInfo>[
        PairedDeviceInfo(keyId: 1, label: 'My Phone', pairedAtS: 100),
      ];

  @override
  Future<OpenLanWindowResult> openSecondPhoneWindow() async {
    throw const SocketException('network down');
  }
}

class _ControlledSoftAp implements SoftApConnector {
  int connectCalls = 0;
  int disconnectCalls = 0;
  Completer<SoftApResult>? pending;

  @override
  Future<SoftApResult> connect({
    required String ssid,
    required String password,
  }) async {
    connectCalls++;
    if (pending != null) return pending!.future;
    return const SoftApResult(ok: true);
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls++;
  }
}

class _FailOncePairClient extends RyvoPairedClient {
  _FailOncePairClient({required super.crypto});
  int pairCalls = 0;

  @override
  Future<({ActivePairingHandshake? handshake, String? error})> pairStartSession({
    required String baseUrl,
    required String mode,
    required String code,
    required String phoneLabel,
    String? expectedBoardId,
  }) async {
    return (handshake: null, error: 'unreachable');
  }

  @override
  Future<PairingHandshakeResult> pairWithBoard({
    required String baseUrl,
    required String mode,
    required String code,
    required String phoneLabel,
    String? expectedBoardId,
    String? wifiSsid,
    String? wifiPassword,
    bool wifiHidden = false,
  }) async {
    pairCalls++;
    return const PairingHandshakeResult(
      ok: false,
      error: 'Board unreachable during test.',
    );
  }
}

String _hexKey32() => List<String>.filled(32, 'aa').join();

void main() {
  test('RyvoPairedClient serializes authenticated seq ordering across concurrent requests', () async {
    final crypto = RyvoPairingCrypto(_FakeCrypto());
    final pairKeyHex = _hexKey32();
    final pairKey = RyvoPairingCrypto.fromHex(pairKeyHex)!;
    final sid8 = Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]);
    final sidHex = RyvoPairingCrypto.toHex(sid8);
    const boardId = '0123456789abcdef0123456789abcdef';
    Uint8List? sKey;
    final seenSeqs = <int>[];
    final firstGate = Completer<void>();
    var firstStarted = false;

    final mockHttp = MockClient((req) async {
      if (req.url.path == '/ryvo/v1/auth/hello') {
        final j = jsonDecode(req.body) as Map<String, dynamic>;
        final cNonceHex = '${j['c_nonce']}';
        final bNonce = Uint8List.fromList(List<int>.filled(16, 0x33));
        final bNonceHex = RyvoPairingCrypto.toHex(bNonce);
        sKey = await crypto.deriveSessionKey(
          pairKey: pairKey,
          cNonce: RyvoPairingCrypto.fromHex(cNonceHex)!,
          bNonce: bNonce,
          boardIdHex: boardId,
          keyId: 1,
          sessionIdHex: sidHex,
        );
        final proof = await crypto.computeHmacHex(
          sKey!,
          'board|$sidHex|$cNonceHex|$bNonceHex',
        );
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'session_id': sidHex,
            'b_nonce': bNonceHex,
            'board_id': boardId,
            'board_proof': proof,
            'proto_ver': 1,
            'min_app_ver': '1.1.0',
            'expires_in_s': 600,
          }),
          200,
        );
      }

      final seq = int.parse(req.headers['X-Ryvo-Seq']!);
      seenSeqs.add(seq);
      if (!firstStarted) {
        firstStarted = true;
        await firstGate.future;
      }
      final nonce = RyvoPairingCrypto.buildNonce(0x52, sid8, seq);
      final aad = Uint8List.fromList(
        utf8.encode('R\n${req.url.path}\n$sidHex\n$seq\n200'),
      );
      final ct = await crypto.backend.aesGcmEncrypt(
        key: sKey!,
        nonce: nonce,
        aad: aad,
        plaintext: Uint8List.fromList(utf8.encode('{"ok":true,"seq":$seq}')),
      );
      return http.Response(jsonEncode(<String, dynamic>{'ct': base64Encode(ct)}), 200);
    });

    final client = RyvoPairedClient(crypto: crypto, httpClient: mockHttp);
    client.configure(
      baseUrl: 'http://192.168.0.225',
      keyId: 1,
      pairKeyHex: pairKeyHex,
      expectedBoardId: boardId,
    );

    final f1 = client.getState();
    final f2 = client.getState();
    final f3 = client.sendCmd('set_relay', <String, dynamic>{'ch': 1, 'state': true});

    await Future<void>.delayed(const Duration(milliseconds: 20));
    // Only the first authenticated request should have been dispatched.
    expect(seenSeqs, <int>[1]);
    firstGate.complete();

    final results = await Future.wait<Map<String, dynamic>>(<Future<Map<String, dynamic>>>[
      f1,
      f2,
      f3,
    ]);
    expect(seenSeqs, <int>[1, 2, 3]);
    expect(results.map((r) => r['seq']).toList(), <int>[1, 2, 3]);
    client.close();
  });

  test('RyvoOtaController survives dropped status polls during confirm and keeps available state on refresh failure', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ryvo_device_url': 'http://192.168.0.225',
      'ryvo_web_username': 'ryvo',
      'ryvo_device_name': 'Ryvo Room 1',
    });
    final prefs = await RyvoPrefs.load();
    final secrets = _MemSecrets()..password = 'pass';
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/switch/Relay%201') {
            return http.Response('{"name":"Relay 1","value":false}', 200);
          }
          return http.Response('{}', 404);
        }),
      ),
      discovery: _FakeDiscovery(),
    );
    await session.attachMockHttpSessionForTest(
      baseUrl: 'http://192.168.0.225',
      username: 'ryvo',
      password: 'pass',
      deviceName: 'Ryvo Room 1',
    );

    var statusMode = 'avail';
    var failRefresh = false;
    var dropStatusOnce = false;
    var uptime = 100;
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
            'summary': 'Audit build',
            'release_url': 'https://github.com/iamaritrasaha/ryvo/releases',
          },
        },
      ],
    };
    final binBytes = Uint8List.fromList(List<int>.generate(2048, (i) => 0xE9));
    final otaClient = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          if (failRefresh) throw const SocketException('offline blip');
          if (dropStatusOnce) {
            dropStatusOnce = false;
            throw const SocketException('status dropped');
          }
          return http.Response(
            '{"state":"NO UPDATE","current_version":"${statusMode == 'avail' ? '1.0.0' : '1.2.0'}"}',
            200,
          );
        }
        if (req.url.path == '/manifest.json') {
          return http.Response(jsonEncode(manifestBody), 200);
        }
        if (req.url.path == '/ryvo-room1.ota.bin') {
          return http.Response.bytes(binBytes, 200);
        }
        return http.Response('Not found', 404);
      }),
      manifestUrl: Uri.parse('https://releases.test/manifest.json'),
    );

    final ota = RyvoOtaController(
      session: session,
      client: otaClient,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => uptime,
      fileHasher: (path) async => Uint8List(32),
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
            dropStatusOnce = true; // the first confirm poll drops
            statusMode = 'updated';
            uptime = 65;
            return const OtaUploadResult(
              statusCode: 200,
              body: 'Update Successful!',
              succeeded: true,
              explicitFail: false,
            );
          },
    );

    await ota.refreshStatus();
    expect(ota.phase, OtaPhase.idle);

    await ota.checkForUpdates();
    expect(ota.phase, OtaPhase.available);

    // Transient refresh failure preserves available state.
    failRefresh = true;
    await ota.refreshStatus();
    expect(ota.phase, OtaPhase.available);

    // Install succeeds even when a status poll drops during reconnect.
    failRefresh = false;
    await ota.installUpdate();
    expect(ota.busy, isFalse);
    expect(ota.phase, OtaPhase.updated);
    ota.dispose();
    session.dispose();
  });

  testWidgets('PairedDevicesSheet surfaces thrown openSecondPhoneWindow errors cleanly', (tester) async {
    final client = _ThrowingWindowClient(crypto: RyvoPairingCrypto(_FakeCrypto()));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PairedDevicesSheet(
            client: client,
            currentKeyId: 1,
            boardHost: '192.168.0.225',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('ADD ANOTHER PHONE'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Could not open pairing window'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PairWizardScreen AP retry returns to hotspot reconnect instead of pairing disconnected', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final softAp = _ControlledSoftAp();
    final pairClient = _FailOncePairClient(crypto: RyvoPairingCrypto(_FakeCrypto()));

    await tester.pumpWidget(
      MaterialApp(
        home: PairWizardScreen(
          prefs: prefs,
          secrets: _MemSecrets(),
          softAp: softAp,
          pairedClient: pairClient,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Move to typeCode -> wifi -> namePhone -> progress -> error in AP mode.
    await tester.tap(find.text('Type the code instead'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'AAAA-BBBB-CCCC-DDDD-EEEE');
    await tester.tap(find.text('CONTINUE TO WI-FI'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Home24');
    await tester.tap(find.text('CONTINUE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PAIR PHONE'));
    await tester.pumpAndSettle();

    expect(pairClient.pairCalls, 1);
    expect(find.text('Pairing didn\'t complete'), findsOneWidget);
    expect(find.textContaining('Stay connected'), findsNothing);

    // Retry pairing in AP mode without _apSsid routes back to Wi-Fi step instead
    // of calling pairWithBoard immediately while disconnected.
    await tester.tap(find.text('RETRY PAIRING'));
    await tester.pumpAndSettle();
    expect(pairClient.pairCalls, 1);
    expect(find.text('Choose your Wi-Fi'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SignInScreen displays authError below Reconnect button when pairing is stored', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    await prefs.savePairingMeta(
      baseUrl: 'http://192.168.0.225',
      deviceName: 'Ryvo Room 1',
      boardId: '0123456789abcdef0123456789abcdef',
      keyId: 1,
      hostname: 'ryvo-room1a.local',
    );
    final secrets = _MemSecrets()..pairKeyHex = _hexKey32();
    final ctrl = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(httpClient: MockClient((_) async => http.Response('{}', 500))),
      discovery: _FakeDiscovery(),
      pairedClient: _RejectingAuthClient(crypto: RyvoPairingCrypto(_FakeCrypto())),
      discoveryResolveTimeout: Duration.zero,
      lanProbe: () async => const <String>[],
    );
    await ctrl.boot();
    expect(ctrl.authError, isNotNull);

    await tester.pumpWidget(
      MaterialApp(
        home: SignInScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    final reconnectTop = tester.getTopLeft(find.text('Reconnect paired Ryvo')).dy;
    final errTop = tester.getTopLeft(find.text(ctrl.authError!)).dy;
    final pairBtnTop = tester.getTopLeft(find.text('Pair a Ryvo board')).dy;
    expect(errTop, greaterThan(reconnectTop));
    expect(errTop, lessThan(pairBtnTop));
    expect(find.text('MANUAL SIGN IN'), findsNothing);
    expect(find.text('Legacy Basic Auth'), findsNothing);
    expect(find.text('SIGN IN & VERIFY'), findsNothing);
    expect(find.text(ctrl.authError!), findsOneWidget);
    ctrl.dispose();
  });

  test('RyvoRoomController.setRoomName updates session node and prefs', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final secrets = _MemSecrets()..pairKeyHex = _hexKey32();
    final board = _NullRoutineBoardClient(crypto: RyvoPairingCrypto(_FakeCrypto()));
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(httpClient: MockClient((_) async => http.Response('{}', 500))),
      discovery: _FakeDiscovery(),
      pairedClient: board,
    );
    expect(
      await session.activatePairedSession(
        baseUrl: 'http://192.168.0.225',
        boardId: board.boardId,
        keyId: 1,
        pairKeyHex: _hexKey32(),
        hostname: 'ryvo-nullrt.local',
      ),
      isTrue,
    );
    final room = RyvoRoomController(
      session: session,
      sse: _FakeSse(),
      enableTimers: false,
      confirmTimeout: const Duration(milliseconds: 200),
    );
    expect((await room.setRoomName('Office')).ok, isTrue);
    expect(session.node?.deviceName, 'Office');
    expect(prefs.getDeviceName(), 'Office');
    room.dispose();
    session.dispose();
  });

  test('Paired setAllRelays(turnOn: false) rejects null routineStatus', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final secrets = _MemSecrets()..pairKeyHex = _hexKey32();
    final crypto = RyvoPairingCrypto(_FakeCrypto());
    final board = _NullRoutineBoardClient(crypto: crypto);
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(httpClient: MockClient((_) async => http.Response('{}', 500))),
      discovery: _FakeDiscovery(),
      pairedClient: board,
    );
    expect(
      await session.activatePairedSession(
        baseUrl: 'http://192.168.0.225',
        boardId: board.boardId,
        keyId: 1,
        pairKeyHex: _hexKey32(),
        hostname: 'ryvo-nullrt.local',
      ),
      isTrue,
    );

    final room = RyvoRoomController(
      session: session,
      sse: _FakeSse(),
      enableTimers: false,
      confirmTimeout: const Duration(milliseconds: 200),
    );
    final res = await room.setAllRelays(turnOn: false);
    expect(res.ok, isFalse);
    expect(res.routinesStopConfirmed, isFalse);
    room.dispose();
    session.dispose();
  });

  test('Reconnect maps raw network exceptions to short friendly messages', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final key = _hexKey32();
    final secrets = _MemSecrets()..pairKeyHex = key;
    await prefs.savePairingMeta(
      baseUrl: 'http://ryvo-7d2106.local',
      deviceName: 'Ryvo Room 1',
      boardId: '0123456789abcdef0123456789abcdef',
      keyId: 1,
      hostname: 'ryvo-7d2106.local',
    );
    final crypto = RyvoPairingCrypto(_FakeCrypto());
    final board = _ThrowingConnectClient(crypto: crypto);
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(httpClient: MockClient((_) async => http.Response('{}', 500))),
      discovery: _FakeDiscovery(),
      discoveryResolveTimeout: Duration.zero,
      lanProbe: () async => const <String>[],
      pairedClient: board,
    );

    board.errorToThrow = http.ClientException(
      "SocketException: Failed host lookup: 'ryvo-7d2106.local' "
      '(OS Error: No address associated with hostname, errno = 7)',
    );
    expect(await session.reconnectSavedPairing(), isFalse);
    expect(
      session.authError,
      'Could not reach your board. Connect to the same Wi-Fi and try again.',
    );
    expect(session.authError, isNot(contains('ClientException')));
    expect(session.authError, isNot(contains('SocketException')));
    expect(session.authError, isNot(contains('OS Error')));

    board.errorToThrow = TimeoutException(
      'Future not completed',
      const Duration(seconds: 5),
    );
    expect(await session.reconnectSavedPairing(), isFalse);
    expect(
      session.authError,
      'Board did not respond. Check that it is powered on and on this Wi-Fi.',
    );
    expect(session.authError, isNot(contains('TimeoutException')));
    session.dispose();
  });

  testWidgets('Security notice uses Security note heading instead of Local HTTP note', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RyvoHttpRiskNotice(text: 'Encrypted over local Wi-Fi.'),
        ),
      ),
    );
    expect(
      find.textContaining('Security note:', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('Local HTTP note:', findRichText: true),
      findsNothing,
    );
  });
}

class _ThrowingConnectClient extends RyvoPairedClient {
  _ThrowingConnectClient({required super.crypto});
  Object errorToThrow = const SocketException('unreachable');

  @override
  Future<PairedBoardSession> ensureSession({bool forceNew = false}) async {
    throw errorToThrow;
  }
}

class _RejectingAuthClient extends RyvoPairedClient {
  _RejectingAuthClient({required super.crypto});

  @override
  Future<PairedBoardSession> ensureSession({bool forceNew = false}) async {
    throw const PairedApiException(
      'This phone is no longer paired with that board.',
      statusCode: 401,
    );
  }
}

class _NullRoutineBoardClient extends RyvoPairedClient {
  _NullRoutineBoardClient({required super.crypto});
  final String boardId = '0123456789abcdef0123456789abcdef';
  String _roomName = 'Ryvo NullRt';

  @override
  Future<PairedBoardSession> ensureSession({bool forceNew = false}) async =>
      PairedBoardSession(
        sid8: Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]),
        sidHex: '0102030405060708',
        sKey: Uint8List(32),
        boardId: boardId,
        friendlyName: _roomName,
        fwVersion: '1.1.0',
        hostname: 'ryvo-nullrt.local',
        apSsid: 'ryvo-nullrt-setup',
        protoVer: 1,
        minAppVer: '1.1.0',
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      );

  @override
  Future<Map<String, dynamic>> getState() async => <String, dynamic>{
    'relays': List<bool>.filled(8, false),
    'friendly_name': _roomName,
    'room_name': _roomName,
    'hostname': 'ryvo-nullrt.local',
    'fw_ver': '1.1.0',
    'proto_ver': 1,
    'min_app_ver': '1.1.0',
    'routine_state': '',
  };

  @override
  Future<Map<String, dynamic>> sendCmd(
    String op, [
    Map<String, dynamic> args = const <String, dynamic>{},
  ]) async {
    if (op == 'set_room_name') {
      _roomName = '${args['name']}';
    }
    return <String, dynamic>{'ok': true};
  }
}
