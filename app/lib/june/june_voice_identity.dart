/// June's permanent voice identity: ALWAYS a female voice.
///
/// Female is a core part of who June is — mature, natural, articulate,
/// calm, composed, confident, slightly warm and sophisticated — not a
/// user preference. This module is the single place that decides which
/// concrete TTS voice (per provider, per language) may speak as June,
/// and it never silently accepts a male voice:
///
///  - Google Speech Services voice IDs from recent releases embed
///    EXPLICIT gender markers (`bn-in-x-sfg#female_1-local`,
///    `hi-in-x-cfn#male_3-local`). These are hard metadata.
///  - Older voice IDs carry no gender field, so a curated,
///    community-verified ID list is used for en-IN/hi-IN.
///  - Voices are only ever selected when they verify as female
///    (explicit marker, curated female ID, or a female display name).
///    A known-male voice is never selected. If no female voice can be
///    verified for a language, callers must REPORT the limitation
///    instead of pretending a female voice is in use
///    (`JuneLang.femaleVoiceNote`).
///  - Gemini TTS only ever receives a voice from its verified
///    all-female registry (see `RyvoGeminiTtsClient.femaleVoices`).
library;

import 'package:ryvo/june/ryvo_gemini_tts.dart';
import 'package:ryvo/june/ryvo_voice.dart';

/// Verdict for one concrete voice candidate.
enum JuneVoiceGender { female, male, unknown }

abstract final class JuneVoiceIdentity {
  /// Short human description of June's voice, shown in status notes.
  static const String identityDescription = 'female, calm, articulate';

  // ---------------------------------------------------------------------
  // Android TTS (Google Speech Services) metadata.
  // ---------------------------------------------------------------------

  /// Recent Google Speech Services voice IDs embed explicit gender
  /// markers: `...#female_1-local`, `...#male_3-local`.
  static bool hasFemaleMarker(String voiceId) =>
      voiceId.toLowerCase().contains('#female');

  static bool hasMaleMarker(String voiceId) =>
      voiceId.toLowerCase().contains('#male');

  /// Community-verified FEMALE Google Speech Services voice IDs.
  /// Verified against user reports for Google TTS (2024-2025):
  ///   en-in-x-ana-network / en-in-x-ena-network — female
  ///   hi-in-x-hia-local / hi-in-x-hia-network — female
  /// Bengali (bn-IN) female voices only appear with explicit
  /// `#female` markers (e.g. bn-in-x-sfg#female_1-local), so bn has no
  /// legacy-ID entry by design.
  static const Map<String, List<String>> femaleVoiceIds =
      <String, List<String>>{
        'en-in': <String>['en-in-x-ana-network', 'en-in-x-ena-network'],
        'hi-in': <String>['hi-in-x-hia-local', 'hi-in-x-hia-network'],
        'bn-in': <String>[],
      };

  /// Known-MALE Google Speech Services voice IDs, never auto-selected:
  ///   en-in-x-ene-network — male
  ///   hi-in-x-hie-local / hi-in-x-hie-network — male
  static const Map<String, List<String>> maleVoiceIds =
      <String, List<String>>{
        'en-in': <String>['en-in-x-ene-network', 'en-in-x-ene-local'],
        'hi-in': <String>['hi-in-x-hie-local', 'hi-in-x-hie-network'],
        'bn-in': <String>[],
      };

  /// Female display names reported by Google Speech Services and other
  /// engines (name-based engines like Samsung/SamsungTTS report human
  /// names). Male Indian names (prabhat, rishi) are deliberately
  /// excluded — they were previously boosted equally with female
  /// names, which is how a male voice could win selection.
  static final RegExp femaleNameRe = RegExp(
    r'(?:^|[^a-z0-9])'
    r'(?:neerja|veena|heera|lekha|swara|kavya|isha|ananya|asha|aditi|'
    r'priya|reena|samantha|leela|amrita|female|woman)'
    r'(?:$|[^a-z0-9])',
    caseSensitive: false,
  );

  /// Known-male display names never auto-selected as June.
  static final RegExp maleNameRe = RegExp(
    r'(?:^|[^a-z0-9])(?:prabhat|rishi|male|man|boy|ralf|ralph|fred|eddy|'
    r'grandpa|junior|rocko|reed)(?:$|[^a-z0-9])',
    caseSensitive: false,
  );

  /// Verifies one voice candidate against all known metadata.
  static JuneVoiceGender verifyVoice(String voiceId, String name) {
    final id = (voiceId).toLowerCase();
    final nm = name.toLowerCase();
    if (hasFemaleMarker(id) || hasFemaleMarker(nm)) {
      return JuneVoiceGender.female;
    }
    if (hasMaleMarker(id) || hasMaleMarker(nm)) {
      return JuneVoiceGender.male;
    }
    final langKey = _langKeyOf(voiceId, name);
    if (femaleVoiceIds[langKey]?.contains(id) ?? false) {
      return JuneVoiceGender.female;
    }
    if (maleVoiceIds[langKey]?.contains(id) ?? false) {
      return JuneVoiceGender.male;
    }
    if (femaleNameRe.hasMatch(name)) return JuneVoiceGender.female;
    if (maleNameRe.hasMatch(name)) return JuneVoiceGender.male;
    return JuneVoiceGender.unknown;
  }

  static String _langKeyOf(String voiceId, String name) {
    final src = voiceId.toLowerCase().isNotEmpty ? voiceId : name;
    final m = RegExp(r'^([a-z]{2,3}-[a-z]{2})(?:[-#]|\z)').firstMatch(
      src.toLowerCase(),
    );
    return m?.group(1) ?? '';
  }

  /// Language tag (`en-IN`, `hi-IN`, `bn-IN`, `en-in-x-...` all work)
  /// normalised to the map key form (`en-in`).
  static String langKeyOf(String langTag) {
    final want = langTag.replaceAll('_', '-').toLowerCase();
    final m = RegExp(r'^([a-z]{2,3}-[a-z]{2})').firstMatch(want);
    return m?.group(1) ?? want;
  }

  /// Selects the best FEMALE voice for a language from the voices the
  /// device actually reports. Preference order:
  ///   1. explicit `#female` marker (hard metadata)
  ///   2. curated verified female voice ID
  ///   3. female display name
  /// Returns null when NO voice verifies as female — callers must then
  /// report the limitation honestly rather than silently using a male
  /// or unverified voice as June.
  static VoiceInfo? selectFemaleVoice(String langTag, List<VoiceInfo> voices) {
    final want = langKeyOf(langTag);
    if (want.isEmpty) return null;
    VoiceInfo? byMarker;
    VoiceInfo? byCurated;
    VoiceInfo? byName;
    for (final v in voices) {
      final vKey = langKeyOf(v.locale);
      if (vKey != want) continue;
      final gender = verifyVoice(v.voiceId, v.name);
      if (gender == JuneVoiceGender.male) continue;
      if (gender == JuneVoiceGender.female) {
        final id = v.voiceId.toLowerCase();
        final nm = v.name.toLowerCase();
        if (hasFemaleMarker(id) || hasFemaleMarker(nm)) {
          byMarker ??= v;
        } else if (femaleVoiceIds[want]?.contains(id) ?? false) {
          byCurated ??= v;
        } else {
          byName ??= v;
        }
      }
    }
    return byMarker ?? byCurated ?? byName;
  }

  // ---------------------------------------------------------------------
  // Gemini TTS: verified all-female registry.
  // ---------------------------------------------------------------------

  /// June's default Gemini TTS voice. `Gacrux` is documented by Google
  /// as a female, mature, calm voice — the closest match to June's
  /// composed, sophisticated identity. Every voice in
  /// `RyvoGeminiTtsClient.femaleVoices` is a documented female voice.
  static const String geminiDefaultVoice = 'Gacrux';

  /// Sanitises a stored Gemini voice name against the verified
  /// all-female registry. Corrupted or hand-edited preferences can
  /// never make June speak with a male Gemini voice (e.g. 'Puck'):
  /// unknown names fall back to the June identity default.
  static String sanitizeGeminiVoice(String? raw) {
    final name = (raw ?? '').trim();
    final isFemale = RyvoGeminiTtsClient.femaleVoices.any(
      (v) => v.voiceName.toLowerCase() == name.toLowerCase(),
    );
    return isFemale ? RyvoGeminiTtsClient.femaleVoices
          .firstWhere(
            (v) => v.voiceName.toLowerCase() == name.toLowerCase(),
          )
          .voiceName
        : geminiDefaultVoice;
  }

  /// True when the given Gemini voice name is part of the verified
  /// female registry.
  static bool isFemaleGeminiVoice(String? raw) {
    final name = (raw ?? '').trim().toLowerCase();
    return RyvoGeminiTtsClient.femaleVoices.any(
      (v) => v.voiceName.toLowerCase() == name,
    );
  }
}
