import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:ryvo/core/local_http_policy.dart';
import 'package:ryvo/core/ryvo_compat.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';

class PairedBoardSession {
  PairedBoardSession({
    required this.sid8,
    required this.sidHex,
    required this.sKey,
    required this.boardId,
    required this.friendlyName,
    required this.fwVersion,
    required this.expiresAt,
    this.hostname = '',
    this.apSsid = '',
    this.protoVer,
    this.minAppVer = '',
  });

  final Uint8List sid8;
  final String sidHex;
  final Uint8List sKey;
  final String boardId;
  final String friendlyName;
  final String fwVersion;
  final DateTime expiresAt;
  final String hostname;
  final String apSsid;
  final int? protoVer;
  final String minAppVer;
  int seq = 0;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

/// Active ephemeral ECDH pairing handshake held across SoftAP Wi-Fi scan and finish.
class ActivePairingHandshake {
  ActivePairingHandshake({
    required this.baseUrl,
    required this.mode,
    required this.boardId,
    required this.keyId,
    required this.pairIdHex,
    required this.pairId8,
    required this.cNonceHex,
    required this.bNonceHex,
    required this.pairKey,
    required this.confirmKey,
    required this.friendlyName,
    required this.fwVersion,
    this.hostname = '',
    this.apSsid = '',
    this.protoVer,
    this.minAppVer = '',
  });

  final String baseUrl;
  final String mode;
  final String boardId;
  final int keyId;
  final String pairIdHex;
  final Uint8List pairId8;
  final String cNonceHex;
  final String bNonceHex;
  final Uint8List pairKey;
  final Uint8List confirmKey;
  final String friendlyName;
  final String fwVersion;
  final String hostname;
  final String apSsid;
  final int? protoVer;
  final String minAppVer;
  int wifiScanSeq = 0;
}

class PairedDeviceInfo {
  const PairedDeviceInfo({
    required this.keyId,
    required this.label,
    required this.pairedAtS,
  });

  final int keyId;
  final String label;
  final int pairedAtS;
}

class PairingHandshakeResult {
  const PairingHandshakeResult({
    required this.ok,
    this.error,
    this.errorCode,
    this.boardId = '',
    this.keyId = 0,
    this.pairKeyHex = '',
    this.friendlyName = '',
    this.fwVersion = '',
    this.committed = false,
    this.mac = '',
    this.hostname = '',
    this.apSsid = '',
  });

  final bool ok;
  final String? error;
  final String? errorCode;
  final String boardId;
  final int keyId;
  final String pairKeyHex;
  final String friendlyName;
  final String fwVersion;
  final bool committed;
  final String mac;
  final String hostname;
  final String apSsid;
}

class OpenLanWindowResult {
  const OpenLanWindowResult({
    required this.ok,
    this.error,
    this.token = '',
    this.boardId = '',
    this.mdns = '',
    this.expiresInS = 120,
  });

  final bool ok;
  final String? error;
  final String token;
  final String boardId;
  final String mdns;
  final int expiresInS;
}

class PairedApiException implements Exception {
  const PairedApiException(this.message, {this.statusCode, this.code});
  final String message;
  final int? statusCode;
  final String? code;
  @override
  String toString() => message;
}

/// Client for Ryvo's mutually authenticated, AES-256-GCM encrypted `/ryvo/v1/*` API.
class RyvoPairedClient {
  RyvoPairedClient({
    required this.crypto,
    http.Client? httpClient,
  }) : _client = httpClient ?? http.Client(),
       _ownsClient = httpClient == null;

  final RyvoPairingCrypto crypto;
  final http.Client _client;
  final bool _ownsClient;

  PairedBoardSession? _session;
  String? _baseUrl;
  int? _keyId;
  Uint8List? _pairKey;
  String? _expectedBoardId;
  Future<void> _reqQueue = Future<void>.value();

  /// Serializes session/seq/signature operations so `sess.seq` never arrives
  /// out of order on the ESP32.
  Future<T> runSerialized<T>(Future<T> Function() action) {
    final prev = _reqQueue;
    final done = Completer<void>();
    _reqQueue = done.future;
    return () async {
      await prev;
      try {
        return await action();
      } finally {
        done.complete();
      }
    }();
  }

  PairedBoardSession? get activeSession => _session;
  bool get hasCredentials => _baseUrl != null && _keyId != null && _pairKey != null;
  String? get baseUrl => _baseUrl;
  int? get keyId => _keyId;
  String? get expectedBoardId => _expectedBoardId;
  RyvoPairingCrypto get pairingCrypto => crypto;

  void clearSession() {
    _session = null;
  }

  void configure({
    required String baseUrl,
    required int keyId,
    required String pairKeyHex,
    String? expectedBoardId,
  }) {
    final keyBytes = RyvoPairingCrypto.fromHex(pairKeyHex);
    if (keyBytes == null || keyBytes.length != 32) {
      throw const PairedApiException('Stored pairing key is invalid.');
    }
    _baseUrl = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl).toString();
    _keyId = keyId;
    _pairKey = keyBytes;
    _expectedBoardId = expectedBoardId?.toLowerCase();
    _session = null;
  }

  /// Step 1 of pairing: runs ephemeral P-256 ECDH with the board and verifies
  /// `board_confirm`, returning an active handshake that can optionally scan
  /// 2.4 GHz Wi-Fi over the SoftAP before calling [pairFinishSession].
  Future<({ActivePairingHandshake? handshake, String? error})> pairStartSession({
    required String baseUrl,
    required String mode,
    required String code,
    required String phoneLabel,
    String? expectedBoardId,
  }) async {
    final Uri origin;
    try {
      origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    } on InsecureUrlException catch (e) {
      return (handshake: null, error: e.message);
    }
    final cleanCode = PairingQrPayload.normalizeCode(code);
    if (cleanCode.length < 8) {
      return (
        handshake: null,
        error: 'Enter the full pairing code shown on your Ryvo setup card.',
      );
    }

    final EcdhKeyPair kp;
    final Uint8List cNonce;
    try {
      kp = await crypto.backend.generateEcdhP256();
      cNonce = RyvoPairingCrypto.randomBytes(16);
    } catch (e) {
      return (handshake: null, error: 'Pairing cryptography failed ($e).');
    }
    final cNonceHex = RyvoPairingCrypto.toHex(cNonce);

    final startUri = origin.resolve('/ryvo/v1/pair/start');
    final http.Response startResp;
    try {
      startResp = await _sendPlainPost(
        startUri,
        <String, dynamic>{
          'mode': mode,
          'q_c': RyvoPairingCrypto.toHex(kp.pubSec1),
          'c_nonce': cNonceHex,
          'label': phoneLabel.trim().isEmpty ? 'Ryvo phone' : phoneLabel.trim(),
        },
        timeout: const Duration(seconds: 8),
      );
    } on TimeoutException {
      return (
        handshake: null,
        error:
            'Timed out reaching the board. Check that your phone is still connected to its hotspot and try again.',
      );
    } on SocketException catch (e) {
      return (
        handshake: null,
        error:
            'Could not reach the board (${e.message}). Stay connected to the board hotspot and try again.',
      );
    } on Object catch (e) {
      return (
        handshake: null,
        error: 'Could not start pairing with the board ($e).',
      );
    }
    final startJson = _tryDecodeMap(startResp.body);
    if (startResp.statusCode != 200 ||
        startJson == null ||
        startJson['ok'] != true) {
      return (
        handshake: null,
        error: _friendlyPairError(
          '${startJson?['error'] ?? startResp.statusCode}',
        ),
      );
    }

    final boardId = '${startJson['board_id'] ?? ''}'.toLowerCase();
    if (expectedBoardId != null &&
        expectedBoardId.isNotEmpty &&
        boardId != expectedBoardId.toLowerCase()) {
      return (
        handshake: null,
        error: 'This board ID does not match the scanned card. Pairing aborted.',
      );
    }

    final protoVer = startJson['proto_ver'] is int
        ? startJson['proto_ver'] as int
        : null;
    final minAppVer = '${startJson['min_app_ver'] ?? ''}';
    final compatErr = RyvoCompat.checkBoardCompat(
      protoVer: protoVer,
      minAppVer: minAppVer,
    );
    if (compatErr != null) {
      return (handshake: null, error: compatErr);
    }

    final pairIdHex = '${startJson['pair_id'] ?? ''}';
    final pairId8 = RyvoPairingCrypto.fromHex(pairIdHex);
    final qBoard = RyvoPairingCrypto.fromHex('${startJson['q_b'] ?? ''}');
    final bNonceHex = '${startJson['b_nonce'] ?? ''}';
    final bNonce = RyvoPairingCrypto.fromHex(bNonceHex);
    final boardConfirm = RyvoPairingCrypto.fromHex(
      '${startJson['board_confirm'] ?? ''}',
    );
    final keyId = startJson['key_id'] is int ? startJson['key_id'] as int : 0;
    if (pairId8 == null ||
        pairId8.length != 8 ||
        qBoard == null ||
        qBoard.length != 65 ||
        bNonce == null ||
        bNonce.length != 16 ||
        boardConfirm == null ||
        boardConfirm.length != 32 ||
        keyId < 1 ||
        keyId > 4) {
      return (
        handshake: null,
        error: 'Malformed pairing response from board.',
      );
    }

    final ({Uint8List confirmKey, Uint8List pairKey}) keys;
    final Uint8List expectBoardBytes;
    try {
      final shared = await crypto.backend.ecdhShared(kp.privPkcs8, qBoard);
      keys = await crypto.derivePairingKeys(
        ecdhShared: shared,
        normalizedCode: cleanCode,
        cNonce: cNonce,
        bNonce: bNonce,
        boardIdHex: boardId,
        keyId: keyId,
        qClient: kp.pubSec1,
        qBoard: qBoard,
      );
      final expectBoardMac = await crypto.computeHmacHex(
        keys.confirmKey,
        'b|$pairIdHex|$keyId|$cNonceHex|$bNonceHex',
      );
      expectBoardBytes = RyvoPairingCrypto.fromHex(expectBoardMac)!;
    } catch (e) {
      return (handshake: null, error: 'Pairing cryptography failed ($e).');
    }
    if (!RyvoPairingCrypto.ctEqual(boardConfirm, expectBoardBytes)) {
      return (
        handshake: null,
        error: 'Pairing code did not match this board (verification failed).',
      );
    }

    return (
      handshake: ActivePairingHandshake(
        baseUrl: origin.toString(),
        mode: mode,
        boardId: boardId,
        keyId: keyId,
        pairIdHex: pairIdHex,
        pairId8: pairId8,
        cNonceHex: cNonceHex,
        bNonceHex: bNonceHex,
        pairKey: keys.pairKey,
        confirmKey: keys.confirmKey,
        friendlyName: '${startJson['friendly_name'] ?? 'Ryvo Room 1'}',
        fwVersion: '${startJson['fw_version'] ?? ''}',
        hostname: '${startJson['hostname'] ?? ''}'.trim().toLowerCase(),
        apSsid: '${startJson['ap_ssid'] ?? ''}'.trim(),
        protoVer: protoVer,
        minAppVer: minAppVer,
      ),
      error: null,
    );
  }

  /// Encrypted SoftAP-only 2.4 GHz Wi-Fi scan request during onboarding.
  Future<Map<String, dynamic>> sendPairWifiOp(
    ActivePairingHandshake hs,
    String action,
  ) async {
    final seq = ++hs.wifiScanSeq;
    final ct = await crypto.encryptPairWifiScanReq(
      confirmKey: hs.confirmKey,
      pairId8: hs.pairId8,
      pairIdHex: hs.pairIdHex,
      seq: seq,
      action: action,
    );
    final uri = Uri.parse(hs.baseUrl).resolve('/ryvo/v1/pair/wifi');
    final resp = await _sendPlainPost(
      uri,
      <String, dynamic>{
        'pair_id': hs.pairIdHex,
        'seq': seq,
        'ct': ct,
      },
      timeout: const Duration(seconds: 8),
    );
    final env = _tryDecodeMap(resp.body);
    if (env != null && env['ct'] is String) {
      final plain = await crypto.decryptPairWifiScanResp(
        confirmKey: hs.confirmKey,
        pairId8: hs.pairId8,
        pairIdHex: hs.pairIdHex,
        seq: seq,
        statusCode: resp.statusCode,
        ctBase64: env['ct'] as String,
      );
      if (plain == null) {
        throw const PairedApiException(
          'Wi-Fi scan authentication failed.',
          code: 'bad_resp_mac',
        );
      }
      final decoded = _tryDecodeMap(plain);
      if (decoded == null) {
        throw const PairedApiException('Unreadable Wi-Fi scan reply.');
      }
      if (resp.statusCode >= 400) {
        throw PairedApiException(
          _friendlyPairError('${decoded['error'] ?? resp.statusCode}'),
          statusCode: resp.statusCode,
          code: '${decoded['error'] ?? ''}',
        );
      }
      return decoded;
    }
    throw PairedApiException(
      _friendlyPairError('${env?['error'] ?? resp.statusCode}'),
      statusCode: resp.statusCode,
      code: '${env?['error'] ?? ''}',
    );
  }

  /// Step 2 of pairing: verifies `fin_mac` in constant time before returning `pair_key`.
  Future<PairingHandshakeResult> pairFinishSession(
    ActivePairingHandshake hs, {
    String? wifiSsid,
    String? wifiPassword,
    bool wifiHidden = false,
  }) async {
    final phoneConfirmHex = await crypto.computeHmacHex(
      hs.confirmKey,
      'c|${hs.pairIdHex}|${hs.keyId}|${hs.cNonceHex}|${hs.bNonceHex}',
    );

    final finishBody = <String, dynamic>{
      'pair_id': hs.pairIdHex,
      'phone_confirm': phoneConfirmHex,
    };
    if (wifiSsid != null && wifiSsid.isNotEmpty) {
      finishBody['enc_wifi'] = await crypto.encryptPairWifi(
        confirmKey: hs.confirmKey,
        pairId8: hs.pairId8,
        pairIdHex: hs.pairIdHex,
        ssid: wifiSsid,
        password: wifiPassword ?? '',
        hidden: wifiHidden,
      );
    }

    final finUri = Uri.parse(hs.baseUrl).resolve('/ryvo/v1/pair/finish');
    final http.Response finResp;
    try {
      finResp = await _sendPlainPost(
        finUri,
        finishBody,
        timeout: const Duration(seconds: 10),
      );
    } on TimeoutException {
      return const PairingHandshakeResult(
        ok: false,
        errorCode: 'timeout',
        error:
            'Timed out waiting for the board to finish pairing. Stay connected to the board hotspot and tap Retry pairing.',
      );
    } on SocketException catch (e) {
      return PairingHandshakeResult(
        ok: false,
        errorCode: 'network_error',
        error:
            'Lost connection to the board (${e.message}). Check that you are on the board hotspot and tap Retry pairing.',
      );
    } on Object catch (e) {
      return PairingHandshakeResult(
        ok: false,
        errorCode: 'error',
        error: 'Could not finish pairing ($e).',
      );
    }
    final finJson = _tryDecodeMap(finResp.body);
    if ((finResp.statusCode != 200 && finResp.statusCode != 202) ||
        finJson == null ||
        finJson['ok'] != true) {
      final errCode = '${finJson?['error'] ?? finResp.statusCode}';
      return PairingHandshakeResult(
        ok: false,
        errorCode: errCode,
        error: _friendlyPairError(errCode),
      );
    }

    final committed = finJson['committed'] == true;
    final finMac = RyvoPairingCrypto.fromHex('${finJson['fin_mac'] ?? ''}');
    final expectFin = RyvoPairingCrypto.fromHex(
      await crypto.computeHmacHex(
        hs.confirmKey,
        'f|${hs.pairIdHex}|${committed ? '1' : '0'}',
      ),
    )!;
    if (finMac == null || !RyvoPairingCrypto.ctEqual(finMac, expectFin)) {
      return const PairingHandshakeResult(
        ok: false,
        error: 'Board confirmation signature failed. Pairing not saved.',
      );
    }

    return PairingHandshakeResult(
      ok: true,
      boardId: hs.boardId,
      keyId: hs.keyId,
      pairKeyHex: RyvoPairingCrypto.toHex(hs.pairKey),
      friendlyName: hs.friendlyName,
      fwVersion: hs.fwVersion,
      committed: committed,
      mac: '${finJson['mac'] ?? ''}',
      hostname: hs.hostname,
      apSsid: hs.apSsid,
    );
  }

  /// Runs ephemeral P-256 ECDH pairing with the board (`mode`: `'ap'` or `'lan'`).
  /// Verifies the board's `board_confirm` and `fin_mac` in constant time before
  /// returning the new per-phone 256-bit `pair_key`.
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
    final started = await pairStartSession(
      baseUrl: baseUrl,
      mode: mode,
      code: code,
      phoneLabel: phoneLabel,
      expectedBoardId: expectedBoardId,
    );
    if (started.handshake == null) {
      return PairingHandshakeResult(ok: false, error: started.error);
    }
    return pairFinishSession(
      started.handshake!,
      wifiSsid: wifiSsid,
      wifiPassword: wifiPassword,
      wifiHidden: wifiHidden,
    );
  }

  /// Mutual session handshake: phone proves possession indirectly via `pair_key`
  /// on subsequent requests and verifies `board_proof` right here BEFORE trusting anything.
  Future<PairedBoardSession> ensureSession({bool forceNew = false}) async {
    if (!forceNew && _session != null && !_session!.isExpired) {
      return _session!;
    }
    final url = _baseUrl;
    final keyId = _keyId;
    final pairKey = _pairKey;
    if (url == null || keyId == null || pairKey == null) {
      throw const PairedApiException('This phone is not paired with a Ryvo board.');
    }

    final origin = Uri.parse(url);
    final cNonce = RyvoPairingCrypto.randomBytes(16);
    final cNonceHex = RyvoPairingCrypto.toHex(cNonce);
    final resp = await _sendPlainPost(
      origin.resolve('/ryvo/v1/auth/hello'),
      <String, dynamic>{'key_id': keyId, 'c_nonce': cNonceHex},
      timeout: RyvoConstants.commandTimeout,
    );
    final j = _tryDecodeMap(resp.body);
    if (resp.statusCode != 200 || j == null || j['ok'] != true) {
      throw PairedApiException(
        resp.statusCode == 401
            ? 'This phone is no longer paired with that board.'
            : 'Could not verify board session (${j?['error'] ?? resp.statusCode}).',
        statusCode: resp.statusCode,
        code: '${j?['error'] ?? ''}',
      );
    }

    final boardId = '${j['board_id'] ?? ''}'.toLowerCase();
    if (_expectedBoardId != null &&
        _expectedBoardId!.isNotEmpty &&
        boardId != _expectedBoardId) {
      throw const PairedApiException(
        'Board authenticity check failed: unexpected board ID.',
        code: 'board_mismatch',
      );
    }

    final sidHex = '${j['session_id'] ?? ''}';
    final sid8 = RyvoPairingCrypto.fromHex(sidHex);
    final bNonceHex = '${j['b_nonce'] ?? ''}';
    final bNonce = RyvoPairingCrypto.fromHex(bNonceHex);
    final boardProof = RyvoPairingCrypto.fromHex('${j['board_proof'] ?? ''}');
    if (sid8 == null ||
        sid8.length != 8 ||
        bNonce == null ||
        bNonce.length != 16 ||
        boardProof == null ||
        boardProof.length != 32) {
      throw const PairedApiException('Malformed authentication challenge from board.');
    }

    final sKey = await crypto.deriveSessionKey(
      pairKey: pairKey,
      cNonce: cNonce,
      bNonce: bNonce,
      boardIdHex: boardId,
      keyId: keyId,
      sessionIdHex: sidHex,
    );
    final expectProof = RyvoPairingCrypto.fromHex(
      await crypto.computeHmacHex(sKey, 'board|$sidHex|$cNonceHex|$bNonceHex'),
    )!;
    if (!RyvoPairingCrypto.ctEqual(boardProof, expectProof)) {
      throw const PairedApiException(
        'Board authenticity check failed: invalid board proof.',
        code: 'bad_board_proof',
      );
    }

    final protoVer = j['proto_ver'] is int ? j['proto_ver'] as int : null;
    final minAppVer = '${j['min_app_ver'] ?? ''}';
    final compatErr = RyvoCompat.checkBoardCompat(
      protoVer: protoVer,
      minAppVer: minAppVer,
    );
    if (compatErr != null) {
      throw PairedApiException(compatErr, code: 'incompatible_version');
    }

    final ttlS = j['expires_in_s'] is int ? j['expires_in_s'] as int : 900;
    final sess = PairedBoardSession(
      sid8: sid8,
      sidHex: sidHex,
      sKey: sKey,
      boardId: boardId,
      friendlyName: '${j['friendly_name'] ?? 'Ryvo Room 1'}',
      fwVersion: '${j['fw_ver'] ?? j['fw_version'] ?? ''}',
      hostname: '${j['hostname'] ?? ''}'.trim().toLowerCase(),
      apSsid: '${j['ap_ssid'] ?? ''}'.trim(),
      protoVer: protoVer,
      minAppVer: minAppVer,
      expiresAt: DateTime.now().add(Duration(seconds: ttlS - 30)),
    );
    _session = sess;
    return sess;
  }

  Future<Map<String, dynamic>> getState() => _authGetJson('/ryvo/v1/state');

  Future<Map<String, dynamic>> sendCmd(
    String op, [
    Map<String, dynamic> args = const <String, dynamic>{},
  ]) => _authPostJson('/ryvo/v1/cmd', <String, dynamic>{'op': op, ...args});

  Future<List<PairedDeviceInfo>> listPairedDevices() async {
    final j = await _authGetJson('/ryvo/v1/pair/devices');
    final raw = j['devices'];
    if (raw is! List) return const <PairedDeviceInfo>[];
    return raw
        .whereType<Map>()
        .map(
          (m) => PairedDeviceInfo(
            keyId: m['key_id'] is int ? m['key_id'] as int : 0,
            label: '${m['label'] ?? 'Ryvo phone'}',
            pairedAtS: m['paired_at_s'] is int ? m['paired_at_s'] as int : 0,
          ),
        )
        .toList();
  }

  Future<OpenLanWindowResult> openSecondPhoneWindow() async {
    try {
      final j = await _authPostJson('/ryvo/v1/pair/open', const <String, dynamic>{});
      if (j['ok'] != true) {
        return OpenLanWindowResult(
          ok: false,
          error: _friendlyPairError('${j['error'] ?? 'failed'}'),
        );
      }
      return OpenLanWindowResult(
        ok: true,
        token: '${j['token'] ?? ''}',
        boardId: '${j['board_id'] ?? ''}',
        mdns: '${j['mdns'] ?? ''}',
        expiresInS: j['expires_in_s'] is int ? j['expires_in_s'] as int : 120,
      );
    } on PairedApiException catch (e) {
      return OpenLanWindowResult(ok: false, error: e.message);
    }
  }

  Future<void> revokePairedDevice(int keyId) async {
    final j = await _authPostJson(
      '/ryvo/v1/pair/revoke',
      <String, dynamic>{'key_id': keyId},
    );
    if (j['ok'] != true) {
      throw PairedApiException(_friendlyPairError('${j['error'] ?? 'failed'}'));
    }
  }

  /// Streams a firmware `.bin` over authenticated `POST /ryvo/v1/update`.
  /// Board checks HMAC + seq + full SHA-256 + `esp_ota_end()` before rebooting.
  Future<Map<String, dynamic>> uploadFirmwareBin(
    String filePath, {
    void Function(int sent, int total)? onProgress,
    bool retried = false,
  }) => runSerialized(() async {
    final file = File(filePath);
    final size = await file.length();
    final shaBytes = await crypto.backend.sha256File(filePath);
    final shaHex = RyvoPairingCrypto.toHex(shaBytes);
    const path = '/ryvo/v1/update';

    for (var attempt = 0; attempt < 2; attempt++) {
      final sess = await ensureSession();
      final seq = ++sess.seq;
      final sigHex = await crypto.computeHmacHex(
        sess.sKey,
        'U\n$path\n${sess.sidHex}\n$seq\n$shaHex\n$size',
      );

      final uri = Uri.parse(_baseUrl!).resolve(path);
      LocalHttpPolicy.validateDeviceUri(uri);
      final req = http.StreamedRequest('POST', uri)
        ..followRedirects = false
        ..contentLength = size;
      req.headers['Content-Type'] = 'application/octet-stream';
      req.headers['X-Ryvo-Session'] = sess.sidHex;
      req.headers['X-Ryvo-Seq'] = '$seq';
      req.headers['X-Ryvo-Body-Sha256'] = shaHex;
      req.headers['X-Ryvo-Body-Size'] = '$size';
      req.headers['X-Ryvo-Sig'] = sigHex;

      unawaited(() async {
        var sent = 0;
        try {
          await for (final chunk in file.openRead()) {
            req.sink.add(chunk);
            sent += chunk.length;
            onProgress?.call(sent, size);
          }
        } catch (_) {
          // Stream closed or read failed; surface via response/timeout.
        } finally {
          try {
            await req.sink.close();
          } catch (_) {}
        }
      }());

      final streamed = await _client
          .send(req)
          .timeout(const Duration(seconds: 90));
      final body = await streamed.stream
          .bytesToString()
          .timeout(const Duration(seconds: 20));
      if (streamed.statusCode == 401 && !retried && attempt == 0) {
        if (identical(_session, sess)) {
          await ensureSession(forceNew: true);
        }
        continue;
      }
      return _decodeEncryptedResp(sess, path, seq, streamed.statusCode, body);
    }
    throw const PairedApiException('Session rejected by board.', statusCode: 401);
  });

  Future<Map<String, dynamic>> _authGetJson(
    String path, {
    bool retried = false,
  }) => runSerialized(() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final sess = await ensureSession();
      final seq = ++sess.seq;
      final sig = await crypto.computeHmacHex(
        sess.sKey,
        'GET\n$path\n${sess.sidHex}\n$seq',
      );
      final uri = Uri.parse(_baseUrl!).resolve(path);
      LocalHttpPolicy.validateDeviceUri(uri);
      final req = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['X-Ryvo-Session'] = sess.sidHex
        ..headers['X-Ryvo-Seq'] = '$seq'
        ..headers['X-Ryvo-Sig'] = sig;
      final streamed = await _client
          .send(req)
          .timeout(RyvoConstants.commandTimeout);
      final body = await streamed.stream
          .bytesToString()
          .timeout(RyvoConstants.commandTimeout);
      if (streamed.statusCode == 401 && !retried && attempt == 0) {
        if (identical(_session, sess)) {
          await ensureSession(forceNew: true);
        }
        continue;
      }
      return _decodeEncryptedResp(sess, path, seq, streamed.statusCode, body);
    }
    throw const PairedApiException('Session rejected by board.', statusCode: 401);
  });

  Future<Map<String, dynamic>> _authPostJson(
    String path,
    Map<String, dynamic> payload, {
    bool retried = false,
  }) => runSerialized(() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final sess = await ensureSession();
      final seq = ++sess.seq;
      final ct = await crypto.encryptPostCt(
        sKey: sess.sKey,
        sid8: sess.sid8,
        sidHex: sess.sidHex,
        path: path,
        seq: seq,
        plainJson: jsonEncode(payload),
      );
      final uri = Uri.parse(_baseUrl!).resolve(path);
      LocalHttpPolicy.validateDeviceUri(uri);
      final req = http.Request('POST', uri)
        ..followRedirects = false
        ..headers['Content-Type'] = 'application/json'
        ..headers['X-Ryvo-Session'] = sess.sidHex
        ..headers['X-Ryvo-Seq'] = '$seq'
        ..body = jsonEncode(<String, dynamic>{'ct': ct});
      final streamed = await _client
          .send(req)
          .timeout(RyvoConstants.commandTimeout);
      final body = await streamed.stream
          .bytesToString()
          .timeout(RyvoConstants.commandTimeout);
      if (streamed.statusCode == 401 && !retried && attempt == 0) {
        if (identical(_session, sess)) {
          await ensureSession(forceNew: true);
        }
        continue;
      }
      return _decodeEncryptedResp(sess, path, seq, streamed.statusCode, body);
    }
    throw const PairedApiException('Session rejected by board.', statusCode: 401);
  });

  Future<Map<String, dynamic>> _decodeEncryptedResp(
    PairedBoardSession sess,
    String path,
    int seq,
    int statusCode,
    String body,
  ) async {
    final env = _tryDecodeMap(body);
    if (env != null && env['ct'] is String) {
      final plain = await crypto.decryptResponseCt(
        sKey: sess.sKey,
        sid8: sess.sid8,
        sidHex: sess.sidHex,
        path: path,
        seq: seq,
        statusCode: statusCode,
        ctBase64: env['ct'] as String,
      );
      if (plain == null) {
        throw const PairedApiException(
          'Response authentication failed (tampered or mismatched reply).',
          code: 'bad_resp_mac',
        );
      }
      final decoded = _tryDecodeMap(plain);
      if (decoded == null) {
        throw const PairedApiException('Unreadable encrypted reply from board.');
      }
      if (statusCode >= 400) {
        throw PairedApiException(
          _friendlyPairError('${decoded['error'] ?? statusCode}'),
          statusCode: statusCode,
          code: '${decoded['error'] ?? ''}',
        );
      }
      return decoded;
    }
    throw PairedApiException(
      statusCode == 401
          ? 'Session rejected by board.'
          : 'Unauthenticated or invalid reply ($statusCode).',
      statusCode: statusCode,
    );
  }

  Future<http.Response> _sendPlainPost(
    Uri uri,
    Map<String, dynamic> body, {
    required Duration timeout,
  }) async {
    LocalHttpPolicy.validateDeviceUri(uri);
    final req = http.Request('POST', uri)
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(body);
    final streamed = await _client.send(req).timeout(timeout);
    final text = await streamed.stream.bytesToString().timeout(timeout);
    return http.Response(text, streamed.statusCode);
  }

  Map<String, dynamic>? _tryDecodeMap(String body) {
    try {
      final d = jsonDecode(body);
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  static String _friendlyPairError(String code) => switch (code) {
    'already_paired' =>
      'This board is already paired. Open a pairing window from your first phone, or hold BOOT for 10 s to reset.',
    'hotspot_only' => 'Connect to the board setup hotspot first to claim it.',
    'pairing_closed' =>
      'No pairing window is open. Open "Add another phone" on your paired phone first.',
    'slots_full' => 'All 4 phone slots are full. Revoke an old phone first.',
    'rate_limited' => 'Too many failed attempts. Wait before trying again.',
    'invalid_code' => 'Pairing code was rejected. Check the code and retry.',
    'last_phone' => 'Cannot revoke the only remaining paired phone from the app.',
    'busy' => 'Another setup request is already in progress.',
    'no_handshake' =>
      'Pairing session expired before finishing. Tap Retry pairing to reconnect.',
    'downgrade_rejected' =>
      'Update rejected: firmware version must be newer than the installed version.',
    'ota_signature_invalid' =>
      'Update rejected: firmware signature is invalid or file was tampered with.',
    'wrong_project' =>
      'Update rejected: firmware file is not built for this Ryvo board.',
    'invalid_image_header' =>
      'Update rejected: file is not a valid ESP32 firmware image.',
    'missing_ryvo_metadata' =>
      'Update rejected: firmware image is missing Ryvo version metadata.',
    'ota_verify_failed' =>
      'Update rejected: board could not verify the firmware image.',
    'invalid_room_name' =>
      'Enter a valid room name (1 to 40 characters, no control characters).',
    'relay_led_unavailable' =>
      'Relay LED settings are unavailable on this board.',
    _ => 'Board error: $code',
  };

  void close() {
    if (_ownsClient) _client.close();
  }
}

/// Authenticated, AES-256-GCM encrypted `/ryvo/v1/events` SSE client.
/// Enforces strictly increasing SSE sequence numbers (`n > lastSseSeq`).
class PairedRyvoSseClient implements RyvoEventStream {
  PairedRyvoSseClient({
    required this.pairedClient,
    http.Client Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? http.Client.new;

  final RyvoPairedClient pairedClient;
  final http.Client Function() _clientFactory;
  final StreamController<SseEvent> _eventsCtrl =
      StreamController<SseEvent>.broadcast();
  final StreamController<void> _unauthCtrl = StreamController<void>.broadcast();
  final StreamController<void> _discCtrl = StreamController<void>.broadcast();

  bool _active = false;
  bool _disposed = false;
  int _generation = 0;
  int _backoffStep = 0;
  bool _retriedAuth = false;
  DateTime _lastKickAt = DateTime.fromMillisecondsSinceEpoch(0);
  http.Client? _currentClient;
  Timer? _retryTimer;

  static const List<Duration> _backoffSchedule = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
    Duration(seconds: 15),
  ];

  @override
  Stream<SseEvent> get events => _eventsCtrl.stream;

  @override
  Stream<void> get onUnauthorized => _unauthCtrl.stream;

  @override
  Stream<void> get onDisconnected => _discCtrl.stream;

  @override
  void connect({
    required String baseUrl,
    required String username,
    required String password,
  }) {
    if (_disposed) return;
    _active = true;
    _backoffStep = 0;
    _retriedAuth = false;
    unawaited(_openStream());
  }

  @override
  void kick() {
    if (_disposed || !_active) return;
    final now = DateTime.now();
    if (now.difference(_lastKickAt) < RyvoConstants.sseKickThrottle) return;
    _lastKickAt = now;
    unawaited(_openStream());
  }

  @override
  void disconnect() {
    _active = false;
    _generation++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _currentClient?.close();
    _currentClient = null;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    disconnect();
    unawaited(_eventsCtrl.close());
    unawaited(_unauthCtrl.close());
    unawaited(_discCtrl.close());
  }

  Future<void> _openStream() async {
    final baseUrl = pairedClient.baseUrl;
    if (!_active || _disposed || baseUrl == null || !pairedClient.hasCredentials) {
      return;
    }

    _retryTimer?.cancel();
    _retryTimer = null;
    _currentClient?.close();
    final gen = ++_generation;

    final didForceNew = _retriedAuth;
    PairedBoardSession? sess;
    http.Client? client;
    http.StreamedResponse? res;
    try {
      final openResult = await pairedClient.runSerialized<
        ({PairedBoardSession? sess, http.Client? client, http.StreamedResponse? res})
      >(() async {
        if (gen != _generation || !_active || _disposed) {
          return (sess: null, client: null, res: null);
        }
        final s = await pairedClient.ensureSession(forceNew: didForceNew);
        if (didForceNew) _retriedAuth = false;
        if (gen != _generation || !_active || _disposed) {
          return (sess: null, client: null, res: null);
        }
        const path = '/ryvo/v1/events';
        final seq = ++s.seq;
        final sig = await pairedClient.pairingCrypto.computeHmacHex(
          s.sKey,
          'GET\n$path\n${s.sidHex}\n$seq',
        );
        final uri = Uri.parse(baseUrl).resolve(path);
        LocalHttpPolicy.validateDeviceUri(uri);
        if (gen != _generation || !_active || _disposed) {
          return (sess: null, client: null, res: null);
        }
        final c = _clientFactory();
        _currentClient = c;
        try {
          final req = http.Request('GET', uri)
            ..followRedirects = false
            ..headers['Accept'] = 'text/event-stream'
            ..headers['Cache-Control'] = 'no-cache'
            ..headers['X-Ryvo-Session'] = s.sidHex
            ..headers['X-Ryvo-Seq'] = '$seq'
            ..headers['X-Ryvo-Sig'] = sig;
          final r = await c.send(req).timeout(const Duration(seconds: 8));
          return (sess: s, client: c, res: r);
        } catch (_) {
          if (identical(_currentClient, c)) _currentClient = null;
          c.close();
          rethrow;
        }
      });
      sess = openResult.sess;
      client = openResult.client;
      res = openResult.res;
    } on PairedApiException catch (e) {
      if (gen != _generation || !_active || _disposed) return;
      if (e.statusCode == 401) {
        if (!_unauthCtrl.isClosed) _unauthCtrl.add(null);
        disconnect();
        return;
      }
      _scheduleReconnect(gen);
      return;
    } catch (_) {
      if (gen != _generation || !_active || _disposed) return;
      _scheduleReconnect(gen);
      return;
    }

    if (sess == null || client == null || res == null) {
      client?.close();
      return;
    }
    if (gen != _generation || !_active || _disposed) {
      if (identical(_currentClient, client)) _currentClient = null;
      client.close();
      return;
    }

    try {
      if (res.statusCode == 401) {
        if (!didForceNew && !_retriedAuth) {
          _retriedAuth = true;
          if (identical(_currentClient, client)) _currentClient = null;
          client.close();
          unawaited(_openStream());
          return;
        }
        if (!_unauthCtrl.isClosed) _unauthCtrl.add(null);
        disconnect();
        return;
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        _scheduleReconnect(gen);
        return;
      }

      _backoffStep = 0;
      _retriedAuth = false;
      final parser = SseParser();
      var lastSseSeq = 0;

      await for (final chunk in res.stream.transform(utf8.decoder)) {
        if (gen != _generation || !_active || _disposed) break;
        final frames = parser.addChunk(chunk);
        for (final f in frames) {
          if (f.event != 'state') continue;
          Map<String, dynamic>? env;
          try {
            final d = jsonDecode(f.data);
            if (d is Map<String, dynamic>) env = d;
          } catch (_) {}
          if (env == null) continue;
          final nRaw = env['n'];
          final ct = env['ct'];
          final n = nRaw is int ? nRaw : 0;
          if (n <= lastSseSeq || ct is! String) continue;
          final plain = await pairedClient.pairingCrypto.decryptSseEvent(
            sKey: sess.sKey,
            sid8: sess.sid8,
            sidHex: sess.sidHex,
            sseSeq: n,
            ctBase64: ct,
          );
          if (plain == null || gen != _generation || !_active || _disposed) {
            continue;
          }
          lastSseSeq = n;
          if (!_eventsCtrl.isClosed) {
            _eventsCtrl.add(SseEvent(event: 'paired_state', data: plain));
          }
        }
      }
      if (gen == _generation && _active && !_disposed) {
        _scheduleReconnect(gen);
      }
    } catch (_) {
      if (gen == _generation && _active && !_disposed) {
        _scheduleReconnect(gen);
      }
    } finally {
      if (identical(_currentClient, client)) _currentClient = null;
      client.close();
    }
  }

  void _scheduleReconnect(int gen) {
    if (gen != _generation || !_active || _disposed) return;
    if (!_discCtrl.isClosed) _discCtrl.add(null);
    final delay = _backoffSchedule[
        _backoffStep.clamp(0, _backoffSchedule.length - 1)];
    _backoffStep++;
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      if (gen == _generation && _active && !_disposed) {
        unawaited(_openStream());
      }
    });
  }
}
