import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Non-secret local preferences only. Passwords and API keys MUST go in SecretStore.
class RyvoPrefs {
  RyvoPrefs(this._prefs);

  static const String _kTheme = 'ryvo_theme_mode';
  static const String _kDeviceUrl = 'ryvo_device_url';
  static const String _kDeviceName = 'ryvo_device_name';
  static const String _kUsername = 'ryvo_web_username';
  static const String _kProjectVersion = 'ryvo_project_version';
  static const String _kDeviceMac = 'ryvo_device_mac';
  static const String _kDataSourcesPrefs = 'ryvo_data_sources_prefs';
  static const String _kWeatherCache = 'ryvo_weather_cache';
  static const String _kJuneMemories = 'ryvo_june_memories';
  static const String _kJuneMemoriesBackup = 'ryvo_june_memories_v1_backup';
  static const String _kJuneMemoriesScopePrefix = 'ryvo_june_memories_scope_';
  static const String _kJuneHistory = 'ryvo_june_history';
  static const String _kVoicePrefs = 'ryvo_voice_prefs';
  static const String _kGeminiModel = 'ryvo_gemini_model';
  static const String _kOfflineVoicePrefs = 'ryvo_offline_voice_prefs';
  static const String _kPairBoardId = 'ryvo_pair_board_id';
  static const String _kPairKeyId = 'ryvo_pair_key_id';
  static const String _kPairMode = 'ryvo_pair_mode';
  static const String _kPairHostname = 'ryvo_pair_hostname';
  static const String _kPairApSsid = 'ryvo_pair_ap_ssid';
  static const String _kOnboardingNamingPending = 'ryvo_onboarding_naming_pending';

  final SharedPreferences _prefs;

  static Future<RyvoPrefs> load() async {
    final prefs = await SharedPreferences.getInstance();
    return RyvoPrefs(prefs);
  }

  ThemeMode getThemeMode() {
    switch (_prefs.getString(_kTheme)) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final value = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    await _prefs.setString(_kTheme, value);
  }

  String? getDeviceUrl() => _prefs.getString(_kDeviceUrl);
  String? getDeviceName() => _prefs.getString(_kDeviceName);
  String? getUsername() => _prefs.getString(_kUsername);
  String? getProjectVersion() => _prefs.getString(_kProjectVersion);
  String? getDeviceMac() => _prefs.getString(_kDeviceMac);

  Future<void> saveConnectionMeta({
    required String baseUrl,
    required String username,
    required String deviceName,
    String? projectVersion,
    String? mac,
  }) async {
    await _prefs.setString(_kDeviceUrl, baseUrl);
    await _prefs.setString(_kUsername, username);
    await _prefs.setString(_kDeviceName, deviceName);
    if (projectVersion != null && projectVersion.isNotEmpty) {
      await _prefs.setString(_kProjectVersion, projectVersion);
    } else {
      await _prefs.remove(_kProjectVersion);
    }
    if (mac != null && mac.isNotEmpty) {
      await _prefs.setString(_kDeviceMac, mac);
    } else {
      await _prefs.remove(_kDeviceMac);
    }
  }

  Future<void> clearConnectionMeta() async {
    await _prefs.remove(_kDeviceUrl);
    await _prefs.remove(_kUsername);
    await _prefs.remove(_kDeviceName);
    await _prefs.remove(_kProjectVersion);
    await _prefs.remove(_kDeviceMac);
  }

  String? getDataSourcesPrefsJson() => _prefs.getString(_kDataSourcesPrefs);

  Future<void> setDataSourcesPrefsJson(String value) async {
    await _prefs.setString(_kDataSourcesPrefs, value);
  }

  String? getWeatherCacheJson() => _prefs.getString(_kWeatherCache);

  Future<void> setWeatherCacheJson(String? value) async {
    if (value == null) {
      await _prefs.remove(_kWeatherCache);
    } else {
      await _prefs.setString(_kWeatherCache, value);
    }
  }

  String? getJuneMemoriesJson() => _prefs.getString(_kJuneMemories);

  Future<void> setJuneMemoriesJson(String? value) async {
    if (value == null) {
      await _prefs.remove(_kJuneMemories);
    } else {
      await _prefs.setString(_kJuneMemories, value);
    }
  }

  /// Preserves the raw V1.0 memories payload during migration so original
  /// user data is never lost if a migration needs inspection or recovery.
  String? getJuneMemoriesBackupJson() => _prefs.getString(_kJuneMemoriesBackup);

  Future<void> setJuneMemoriesBackupJson(String? value) async {
    if (value == null) {
      await _prefs.remove(_kJuneMemoriesBackup);
    } else {
      await _prefs.setString(_kJuneMemoriesBackup, value);
    }
  }

  /// Reads persisted memories for an identity scope.
  /// Only `'principal'` and `'authorized:<id>'` are persisted; guest and
  /// unrecognized scopes always return null so ephemeral data never touches
  /// disk or reads principal storage.
  String? getJuneScopedMemoriesJson(String scope) {
    if (scope == 'principal') return getJuneMemoriesJson();
    final key = _authorizedScopeKey(scope);
    if (key == null) return null;
    return _prefs.getString(key);
  }

  /// Writes persisted memories for an identity scope.
  /// Only `'principal'` and `'authorized:<id>'` are persisted; guest and
  /// unrecognized scopes are hard no-ops.
  Future<void> setJuneScopedMemoriesJson(String scope, String? value) async {
    if (scope == 'principal') {
      await setJuneMemoriesJson(value);
      return;
    }
    final key = _authorizedScopeKey(scope);
    if (key == null) return;
    if (value == null) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, value);
    }
  }

  static String? _authorizedScopeKey(String scope) {
    if (!scope.startsWith('authorized:')) return null;
    final rawId = scope.substring('authorized:'.length).trim();
    if (rawId.isEmpty) return null;
    final safe = rawId
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]'), '_');
    if (safe.isEmpty) return null;
    return '$_kJuneMemoriesScopePrefix$safe';
  }

  String? getJuneHistoryJson() => _prefs.getString(_kJuneHistory);

  Future<void> setJuneHistoryJson(String? value) async {
    if (value == null) {
      await _prefs.remove(_kJuneHistory);
    } else {
      await _prefs.setString(_kJuneHistory, value);
    }
  }

  String? getVoicePrefsJson() => _prefs.getString(_kVoicePrefs);

  Future<void> setVoicePrefsJson(String value) async {
    await _prefs.setString(_kVoicePrefs, value);
  }

  String? getGeminiModel() => _prefs.getString(_kGeminiModel);

  Future<void> setGeminiModel(String value) async {
    await _prefs.setString(_kGeminiModel, value);
  }

  String? getOfflineVoicePrefsJson() => _prefs.getString(_kOfflineVoicePrefs);

  Future<void> setOfflineVoicePrefsJson(String value) async {
    await _prefs.setString(_kOfflineVoicePrefs, value);
  }

  String? getPairBoardId() => _prefs.getString(_kPairBoardId);
  int? getPairKeyId() => _prefs.getInt(_kPairKeyId);
  bool getIsPairedMode() => _prefs.getBool(_kPairMode) ?? false;
  String? getPairHostname() => _prefs.getString(_kPairHostname);
  String? getPairApSsid() => _prefs.getString(_kPairApSsid);
  bool isOnboardingNamingPending() =>
      _prefs.getBool(_kOnboardingNamingPending) ?? false;

  Future<void> setOnboardingNamingPending(bool pending) async {
    if (pending) {
      await _prefs.setBool(_kOnboardingNamingPending, true);
    } else {
      await _prefs.remove(_kOnboardingNamingPending);
    }
  }

  Future<void> savePairingMeta({
    required String baseUrl,
    required String deviceName,
    required String boardId,
    required int keyId,
    String? projectVersion,
    String? mac,
    String? hostname,
    String? apSsid,
  }) async {
    await _prefs.setString(_kDeviceUrl, baseUrl);
    await _prefs.setString(_kDeviceName, deviceName);
    await _prefs.setString(_kPairBoardId, boardId);
    await _prefs.setInt(_kPairKeyId, keyId);
    await _prefs.setBool(_kPairMode, true);
    if (hostname != null && hostname.isNotEmpty) {
      await _prefs.setString(_kPairHostname, hostname);
    }
    if (apSsid != null && apSsid.isNotEmpty) {
      await _prefs.setString(_kPairApSsid, apSsid);
    }
    if (projectVersion != null && projectVersion.isNotEmpty) {
      await _prefs.setString(_kProjectVersion, projectVersion);
    } else {
      await _prefs.remove(_kProjectVersion);
    }
    if (mac != null && mac.isNotEmpty) {
      await _prefs.setString(_kDeviceMac, mac);
    } else {
      await _prefs.remove(_kDeviceMac);
    }
  }

  Future<void> clearPairingMeta() async {
    await _prefs.remove(_kPairBoardId);
    await _prefs.remove(_kPairKeyId);
    await _prefs.remove(_kPairMode);
    await _prefs.remove(_kPairHostname);
    await _prefs.remove(_kPairApSsid);
    await _prefs.remove(_kOnboardingNamingPending);
  }
}
