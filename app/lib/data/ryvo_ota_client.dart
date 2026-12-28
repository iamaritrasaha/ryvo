import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/local_http_policy.dart';
import 'package:ryvo/core/ryvo_compat.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';

class PickedFirmwareFile {
  const PickedFirmwareFile({
    required this.name,
    required this.sizeBytes,
    required this.path,
  });

  final String name;
  final int sizeBytes;
  final String path;
}

abstract class FirmwareFilePicker {
  Future<PickedFirmwareFile?> pickBinFile();
  Future<void> cleanup(PickedFirmwareFile file);
}

/// Zero-permission Android `ACTION_OPEN_DOCUMENT` picker copying the selected
/// `.bin` into app cacheDir (avoids Android's 1 MB Binder limit for 1.1+ MB images).
class AndroidFirmwareFilePicker implements FirmwareFilePicker {
  AndroidFirmwareFilePicker({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName);

  static const String _channelName = 'com.iamaritrasaha.ryvo/file_picker';
  final MethodChannel _channel;

  @override
  Future<PickedFirmwareFile?> pickBinFile() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('pickBin');
      if (res == null) return null;
      final path = res['path'] as String? ?? '';
      final name = res['name'] as String? ?? 'firmware.bin';
      final size = (res['size'] as num?)?.toInt() ?? 0;
      if (path.isEmpty) return null;
      return PickedFirmwareFile(name: name, sizeBytes: size, path: path);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<void> cleanup(PickedFirmwareFile file) async {
    try {
      final f = File(file.path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}

class OtaStatusInfo {
  const OtaStatusInfo({
    required this.state,
    this.currentVersion = '',
    this.latestVersion = '',
    this.title = '',
    this.summary = '',
    this.releaseUrl = '',
  });

  final String state; // UNKNOWN | NO UPDATE | UPDATE AVAILABLE | INSTALLING
  final String currentVersion;
  final String latestVersion;
  final String title;
  final String summary;
  final String releaseUrl;

  factory OtaStatusInfo.fromJson(Map<String, dynamic> j) => OtaStatusInfo(
    state: j['state'] is String ? (j['state'] as String).trim() : 'UNKNOWN',
    currentVersion: j['current_version'] is String
        ? (j['current_version'] as String).trim()
        : '',
    latestVersion: j['value'] is String ? (j['value'] as String).trim() : '',
    title: j['title'] is String ? (j['title'] as String).trim() : '',
    summary: j['summary'] is String ? (j['summary'] as String).trim() : '',
    releaseUrl: safeUrl(j['release_url'] as String?),
  );

  static String safeUrl(String? raw) {
    final s = (raw ?? '').trim();
    return RegExp(r'^https?://', caseSensitive: false).hasMatch(s) ? s : '';
  }
}

class OtaAuxInfo {
  const OtaAuxInfo({this.progressPct, this.statusText = ''});

  final double? progressPct;
  final String statusText;
}

class OtaStepItem {
  const OtaStepItem({
    required this.label,
    required this.state, // pending | active | done | warn | fail
    required this.detail,
  });

  final String label;
  final String state;
  final String detail;
}

class OtaUploadResult {
  const OtaUploadResult({
    required this.statusCode,
    required this.body,
    required this.succeeded,
    required this.explicitFail,
  });

  final int statusCode;
  final String body;
  final bool succeeded;
  final bool explicitFail;
}

/// Exact contract mirror of `firmware/web/src/ryvo_app/55_update_ui.js`.
abstract final class RyvoOtaMeta {
  static const String stateUnknown = 'UNKNOWN';
  static const String stateNoUpdate = 'NO UPDATE';
  static const String stateAvailable = 'UPDATE AVAILABLE';
  static const String stateInstalling = 'INSTALLING';

  static const String statusPath = '/update/Firmware%20Update?detail=all';
  static const String checkPath = '/button/Check%20for%20Updates/press';
  static const String installPath = '/update/Firmware%20Update/install';
  static const String progressPath = '/sensor/Update%20Download%20Progress';
  static const String statusTextPath = '/text_sensor/Update%20Status';
  static const String uploadPath = '/update';

  // Exact ESPHome ota_http_request.h / ota_backend.h numeric error codes.
  static const Map<int, String> errorHints = <int, String>{
    16: 'Invalid or missing MD5 checksum.',
    17: 'Invalid firmware download URL.',
    18: 'Connection error while downloading firmware.',
    128: 'Invalid firmware image header.',
    129: 'Could not prepare flash partition for update.',
    130: 'OTA authentication rejected.',
    131: 'Failed writing firmware data to flash.',
    132: 'Failed finalizing the update on device.',
    133: 'Invalid bootstrapping state.',
    134: 'Current flash configuration mismatch.',
    135: 'New firmware flash configuration mismatch.',
    136: 'Not enough flash space.',
    137: 'Not enough flash space on ESP32.',
    138: 'No OTA update partition found.',
    139: 'MD5 checksum mismatch.',
    140: 'Not enough flash space.',
    141: 'Invalid firmware signature.',
    142: 'Unsupported OTA image type.',
    143: 'Partition table verification failed.',
    144: 'Partition table update failed.',
    145: 'Bootloader verification failed.',
    146: 'Bootloader update failed.',
    255: 'Unknown OTA error.',
  };

  static ({String raw, String hint})? parseDeviceError(String? raw) {
    final text = (raw ?? '').trim();
    if (text.isEmpty) return null;
    if (text == 'Aborted') {
      return (
        raw: text,
        hint: 'The device reported that the update was aborted.',
      );
    }
    final m = RegExp(r'^Error\s+(\d+)$').firstMatch(text);
    if (m != null) {
      final code = int.tryParse(m.group(1)!) ?? -1;
      return (raw: text, hint: errorHints[code] ?? '');
    }
    return null;
  }

  static String formatBytes(int bytes) {
    if (bytes < 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}

class RyvoOtaClient {
  RyvoOtaClient({http.Client? httpClient})
    : _client = httpClient ?? http.Client(),
      _ownsClient = httpClient == null;

  final http.Client _client;
  final bool _ownsClient;

  Future<OtaStatusInfo> fetchStatus({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    final origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    final req = http.Request('GET', origin.resolve(RyvoOtaMeta.statusPath))
      ..followRedirects = false
      ..headers['Authorization'] = _basic(username, password);
    final streamed = await _client.send(req).timeout(const Duration(seconds: 6));
    final body = await streamed.stream
        .bytesToString()
        .timeout(const Duration(seconds: 6));
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw HttpException('HTTP ${streamed.statusCode}');
    }
    return OtaStatusInfo.fromJson(jsonDecode(body) as Map<String, dynamic>);
  }

  Future<OtaAuxInfo> fetchAux({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    double? pct;
    String statusText = '';
    final origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    await Future.wait(<Future<void>>[
      () async {
        try {
          final req = http.Request('GET', origin.resolve(RyvoOtaMeta.progressPath))
            ..followRedirects = false
            ..headers['Authorization'] = _basic(username, password);
          final r = await _client.send(req).timeout(const Duration(seconds: 4));
          final j = jsonDecode(await r.stream.bytesToString());
          if (j is Map && j['value'] is num && (j['value'] as num).isFinite) {
            pct = (j['value'] as num).toDouble();
          }
        } catch (_) {}
      }(),
      () async {
        try {
          final req = http.Request('GET', origin.resolve(RyvoOtaMeta.statusTextPath))
            ..followRedirects = false
            ..headers['Authorization'] = _basic(username, password);
          final r = await _client.send(req).timeout(const Duration(seconds: 4));
          final j = jsonDecode(await r.stream.bytesToString());
          if (j is Map && j['value'] != null) {
            statusText = '${j['value']}';
          }
        } catch (_) {}
      }(),
    ]);
    return OtaAuxInfo(progressPct: pct, statusText: statusText);
  }

  Future<void> triggerCheck({
    required String baseUrl,
    required String username,
    required String password,
  }) => _postEmpty(baseUrl, RyvoOtaMeta.checkPath, username, password);

  Future<void> triggerInstall({
    required String baseUrl,
    required String username,
    required String password,
  }) => _postEmpty(baseUrl, RyvoOtaMeta.installPath, username, password);

  Future<void> _postEmpty(
    String baseUrl,
    String path,
    String username,
    String password,
  ) async {
    final origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    final req = http.Request('POST', origin.resolve(path))
      ..followRedirects = false
      ..headers['Authorization'] = _basic(username, password)
      ..headers['Content-Length'] = '0';
    final streamed = await _client.send(req).timeout(const Duration(seconds: 8));
    await streamed.stream.drain<void>();
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw HttpException('HTTP ${streamed.statusCode}');
    }
  }

  /// Streams a multipart `.bin` upload to `POST /update` with live progress.
  /// Enforces `LocalHttpPolicy` and `followRedirects: false`.
  Future<OtaUploadResult> uploadBinFile({
    required String baseUrl,
    required String username,
    required String password,
    required PickedFirmwareFile file,
    required void Function(int sent, int total) onProgress,
  }) async {
    final origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
    final uri = origin.resolve(RyvoOtaMeta.uploadPath);
    final boundary = '----RyvoOta${DateTime.now().microsecondsSinceEpoch}';
    final safeName = file.name.replaceAll(RegExp(r'["\r\n]'), '_');
    final headBytes = utf8.encode(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="file"; filename="$safeName"\r\n'
      'Content-Type: application/octet-stream\r\n\r\n',
    );
    final tailBytes = utf8.encode('\r\n--$boundary--\r\n');
    final ioFile = File(file.path);
    final fileLen = await ioFile.length();
    final totalLen = headBytes.length + fileLen + tailBytes.length;

    final httpClient = HttpClient();
    try {
      final req = await httpClient.postUrl(uri);
      req.followRedirects = false;
      req.headers.set('Authorization', _basic(username, password));
      req.headers.set(
        'Content-Type',
        'multipart/form-data; boundary=$boundary',
      );
      req.contentLength = totalLen;

      req.add(headBytes);
      var sent = 0;
      await for (final chunk in ioFile.openRead()) {
        req.add(chunk);
        sent += chunk.length;
        onProgress(sent, fileLen);
      }
      req.add(tailBytes);

      final res = await req.close().timeout(const Duration(seconds: 60));
      final body = (await res.transform(utf8.decoder).join()).trim();
      final explicitFail = RegExp(r'Update Failed', caseSensitive: false).hasMatch(body);
      final succeeded =
          res.statusCode == 200 &&
          RegExp(r'Update Successful', caseSensitive: false).hasMatch(body);
      return OtaUploadResult(
        statusCode: res.statusCode,
        body: body,
        succeeded: succeeded,
        explicitFail: explicitFail,
      );
    } finally {
      httpClient.close(force: true);
    }
  }

  static String _basic(String user, String pass) =>
      'Basic ${base64Encode(utf8.encode('$user:$pass'))}';

  void close() {
    if (_ownsClient) _client.close();
  }
}

enum OtaPhase {
  idle,
  checking,
  upToDate,
  available,
  installing,
  confirming,
  updated,
  unconfirmed,
  rolledBack,
  failed,
}

typedef UploadInvoker = Future<OtaUploadResult> Function({
  required String baseUrl,
  required String username,
  required String password,
  required PickedFirmwareFile file,
  required void Function(int sent, int total) onProgress,
});

/// State machine mirroring `55_update_ui.js`: never claims `Updated` before
/// reconnecting and confirming `current_version` from `/update/Firmware%20Update?detail=all`.
class RyvoOtaController extends ChangeNotifier {
  RyvoOtaController({
    required this.session,
    RyvoOtaClient? client,
    FirmwareFilePicker? filePicker,
    this.uploadOverride,
    this.checkPollInterval = const Duration(seconds: 2),
    this.installPollInterval = const Duration(seconds: 1),
    this.reconnectPollInterval = const Duration(seconds: 2),
    this.maxCheckPolls = 15,
    this.maxInstallPolls = 600,
    this.maxReconnectPolls = 150,
    this.bootCheckUptime = const Duration(seconds: 60),
    this.bootCheckWallClock = const Duration(seconds: 75),
    this.confirmWindow = const Duration(minutes: 5),
    this.uptimeGetter,
    this.nowGetter,
    this.autoCheckCooldown = const Duration(hours: 6),
  }) : _client = client ?? RyvoOtaClient(),
       _ownsClient = client == null,
       _picker = filePicker ?? AndroidFirmwareFilePicker();

  final RyvoSessionController session;
  final RyvoOtaClient _client;
  final bool _ownsClient;
  final FirmwareFilePicker _picker;
  final UploadInvoker? uploadOverride;
  final Duration checkPollInterval;
  final Duration installPollInterval;
  final Duration reconnectPollInterval;
  final int maxCheckPolls;
  final int maxInstallPolls;
  final int maxReconnectPolls;
  final Duration bootCheckUptime;
  final Duration bootCheckWallClock;
  final Duration confirmWindow;
  final int Function()? uptimeGetter;
  final DateTime Function()? nowGetter;
  final Duration autoCheckCooldown;

  OtaPhase _phase = OtaPhase.idle;
  bool _busy = false;
  bool _showConfirm = false;
  bool _disposed = false;
  bool _bannerDismissed = false;
  DateTime? _lastAutoCheckAt;
  OtaStatusInfo? _info;
  String _badge = 'Not checked';
  String _headline = 'Check for updates';
  String _description = 'Checks automatically when connected, or tap below.';
  String _leftLabel = 'Installed';
  String _leftValue = '--';
  String _rightLabel = 'Latest';
  String _rightValue = '--';
  String _errRaw = '';
  String _errHint = '';
  double? _barPct;
  bool _barIndeterminate = false;
  bool _showBar = false;
  String _barLabel = '';
  String _barTone = ''; // '' | ok | warn | err
  List<OtaStepItem> _steps = const <OtaStepItem>[];
  PickedFirmwareFile? _selectedFile;
  String _confirmedVer = '';

  OtaPhase get phase => _phase;
  bool get busy => _busy;
  bool get showConfirm => _showConfirm;
  bool get bannerDismissed => _bannerDismissed;
  OtaStatusInfo? get info => _info;
  String get badge => _badge;
  String get headline => _headline;
  String get description => _description;
  String get leftLabel => _leftLabel;
  String get leftValue => _leftValue;
  String get rightLabel => _rightLabel;
  String get rightValue => _rightValue;
  String get errRaw => _errRaw;
  String get errHint => _errHint;
  double? get barPct => _barPct;
  bool get barIndeterminate => _barIndeterminate;
  bool get showBar => _showBar;
  String get barLabel => _barLabel;
  String get barTone => _barTone;
  List<OtaStepItem> get steps => _steps;
  PickedFirmwareFile? get selectedFile => _selectedFile;
  bool get canInstall =>
      !_busy &&
      (_phase == OtaPhase.available ||
          (_phase == OtaPhase.failed && _info?.state == RyvoOtaMeta.stateAvailable));

  String? get _baseUrl => session.node?.baseUrl;
  String get _user => session.savedUsername;
  String? get _pass => session.sessionPassword;
  bool get _usePaired =>
      session.isPairedMode && session.activePairedClient != null;
  RyvoPairedClient? get _paired =>
      _usePaired ? session.activePairedClient : null;
  bool get _hasTransport => _usePaired || (_baseUrl != null && _pass != null);

  Future<(OtaStatusInfo, OtaAuxInfo)> _fetchPairedStatusAndAux({
    bool forceNewSession = false,
  }) async {
    final p = _paired!;
    if (forceNewSession) {
      await p.ensureSession(forceNew: true);
    }
    final s = await p.getState();
    final statusText = s['upd_status'] is String
        ? (s['upd_status'] as String).trim()
        : '';
    final curVer = s['cur_ver'] is String ? (s['cur_ver'] as String).trim() : '';
    final latVer = s['lat_ver'] is String ? (s['lat_ver'] as String).trim() : '';
    final title = s['upd_title'] is String
        ? (s['upd_title'] as String).trim()
        : '';
    final summary = s['rel_summary'] is String
        ? (s['rel_summary'] as String).trim()
        : '';
    final relUrl = OtaStatusInfo.safeUrl(s['rel_url'] as String?);
    final avail = s['upd_avail'] == true;
    final pctRaw = s['upd_progress'];
    final pct = pctRaw is num && pctRaw.isFinite ? pctRaw.toDouble() : null;

    final String state;
    if (statusText == 'Downloading' || statusText == 'Installing - restarting') {
      state = RyvoOtaMeta.stateInstalling;
    } else if (avail && RyvoCompat.isNewerSemver(latVer, curVer)) {
      state = RyvoOtaMeta.stateAvailable;
    } else if (latVer.isNotEmpty &&
        curVer.isNotEmpty &&
        (latVer == curVer || !RyvoCompat.isNewerSemver(latVer, curVer))) {
      state = RyvoOtaMeta.stateNoUpdate;
    } else {
      state = RyvoOtaMeta.stateUnknown;
    }
    return (
      OtaStatusInfo(
        state: state,
        currentVersion: curVer,
        latestVersion: latVer,
        title: title,
        summary: summary,
        releaseUrl: relUrl,
      ),
      OtaAuxInfo(progressPct: pct, statusText: statusText),
    );
  }

  Future<OtaStatusInfo> _fetchStatus({bool forceNewSession = false}) async {
    if (_usePaired) {
      final (info, _) = await _fetchPairedStatusAndAux(
        forceNewSession: forceNewSession,
      );
      return info;
    }
    return _client.fetchStatus(
      baseUrl: _baseUrl!,
      username: _user,
      password: _pass!,
    );
  }

  Future<OtaAuxInfo> _fetchAux() async {
    if (_usePaired) {
      final (_, aux) = await _fetchPairedStatusAndAux();
      return aux;
    }
    return _client.fetchAux(
      baseUrl: _baseUrl!,
      username: _user,
      password: _pass!,
    );
  }

  Future<void> _triggerCheck() async {
    if (_usePaired) {
      await _paired!.sendCmd('update_check');
      return;
    }
    await _client.triggerCheck(
      baseUrl: _baseUrl!,
      username: _user,
      password: _pass!,
    );
  }

  Future<void> _triggerInstall() async {
    if (_usePaired) {
      await _paired!.sendCmd('update_install');
      return;
    }
    await _client.triggerInstall(
      baseUrl: _baseUrl!,
      username: _user,
      password: _pass!,
    );
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  void setShowConfirm(bool show) {
    _showConfirm = show;
    _emit();
  }

  void dismissUpdateBanner() {
    if (_bannerDismissed) return;
    _bannerDismissed = true;
    _emit();
  }

  /// Rate-limited automatic check when connecting in paired mode.
  /// Never blocks UI or raises loud errors when offline.
  Future<void> autoCheckIfDue() async {
    if (!_hasTransport || _busy || _disposed) return;
    final last = _lastAutoCheckAt;
    if (last != null && DateTime.now().difference(last) < autoCheckCooldown) {
      return;
    }
    _lastAutoCheckAt = DateTime.now();
    await checkForUpdates(silentOnFailure: true);
  }

  Future<void> refreshStatus() async {
    if (_busy || (_phase == OtaPhase.updated && _confirmedVer.isNotEmpty)) {
      return;
    }
    if (!_hasTransport) return;
    try {
      if (_usePaired) {
        final (info, aux) = await _fetchPairedStatusAndAux();
        _renderStatus(info, aux.statusText);
      } else {
        final info = await _fetchStatus();
        final aux = await _fetchAux();
        _renderStatus(info, aux.statusText);
      }
    } catch (_) {
      if (_phase != OtaPhase.available && _phase != OtaPhase.failed) {
        _renderStatus(const OtaStatusInfo(state: RyvoOtaMeta.stateUnknown), '');
      }
    }
  }

  void _renderStatus(OtaStatusInfo info, String lastStatusText) {
    _info = info;
    _showBar = false;
    _steps = const <OtaStepItem>[];
    _showConfirm = false;
    _errRaw = '';
    _errHint = '';
    final devErr = RyvoOtaMeta.parseDeviceError(lastStatusText);

    switch (info.state) {
      case RyvoOtaMeta.stateAvailable:
        _phase = OtaPhase.available;
        _bannerDismissed = false;
        _badge = 'Update available';
        _headline = 'Update available';
        _description = info.latestVersion.isNotEmpty
            ? '${info.title.isNotEmpty ? '${info.title} · ' : ''}Version ${info.latestVersion} is ready to install.'
            : 'A newer firmware version is ready to install.';
        _leftLabel = 'Installed';
        _leftValue = info.currentVersion.isNotEmpty ? info.currentVersion : '--';
        _rightLabel = 'Available';
        _rightValue = info.latestVersion.isNotEmpty ? info.latestVersion : '--';
        if (devErr != null) {
          _errRaw = 'Last reported status: ${devErr.raw}';
          _errHint = devErr.hint;
        }
      case RyvoOtaMeta.stateNoUpdate:
        _phase = OtaPhase.upToDate;
        _badge = 'Up to date';
        _headline = 'Up to date';
        _description =
            'Ryvo is running the latest version from the last check.';
        _leftLabel = 'Installed';
        _leftValue = info.currentVersion.isNotEmpty ? info.currentVersion : '--';
        _rightLabel = 'Latest';
        _rightValue = info.latestVersion.isNotEmpty
            ? info.latestVersion
            : _leftValue;
      case RyvoOtaMeta.stateInstalling:
        _phase = OtaPhase.installing;
        _badge = 'Installing';
        _headline = 'Update in progress';
        _description = 'Ryvo reported that an update is currently installing.';
        _leftLabel = 'Installed';
        _leftValue = info.currentVersion.isNotEmpty ? info.currentVersion : '--';
        _rightLabel = 'Target';
        _rightValue = info.latestVersion.isNotEmpty ? info.latestVersion : '--';
        _showBar = true;
        _barIndeterminate = true;
        _barPct = null;
        _barLabel = 'Waiting for device progress…';
        _barTone = '';
        _steps = _otaSteps('active', 'In progress', 'pending', 'Waiting', 'pending', 'Waiting');
      default:
        _phase = OtaPhase.idle;
        _badge = 'Not checked';
        _headline = 'Check for updates';
        _description = 'Checks automatically when connected, or tap below.';
        _leftLabel = 'Installed';
        _leftValue = info.currentVersion.isNotEmpty ? info.currentVersion : '--';
        _rightLabel = 'Latest';
        _rightValue = info.latestVersion.isNotEmpty ? info.latestVersion : '--';
        if (devErr != null) {
          _errRaw = 'Last reported status: ${devErr.raw}';
          _errHint = devErr.hint;
        }
    }
    _emit();
  }

  Future<void> checkForUpdates({bool silentOnFailure = false}) async {
    if (_busy) return;
    if (!_hasTransport) return;
    _busy = true;
    _confirmedVer = '';
    if (!silentOnFailure) {
      _phase = OtaPhase.checking;
      _badge = 'Checking…';
      _headline = 'Checking for updates…';
      _description = 'Waiting for Ryvo to read the release manifest.';
      _errRaw = '';
      _errHint = '';
      _showBar = true;
      _barIndeterminate = true;
      _barPct = null;
      _barLabel = 'Requesting manifest…';
      _barTone = '';
      _steps = const <OtaStepItem>[];
      _showConfirm = false;
      _emit();
    }

    try {
      await _triggerCheck();
      for (var i = 0; i < maxCheckPolls && !_disposed; i++) {
        await Future<void>.delayed(checkPollInterval);
        if (_disposed) return;
        try {
          if (_usePaired) {
            final (info, aux) = await _fetchPairedStatusAndAux();
            if (info.state == RyvoOtaMeta.stateAvailable ||
                info.state == RyvoOtaMeta.stateNoUpdate) {
              _renderStatus(info, aux.statusText);
              return;
            }
          } else {
            final info = await _fetchStatus();
            if (info.state == RyvoOtaMeta.stateAvailable ||
                info.state == RyvoOtaMeta.stateNoUpdate) {
              final aux = await _fetchAux();
              _renderStatus(info, aux.statusText);
              return;
            }
          }
        } catch (_) {}
      }
      if (!silentOnFailure) {
        _fail(
          badge: 'Check failed',
          title: 'Could not check for updates',
          desc: 'Ryvo did not return an updated status within 30 seconds.',
          raw: 'Check timed out',
          hint:
              'Ryvo does not report manifest-fetch error details over this API. Check internet access and try again.',
        );
      }
    } catch (e) {
      if (!silentOnFailure) {
        _fail(
          badge: 'Check failed',
          title: 'Could not check for updates',
          desc: 'The update check request could not be sent.',
          raw: '$e',
        );
      }
    } finally {
      _busy = false;
      _emit();
    }
  }

  Future<void> installUpdate() async {
    if (_busy) return;
    if (!_hasTransport) return;
    final targetVer = _info?.latestVersion ?? '';
    final prevVer = _info?.currentVersion ?? '';
    if (targetVer.isNotEmpty &&
        prevVer.isNotEmpty &&
        !RyvoCompat.isNewerSemver(targetVer, prevVer)) {
      _fail(
        badge: 'Rejected',
        title: 'Downgrade blocked',
        desc: 'Ryvo only installs firmware newer than the running version.',
        raw: 'Target $targetVer is not newer than $prevVer',
        hint: 'Wi-Fi, pairings, room names and routines were not changed.',
      );
      return;
    }
    _busy = true;
    try {
      _showConfirm = false;
      _confirmedVer = '';
      _phase = OtaPhase.installing;
      final preUptime = uptimeGetter?.call();

      _badge = 'Installing';
      _headline = 'Installing update';
      _description = 'Keep Ryvo powered while the firmware downloads.';
      _leftLabel = 'Installed';
      _leftValue = prevVer.isNotEmpty ? prevVer : '--';
      _rightLabel = 'Target';
      _rightValue = targetVer.isNotEmpty ? targetVer : '--';
      _errRaw = '';
      _errHint = '';
      _showBar = true;
      _barIndeterminate = true;
      _barPct = 0;
      _barLabel = 'Starting download…';
      _barTone = '';
      _steps = _otaSteps('active', 'Starting…', 'pending', 'Waiting', 'pending', 'Waiting');
      _emit();

      var preStatusText = '';
      double? prePct;
      try {
        final pre = await _fetchAux();
        preStatusText = pre.statusText;
        prePct = pre.progressPct;
      } catch (_) {}

      try {
        await _triggerInstall();
      } catch (e) {
        _busy = false;
        _fail(
          title: 'Could not start update',
          desc: 'The install request did not succeed.',
          raw: '$e',
          barPct: 0,
          barLabel: 'Install request failed',
          steps: _otaSteps('fail', 'Request failed', 'pending', 'Not started', 'pending', 'Not reached'),
        );
        return;
      }

      var sawActivity = false;
      double? lastPct;
      var quiet = 0;
      var restarting = false;
      var sawDisconnect = false;
      var deviceText = '';
      DateTime? rebootStartedAt;

      for (var i = 0; i < maxInstallPolls && !_disposed; i++) {
        await Future<void>.delayed(installPollInterval);
        if (_disposed) return;
        try {
          final aux = await _fetchAux();
          final isStalePreErr =
              !sawActivity &&
              preStatusText.isNotEmpty &&
              aux.statusText == preStatusText &&
              RyvoOtaMeta.parseDeviceError(aux.statusText) != null;
          final isStalePrePct =
              isStalePreErr && aux.progressPct != null && aux.progressPct == prePct;
          final hasPct = aux.progressPct != null && !isStalePrePct;
          final errInfo = !isStalePreErr
              ? RyvoOtaMeta.parseDeviceError(aux.statusText)
              : null;
          if (errInfo != null) {
            _busy = false;
            _fail(
              title: 'Update failed',
              desc: 'Ryvo reported an error while installing the update.',
              raw: 'Device reported: ${errInfo.raw}',
              hint: errInfo.hint,
              barPct: lastPct ?? 0,
              barLabel: errInfo.raw,
              steps: _otaSteps('fail', errInfo.raw, 'pending', 'Not started', 'pending', 'Not reached'),
            );
            return;
          }
          if (aux.statusText == 'Installing - restarting') {
            restarting = true;
            deviceText = aux.statusText;
            rebootStartedAt = DateTime.now();
            break;
          }
          if (aux.statusText == 'Downloading' || hasPct) {
            quiet = 0;
            sawActivity = true;
            if (hasPct) lastPct = aux.progressPct;
            _barIndeterminate = !hasPct;
            _barPct = hasPct ? aux.progressPct : null;
            _barLabel = aux.statusText.isNotEmpty
                ? aux.statusText
                : 'Downloading ${hasPct ? '${aux.progressPct!.round()}%' : '…'}';
            _steps = _otaSteps(
              'active',
              hasPct ? '${aux.progressPct!.round()}%' : 'Downloading…',
              'pending',
              'Waiting',
              'pending',
              'Waiting',
            );
            _emit();
            continue;
          }

          final st = await _fetchStatus();
          if (targetVer.isNotEmpty &&
              st.currentVersion == targetVer &&
              targetVer != prevVer) {
            // The new version is already running: confirm only once the
            // board has demonstrably stayed up past the boot check.
            final upSecs = uptimeGetter?.call() ?? 0;
            if (upSecs >= bootCheckUptime.inSeconds) {
              _info = st;
              _busy = false;
              _succeed(mode: 'ota', newVer: st.currentVersion, prevVer: prevVer);
              return;
            }
            rebootStartedAt ??= DateTime.now();
            restarting = true;
            break;
          }
          if (st.state == RyvoOtaMeta.stateInstalling) {
            quiet = 0;
            sawActivity = true;
            _emit();
            continue;
          }
          if (!sawActivity && i >= 14) {
            _busy = false;
            _fail(
              title: 'Update did not start',
              desc: 'Ryvo did not enter the installing state after the install request.',
              raw: 'Reported state: ${st.state}',
              hint: 'Check for updates again and retry.',
            );
            return;
          }
          quiet++;
          if (sawActivity && quiet > 5) {
            restarting = true;
            rebootStartedAt ??= DateTime.now();
            break;
          }
        } catch (_) {
          quiet++;
          if (sawActivity && quiet >= 2) {
            restarting = true;
            sawDisconnect = true;
            rebootStartedAt ??= DateTime.now();
            break;
          }
          if (!sawActivity && i >= 14) {
            restarting = true;
            sawDisconnect = true;
            rebootStartedAt ??= DateTime.now();
            break;
          }
        }
      }

      if (restarting) {
        await _waitForReconnectAndConfirm(
          mode: 'ota',
          targetVer: targetVer,
          prevVer: prevVer,
          preUptime: preUptime,
          preStatusText: preStatusText,
          sawDisconnect: sawDisconnect,
          deviceText: deviceText,
          rebootStartedAt: rebootStartedAt,
        );
      } else if (!_disposed) {
        _fail(
          badge: 'Timed out',
          title: 'Update timed out',
          desc: 'Stopped waiting for progress updates.',
          raw: 'Install monitor timed out',
          barPct: lastPct ?? 0,
          barLabel: 'Timed out',
          steps: _otaSteps('fail', 'Timed out', 'pending', 'Unknown', 'pending', 'Unknown'),
        );
      }
    } finally {
      _busy = false;
      _emit();
    }
  }

  Future<void> pickBinFile() async {
    if (_busy) return;
    final prev = _selectedFile;
    final picked = await _picker.pickBinFile();
    if (picked != null) {
      if (prev != null) await _picker.cleanup(prev);
      _selectedFile = picked;
      _emit();
    }
  }

  Future<void> uploadSelectedFile() async {
    final file = _selectedFile;
    if (file == null || _busy) return;
    if (!_hasTransport) return;
    _busy = true;
    _confirmedVer = '';
    _phase = OtaPhase.installing;
    var prevVer = _info?.currentVersion ?? '';
    final preUptime = uptimeGetter?.call();
    try {
      // Read the actually-running version from the board; the cached value
      // from the last check is empty whenever no check ever succeeded and
      // would make a successful install impossible to confirm.
      final live = await _fetchStatus();
      if (live.currentVersion.isNotEmpty) prevVer = live.currentVersion;
    } catch (_) {}
    final sizeText = RyvoOtaMeta.formatBytes(file.sizeBytes);

    _badge = 'Uploading';
    _headline = 'Uploading firmware';
    _description = 'Sending ${file.name} over local Wi-Fi.';
    _leftLabel = 'Installed';
    _leftValue = prevVer.isNotEmpty ? prevVer : '--';
    _rightLabel = 'Target';
    _rightValue = 'From file';
    _errRaw = '';
    _errHint = '';
    _showBar = true;
    _barIndeterminate = false;
    _barPct = 0;
    _barLabel = 'Uploading ${file.name}…';
    _barTone = '';
    _steps = _uploadSteps('active', '0%', 'pending', 'Waiting', 'pending', 'Waiting');
    _emit();

    try {
      void handleProgress(int sent, int total) {
        final pct = total > 0 ? (sent / total) * 100 : 0.0;
        _barPct = pct;
        _barLabel = 'Uploading ${pct.round()}%';
        _steps = _uploadSteps(
          'active',
          '${RyvoOtaMeta.formatBytes(sent)} / ${RyvoOtaMeta.formatBytes(total)}',
          'pending',
          'Waiting',
          'pending',
          'Waiting',
        );
        _emit();
      }

      OtaUploadResult res;
      if (_usePaired && uploadOverride == null) {
        try {
          final reply = await _paired!.uploadFirmwareBin(
            file.path,
            onProgress: handleProgress,
          );
          final ok = reply['ok'] == true;
          res = OtaUploadResult(
            statusCode: ok ? 200 : 400,
            body: ok ? 'Update Successful!' : '${reply['error'] ?? 'failed'}',
            succeeded: ok,
            explicitFail: !ok,
          );
        } on PairedApiException catch (e) {
          res = OtaUploadResult(
            statusCode: e.statusCode ?? 400,
            body: e.message,
            succeeded: false,
            explicitFail: true,
          );
        }
      } else {
        final uploader = uploadOverride ?? _client.uploadBinFile;
        res = await uploader(
          baseUrl: _baseUrl ?? '',
          username: _user,
          password: _pass ?? '',
          file: file,
          onProgress: handleProgress,
        );
      }

      if (res.succeeded) {
        _barPct = 100;
        _barTone = 'ok';
        _barLabel = 'Update Successful! Waiting for restart';
        _steps = _uploadSteps(
          'done',
          sizeText.isNotEmpty ? sizeText : '100%',
          'done',
          'Update Successful!',
          'pending',
          'Waiting',
        );
        _emit();
        await _waitForReconnectAndConfirm(
          mode: 'upload',
          targetVer: '',
          prevVer: prevVer,
          preUptime: preUptime,
          preStatusText: '',
          sawDisconnect: false,
          uploadDetail: sizeText.isNotEmpty ? sizeText : 'Sent',
          rebootStartedAt: DateTime.now(),
        );
      } else {
        // ESPHome returns HTTP 200 even with "Update Failed!".
        final rawMsg = res.explicitFail
            ? 'Device reported: ${res.body}'
            : 'HTTP ${res.statusCode}${res.body.isNotEmpty ? ': ${res.body}' : ''}';
        _fail(
          badge: 'Upload failed',
          title: 'Upload failed',
          desc: 'Ryvo rejected the firmware file and did not restart.',
          raw: rawMsg,
          hint: res.explicitFail
              ? 'No error code is returned over HTTP for manual uploads.'
              : '',
          barPct: 100,
          barLabel: res.explicitFail
              ? 'Update Failed!'
              : 'Upload rejected (HTTP ${res.statusCode})',
          steps: _uploadSteps(
            'done',
            sizeText.isNotEmpty ? sizeText : 'Sent',
            'fail',
            res.explicitFail ? 'Update Failed!' : 'HTTP ${res.statusCode}',
            'pending',
            'Not reached',
          ),
        );
      }
    } catch (_) {
      _fail(
        badge: 'Upload failed',
        title: 'Upload failed',
        desc: 'The connection dropped before Ryvo replied.',
        raw: 'Network error during upload',
        hint: "Check that your phone is still connected to Ryvo's Wi-Fi.",
        barPct: 0,
        barLabel: 'Upload failed',
        steps: _uploadSteps('fail', 'Connection error', 'pending', 'No reply', 'pending', 'Not reached'),
      );
    } finally {
      await _picker.cleanup(file);
      _selectedFile = null;
      _busy = false;
      _emit();
    }
  }

  Future<void> _waitForReconnectAndConfirm({
    required String mode,
    required String targetVer,
    required String prevVer,
    required int? preUptime,
    required String preStatusText,
    required bool sawDisconnect,
    String deviceText = '',
    String uploadDetail = 'Sent',
    DateTime? rebootStartedAt,
  }) async {
    if (!_hasTransport) return;
    final now = nowGetter ?? DateTime.now;
    final bootAt = rebootStartedAt ?? now();
    final t0 = now();
    var disconnected = sawDisconnect;
    var seenRestartedVersion = false;

    _phase = OtaPhase.confirming;
    _badge = 'Confirming…';
    _headline = 'Confirming update';
    _description =
        'Waiting for Ryvo to restart and report its version. Connection drops during the restart are expected.';
    _showBar = true;
    _barIndeterminate = true;
    _barLabel = deviceText.isNotEmpty
        ? deviceText
        : (disconnected ? 'Waiting for Ryvo to reconnect…' : 'Waiting for restart…');
    _steps = mode == 'upload'
        ? _uploadSteps('done', uploadDetail, 'done', 'Update Successful!', 'active', 'Confirming…')
        : _otaSteps('done', '100%', 'done', 'Restarted', 'active', 'Confirming…');
    _emit();

    for (var i = 0; i < maxReconnectPolls && !_disposed; i++) {
      if (now().difference(t0) > confirmWindow) break;
      await Future<void>.delayed(reconnectPollInterval);
      if (_disposed) return;
      OtaStatusInfo info;
      try {
        info = await _fetchStatus(forceNewSession: _usePaired);
      } catch (_) {
        // Requests timing out or the connection dropping while Ryvo
        // restarts are expected; keep waiting instead of failing.
        disconnected = true;
        _headline = 'Confirming update';
        _description =
            'Ryvo is restarting. Waiting for it to come back online.';
        _barLabel = 'Waiting for Ryvo to reconnect…';
        _steps = mode == 'upload'
            ? _uploadSteps('done', uploadDetail, 'done', 'Update Successful!', 'active', 'Waiting…')
            : _otaSteps('done', '100%', 'done', 'Restarted', 'active', 'Waiting…');
        _emit();
        continue;
      }
      if (info.state == RyvoOtaMeta.stateInstalling) continue;

      final reportedVer = info.currentVersion;
      final curUp = uptimeGetter?.call();
      final uptimeReset = preUptime != null && curUp != null && curUp < preUptime;
      final restarted = disconnected || uptimeReset;

      // The board never restarted but reports a fresh device error: the
      // update genuinely did not start on the device.
      if (mode == 'ota' && !restarted && !seenRestartedVersion) {
        try {
          final aux = await _fetchAux();
          final errInfo = RyvoOtaMeta.parseDeviceError(aux.statusText);
          if (errInfo != null && aux.statusText != preStatusText) {
            _fail(
              title: 'Update failed',
              desc: 'Ryvo stopped the update and stayed on the current version.',
              raw: 'Device reported: ${errInfo.raw}',
              hint: errInfo.hint,
              barPct: 0,
              barLabel: errInfo.raw,
              steps: _otaSteps('fail', errInfo.raw, 'pending', 'Not started', 'pending', 'Not reached'),
            );
            return;
          }
        } catch (_) {}
      }

      final bool rolledBack = restarted &&
          prevVer.isNotEmpty &&
          reportedVer == prevVer;
      final bool versionMatch = mode == 'ota'
          ? (targetVer.isNotEmpty && targetVer != prevVer && reportedVer == targetVer)
          : (prevVer.isNotEmpty &&
              reportedVer.isNotEmpty &&
              reportedVer != prevVer);

      if (rolledBack) {
        _info = info;
        _rolledBack(reported: reportedVer);
        return;
      }

      if (versionMatch) {
        seenRestartedVersion = true;
        final upSecs = curUp ?? 0;
        final stable = upSecs >= bootCheckUptime.inSeconds ||
            now().difference(bootAt) >= bootCheckWallClock;
        if (stable) {
          _info = info;
          _succeed(
            mode: mode,
            newVer: reportedVer,
            prevVer: prevVer,
            uploadDetail: uploadDetail,
          );
          return;
        }
        // New version is running, but it has not yet survived the board's
        // one-minute boot check; keep confirming instead of claiming success.
        _phase = OtaPhase.confirming;
        _badge = 'Confirming…';
        _headline = 'Confirming update';
        _description =
            'Ryvo is running $reportedVer. Waiting for the boot check to pass before declaring the update successful.';
        _barLabel = 'Waiting for boot check…';
        _steps = mode == 'upload'
            ? _uploadSteps('done', uploadDetail, 'done', 'Update Successful!', 'active', 'Boot check…')
            : _otaSteps('done', '100%', 'done', 'Restarted', 'active', 'Boot check…');
        _emit();
        continue;
      }
      // Transitional or unknown version while restarting: keep confirming.
    }

    // The confirm window elapsed without a confirmed outcome. This is not a
    // verdict that the update failed; it only says it could not be confirmed.
    _unconfirmedTimeout(mode: mode, uploadDetail: uploadDetail);
  }

  void _rolledBack({required String reported}) {
    _phase = OtaPhase.rolledBack;
    _badge = 'Rolled back';
    _headline = 'Update rolled back';
    _description =
        'Ryvo restarted and is running $reported again. The new firmware image did not pass the boot check, so the board kept the previous version.';
    _leftLabel = 'Installed';
    _leftValue = reported.isNotEmpty ? reported : '--';
    _rightLabel = 'Previous';
    _rightValue = reported;
    _errRaw = 'Board reports $reported after restart.';
    _errHint =
        'Pairing, Wi-Fi, switch names and routines were not changed. You can try the update again.';
    _showBar = true;
    _barIndeterminate = false;
    _barPct = 100;
    _barTone = 'err';
    _barLabel = 'Rolled back to $reported';
    _steps = _otaSteps('done', '100%', 'done', 'Restarted', 'fail', 'Rolled back');
    _emit();
  }

  void _unconfirmedTimeout({required String mode, required String uploadDetail}) {
    _phase = OtaPhase.unconfirmed;
    _badge = 'Unconfirmed';
    _headline = 'Update not confirmed yet';
    _description =
        'Ryvo did not reconnect with a confirmable version in time. The update may still have applied.';
    _errRaw = 'Confirmation window elapsed without a confirmed version.';
    _errHint =
        'If Ryvo changed IP or is still booting, refresh Settings and check the installed version.';
    _showBar = true;
    _barIndeterminate = false;
    _barPct = 100;
    _barTone = 'warn';
    _barLabel = 'Change unconfirmed';
    _steps = mode == 'upload'
        ? _uploadSteps('done', uploadDetail, 'done', 'Update Successful!', 'warn', 'Unconfirmed')
        : _otaSteps('done', '100%', 'done', 'Restarted', 'warn', 'Unconfirmed');
    _emit();
  }

  void _succeed({
    required String mode,
    required String newVer,
    required String prevVer,
    String uploadDetail = 'Sent',
  }) {
    _phase = OtaPhase.updated;
    _confirmedVer = newVer;
    _badge = 'Updated';
    _headline = 'Firmware updated';
    _description = prevVer.isNotEmpty && prevVer != newVer
        ? 'Confirmed $newVer after reconnecting (was $prevVer). All switches stayed off after restart.'
        : 'Confirmed $newVer after reconnecting. All switches stayed off after restart.';
    _leftLabel = 'Installed';
    _leftValue = newVer;
    _rightLabel = prevVer.isNotEmpty ? 'Previous' : 'Status';
    _rightValue = prevVer.isNotEmpty ? prevVer : 'Confirmed';
    _errRaw = '';
    _errHint = '';
    _showBar = true;
    _barIndeterminate = false;
    _barPct = 100;
    _barTone = 'ok';
    _barLabel = 'Confirmed $newVer';
    _steps = mode == 'upload'
        ? _uploadSteps('done', uploadDetail, 'done', 'Update Successful!', 'done', newVer)
        : _otaSteps('done', '100%', 'done', 'Reconnected', 'done', newVer);
    _emit();
  }

  void _fail({
    String badge = 'Failed',
    required String title,
    required String desc,
    String raw = '',
    String hint = '',
    double? barPct,
    String barLabel = 'Stopped',
    List<OtaStepItem>? steps,
  }) {
    _phase = OtaPhase.failed;
    _badge = badge;
    _headline = title;
    _description = desc;
    _errRaw = raw;
    _errHint = hint;
    _showConfirm = false;
    if (steps != null) {
      _steps = steps;
      _showBar = true;
      _barIndeterminate = false;
      _barPct = barPct ?? 0;
      _barTone = 'err';
      _barLabel = barLabel;
    } else {
      _showBar = false;
      _steps = const <OtaStepItem>[];
    }
    _emit();
  }

  static List<OtaStepItem> _otaSteps(
    String dlState,
    String dlDetail,
    String rstState,
    String rstDetail,
    String verState,
    String verDetail,
  ) => <OtaStepItem>[
    OtaStepItem(label: 'Download', state: dlState, detail: dlDetail),
    OtaStepItem(label: 'Restart', state: rstState, detail: rstDetail),
    OtaStepItem(label: 'Confirm version', state: verState, detail: verDetail),
  ];

  static List<OtaStepItem> _uploadSteps(
    String upState,
    String upDetail,
    String repState,
    String repDetail,
    String verState,
    String verDetail,
  ) => <OtaStepItem>[
    OtaStepItem(label: 'Upload', state: upState, detail: upDetail),
    OtaStepItem(label: 'Device reply', state: repState, detail: repDetail),
    OtaStepItem(label: 'Confirm version', state: verState, detail: verDetail),
  ];

  @override
  void dispose() {
    _disposed = true;
    final f = _selectedFile;
    if (f != null) {
      _picker.cleanup(f);
    }
    if (_ownsClient) _client.close();
    super.dispose();
  }
}
