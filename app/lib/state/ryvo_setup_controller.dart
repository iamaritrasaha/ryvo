import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/ryvo_hotspot_service.dart';
import 'package:ryvo/data/ryvo_setup_client.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';

enum SetupStep { hotspot, wifi, owner, verifying, finding, done }

/// Drives the seamless first-time setup wizard:
/// Join board hotspot (WPA2 random password) -> Choose Wi-Fi -> Create owner
/// login (unclaimed boards) -> Atomic connect+claim (retry on wrong Wi-Fi
/// password) -> Leave hotspot -> Discover on home Wi-Fi & auto sign in.
class RyvoSetupController extends ChangeNotifier {
  RyvoSetupController({
    required this.session,
    required this.setupClient,
    required this.hotspot,
    this.pollInterval = const Duration(milliseconds: 1200),
    this.findingInterval = const Duration(milliseconds: 1500),
    this.maxConnectPolls = 45,
    this.maxFindingAttempts = 20,
  });

  final RyvoSessionController session;
  final RyvoSetupClient setupClient;
  final HotspotService hotspot;
  final Duration pollInterval;
  final Duration findingInterval;
  final int maxConnectPolls;
  final int maxFindingAttempts;

  SetupStep _step = SetupStep.hotspot;
  bool _busy = false;
  bool _scanning = false;
  bool _findingTimedOut = false;
  bool _disposed = false;
  bool _cancelled = false;
  bool _needsManualHotspot = false;
  bool _wifiOnlyUpdate = false;
  String? _error;
  String _statusText = '';

  String _hotspotSsid = RyvoConstants.fallbackApSsid;
  SetupPortalStatus? _portalStatus;
  List<ScannedWifiNetwork> _networks = const <ScannedWifiNetwork>[];
  int _hiddenCount = 0;

  // Kept in RAM only until verified on home Wi-Fi. Never persisted here.
  String _wifiSsid = '';
  bool _wifiHidden = false;
  bool _wifiSelectedLock = false;
  String _ownerUser = 'ryvo';
  String _ownerPass = '';
  String _lastReportedIp = '';
  String _lastMdns = '';
  String _lastMac = '';
  String _lastFriendlyName = 'Ryvo Room 1';

  SetupStep get step => _step;
  bool get busy => _busy;
  bool get scanning => _scanning;
  bool get findingTimedOut => _findingTimedOut;
  bool get needsManualHotspot => _needsManualHotspot;
  String? get error => _error;
  String get statusText => _statusText;
  String get hotspotSsid => _hotspotSsid;
  SetupPortalStatus? get portalStatus => _portalStatus;
  List<ScannedWifiNetwork> get networks => _networks;
  int get hiddenCount => _hiddenCount;
  String get wifiSsid => _wifiSsid;
  bool get wifiHidden => _wifiHidden;
  bool get wifiSelectedLock => _wifiSelectedLock;
  String get ownerUser => _ownerUser;
  bool get isAlreadyClaimed => _portalStatus?.claimed == true;
  bool get isWifiOnlyUpdate => _wifiOnlyUpdate;

  void setHotspotSsid(String value) {
    _hotspotSsid = value.trim();
  }

  void setWifiSelection({
    required String ssid,
    required bool hidden,
    required bool locked,
  }) {
    _wifiSsid = ssid.trim();
    _wifiHidden = hidden;
    _wifiSelectedLock = locked;
    _error = null;
    notifyListeners();
  }

  /// Step 1: Join the board's WPA2 hotspot and verify `/setup/status`.
  Future<void> joinAndProbeHotspot({
    required String ssid,
    required String hotspotPassword,
    bool skipNativeJoin = false,
  }) async {
    final cleanSsid = ssid.trim();
    if (cleanSsid.isEmpty) {
      _setError('Enter the board hotspot name (e.g. ryvo-room1-fallback).');
      return;
    }
    if (!skipNativeJoin && hotspotPassword.length < 8) {
      _setError(
        'Enter the board hotspot password (printed on your sticker or serial log).',
      );
      return;
    }

    _hotspotSsid = cleanSsid;
    _busy = true;
    _error = null;
    _needsManualHotspot = false;
    _statusText = skipNativeJoin
        ? 'Checking setup hotspot at 192.168.4.1…'
        : 'Joining "$cleanSsid"…';
    notifyListeners();

    try {
      if (!skipNativeJoin) {
        final joined = await hotspot.joinHotspot(
          ssid: cleanSsid,
          passphrase: hotspotPassword,
        );
        if (_disposed) return;
        if (joined == HotspotJoinResult.manualRequired) {
          _needsManualHotspot = true;
          _setError(
            'Join "$cleanSsid" in Android Wi-Fi settings using the board '
            'password, then tap "Already joined".',
          );
          return;
        }
        if (joined != HotspotJoinResult.joined) {
          _needsManualHotspot = true;
          _setError(
            'Could not join "$cleanSsid". Check the hotspot password and make '
            'sure the board is in setup mode.',
          );
          return;
        }
      }

      _statusText = 'Reading board info…';
      notifyListeners();

      final status = await setupClient.getStatus();
      if (_disposed) return;
      _portalStatus = status;
      if (status.apSsid.isNotEmpty) _hotspotSsid = status.apSsid;
      if (status.mdns.isNotEmpty) _lastMdns = status.mdns;
      if (status.mac.isNotEmpty) _lastMac = status.mac;
      if (status.friendlyName.isNotEmpty) {
        _lastFriendlyName = status.friendlyName;
      }

      _step = SetupStep.wifi;
      _statusText = '';
      _error = null;
      notifyListeners();
      unawaited(scanWifi());
    } on SetupClientException catch (e) {
      _needsManualHotspot = true;
      _setError(e.message);
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Step 2: Scan nearby home Wi-Fi networks via the ESP32.
  Future<void> scanWifi() async {
    if (_scanning || _disposed) return;
    _scanning = true;
    _error = null;
    _statusText = 'Scanning nearby Wi-Fi networks…';
    notifyListeners();

    try {
      await setupClient.startScan();
      for (var i = 0; i < 16 && !_disposed; i++) {
        await Future<void>.delayed(pollInterval);
        if (_disposed) return;
        final res = await setupClient.getScan();
        _networks = res.networks;
        _hiddenCount = res.hiddenCount;
        if (!res.scanning) {
          if (res.error.isNotEmpty) {
            _error = RyvoSetupClient.mapError(res.error);
          } else {
            _statusText = _networks.isEmpty
                ? 'No visible networks found. Enter your SSID manually.'
                : 'Found ${_networks.length} network${_networks.length == 1 ? '' : 's'}.';
          }
          notifyListeners();
          return;
        }
        notifyListeners();
      }
      _error = RyvoSetupClient.mapError('scan_timeout');
    } on SetupClientException catch (e) {
      _error = e.message;
    } finally {
      _scanning = false;
      notifyListeners();
    }
  }

  /// Proceeds from Step 2 (Wi-Fi choice) to Step 3 (owner login) — or directly
  /// to Step 4 if the board already has an owner login.
  Future<void> submitWifiChoice({
    required String ssid,
    required String wifiPassword,
    required bool hidden,
  }) async {
    final cleanSsid = ssid.trim();
    final ssidBytes = utf8.encode(cleanSsid).length;
    if (cleanSsid.isEmpty || ssidBytes > 32) {
      _setError(RyvoSetupClient.mapError('invalid_ssid'));
      return;
    }
    final wifiPassBytes = utf8.encode(wifiPassword).length;
    if (wifiPassword.isNotEmpty && (wifiPassBytes < 8 || wifiPassBytes > 64)) {
      _setError(RyvoSetupClient.mapError('invalid_password_length'));
      return;
    }
    if (_wifiSelectedLock && !hidden && wifiPassword.isEmpty) {
      _setError('This network is secured. Enter its Wi-Fi password.');
      return;
    }

    _wifiSsid = cleanSsid;
    _wifiHidden = hidden;
    _error = null;

    if (isAlreadyClaimed) {
      await _startConnectAndClaim(wifiPassword: wifiPassword);
    } else {
      // Keep Wi-Fi password only inside the caller or submit right after Step 3.
      _pendingWifiPass = wifiPassword;
      _step = SetupStep.owner;
      _statusText = '';
      notifyListeners();
    }
  }

  String _pendingWifiPass = '';

  void backToWifiStep() {
    _error = null;
    _step = SetupStep.wifi;
    notifyListeners();
  }

  void backToHotspotStep() {
    _error = null;
    _pendingWifiPass = '';
    _step = SetupStep.hotspot;
    notifyListeners();
  }

  /// Step 3 -> Step 4: Validate owner login, then atomically send Wi-Fi + owner.
  Future<void> submitOwnerAndConnect({
    required String ownerUsername,
    required String ownerPassword,
    required String confirmPassword,
  }) async {
    final cleanUser = ownerUsername.trim();
    final userBytes = utf8.encode(cleanUser).length;
    if (cleanUser.isEmpty ||
        userBytes > 32 ||
        cleanUser.contains(':') ||
        RegExp(r'[\u0000-\u001F\u007F]').hasMatch(cleanUser)) {
      _setError(RyvoSetupClient.mapError('invalid_owner_username'));
      return;
    }
    final passBytes = utf8.encode(ownerPassword).length;
    if (passBytes < 8 ||
        passBytes > 64 ||
        RegExp(r'[\u0000-\u001F\u007F]').hasMatch(ownerPassword)) {
      _setError(RyvoSetupClient.mapError('invalid_owner_password'));
      return;
    }
    if (ownerPassword != confirmPassword) {
      _setError('Owner passwords do not match.');
      return;
    }

    _ownerUser = cleanUser;
    _ownerPass = ownerPassword;
    final wifiPass = _pendingWifiPass;
    _pendingWifiPass = '';
    await _startConnectAndClaim(wifiPassword: wifiPass);
  }

  Future<void> _startConnectAndClaim({required String wifiPassword}) async {
    final wasAlreadyClaimed = isAlreadyClaimed;
    _wifiOnlyUpdate = wasAlreadyClaimed;
    _step = SetupStep.verifying;
    _busy = true;
    _cancelled = false;
    _error = null;
    _statusText = 'Sending Wi-Fi settings to Ryvo…';
    notifyListeners();

    try {
      await setupClient.connectAndClaim(
        ssid: _wifiSsid,
        wifiPassword: wifiPassword,
        hidden: _wifiHidden,
        ownerUsername: wasAlreadyClaimed ? null : _ownerUser,
        ownerPassword: wasAlreadyClaimed ? null : _ownerPass,
      );
    } on SetupClientException catch (e) {
      _busy = false;
      if (e.code == 'invalid_owner_username' ||
          e.code == 'invalid_owner_password') {
        _step = SetupStep.owner;
      } else {
        _step = SetupStep.wifi;
      }
      _setError(e.message);
      return;
    }

    var unreachableCount = 0;
    for (var i = 0; i < maxConnectPolls && !_disposed && !_cancelled; i++) {
      await Future<void>.delayed(pollInterval);
      if (_disposed || _cancelled) return;

      SetupPortalStatus status;
      try {
        status = await setupClient.getStatus();
      } on SetupClientException {
        unreachableCount++;
        _statusText = 'Hotspot closing — checking home Wi-Fi…';
        notifyListeners();
        if (unreachableCount >= 3) {
          // ESPHome drops the SoftAP right after STA connects; verify on LAN.
          break;
        }
        continue;
      }

      unreachableCount = 0;
      _portalStatus = status;
      if (status.mdns.isNotEmpty) _lastMdns = status.mdns;
      if (status.ip.isNotEmpty) _lastReportedIp = status.ip;
      if (status.mac.isNotEmpty) _lastMac = status.mac;

      if (status.state == 'connecting') {
        _statusText = 'Testing Wi-Fi "$_wifiSsid"…';
        notifyListeners();
        continue;
      }
      if (status.state == 'restoring') {
        _statusText = status.error.isNotEmpty
            ? '${RyvoSetupClient.mapError(status.error)} Restoring hotspot…'
            : 'Restoring setup hotspot…';
        notifyListeners();
        continue;
      }
      if (status.lastResult == 'failed') {
        _busy = false;
        _step = SetupStep.wifi;
        _setError(RyvoSetupClient.mapError(status.error));
        return;
      }
      if (status.lastResult == 'connected' &&
          status.connected &&
          status.ip.isNotEmpty) {
        _lastReportedIp = status.ip;
        break;
      }
    }

    if (_disposed || _cancelled) {
      _busy = false;
      notifyListeners();
      return;
    }

    await hotspot.leaveHotspot();
    _busy = false;

    if (wasAlreadyClaimed) {
      _step = SetupStep.done;
      _statusText = 'Wi-Fi updated to "$_wifiSsid". Sign in on your home network.';
      notifyListeners();
      return;
    }

    await findAndSignIn();
  }

  Future<void> cancelConnect() async {
    _cancelled = true;
    try {
      await setupClient.cancel();
    } catch (_) {}
    _busy = false;
    _step = SetupStep.wifi;
    _setError('Connection attempt cancelled. Nothing was saved — you can retry.');
  }

  /// Step 5: Leave hotspot, discover the board on home Wi-Fi, verify login,
  /// save password only in Android Keystore, and auto-open the Room Plate.
  Future<void> findAndSignIn({String? manualBaseUrl}) async {
    _step = SetupStep.finding;
    _findingTimedOut = false;
    _busy = true;
    _error = null;
    _statusText = 'Reconnecting to home Wi-Fi and finding Ryvo…';
    notifyListeners();

    await session.startDiscovery();

    for (var attempt = 0; attempt < maxFindingAttempts && !_disposed; attempt++) {
      final candidates = <String>{
        if (manualBaseUrl != null && manualBaseUrl.trim().isNotEmpty)
          manualBaseUrl.trim(),
        if (_lastReportedIp.isNotEmpty) 'http://$_lastReportedIp',
        for (final d in session.discovered)
          if (_lastMac.isNotEmpty &&
              d.mac.toLowerCase() == _lastMac.toLowerCase())
            d.baseUrl,
        for (final d in session.discovered) d.baseUrl,
        if (_lastMdns.isNotEmpty) 'http://$_lastMdns',
        'http://${RyvoConstants.defaultHostname}',
      };

      for (final url in candidates) {
        if (_disposed) return;
        _statusText = 'Checking $url…';
        notifyListeners();
        final ok = await session.signIn(
          baseUrl: url,
          username: _ownerUser,
          password: _ownerPass,
          deviceName: _lastFriendlyName,
          mac: _lastMac,
        );
        if (ok) {
          _clearSecrets();
          _busy = false;
          _step = SetupStep.done;
          _statusText = 'Connected!';
          notifyListeners();
          return;
        }
      }

      if (manualBaseUrl != null && manualBaseUrl.trim().isNotEmpty) {
        break;
      }
      await Future<void>.delayed(findingInterval);
    }

    _busy = false;
    _findingTimedOut = true;
    _error =
        'Could not find and sign in to Ryvo on your home Wi-Fi yet. Make sure '
        'your phone rejoined "$_wifiSsid". If the Wi-Fi password was wrong, '
        'rejoin "$_hotspotSsid" to retry.';
    notifyListeners();
  }

  void _setError(String message) {
    _error = message;
    notifyListeners();
  }

  void _clearSecrets() {
    _pendingWifiPass = '';
    _ownerPass = '';
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelled = true;
    _clearSecrets();
    unawaited(hotspot.leaveHotspot());
    setupClient.close();
    super.dispose();
  }
}
