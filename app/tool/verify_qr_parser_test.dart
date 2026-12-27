import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';

/// Invoked by tools/factory_provision.py and tools/test_factory_provision.py
/// to verify a pixel-decoded QR URI against the app's actual
/// `PairingQrPayload.tryParse` implementation.
///
/// Reads a temporary JSON file outside the repo specified by
/// `RYVO_QR_VERIFY_FILE`. Never prints the URI, password, or setup code.
void main() {
  test('decoded QR URI parses cleanly with PairingQrPayload.tryParse', () {
    final path = Platform.environment['RYVO_QR_VERIFY_FILE'] ?? '';
    expect(path.isNotEmpty, isTrue, reason: 'RYVO_QR_VERIFY_FILE is required');

    final data = jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    final uri = data['uri'] as String? ?? '';
    final expected = data['expected'] as Map<String, dynamic>? ?? <String, dynamic>{};

    final parsed = PairingQrPayload.tryParse(uri);
    expect(parsed, isNotNull, reason: 'PairingQrPayload.tryParse rejected URI');

    expect(parsed!.mode, expected['mode'], reason: 'mode mismatch');
    expect(parsed.boardId, expected['board_id'], reason: 'boardId mismatch');
    expect(parsed.apSsid, expected['ap_ssid'], reason: 'apSsid mismatch');
    expect(parsed.apPassword, expected['ap_password'], reason: 'apPassword mismatch');
    expect(parsed.host, expected['host'], reason: 'host mismatch');
    expect(
      parsed.code,
      PairingQrPayload.normalizeCode(expected['code'] as String? ?? ''),
      reason: 'code mismatch',
    );
  });
}
