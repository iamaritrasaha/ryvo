import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';

/// Parsed `ryvo://pair?...` QR code payload (initial AP claim or LAN 2nd phone).
class PairingQrPayload {
  const PairingQrPayload({
    required this.mode,
    required this.boardId,
    required this.code,
    this.apSsid = '',
    this.apPassword = '',
    this.host = '',
  });

  final String mode; // 'ap' or 'lan'
  final String boardId;
  final String code; // normalized Crockford Base32 (no dashes)
  final String apSsid;
  final String apPassword;
  final String host;

  static String normalizeCode(String raw) {
    final buf = StringBuffer();
    for (final rune in raw.runes) {
      final ch = String.fromCharCode(rune);
      if (ch == '-' || ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') {
        continue;
      }
      var u = ch.toUpperCase();
      if (u == 'O') u = '0';
      if (u == 'I' || u == 'L') u = '1';
      buf.write(u);
    }
    return buf.toString();
  }

  static String formatCodeGrouped(String raw) {
    final clean = normalizeCode(raw);
    final buf = StringBuffer();
    for (var i = 0; i < clean.length; i++) {
      if (i > 0 && i % 4 == 0) buf.write('-');
      buf.write(clean[i]);
    }
    return buf.toString();
  }

  static PairingQrPayload? tryParse(String raw) {
    final trimmed = raw.trim();
    final Uri? uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'ryvo' || uri.host != 'pair') return null;
    final qp = uri.queryParameters;
    final v = qp['v'] ?? '1';
    if (v != '1') return null;
    final mode = (qp['mode'] ?? '').toLowerCase();
    if (mode != 'ap' && mode != 'lan') return null;
    final code = normalizeCode(qp['code'] ?? '');
    if (code.length < 8 || code.length > 32) return null;
    final boardId = (qp['id'] ?? '').toLowerCase();
    return PairingQrPayload(
      mode: mode,
      boardId: boardId,
      code: code,
      apSsid: qp['ap'] ?? '',
      apPassword: qp['pw'] ?? '',
      host: qp['host'] ?? '',
    );
  }

  String toUriString() {
    final params = <String, String>{
      'v': '1',
      'mode': mode,
      if (boardId.isNotEmpty) 'id': boardId,
      if (apSsid.isNotEmpty) 'ap': apSsid,
      if (apPassword.isNotEmpty) 'pw': apPassword,
      if (host.isNotEmpty) 'host': host,
      'code': normalizeCode(code),
    };
    return Uri(scheme: 'ryvo', host: 'pair', queryParameters: params).toString();
  }
}

class EcdhKeyPair {
  const EcdhKeyPair({required this.privPkcs8, required this.pubSec1});
  final Uint8List privPkcs8;
  final Uint8List pubSec1;
}

/// Native crypto backend (backed by Android JVM `java.security` / `javax.crypto`).
abstract class RyvoCryptoBackend {
  Future<EcdhKeyPair> generateEcdhP256();
  Future<Uint8List> ecdhShared(Uint8List privPkcs8, Uint8List peerPubSec1);
  Future<Uint8List> hmacSha256(Uint8List key, Uint8List msg);
  Future<Uint8List> aesGcmEncrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List aad,
    required Uint8List plaintext,
  });
  Future<Uint8List?> aesGcmDecrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List aad,
    required Uint8List ciphertextAndTag,
  });
  Future<Uint8List> sha256Bytes(Uint8List bytes);
  Future<Uint8List> sha256File(String path);
  Future<bool> requestCameraPermission();
}

class MethodChannelRyvoCrypto implements RyvoCryptoBackend {
  static const MethodChannel _ch = MethodChannel('com.iamaritrasaha.ryvo/crypto');

  @override
  Future<EcdhKeyPair> generateEcdhP256() async {
    final res = await _ch.invokeMapMethod<String, dynamic>('generateEcdhP256');
    return EcdhKeyPair(
      privPkcs8: res!['privPkcs8'] as Uint8List,
      pubSec1: res['pubSec1'] as Uint8List,
    );
  }

  @override
  Future<Uint8List> ecdhShared(Uint8List privPkcs8, Uint8List peerPubSec1) async =>
      (await _ch.invokeMethod<Uint8List>('ecdhShared', <String, dynamic>{
        'privPkcs8': privPkcs8,
        'peerPubSec1': peerPubSec1,
      }))!;

  @override
  Future<Uint8List> hmacSha256(Uint8List key, Uint8List msg) async =>
      (await _ch.invokeMethod<Uint8List>('hmacSha256', <String, dynamic>{
        'key': key,
        'msg': msg,
      }))!;

  @override
  Future<Uint8List> aesGcmEncrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List aad,
    required Uint8List plaintext,
  }) async =>
      (await _ch.invokeMethod<Uint8List>('aesGcmEncrypt', <String, dynamic>{
        'key': key,
        'nonce': nonce,
        'aad': aad,
        'pt': plaintext,
      }))!;

  @override
  Future<Uint8List?> aesGcmDecrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List aad,
    required Uint8List ciphertextAndTag,
  }) =>
      _ch.invokeMethod<Uint8List>('aesGcmDecrypt', <String, dynamic>{
        'key': key,
        'nonce': nonce,
        'aad': aad,
        'ct': ciphertextAndTag,
      });

  @override
  Future<Uint8List> sha256Bytes(Uint8List bytes) async =>
      (await _ch.invokeMethod<Uint8List>('sha256Bytes', <String, dynamic>{
        'bytes': bytes,
      }))!;

  @override
  Future<Uint8List> sha256File(String path) async =>
      (await _ch.invokeMethod<Uint8List>('sha256File', <String, dynamic>{
        'path': path,
      }))!;

  @override
  Future<bool> requestCameraPermission() async =>
      (await _ch.invokeMethod<bool>('requestCameraPermission')) ?? false;
}

/// Byte-for-byte mirror of `firmware/modules/ryvo_pairing.h` protocol math.
class RyvoPairingCrypto {
  RyvoPairingCrypto(this.backend);

  final RyvoCryptoBackend backend;
  static final Random _rng = Random.secure();

  static Uint8List randomBytes(int len) =>
      Uint8List.fromList(List<int>.generate(len, (_) => _rng.nextInt(256)));

  static String toHex(Uint8List bytes) {
    const hex = '0123456789abcdef';
    final buf = StringBuffer();
    for (final b in bytes) {
      buf.write(hex[(b >> 4) & 0x0F]);
      buf.write(hex[b & 0x0F]);
    }
    return buf.toString();
  }

  static Uint8List? fromHex(String hex) {
    if (hex.length % 2 != 0) return null;
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final v = int.tryParse(hex.substring(i * 2, i * 2 + 2), radix: 16);
      if (v == null) return null;
      out[i] = v;
    }
    return out;
  }

  static bool ctEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static Uint8List concat(List<Uint8List> parts) {
    var len = 0;
    for (final p in parts) {
      len += p.length;
    }
    final out = Uint8List(len);
    var off = 0;
    for (final p in parts) {
      out.setRange(off, off + p.length, p);
      off += p.length;
    }
    return out;
  }

  /// Matches `build_nonce()` in `ryvo_pairing.h`: `dir(1) || sid[0..2](3) || be64(seq)(8)`.
  static Uint8List buildNonce(int dirByte, Uint8List sid8, int seq) {
    final out = Uint8List(12);
    out[0] = dirByte & 0xFF;
    out[1] = sid8[0];
    out[2] = sid8[1];
    out[3] = sid8[2];
    var s = seq;
    for (var i = 7; i >= 0; i--) {
      out[4 + i] = s & 0xFF;
      s = s >> 8;
    }
    return out;
  }

  /// RFC 5869 HKDF-SHA256 (32-byte single block T1).
  Future<Uint8List> hkdfSha256_32({
    required Uint8List ikm,
    required Uint8List salt,
    required Uint8List info,
  }) async {
    final prk = await backend.hmacSha256(
      salt.isEmpty ? Uint8List(32) : salt,
      ikm,
    );
    final t1In = Uint8List(info.length + 1);
    t1In.setRange(0, info.length, info);
    t1In[info.length] = 0x01;
    return backend.hmacSha256(prk, t1In);
  }

  Future<({Uint8List pairKey, Uint8List confirmKey})> derivePairingKeys({
    required Uint8List ecdhShared,
    required String normalizedCode,
    required Uint8List cNonce,
    required Uint8List bNonce,
    required String boardIdHex,
    required int keyId,
    required Uint8List qClient,
    required Uint8List qBoard,
  }) async {
    final ikm = concat(<Uint8List>[
      ecdhShared,
      Uint8List.fromList(utf8.encode(normalizedCode)),
    ]);
    final salt = concat(<Uint8List>[cNonce, bNonce]);
    final info = Uint8List.fromList(
      utf8.encode('ryvo-pair-v1|$boardIdHex|$keyId'),
    );
    final pairKey = await hkdfSha256_32(ikm: ikm, salt: salt, info: info);
    final confirmKey = await hkdfSha256_32(
      ikm: pairKey,
      salt: Uint8List.fromList(utf8.encode('confirm')),
      info: concat(<Uint8List>[qClient, qBoard]),
    );
    return (pairKey: pairKey, confirmKey: confirmKey);
  }

  Future<Uint8List> deriveSessionKey({
    required Uint8List pairKey,
    required Uint8List cNonce,
    required Uint8List bNonce,
    required String boardIdHex,
    required int keyId,
    required String sessionIdHex,
  }) => hkdfSha256_32(
    ikm: pairKey,
    salt: concat(<Uint8List>[cNonce, bNonce]),
    info: Uint8List.fromList(
      utf8.encode('ryvo-sess-v1|$boardIdHex|$keyId|$sessionIdHex'),
    ),
  );

  Future<String> computeHmacHex(Uint8List key, String message) async => toHex(
    await backend.hmacSha256(key, Uint8List.fromList(utf8.encode(message))),
  );

  Future<String> encryptPostCt({
    required Uint8List sKey,
    required Uint8List sid8,
    required String sidHex,
    required String path,
    required int seq,
    required String plainJson,
  }) async {
    final nonce = buildNonce(0x43, sid8, seq); // 'C'
    final aad = Uint8List.fromList(utf8.encode('C\nPOST\n$path\n$sidHex\n$seq'));
    final ct = await backend.aesGcmEncrypt(
      key: sKey,
      nonce: nonce,
      aad: aad,
      plaintext: Uint8List.fromList(utf8.encode(plainJson)),
    );
    return base64Encode(ct);
  }

  Future<String?> decryptResponseCt({
    required Uint8List sKey,
    required Uint8List sid8,
    required String sidHex,
    required String path,
    required int seq,
    required int statusCode,
    required String ctBase64,
  }) async {
    Uint8List ct;
    try {
      ct = base64Decode(ctBase64);
    } catch (_) {
      return null;
    }
    final nonce = buildNonce(0x52, sid8, seq); // 'R'
    final aad = Uint8List.fromList(
      utf8.encode('R\n$path\n$sidHex\n$seq\n$statusCode'),
    );
    final pt = await backend.aesGcmDecrypt(
      key: sKey,
      nonce: nonce,
      aad: aad,
      ciphertextAndTag: ct,
    );
    if (pt == null) return null;
    return utf8.decode(pt, allowMalformed: true);
  }

  Future<String?> decryptSseEvent({
    required Uint8List sKey,
    required Uint8List sid8,
    required String sidHex,
    required int sseSeq,
    required String ctBase64,
  }) async {
    Uint8List ct;
    try {
      ct = base64Decode(ctBase64);
    } catch (_) {
      return null;
    }
    final nonce = buildNonce(0x45, sid8, sseSeq); // 'E'
    final aad = Uint8List.fromList(utf8.encode('E\n$sidHex\n$sseSeq'));
    final pt = await backend.aesGcmDecrypt(
      key: sKey,
      nonce: nonce,
      aad: aad,
      ciphertextAndTag: ct,
    );
    if (pt == null) return null;
    return utf8.decode(pt, allowMalformed: true);
  }

  Future<String> encryptPairWifi({
    required Uint8List confirmKey,
    required Uint8List pairId8,
    required String pairIdHex,
    required String ssid,
    required String password,
    required bool hidden,
  }) async {
    final nonce = Uint8List(12);
    nonce[0] = 0x57; // 'W'
    nonce.setRange(1, 9, pairId8);
    nonce[9] = 0;
    nonce[10] = 0;
    nonce[11] = 1;
    final aad = Uint8List.fromList(utf8.encode('pair-wifi|$pairIdHex'));
    final pt = Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, dynamic>{
          'ssid': ssid,
          'password': password,
          'hidden': hidden,
        }),
      ),
    );
    return base64Encode(
      await backend.aesGcmEncrypt(
        key: confirmKey,
        nonce: nonce,
        aad: aad,
        plaintext: pt,
      ),
    );
  }

  /// Encrypted SoftAP-only 2.4 GHz Wi-Fi scan request (mirrors `decrypt_pair_wifi` in `ryvo_pairing.h`).
  Future<String> encryptPairWifiScanReq({
    required Uint8List confirmKey,
    required Uint8List pairId8,
    required String pairIdHex,
    required int seq,
    required String action,
  }) async {
    final nonce = buildNonce(0x51, pairId8, seq); // 'Q'
    final aad = Uint8List.fromList(utf8.encode('Q\n$pairIdHex\n$seq'));
    final pt = Uint8List.fromList(
      utf8.encode(jsonEncode(<String, dynamic>{'action': action})),
    );
    return base64Encode(
      await backend.aesGcmEncrypt(
        key: confirmKey,
        nonce: nonce,
        aad: aad,
        plaintext: pt,
      ),
    );
  }

  /// Decrypts SoftAP Wi-Fi scan response (mirrors `encrypt_pair_wifi_reply` in `ryvo_pairing.h`).
  Future<String?> decryptPairWifiScanResp({
    required Uint8List confirmKey,
    required Uint8List pairId8,
    required String pairIdHex,
    required int seq,
    required int statusCode,
    required String ctBase64,
  }) async {
    Uint8List ct;
    try {
      ct = base64Decode(ctBase64);
    } catch (_) {
      return null;
    }
    final nonce = buildNonce(0x41, pairId8, seq); // 'A'
    final aad = Uint8List.fromList(
      utf8.encode('A\n$pairIdHex\n$seq\n$statusCode'),
    );
    final pt = await backend.aesGcmDecrypt(
      key: confirmKey,
      nonce: nonce,
      aad: aad,
      ciphertextAndTag: ct,
    );
    if (pt == null) return null;
    return utf8.decode(pt, allowMalformed: true);
  }
}
