import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:ryvo/core/local_http_policy.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';

class PairedBoardSession {
  PairedBoardSession({
    required this.sid8,
    required this.sidHex,
    required this.sKey,
    required this.boardId,
    required this.friendlyName,
    required this.fwVersion,
    required this.expiresAt,
  });

  final Uint8List sid8;
  final String sidHex;
  final Uint8List sKey;
  final String boardId;
  final String friendlyName;
  final String fwVersion;
  final DateTime expiresAt;
  int seq = 0;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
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
    this.boardId = '',
    this.keyId = 0,
    this.pairKeyHex = '',
    this.friendlyName = '',
    this.fwVersion = '',
    this.committed = false,
    this.mac = '',
  });

  final bool ok;
  final String? error;
  final String boardId;
  final int keyId;
  final String pairKeyHex;
  final String friendlyName;
  final String fwVersion;
  final bool committed;
  final String mac;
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

  PairedBoardSession? get activeSession => _session;
  bool get hasCredentials => _baseUrl != null && _keyId != null && _pairKey != null;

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
    final Uri origin;
    try {
      origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    } on InsecureUrlException catch (e) {
      return PairingHandshakeResult(ok: false, error: e.message);
    }
    final cleanCode = PairingQrPayload.normalizeCode(code);
    if (cleanCode.length < 8) {
      return const PairingHandshakeResult(
        ok: false,
        error: 'Enter the full pairing code shown on your Ryvo setup output.',
      );
    }

    final kp = await crypto.backend.generateEcdhP256();
    final cNonce = RyvoPairingCrypto.randomBytes(16);
    final cNonceHex = RyvoPairingCrypto.toHex(cNonce);

    final startUri = origin.resolve('/ryvo/v1/pair/start');
    final startResp = await _sendPlainPost(
      startUri,
      <String, dynamic>{
        'mode': mode,
        'q_c': RyvoPairingCrypto.toHex(kp.pubSec1),
        'c_nonce': cNonceHex,
        'label': phoneLabel.trim().isEmpty ? 'Ryvo phone' : phoneLabel.trim(),
      },
      timeout: const Duration(seconds: 8),
    );
    final startJson = _tryDecodeMap(startResp.body);
    if (startResp.statusCode != 200 || startJson == null || startJson['ok'] != true) {
      return PairingHandshakeResult(
        ok: false,
        error: _friendlyPairError('${startJson?['error'] ?? startResp.statusCode}'),
      );
    }

    final boardId = '${startJson['board_id'] ?? ''}'.toLowerCase();
    if (expectedBoardId != null &&
        expectedBoardId.isNotEmpty &&
        boardId != expectedBoardId.toLowerCase()) {
      return const PairingHandshakeResult(
        ok: false,
        error: 'This board ID does not match the QR code. Pairing aborted.',
      );
    }

    final pairIdHex = '${startJson['pair_id'] ?? ''}';
    final pairId8 = RyvoPairingCrypto.fromHex(pairIdHex);
    final qBoard = RyvoPairingCrypto.fromHex('${startJson['q_b'] ?? ''}');
    final bNonceHex = '${startJson['b_nonce'] ?? ''}';
    final bNonce = RyvoPairingCrypto.fromHex(bNonceHex);
    final boardConfirm = RyvoPairingCrypto.fromHex('${startJson['board_confirm'] ?? ''}');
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
      return const PairingHandshakeResult(
        ok: false,
        error: 'Malformed pairing response from board.',
      );
    }

    final shared = await crypto.backend.ecdhShared(kp.privPkcs8, qBoard);
    final keys = await crypto.derivePairingKeys(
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
    final expectBoardBytes = RyvoPairingCrypto.fromHex(expectBoardMac)!;
    if (!RyvoPairingCrypto.ctEqual(boardConfirm, expectBoardBytes)) {
      return const PairingHandshakeResult(
        ok: false,
        error: 'Pairing code did not match this board (verification failed).',
      );
    }

    final phoneConfirmHex = await crypto.computeHmacHex(
      keys.confirmKey,
      'c|$pairIdHex|$keyId|$cNonceHex|$bNonceHex',
    );

    final finishBody = <String, dynamic>{
      'pair_id': pairIdHex,
      'phone_confirm': phoneConfirmHex,
    };
    if (wifiSsid != null && wifiSsid.isNotEmpty) {
      finishBody['enc_wifi'] = await crypto.encryptPairWifi(
        confirmKey: keys.confirmKey,
        pairId8: pairId8,
        pairIdHex: pairIdHex,
        ssid: wifiSsid,
        password: wifiPassword ?? '',
        hidden: wifiHidden,
      );
    }

    final finUri = origin.resolve('/ryvo/v1/pair/finish');
    final finResp = await _sendPlainPost(
      finUri,
      finishBody,
      timeout: const Duration(seconds: 10),
    );
    final finJson = _tryDecodeMap(finResp.body);
    if ((finResp.statusCode != 200 && finResp.statusCode != 202) ||
        finJson == null ||
        finJson['ok'] != true) {
      return PairingHandshakeResult(
        ok: false,
        error: _friendlyPairError('${finJson?['error'] ?? finResp.statusCode}'),
      );
    }

    final committed = finJson['committed'] == true;
    final finMac = RyvoPairingCrypto.fromHex('${finJson['fin_mac'] ?? ''}');
    final expectFin = RyvoPairingCrypto.fromHex(
      await crypto.computeHmacHex(
        keys.confirmKey,
        'f|$pairIdHex|${committed ? '1' : '0'}',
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
      boardId: boardId,
      keyId: keyId,
      pairKeyHex: RyvoPairingCrypto.toHex(keys.pairKey),
      friendlyName: '${startJson['friendly_name'] ?? 'Ryvo Room 1'}',
      fwVersion: '${startJson['fw_version'] ?? ''}',
      committed: committed,
      mac: '${finJson['mac'] ?? ''}',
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

    final ttlS = j['expires_in_s'] is int ? j['expires_in_s'] as int : 900;
    final sess = PairedBoardSession(
      sid8: sid8,
      sidHex: sidHex,
      sKey: sKey,
      boardId: boardId,
      friendlyName: '${j['friendly_name'] ?? 'Ryvo Room 1'}',
      fwVersion: '${j['fw_version'] ?? ''}',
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
  }) async {
    final sess = await ensureSession();
    final file = File(filePath);
    final size = await file.length();
    final shaBytes = await crypto.backend.sha256File(filePath);
    final shaHex = RyvoPairingCrypto.toHex(shaBytes);
    final seq = ++sess.seq;
    const path = '/ryvo/v1/update';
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
      } finally {
        await req.sink.close();
      }
    }());

    final streamed = await _client.send(req).timeout(const Duration(seconds: 90));
    final body = await streamed.stream.bytesToString().timeout(const Duration(seconds: 20));
    if (streamed.statusCode == 401 && !retried) {
      await ensureSession(forceNew: true);
      return uploadFirmwareBin(filePath, onProgress: onProgress, retried: true);
    }
    return _decodeEncryptedResp(sess, path, seq, streamed.statusCode, body);
  }

  Future<Map<String, dynamic>> _authGetJson(
    String path, {
    bool retried = false,
  }) async {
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
    final streamed = await _client.send(req).timeout(RyvoConstants.commandTimeout);
    final body = await streamed.stream.bytesToString().timeout(RyvoConstants.commandTimeout);
    if (streamed.statusCode == 401 && !retried) {
      await ensureSession(forceNew: true);
      return _authGetJson(path, retried: true);
    }
    return _decodeEncryptedResp(sess, path, seq, streamed.statusCode, body);
  }

  Future<Map<String, dynamic>> _authPostJson(
    String path,
    Map<String, dynamic> payload, {
    bool retried = false,
  }) async {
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
    final streamed = await _client.send(req).timeout(RyvoConstants.commandTimeout);
    final body = await streamed.stream.bytesToString().timeout(RyvoConstants.commandTimeout);
    if (streamed.statusCode == 401 && !retried) {
      await ensureSession(forceNew: true);
      return _authPostJson(path, payload, retried: true);
    }
    return _decodeEncryptedResp(sess, path, seq, streamed.statusCode, body);
  }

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
    _ => 'Board error: $code',
  };

  void close() {
    if (_ownsClient) _client.close();
  }
}
