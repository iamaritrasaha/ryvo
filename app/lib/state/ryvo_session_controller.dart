import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/local_http_policy.dart';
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
    this.discoveryResolveTimeout = const Duration(seconds: 6),
    this.lanProbe,
  }) : _injectedPairedClient = pairedClient {
    _themeMode = prefs.getThemeMode();
    _savedUrl = prefs.getDeviceUrl() ?? 'http://${RyvoConstants.defaultHostname}';
    _savedUsername = prefs.getUsername() ?? 'ryvo';
    _savedDeviceName = prefs.getDeviceName();
    _hydratePairingMetaFromPrefs();

    _devicesSub = discovery.devicesStream.listen((list) {
      _discovered = list;
      _emit();
    });
    _errorsSub = discovery.errorsStream.listen((err) {
      _discoveryError = err;
      _emit();
    });
  }

  final RyvoPrefs prefs;
  final SecretStore secrets;
  final RyvoApiClient api;
  final RyvoDiscoveryService discovery;
  final RyvoPairedClient? _injectedPairedClient;
  final Duration discoveryResolveTimeout;
  final Future<List<String>> Function()? lanProbe;
  RyvoPairedClient? _ownedPairedClient;

  StreamSubscription<List<DiscoveredDevice>>? _devicesSub;
  StreamSubscription<String>? _errorsSub;

  ThemeMode _themeMode = ThemeMode.system;
  bool _booting = true;
  bool _signingIn = false;
  bool _scanning = false;
  bool _disposed = false;
  int _discoveryEpoch = 0;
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

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  void _hydratePairingMetaFromPrefs() {
    _pairedMode = prefs.getIsPairedMode();
    _pairBoardId = prefs.getPairBoardId();
    _pairKeyId = prefs.getPairKeyId();
    _pairHostname = prefs.getPairHostname();
    _pairApSsid = prefs.getPairApSsid();
  }

  RyvoPairedClient _ensurePairedClient() {
    if (_injectedPairedClient != null) return _injectedPairedClient;
    return _ownedPairedClient ??= RyvoPairedClient(
      crypto: RyvoPairingCrypto(MethodChannelRyvoCrypto()),
    );
  }

  /// Updates the active board's display name in memory and persisted prefs.
  Future<void> updateDeviceName(String rawName) async {
    final clean = rawName.trim();
    if (clean.isEmpty) return;
    _savedDeviceName = clean;
    final cur = _node;
    if (cur != null) {
      _node = VerifiedNodeInfo(
        baseUrl: cur.baseUrl,
        deviceName: clean,
        relay1On: cur.relay1On,
        projectVersion: cur.projectVersion,
        mdnsHostname: cur.mdnsHostname,
        wifiSsid: cur.wifiSsid,
        wifiIp: cur.wifiIp,
        mac: cur.mac,
      );
    }
    if (_pairedMode && _pairBoardId != null && _pairKeyId != null) {
      await prefs.savePairingMeta(
        baseUrl: cur?.baseUrl ?? _savedUrl,
        deviceName: clean,
        boardId: _pairBoardId!,
        keyId: _pairKeyId!,
        projectVersion: cur?.projectVersion ?? prefs.getProjectVersion(),
        mac: cur?.mac ?? prefs.getDeviceMac(),
        hostname: _pairHostname,
        apSsid: _pairApSsid,
      );
    } else if (cur != null || (prefs.getDeviceUrl()?.isNotEmpty ?? false)) {
      await prefs.saveConnectionMeta(
        baseUrl: cur?.baseUrl ?? _savedUrl,
        username: _savedUsername,
        deviceName: clean,
        projectVersion: cur?.projectVersion ?? prefs.getProjectVersion(),
        mac: cur?.mac ?? prefs.getDeviceMac(),
      );
    }
    _emit();
  }

  /// Checks saved Keystore credentials on launch and verifies them against the board.
  /// Prefers saved paired-mode credentials; falls back to legacy Basic Auth while
  /// paired firmware rollout is being verified.
  Future<void> boot() async {
    _booting = true;
    _emit();

    final savedBaseUrl = prefs.getDeviceUrl();
    if (prefs.getIsPairedMode()) {
      final boardId = prefs.getPairBoardId();
      final keyId = prefs.getPairKeyId();
      final storedHost = prefs.getPairHostname();
      final bootBaseUrl = (savedBaseUrl != null && savedBaseUrl.isNotEmpty)
          ? savedBaseUrl
          : (storedHost != null && storedHost.isNotEmpty
                ? 'http://$storedHost'
                : '');
      final pairKeyHex = await secrets.readPairKeyHex();
      if (_disposed) return;
      if (bootBaseUrl.isNotEmpty &&
          boardId != null &&
          boardId.isNotEmpty &&
          keyId != null &&
          keyId >= 1 &&
          keyId <= 4 &&
          pairKeyHex != null &&
          pairKeyHex.isNotEmpty) {
        _hydratePairingMetaFromPrefs();
        final conn = await _connectPairedWithFallback(
          baseUrl: bootBaseUrl,
          boardId: boardId,
          keyId: keyId,
          pairKeyHex: pairKeyHex,
          boardHostname: _pairHostname,
          fallbackName: _savedDeviceName,
          mac: prefs.getDeviceMac(),
        );
        if (_disposed) return;
        if (conn.ok) {
          if (conn.hostname != null && conn.hostname!.isNotEmpty) {
            _pairHostname = conn.hostname;
          }
          if (conn.apSsid != null && conn.apSsid!.isNotEmpty) {
            _pairApSsid = conn.apSsid;
          }
        } else {
          await startDiscovery();
        }
        _booting = false;
        _emit();
        return;
      }
    }

    final savedUser = prefs.getUsername();
    final savedPass = await secrets.readPassword();
    if (_disposed) return;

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
        if (_disposed) return;
        _pairedMode = false;
        _node = info;
        _sessionPassword = savedPass;
        _savedUrl = info.baseUrl;
        _savedUsername = savedUser;
        _savedDeviceName = info.deviceName;
        _lastVerifiedAt = DateTime.now();
        _authError = null;
      } on RyvoApiException catch (e) {
        if (_disposed) return;
        _authError = e.message;
        _node = null;
        _sessionPassword = null;
        await startDiscovery();
      }
    } else {
      await startDiscovery();
    }

    _booting = false;
    _emit();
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
    if (_signingIn || _disposed) return false;
    _signingIn = true;
    _authError = null;
    _emit();

    try {
      final sameBoard =
          _pairBoardId != null &&
          _pairBoardId!.toLowerCase() == boardId.toLowerCase();
      final targetHost = (hostname != null && hostname.trim().isNotEmpty)
          ? hostname.trim().toLowerCase()
          : (sameBoard ? _pairHostname : null);
      final targetAp = (apSsid != null && apSsid.trim().isNotEmpty)
          ? apSsid.trim()
          : (sameBoard ? _pairApSsid : null);
      final conn = await _connectPairedWithFallback(
        baseUrl: baseUrl,
        boardId: boardId,
        keyId: keyId,
        pairKeyHex: pairKeyHex,
        boardHostname: targetHost,
        fallbackName: deviceName ?? (sameBoard ? _savedDeviceName : null),
        fallbackVersion: projectVersion,
        mac: mac,
      );
      if (_disposed) return false;
      if (!conn.ok) {
        if (prefs.getIsPairedMode()) {
          _hydratePairingMetaFromPrefs();
        }
        return false;
      }

      final info = _node!;
      final savedHost = conn.hostname ?? targetHost;
      final savedAp = conn.apSsid ?? targetAp;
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
      if (_disposed) return false;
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
      _emit();
    }
  }

  /// Reconnects using stored paired credentials and strictly the board's own address
  /// or unique hostname (never a fixed `ryvo-room1.local` fallback).
  Future<bool> reconnectSavedPairing({String? overrideBaseUrl}) async {
    if (_signingIn || _disposed) return false;
    final boardId = prefs.getPairBoardId();
    final keyId = prefs.getPairKeyId();
    final pairKeyHex = await secrets.readPairKeyHex();
    if (_disposed) return false;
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
      _emit();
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

  String? _findDiscoveredUrlForHost(String cleanHost) {
    if (cleanHost.isEmpty) return null;
    for (final dev in _discovered) {
      if (dev.localHostname.toLowerCase() == cleanHost && dev.ip.isNotEmpty) {
        return dev.baseUrl;
      }
    }
    return null;
  }

  Future<String?> _waitForDiscoveredUrlForHost(
    String cleanHost,
    Duration timeout,
  ) async {
    final existing = _findDiscoveredUrlForHost(cleanHost);
    if (existing != null || timeout <= Duration.zero || _disposed) {
      return existing;
    }

    final wasScanning = _scanning;
    final startEpoch = _discoveryEpoch;
    _scanning = true;
    final completer = Completer<String?>();
    late final StreamSubscription<List<DiscoveredDevice>> sub;
    sub = discovery.devicesStream.listen((list) {
      for (final dev in list) {
        if (dev.localHostname.toLowerCase() == cleanHost && dev.ip.isNotEmpty) {
          if (!completer.isCompleted) completer.complete(dev.baseUrl);
          return;
        }
      }
    });
    try {
      // Restart discovery so a fresh mDNS query goes out over the current Wi-Fi
      // (especially right after releasing the board's setup hotspot).
      await discovery.start();
      return await completer.future.timeout(
        timeout,
        onTimeout: () => _findDiscoveredUrlForHost(cleanHost),
      );
    } catch (_) {
      return _findDiscoveredUrlForHost(cleanHost);
    } finally {
      await sub.cancel();
      if (!wasScanning && _discoveryEpoch == startEpoch && !_disposed) {
        _scanning = false;
        await discovery.stop();
      }
    }
  }

  Future<List<String>> _defaultLanPort80Probe() async {
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    final prefixes = <String>{};
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
      for (final iface in ifaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (!LocalHttpPolicy.isLocalHost(ip)) continue;
          final parts = ip.split('.');
          if (parts.length == 4) {
            final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
            // Skip SoftAP setup subnet and loopback/link-local ranges.
            if (prefix != '192.168.4' && !prefix.startsWith('127.')) {
              prefixes.add(prefix);
            }
          }
        }
      }
    } catch (_) {
      return const <String>[];
    }

    final found = <String>[];
    for (final prefix in prefixes.take(2)) {
      if (!DateTime.now().isBefore(deadline) || _disposed) break;
      final targets = <String>[
        for (var host = 1; host <= 254; host++) '$prefix.$host',
      ];
      for (var i = 0; i < targets.length; i += 32) {
        if (!DateTime.now().isBefore(deadline) || _disposed) break;
        final batch = targets.skip(i).take(32);
        await Future.wait(
          batch.map((ip) async {
            Socket? sock;
            try {
              sock = await Socket.connect(
                ip,
                80,
                timeout: const Duration(milliseconds: 250),
              );
              found.add('http://$ip');
            } catch (_) {
              // Host unreachable or port 80 closed.
            } finally {
              sock?.destroy();
            }
          }),
        );
      }
    }
    return found;
  }

  static String _shortError(Object err) {
    final raw = '$err'.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (raw.isEmpty) return err.runtimeType.toString();
    return raw.length > 140 ? '${raw.substring(0, 140)}...' : raw;
  }

  bool _isFatalPairedError(PairedApiException e) =>
      e.statusCode == 401 ||
      e.code == 'board_mismatch' ||
      e.code == 'bad_board_proof' ||
      e.code == 'incompatible_version';

  Future<({bool ok, String? hostname, String? apSsid})>
  _tryConnectPairedCandidate({
    required RyvoPairedClient client,
    required String candidate,
    required String boardId,
    required int keyId,
    required String pairKeyHex,
    required String cleanHost,
    String? fallbackName,
    String? fallbackVersion,
    String? mac,
  }) async {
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
    _savedUrl = _node!.baseUrl;
    _savedDeviceName = name;
    _lastVerifiedAt = DateTime.now();
    _authError = null;
    return (
      ok: true,
      hostname: mdns.isNotEmpty ? mdns : null,
      apSsid: stateAp.isNotEmpty ? stateAp : null,
    );
  }

  Future<({bool ok, String? hostname, String? apSsid})>
  _connectPairedWithFallback({
    required String baseUrl,
    required String boardId,
    required int keyId,
    required String pairKeyHex,
    String? boardHostname,
    String? fallbackName,
    String? fallbackVersion,
    String? mac,
    bool preserveNodeOnTransientError = false,
  }) async {
    // Strictly connect ONLY to this board's address or its own unique hostname.
    // Never fall back to a shared fixed hostname like ryvo-room1.local.
    final cleanHost = (boardHostname ?? '').trim().toLowerCase();
    final trimmedBase = baseUrl.trim();
    final baseHost = Uri.tryParse(trimmedBase)?.host.toLowerCase() ?? '';
    final discoveredUrl = _findDiscoveredUrlForHost(cleanHost);

    final candidates = <String>[];
    void addCandidate(String url) {
      if (url.isNotEmpty && !candidates.contains(url)) {
        candidates.add(url);
      }
    }

    // Prefer an already-resolved IPv4 (either saved or from matching NSD record)
    // before .local because Android's system DNS often skips .local lookups.
    if (trimmedBase.isNotEmpty && !baseHost.endsWith('.local')) {
      addCandidate(trimmedBase);
    }
    if (discoveredUrl != null) {
      addCandidate(discoveredUrl);
    }
    addCandidate(trimmedBase);
    if (cleanHost.isNotEmpty && baseHost != cleanHost) {
      addCandidate('http://$cleanHost');
    }

    final client = _ensurePairedClient();
    PairedApiException? lastPairedErr;
    Object? lastErr;
    var fatal = false;

    for (final candidate in candidates) {
      try {
        return await _tryConnectPairedCandidate(
          client: client,
          candidate: candidate,
          boardId: boardId,
          keyId: keyId,
          pairKeyHex: pairKeyHex,
          cleanHost: cleanHost,
          fallbackName: fallbackName,
          fallbackVersion: fallbackVersion,
          mac: mac,
        );
      } on PairedApiException catch (e) {
        lastPairedErr = e;
        if (_isFatalPairedError(e)) {
          fatal = true;
          break;
        }
      } catch (e) {
        lastErr = e;
      }
    }

    // If direct hostname resolution failed (common on Android right after leaving
    // the setup hotspot), run a fresh _ryvo._tcp NSD lookup for this exact hostname.
    if (!fatal && !_disposed && cleanHost.isNotEmpty && discoveredUrl == null) {
      final nsdUrl = await _waitForDiscoveredUrlForHost(
        cleanHost,
        discoveryResolveTimeout,
      );
      if (nsdUrl != null && !candidates.contains(nsdUrl)) {
        candidates.add(nsdUrl);
        try {
          return await _tryConnectPairedCandidate(
            client: client,
            candidate: nsdUrl,
            boardId: boardId,
            keyId: keyId,
            pairKeyHex: pairKeyHex,
            cleanHost: cleanHost,
            fallbackName: fallbackName,
            fallbackVersion: fallbackVersion,
            mac: mac,
          );
        } on PairedApiException catch (e) {
          lastPairedErr = e;
          if (_isFatalPairedError(e)) fatal = true;
        } catch (e) {
          lastErr = e;
        }
      }
    }

    // Final fallback when both .local DNS and multicast NSD are blocked on the
    // phone/router: probe local RFC1918 /24 port-80 hosts and trust strictly the
    // board that passes cryptographic board_id + board_proof verification.
    if (!fatal &&
        !_disposed &&
        cleanHost.isNotEmpty &&
        (lanProbe != null || Platform.isAndroid)) {
      final probed = lanProbe != null
          ? await lanProbe!()
          : await _defaultLanPort80Probe();
      final probeDeadline = DateTime.now().add(const Duration(seconds: 8));
      for (final probeUrl in probed) {
        if (!DateTime.now().isBefore(probeDeadline) || _disposed) break;
        if (candidates.contains(probeUrl)) continue;
        final probeUri = Uri.tryParse(probeUrl);
        if (probeUri == null || !LocalHttpPolicy.isLocalHost(probeUri.host)) {
          continue;
        }
        candidates.add(probeUrl);
        try {
          return await _tryConnectPairedCandidate(
            client: client,
            candidate: probeUrl,
            boardId: boardId,
            keyId: keyId,
            pairKeyHex: pairKeyHex,
            cleanHost: cleanHost,
            fallbackName: fallbackName,
            fallbackVersion: fallbackVersion,
            mac: mac,
          );
        } on PairedApiException catch (e) {
          // Skip non-Ryvo LAN web servers (HTML, redirects, 404/405) and other boards.
          // Do not abort on unknown_key either, in case an unpaired Ryvo sits at a lower IP.
          if (e.code == 'bad_board_proof' || e.code == 'incompatible_version') {
            lastPairedErr = e;
            fatal = true;
            break;
          }
          if (e.statusCode == 401 && e.code == 'unknown_key') {
            lastPairedErr = e;
          }
          continue;
        } catch (e) {
          lastErr ??= e;
        }
      }
    }

    if (fatal || !preserveNodeOnTransientError) {
      _node = null;
      client.clearSession();
    }
    _authError = lastPairedErr?.message ??
        (lastErr != null
            ? 'Could not reach your paired Ryvo board on this Wi-Fi (${_shortError(lastErr)}).'
            : 'Could not verify your paired Ryvo board.');
    return (ok: false, hostname: null, apSsid: null);
  }

  Future<void> startDiscovery() async {
    if (_disposed) return;
    _discoveryEpoch++;
    _discoveryError = null;
    _scanning = true;
    _emit();
    await discovery.start();
  }

  Future<void> stopDiscovery() async {
    if (!_scanning) return;
    _discoveryEpoch++;
    _scanning = false;
    await discovery.stop();
    _emit();
  }

  Future<bool> signIn({
    required String baseUrl,
    required String username,
    required String password,
    String? deviceName,
    String? mac,
  }) async {
    if (_signingIn || _disposed) return false;
    _signingIn = true;
    _authError = null;
    _emit();

    try {
      final info = await api.verifyLogin(
        baseUrl: baseUrl,
        username: username,
        password: password,
        fallbackDeviceName: deviceName ?? _savedDeviceName,
        mac: mac,
      );
      if (_disposed) return false;

      final cleanUser = username.trim();
      await secrets.writePassword(password);
      await secrets.deletePairKeyHex();
      await prefs.clearPairingMeta();
      await prefs.saveConnectionMeta(
        baseUrl: info.baseUrl,
        username: cleanUser,
        deviceName: info.deviceName,
        projectVersion: info.projectVersion,
        mac: info.mac,
      );
      if (_disposed) return false;

      _pairedMode = false;
      _pairBoardId = null;
      _pairKeyId = null;
      _pairHostname = null;
      _pairApSsid = null;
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
      _emit();
    }
  }

  /// Re-verifies the active session against the board without faking success.
  Future<bool> reverifySession() async {
    if (_signingIn || _disposed) return false;
    final current = _node;
    if (current == null) return false;
    if (_pairedMode) {
      final boardId = _pairBoardId;
      final keyId = _pairKeyId;
      _signingIn = true;
      _authError = null;
      _emit();
      try {
        final pairKeyHex = await secrets.readPairKeyHex();
        if (_disposed || boardId == null || keyId == null || pairKeyHex == null) {
          return false;
        }
        final conn = await _connectPairedWithFallback(
          baseUrl: current.baseUrl,
          boardId: boardId,
          keyId: keyId,
          pairKeyHex: pairKeyHex,
          boardHostname: _pairHostname,
          fallbackName: current.deviceName,
          fallbackVersion: current.projectVersion,
          mac: current.mac,
          preserveNodeOnTransientError: true,
        );
        if (_disposed) return false;
        if (conn.ok && _node != null) {
          final info = _node!;
          final savedHost = conn.hostname ?? _pairHostname;
          final savedAp = conn.apSsid ?? _pairApSsid;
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
          _pairHostname = savedHost;
          _pairApSsid = savedAp;
        }
        return conn.ok;
      } finally {
        _signingIn = false;
        _emit();
      }
    }
    final pass = _sessionPassword;
    if (pass == null) return false;
    _signingIn = true;
    _authError = null;
    _emit();

    try {
      final info = await api.verifyLogin(
        baseUrl: current.baseUrl,
        username: _savedUsername,
        password: pass,
        fallbackDeviceName: current.deviceName,
        mac: current.mac,
      );
      if (_disposed) return false;
      _node = info;
      _savedUrl = info.baseUrl;
      _savedDeviceName = info.deviceName;
      _lastVerifiedAt = DateTime.now();
      await prefs.saveConnectionMeta(
        baseUrl: info.baseUrl,
        username: _savedUsername,
        deviceName: info.deviceName,
        projectVersion: info.projectVersion,
        mac: info.mac,
      );
      return true;
    } on RyvoApiException catch (e) {
      _authError = e.message;
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        await signOut();
      }
      return false;
    } finally {
      _signingIn = false;
      _emit();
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
    _emit();
    if (!_disposed) {
      await startDiscovery();
    }
  }

  Future<void> cycleTheme(BuildContext context) async {
    final isDark = _effectiveIsDark(context);
    await setThemeMode(isDark ? ThemeMode.light : ThemeMode.dark);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    await prefs.setThemeMode(mode);
    _emit();
  }

  bool _effectiveIsDark(BuildContext context) {
    if (_themeMode == ThemeMode.dark) return true;
    if (_themeMode == ThemeMode.light) return false;
    return MediaQuery.platformBrightnessOf(context) == Brightness.dark;
  }

  @override
  void dispose() {
    _disposed = true;
    _sessionPassword = null;
    unawaited(_devicesSub?.cancel());
    unawaited(_errorsSub?.cancel());
    discovery.dispose();
    _ownedPairedClient?.close();
    api.close();
    super.dispose();
  }
}
