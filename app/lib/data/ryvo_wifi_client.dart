import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/local_http_policy.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';

class WifiSignalQuality {
  const WifiSignalQuality(this.label, this.bars);

  final String label;
  final int bars;

  static WifiSignalQuality fromRssi(int? rssi) {
    if (rssi == null || rssi <= -127) return const WifiSignalQuality('--', 0);
    if (rssi >= -55) return const WifiSignalQuality('Strong', 4);
    if (rssi >= -67) return const WifiSignalQuality('Good', 3);
    if (rssi >= -78) return const WifiSignalQuality('Fair', 2);
    return const WifiSignalQuality('Weak', 1);
  }
}

class WifiStatusInfo {
  const WifiStatusInfo({
    required this.connected,
    required this.ssid,
    required this.rssi,
    required this.ip,
    required this.mdns,
    required this.apActive,
    required this.apSsid,
    required this.credSource,
    required this.savedSsid,
    required this.hasSaved,
    required this.state,
    required this.scanning,
    required this.targetSsid,
    required this.error,
    required this.lastResult,
  });

  final bool connected;
  final String ssid;
  final int? rssi;
  final String ip;
  final String mdns;
  final bool apActive;
  final String apSsid;
  final String credSource;
  final String savedSsid;
  final bool hasSaved;
  final String state;
  final bool scanning;
  final String targetSsid;
  final String error;
  final String lastResult;

  /// Never retains any password/psk field even if an endpoint returned one.
  static WifiStatusInfo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final rRaw = raw['rssi'];
    final rssi = rRaw is num && rRaw.isFinite && rRaw > -127 && rRaw <= 0
        ? rRaw.round()
        : null;
    const states = <String>{
      'idle',
      'scanning',
      'connecting',
      'connected',
      'restoring',
      'failed',
    };
    const creds = <String>{'saved', 'default', 'none'};
    final st = raw['state'];
    final cs = raw['cred_source'];
    return WifiStatusInfo(
      connected: raw['connected'] == true,
      ssid: _cleanText(raw['ssid'], 32),
      rssi: rssi,
      ip: _cleanText(raw['ip'], 45),
      mdns: _cleanText(raw['mdns'], 64),
      apActive: raw['ap_active'] == true,
      apSsid: _cleanText(raw['ap_ssid'], 32),
      credSource: cs is String && creds.contains(cs) ? cs : 'none',
      savedSsid: _cleanText(raw['saved_ssid'], 32),
      hasSaved: raw['has_saved'] == true,
      state: st is String && states.contains(st) ? st : 'idle',
      scanning: raw['scanning'] == true,
      targetSsid: _cleanText(raw['target_ssid'], 32),
      error: _cleanText(raw['error'], 40),
      lastResult: _cleanText(raw['last_result'], 24),
    );
  }
}

class WifiNetworkEntry {
  const WifiNetworkEntry({
    required this.ssid,
    required this.rssi,
    required this.locked,
    required this.channel,
  });

  final String ssid;
  final int? rssi;
  final bool locked;
  final int channel;

  WifiSignalQuality get quality => WifiSignalQuality.fromRssi(rssi);
}

class WifiScanResult {
  const WifiScanResult({
    required this.scanning,
    required this.error,
    required this.hiddenCount,
    required this.networks,
  });

  final bool scanning;
  final String error;
  final int hiddenCount;
  final List<WifiNetworkEntry> networks;

  static WifiScanResult? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final list = raw['networks'];
    final bySsid = <String, WifiNetworkEntry>{};
    if (list is List) {
      for (final item in list) {
        if (item is! Map) continue;
        final ssid = _cleanText(item['ssid'], 32).trim();
        if (ssid.isEmpty) continue;
        final rRaw = item['rssi'];
        final rssi = rRaw is num && rRaw.isFinite && rRaw > -127 && rRaw <= 0
            ? rRaw.round()
            : null;
        final chRaw = item['channel'];
        final ch = chRaw is num && chRaw.isFinite && chRaw >= 0 && chRaw <= 196
            ? chRaw.round()
            : 0;
        final locked = item['lock'] == true || item['lock'] == 1;
        final prev = bySsid[ssid];
        if (prev == null || (rssi ?? -999) > (prev.rssi ?? -999)) {
          bySsid[ssid] = WifiNetworkEntry(
            ssid: ssid,
            rssi: rssi,
            locked: locked,
            channel: ch,
          );
        }
      }
    }
    final sorted = bySsid.values.toList()
      ..sort((a, b) {
        final cmp = (b.rssi ?? -999).compareTo(a.rssi ?? -999);
        return cmp != 0 ? cmp : a.ssid.compareTo(b.ssid);
      });
    final hRaw = raw['hidden_count'];
    return WifiScanResult(
      scanning: raw['scanning'] == true,
      error: _cleanText(raw['error'], 40),
      hiddenCount: hRaw is num && hRaw.isFinite ? hRaw.round().clamp(0, 999) : 0,
      networks: sorted,
    );
  }
}

class WifiRecoveryUrls {
  const WifiRecoveryUrls({
    required this.mdnsUrl,
    required this.apUrl,
    required this.apSsid,
  });

  final String mdnsUrl;
  final String apUrl;
  final String apSsid;
}

class WifiClientException implements Exception {
  const WifiClientException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Pure-Dart port of `firmware/web/src/ryvo_wifi.js`.
/// Uses `LocalHttpPolicy`, `followRedirects: false`, and never leaks passwords.
class RyvoWifiClient {
  RyvoWifiClient({http.Client? httpClient})
    : _client = httpClient ?? http.Client(),
      _ownsClient = httpClient == null;

  final http.Client _client;
  final bool _ownsClient;

  static const String statusPath = '/ryvo/wifi/status';
  static const String scanPath = '/ryvo/wifi/scan';
  static const String connectPath = '/ryvo/wifi/connect';
  static const String cancelPath = '/ryvo/wifi/cancel';
  static const Duration requestTimeout = Duration(seconds: 6);

  static String mapError(String code) => switch (code.trim()) {
    'wrong_password' =>
      'Password rejected by the network. Previous Wi-Fi credentials were kept.',
    'network_not_found' =>
      'Network not found. It may be out of range or hidden. Previous Wi-Fi credentials were kept.',
    'timeout' =>
      'Timed out waiting for a connection and IP address. Previous Wi-Fi credentials were kept.',
    'connect_failed' =>
      'Could not connect to the selected network. Previous Wi-Fi credentials were kept.',
    'cancelled' =>
      'Connection attempt cancelled. Restoring previous network.',
    'scan_failed' => 'Could not start Wi-Fi scan on Ryvo.',
    'scan_timeout' => 'Wi-Fi scan timed out. Try again.',
    'scan_busy' => 'A Wi-Fi scan is already running.',
    'busy' => 'Ryvo is already switching Wi-Fi networks.',
    'unavailable' => 'Wi-Fi provisioning is unavailable on this firmware.',
    'invalid_ssid' =>
      'Enter a valid network name (1 to 32 bytes, no control characters).',
    'invalid_password_length' =>
      'Password must be 8 to 64 characters, or empty for an open network.',
    'password_required' => 'This network is secured. Enter its password.',
    'unauthorized' => 'Login rejected. Sign in again.',
    'not_found' =>
      'Wi-Fi management endpoint not found. Update ESP32 firmware first.',
    'network_unreachable' => 'Ryvo stopped responding at this address.',
    'invalid_response' => 'Received an unreadable response from Ryvo.',
    _ => code.trim().isNotEmpty
        ? 'Wi-Fi error: ${code.replaceAll(RegExp(r'[^a-zA-Z0-9_ -]'), '').trim()}'
        : 'Wi-Fi operation failed.',
  };

  static String? validateCredentials({
    required String ssid,
    required String password,
    required bool hidden,
    required bool locked,
  }) {
    final cleanSsid = ssid.trim();
    if (cleanSsid.isEmpty ||
        utf8.encode(cleanSsid).length > 32 ||
        _hasControlChars(cleanSsid)) {
      return mapError('invalid_ssid');
    }
    if (_hasControlChars(password) ||
        utf8.encode(password).length > 64 ||
        (password.isNotEmpty && password.length < 8)) {
      return mapError('invalid_password_length');
    }
    if (locked && !hidden && password.isEmpty) {
      return mapError('password_required');
    }
    return null;
  }

  static WifiRecoveryUrls buildRecoveryUrls({String? mdns, String? apSsid}) {
    final host = _cleanText(mdns, 64).replaceAll(RegExp(r'[^a-zA-Z0-9.-]'), '');
    final ap = _cleanText(apSsid, 32);
    return WifiRecoveryUrls(
      mdnsUrl: host.isNotEmpty ? 'http://$host/' : '',
      apUrl: 'http://192.168.4.1/',
      apSsid: ap.isNotEmpty ? ap : 'ryvo-room1-fallback',
    );
  }

  Future<WifiStatusInfo> getStatus({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    final data = await _requestJson(
      method: 'GET',
      baseUrl: baseUrl,
      path: statusPath,
      username: username,
      password: password,
    );
    final info = WifiStatusInfo.fromJson(data);
    if (info == null) {
      throw WifiClientException(
        'invalid_response',
        mapError('invalid_response'),
      );
    }
    return info;
  }

  Future<void> startScan({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    await _requestJson(
      method: 'POST',
      baseUrl: baseUrl,
      path: scanPath,
      username: username,
      password: password,
      formBody: const <String, String>{},
    );
  }

  Future<WifiScanResult> getScan({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    final data = await _requestJson(
      method: 'GET',
      baseUrl: baseUrl,
      path: scanPath,
      username: username,
      password: password,
    );
    final scan = WifiScanResult.fromJson(data);
    if (scan == null) {
      throw WifiClientException(
        'invalid_response',
        mapError('invalid_response'),
      );
    }
    return scan;
  }

  Future<void> connect({
    required String baseUrl,
    required String username,
    required String password,
    required String ssid,
    required String wifiPassword,
    required bool hidden,
  }) async {
    await _requestJson(
      method: 'POST',
      baseUrl: baseUrl,
      path: connectPath,
      username: username,
      password: password,
      formBody: <String, String>{
        'ssid': ssid.trim(),
        'password': wifiPassword,
        'hidden': hidden ? '1' : '0',
      },
    );
  }

  Future<void> cancel({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    await _requestJson(
      method: 'POST',
      baseUrl: baseUrl,
      path: cancelPath,
      username: username,
      password: password,
      formBody: const <String, String>{},
    );
  }

  Future<Object?> _requestJson({
    required String method,
    required String baseUrl,
    required String path,
    required String username,
    required String password,
    Map<String, String>? formBody,
  }) async {
    final Uri origin;
    try {
      origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    } on InsecureUrlException catch (e) {
      throw WifiClientException('invalid_url', e.message);
    }
    final req = http.Request(method, origin.resolve(path))
      ..followRedirects = false
      ..headers['Authorization'] =
          'Basic ${base64Encode(utf8.encode('$username:$password'))}';
    if (method == 'POST') {
      final body = (formBody ?? const <String, String>{})
          .entries
          .map(
            (e) =>
                '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
          )
          .join('&');
      final bytes = utf8.encode(body);
      req.headers['Content-Type'] = 'application/x-www-form-urlencoded';
      req.headers['Content-Length'] = '${bytes.length}';
      req.bodyBytes = bytes;
    }

    final http.StreamedResponse streamed;
    try {
      streamed = await _client.send(req).timeout(requestTimeout);
    } on TimeoutException {
      throw WifiClientException(
        'network_unreachable',
        mapError('network_unreachable'),
      );
    } on SocketException {
      throw WifiClientException(
        'network_unreachable',
        mapError('network_unreachable'),
      );
    } on http.ClientException {
      throw WifiClientException(
        'network_unreachable',
        mapError('network_unreachable'),
      );
    }

    final status = streamed.statusCode;
    final text = await streamed.stream.bytesToString().timeout(requestTimeout);
    if (status == 401) {
      throw WifiClientException('unauthorized', mapError('unauthorized'));
    }
    if (status == 404) {
      throw WifiClientException('not_found', mapError('not_found'));
    }

    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw WifiClientException(
        'invalid_response',
        mapError('invalid_response'),
      );
    }

    if (status < 200 || status >= 300) {
      final errCode = decoded is Map && decoded['error'] is String
          ? decoded['error'] as String
          : 'connect_failed';
      throw WifiClientException(errCode, mapError(errCode));
    }
    return decoded;
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

enum WifiMsgKind { none, ok, warn, err }

/// Transient UI controller for in-Settings Wi-Fi switching. Never stores Wi-Fi passwords.
class RyvoWifiController extends ChangeNotifier {
  RyvoWifiController({
    required this.session,
    RyvoWifiClient? client,
    this.scanPollInterval = const Duration(milliseconds: 1200),
    this.connectPollInterval = const Duration(milliseconds: 1500),
    this.maxScanPolls = 16,
    this.maxConnectPolls = 36,
  }) : _client = client ?? RyvoWifiClient(),
       _ownsClient = client == null;

  final RyvoSessionController session;
  final RyvoWifiClient _client;
  final bool _ownsClient;
  final Duration scanPollInterval;
  final Duration connectPollInterval;
  final int maxScanPolls;
  final int maxConnectPolls;

  WifiStatusInfo? _status;
  List<WifiNetworkEntry> _networks = const <WifiNetworkEntry>[];
  int _hiddenCount = 0;
  bool _scanning = false;
  bool _connecting = false;
  int _unreachableCount = 0;
  bool _recoveryHint = false;
  String _message = '';
  WifiMsgKind _messageKind = WifiMsgKind.none;
  String _lastMdns = '';
  String _lastApSsid = '';
  int _scanToken = 0;
  int _connectToken = 0;
  bool _disposed = false;

  WifiStatusInfo? get status => _status;
  List<WifiNetworkEntry> get networks => _networks;
  int get hiddenCount => _hiddenCount;
  bool get scanning => _scanning;
  bool get connecting => _connecting;
  bool get recoveryHint => _recoveryHint;
  String get message => _message;
  WifiMsgKind get messageKind => _messageKind;
  WifiRecoveryUrls get recovery => RyvoWifiClient.buildRecoveryUrls(
    mdns: _status?.mdns.isNotEmpty == true ? _status!.mdns : _lastMdns,
    apSsid: _status?.apSsid.isNotEmpty == true ? _status!.apSsid : _lastApSsid,
  );

  String? get _baseUrl => session.node?.baseUrl;
  String get _user => session.savedUsername;
  String? get _pass => session.sessionPassword;
  bool get _usePaired =>
      session.isPairedMode && session.activePairedClient != null;
  RyvoPairedClient? get _paired =>
      _usePaired ? session.activePairedClient : null;
  bool get _hasTransport => _usePaired || (_baseUrl != null && _pass != null);

  WifiClientException _pairedWifiError(Object e) {
    if (e is PairedApiException) {
      if (e.statusCode == 401) {
        return WifiClientException(
          'unauthorized',
          RyvoWifiClient.mapError('unauthorized'),
        );
      }
      final code = e.code ?? '';
      if (code.isNotEmpty) {
        return WifiClientException(code, RyvoWifiClient.mapError(code));
      }
    }
    return WifiClientException(
      'network_unreachable',
      RyvoWifiClient.mapError('network_unreachable'),
    );
  }

  Future<WifiStatusInfo> _getStatus() async {
    if (_usePaired) {
      try {
        final state = await _paired!.getState();
        final info = WifiStatusInfo.fromJson(state['wifi']);
        if (info == null) {
          throw WifiClientException(
            'invalid_response',
            RyvoWifiClient.mapError('invalid_response'),
          );
        }
        return info;
      } on WifiClientException {
        rethrow;
      } catch (e) {
        throw _pairedWifiError(e);
      }
    }
    return _client.getStatus(
      baseUrl: _baseUrl!,
      username: _user,
      password: _pass!,
    );
  }

  Future<void> _startScan() async {
    if (_usePaired) {
      try {
        await _paired!.sendCmd('wifi_scan');
        return;
      } catch (e) {
        throw _pairedWifiError(e);
      }
    }
    await _client.startScan(
      baseUrl: _baseUrl!,
      username: _user,
      password: _pass!,
    );
  }

  Future<WifiScanResult> _getScan() async {
    if (_usePaired) {
      try {
        final data = await _paired!.sendCmd('wifi_scan_results');
        final scan = WifiScanResult.fromJson(data);
        if (scan == null) {
          throw WifiClientException(
            'invalid_response',
            RyvoWifiClient.mapError('invalid_response'),
          );
        }
        return scan;
      } on WifiClientException {
        rethrow;
      } catch (e) {
        throw _pairedWifiError(e);
      }
    }
    return _client.getScan(
      baseUrl: _baseUrl!,
      username: _user,
      password: _pass!,
    );
  }

  Future<void> _connect({
    required String ssid,
    required String wifiPassword,
    required bool hidden,
  }) async {
    if (_usePaired) {
      try {
        await _paired!.sendCmd('wifi_connect', <String, dynamic>{
          'ssid': ssid.trim(),
          'password': wifiPassword,
          'hidden': hidden,
        });
        return;
      } catch (e) {
        throw _pairedWifiError(e);
      }
    }
    await _client.connect(
      baseUrl: _baseUrl!,
      username: _user,
      password: _pass!,
      ssid: ssid,
      wifiPassword: wifiPassword,
      hidden: hidden,
    );
  }

  Future<void> _cancel() async {
    if (_usePaired) {
      try {
        await _paired!.sendCmd('wifi_cancel');
        return;
      } catch (e) {
        throw _pairedWifiError(e);
      }
    }
    await _client.cancel(
      baseUrl: _baseUrl!,
      username: _user,
      password: _pass!,
    );
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<void> refreshStatus() async {
    if (!_hasTransport) return;
    try {
      final info = await _getStatus();
      _status = info;
      if (info.mdns.isNotEmpty) _lastMdns = info.mdns;
      if (info.apSsid.isNotEmpty) _lastApSsid = info.apSsid;
      _unreachableCount = 0;
      _emit();
    } on WifiClientException catch (e) {
      if (e.code == 'not_found' || e.code == 'unauthorized') {
        _message = e.message;
        _messageKind = WifiMsgKind.err;
        _emit();
      }
    }
  }

  Future<void> startScan() async {
    if (_connecting) {
      _message = RyvoWifiClient.mapError('busy');
      _messageKind = WifiMsgKind.err;
      _emit();
      return;
    }
    if (!_hasTransport) return;

    final tok = ++_scanToken;
    _scanning = true;
    _message = 'Scanning nearby networks…';
    _messageKind = WifiMsgKind.warn;
    _emit();

    try {
      await _startScan();
      for (var i = 0; i < maxScanPolls && tok == _scanToken && !_disposed; i++) {
        await Future<void>.delayed(scanPollInterval);
        if (tok != _scanToken || _disposed) return;
        final res = await _getScan();
        _networks = res.networks;
        _hiddenCount = res.hiddenCount;
        if (!res.scanning) {
          _scanning = false;
          if (res.error.isNotEmpty) {
            _message = RyvoWifiClient.mapError(res.error);
            _messageKind = WifiMsgKind.err;
          } else if (_networks.isEmpty) {
            _message = 'No visible networks found.';
            _messageKind = WifiMsgKind.warn;
          } else {
            _message =
                'Found ${_networks.length} network${_networks.length == 1 ? '' : 's'}.';
            _messageKind = WifiMsgKind.ok;
          }
          _emit();
          return;
        }
        _emit();
      }
      if (tok == _scanToken) {
        _scanning = false;
        _message = RyvoWifiClient.mapError('scan_timeout');
        _messageKind = WifiMsgKind.err;
        _emit();
      }
    } on WifiClientException catch (e) {
      if (tok == _scanToken) {
        _scanning = false;
        _message = e.message;
        _messageKind = WifiMsgKind.err;
        _emit();
      }
    }
  }

  Future<bool> connect({
    required String ssid,
    required String wifiPassword,
    required bool hidden,
    required bool locked,
  }) async {
    final err = RyvoWifiClient.validateCredentials(
      ssid: ssid,
      password: wifiPassword,
      hidden: hidden,
      locked: locked,
    );
    if (err != null) {
      _message = err;
      _messageKind = WifiMsgKind.err;
      _emit();
      return false;
    }
    if (_connecting) {
      _message = RyvoWifiClient.mapError('busy');
      _messageKind = WifiMsgKind.err;
      _emit();
      return false;
    }
    if (!_hasTransport) return false;

    final targetSsid = ssid.trim();
    final tok = ++_connectToken;
    _connecting = true;
    _unreachableCount = 0;
    _recoveryHint = false;
    _message = 'Connecting Ryvo to "$targetSsid"…';
    _messageKind = WifiMsgKind.warn;
    _emit();

    try {
      await _connect(
        ssid: targetSsid,
        wifiPassword: wifiPassword,
        hidden: hidden,
      );
    } on WifiClientException catch (e) {
      if (tok == _connectToken) {
        _connecting = false;
        _message = e.message;
        _messageKind = WifiMsgKind.err;
        _emit();
      }
      return false;
    }

    for (var i = 0; i < maxConnectPolls && tok == _connectToken && !_disposed; i++) {
      await Future<void>.delayed(connectPollInterval);
      if (tok != _connectToken || _disposed) return false;
      final WifiStatusInfo info;
      try {
        info = await _getStatus();
      } on WifiClientException catch (e) {
        if (e.code == 'unauthorized' || e.code == 'not_found') {
          _connecting = false;
          _message = e.message;
          _messageKind = WifiMsgKind.err;
          _emit();
          return false;
        }
        _unreachableCount++;
        if (_unreachableCount >= 3) {
          _recoveryHint = true;
          _message =
              'Ryvo disconnected from this address while joining "$targetSsid". It may now be at a new IP address.';
          _messageKind = WifiMsgKind.warn;
        }
        _emit();
        continue;
      }

      _status = info;
      if (info.mdns.isNotEmpty) _lastMdns = info.mdns;
      if (info.apSsid.isNotEmpty) _lastApSsid = info.apSsid;
      _unreachableCount = 0;
      _recoveryHint = false;

      if (info.state == 'connecting') {
        _message = 'Connecting Ryvo to "$targetSsid"…';
        _messageKind = WifiMsgKind.warn;
        _emit();
        continue;
      }
      if (info.state == 'restoring') {
        _message = info.error.isNotEmpty
            ? '${RyvoWifiClient.mapError(info.error)} Reconnecting to previous network…'
            : 'Restoring previous Wi-Fi network…';
        _messageKind = WifiMsgKind.warn;
        _emit();
        continue;
      }
      if (info.lastResult == 'connected' &&
          info.connected &&
          info.ssid == targetSsid &&
          info.ip.isNotEmpty) {
        _connecting = false;
        _message = 'Connected to "${info.ssid}" (${info.ip}). Saved on Ryvo.';
        _messageKind = WifiMsgKind.ok;
        _emit();
        return true;
      }
      if (info.lastResult == 'failed') {
        _connecting = false;
        _message = RyvoWifiClient.mapError(
          info.error.isNotEmpty ? info.error : 'connect_failed',
        );
        _messageKind = WifiMsgKind.err;
        _emit();
        return false;
      }
      _emit();
    }

    if (tok == _connectToken && !_disposed) {
      _connecting = false;
      _recoveryHint = true;
      _message =
          'Stopped waiting for "$targetSsid" at this address. Check the recovery addresses below or retry.';
      _messageKind = WifiMsgKind.warn;
      _emit();
    }
    return false;
  }

  Future<void> cancel() async {
    if (!_hasTransport) return;
    try {
      await _cancel();
      _message = 'Cancelling connection attempt. Restoring previous network…';
      _messageKind = WifiMsgKind.warn;
      _emit();
    } on WifiClientException catch (e) {
      _message = e.message;
      _messageKind = WifiMsgKind.err;
      _emit();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _scanToken++;
    _connectToken++;
    if (_ownsClient) _client.close();
    super.dispose();
  }
}

bool _hasControlChars(String s) =>
    RegExp(r'[\u0000-\u001F\u007F]').hasMatch(s);

String _cleanText(Object? raw, int maxLen) {
  if (raw is! String) return '';
  final cleaned = raw.replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), '');
  return cleaned.length <= maxLen ? cleaned : cleaned.substring(0, maxLen);
}
