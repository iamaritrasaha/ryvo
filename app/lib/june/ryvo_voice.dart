import 'dart:convert';

import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/june/june_voice_identity.dart';

class VoiceInfo {
  const VoiceInfo({
    required this.voiceId,
    required this.name,
    required this.locale,
    this.localService = true,
  });

  final String voiceId;
  final String name;
  final String locale;
  final bool localService;
}

class RankedVoice {
  const RankedVoice({
    required this.voice,
    required this.isEnIn,
    required this.isNatural,
    required this.score,
  });

  final VoiceInfo voice;
  final bool isEnIn;
  final bool isNatural;
  final int score;
}

class VoicePrefs {
  const VoicePrefs({
    this.voiceId = '',
    this.rate = 1.0,
    this.pitch = 1.02,
    this.muted = false,
  });

  final String voiceId;
  final double rate;
  final double pitch;
  final bool muted;

  VoicePrefs copyWith({
    String? voiceId,
    double? rate,
    double? pitch,
    bool? muted,
  }) => VoicePrefs(
    voiceId: voiceId ?? this.voiceId,
    rate: (rate ?? this.rate).clamp(0.7, 1.4),
    pitch: (pitch ?? this.pitch).clamp(0.7, 1.4),
    muted: muted ?? this.muted,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'voiceId': voiceId,
    'rate': rate,
    'pitch': pitch,
    'muted': muted,
  };

  static VoicePrefs fromJson(Object? raw) {
    if (raw is! Map) return const VoicePrefs();
    final r = raw['rate'] is num ? (raw['rate'] as num).toDouble() : 0.98;
    final p = raw['pitch'] is num ? (raw['pitch'] as num).toDouble() : 1.02;
    return VoicePrefs(
      voiceId: raw['voiceId'] is String ? raw['voiceId'] as String : '',
      rate: r.isFinite ? r.clamp(0.6, 1.6) : 0.98,
      pitch: p.isFinite ? p.clamp(0.7, 1.4) : 1.02,
      muted: raw['muted'] == true,
    );
  }
}

/// Abstract TTS backend so unit/widget tests never require a platform channel.
abstract class RyvoTtsBackend {
  Future<List<VoiceInfo>> getVoices();
  Future<bool> speak({
    required String text,
    required String locale,
    required double rate,
    required double pitch,
    VoiceInfo? voice,
  });
  Future<void> stop();
}

/// Pure-Dart port of `firmware/web/src/ryvo_voice.js`.
class RyvoVoice {
  RyvoVoice(this._prefs, {this.tts}) {
    _voicePrefs = _loadPrefs();
  }

  static const String previewText =
      "Hi, I'm June. Ready whenever you need me.";

  static final RegExp _natRe = RegExp(
    r'(?:^|[^a-z0-9])(natural|neural|online|enhanced|wavenet|premium|siri|studio|journey|chirp)(?:$|[^a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _netRe = RegExp(
    r'(?:^|[^a-z0-9])(network)(?:$|[^a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _cmpRe = RegExp(
    r'(?:^|[^a-z0-9])(compact)(?:$|[^a-z0-9])',
    caseSensitive: false,
  );
  // Female display names for ranking: known-male names (prabhat,
  // rishi, ...) are deliberately NOT boosted — June is always female.
  static final RegExp _inRe = RegExp(
    r'(?:^|[^a-z0-9])(neerja|veena|heera|lekha|swara|kavya|isha|ananya)(?:$|[^a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _novRe = RegExp(
    r'(?:^|[^a-z0-9])(zarvox|albert|bubbles|bad news|bahh|bells|boing|cellos|deranged|good news|hysterical|jester|organ|princess|ralph|superstar|trinoids|whisper|wobble|junior|kathy|fred|grandma|grandpa|eddy|flo|reed|rocko|sandy|shelley|eloquence)(?:$|[^a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _invRe = RegExp(
    r'[\u200B-\u200F\u202A-\u202E\u2060-\u206F\u20E3\uFE00-\uFE0F\uFEFF]',
  );
  static final RegExp _symRe = RegExp(
    r'[\u{1F000}-\u{1FAFF}\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\u{2190}-\u{21FF}\u{2300}-\u{23FF}\u{2500}-\u{27BF}\u{2B00}-\u{2BFF}\u{2600}-\u{26FF}\u00A9\u00AE\u2122\u2022\u00B7\u2023\u2043\u25E6\u00A7\u00B6\u2020\u2021]',
    unicode: true,
  );
  static const Map<String, int> _reg = <String, int>{'gb': 10, 'au': 8, 'us': 6};

  static final List<(RegExp, String)> _acronyms = <(RegExp, String)>[
    (RegExp(r'\bMQ-?2\b', caseSensitive: false), 'M Q 2'),
    (RegExp(r'\bBME-?280\b', caseSensitive: false), 'B M E 280'),
    (RegExp(r'\bMCP-?23017\b', caseSensitive: false), 'M C P 2 3 0 1 7'),
    (RegExp(r'\bESP-?32\b', caseSensitive: false), 'E S P 32'),
    (RegExp(r'\bOTA\b', caseSensitive: false), 'O T A'),
    (RegExp(r'\bJUNE\b'), 'June'),
  ];

  // Keep _wr referenced away? Actually remove unused helper warning by omitting it.
  static List<RankedVoice> rankVoices(List<VoiceInfo> voices) {
    final seen = <String, RankedVoice>{};
    for (final v in voices) {
      final nl = v.locale.replaceAll('_', '-').toLowerCase();
      final isEnIn = nl == 'en-in' || nl.startsWith('en-in-');
      final isEn = isEnIn || nl == 'en' || nl.startsWith('en-');
      final meta = '${v.name} ${v.voiceId}';
      final isNatural = _natRe.hasMatch(meta);
      final novel = _novRe.hasMatch(v.name);
      // Prefer installed offline/local phone voices for automatic fallback.
      final localBonus = v.localService ? 100 : 0;
      final net = _netRe.hasMatch(meta) ? 1 : 0;
      final cmp = _cmpRe.hasMatch(meta) ? -10 : 0;
      final regKey = nl.length >= 5 ? nl.substring(3, 5) : '';
      final score = isEnIn
          ? (novel
                ? 80
                : 300 +
                      localBonus +
                      (isNatural ? 40 : 0) +
                      (_inRe.hasMatch(v.name) ? 40 : 0) +
                      net * 10 +
                      cmp)
          : isEn
          ? (novel
                ? 50
                : 120 +
                      localBonus +
                      (isNatural ? 30 : 0) +
                      (_reg[regKey] ?? 2) +
                      net * 6 +
                      cmp)
          : localBonus + (isNatural ? 5 : 0);
      final key = v.voiceId.trim().isNotEmpty
          ? v.voiceId.trim()
          : '${v.name.toLowerCase()}\u0000$nl';
      final entry = RankedVoice(
        voice: v,
        isEnIn: isEnIn,
        isNatural: isNatural,
        score: score,
      );
      final prev = seen[key];
      if (prev == null || score > prev.score) seen[key] = entry;
    }
    final list = seen.values.toList()
      ..sort((a, b) {
        final s = b.score.compareTo(a.score);
        if (s != 0) return s;
        final n = a.voice.name.compareTo(b.voice.name);
        if (n != 0) return n;
        final l = a.voice.locale.compareTo(b.voice.locale);
        if (l != 0) return l;
        return a.voice.voiceId.compareTo(b.voice.voiceId);
      });
    return list;
  }

  static String _snum(String n) =>
      n.startsWith('-') ? 'minus ${n.substring(1)}' : n;

  static String sanitizeForSpeech(String? text) {
    if (text == null) return '';
    var s = text;
    if (s.trim().isEmpty) return '';
    s = s
        .replaceAll(_invRe, '')
        .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m.group(1)!)
        .replaceAll(_symRe, ' ')
        .replaceAll(RegExp(r'<[-=]+>?|[-=]+>'), ' ')
        .replaceAllMapped(
          RegExp(r'(\d)\s*[–—]\s*(\d)'),
          (m) => '${m.group(1)} to ${m.group(2)}',
        )
        .replaceAll(RegExp(r'\s*[–—]\s*'), ', ')
        .replaceAll('…', '.')
        .replaceAll(RegExp(r'[*_`#~]+'), ' ')
        .replaceAllMapped(
          RegExp(r'(-?\d+(?:\.\d+)?)\s*°\s*[fF](?![a-zA-Z])'),
          (m) => '${_snum(m.group(1)!)} degrees Fahrenheit',
        )
        .replaceAllMapped(
          RegExp(r'(-?\d+(?:\.\d+)?)\s*°\s*(?:[cC](?![a-zA-Z]))?'),
          (m) => '${_snum(m.group(1)!)} degrees',
        )
        .replaceAllMapped(
          RegExp(r'(-?\d+(?:\.\d+)?)\s*%'),
          (m) => '${_snum(m.group(1)!)} percent',
        )
        .replaceAllMapped(
          RegExp(r'(\d+(?:\.\d+)?)\s*[vV](?![a-zA-Z0-9])'),
          (m) {
            final n = m.group(1)!;
            final v = double.tryParse(n);
            return '$n ${v == 1 ? 'volt' : 'volts'}';
          },
        )
        .replaceAllMapped(
          RegExp(
            r'(?:^|(?<=[\s(,;:/]))(-?\d+(?:\.\d+)?)\s*dBm(?![a-zA-Z0-9])',
            caseSensitive: false,
          ),
          (m) => '${_snum(m.group(1)!)} decibels',
        )
        .replaceAllMapped(
          RegExp(
            r'(\d+(?:\.\d+)?)\s*hPa(?![a-zA-Z0-9])',
            caseSensitive: false,
          ),
          (m) => '${m.group(1)} hectopascals',
        )
        .replaceAllMapped(
          RegExp(
            r'(?:^|(?<=[\s(,;:/]))(\d+(?:\.\d+)?)\s*s(?![a-zA-Z0-9\x27-])',
            caseSensitive: false,
          ),
          (m) {
            final full = m.group(0)!;
            final n = m.group(1)!;
            if (!RegExp(r'\s').hasMatch(full) &&
                RegExp(r'^(?:1[89]\d0|20\d0)s$').hasMatch(full)) {
              return full;
            }
            final v = double.tryParse(n);
            return '$n ${v == 1 ? 'second' : 'seconds'}';
          },
        );
    for (final pair in _acronyms) {
      s = s.replaceAll(pair.$1, pair.$2);
    }
    return s
        .replaceAll(RegExp(r'[°%()\[\]{}|\\/<>^+=@]'), ' ')
        .replaceAll(RegExp(r'\s+-\s+'), ', ')
        .replaceAll(RegExp(r'\s+:\s+'), ' ')
        .replaceAllMapped(RegExp(r'\s+([.,!?;:])'), (m) => m.group(1)!)
        .replaceAllMapped(RegExp(r'([,;:])(?:\s*[,;:])+'), (m) => m.group(1)!)
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'^[\s,;:\-.!?]+|[\s,;:\-]+$'), '');
  }

  final RyvoPrefs _prefs;
  final RyvoTtsBackend? tts;
  VoicePrefs _voicePrefs = const VoicePrefs();
  List<RankedVoice> _cachedVoices = const <RankedVoice>[];

  VoicePrefs get voicePrefs => _voicePrefs;
  List<RankedVoice> get rankedVoices => _cachedVoices;
  bool get isSupported => tts != null;

  VoicePrefs _loadPrefs() {
    final raw = _prefs.getVoicePrefsJson();
    if (raw == null || raw.isEmpty) return const VoicePrefs();
    try {
      return VoicePrefs.fromJson(jsonDecode(raw));
    } catch (_) {
      return const VoicePrefs();
    }
  }

  Future<List<RankedVoice>> refreshVoices() async {
    final engine = tts;
    if (engine == null) return const <RankedVoice>[];
    try {
      final voices = await engine.getVoices();
      _cachedVoices = rankVoices(voices);
      // June's voice identity: when no voice was ever chosen, auto-
      // select the verified FEMALE en-IN voice and persist it, so the
      // engine default (a male voice on many devices) is never used
      // silently. If no female voice verifies, keep the previous
      // behaviour (top-ranked voice) — callers report the limitation
      // via [hasFemaleVoiceFor].
      if (_voicePrefs.voiceId.isEmpty) {
        final female = JuneVoiceIdentity.selectFemaleVoice('en-IN', voices);
        if (female != null) {
          await _savePrefs(_voicePrefs.copyWith(voiceId: female.voiceId));
        }
      }
    } catch (_) {
      _cachedVoices = const <RankedVoice>[];
    }
    return _cachedVoices;
  }

  /// Best FEMALE-verified voice for a language (preferring installed offline
  /// voices first), or null when none verify as female.
  RankedVoice? femaleVoiceForLang(String langTag) {
    final want = langTag.replaceAll('_', '-').toLowerCase();
    if (want.isEmpty) return null;
    final base = want.split('-').first;
    for (final requireLocal in const <bool>[true, false]) {
      for (final v in _cachedVoices) {
        if (requireLocal && !v.voice.localService) continue;
        final loc = v.voice.locale.replaceAll('_', '-').toLowerCase();
        if (!loc.startsWith(want)) continue;
        if (JuneVoiceIdentity.verifyVoice(v.voice.voiceId, v.voice.name) ==
            JuneVoiceGender.female) {
          return v;
        }
      }
      if (base != want) {
        for (final v in _cachedVoices) {
          if (requireLocal && !v.voice.localService) continue;
          final loc = v.voice.locale.replaceAll('_', '-').toLowerCase();
          if (!loc.startsWith(base)) continue;
          if (JuneVoiceIdentity.verifyVoice(v.voice.voiceId, v.voice.name) ==
              JuneVoiceGender.female) {
            return v;
          }
        }
      }
    }
    return null;
  }

  /// True when a female-verified voice exists for the language. When a
  /// language has voices but none verify as female, June still speaks
  /// (best available) and the limitation is REPORTED — never silently
  /// presented as her female voice.
  bool hasFemaleVoiceFor(String langTag) => femaleVoiceForLang(langTag) != null;

  /// Automatic phone-voice fallback matcher: ignores any user choice and picks
  /// an installed offline (`localService`) voice matching [langTag], preferring
  /// a verified female voice first.
  RankedVoice? voiceForLang(String langTag) {
    final want = langTag.replaceAll('_', '-').toLowerCase();
    if (want.isEmpty) return null;
    final base = want.split('-').first;
    // Prefer female-verified offline/local voice for this language first.
    final femaleLocal = _cachedVoices.where((v) {
      if (!v.voice.localService) return false;
      final loc = v.voice.locale.replaceAll('_', '-').toLowerCase();
      return (loc.startsWith(want) || (base != want && loc.startsWith(base))) &&
          JuneVoiceIdentity.verifyVoice(v.voice.voiceId, v.voice.name) ==
              JuneVoiceGender.female;
    });
    if (femaleLocal.isNotEmpty) return femaleLocal.first;
    // Next: any installed offline/local voice matching the language.
    for (final v in _cachedVoices) {
      if (!v.voice.localService) continue;
      if (v.voice.locale.replaceAll('_', '-').toLowerCase().startsWith(want)) {
        return v;
      }
    }
    if (base != want) {
      for (final v in _cachedVoices) {
        if (!v.voice.localService) continue;
        if (v.voice.locale
            .replaceAll('_', '-')
            .toLowerCase()
            .startsWith(base)) {
          return v;
        }
      }
    }
    // Last resort when no local voice is reported for the language.
    final femaleAny = femaleVoiceForLang(langTag);
    if (femaleAny != null) return femaleAny;
    for (final v in _cachedVoices) {
      if (v.voice.locale.replaceAll('_', '-').toLowerCase().startsWith(want)) {
        return v;
      }
    }
    if (base != want) {
      for (final v in _cachedVoices) {
        if (v.voice.locale
            .replaceAll('_', '-')
            .toLowerCase()
            .startsWith(base)) {
          return v;
        }
      }
    }
    return null;
  }

  bool hasVoiceFor(String langTag) => voiceForLang(langTag) != null;

  /// True when the voice June will actually use verifies as female.
  bool get selectedFemaleVerified {
    final sel = selectedVoice;
    if (sel == null) return false;
    return JuneVoiceIdentity.verifyVoice(
              sel.voice.voiceId,
              sel.voice.name,
            ) ==
          JuneVoiceGender.female;
  }

  RankedVoice? get selectedVoice {
    if (_cachedVoices.isEmpty) return null;
    // Automatic offline selection only — no user-picked phone voice override.
    final female = femaleVoiceForLang('en-IN');
    if (female != null) return female;
    final local = _cachedVoices.where((v) => v.voice.localService);
    return local.isNotEmpty ? local.first : _cachedVoices.first;
  }

  Future<void> _savePrefs(VoicePrefs next) async {
    _voicePrefs = next.copyWith();
    await _prefs.setVoicePrefsJson(jsonEncode(_voicePrefs.toJson()));
  }

  Future<void> setPrefs(VoicePrefs next) async {
    final wasMuted = _voicePrefs.muted;
    _voicePrefs = next.copyWith();
    await _prefs.setVoicePrefsJson(jsonEncode(_voicePrefs.toJson()));
    if (!wasMuted && _voicePrefs.muted) await stop();
  }

  Future<bool> speak(String text, {bool force = false, String? langTag}) async {
    final engine = tts;
    if (engine == null || (!force && _voicePrefs.muted)) return false;
    final clean = sanitizeForSpeech(text);
    if (clean.isEmpty) return false;
    if (_cachedVoices.isEmpty) await refreshVoices();
    RankedVoice? sel;
    if (langTag != null && langTag.isNotEmpty) {
      sel = voiceForLang(langTag);
      if (sel == null) return false;
    } else {
      sel = selectedVoice;
    }
    await stop();
    try {
      return await engine.speak(
        text: clean,
        locale: (sel?.voice.locale ?? langTag ?? 'en-IN').replaceAll('_', '-'),
        rate: _voicePrefs.rate,
        pitch: _voicePrefs.pitch,
        voice: sel?.voice,
      );
    } catch (_) {
      return false;
    }
  }

  Future<bool> preview() => speak(previewText, force: true);

  Future<void> stop() async {
    try {
      await tts?.stop();
    } catch (_) {}
  }
}
