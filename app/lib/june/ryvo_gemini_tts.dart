import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:ryvo/core/local_http_policy.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/june_voice_identity.dart';
import 'package:ryvo/june/ryvo_memory.dart';

class GeminiTtsVoiceOption {
  const GeminiTtsVoiceOption({
    required this.voiceName,
    required this.label,
    required this.tone,
  });

  final String voiceName;
  final String label;
  final String tone;
}

class GeminiTtsPrefs {
  // June's Gemini voice is her identity: the default is the verified
  // female `Gacrux` (documented female, mature, calm), and stored names
  // are always sanitized against the all-female registry — a corrupted
  // or hand-edited preference can never make June use a male voice.
  const GeminiTtsPrefs({
    this.enabled = false,
    this.voiceName = JuneVoiceIdentity.geminiDefaultVoice,
    this.model = RyvoGeminiTtsClient.defaultModel,
  });

  final bool enabled;
  final String voiceName;
  final String model;

  GeminiTtsPrefs copyWith({bool? enabled, String? voiceName, String? model}) =>
      GeminiTtsPrefs(
        enabled: enabled ?? this.enabled,
        voiceName: JuneVoiceIdentity.sanitizeGeminiVoice(
          voiceName ?? this.voiceName,
        ),
        model: model ?? this.model,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'enabled': enabled,
    'voiceName': voiceName,
    'model': model,
  };

  static GeminiTtsPrefs fromJson(Object? raw) {
    if (raw is! Map) return const GeminiTtsPrefs();
    final rawVoice = raw['voiceName'] is String
        ? raw['voiceName'] as String
        : JuneVoiceIdentity.geminiDefaultVoice;
    final rawModel = raw['model'] is String
        ? raw['model'] as String
        : RyvoGeminiTtsClient.defaultModel;
    return GeminiTtsPrefs(
      enabled: raw['enabled'] == true,
      voiceName: JuneVoiceIdentity.sanitizeGeminiVoice(rawVoice),
      model: RyvoGeminiTtsClient.sanitizeModelId(rawModel),
    );
  }
}

enum GeminiTtsFallbackReason {
  none,
  disabled,
  noKey,
  sensitiveText,
  offline,
  rateLimited,
  error,
  playbackFailed,
}

class GeminiTtsResult {
  const GeminiTtsResult({
    required this.ok,
    this.wavBytes,
    this.reason = GeminiTtsFallbackReason.none,
    this.message = '',
  });

  final bool ok;
  final Uint8List? wavBytes;
  final GeminiTtsFallbackReason reason;
  final String message;
}

/// Abstract WAV player so tests never need an Android MethodChannel.
abstract class RyvoWavPlayer {
  Future<bool> playWav(Uint8List wavBytes);
  Future<void> stop();
}

class MethodChannelWavPlayer implements RyvoWavPlayer {
  static const MethodChannel _ch = MethodChannel('com.iamaritrasaha.ryvo/audio');

  @override
  Future<bool> playWav(Uint8List wavBytes) async {
    try {
      return (await _ch.invokeMethod<bool>('playWav', <String, dynamic>{
            'bytes': wavBytes,
          })) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _ch.invokeMethod<void>('stop');
    } catch (_) {}
  }
}

/// Synthesizes warm, natural, short replies via `gemini-3.8-flash-lite-tts`
/// over HTTPS using the existing Gemini API key in Android Keystore.
/// Falls back cleanly to Android phone TTS on offline, timeout, 429, or errors.
class RyvoGeminiTtsClient {
  RyvoGeminiTtsClient({
    required this.secrets,
    http.Client? httpClient,
    RyvoWavPlayer? player,
    DateTime Function()? nowFn,
  }) : _client = httpClient ?? http.Client(),
       _ownsClient = httpClient == null,
       player = player ?? MethodChannelWavPlayer(),
       _nowFn = nowFn ?? DateTime.now;

  static const String defaultModel = 'gemini-3.8-flash-lite-tts';
  static const String baseUrl =
      'https://generativelanguage.googleapis.com/v1beta/models';
  static const Duration timeout = Duration(seconds: 7);
  static const Duration rateLimitCooldown = Duration(seconds: 45);
  static const int maxCacheEntries = 16;

  static const String privacyDisclosure =
      'When Gemini voice is on, the text June speaks (and previews you tap) '
      'is sent over HTTPS to Google\'s Gemini API using your API key. '
      'Free-tier requests may be subject to Google AI Studio\'s data terms. '
      'Local switch commands stay on your LAN; Phone voice stays offline.';

  static const String pricingNote =
      'Free tier is rate-limited (~15 RPM). Published '
      'gemini-3.8-flash-lite-tts rates: \$0.50→\$1.00 / 1M input text tokens '
      'and \$6.00→\$12.00 / 1M output audio tokens (doubles Jan 1, 2027).';

  static const List<GeminiTtsVoiceOption> femaleVoices = <GeminiTtsVoiceOption>[
    GeminiTtsVoiceOption(
      voiceName: 'Aoede',
      label: 'Aoede',
      tone: 'Warm, relaxed',
    ),
    GeminiTtsVoiceOption(
      voiceName: 'Callirrhoe',
      label: 'Callirrhoe',
      tone: 'Easy-going, friendly',
    ),
    GeminiTtsVoiceOption(
      voiceName: 'Despina',
      label: 'Despina',
      tone: 'Gentle, patient',
    ),
    GeminiTtsVoiceOption(
      voiceName: 'Achernar',
      label: 'Achernar',
      tone: 'Soft, expressive',
    ),
    GeminiTtsVoiceOption(
      voiceName: 'Autonoe',
      label: 'Autonoe',
      tone: 'Bright, cheerful',
    ),
    GeminiTtsVoiceOption(
      voiceName: 'Leda',
      label: 'Leda',
      tone: 'Light, youthful',
    ),
    GeminiTtsVoiceOption(
      voiceName: 'Kore',
      label: 'Kore',
      tone: 'Clear, composed',
    ),
    GeminiTtsVoiceOption(
      voiceName: 'Gacrux',
      label: 'Gacrux',
      tone: 'Calm, steady',
    ),
  ];

  static const Map<String, ({String label, String sample})> previewLanguages =
      <String, ({String label, String sample})>{
        'en': (
          label: 'English',
          sample: "Hi, I'm June. Ready whenever you need me — just say the word.",
        ),
        'hi': (
          label: 'हिंदी',
          sample: 'नमस्ते, मैं जून हूँ। बताइए, आपके कमरे के लिए क्या करूँ?',
        ),
        'bn': (
          label: 'বাংলা',
          sample: 'নমস্কার, আমি জুন। বলুন, আপনার ঘরের জন্য কী করব?',
        ),
      };

  final SecretStore secrets;
  final http.Client _client;
  final bool _ownsClient;
  final RyvoWavPlayer player;
  final DateTime Function() _nowFn;

  final Map<String, Uint8List> _cache = <String, Uint8List>{};
  DateTime? _cooldownUntil;
  bool _supportsStyleField = true;
  GeminiTtsFallbackReason _lastFallback = GeminiTtsFallbackReason.none;

  GeminiTtsFallbackReason get lastFallback => _lastFallback;
  bool get isCoolingDown {
    final until = _cooldownUntil;
    return until != null && _nowFn().isBefore(until);
  }

  static String sanitizeModelId(String? raw) {
    final s = (raw ?? '').trim();
    return RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$').hasMatch(s)
        ? s
        : defaultModel;
  }

  /// Ensures raw linear PCM (`audio/L16;rate=24000`) is wrapped in a standard
  /// 44-byte RIFF/WAV header so Android `MediaPlayer` can play it directly.
  static Uint8List ensureWavBytes(Uint8List raw, String mimeType) {
    if (raw.length >= 12 &&
        raw[0] == 0x52 &&
        raw[1] == 0x49 &&
        raw[2] == 0x46 &&
        raw[3] == 0x46) {
      return raw;
    }
    var sampleRate = 24000;
    final rateMatch = RegExp(r'rate=(\d+)').firstMatch(mimeType);
    if (rateMatch != null) {
      sampleRate = int.tryParse(rateMatch.group(1)!) ?? 24000;
    }
    const channels = 1;
    const bitsPerSample = 16;
    final byteRate = sampleRate * channels * (bitsPerSample ~/ 8);
    const blockAlign = channels * (bitsPerSample ~/ 8);
    final dataLen = raw.length;
    final header = ByteData(44);
    // "RIFF"
    header.setUint8(0, 0x52);
    header.setUint8(1, 0x49);
    header.setUint8(2, 0x46);
    header.setUint8(3, 0x46);
    header.setUint32(4, 36 + dataLen, Endian.little);
    // "WAVE"
    header.setUint8(8, 0x57);
    header.setUint8(9, 0x41);
    header.setUint8(10, 0x56);
    header.setUint8(11, 0x45);
    // "fmt "
    header.setUint8(12, 0x66);
    header.setUint8(13, 0x6D);
    header.setUint8(14, 0x74);
    header.setUint8(15, 0x20);
    header.setUint32(16, 16, Endian.little); // PCM chunk size
    header.setUint16(20, 1, Endian.little); // PCM format
    header.setUint16(22, channels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, bitsPerSample, Endian.little);
    // "data"
    header.setUint8(36, 0x64);
    header.setUint8(37, 0x61);
    header.setUint8(38, 0x74);
    header.setUint8(39, 0x61);
    header.setUint32(40, dataLen, Endian.little);

    final out = Uint8List(44 + dataLen);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, 44 + dataLen, raw);
    return out;
  }

  void clearCache() {
    _cache.clear();
  }

  Future<GeminiTtsResult> synthesize({
    required String text,
    required String voiceName,
    String model = defaultModel,
    bool useCache = false,
  }) async {
    final clean = text.trim();
    if (clean.isEmpty) {
      return const GeminiTtsResult(ok: false, reason: GeminiTtsFallbackReason.error);
    }
    if (JuneMemoryStore.isSecretText(clean)) {
      _lastFallback = GeminiTtsFallbackReason.sensitiveText;
      return const GeminiTtsResult(
        ok: false,
        reason: GeminiTtsFallbackReason.sensitiveText,
        message: 'Skipped sending secret-like text to Google.',
      );
    }
    final key = (await secrets.readGeminiKey())?.trim() ?? '';
    if (key.isEmpty) {
      _lastFallback = GeminiTtsFallbackReason.noKey;
      return const GeminiTtsResult(
        ok: false,
        reason: GeminiTtsFallbackReason.noKey,
        message: 'Add a Gemini API key to use Gemini voice.',
      );
    }
    if (isCoolingDown) {
      _lastFallback = GeminiTtsFallbackReason.rateLimited;
      return const GeminiTtsResult(
        ok: false,
        reason: GeminiTtsFallbackReason.rateLimited,
        message: 'Phone voice (rate-limited, retrying shortly)',
      );
    }

    final safeModel = sanitizeModelId(model);
    final cacheKey = '$safeModel|$voiceName|$clean';
    if (useCache && _cache.containsKey(cacheKey)) {
      _lastFallback = GeminiTtsFallbackReason.none;
      return GeminiTtsResult(ok: true, wavBytes: _cache[cacheKey]);
    }

    final result = await _callOnce(
      key: key,
      model: safeModel,
      voiceName: voiceName,
      text: clean,
      includeStyle: _supportsStyleField,
    );
    if (result.ok && result.wavBytes != null) {
      _lastFallback = GeminiTtsFallbackReason.none;
      if (useCache) {
        if (_cache.length >= maxCacheEntries) {
          _cache.remove(_cache.keys.first);
        }
        _cache[cacheKey] = result.wavBytes!;
      }
    } else {
      _lastFallback = result.reason;
    }
    return result;
  }

  Future<GeminiTtsResult> _callOnce({
    required String key,
    required String model,
    required String voiceName,
    required String text,
    required bool includeStyle,
  }) async {
    final uri = Uri.parse(
      '$baseUrl/${Uri.encodeComponent(model)}:generateContent',
    );
    LocalHttpPolicy.validateCloudHttpsUri(uri);

    final bodyMap = <String, dynamic>{
      'contents': <Map<String, dynamic>>[
        <String, dynamic>{
          'parts': <Map<String, dynamic>>[
            <String, dynamic>{
              'text': text,
              if (includeStyle)
                'speechMetadata': <String, dynamic>{
                  'style': 'warm, natural, friendly, calm, short conversational reply',
                },
            },
          ],
        },
      ],
      'generationConfig': <String, dynamic>{
        'responseModalities': <String>['AUDIO'],
        'speechConfig': <String, dynamic>{
          'voiceConfig': <String, dynamic>{
            'prebuiltVoiceConfig': <String, dynamic>{'voiceName': voiceName},
          },
        },
      },
    };

    final req = http.Request('POST', uri)
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json'
      ..headers['x-goog-api-key'] = key
      ..body = jsonEncode(bodyMap);

    final http.StreamedResponse streamed;
    try {
      streamed = await _client.send(req).timeout(timeout);
    } on TimeoutException {
      return const GeminiTtsResult(
        ok: false,
        reason: GeminiTtsFallbackReason.offline,
        message: 'Phone voice (Gemini voice timed out)',
      );
    } on SocketException {
      return const GeminiTtsResult(
        ok: false,
        reason: GeminiTtsFallbackReason.offline,
        message: 'Phone voice (offline)',
      );
    } on http.ClientException {
      return const GeminiTtsResult(
        ok: false,
        reason: GeminiTtsFallbackReason.offline,
        message: 'Phone voice (offline)',
      );
    }

    final body = await streamed.stream.bytesToString().timeout(timeout);
    if (streamed.statusCode == 429) {
      _cooldownUntil = _nowFn().add(rateLimitCooldown);
      return const GeminiTtsResult(
        ok: false,
        reason: GeminiTtsFallbackReason.rateLimited,
        message: 'Phone voice (rate-limited, retrying shortly)',
      );
    }
    if (streamed.statusCode == 400 &&
        includeStyle &&
        (body.contains('speechMetadata') || body.contains('speech_metadata'))) {
      _supportsStyleField = false;
      return _callOnce(
        key: key,
        model: model,
        voiceName: voiceName,
        text: text,
        includeStyle: false,
      );
    }
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      return GeminiTtsResult(
        ok: false,
        reason: GeminiTtsFallbackReason.error,
        message: 'Phone voice (Gemini error ${streamed.statusCode})',
      );
    }

    try {
      final decoded = jsonDecode(body);
      final cands = decoded is Map ? decoded['candidates'] : null;
      final first = cands is List && cands.isNotEmpty ? cands.first : null;
      final parts = first is Map && first['content'] is Map
          ? (first['content'] as Map)['parts']
          : null;
      if (parts is List) {
        for (final p in parts) {
          if (p is! Map) continue;
          final inline = p['inlineData'];
          if (inline is Map && inline['data'] is String) {
            final raw = base64Decode(inline['data'] as String);
            if (raw.isNotEmpty) {
              final mime = '${inline['mimeType'] ?? 'audio/wav'}';
              return GeminiTtsResult(
                ok: true,
                wavBytes: ensureWavBytes(raw, mime),
              );
            }
          }
        }
      }
    } catch (_) {}
    return const GeminiTtsResult(
      ok: false,
      reason: GeminiTtsFallbackReason.error,
      message: 'Phone voice (unreadable audio)',
    );
  }

  Future<GeminiTtsResult> speakAndPlay({
    required String text,
    required String voiceName,
    String model = defaultModel,
    bool useCache = false,
  }) async {
    final res = await synthesize(
      text: text,
      voiceName: voiceName,
      model: model,
      useCache: useCache,
    );
    if (!res.ok || res.wavBytes == null) return res;
    final played = await player.playWav(res.wavBytes!);
    if (!played) {
      _lastFallback = GeminiTtsFallbackReason.playbackFailed;
      return const GeminiTtsResult(
        ok: false,
        reason: GeminiTtsFallbackReason.playbackFailed,
        message: 'Phone voice (audio playback failed)',
      );
    }
    return res;
  }

  Future<void> stop() => player.stop();

  void close() {
    clearCache();
    if (_ownsClient) _client.close();
  }
}
