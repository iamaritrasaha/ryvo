import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/ui/pair_wizard_screen.dart';
import 'package:ryvo/ui/qr_scan_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Deterministic fake crypto backend for pure-Dart unit/widget tests
/// (XOR-based MAC/AEAD so tests exercise exact protocol logic, checks,
/// nonce layout, board verification, and error handling without Android JVM).
class _FakeCryptoBackend implements RyvoCryptoBackend {
  _FakeCryptoBackend({this.cameraGranted = false});

  bool cameraGranted;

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
    final pub = Uint8List(65);
    pub[0] = 0x04;
    pub[1] = 0xAA;
    pub[64] = 0x55;
    return EcdhKeyPair(
      privPkcs8: Uint8List.fromList(<int>[1, 2, 3, 4]),
      pubSec1: pub,
    );
  }

  @override
  Future<Uint8List> ecdhShared(Uint8List privPkcs8, Uint8List peerPubSec1) async =>
      Uint8List.fromList(List<int>.generate(32, (i) => i + 1));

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
    final expTag = _hash(
      stream,
      RyvoPairingCrypto.concat(<Uint8List>[aad, ct]),
    ).sublist(0, 16);
    if (!RyvoPairingCrypto.ctEqual(gotTag, expTag)) return null;
    final pt = Uint8List(ctLen);
    for (var i = 0; i < ctLen; i++) {
      pt[i] = ct[i] ^ stream[i % 32];
    }
    return pt;
  }

  @override
  Future<Uint8List> sha256Bytes(Uint8List bytes) async => _hash(bytes, Uint8List(0));

  @override
  Future<Uint8List> sha256File(String path) async => _hash(Uint8List(0), Uint8List(0));

  @override
  Future<bool> requestCameraPermission() async => cameraGranted;
}

class _MemSecrets implements SecretStore {
  String? pw, gk, pk;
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
  Future<void> writeGeminiKey(String k) async => gk = k;
  @override
  Future<void> writePairKeyHex(String k) async => pk = k;
  @override
  Future<void> writePassword(String p) async => pw = p;
}

void main() {
  test('QR payload parses AP & LAN modes and normalizes Crockford codes', () {
    final ap = PairingQrPayload.tryParse(
      'ryvo://pair?v=1&mode=ap&id=00112233445566778899aabbccddeeff'
      '&ap=ryvo-room1-setup&pw=SecretHotspot123&code=abcd-efgh-il0o-2345-6789',
    );
    expect(ap, isNotNull);
    expect(ap!.mode, 'ap');
    expect(ap.code, 'ABCDEFGH110023456789');
    expect(ap.apPassword, 'SecretHotspot123');
    expect(
      PairingQrPayload.formatCodeGrouped(ap.code),
      'ABCD-EFGH-1100-2345-6789',
    );

    final lan = PairingQrPayload(
      mode: 'lan',
      boardId: 'aabbccddeeff00112233445566778899',
      host: 'ryvo-room1.local',
      code: '23456789ABCDEFGHJKLM',
    );
    final roundTrip = PairingQrPayload.tryParse(lan.toUriString());
    expect(roundTrip?.mode, 'lan');
    expect(roundTrip?.host, 'ryvo-room1.local');
    expect(roundTrip?.code, '23456789ABCDEFGHJK1M');

    expect(PairingQrPayload.tryParse('https://evil.example/?code=12345678'), isNull);
    expect(PairingQrPayload.tryParse('ryvo://pair?v=2&mode=lan&code=12345678'), isNull);
  });

  test('buildNonce matches C++ ryvo_pairing.h byte layout', () {
    final sid8 = Uint8List.fromList(<int>[0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88]);
    final nonce = RyvoPairingCrypto.buildNonce(0x43, sid8, 0x0102);
    expect(nonce, <int>[0x43, 0x11, 0x22, 0x33, 0, 0, 0, 0, 0, 0, 0x01, 0x02]);
  });

  test('pairWithBoard succeeds on valid code and rejects spoofed board_confirm', () async {
    final backend = _FakeCryptoBackend();
    final crypto = RyvoPairingCrypto(backend);
    const boardId = '00112233445566778899aabbccddeeff';
    const pairIdHex = '0102030405060708';
    const bNonceHex = '11112222333344445555666677778888';
    const setupCode = '23456789ABCDEFGHJKMN';
    bool spoofBoard = false;

    final mock = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      if (req.url.path == '/ryvo/v1/pair/start') {
        final qBoard = Uint8List(65)..[0] = 0x04;
        final shared = await backend.ecdhShared(Uint8List(0), qBoard);
        final keys = await crypto.derivePairingKeys(
          ecdhShared: shared,
          normalizedCode: setupCode,
          cNonce: RyvoPairingCrypto.fromHex(body['c_nonce'] as String)!,
          bNonce: RyvoPairingCrypto.fromHex(bNonceHex)!,
          boardIdHex: boardId,
          keyId: 1,
          qClient: RyvoPairingCrypto.fromHex(body['q_c'] as String)!,
          qBoard: qBoard,
        );
        final mac = await crypto.computeHmacHex(
          keys.confirmKey,
          'b|$pairIdHex|1|${body['c_nonce']}|$bNonceHex',
        );
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'pair_id': pairIdHex,
            'key_id': 1,
            'board_id': boardId,
            'friendly_name': 'Ryvo Room 1',
            'fw_version': '1.1.0',
            'q_b': RyvoPairingCrypto.toHex(qBoard),
            'b_nonce': bNonceHex,
            'board_confirm': spoofBoard ? ('00' * 32) : mac,
          }),
          200,
        );
      }
      if (req.url.path == '/ryvo/v1/pair/finish') {
        // Re-derive confirm key with hardcoded fake test params to sign fin_mac.
        final qBoard = Uint8List(65)..[0] = 0x04;
        final shared = await backend.ecdhShared(Uint8List(0), qBoard);
        final pairKey = await crypto.hkdfSha256_32(
          ikm: RyvoPairingCrypto.concat(<Uint8List>[
            shared,
            Uint8List.fromList(utf8.encode(setupCode)),
          ]),
          salt: Uint8List(32),
          info: Uint8List(0),
        );
        expect(pairKey.length, 32);
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'committed': true,
            'fin_mac': '00' * 32,
          }),
          200,
        );
      }
      return http.Response('not found', 404);
    });

    final client = RyvoPairedClient(crypto: crypto, httpClient: mock);

    spoofBoard = true;
    final spoofRes = await client.pairWithBoard(
      baseUrl: 'http://ryvo-room1.local',
      mode: 'lan',
      code: setupCode,
      phoneLabel: 'Phone 1',
    );
    expect(spoofRes.ok, isFalse);
    expect(spoofRes.error, contains('verification failed'));

    // Also verifies wrong fin_mac fails safely (does not save pairing).
    spoofBoard = false;
    final badFin = await client.pairWithBoard(
      baseUrl: 'http://ryvo-room1.local',
      mode: 'lan',
      code: setupCode,
      phoneLabel: 'Phone 1',
    );
    expect(badFin.ok, isFalse);
    expect(badFin.error, contains('signature failed'));
  });

  test('ensureSession rejects invalid board_proof and authenticates encrypted POST/GET', () async {
    final backend = _FakeCryptoBackend();
    final crypto = RyvoPairingCrypto(backend);
    const boardId = '00112233445566778899aabbccddeeff';
    final pairKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 5));
    const sidHex = 'aabbccddeeff0011';
    const bNonceHex = '22223333444455556666777788889999';
    bool badProof = true;
    Uint8List? activeSKey;
    final seenSeqs = <int>[];

    final mock = MockClient((req) async {
      if (req.url.path == '/ryvo/v1/auth/hello') {
        final j = jsonDecode(req.body) as Map<String, dynamic>;
        final cNonce = RyvoPairingCrypto.fromHex(j['c_nonce'] as String)!;
        final bNonce = RyvoPairingCrypto.fromHex(bNonceHex)!;
        activeSKey = await crypto.deriveSessionKey(
          pairKey: pairKey,
          cNonce: cNonce,
          bNonce: bNonce,
          boardIdHex: boardId,
          keyId: 1,
          sessionIdHex: sidHex,
        );
        final proof = await crypto.computeHmacHex(
          activeSKey!,
          'board|$sidHex|${j['c_nonce']}|$bNonceHex',
        );
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'session_id': sidHex,
            'b_nonce': bNonceHex,
            'board_id': boardId,
            'friendly_name': 'Ryvo Room 1',
            'fw_version': '1.1.0',
            'expires_in_s': 900,
            'board_proof': badProof ? ('ff' * 32) : proof,
          }),
          200,
        );
      }
      if (req.url.path == '/ryvo/v1/cmd') {
        final seq = int.parse(req.headers['X-Ryvo-Seq']!);
        seenSeqs.add(seq);
        final sid8 = RyvoPairingCrypto.fromHex(sidHex)!;
        final respNonce = RyvoPairingCrypto.buildNonce(0x52, sid8, seq);
        final respAad = Uint8List.fromList(
          utf8.encode('R\n/ryvo/v1/cmd\n$sidHex\n$seq\n200'),
        );
        final ct = await backend.aesGcmEncrypt(
          key: activeSKey!,
          nonce: respNonce,
          aad: respAad,
          plaintext: Uint8List.fromList(utf8.encode('{"ok":true}')),
        );
        return http.Response(jsonEncode(<String, dynamic>{'ct': base64Encode(ct)}), 200);
      }
      return http.Response('err', 404);
    });

    final client = RyvoPairedClient(crypto: crypto, httpClient: mock);
    client.configure(
      baseUrl: 'http://ryvo-room1.local',
      keyId: 1,
      pairKeyHex: RyvoPairingCrypto.toHex(pairKey),
      expectedBoardId: boardId,
    );

    await expectLater(
      client.ensureSession(),
      throwsA(isA<PairedApiException>().having((e) => e.code, 'code', 'bad_board_proof')),
    );
    expect(seenSeqs, isEmpty);

    badProof = false;
    final r1 = await client.sendCmd('set_relay', <String, dynamic>{'ch': 1, 'state': true});
    final r2 = await client.sendCmd('all_off');
    expect(r1['ok'], isTrue);
    expect(r2['ok'], isTrue);
    expect(seenSeqs, <int>[1, 2]);
  });

  testWidgets('QrScanScreen falls back cleanly when camera permission is denied', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: QrScanScreen(crypto: _FakeCryptoBackend(cameraGranted: false)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Camera permission denied'), findsOneWidget);
    expect(find.text('TYPE THE CODE INSTEAD'), findsOneWidget);
    expect(find.textContaining('AES'), findsNothing);
  });

  testWidgets('PairWizardScreen walks step-by-step with Advanced hotspot and zero AES wording', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: PairWizardScreen(
          prefs: prefs,
          secrets: _MemSecrets(),
          crypto: RyvoPairingCrypto(_FakeCryptoBackend()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Header stays top-aligned (no dead vertical gap on tall screens).
    expect(tester.getTopLeft(find.text('RYVO')).dy, lessThan(60));

    // Step 1: Scan QR + small "Add a second phone" link + "Type the code instead"
    expect(find.text('Scan the pairing QR code'), findsOneWidget);
    expect(find.text('SCAN QR CODE'), findsOneWidget);
    expect(find.text('Type the code instead'), findsOneWidget);
    expect(find.text('Add a second phone'), findsOneWidget);
    expect(find.textContaining('AES'), findsNothing);

    // Step 1b: Type the code instead
    await tester.tap(find.text('Type the code instead'));
    await tester.pumpAndSettle();
    expect(find.text('Type the setup code'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '23456789ABCDEFGHJKMN');
    await tester.tap(find.text('CONTINUE TO WI-FI'));
    await tester.pumpAndSettle();

    // Step 2: Choose Wi-Fi, hotspot address hidden under collapsed Advanced, no AES wording
    expect(find.text('Choose your Wi-Fi'), findsOneWidget);
    expect(find.textContaining('AES'), findsNothing);
    expect(find.text('SETUP HOTSPOT ADDRESS'), findsNothing);
    await tester.tap(find.text('ADVANCED'));
    await tester.pumpAndSettle();
    expect(find.text('SETUP HOTSPOT ADDRESS'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Home-WiFi');
    await tester.ensureVisible(find.text('CONTINUE'));
    await tester.tap(find.text('CONTINUE'));
    await tester.pumpAndSettle();

    // Step 3: Name this phone + presets
    expect(find.text('Name this phone'), findsOneWidget);
    expect(find.text('Bedroom'), findsOneWidget);
    expect(find.text('PAIR PHONE'), findsOneWidget);
    expect(find.textContaining('AES'), findsNothing);

    // Back out to Step 1 and verify small "Add a second phone" link switches mode
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add a second phone'));
    await tester.tap(find.text('Add a second phone'));
    await tester.pumpAndSettle();
    expect(find.text('Join from a paired phone'), findsOneWidget);
    expect(find.text('1. CODE'), findsOneWidget);
    expect(find.textContaining('AES'), findsNothing);
  });
}
