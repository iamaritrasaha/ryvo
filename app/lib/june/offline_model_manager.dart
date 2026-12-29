import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/june/offline_model_manifest.dart';

enum OfflineModelState { notInstalled, downloading, verifying, extracting, installed, error }

class OfflineModelStatus {
  const OfflineModelStatus({
    required this.state,
    this.progress = 0.0,
    this.error = '',
  });

  final OfflineModelState state;
  final double progress;
  final String error;

  bool get isInstalled => state == OfflineModelState.installed;
  bool get isBusy =>
      state == OfflineModelState.downloading ||
      state == OfflineModelState.verifying ||
      state == OfflineModelState.extracting;
}

/// Abstract SHA-256 file hasher so unit tests can run without Android MethodChannel.
abstract class FileSha256Hasher {
  Future<String?> sha256Hex(String filePath);
}

class MethodChannelFileHasher implements FileSha256Hasher {
  static const MethodChannel _ch = MethodChannel('com.iamaritrasaha.ryvo/crypto');

  @override
  Future<String?> sha256Hex(String filePath) async {
    try {
      final bytes = await _ch.invokeMethod<Uint8List>(
        'sha256File',
        <String, dynamic>{'path': filePath},
      );
      if (bytes == null || bytes.length != 32) return null;
      final buf = StringBuffer();
      for (final b in bytes) {
        buf.write(b.toRadixString(16).padLeft(2, '0'));
      }
      return buf.toString();
    } catch (_) {
      return null;
    }
  }
}

/// Downloads, verifies (HTTPS + exact byte size + SHA-256), extracts safely,
/// and deletes offline sherpa-onnx models for June.
class OfflineModelManager extends ChangeNotifier {
  OfflineModelManager({
    Future<String?> Function()? modelsDirProvider,
    Future<int> Function()? freeBytesProvider,
    http.Client Function()? httpClientFactory,
    FileSha256Hasher? hasher,
  }) : _modelsDirProvider = modelsDirProvider ?? _defaultModelsDir,
       _freeBytesProvider = freeBytesProvider ?? _defaultFreeBytes,
       _httpClientFactory = httpClientFactory ?? http.Client.new,
       _hasher = hasher ?? MethodChannelFileHasher();

  static const MethodChannel _offlineCh = MethodChannel(
    'com.iamaritrasaha.ryvo/offline_voice',
  );
  static const String _verifiedMarker = '.verified_sha256';

  final Future<String?> Function() _modelsDirProvider;
  final Future<int> Function() _freeBytesProvider;
  final http.Client Function() _httpClientFactory;
  final FileSha256Hasher _hasher;

  static Future<int> _defaultFreeBytes() async {
    try {
      return await _offlineCh.invokeMethod<int>('getAvailableStorageBytes') ?? -1;
    } catch (_) {
      return -1;
    }
  }

  String? _rootDir;
  bool _initialized = false;
  final Map<String, OfflineModelStatus> _statuses = <String, OfflineModelStatus>{};
  final Map<String, bool> _cancelFlags = <String, bool>{};
  final Map<String, http.Client> _activeClients = <String, http.Client>{};

  static Future<String?> _defaultModelsDir() async {
    try {
      return await _offlineCh.invokeMethod<String>('getModelsDir');
    } catch (_) {
      return null;
    }
  }

  String? get rootDir => _rootDir;

  OfflineModelStatus statusOf(String modelId) =>
      _statuses[modelId] ?? const OfflineModelStatus(state: OfflineModelState.notInstalled);

  bool isInstalled(OfflineModelSpec spec) => statusOf(spec.id).isInstalled;

  String? installDirFor(OfflineModelSpec spec) {
    final root = _rootDir;
    if (root == null || root.isEmpty) return null;
    return '$root${Platform.pathSeparator}${spec.installDirName}';
  }

  Future<void> init() async {
    if (_initialized) return;
    _rootDir = await _modelsDirProvider();
    await refreshStatuses();
    _initialized = true;
  }

  Future<void> refreshStatuses() async {
    for (final spec in OfflineModelManifest.all) {
      if (statusOf(spec.id).isBusy) continue;
      final ok = await _verifyInstalledOnDisk(spec);
      _statuses[spec.id] = OfflineModelStatus(
        state: ok ? OfflineModelState.installed : OfflineModelState.notInstalled,
      );
    }
    notifyListeners();
  }

  Future<bool> _verifyInstalledOnDisk(OfflineModelSpec spec) async {
    final dirPath = installDirFor(spec);
    if (dirPath == null) return false;
    final dir = Directory(dirPath);
    if (!await dir.exists()) return false;
    final marker = File('$dirPath${Platform.pathSeparator}$_verifiedMarker');
    if (!await marker.exists()) return false;
    final markerText = (await marker.readAsString()).trim();
    final expected = _expectedMarker(spec);
    if (markerText != expected) return false;
    for (final rel in spec.requiredPaths) {
      final f = File('$dirPath${Platform.pathSeparator}${_platformRel(rel)}');
      if (!await f.exists() || await f.length() <= 0) return false;
    }
    return true;
  }

  static String _expectedMarker(OfflineModelSpec spec) =>
      spec.files.map((f) => '${f.relativePath}:${f.sha256.toLowerCase()}').join('\n');

  static String _platformRel(String rel) =>
      rel.replaceAll('/', Platform.pathSeparator);

  void cancelDownload(String modelId) {
    _cancelFlags[modelId] = true;
    final client = _activeClients.remove(modelId);
    try {
      client?.close();
    } catch (_) {}
  }

  Future<bool> downloadAndInstall(OfflineModelSpec spec) async {
    await init();
    final root = _rootDir;
    if (root == null || root.isEmpty) {
      _statuses[spec.id] = const OfflineModelStatus(
        state: OfflineModelState.error,
        error: 'App storage directory unavailable.',
      );
      notifyListeners();
      return false;
    }
    if (statusOf(spec.id).isBusy) return false;

    // App-private filesDir never requires WRITE_EXTERNAL_STORAGE on Android.
    // Check real free space up front so low-storage phones get a clear error.
    final freeBytes = await _freeBytesProvider();
    final neededBytes =
        spec.totalDownloadBytes + (spec.extractedSizeMb * 1024 * 1024 * 2);
    if (freeBytes >= 0 && freeBytes < neededBytes) {
      final needMb = (neededBytes / (1024 * 1024)).ceil();
      final freeMb = (freeBytes / (1024 * 1024)).floor();
      _statuses[spec.id] = OfflineModelStatus(
        state: OfflineModelState.error,
        error: 'Not enough storage (need ~$needMb MB free, $freeMb MB available).',
      );
      notifyListeners();
      return false;
    }

    _cancelFlags[spec.id] = false;
    _statuses[spec.id] = const OfflineModelStatus(
      state: OfflineModelState.downloading,
      progress: 0.0,
    );
    notifyListeners();

    final sep = Platform.pathSeparator;
    final tmpDir = Directory('$root$sep.tmp_${spec.installDirName}');
    final stageDir = Directory('$root$sep.stage_${spec.installDirName}');
    final finalDir = Directory('$root$sep${spec.installDirName}');
    final client = _httpClientFactory();
    _activeClients[spec.id] = client;

    try {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      if (await stageDir.exists()) await stageDir.delete(recursive: true);
      await tmpDir.create(recursive: true);
      await stageDir.create(recursive: true);

      final totalBytes = spec.totalDownloadBytes;
      var downloadedSoFar = 0;

      for (final fileSpec in spec.files) {
        if (_cancelFlags[spec.id] == true) {
          throw const _CancelledException();
        }
        final uri = Uri.parse(fileSpec.url);
        if (uri.scheme != 'https') {
          throw StateError('Only HTTPS model downloads are permitted.');
        }

        final partFile = File(
          '${tmpDir.path}$sep${_platformRel(fileSpec.relativePath)}.part',
        );
        await partFile.parent.create(recursive: true);

        final req = http.Request('GET', uri)
          ..headers['User-Agent'] = 'Ryvo-Android/1.1.1';
        final res = await client.send(req);
        if (res.statusCode != 200) {
          throw HttpException('Download failed (HTTP ${res.statusCode}).');
        }

        final sink = partFile.openWrite();
        var fileBytes = 0;
        var lastPct = -1;
        var lastNotifyMs = 0;
        try {
          await for (final chunk in res.stream) {
            if (_cancelFlags[spec.id] == true) {
              throw const _CancelledException();
            }
            sink.add(chunk);
            fileBytes += chunk.length;
            if (totalBytes > 0) {
              final p = ((downloadedSoFar + fileBytes) / totalBytes).clamp(0.0, 0.99);
              final pct = (p * 100).floor();
              final nowMs = DateTime.now().millisecondsSinceEpoch;
              if (pct != lastPct || nowMs - lastNotifyMs >= 150) {
                lastPct = pct;
                lastNotifyMs = nowMs;
                _statuses[spec.id] = OfflineModelStatus(
                  state: OfflineModelState.downloading,
                  progress: p,
                );
                notifyListeners();
              }
            }
          }
          await sink.flush();
        } finally {
          await sink.close();
        }

        if (fileBytes != fileSpec.sizeBytes) {
          await _safeDelete(partFile);
          throw StateError(
            'Size mismatch for ${fileSpec.relativePath} '
            '(got $fileBytes, expected ${fileSpec.sizeBytes}).',
          );
        }

        _statuses[spec.id] = const OfflineModelStatus(
          state: OfflineModelState.verifying,
          progress: 0.99,
        );
        notifyListeners();

        final actualHash = (await _hasher.sha256Hex(partFile.path))?.toLowerCase();
        if (actualHash == null || actualHash != fileSpec.sha256.toLowerCase()) {
          await _safeDelete(partFile);
          throw StateError('SHA-256 verification failed for ${fileSpec.relativePath}.');
        }

        if (_cancelFlags[spec.id] == true) {
          await _safeDelete(partFile);
          throw const _CancelledException();
        }

        if (fileSpec.isTarBz2) {
          _statuses[spec.id] = const OfflineModelStatus(
            state: OfflineModelState.extracting,
            progress: 0.99,
          );
          notifyListeners();
          final extractErr = await Isolate.run(
            () => extractTarBz2Safely(
              archivePath: partFile.path,
              destDirPath: stageDir.path,
              stripPrefix: fileSpec.extractStripPrefix,
              skipPrefixes: fileSpec.skipPrefixes,
            ),
          );
          await _safeDelete(partFile);
          if (extractErr != null) {
            throw StateError(extractErr);
          }
        } else {
          final target = File('${stageDir.path}$sep${_platformRel(fileSpec.relativePath)}');
          await target.parent.create(recursive: true);
          await partFile.rename(target.path);
        }

        downloadedSoFar += fileBytes;
      }

      for (final rel in spec.requiredPaths) {
        final f = File('${stageDir.path}$sep${_platformRel(rel)}');
        if (!await f.exists() || await f.length() <= 0) {
          throw StateError('Missing expected model file: $rel');
        }
      }

      final marker = File('${stageDir.path}$sep$_verifiedMarker');
      await marker.writeAsString(_expectedMarker(spec));

      if (await finalDir.exists()) {
        await finalDir.delete(recursive: true);
      }
      await stageDir.rename(finalDir.path);
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);

      _statuses[spec.id] = const OfflineModelStatus(
        state: OfflineModelState.installed,
        progress: 1.0,
      );
      notifyListeners();
      return true;
    } on _CancelledException {
      await _cleanupDirs(tmpDir, stageDir);
      _statuses[spec.id] = const OfflineModelStatus(
        state: OfflineModelState.notInstalled,
      );
      notifyListeners();
      return false;
    } on SocketException {
      await _cleanupDirs(tmpDir, stageDir);
      _statuses[spec.id] = const OfflineModelStatus(
        state: OfflineModelState.error,
        error: 'No internet connection. Connect to Wi-Fi to download.',
      );
      notifyListeners();
      return false;
    } on http.ClientException catch (e) {
      await _cleanupDirs(tmpDir, stageDir);
      _statuses[spec.id] = OfflineModelStatus(
        state: OfflineModelState.error,
        error: 'Network error: ${e.message}',
      );
      notifyListeners();
      return false;
    } catch (e) {
      await _cleanupDirs(tmpDir, stageDir);
      _statuses[spec.id] = OfflineModelStatus(
        state: OfflineModelState.error,
        error: e.toString().replaceFirst('Bad state: ', ''),
      );
      notifyListeners();
      return false;
    } finally {
      _activeClients.remove(spec.id);
      _cancelFlags.remove(spec.id);
      try {
        client.close();
      } catch (_) {}
    }
  }

  Future<void> deleteModel(OfflineModelSpec spec) async {
    cancelDownload(spec.id);
    await init();
    final dirPath = installDirFor(spec);
    if (dirPath != null) {
      final dir = Directory(dirPath);
      if (await dir.exists()) await dir.delete(recursive: true);
    }
    _statuses[spec.id] = const OfflineModelStatus(
      state: OfflineModelState.notInstalled,
    );
    notifyListeners();
  }

  static Future<void> _safeDelete(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  static Future<void> _cleanupDirs(Directory tmpDir, Directory stageDir) async {
    try {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    } catch (_) {}
    try {
      if (await stageDir.exists()) await stageDir.delete(recursive: true);
    } catch (_) {}
  }

  /// Safely extracts a `.tar.bz2` archive into [destDirPath] using streaming
  /// file I/O so large voice models never spike RAM into OOM on phones.
  /// Returns `null` on success, or an error string on failure.
  /// Guards against path traversal (`..`, absolute paths, symlinks) and skips
  /// any entries matching [skipPrefixes] (e.g. GPL `espeak-ng-data/`).
  static String? extractTarBz2Safely({
    required String archivePath,
    required String destDirPath,
    String stripPrefix = '',
    List<String> skipPrefixes = const <String>[],
  }) {
    final tempTarPath = '$archivePath.tar';
    try {
      final inBz2 = InputFileStream(archivePath);
      final outTar = OutputFileStream(tempTarPath);
      try {
        BZip2Decoder().decodeStream(inBz2, outTar);
      } finally {
        inBz2.closeSync();
        outTar.closeSync();
      }
      final inTar = InputFileStream(tempTarPath);
      try {
        final archive = TarDecoder().decodeStream(inTar);
        return _extractArchiveEntries(
          archive: archive,
          destDirPath: destDirPath,
          stripPrefix: stripPrefix,
          skipPrefixes: skipPrefixes,
        );
      } finally {
        inTar.closeSync();
      }
    } catch (e) {
      return 'Could not extract archive: $e';
    } finally {
      try {
        final f = File(tempTarPath);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  /// Safely extracts raw TAR bytes into [destDirPath].
  /// Exposed for unit testing zip-slip / skip-prefix guards directly.
  static String? extractTarBytesSafely({
    required List<int> tarBytes,
    required String destDirPath,
    String stripPrefix = '',
    List<String> skipPrefixes = const <String>[],
  }) {
    try {
      final archive = TarDecoder().decodeBytes(tarBytes);
      return _extractArchiveEntries(
        archive: archive,
        destDirPath: destDirPath,
        stripPrefix: stripPrefix,
        skipPrefixes: skipPrefixes,
      );
    } catch (e) {
      return 'Could not extract tar: $e';
    }
  }

  static String? _extractArchiveEntries({
    required Archive archive,
    required String destDirPath,
    String stripPrefix = '',
    List<String> skipPrefixes = const <String>[],
  }) {
    final sep = Platform.pathSeparator;
    final destRoot = Directory(destDirPath).absolute.path;
    for (final entry in archive) {
      if (!entry.isFile) continue;
      if (entry.isSymbolicLink) continue;

      var rel = entry.name.replaceAll('\\', '/');
      while (rel.startsWith('./')) {
        rel = rel.substring(2);
      }
      if (rel.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(rel)) {
        return 'Rejected unsafe absolute archive path: ${entry.name}';
      }
      if (stripPrefix.isNotEmpty) {
        if (rel.startsWith(stripPrefix)) {
          rel = rel.substring(stripPrefix.length);
        } else {
          continue;
        }
      }
      if (rel.isEmpty) continue;
      final parts = rel.split('/');
      if (parts.any((p) => p == '..' || p.isEmpty)) {
        return 'Rejected unsafe archive path: ${entry.name}';
      }
      if (skipPrefixes.any((p) => rel.startsWith(p))) {
        continue;
      }

      final outPath = '$destRoot$sep${parts.join(sep)}';
      final outFile = File(outPath);
      final parent = outFile.parent;
      if (!parent.existsSync()) parent.createSync(recursive: true);
      final outStream = OutputFileStream(outPath);
      try {
        entry.writeContent(outStream);
      } finally {
        outStream.closeSync();
      }
    }
    return null;
  }
}

class _CancelledException implements Exception {
  const _CancelledException();
}
