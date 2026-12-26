import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';

/// Holds app theme, discovery results, saved connection metadata, and session state.
class RyvoSessionController extends ChangeNotifier {
  RyvoSessionController({
    required this.prefs,
    required this.secrets,
    required this.api,
    required this.discovery,
  }) {
    _themeMode = prefs.getThemeMode();
    _savedUrl = prefs.getDeviceUrl() ?? 'http://${RyvoConstants.defaultHostname}';
    _savedUsername = prefs.getUsername() ?? 'ryvo';
    _savedDeviceName = prefs.getDeviceName();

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
  String? _sessionPassword; // In-memory only for active verified session.
  DateTime? _lastVerifiedAt;

  ThemeMode get themeMode => _themeMode;
  bool get booting => _booting;
  bool get signingIn => _signingIn;
  bool get scanning => _scanning;
  bool get isAuthenticated => _node != null;
  String? get authError => _authError;
  String? get discoveryError => _discoveryError;
  List<DiscoveredDevice> get discovered => _discovered;
  VerifiedNodeInfo? get node => _node;
  String get savedUrl => _savedUrl;
  String get savedUsername => _savedUsername;
  String? get sessionPassword => _sessionPassword;
  DateTime? get lastVerifiedAt => _lastVerifiedAt;

  /// Checks saved Keystore credentials on launch and verifies them against the board.
  /// Never enters the main screen before the board confirms HTTP 200 + Relay 1 JSON.
  Future<void> boot() async {
    _booting = true;
    notifyListeners();

    final savedBaseUrl = prefs.getDeviceUrl();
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
    final pass = _sessionPassword;
    if (current == null || pass == null) return false;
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
    await secrets.deletePassword();
    if (forgetDevice) {
      await prefs.clearConnectionMeta();
      _savedUrl = 'http://${RyvoConstants.defaultHostname}';
      _savedUsername = 'ryvo';
      _savedDeviceName = null;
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
    api.close();
    super.dispose();
  }
}
