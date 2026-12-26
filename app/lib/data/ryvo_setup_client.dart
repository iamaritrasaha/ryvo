import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:ryvo/core/local_http_policy.dart';
import 'package:ryvo/core/ryvo_constants.dart';

class SetupPortalStatus {
  const SetupPortalStatus({
    required this.connected,
    required this.ssid,
    required this.ip,
    required this.mdns,
    required this.apSsid,
    required this.state,
    required this.error,
    required this.lastResult,
    required this.scanning,
    required this.setupCapable,
    required this.claimed,
    required this.friendlyName,
    required this.projectName,
    required this.projectVersion,
    required this.mac,
  });

  final bool connected;
  final String ssid;
  final String ip;
  final String mdns;
  final String apSsid;
  final String state;
  final String error;
  final String lastResult;
  final bool scanning;
  final bool setupCapable;
  final bool claimed;
  final String friendlyName;
  final String projectName;
  final String projectVersion;
  final String mac;

  factory SetupPortalStatus.fromJson(Map<String, dynamic> j) {
    return SetupPortalStatus(
      connected: j['connected'] == true,
      ssid: _cleanStr(j['ssid'], 32),
      ip: _cleanStr(j['ip'], 45),
      mdns: _cleanStr(j['mdns'], 64),
      apSsid: _cleanStr(j['ap_ssid'], 32),
      state: _cleanStr(j['state'], 24),
      error: _cleanStr(j['error'], 40),
      lastResult: _cleanStr(j['last_result'], 24),
      scanning: j['scanning'] == true,
      setupCapable: j['setup_capable'] == true,
      claimed: j['claimed'] == true,
      friendlyName: _cleanStr(j['friendly_name'], 64),
      projectName: _cleanStr(j['project_name'], 64),
      projectVersion: _cleanStr(j['project_version'], 32),
      mac: _cleanStr(j['mac'], 24),
    );
  }
}

class ScannedWifiNetwork {
  const ScannedWifiNetwork({
    required this.ssid,
    required this.rssi,
    required this.locked,
    required this.channel,
  });

  final String ssid;
  final int? rssi;
  final bool locked;
  final int channel;
}

class SetupScanResult {
  const SetupScanResult({
    required this.scanning,
    required this.error,
    required this.hiddenCount,
    required this.networks,
  });

  final bool scanning;
  final String error;
  final int hiddenCount;
  final List<ScannedWifiNetwork> networks;
}

class SetupClientException implements Exception {
  const SetupClientException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Client for the board's captive-portal `/setup/*` endpoints at `192.168.4.1`.
/// Strictly enforces `LocalHttpPolicy`, never follows redirects, and never
/// leaks Wi-Fi or owner passwords into error messages.
class RyvoSetupClient {
  RyvoSetupClient({http.Client? httpClient})
    : _client = httpClient ?? http.Client(),
      _ownsClient = httpClient == null;

  final http.Client _client;
  final bool _ownsClient;

  static const String defaultSetupUrl = 'http://${RyvoConstants.fallbackApIp}';

  static String mapError(String code) {
    return switch (code) {
      'wrong_password' =>
        'Password rejected by the Wi-Fi network. Nothing was saved — fix the password and retry.',
      'network_not_found' =>
        'Network not found. Move closer or tick Hidden network and retry.',
      'timeout' =>
        'Timed out waiting for Wi-Fi and an IP address. Nothing was saved — retry.',
      'connect_failed' =>
        'Could not join that Wi-Fi network. Nothing was saved — retry.',
      'cancelled' => 'Setup cancelled. You can retry whenever ready.',
      'invalid_ssid' =>
        'Enter a valid network name (1 to 32 bytes, no control characters).',
      'invalid_password_length' =>
        'Wi-Fi password must be 8 to 64 characters, or empty for an open network.',
      'invalid_owner_username' =>
        'Owner username must be 1 to 32 characters (no colons or control chars).',
      'invalid_owner_password' =>
        'Owner password must be 8 to 64 characters (no control chars).',
      'already_claimed' =>
        'This board already has an owner login. Sign in with that login instead.',
      'hotspot_only' =>
        'First-time setup is only allowed while connected directly to the board hotspot.',
      'scan_failed' => 'Could not start Wi-Fi scan on the board.',
      'scan_timeout' => 'Wi-Fi scan timed out. Try again.',
      'busy' => 'The board is already trying to connect to Wi-Fi.',
      _ => code.isNotEmpty
          ? 'Setup error: $code'
          : 'Could not reach the board setup hotspot.',
    };
  }

  Future<SetupPortalStatus> getStatus({String baseUrl = defaultSetupUrl}) async {
    final j = await _requestJson('GET', baseUrl, '/setup/status');
    return SetupPortalStatus.fromJson(j);
  }

  Future<void> startScan({String baseUrl = defaultSetupUrl}) async {
    await _requestJson(
      'POST',
      baseUrl,
      '/setup/scan',
      formBody: const <String, String>{},
    );
  }

  Future<SetupScanResult> getScan({String baseUrl = defaultSetupUrl}) async {
    final j = await _requestJson('GET', baseUrl, '/setup/scan');
    final rawList = j['networks'];
    final bySsid = <String, ScannedWifiNetwork>{};
    if (rawList is List) {
      for (final item in rawList) {
        if (item is! Map) continue;
        final ssid = _cleanStr(item['ssid'], 32).trim();
        if (ssid.isEmpty) continue;
        final rRaw = item['rssi'];
        final rssi = rRaw is num && rRaw.isFinite && rRaw > -127 && rRaw <= 0
            ? rRaw.round()
            : null;
        final lock = item['lock'] == true || item['lock'] == 1;
        final cRaw = item['channel'];
        final ch = cRaw is num && cRaw.isFinite ? cRaw.round() : 0;
        final prev = bySsid[ssid];
        if (prev == null || (rssi ?? -999) > (prev.rssi ?? -999)) {
          bySsid[ssid] = ScannedWifiNetwork(
            ssid: ssid,
            rssi: rssi,
            locked: lock,
            channel: ch,
          );
        }
      }
    }
    final networks = bySsid.values.toList()
      ..sort((a, b) {
        final cmp = (b.rssi ?? -999).compareTo(a.rssi ?? -999);
        return cmp != 0 ? cmp : a.ssid.compareTo(b.ssid);
      });
    final hRaw = j['hidden_count'];
    return SetupScanResult(
      scanning: j['scanning'] == true,
      error: _cleanStr(j['error'], 40),
      hiddenCount: hRaw is num && hRaw.isFinite ? hRaw.round() : 0,
      networks: networks,
    );
  }

  Future<void> connectAndClaim({
    String baseUrl = defaultSetupUrl,
    required String ssid,
    required String wifiPassword,
    required bool hidden,
    String? ownerUsername,
    String? ownerPassword,
  }) async {
    final fields = <String, String>{
      'ssid': ssid.trim(),
      'password': wifiPassword,
      'hidden': hidden ? '1' : '0',
    };
    if (ownerUsername != null && ownerUsername.isNotEmpty) {
      fields['owner_user'] = ownerUsername.trim();
    }
    if (ownerPassword != null && ownerPassword.isNotEmpty) {
      fields['owner_pass'] = ownerPassword;
    }
    await _requestJson('POST', baseUrl, '/setup/connect', formBody: fields);
  }

  Future<void> cancel({String baseUrl = defaultSetupUrl}) async {
    await _requestJson(
      'POST',
      baseUrl,
      '/setup/cancel',
      formBody: const <String, String>{},
    );
  }

  Future<Map<String, dynamic>> _requestJson(
    String method,
    String baseUrl,
    String path, {
    Map<String, String>? formBody,
  }) async {
    final Uri origin;
    try {
      origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    } on InsecureUrlException catch (e) {
      throw SetupClientException('invalid_url', e.message);
    }
    final uri = origin.resolve(path);
    final req = http.Request(method, uri)..followRedirects = false;
    if (method == 'POST') {
      final encoded = (formBody ?? const <String, String>{})
          .entries
          .map(
            (e) =>
                '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
          )
          .join('&');
      final bytes = utf8.encode(encoded);
      req.headers['Content-Type'] = 'application/x-www-form-urlencoded';
      req.headers['Content-Length'] = '${bytes.length}';
      req.bodyBytes = bytes;
    }

    final http.StreamedResponse streamed;
    try {
      streamed = await _client.send(req).timeout(const Duration(seconds: 6));
    } on TimeoutException {
      throw const SetupClientException(
        'unreachable',
        'Timed out reaching the board setup hotspot.',
      );
    } on SocketException {
      throw const SetupClientException(
        'unreachable',
        'Could not reach the board setup hotspot at 192.168.4.1.',
      );
    } on http.ClientException {
      throw const SetupClientException(
        'unreachable',
        'Connection dropped while talking to the board setup hotspot.',
      );
    }

    final status = streamed.statusCode;
    final body = await streamed.stream.bytesToString().timeout(
      const Duration(seconds: 6),
    );
    Map<String, dynamic>? decoded;
    try {
      final obj = jsonDecode(body);
      if (obj is Map<String, dynamic>) decoded = obj;
    } catch (_) {}

    if (status < 200 || status >= 300) {
      final code = decoded != null ? _cleanStr(decoded['error'], 40) : '';
      throw SetupClientException(
        code.isNotEmpty ? code : 'http_$status',
        mapError(code.isNotEmpty ? code : ''),
      );
    }
    if (decoded == null) {
      throw const SetupClientException(
        'invalid_response',
        'Unexpected response from the board setup hotspot.',
      );
    }
    return decoded;
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

String _cleanStr(Object? raw, int maxLen) {
  if (raw is! String) return '';
  final cleaned = raw.replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), '');
  return cleaned.length <= maxLen ? cleaned : cleaned.substring(0, maxLen);
}
