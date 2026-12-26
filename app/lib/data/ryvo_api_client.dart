import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:ryvo/core/local_http_policy.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/ryvo_device.dart';

enum RyvoAuthErrorKind {
  invalidAddress,
  invalidCredentials,
  notRyvoDevice,
  redirectRejected,
  unreachable,
  timeout,
  httpError,
}

/// Safe, secret-free error returned by Ryvo API calls.
class RyvoApiException implements Exception {
  const RyvoApiException(this.kind, this.message, {this.statusCode});

  final RyvoAuthErrorKind kind;
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// REST client for Ryvo auth verification, entity reads, and control commands.
///
/// Never follows HTTP redirects (so Basic Auth cannot be replayed to another
/// host), never permits plain HTTP to non-local hosts, sends `Content-Length: 0`
/// on action POSTs (ESPHome 2026.6.5 requirement), and never leaks credentials.
class RyvoApiClient {
  RyvoApiClient({http.Client? httpClient})
    : _client = httpClient ?? http.Client(),
      _ownsClient = httpClient == null;

  final http.Client _client;
  final bool _ownsClient;

  /// Verifies Basic Auth credentials against `GET /switch/Relay%201`, then
  /// performs best-effort metadata reads for firmware version and Wi-Fi status.
  Future<VerifiedNodeInfo> verifyLogin({
    required String baseUrl,
    required String username,
    required String password,
    String? fallbackDeviceName,
    String? mac,
    Duration timeout = RyvoConstants.commandTimeout,
  }) async {
    final Uri origin;
    try {
      origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    } on InsecureUrlException catch (e) {
      throw RyvoApiException(RyvoAuthErrorKind.invalidAddress, e.message);
    }

    final cleanUser = username.trim();
    if (cleanUser.isEmpty || password.isEmpty) {
      throw const RyvoApiException(
        RyvoAuthErrorKind.invalidCredentials,
        'Enter both your Ryvo username and password.',
      );
    }

    final relayUri = origin.resolve(RyvoConstants.relay1Path);
    final authHeader = LocalHttpPolicy.buildBasicAuthHeader(
      targetUri: relayUri,
      username: cleanUser,
      password: password,
    );

    final relayJson = await _getJson(
      uri: relayUri,
      authHeader: authHeader,
      timeout: timeout,
      checkRedirect: true,
    );

    final entityName = '${relayJson['name'] ?? relayJson['id'] ?? ''}';
    final bool? relay1On = parseSwitchBool(relayJson);
    final looksLikeRelay1 =
        entityName.toLowerCase().contains('relay 1') ||
        entityName.toLowerCase().contains('relay_1');
    if (!looksLikeRelay1 || relay1On == null) {
      throw const RyvoApiException(
        RyvoAuthErrorKind.notRyvoDevice,
        'That address responded, but it does not look like a Ryvo board.',
      );
    }

    String? projectVersion;
    String? mdnsHostname;
    String? wifiSsid;
    String? wifiIp;

    try {
      final updJson = await _getJson(
        uri: origin.resolve(RyvoConstants.updateStatusPath),
        authHeader: authHeader,
        timeout: RyvoConstants.optionalProbeTimeout,
      );
      final cur = updJson['current_version'];
      if (cur is String && cur.trim().isNotEmpty) {
        projectVersion = cur.trim();
      }
    } catch (_) {}

    try {
      final wifiJson = await _getJson(
        uri: origin.resolve(RyvoConstants.wifiStatusPath),
        authHeader: authHeader,
        timeout: RyvoConstants.optionalProbeTimeout,
      );
      final mdns = wifiJson['mdns'];
      if (mdns is String && mdns.trim().isNotEmpty) {
        mdnsHostname = mdns.trim();
      }
      final ssid = wifiJson['ssid'];
      if (ssid is String && ssid.trim().isNotEmpty) {
        wifiSsid = ssid.trim();
      }
      final ip = wifiJson['ip'];
      if (ip is String && ip.trim().isNotEmpty) {
        wifiIp = ip.trim();
      }
    } catch (_) {}

    final resolvedName = (fallbackDeviceName != null &&
            fallbackDeviceName.trim().isNotEmpty)
        ? fallbackDeviceName.trim()
        : 'Ryvo Room 1';

    return VerifiedNodeInfo(
      baseUrl: origin.toString(),
      deviceName: resolvedName,
      relay1On: relay1On,
      projectVersion: projectVersion,
      mdnsHostname: mdnsHostname,
      wifiSsid: wifiSsid,
      wifiIp: wifiIp,
      mac: mac,
    );
  }

  /// Reads an ESPHome entity JSON object via `GET /{domain}/{Entity%20Name}`.
  Future<Map<String, dynamic>> getEntity({
    required String baseUrl,
    required String username,
    required String password,
    required String domain,
    required String entityName,
    Duration timeout = RyvoConstants.commandTimeout,
  }) async {
    final origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    final uri = origin.resolve('/$domain/${Uri.encodeComponent(entityName)}');
    final authHeader = LocalHttpPolicy.buildBasicAuthHeader(
      targetUri: uri,
      username: username,
      password: password,
    );
    return _getJson(uri: uri, authHeader: authHeader, timeout: timeout);
  }

  /// Sends `POST /switch/{Entity%20Name}/{turn_on|turn_off|toggle}`.
  Future<void> postSwitchAction({
    required String baseUrl,
    required String username,
    required String password,
    required String entityName,
    required String action,
    Duration timeout = RyvoConstants.commandTimeout,
  }) async {
    final origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    final uri =
        origin.resolve('/switch/${Uri.encodeComponent(entityName)}/$action');
    await _postEmpty(
      uri: uri,
      username: username,
      password: password,
      timeout: timeout,
    );
  }

  /// Sends `POST /number/{Entity%20Name}/set?value={value}`.
  Future<void> postNumberSet({
    required String baseUrl,
    required String username,
    required String password,
    required String entityName,
    required num value,
    Duration timeout = RyvoConstants.commandTimeout,
  }) async {
    final origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    final formatted = value == value.roundToDouble()
        ? value.round().toString()
        : value.toString();
    final uri = origin.resolve(
      '/number/${Uri.encodeComponent(entityName)}/set?value=${Uri.encodeComponent(formatted)}',
    );
    await _postEmpty(
      uri: uri,
      username: username,
      password: password,
      timeout: timeout,
    );
  }

  /// Sends `POST /text/{Entity%20Name}/set?value={value}`.
  Future<void> postTextSet({
    required String baseUrl,
    required String username,
    required String password,
    required String entityName,
    required String value,
    Duration timeout = RyvoConstants.commandTimeout,
  }) async {
    final origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    final uri = origin.resolve(
      '/text/${Uri.encodeComponent(entityName)}/set?value=${Uri.encodeComponent(value)}',
    );
    await _postEmpty(
      uri: uri,
      username: username,
      password: password,
      timeout: timeout,
    );
  }

  /// Sends `POST {buttonPath}` (e.g. `/button/Routine%20Stop/press`).
  Future<void> postButtonPress({
    required String baseUrl,
    required String username,
    required String password,
    required String buttonPath,
    Duration timeout = RyvoConstants.commandTimeout,
  }) async {
    final origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    final uri = origin.resolve(buttonPath);
    await _postEmpty(
      uri: uri,
      username: username,
      password: password,
      timeout: timeout,
    );
  }

  Future<void> _postEmpty({
    required Uri uri,
    required String username,
    required String password,
    required Duration timeout,
  }) async {
    final authHeader = LocalHttpPolicy.buildBasicAuthHeader(
      targetUri: uri,
      username: username,
      password: password,
    );
    final req = http.Request('POST', uri)
      ..followRedirects = false
      ..headers['Authorization'] = authHeader
      ..headers['Content-Length'] = '0'
      ..bodyBytes = const <int>[];

    final http.StreamedResponse streamed;
    try {
      streamed = await _client.send(req).timeout(timeout);
    } on TimeoutException {
      throw const RyvoApiException(
        RyvoAuthErrorKind.timeout,
        'Request timed out. Check Wi-Fi connection.',
      );
    } on SocketException {
      throw RyvoApiException(
        RyvoAuthErrorKind.unreachable,
        'Network error reaching ${uri.host}.',
      );
    } on http.ClientException {
      throw RyvoApiException(
        RyvoAuthErrorKind.unreachable,
        'Network error reaching ${uri.host}.',
      );
    }

    await streamed.stream.drain<void>().timeout(timeout);
    final status = streamed.statusCode;
    if (status == 401 || status == 403) {
      throw const RyvoApiException(
        RyvoAuthErrorKind.invalidCredentials,
        'Login required. Sign in again.',
        statusCode: 401,
      );
    }
    if (status >= 300 && status < 400) {
      throw const RyvoApiException(
        RyvoAuthErrorKind.redirectRejected,
        'Redirect blocked for safety.',
      );
    }
    if (status < 200 || status >= 300) {
      throw RyvoApiException(
        RyvoAuthErrorKind.httpError,
        'Board returned HTTP $status.',
        statusCode: status,
      );
    }
  }

  Future<Map<String, dynamic>> _getJson({
    required Uri uri,
    required String authHeader,
    required Duration timeout,
    bool checkRedirect = false,
  }) async {
    LocalHttpPolicy.validateDeviceUri(uri);
    final req = http.Request('GET', uri)
      ..followRedirects = false
      ..headers['Authorization'] = authHeader
      ..headers['Accept'] = 'application/json';

    final http.StreamedResponse streamed;
    try {
      streamed = await _client.send(req).timeout(timeout);
    } on TimeoutException {
      throw const RyvoApiException(
        RyvoAuthErrorKind.timeout,
        'Timed out reaching Ryvo. Check that your phone is on the same Wi-Fi '
        'or enter the board IP address directly.',
      );
    } on SocketException {
      final hint = uri.host.endsWith('.local')
          ? ' If .local is blocked by your router, try the board IP address (e.g. 192.168.0.225).'
          : ' Check the address and that your phone is on the same Wi-Fi.';
      throw RyvoApiException(
        RyvoAuthErrorKind.unreachable,
        'Could not reach ${uri.host}.$hint',
      );
    } on http.ClientException {
      throw RyvoApiException(
        RyvoAuthErrorKind.unreachable,
        'Network error reaching ${uri.host}.',
      );
    }

    final status = streamed.statusCode;
    final body = await streamed.stream.bytesToString().timeout(timeout);

    if (status == 401 || status == 403) {
      throw const RyvoApiException(
        RyvoAuthErrorKind.invalidCredentials,
        'Login rejected. Check your Ryvo username and password.',
        statusCode: 401,
      );
    }
    if (checkRedirect && status >= 300 && status < 400) {
      throw const RyvoApiException(
        RyvoAuthErrorKind.redirectRejected,
        'Redirect blocked for safety. Enter your Ryvo board address directly.',
      );
    }
    if (status < 200 || status >= 300) {
      throw RyvoApiException(
        RyvoAuthErrorKind.httpError,
        'Board returned HTTP $status.',
        statusCode: status,
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw const RyvoApiException(
        RyvoAuthErrorKind.notRyvoDevice,
        'That address did not return valid Ryvo JSON.',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const RyvoApiException(
        RyvoAuthErrorKind.notRyvoDevice,
        'Unexpected response format from that address.',
      );
    }
    return decoded;
  }

  static bool? parseSwitchBool(Map<String, dynamic> json) {
    final val = json['value'];
    if (val is bool) return val;
    final state = json['state'];
    if (state is String) {
      final upper = state.toUpperCase();
      if (upper == 'ON') return true;
      if (upper == 'OFF') return false;
    }
    return null;
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
