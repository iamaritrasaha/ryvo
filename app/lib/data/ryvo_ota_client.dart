import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/local_http_policy.dart';
import 'package:ryvo/core/ryvo_compat.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';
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

/// Contract for the Ryvo release manifest (`tools/make_release.py` output)
/// and the paired upload endpoint (`firmware/modules/ryvo_pairing_api.h`).
abstract final class RyvoOtaMeta {
  static const String stateUnknown = 'UNKNOWN';
  static const String stateNoUpdate = 'NO UPDATE';
  static const String stateAvailable = 'UPDATE AVAILABLE';
  static const String stateInstalling = 'INSTALLING';

  static const String statusPath = '/update/Firmware%20Update?detail=all';
  static const String uploadPath = '/update';

  /// Must equal `update_manifest_url` in `firmware/nodes/ryvo-room1-public.yaml`.
  static const String defaultManifestUrl =
      'https://github.com/iamaritrasaha/ryvo/releases/latest/download/manifest.json';

  /// Must equal `ryvo_project_name` in `firmware/nodes/ryvo-room1-public.yaml`.
  static const String ryvoProjectName = 'ryvo.room1';

  /// Mirror of `MAX_OTA_APP_SIZE` in `tools/make_release.py` (OTA slot cap).
  static const int maxOtaAppBytes = 0x1C0000;

  /// Mirror of `MAX_MANIFEST_BODY` in `firmware/modules/ryvo_pairing_api.h`.
  static const int maxManifestBody = 16 * 1024;

  /// Friendly reasons for the exact error strings the paired
  /// `POST /ryvo/v1/update` endpoint and `ryvo_ota_meta.h` can return.
  static const Map<String, String> uploadErrorHints = <String, String>{
    'unauthorized': 'Ryvo rejected the upload session. Reopen Settings and try again.',
    'busy': 'Ryvo was already installing an update. Wait for it to finish and retry.',
    'ota_begin_failed': 'Ryvo could not open its update partition.',
    'invalid_size': 'The file size does not fit Ryvo\'s update slot.',
    'invalid_image_header': 'The file is not a valid Ryvo firmware image.',
    'missing_ryvo_metadata': 'The image is missing Ryvo\'s embedded version metadata.',
    'wrong_project': 'The image was built for a different project than this board.',
    'downgrade_rejected': 'Ryvo only accepts firmware newer than the running version.',
    'timeout': 'The upload to Ryvo stalled and timed out.',
    'write_failed': 'Ryvo could not write the update to flash.',
    'sha256_mismatch': 'Ryvo received different bytes than the app sent.',
    'ota_signature_invalid': 'Ryvo rejected the image: its signature is invalid.',
    'ota_verify_failed': 'Ryvo could not verify the image after writing it.',
    'set_boot_failed': 'Ryvo could not activate the update partition.',
  };

  static String uploadErrorHint(String? code) {
    final c = (code ?? '').trim();
    if (c.isEmpty) return '';
    return uploadErrorHints[c] ?? 'Ryvo rejected the upload ($c).';
  }

  static String formatBytes(int bytes) {
    if (bytes < 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}

/// One parsed release manifest (GitHub Releases or a local test source).
class RyvoReleaseInfo {
  const RyvoReleaseInfo({
    required this.version,
    required this.projectName,
    required this.binFileName,
    required this.binUrl,
    required this.sha256,
    this.title = '',
    this.md5 = '',
    this.summary = '',
    this.releaseUrl = '',
  });

  final String version;
  final String projectName;
  final String binFileName;
  final String binUrl;
  final String sha256;
  final String title;
  final String md5;
  final String summary;
  final String releaseUrl;
}

/// Thrown when the release manifest or the firmware download is unusable.
/// [message] is a user-facing reason suitable for the Failed box.
class RyvoReleaseException implements Exception {
  const RyvoReleaseException(this.message);

  final String message;

  @override
  String toString() => message;
}

class RyvoOtaClient {
  RyvoOtaClient({http.Client? httpClient, Uri? manifestUrl})
    : _client = httpClient ?? http.Client(),
      _ownsClient = httpClient == null,
      _manifestUrl = manifestUrl ?? Uri.parse(RyvoOtaMeta.defaultManifestUrl);

  final http.Client _client;
  final bool _ownsClient;
  final Uri _manifestUrl;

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

  /// Fetches and validates the release manifest from GitHub Releases (or the
  /// configured test source). Mirrors `extract_manifest_ota_fields` and
  /// `resolve_manifest_bin_url` in `firmware/modules/ryvo_pairing_api.h`.
  Future<RyvoReleaseInfo> fetchReleaseManifest() async {
    final uri = _manifestUrl;
    LocalHttpPolicy.validateDeviceUri(uri);
    final req = http.Request('GET', uri)..followRedirects = true;
    final streamed = await _client.send(req).timeout(const Duration(seconds: 20));
    final body = await streamed.stream
        .bytesToString()
        .timeout(const Duration(seconds: 20));
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw RyvoReleaseException(
        'The release source returned HTTP ${streamed.statusCode} for the manifest.',
      );
    }
    if (body.length >= RyvoOtaMeta.maxManifestBody) {
      throw const RyvoReleaseException('The release manifest is unexpectedly large.');
    }
    Map<String, dynamic> j;
    try {
      j = jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      throw const RyvoReleaseException('The release manifest is not valid JSON.');
    }

    final version = (j['version'] as String?)?.trim() ?? '';
    if (version.isEmpty || RyvoCompat.parseSemver(version) == null) {
      throw const RyvoReleaseException('The release manifest has no valid version.');
    }
    final project = (j['project_name'] as String?)?.trim() ?? '';
    if (project != RyvoOtaMeta.ryvoProjectName) {
      throw RyvoReleaseException(
        'The release manifest is for "$project", not "${RyvoOtaMeta.ryvoProjectName}".',
      );
    }
    if (j['signed'] != true) {
      throw const RyvoReleaseException('The release is unsigned; Ryvo would reject it.');
    }

    final builds = j['builds'];
    Map<String, dynamic>? ota;
    if (builds is List) {
      for (final b in builds) {
        if (b is Map<String, dynamic> &&
            '${b['chipFamily'] ?? ''}' == 'ESP32' &&
            b['ota'] is Map<String, dynamic>) {
          ota = b['ota'] as Map<String, dynamic>;
          break;
        }
      }
    }
    if (ota == null) {
      throw const RyvoReleaseException('The release manifest has no ESP32 firmware build.');
    }
    final path = (ota['path'] as String?)?.trim() ?? '';
    final sha = (ota['sha256'] as String?)?.trim() ?? '';
    if (path.isEmpty) {
      throw const RyvoReleaseException('The manifest lists no firmware file name.');
    }
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha)) {
      throw const RyvoReleaseException('The manifest has no valid SHA-256 for the firmware file.');
    }
    final binUrl = _resolveBinUrl(uri, path);
    if (binUrl == null) {
      throw RyvoReleaseException('The manifest firmware path "$path" is not usable.');
    }

    return RyvoReleaseInfo(
      version: version,
      projectName: project,
      binFileName: path,
      binUrl: binUrl.toString(),
      sha256: sha.toLowerCase(),
      title: (j['name'] as String?)?.trim() ?? '',
      md5: (ota['md5'] as String?)?.trim() ?? '',
      summary: (ota['summary'] as String?)?.trim() ?? '',
      releaseUrl: OtaStatusInfo.safeUrl(ota['release_url'] as String?),
    );
  }

  /// Mirrors `resolve_manifest_bin_url` in `ryvo_pairing_api.h`: relative
  /// asset names resolve against the manifest's directory; absolute paths
  /// must be HTTPS; traversal is rejected.
  static Uri? _resolveBinUrl(Uri manifestUrl, String path) {
    if (path.contains('://')) {
      if (path.startsWith('https://')) {
        return Uri.tryParse(path);
      }
      return null;
    }
    if (path.isEmpty ||
        path.startsWith('/') ||
        path.contains('..') ||
        path.contains(r'\') ||
        RegExp(r'[\x00-\x20"<>^`{}|]').hasMatch(path)) {
      return null;
    }
    final base = manifestUrl.removeFragment().replace(query: '');
    final baseStr = '$base';
    final slash = baseStr.lastIndexOf('/');
    if (slash < 0) return null;
    return Uri.tryParse('${baseStr.substring(0, slash + 1)}$path');
  }

  /// Downloads the signed `.bin` to [savePath], verifying size and SHA-256
  /// against the manifest before the file is ever offered to the board.
  Future<int> downloadReleaseBin({
    required RyvoReleaseInfo info,
    required String savePath,
    required Future<Uint8List> Function(String path) sha256File,
    void Function(int received, int? total)? onProgress,
  }) async {
    final uri = Uri.parse(info.binUrl);
    LocalHttpPolicy.validateDeviceUri(uri);
    final req = http.Request('GET', uri)..followRedirects = true;
    final streamed = await _client.send(req).timeout(const Duration(seconds: 30));
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      await streamed.stream.drain<void>();
      throw RyvoReleaseException(
        'The release source returned HTTP ${streamed.statusCode} for the firmware file.',
      );
    }
    final declared = streamed.contentLength;

    var received = 0;
    final ioSink = File(savePath).openWrite();
    try {
      await for (final chunk in streamed.stream) {
        received += chunk.length;
        if (received > RyvoOtaMeta.maxOtaAppBytes) {
          throw const RyvoReleaseException(
            'The firmware file is larger than Ryvo\'s update slot.',
          );
        }
        ioSink.add(chunk);
        onProgress?.call(received, declared);
      }
      await ioSink.flush();
      await ioSink.close();
    } catch (e) {
      try {
        await ioSink.close();
      } catch (_) {}
      _deleteQuietly(savePath);
      if (e is RyvoReleaseException) rethrow;
      throw RyvoReleaseException('The firmware download failed: $e');
    }

    if (received <= 0) {
      _deleteQuietly(savePath);
      throw const RyvoReleaseException('The firmware file downloaded empty.');
    }
    if (declared != null && received != declared) {
      _deleteQuietly(savePath);
      throw RyvoReleaseException(
        'The download is incomplete: got $received of $declared bytes.',
      );
    }

    final digest = await sha256File(savePath);
    final gotSha = RyvoPairingCrypto.toHex(digest).toLowerCase();
    if (gotSha != info.sha256) {
      _deleteQuietly(savePath);
      throw const RyvoReleaseException(
        'SHA-256 mismatch: the downloaded file does not match the release manifest.',
      );
    }
    return received;
  }

  static void _deleteQuietly(String path) {
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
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
  downloading,
  sending,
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

/// Outcome of streaming a firmware image to the board's upload endpoint.
class OtaSendOutcome {
  const OtaSendOutcome.ok()
    : succeeded = true,
      errorCode = '',
      lostReason = '';
  const OtaSendOutcome.rejected(this.errorCode) : succeeded = false, lostReason = '';
  const OtaSendOutcome.lost(this.lostReason)
    : succeeded = false,
      errorCode = '';

  final bool succeeded;
  final String errorCode; // board error code when explicitly rejected
  final String lostReason; // network error when no verdict came back
  bool get rejected => !succeeded && errorCode.isNotEmpty;
  bool get lost => !succeeded && lostReason.isNotEmpty;
}

/// App-driven firmware update state machine. The app itself fetches
/// manifest.json from GitHub Releases, downloads the signed `.bin`, verifies
/// size and SHA-256, and uploads it through the paired `/ryvo/v1/update`
/// endpoint. The board still verifies signature, project and version.
/// A lost reply after upload is never a failure by itself: the controller
/// reconnects and reads the actually running version before deciding.
class RyvoOtaController extends ChangeNotifier {
  RyvoOtaController({
    required this.session,
    RyvoOtaClient? client,
    FirmwareFilePicker? filePicker,
    this.uploadOverride,
    this.manifestUrl,
    this.fileHasher,
    this.downloadDirGetter,
    this.reconnectPollInterval = const Duration(seconds: 2),
    this.maxReconnectPolls = 150,
    this.bootCheckUptime = const Duration(seconds: 60),
    this.bootCheckWallClock = const Duration(seconds: 75),
    this.confirmWindow = const Duration(minutes: 5),
    this.uptimeGetter,
    this.nowGetter,
    this.autoCheckCooldown = const Duration(hours: 6),
  }) : _client = client ?? RyvoOtaClient(manifestUrl: manifestUrl),
       _ownsClient = client == null,
       _picker = filePicker ?? AndroidFirmwareFilePicker();

  final RyvoSessionController session;
  final RyvoOtaClient _client;
  final bool _ownsClient;
  final FirmwareFilePicker _picker;
  final UploadInvoker? uploadOverride;
  final Uri? manifestUrl;
  final Future<Uint8List> Function(String path)? fileHasher;
  final Future<String> Function()? downloadDirGetter;
  final Duration reconnectPollInterval;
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
  RyvoReleaseInfo? _release;
  String _boardVer = '';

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
      ((_phase == OtaPhase.available) ||
          (_phase == OtaPhase.failed &&
              _release != null &&
              _boardVer.isNotEmpty &&
              RyvoCompat.isNewerSemver(_release!.version, _boardVer)));

  String? get _baseUrl => session.node?.baseUrl;
  String get _user => session.savedUsername;
  String? get _pass => session.sessionPassword;
  bool get _usePaired =>
      session.isPairedMode && session.activePairedClient != null;
  RyvoPairedClient? get _paired =>
      _usePaired ? session.activePairedClient : null;
  bool get _hasTransport => _usePaired || (_baseUrl != null && _pass != null);

  /// Reads the actually running firmware version straight from the board.
  Future<String> _fetchBoardVersion({bool forceNewSession = false}) async {
    if (_usePaired) {
      final p = _paired!;
      if (forceNewSession) {
        await p.ensureSession(forceNew: true);
      }
      final s = await p.getState();
      return s['cur_ver'] is String ? (s['cur_ver'] as String).trim() : '';
    }
    final info = await _client.fetchStatus(
      baseUrl: _baseUrl!,
      username: _user,
      password: _pass!,
    );
    return info.currentVersion;
  }

  /// Streams a firmware image to the board's upload endpoint through either
  /// the paired client or the (test-only) REST transport.
  Future<OtaSendOutcome> _sendBinToBoard(
    PickedFirmwareFile file,
    void Function(int sent, int total) onProgress,
  ) async {
    try {
      if (_usePaired && uploadOverride == null) {
        try {
          final reply = await _paired!.uploadFirmwareBin(
            file.path,
            onProgress: onProgress,
          );
          if (reply['ok'] == true) return const OtaSendOutcome.ok();
          return OtaSendOutcome.rejected('${reply['error'] ?? 'failed'}');
        } on PairedApiException catch (e) {
          // Explicit board rejections carry the endpoint's error code.
          return OtaSendOutcome.rejected(e.code ?? e.message);
        }
      }
      final uploader = uploadOverride ?? _client.uploadBinFile;
      final res = await uploader(
        baseUrl: _baseUrl ?? '',
        username: _user,
        password: _pass ?? '',
        file: file,
        onProgress: onProgress,
      );
      if (res.succeeded) return const OtaSendOutcome.ok();
      return OtaSendOutcome.rejected(
        res.explicitFail ? res.body : 'HTTP ${res.statusCode}',
      );
    } catch (e) {
      // Network error or lost reply: no verdict either way.
      return OtaSendOutcome.lost('$e');
    }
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
      _boardVer = await _fetchBoardVersion();
    } catch (_) {
      // A transient failure must not clobber a known-good available/up-to-date
      // state; only clear the board version when nothing better is on screen.
      if (_phase == OtaPhase.available || _phase == OtaPhase.upToDate) {
        return;
      }
      _boardVer = '';
    }
    _renderFromState();
  }

  void _syncInfo(String ver) {
    _info = OtaStatusInfo(
      state: RyvoOtaMeta.stateNoUpdate,
      currentVersion: ver,
      latestVersion: _release?.version ?? ver,
      title: _info?.title ?? '',
      summary: _info?.summary ?? '',
      releaseUrl: _info?.releaseUrl ?? '',
    );
  }

  /// Renders the card purely from what the app knows: the board's running
  /// version (read directly) and the release manifest fetched app-side.
  /// The board's own stale update-check state is deliberately not shown.
  void _renderFromState() {
    final rel = _release;
    final board = _boardVer;
    if (rel != null && board.isNotEmpty) {
      if (RyvoCompat.isNewerSemver(rel.version, board)) {
        _info = OtaStatusInfo(
          state: RyvoOtaMeta.stateAvailable,
          currentVersion: board,
          latestVersion: rel.version,
          title: rel.title,
          summary: rel.summary,
          releaseUrl: rel.releaseUrl,
        );
        _phase = OtaPhase.available;
        _bannerDismissed = false;
        _badge = 'Update available';
        _headline = 'Update available';
        _description = rel.title.isNotEmpty
            ? '${rel.title} · Version ${rel.version} is ready to install.'
            : 'Version ${rel.version} is ready to install.';
        _leftLabel = 'Installed';
        _leftValue = board;
        _rightLabel = 'Available';
        _rightValue = rel.version;
        _showBar = false;
        _steps = const <OtaStepItem>[];
        _showConfirm = false;
        _errRaw = '';
        _errHint = '';
        _emit();
        return;
      }
      _info = OtaStatusInfo(
        state: RyvoOtaMeta.stateNoUpdate,
        currentVersion: board,
        latestVersion: rel.version,
      );
      _phase = OtaPhase.upToDate;
      _badge = 'Up to date';
      _headline = 'Up to date';
      _description =
          'Ryvo is running the latest version from the last check ($board).';
      _leftLabel = 'Installed';
      _leftValue = board;
      _rightLabel = 'Latest';
      _rightValue = rel.version.isNotEmpty ? rel.version : board;
      _showBar = false;
      _steps = const <OtaStepItem>[];
      _showConfirm = false;
      _errRaw = '';
      _errHint = '';
      _emit();
      return;
    }
    _info = OtaStatusInfo(
      state: board.isEmpty ? RyvoOtaMeta.stateUnknown : RyvoOtaMeta.stateNoUpdate,
      currentVersion: board,
    );
    _phase = OtaPhase.idle;
    _badge = 'Not checked';
    _headline = 'Check for updates';
    _description = 'Checks automatically when connected, or tap below.';
    _leftLabel = 'Installed';
    _leftValue = board.isNotEmpty ? board : '--';
    _rightLabel = 'Latest';
    _rightValue = '--';
    _showBar = false;
    _steps = const <OtaStepItem>[];
    _showConfirm = false;
    _errRaw = '';
    _errHint = '';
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
      _description = 'Reading the release manifest from GitHub.';
      _errRaw = '';
      _errHint = '';
      _showBar = true;
      _barIndeterminate = true;
      _barPct = null;
      _barLabel = 'Reading release manifest…';
      _barTone = '';
      _steps = const <OtaStepItem>[];
      _showConfirm = false;
      _emit();
    }

    try {
      try {
        _boardVer = await _fetchBoardVersion();
      } catch (e) {
        throw RyvoReleaseException(
          'Could not read the installed version from Ryvo ($e).',
        );
      }
      if (_boardVer.isEmpty) {
        throw const RyvoReleaseException(
          'Ryvo did not report its firmware version.',
        );
      }
      _release = await _client.fetchReleaseManifest();
      _renderFromState();
    } on RyvoReleaseException catch (e) {
      if (!silentOnFailure) {
        _fail(
          badge: 'Check failed',
          title: 'Could not check for updates',
          desc: 'The update check did not complete.',
          raw: e.message,
          hint: 'Check that your phone has internet access and Ryvo is reachable, then try again.',
        );
      }
    } catch (e) {
      if (!silentOnFailure) {
        _fail(
          badge: 'Check failed',
          title: 'Could not check for updates',
          desc: 'The update check did not complete.',
          raw: '$e',
          hint: 'Check that your phone has internet access and try again.',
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
    final rel = _release;
    if (rel == null) {
      _fail(
        badge: 'No update ready',
        title: 'No update ready to install',
        desc: 'Check for updates first; the app needs the release details before installing.',
        raw: 'No release info',
      );
      return;
    }
    final hasher = fileHasher;
    if (hasher == null) {
      _fail(
        title: 'Cannot verify downloads',
        desc: 'Firmware verification is unavailable in this connection mode.',
        raw: 'No SHA-256 hasher available',
      );
      return;
    }
    _busy = true;
    _confirmedVer = '';
    var prevVer = '';
    int? preUptime;
    var downloadedPath = '';
    try {
      try {
        prevVer = await _fetchBoardVersion();
      } catch (e) {
        _fail(
          title: 'Could not start the update',
          desc: 'Ryvo did not answer when its version was read.',
          raw: '$e',
          hint: 'Check that Ryvo is online and try again.',
        );
        return;
      }
      if (prevVer.isEmpty) {
        _fail(
          title: 'Could not start the update',
          desc: 'Ryvo did not report its firmware version.',
          raw: 'Empty board version',
        );
        return;
      }
      if (!RyvoCompat.isNewerSemver(rel.version, prevVer)) {
        _fail(
          badge: 'Rejected',
          title: 'Downgrade blocked',
          desc: 'Ryvo only installs firmware newer than the running version.',
          raw: 'Target ${rel.version} is not newer than $prevVer',
          hint: 'Wi-Fi, pairings, room names and routines were not changed.',
        );
        return;
      }
      preUptime = uptimeGetter?.call();
      _boardVer = prevVer;

      // ---- Stage 1: Downloading (app fetches and verifies the image) ----
      _showConfirm = false;
      _phase = OtaPhase.downloading;
      _badge = 'Downloading';
      _headline = 'Downloading firmware';
      _description =
          'Fetching version ${rel.version} from the release source and verifying it.';
      _leftLabel = 'Installed';
      _leftValue = prevVer;
      _rightLabel = 'Target';
      _rightValue = rel.version;
      _errRaw = '';
      _errHint = '';
      _showBar = true;
      _barIndeterminate = true;
      _barPct = null;
      _barLabel = 'Starting download…';
      _barTone = '';
      _steps = _appSteps(
        'active', '0%',
        'pending', 'Waiting',
        'pending', 'Waiting',
        'pending', 'Waiting',
        'pending', 'Waiting',
      );
      _emit();

      final dir = await _resolveDownloadDir();
      final safeVer = rel.version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
      downloadedPath =
          '$dir${Platform.pathSeparator}ryvo_update_$safeVer.bin';
      int sizeBytes;
      try {
        sizeBytes = await _client.downloadReleaseBin(
          info: rel,
          savePath: downloadedPath,
          sha256File: hasher,
          onProgress: (received, total) {
            if (_disposed) return;
            final hasTotal = total != null && total > 0;
            _barIndeterminate = !hasTotal;
            _barPct = hasTotal ? (received / total) * 100 : null;
            _barLabel = hasTotal
                ? 'Downloading ${RyvoOtaMeta.formatBytes(received)} / ${RyvoOtaMeta.formatBytes(total)}'
                : 'Downloading ${RyvoOtaMeta.formatBytes(received)}…';
            _steps = _appSteps(
              'active',
              hasTotal
                  ? '${(received / total * 100).round()}%'
                  : RyvoOtaMeta.formatBytes(received),
              'pending', 'Waiting',
              'pending', 'Waiting',
              'pending', 'Waiting',
              'pending', 'Waiting',
            );
            _emit();
          },
        );
      } on RyvoReleaseException catch (e) {
        _fail(
          badge: 'Download failed',
          title: 'Download failed',
          desc: 'The firmware file could not be downloaded or did not match the release manifest.',
          raw: e.message,
          hint: 'Check your internet connection and try again. Nothing was installed.',
          barPct: 0,
          barLabel: 'Download failed',
          steps: _appSteps(
            'fail', 'Failed',
            'pending', 'Not reached',
            'pending', 'Not reached',
            'pending', 'Not reached',
            'pending', 'Not reached',
          ),
        );
        return;
      } catch (e) {
        _fail(
          badge: 'Download failed',
          title: 'Download failed',
          desc: 'The firmware file could not be downloaded.',
          raw: '$e',
          hint: 'Check your internet connection and try again. Nothing was installed.',
          barPct: 0,
          barLabel: 'Download failed',
          steps: _appSteps(
            'fail', 'Failed',
            'pending', 'Not reached',
            'pending', 'Not reached',
            'pending', 'Not reached',
            'pending', 'Not reached',
          ),
        );
        return;
      }
      final sizeText = RyvoOtaMeta.formatBytes(sizeBytes);

      // ---- Stage 2: Sending to Ryvo (paired upload endpoint) ----
      final sendFile = PickedFirmwareFile(
        name: rel.binFileName,
        sizeBytes: sizeBytes,
        path: downloadedPath,
      );
      _phase = OtaPhase.sending;
      _badge = 'Sending';
      _headline = 'Sending to Ryvo';
      _description =
          'Uploading the verified image over local Wi-Fi. Ryvo checks its signature, project and version.';
      _showBar = true;
      _barIndeterminate = false;
      _barPct = 0;
      _barTone = '';
      _barLabel = 'Sending $sizeText…';
      _steps = _appSteps(
        'done', sizeText,
        'active', '0%',
        'pending', 'Waiting',
        'pending', 'Waiting',
        'pending', 'Waiting',
      );
      _emit();

      var replyDone = false;
      var sentAll = false;
      void handleProgress(int sent, int total) {
        if (_disposed || replyDone) return;
        final pct = total > 0 ? (sent / total) * 100 : 0.0;
        sentAll = sent >= total && total > 0;
        _barPct = pct;
        _barLabel = sentAll
            ? 'Verifying on Ryvo…'
            : 'Sending ${pct.round()}%';
        _steps = _appSteps(
          'done', sizeText,
          sentAll ? 'done' : 'active',
          sentAll ? '100%' : '${pct.round()}%',
          sentAll ? 'active' : 'pending',
          sentAll ? 'Verifying…' : 'Waiting',
          'pending', 'Waiting',
          'pending', 'Waiting',
        );
        if (sentAll) _phase = OtaPhase.installing;
        _emit();
      }

      final outcome = await _sendBinToBoard(sendFile, handleProgress);
      replyDone = true;

      if (outcome.succeeded) {
        // ---- Stage 3/4: Installed, board reboots (schedule_reboot(800ms)) ----
        _barPct = 100;
        _barTone = 'ok';
        _barLabel = 'Installed. Restarting Ryvo…';
        _phase = OtaPhase.installing;
        _steps = _appSteps(
          'done', sizeText,
          'done', 'Sent',
          'done', 'Verified',
          'active', 'Restarting…',
          'pending', 'Waiting',
        );
        _emit();
        await _waitForReconnectAndConfirm(
          mode: 'app',
          targetVer: rel.version,
          prevVer: prevVer,
          preUptime: preUptime,
          uploadOutcomeUnknown: false,
          downloadDetail: sizeText,
          rebootStartedAt: DateTime.now(),
        );
      } else if (outcome.rejected) {
        // The board answered: fail with its real reason.
        final hint = RyvoOtaMeta.uploadErrorHint(outcome.errorCode);
        _fail(
          badge: 'Update failed',
          title: 'Update failed',
          desc: hint.isNotEmpty
              ? hint
              : 'Ryvo rejected the firmware image and did not restart.',
          raw: 'Ryvo reported: ${outcome.errorCode}',
          hint: 'Nothing was installed; Ryvo keeps running $prevVer.',
          barPct: 100,
          barLabel: outcome.errorCode,
          steps: _appSteps(
            'done', sizeText,
            'done', 'Sent',
            'fail', outcome.errorCode,
            'pending', 'Not reached',
            'pending', 'Not reached',
          ),
        );
      } else {
        // ---- Lost reply: NOT a failure. Reconnect and read the running
        // version before deciding anything (requirement: no false failure).
        _phase = OtaPhase.confirming;
        _badge = 'Confirming…';
        _headline = 'Confirming update';
        _description =
            'The reply from Ryvo was lost during the restart. Waiting for it to come back online.';
        _showBar = true;
        _barIndeterminate = true;
        _barPct = null;
        _barTone = '';
        _barLabel = 'Waiting for Ryvo to reconnect…';
        _steps = _appSteps(
          'done', sizeText,
          sentAll ? 'done' : 'warn',
          sentAll ? 'Sent' : 'Interrupted',
          'warn', 'Reply lost',
          'active', 'Waiting…',
          'pending', 'Waiting',
        );
        _emit();
        await _waitForReconnectAndConfirm(
          mode: 'app',
          targetVer: rel.version,
          prevVer: prevVer,
          preUptime: preUptime,
          uploadOutcomeUnknown: true,
          uploadLostReason: outcome.lostReason,
          downloadDetail: sizeText,
          rebootStartedAt: DateTime.now(),
        );
      }
    } finally {
      if (downloadedPath.isNotEmpty) {
        try {
          final f = File(downloadedPath);
          if (f.existsSync()) f.deleteSync();
        } catch (_) {}
      }
      _busy = false;
      _emit();
    }
  }

  Future<String> _resolveDownloadDir() async {
    final g = downloadDirGetter;
    if (g != null) return g();
    try {
      final res = await const MethodChannel('com.iamaritrasaha.ryvo/file_picker')
          .invokeMethod<String>('getCacheDir');
      if (res != null && res.isNotEmpty) return res;
    } catch (_) {}
    return Directory.systemTemp.path;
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
    _phase = OtaPhase.sending;
    var prevVer = _info?.currentVersion ?? '';
    final preUptime = uptimeGetter?.call();
    try {
      // Read the actually-running version from the board; the cached value
      // from the last check is empty whenever no check ever succeeded and
      // would make a successful install impossible to confirm.
      final live = await _fetchBoardVersion();
      if (live.isNotEmpty) prevVer = live;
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
    _steps = _uploadSteps(
      'active', '0%',
      'pending', 'Waiting',
      'pending', 'Waiting',
      'pending', 'Waiting',
    );
    _emit();

    try {
      var replyDone = false;
      var sentAll = false;
      void handleProgress(int sent, int total) {
        if (_disposed || replyDone) return;
        final pct = total > 0 ? (sent / total) * 100 : 0.0;
        sentAll = sent >= total && total > 0;
        _barPct = pct;
        _barLabel = sentAll ? 'Verifying on Ryvo…' : 'Uploading ${pct.round()}%';
        _steps = _uploadSteps(
          sentAll ? 'done' : 'active',
          sentAll ? '100%' : '${pct.round()}%',
          sentAll ? 'active' : 'pending',
          sentAll ? 'Verifying…' : 'Waiting',
          'pending', 'Waiting',
          'pending', 'Waiting',
        );
        if (sentAll) _phase = OtaPhase.installing;
        _emit();
      }

      final outcome = await _sendBinToBoard(file, handleProgress);
      replyDone = true;

      if (outcome.succeeded) {
        _barPct = 100;
        _barTone = 'ok';
        _barLabel = 'Update Successful! Waiting for restart';
        _steps = _uploadSteps(
          'done', sizeText.isNotEmpty ? sizeText : 'Sent',
          'done', 'Verified',
          'active', 'Restarting…',
          'pending', 'Waiting',
        );
        _emit();
        await _waitForReconnectAndConfirm(
          mode: 'upload',
          targetVer: '',
          prevVer: prevVer,
          preUptime: preUptime,
          uploadOutcomeUnknown: false,
          uploadDetail: sizeText.isNotEmpty ? sizeText : 'Sent',
          rebootStartedAt: DateTime.now(),
        );
      } else if (outcome.rejected) {
        final pairedHint = RyvoOtaMeta.uploadErrorHint(outcome.errorCode);
        _fail(
          badge: 'Upload failed',
          title: 'Upload failed',
          desc: pairedHint.isNotEmpty
              ? pairedHint
              : 'Ryvo rejected the firmware file and did not restart.',
          raw: 'Ryvo reported: ${outcome.errorCode}',
          hint: 'Nothing was installed; Ryvo keeps running ${prevVer.isNotEmpty ? prevVer : 'its current version'}.',
          barPct: 100,
          barLabel: outcome.errorCode,
          steps: _uploadSteps(
            'done', sizeText.isNotEmpty ? sizeText : 'Sent',
            'fail', outcome.errorCode,
            'pending', 'Not reached',
            'pending', 'Not reached',
          ),
        );
      } else {
        // Lost reply: not a failure by itself; confirm from the board.
        _phase = OtaPhase.confirming;
        _badge = 'Confirming…';
        _headline = 'Confirming update';
        _description =
            'The reply from Ryvo was lost during the restart. Waiting for it to come back online.';
        _showBar = true;
        _barIndeterminate = true;
        _barPct = null;
        _barTone = '';
        _barLabel = 'Waiting for Ryvo to reconnect…';
        _steps = _uploadSteps(
          sentAll ? 'done' : 'warn',
          sentAll ? 'Sent' : 'Interrupted',
          'warn', 'Reply lost',
          'active', 'Waiting…',
          'pending', 'Waiting',
        );
        _emit();
        await _waitForReconnectAndConfirm(
          mode: 'upload',
          targetVer: '',
          prevVer: prevVer,
          preUptime: preUptime,
          uploadOutcomeUnknown: true,
          uploadLostReason: outcome.lostReason,
          uploadDetail: sizeText.isNotEmpty ? sizeText : 'Sent',
          rebootStartedAt: DateTime.now(),
        );
      }
    } finally {
      await _picker.cleanup(file);
      _selectedFile = null;
      _busy = false;
      _emit();
    }
  }

  Future<void> _waitForReconnectAndConfirm({
    required String mode, // 'app' | 'upload'
    required String targetVer,
    required String prevVer,
    required int? preUptime,
    required bool uploadOutcomeUnknown,
    String uploadLostReason = '',
    String downloadDetail = '',
    String uploadDetail = 'Sent',
    DateTime? rebootStartedAt,
  }) async {
    if (!_hasTransport) return;
    final now = nowGetter ?? DateTime.now;
    final bootAt = rebootStartedAt ?? now();
    final t0 = now();
    var disconnected = false;
    var reachableQuiet = 0;

    _phase = OtaPhase.confirming;
    _badge = 'Confirming…';
    _headline = 'Confirming update';
    _description =
        'Waiting for Ryvo to restart and report its version. Connection drops during the restart are expected.';
    _showBar = true;
    _barIndeterminate = true;
    _barPct = null;
    _barTone = '';
    _barLabel = 'Waiting for Ryvo to reconnect…';
    _steps = _confirmSteps(
      mode,
      downloadDetail: downloadDetail,
      uploadDetail: uploadDetail,
      confirmDetail: 'Confirming…',
    );
    _emit();

    for (var i = 0; i < maxReconnectPolls && !_disposed; i++) {
      if (now().difference(t0) > confirmWindow) break;
      await Future<void>.delayed(reconnectPollInterval);
      if (_disposed) return;
      String reportedVer;
      try {
        reportedVer = await _fetchBoardVersion(forceNewSession: _usePaired);
      } catch (_) {
        // Requests timing out or the connection dropping while Ryvo
        // restarts are expected; keep waiting instead of failing.
        disconnected = true;
        reachableQuiet = 0;
        _headline = 'Confirming update';
        _description =
            'Ryvo is restarting. Waiting for it to come back online.';
        _barLabel = 'Waiting for Ryvo to reconnect…';
        _steps = _confirmSteps(
          mode,
          downloadDetail: downloadDetail,
          uploadDetail: uploadDetail,
          confirmDetail: 'Waiting…',
        );
        _emit();
        continue;
      }

      final curUp = uptimeGetter?.call();
      final uptimeReset = preUptime != null && curUp != null && curUp < preUptime;
      final restartEvidence = disconnected || uptimeReset;

      // The board's reply was lost and no restart has been observed: the
      // upload may never have completed. Only a version change or a real
      // restart settles it; a quiet board still on the old version means
      // the update genuinely did not start.
      if (uploadOutcomeUnknown && !restartEvidence) {
        if (mode == 'app' && targetVer.isNotEmpty && reportedVer == targetVer) {
          // The update applied despite the lost reply; confirm below.
        } else if (reportedVer == prevVer) {
          reachableQuiet++;
          if (reachableQuiet >= 3) {
            _fail(
              badge: 'Update failed',
              title: 'Update did not complete',
              desc:
                  'The connection to Ryvo was lost during the upload and the update never started; Ryvo did not restart.',
              raw: uploadLostReason,
              hint:
                  'Check that your phone stays on the same Wi-Fi as Ryvo and try again.',
              barPct: 0,
              barLabel: 'Upload interrupted',
              steps: mode == 'app'
                  ? _appSteps(
                      'done', downloadDetail,
                      'warn', 'Interrupted',
                      'fail', 'Not completed',
                      'pending', 'Not reached',
                      'pending', 'Not reached',
                    )
                  : _uploadSteps(
                      'warn', 'Interrupted',
                      'fail', 'Not completed',
                      'pending', 'Not reached',
                      'pending', 'Not reached',
                    ),
            );
            return;
          }
          continue;
        } else {
          reachableQuiet = 0;
        }
      }

      final bool rolledBack = restartEvidence &&
          prevVer.isNotEmpty &&
          reportedVer == prevVer;
      final bool versionMatch = mode == 'app'
          ? (targetVer.isNotEmpty &&
              targetVer != prevVer &&
              reportedVer == targetVer)
          : (prevVer.isNotEmpty &&
              reportedVer.isNotEmpty &&
              reportedVer != prevVer);

      if (rolledBack) {
        _boardVer = reportedVer;
        _rolledBack(reported: reportedVer, mode: mode, detail: _modeDetail(mode, downloadDetail, uploadDetail));
        return;
      }

      if (versionMatch) {
        final upSecs = curUp ?? 0;
        final stable = upSecs >= bootCheckUptime.inSeconds ||
            now().difference(bootAt) >= bootCheckWallClock;
        if (stable) {
          _boardVer = reportedVer;
          _succeed(
            mode: mode,
            newVer: reportedVer,
            prevVer: prevVer,
            downloadDetail: downloadDetail,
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
        _steps = _confirmSteps(
          mode,
          downloadDetail: downloadDetail,
          uploadDetail: uploadDetail,
          confirmDetail: 'Boot check…',
          restarted: true,
        );
        _emit();
        continue;
      }
      // Transitional or unknown version while restarting: keep confirming.
    }

    // The confirm window elapsed without a confirmed outcome. This is not a
    // verdict that the update failed; it only says it could not be confirmed.
    _unconfirmedTimeout(
      mode: mode,
      downloadDetail: downloadDetail,
      uploadDetail: uploadDetail,
    );
  }

  static String _modeDetail(String mode, String downloadDetail, String uploadDetail) =>
      mode == 'app' ? downloadDetail : uploadDetail;

  List<OtaStepItem> _confirmSteps(
    String mode, {
    required String downloadDetail,
    required String uploadDetail,
    required String confirmDetail,
    bool restarted = false,
  }) {
    final rstDetail = restarted ? 'Restarted' : 'Restarting…';
    return mode == 'app'
        ? _appSteps(
            'done', downloadDetail,
            'done', 'Sent',
            'done', 'Verified',
            restarted ? 'done' : 'active', rstDetail,
            'active', confirmDetail,
          )
        : _uploadSteps(
            'done', uploadDetail,
            'done', 'Verified',
            restarted ? 'done' : 'active', rstDetail,
            'active', confirmDetail,
          );
  }

  void _rolledBack({required String reported, required String mode, required String detail}) {
    _phase = OtaPhase.rolledBack;
    _confirmedVer = '';
    _syncInfo(reported);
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
    _steps = mode == 'app'
        ? _appSteps(
            'done', detail,
            'done', 'Sent',
            'done', 'Verified',
            'done', 'Restarted',
            'fail', 'Rolled back',
          )
        : _uploadSteps(
            'done', detail,
            'done', 'Verified',
            'done', 'Restarted',
            'fail', 'Rolled back',
          );
    _emit();
  }

  void _unconfirmedTimeout({
    required String mode,
    required String downloadDetail,
    required String uploadDetail,
  }) {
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
    _steps = mode == 'app'
        ? _appSteps(
            'done', downloadDetail,
            'done', 'Sent',
            'done', 'Verified',
            'done', 'Restarted',
            'warn', 'Unconfirmed',
          )
        : _uploadSteps(
            'done', uploadDetail,
            'done', 'Verified',
            'done', 'Restarted',
            'warn', 'Unconfirmed',
          );
    _emit();
  }

  void _succeed({
    required String mode,
    required String newVer,
    required String prevVer,
    String downloadDetail = '',
    String uploadDetail = 'Sent',
  }) {
    _phase = OtaPhase.updated;
    _confirmedVer = newVer;
    _syncInfo(newVer);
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
    _steps = mode == 'app'
        ? _appSteps(
            'done', downloadDetail,
            'done', 'Sent',
            'done', 'Verified',
            'done', 'Restarted',
            'done', newVer,
          )
        : _uploadSteps(
            'done', uploadDetail,
            'done', 'Verified',
            'done', 'Restarted',
            'done', newVer,
          );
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

  /// App-driven update stages: Download → Send to Ryvo → Install →
  /// Restart → Confirm version.
  static List<OtaStepItem> _appSteps(
    String dlState,
    String dlDetail,
    String sendState,
    String sendDetail,
    String instState,
    String instDetail,
    String rstState,
    String rstDetail,
    String cfState,
    String cfDetail,
  ) => <OtaStepItem>[
    OtaStepItem(label: 'Download', state: dlState, detail: dlDetail),
    OtaStepItem(label: 'Send to Ryvo', state: sendState, detail: sendDetail),
    OtaStepItem(label: 'Install', state: instState, detail: instDetail),
    OtaStepItem(label: 'Restart', state: rstState, detail: rstDetail),
    OtaStepItem(label: 'Confirm version', state: cfState, detail: cfDetail),
  ];

  /// Offline file-install stages (no Download stage).
  static List<OtaStepItem> _uploadSteps(
    String upState,
    String upDetail,
    String instState,
    String instDetail,
    String rstState,
    String rstDetail,
    String cfState,
    String cfDetail,
  ) => <OtaStepItem>[
    OtaStepItem(label: 'Send to Ryvo', state: upState, detail: upDetail),
    OtaStepItem(label: 'Install', state: instState, detail: instDetail),
    OtaStepItem(label: 'Restart', state: rstState, detail: rstDetail),
    OtaStepItem(label: 'Confirm version', state: cfState, detail: cfDetail),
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
