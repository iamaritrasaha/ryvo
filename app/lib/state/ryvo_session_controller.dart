import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_compat.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';

/// Holds app theme, discovery results, saved connection metadata, and session state.
class RyvoSessionController extends ChangeNotifier {
  RyvoSessionController({
    required this.prefs,
    required this.secrets,
    required this.api,
    required this.discovery,
    RyvoPairedClient? pairedClient,
  }) : _injectedPairedClient = pairedClient {
    _themeMode = prefs.getThemeMode();
    _savedUrl = prefs.getDeviceUrl() ?? 'http://${RyvoConstants.defaultHostname}';
    _savedUsername = prefs.getUsername() ?? 'ryvo';
    _savedDeviceName = prefs.getDeviceName();
    _pairedMode = prefs.getIsPairedMode();
    _pairBoardId = prefs.getPairBoardId();
    _pairKeyId = prefs.getPairKeyId();
    _pairHostname = prefs.getPairHostname();
    _pairApSsid = prefs.getPairApSsid();

    _devicesSub = discovery.devicesStream.listen((list) {
      _discovered = list;
      notifyListeners();
    });
    _errorsSub = discovery.errorsStream.listen((err) {
      _discoveryError = err;
      notifyListeners();
    });
  }

  final RyvoPrefs prefs;
  final SecretStore secrets;
  final RyvoApiClient api;
  final RyvoDiscoveryService discovery;
  final RyvoPairedClient? _injectedPairedClient;
  RyvoPairedClient? _ownedPairedClient;

  StreamSubscription<List<DiscoveredDevice>>? _devicesSub;
  StreamSubscription<String>? _errorsSub;

  ThemeMode _themeMode = ThemeMode.system;
  bool _booting = true;
  bool _signingIn = false;
  bool _scanning = false;
  String? _authError;
  String? _discoveryError;
  List<DiscoveredDevice> _discovered = const <DiscoveredDevice>[];
  VerifiedNodeInfo? _node;
  String _savedUrl = 'http://${RyvoConstants.defaultHostname}';
  String _savedUsername = 'ryvo';
  String? _savedDeviceName;
  String? _sessionPassword; // In-memory only for active legacy Basic Auth session.
  bool _pairedMode = false;
  String? _pairBoardId;
  int? _pairKeyId;
  String? _pairHostname;
  String? _pairApSsid;
  DateTime? _lastVerifiedAt;

  ThemeMode get themeMode => _themeMode;
  bool get booting => _booting;
  bool get signingIn => _signingIn;
  bool get scanning => _scanning;
  bool get isAuthenticated => _node != null;
  bool get isPairedMode => _pairedMode;
  String? get pairBoardId => _pairBoardId;
  int? get pairKeyId => _pairKeyId;
  String? get pairHostname => _pairHostname;
  String? get pairApSsid => _pairApSsid;
  bool get hasStoredPairing =>
      _pairedMode && _pairBoardId != null && _pairKeyId != null;
  RyvoPairedClient? get activePairedClient =>
      _pairedMode ? _ensurePairedClient() : null;
  String? get authError => _authError;
  String? get discoveryError => _discoveryError;
  List<DiscoveredDevice> get discovered => _discovered;
  VerifiedNodeInfo? get node => _node;
  String get savedUrl => _savedUrl;
  String get savedUsername => _savedUsername;
  String? get sessionPassword => _sessionPassword;
  DateTime? get lastVerifiedAt => _lastVerifiedAt;

  RyvoPairedClient _ensurePairedClient() {
    if (_injectedPairedClient != null) return _injectedPairedClient;
    return _ownedPairedClient ??= RyvoPairedClient(
      crypto: RyvoPairingCrypto(MethodChannelRyvoCrypto()),
    );
  }

  /// Checks saved Keystore credentials on launch and verifies them against the board.
  /// Prefers saved paired-mode credentials; falls back to legacy Basic Auth while
  /// paired firmware rollout is being verified.
  Future<void> boot() async {
    _booting = true;
    notifyListeners();

    final savedBaseUrl = prefs.getDeviceUrl();
    if (prefs.getIsPairedMode()) {
      final boardId = prefs.getPairBoardId();
      final keyId = prefs.getPairKeyId();
      final pairKeyHex = await secrets.readPairKeyHex();
      if (savedBaseUrl != null &&
          savedBaseUrl.isNotEmpty &&
          boardId != null &&
          boardId.isNotEmpty &&
          keyId != null &&
          keyId >= 1 &&
          keyId <= 4 &&
          pairKeyHex != null &&
          pairKeyHex.isNotEmpty) {
        _pairedMode = true;
        _pairBoardId = boardId;
        _pairKeyId = keyId;
        _pairHostname = prefs.getPairHostname();
        _pairApSsid = prefs.getPairApSsid();
        final ok = await _connectPairedWithFallback(
          baseUrl: savedBaseUrl,
          boardId: boardId,
          keyId: keyId,
          pairKeyHex: pairKeyHex,
          boardHostname: _pairHostname,
          fallbackName: _savedDeviceName,
          mac: prefs.getDeviceMac(),
        );
        if (!ok) {
          await startDiscovery();
        }
        _booting = false;
        notifyListeners();
        return;
      }
    }

    final savedUser = prefs.getUsername();
    final savedPass = await secrets.readPassword();

    if (savedBaseUrl != null &&
        savedBaseUrl.isNotEmpty &&
        savedUser != null &&
        savedUser.isNotEmpty &&
        savedPass != null &&
        savedPass.isNotEmpty) {
      try {
        final info = await api.verifyLogin(
          baseUrl: savedBaseUrl,
          username: savedUser,
          password: savedPass,
          fallbackDeviceName: _savedDeviceName,
          mac: prefs.getDeviceMac(),
        );
        _pairedMode = false;
        _node = info;
        _sessionPassword = savedPass;
        _savedUrl = info.baseUrl;
        _savedUsername = savedUser;
        _savedDeviceName = info.deviceName;
        _lastVerifiedAt = DateTime.now();
        _authError = null;
      } on RyvoApiException catch (e) {
        _authError = e.message;
        _node = null;
        _sessionPassword = null;
        await startDiscovery();
      }
    } else {
      await startDiscovery();
    }

    _booting = false;
    notifyListeners();
  }

  /// Verifies and activates a mutually authenticated paired session.
  /// Credentials are persisted only after `ensureSession()` + `getState()` succeed.
  Future<bool> activatePairedSession({
    required String baseUrl,
    required String boardId,
    required int keyId,
    required String pairKeyHex,
    String? deviceName,
    String? projectVersion,
    String? mac,
    String? hostname,
    String? apSsid,
  }) async {
    if (_signingIn) return false;
    _signingIn = true;
    _authError = null;
    notifyListeners();

    try {
      final targetHost = (hostname != null && hostname.trim().isNotEmpty)
          ? hostname.trim().toLowerCase()
          : _pairHostname;
      final ok = await _connectPairedWithFallback(
        baseUrl: baseUrl,
        boardId: boardId,
        keyId: keyId,
        pairKeyHex: pairKeyHex,
        boardHostname: targetHost,
        fallbackName: deviceName ?? _savedDeviceName,
        fallbackVersion: projectVersion,
        mac: mac,
      );
      if (!ok) return false;

      final info = _node!;
      final savedHost = _pairHostname ?? targetHost;
      final savedAp = _pairApSsid ?? apSsid;
      await secrets.writePairKeyHex(pairKeyHex);
      await prefs.savePairingMeta(
        baseUrl: info.baseUrl,
        deviceName: info.deviceName,
        boardId: boardId,
        keyId: keyId,
        projectVersion: info.projectVersion,
        mac: info.mac,
        hostname: savedHost,
        apSsid: savedAp,
      );
      _pairedMode = true;
      _pairBoardId = boardId;
      _pairKeyId = keyId;
      _pairHostname = savedHost;
      _pairApSsid = savedAp;
      _sessionPassword = null;
      await stopDiscovery();
      return true;
    } finally {
      _signingIn = false;
      notifyListeners();
    }
  }

  /// Reconnects using stored paired credentials and strictly the board's own address
  /// or unique hostname (never a fixed `ryvo-room1.local` fallback).
  Future<bool> reconnectSavedPairing({String? overrideBaseUrl}) async {
    if (_signingIn) return false;
    final boardId = prefs.getPairBoardId();
    final keyId = prefs.getPairKeyId();
    final pairKeyHex = await secrets.readPairKeyHex();
    final storedHost = prefs.getPairHostname();
    final baseUrl = (overrideBaseUrl != null && overrideBaseUrl.trim().isNotEmpty)
        ? overrideBaseUrl.trim()
        : (prefs.getDeviceUrl() ??
              (storedHost != null && storedHost.isNotEmpty
                  ? 'http://$storedHost'
                  : ''));
    if (boardId == null ||
        boardId.isEmpty ||
        keyId == null ||
        keyId < 1 ||
        keyId > 4 ||
        pairKeyHex == null ||
        pairKeyHex.isEmpty ||
        baseUrl.isEmpty) {
      _authError = 'No saved pairing address found. Scan your board card to reconnect.';
      notifyListeners();
      return false;
    }
    return activatePairedSession(
      baseUrl: baseUrl,
      boardId: boardId,
      keyId: keyId,
      pairKeyHex: pairKeyHex,
      deviceName: _savedDeviceName,
      mac: prefs.getDeviceMac(),
      hostname: storedHost,
      apSsid: prefs.getPairApSsid(),
    );
  }

  Future<bool> _connectPairedWithFallback({
    required String baseUrl,
    required String boardId,
    required int keyId,
    required String pairKeyHex,
    String? boardHostname,
    String? fallbackName,
    String? fallbackVersion,
    String? mac,
  }) async {
    // Strictly connect ONLY to this board's address or its own unique hostname.
    // Never fall back to a shared fixed hostname like ryvo-room1.local.
    final cleanHost = (boardHostname ?? '').trim().toLowerCase();
    final candidates = <String>[
      if (baseUrl.trim().isNotEmpty) baseUrl.trim(),
      if (cleanHost.isNotEmpty &&
          Uri.tryParse(baseUrl)?.host.toLowerCase() != cleanHost)
        'http://$cleanHost',
    ];
    final client = _ensurePairedClient();
    PairedApiException? lastPairedErr;
    Object? lastErr;

    for (final candidate in candidates) {
      try {
        client.configure(
          baseUrl: candidate,
          keyId: keyId,
          pairKeyHex: pairKeyHex,
          expectedBoardId: boardId,
        );
        final sess = await client.ensureSession(forceNew: true);
        final state = await client.getState();
        final protoVer = state['proto_ver'] is int
            ? state['proto_ver'] as int
            : sess.protoVer;
        final minAppVer = state['min_app_ver'] is String
            ? state['min_app_ver'] as String
            : sess.minAppVer;
        final compatErr = RyvoCompat.checkBoardCompat(
          protoVer: protoVer,
          minAppVer: minAppVer,
        );
        if (compatErr != null) {
          throw PairedApiException(compatErr, code: 'incompatible_version');
        }
        final wifi = state['wifi'] is Map
            ? Map<String, dynamic>.from(state['wifi'] as Map)
            : const <String, dynamic>{};
        final ip = wifi['ip'] is String ? (wifi['ip'] as String).trim() : '';
        final stateHost = state['hostname'] is String
            ? (state['hostname'] as String).trim().toLowerCase()
            : '';
        final mdns = stateHost.isNotEmpty
            ? stateHost
            : (wifi['mdns'] is String
                  ? (wifi['mdns'] as String).trim().toLowerCase()
                  : sess.hostname);
        final stateAp = state['ap_ssid'] is String
            ? (state['ap_ssid'] as String).trim()
            : sess.apSsid;
        final ssid = wifi['ssid'] is String ? (wifi['ssid'] as String).trim() : '';
        final relaysRaw = state['relays'];
        final relay1On = relaysRaw is List && relaysRaw.isNotEmpty
            ? relaysRaw[0] == true
            : false;
        final rawRoom = state['room_name'] is String
            ? (state['room_name'] as String).trim()
            : '';
        final rawName = state['friendly_name'] is String
            ? (state['friendly_name'] as String).trim()
            : '';
        final rawVer = (state['fw_ver'] is String && (state['fw_ver'] as String).trim().isNotEmpty)
            ? (state['fw_ver'] as String).trim()
            : (state['cur_ver'] is String
                  ? (state['cur_ver'] as String).trim()
                  : '');
        final ver = rawVer.isNotEmpty
            ? rawVer
            : (sess.fwVersion.isNotEmpty ? sess.fwVersion : fallbackVersion);
        final name = rawRoom.isNotEmpty
            ? rawRoom
            : (rawName.isNotEmpty
                  ? rawName
                  : (sess.friendlyName.isNotEmpty
                        ? sess.friendlyName
                        : (fallbackName ?? 'Ryvo Room')));
        _node = VerifiedNodeInfo(
          baseUrl: client.baseUrl ?? candidate,
          deviceName: name,
          relay1On: relay1On,
          projectVersion: ver,
          mdnsHostname: mdns.isNotEmpty ? mdns : (cleanHost.isNotEmpty ? cleanHost : null),
          wifiSsid: ssid.isNotEmpty ? ssid : null,
          wifiIp: ip.isNotEmpty ? ip : null,
          mac: mac,
        );
        if (mdns.isNotEmpty) _pairHostname = mdns;
        if (stateAp.isNotEmpty) _pairApSsid = stateAp;
        _savedUrl = _node!.baseUrl;
        _savedDeviceName = name;
        _lastVerifiedAt = DateTime.now();
        _authError = null;
        return true;
      } on PairedApiException catch (e) {
        lastPairedErr = e;
        if (e.statusCode == 401 ||
            e.code == 'board_mismatch' ||
            e.code == 'bad_board_proof' ||
            e.code == 'incompatible_version') {
          break;
        }
      } catch (e) {
        lastErr = e;
      }
    }

    _node = null;
    client.clearSession();
    _authError = lastPairedErr?.message ??
        (lastErr != null
            ? 'Could not reach your paired Ryvo board on this Wi-Fi.'
            : 'Could not verify your paired Ryvo board.');
    return false;
  }

  Future<void> startDiscovery() async {
    _discoveryError = null;
    _scanning = true;
    notifyListeners();
    await discovery.start();
  }

  Future<void> stopDiscovery() async {
    if (!_scanning) return;
    _scanning = false;
    await discovery.stop();
    notifyListeners();
  }

  Future<bool> signIn({
    required String baseUrl,
    required String username,
    required String password,
    String? deviceName,
    String? mac,
  }) async {
    if (_signingIn) return false;
    _signingIn = true;
    _authError = null;
    notifyListeners();

    try {
      final info = await api.verifyLogin(
        baseUrl: baseUrl,
        username: username,
        password: password,
        fallbackDeviceName: deviceName ?? _savedDeviceName,
        mac: mac,
      );

      final cleanUser = username.trim();
      await secrets.writePassword(password);
      await prefs.saveConnectionMeta(
        baseUrl: info.baseUrl,
        username: cleanUser,
        deviceName: info.deviceName,
        projectVersion: info.projectVersion,
        mac: info.mac,
      );

      _pairedMode = false;
      _node = info;
      _sessionPassword = password;
      _savedUrl = info.baseUrl;
      _savedUsername = cleanUser;
      _savedDeviceName = info.deviceName;
      _lastVerifiedAt = DateTime.now();
      _authError = null;
      await stopDiscovery();
      return true;
    } on RyvoApiException catch (e) {
      _authError = e.message;
      return false;
    } finally {
      _signingIn = false;
      notifyListeners();
    }
  }

  /// Re-verifies the active session against the board without faking success.
  Future<bool> reverifySession() async {
    final current = _node;
    if (current == null) return false;
    if (_pairedMode) {
      final boardId = _pairBoardId;
      final keyId = _pairKeyId;
      final pairKeyHex = await secrets.readPairKeyHex();
      if (boardId == null || keyId == null || pairKeyHex == null) return false;
      _signingIn = true;
      _authError = null;
      notifyListeners();
      try {
        return await _connectPairedWithFallback(
          baseUrl: current.baseUrl,
          boardId: boardId,
          keyId: keyId,
          pairKeyHex: pairKeyHex,
          boardHostname: _pairHostname,
          fallbackName: current.deviceName,
          fallbackVersion: current.projectVersion,
          mac: current.mac,
        );
      } finally {
        _signingIn = false;
        notifyListeners();
      }
    }
    final pass = _sessionPassword;
    if (pass == null) return false;
    _signingIn = true;
    _authError = null;
    notifyListeners();

    try {
      final info = await api.verifyLogin(
        baseUrl: current.baseUrl,
        username: _savedUsername,
        password: pass,
        fallbackDeviceName: current.deviceName,
        mac: current.mac,
      );
      _node = info;
      _lastVerifiedAt = DateTime.now();
      return true;
    } on RyvoApiException catch (e) {
      _authError = e.message;
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        await signOut();
      }
      return false;
    } finally {
      _signingIn = false;
      notifyListeners();
    }
  }

  Future<void> signOut({bool forgetDevice = false}) async {
    _node = null;
    _sessionPassword = null;
    _lastVerifiedAt = null;
    _ownedPairedClient?.clearSession();
    _injectedPairedClient?.clearSession();
    if (_pairedMode) {
      if (forgetDevice) {
        await secrets.deletePairKeyHex();
        await prefs.clearPairingMeta();
        await prefs.clearConnectionMeta();
        _pairedMode = false;
        _pairBoardId = null;
        _pairKeyId = null;
        _pairHostname = null;
        _pairApSsid = null;
        _savedUrl = 'http://${RyvoConstants.defaultHostname}';
        _savedUsername = 'ryvo';
        _savedDeviceName = null;
      }
    } else {
      await secrets.deletePassword();
      if (forgetDevice) {
        await prefs.clearConnectionMeta();
        _savedUrl = 'http://${RyvoConstants.defaultHostname}';
        _savedUsername = 'ryvo';
        _savedDeviceName = null;
      }
    }
    notifyListeners();
    await startDiscovery();
  }

  Future<void> cycleTheme(BuildContext context) async {
    final isDark = _effectiveIsDark(context);
    await setThemeMode(isDark ? ThemeMode.light : ThemeMode.dark);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    await prefs.setThemeMode(mode);
    notifyListeners();
  }

  bool _effectiveIsDark(BuildContext context) {
    if (_themeMode == ThemeMode.dark) return true;
    if (_themeMode == ThemeMode.light) return false;
    return MediaQuery.platformBrightnessOf(context) == Brightness.dark;
  }

  @override
  void dispose() {
    _sessionPassword = null;
    unawaited(_devicesSub?.cancel());
    unawaited(_errorsSub?.cancel());
    discovery.dispose();
    _ownedPairedClient?.close();
    api.close();
    super.dispose();
  }
}
