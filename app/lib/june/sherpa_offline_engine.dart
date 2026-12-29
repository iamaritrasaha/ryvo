import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:ryvo/june/offline_model_manifest.dart';
import 'package:ryvo/june/offline_model_manager.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// Persisted settings for June's offline, on-device sherpa-onnx voice stack.
class OfflineVoicePrefs {
  const OfflineVoicePrefs({
    this.enabled = true,
    this.sttLang = 'en',
  });

  final bool enabled;
  final String sttLang; // 'en' | 'hi' | 'bn'

  OfflineVoicePrefs copyWith({bool? enabled, String? sttLang}) =>
      OfflineVoicePrefs(
        enabled: enabled ?? this.enabled,
        sttLang: _normalizeLang(sttLang ?? this.sttLang),
      );

  static String _normalizeLang(String raw) {
    final l = raw.trim().toLowerCase();
    return (l == 'hi' || l == 'bn') ? l : 'en';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'enabled': enabled,
    'sttLang': sttLang,
  };

  static OfflineVoicePrefs fromJson(Object? raw) {
    if (raw is! Map) return const OfflineVoicePrefs();
    return OfflineVoicePrefs(
      enabled: raw['enabled'] != false,
      sttLang: _normalizeLang('${raw['sttLang'] ?? 'en'}'),
    );
  }
}

/// Abstract offline TTS interface for clean unit testing without native FFI.
abstract class OfflineTtsEngine {
  bool canSpeak(String lang);
  Future<bool> speak({
    required String text,
    required String lang,
    double speed = 1.0,
  });
  Future<void> stop();
  void dispose();
}

/// Structured start result for offline push-to-talk recording.
class OfflineSttStartResult {
  const OfflineSttStartResult({
    required this.ok,
    this.error = '',
    this.permissionDenied = false,
  });

  final bool ok;
  final String error;
  final bool permissionDenied;
}

/// Structured result for offline speech transcription.
class OfflineSttTranscribeResult {
  const OfflineSttTranscribeResult({this.text, this.error = ''});

  final String? text;
  final String error;
}

/// Abstract offline push-to-talk STT interface for clean unit testing.
abstract class OfflineSttEngine {
  bool canTranscribe(String lang);
  Future<bool> ensureMicPermission();
  Future<double> getMicAmplitude() async => 0.0;
  Future<bool> openAppSettings() async => false;
  Future<OfflineSttStartResult> startRecording();
  Future<OfflineSttTranscribeResult> stopAndTranscribe(String lang);
  Future<void> cancel();
  void dispose();
}

/// Android `AudioRecord` / `AudioTrack` bridge for offline voice.
class OfflineAudioChannel {
  OfflineAudioChannel({MethodChannel? channel})
    : _ch = channel ?? const MethodChannel('com.iamaritrasaha.ryvo/offline_voice');

  final MethodChannel _ch;

  Future<bool> hasMicPermission() async {
    try {
      return await _ch.invokeMethod<bool>('hasMicPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestMicPermission() async {
    try {
      return await _ch.invokeMethod<bool>('requestMicPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openAppSettings() async {
    try {
      return await _ch.invokeMethod<bool>('openAppSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<double> getMicAmplitude() async {
    try {
      final v = await _ch.invokeMethod<double>('getMicAmplitude');
      return (v ?? 0.0).clamp(0.0, 1.0);
    } catch (_) {
      return 0.0;
    }
  }

  Future<OfflineSttStartResult> startRecording() async {
    try {
      final ok = await _ch.invokeMethod<bool>('startRecording') ?? false;
      return ok
          ? const OfflineSttStartResult(ok: true)
          : const OfflineSttStartResult(
              ok: false,
              error: 'Could not start microphone recording.',
            );
    } on PlatformException catch (e) {
      return OfflineSttStartResult(
        ok: false,
        permissionDenied: e.code == 'mic_permission',
        error: e.message?.isNotEmpty == true
            ? e.message!
            : 'Microphone error (${e.code}).',
      );
    } catch (e) {
      return OfflineSttStartResult(ok: false, error: 'Microphone error: $e');
    }
  }

  Future<Uint8List?> stopRecording() async {
    try {
      return await _ch.invokeMethod<Uint8List>('stopRecording');
    } catch (_) {
      return null;
    }
  }

  Future<void> cancelRecording() async {
    try {
      await _ch.invokeMethod<void>('cancelRecording');
    } catch (_) {}
  }

  Future<bool> playPcm16(Uint8List pcmBytes, int sampleRate) async {
    try {
      return await _ch.invokeMethod<bool>(
            'playPcm16',
            <String, dynamic>{'bytes': pcmBytes, 'sampleRate': sampleRate},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopPlayback() async {
    try {
      await _ch.invokeMethod<void>('stopPlayback');
    } catch (_) {}
  }
}

/// Converts normalized float samples [-1, 1] into little-endian 16-bit PCM bytes.
Uint8List float32ToPcm16(Float32List samples) {
  final out = ByteData(samples.length * 2);
  for (var i = 0; i < samples.length; i++) {
    final v = (samples[i].clamp(-1.0, 1.0) * 32767.0).round();
    out.setInt16(i * 2, v, Endian.little);
  }
  return out.buffer.asUint8List();
}

/// Converts little-endian 16-bit PCM bytes into normalized Float32List [-1, 1].
Float32List pcm16ToFloat32(Uint8List pcmBytes) {
  final count = pcmBytes.length ~/ 2;
  final data = ByteData.sublistView(pcmBytes);
  final out = Float32List(count);
  for (var i = 0; i < count; i++) {
    out[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
  }
  return out;
}

/// Splits long replies into sentences so slower engines (like Kokoro EN) start
/// speaking the first sentence sooner and interrupt cleanly between sentences.
List<String> splitForTts(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return const <String>[];
  final parts = trimmed
      .split(RegExp(r'(?<=[.!?।\n])\s+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  return parts.isEmpty ? <String>[trimmed] : parts;
}

/// Real sherpa-onnx v2.0.4 offline TTS & STT engine.
///
/// Memory discipline: keeps at most one native model loaded at a time (either
/// one TTS model or one STT model) and frees the previous one before switching.
/// All synthesis and decoding run in background isolates so the UI stays smooth.
class SherpaOfflineVoice implements OfflineTtsEngine, OfflineSttEngine {
  SherpaOfflineVoice({
    required this.models,
    OfflineAudioChannel? audio,
    this.numThreads = 4,
  }) : _audio = audio ?? OfflineAudioChannel();

  final OfflineModelManager models;
  final OfflineAudioChannel _audio;
  final int numThreads;

  int _ttsGen = 0;
  bool _bindingsReady = false;
  sherpa.OfflineTts? _tts;
  String? _loadedTtsId;
  sherpa.OfflineRecognizer? _stt;
  String? _loadedSttId;
  Future<void> _nativeChain = Future<void>.value();
  bool _disposed = false;

  Future<T> _serialized<T>(Future<T> Function() fn) {
    final completer = Completer<T>();
    _nativeChain = _nativeChain.then((_) async {
      try {
        completer.complete(await fn());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  void _ensureBindings() {
    if (_bindingsReady) return;
    sherpa.initBindings();
    _bindingsReady = true;
  }

  void _unloadStt() {
    try {
      _stt?.free();
    } catch (_) {}
    _stt = null;
    _loadedSttId = null;
  }

  void _unloadTts() {
    try {
      _tts?.free();
    } catch (_) {}
    _tts = null;
    _loadedTtsId = null;
  }

  @override
  bool canSpeak(String lang) {
    final spec = OfflineModelManifest.ttsForLang(lang);
    return spec != null && models.isInstalled(spec);
  }

  @override
  bool canTranscribe(String lang) {
    final spec = OfflineModelManifest.sttForLang(lang);
    return spec != null && models.isInstalled(spec);
  }

  Future<sherpa.OfflineTts?> _loadTtsFor(OfflineModelSpec spec) async {
    if (_loadedTtsId == spec.id && _tts != null) return _tts;
    final dir = models.installDirFor(spec);
    if (dir == null) return null;
    _ensureBindings();
    _unloadStt();
    _unloadTts();
    final sep = Platform.pathSeparator;
    final cfg = switch (spec.id) {
      'tts_en_kokoro_af_bella' => sherpa.OfflineTtsConfig(
        model: sherpa.OfflineTtsModelConfig(
          kokoro: sherpa.OfflineTtsKokoroModelConfig(
            model: '$dir${sep}model.int8.onnx',
            voices: '$dir${sep}voices.bin',
            tokens: '$dir${sep}tokens.txt',
            lexicon: '$dir${sep}lexicon-us-en.txt,$dir${sep}lexicon-gb-en.txt',
          ),
          numThreads: numThreads,
          provider: 'cpu',
        ),
        maxNumSentences: 1,
      ),
      'tts_hi_supertonic3_sid0' => sherpa.OfflineTtsConfig(
        model: sherpa.OfflineTtsModelConfig(
          supertonic: sherpa.OfflineTtsSupertonicModelConfig(
            durationPredictor: '$dir${sep}duration_predictor.int8.onnx',
            textEncoder: '$dir${sep}text_encoder.int8.onnx',
            vectorEstimator: '$dir${sep}vector_estimator.int8.onnx',
            vocoder: '$dir${sep}vocoder.int8.onnx',
            ttsJson: '$dir${sep}tts.json',
            unicodeIndexer: '$dir${sep}unicode_indexer.bin',
            voiceStyle: '$dir${sep}voice.bin',
          ),
          numThreads: numThreads,
          provider: 'cpu',
        ),
        maxNumSentences: 1,
      ),
      'tts_bn_coqui_custom_female' => sherpa.OfflineTtsConfig(
        model: sherpa.OfflineTtsModelConfig(
          vits: sherpa.OfflineTtsVitsModelConfig(
            model: '$dir${sep}model.onnx',
            tokens: '$dir${sep}tokens.txt',
          ),
          numThreads: numThreads,
          provider: 'cpu',
        ),
        maxNumSentences: 1,
      ),
      _ => null,
    };
    if (cfg == null) return null;
    try {
      final created = await Isolate.run(() {
        sherpa.initBindings();
        return sherpa.OfflineTts(cfg).ptr.address;
      });
      final engine = sherpa.OfflineTts.fromPtr(
        ptr: Pointer.fromAddress(created),
        config: cfg,
      );
      if (_disposed) {
        engine.free();
        return null;
      }
      _tts = engine;
      _loadedTtsId = spec.id;
      return engine;
    } catch (_) {
      return null;
    }
  }

  Future<sherpa.OfflineRecognizer?> _loadSttFor(OfflineModelSpec spec) async {
    if (_loadedSttId == spec.id && _stt != null) return _stt;
    final dir = models.installDirFor(spec);
    if (dir == null) return null;
    _ensureBindings();
    _unloadTts();
    _unloadStt();
    final sep = Platform.pathSeparator;
    final cfg = sherpa.OfflineRecognizerConfig(
      feat: const sherpa.FeatureConfig(sampleRate: 16000, featureDim: 80),
      model: sherpa.OfflineModelConfig(
        nemoCtc: sherpa.OfflineNemoEncDecCtcModelConfig(
          model: '$dir${sep}model.int8.onnx',
        ),
        tokens: '$dir${sep}tokens.txt',
        numThreads: numThreads,
        provider: 'cpu',
      ),
      decodingMethod: 'greedy_search',
    );
    try {
      final rec = await sherpa.OfflineRecognizer.createAsync(cfg);
      if (_disposed) {
        rec.free();
        return null;
      }
      _stt = rec;
      _loadedSttId = spec.id;
      return rec;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> speak({
    required String text,
    required String lang,
    double speed = 1.0,
  }) async {
    if (_disposed) return false;
    final spec = OfflineModelManifest.ttsForLang(lang);
    if (spec == null || !models.isInstalled(spec)) return false;

    final sentences = splitForTts(text);
    if (sentences.isEmpty) return false;

    final gen = ++_ttsGen;
    await _audio.stopPlayback();
    if (gen != _ttsGen || _disposed) return false;

    final engine = await _serialized(() async {
      if (gen != _ttsGen || _disposed) return null;
      return _loadTtsFor(spec);
    });
    if (engine == null || gen != _ttsGen || _disposed) return false;

    var spokeAny = false;
    for (final sentence in sentences) {
      if (gen != _ttsGen || _disposed) return spokeAny;
      try {
        final cfg = sherpa.OfflineTtsGenerationConfig(
          sid: spec.speakerId,
          speed: speed.clamp(0.7, 1.4),
          extra: spec.supertonicLang != null
              ? <String, Object>{'lang': spec.supertonicLang!}
              : const <String, Object>{},
        );
        final res = await _serialized(() async {
          if (gen != _ttsGen || _disposed || _tts == null || _loadedTtsId != spec.id) {
            return (samples: Float32List(0), sampleRate: 0);
          }
          final localPtrAddr = _tts!.ptr.address;
          final localCfg = _tts!.config;
          return Isolate.run(() {
            sherpa.initBindings();
            final localTts = sherpa.OfflineTts.fromPtr(
              ptr: Pointer.fromAddress(localPtrAddr),
              config: localCfg,
            );
            final audio = localTts.generateWithConfig(text: sentence, config: cfg);
            return (samples: audio.samples, sampleRate: audio.sampleRate);
          });
        });
        if (gen != _ttsGen || _disposed) return spokeAny;
        if (res.samples.isEmpty || res.sampleRate <= 0) continue;
        final pcm = float32ToPcm16(res.samples);
        final ok = await _audio.playPcm16(pcm, res.sampleRate);
        if (ok) spokeAny = true;
        if (!ok || gen != _ttsGen || _disposed) return spokeAny;
      } catch (_) {
        return spokeAny;
      }
    }
    return spokeAny;
  }

  @override
  Future<void> stop() async {
    _ttsGen++;
    await _audio.stopPlayback();
  }

  @override
  Future<bool> ensureMicPermission() async {
    if (await _audio.hasMicPermission()) return true;
    return _audio.requestMicPermission();
  }

  @override
  Future<double> getMicAmplitude() => _audio.getMicAmplitude();

  @override
  Future<bool> openAppSettings() => _audio.openAppSettings();

  @override
  Future<OfflineSttStartResult> startRecording() async {
    if (_disposed) {
      return const OfflineSttStartResult(
        ok: false,
        error: 'Voice engine is closed.',
      );
    }
    await stop();
    final granted = await ensureMicPermission();
    if (!granted) {
      return const OfflineSttStartResult(
        ok: false,
        permissionDenied: true,
        error:
            'Microphone permission denied. Allow mic access in Android Settings.',
      );
    }
    return _audio.startRecording();
  }

  @override
  Future<OfflineSttTranscribeResult> stopAndTranscribe(String lang) async {
    final pcmBytes = await _audio.stopRecording();
    if (_disposed) {
      return const OfflineSttTranscribeResult(error: 'Voice engine is closed.');
    }
    if (pcmBytes == null || pcmBytes.length < 3200) {
      return const OfflineSttTranscribeResult(
        error: "Didn't catch enough audio. Hold the mic while speaking.",
      );
    }
    final spec = OfflineModelManifest.sttForLang(lang);
    if (spec == null || !models.isInstalled(spec)) {
      return OfflineSttTranscribeResult(
        error:
            '${spec?.displayName ?? lang.toUpperCase()} speech model is not downloaded.',
      );
    }

    try {
      return await _serialized(() async {
        if (_disposed) {
          return const OfflineSttTranscribeResult(
            error: 'Voice engine is closed.',
          );
        }
        sherpa.OfflineRecognizer? rec;
        try {
          rec = await _loadSttFor(spec);
        } catch (e) {
          return OfflineSttTranscribeResult(
            error: 'Could not load ${spec.displayName} speech model: $e',
          );
        }
        if (rec == null || _disposed) {
          return OfflineSttTranscribeResult(
            error: 'Could not load ${spec.displayName} speech model.',
          );
        }
        final samples = pcm16ToFloat32(pcmBytes);
        final addr = rec.ptr.address;
        final recCfg = rec.config;
        final text = await Isolate.run(() {
          sherpa.initBindings();
          final localRec = sherpa.OfflineRecognizer.fromPtr(
            ptr: Pointer.fromAddress(addr),
            config: recCfg,
          );
          final stream = localRec.createStream();
          try {
            stream.acceptWaveform(samples: samples, sampleRate: 16000);
            localRec.decode(stream);
            return localRec.getResult(stream).text.trim();
          } finally {
            stream.free();
          }
        });
        if (text.isEmpty) {
          return const OfflineSttTranscribeResult(
            error: "Couldn't hear any words. Try again closer to the mic.",
          );
        }
        return OfflineSttTranscribeResult(text: text);
      });
    } catch (e) {
      return OfflineSttTranscribeResult(
        error: 'Offline transcription failed: $e',
      );
    }
  }

  @override
  Future<void> cancel() async {
    await _audio.cancelRecording();
  }

  @override
  void dispose() {
    _disposed = true;
    _ttsGen++;
    _audio.stopPlayback();
    _audio.cancelRecording();
    unawaited(_serialized(() async {
      _unloadTts();
      _unloadStt();
    }));
  }
}
