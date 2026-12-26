import 'package:flutter_test/flutter_test.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/june/june_identity_manager.dart';
import 'package:ryvo/june/june_lang.dart';
import 'package:ryvo/june/june_voice_identity.dart';
import 'package:ryvo/june/ryvo_gemini_tts.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeTts implements RyvoTtsBackend {
  _FakeTts(this.voices);

  final List<VoiceInfo> voices;
  final List<String> spokenVoiceIds = <String>[];

  @override
  Future<List<VoiceInfo>> getVoices() async => voices;

  @override
  Future<bool> speak({
    required String text,
    required String locale,
    required double rate,
    required double pitch,
    VoiceInfo? voice,
  }) async {
    spokenVoiceIds.add(voice?.voiceId ?? '');
    return true;
  }

  @override
  Future<void> stop() async {}
}

class _MemSecrets implements SecretStore {
  String? password = 'good-pass';
  String? geminiKey;
  String? pairKey;
  String? junePass;
  @override
  Future<void> deleteGeminiKey() async => geminiKey = null;
  @override
  Future<void> deletePairKeyHex() async => pairKey = null;
  @override
  Future<void> deletePassword() async => password = null;
  @override
  Future<void> deleteJunePrincipalPasscode() async => junePass = null;
  @override
  Future<String?> readGeminiKey() async => geminiKey;
  @override
  Future<String?> readPairKeyHex() async => pairKey;
  @override
  Future<String?> readPassword() async => password;
  @override
  Future<String?> readJunePrincipalPasscode() async => junePass;
  @override
  Future<void> writeGeminiKey(String apiKey) async => geminiKey = apiKey;
  @override
  Future<void> writePairKeyHex(String k) async => pairKey = k;
  @override
  Future<void> writePassword(String pw) async => password = pw;
  @override
  Future<void> writeJunePrincipalPasscode(String p) async => junePass = p;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('English selects a verified female voice and never the known male one', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());

    // en-in-x-ene-network is a known MALE voice; en-in-x-ena-network is
    // a verified FEMALE voice. The male must never win selection.
    final voice = RyvoVoice(
      prefs,
      tts: _FakeTts(const <VoiceInfo>[
        VoiceInfo(
          voiceId: 'en-in-x-ene-network',
          name: 'en-in-x-ene-network',
          locale: 'en-IN',
          localService: false,
        ),
        VoiceInfo(
          voiceId: 'en-in-x-ena-network',
          name: 'en-in-x-ena-network',
          locale: 'en-IN',
          localService: false,
        ),
      ]),
    );

    // Identity verification primitives.
    expect(
      JuneVoiceIdentity.verifyVoice('en-in-x-ene-network', 'en-in-x-ene-network'),
      JuneVoiceGender.male,
    );
    expect(
      JuneVoiceIdentity.verifyVoice('en-in-x-ena-network', 'en-in-x-ena-network'),
      JuneVoiceGender.female,
    );

    await voice.refreshVoices();

    // The female voice is auto-selected and persisted as the default.
    expect(voice.voicePrefs.voiceId, 'en-in-x-ena-network');
    expect(voice.selectedVoice?.voice.voiceId, 'en-in-x-ena-network');
    expect(voice.selectedFemaleVerified, isTrue);
    expect(voice.hasFemaleVoiceFor('en-IN'), isTrue);
    expect(voice.femaleVoiceForLang('en-IN')?.voice.voiceId,
        'en-in-x-ena-network');

    // A fresh instance (new screen / entry point) loads the same
    // persisted female voice: June sounds identical everywhere.
    final prefs2 = RyvoPrefs(await SharedPreferences.getInstance());
    final voice2 = RyvoVoice(
      prefs2,
      tts: _FakeTts(const <VoiceInfo>[
        VoiceInfo(
          voiceId: 'en-in-x-ene-network',
          name: 'en-in-x-ene-network',
          locale: 'en-IN',
          localService: false,
        ),
        VoiceInfo(
          voiceId: 'en-in-x-ena-network',
          name: 'en-in-x-ena-network',
          locale: 'en-IN',
          localService: false,
        ),
      ]),
    );
    await voice2.refreshVoices();
    expect(voice2.voicePrefs.voiceId, 'en-in-x-ena-network');
    expect(voice2.selectedVoice?.voice.voiceId, 'en-in-x-ena-network');
  });

  test('Hindi selects the verified female voice over the known male one', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final voice = RyvoVoice(
      prefs,
      tts: _FakeTts(const <VoiceInfo>[
        VoiceInfo(
          voiceId: 'hi-in-x-hie-local',
          name: 'hi-in-x-hie-local', // known MALE
          locale: 'hi-IN',
        ),
        VoiceInfo(
          voiceId: 'hi-in-x-hia-local',
          name: 'hi-in-x-hia-local', // verified FEMALE
          locale: 'hi-IN',
        ),
      ]),
    );
    await voice.refreshVoices();
    expect(voice.hasFemaleVoiceFor('hi-IN'), isTrue);
    expect(
      voice.voiceForLang('hi-IN')?.voice.voiceId,
      'hi-in-x-hia-local',
    );
  });

  test('Bengali uses explicit #female metadata and reports limits honestly', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());

    // Newer Google Speech Services IDs carry EXPLICIT gender markers.
    expect(
      JuneVoiceIdentity.verifyVoice('bn-in-x-sfg#female_1-local', 'bn female 1'),
      JuneVoiceGender.female,
    );
    expect(
      JuneVoiceIdentity.verifyVoice('bn-in-x-sfg#male_1-local', 'bn male 1'),
      JuneVoiceGender.male,
    );

    final voice = RyvoVoice(
      prefs,
      tts: _FakeTts(const <VoiceInfo>[
        VoiceInfo(
          voiceId: 'bn-in-x-sfg#male_1-local',
          name: 'bn-in-x-sfg#male_1-local',
          locale: 'bn-IN',
        ),
        VoiceInfo(
          voiceId: 'bn-in-x-sfg#female_1-local',
          name: 'bn-in-x-sfg#female_1-local',
          locale: 'bn-IN',
        ),
      ]),
    );
    await voice.refreshVoices();
    expect(voice.hasFemaleVoiceFor('bn-IN'), isTrue);
    expect(
      voice.voiceForLang('bn-IN')?.voice.voiceId,
      'bn-in-x-sfg#female_1-local',
    );

    // A device with ONLY male bn-IN voices: the limitation is REPORTED
    // — never a silent male "June" voice, and speech still works.
    final maleOnly = RyvoVoice(
      prefs,
      tts: _FakeTts(const <VoiceInfo>[
        VoiceInfo(
          voiceId: 'bn-in-x-sfg#male_1-local',
          name: 'bn-in-x-sfg#male_1-local',
          locale: 'bn-IN',
        ),
      ]),
    );
    await maleOnly.refreshVoices();
    expect(maleOnly.hasVoiceFor('bn-IN'), isTrue);
    expect(maleOnly.hasFemaleVoiceFor('bn-IN'), isFalse);
    expect(maleOnly.femaleVoiceForLang('bn-IN'), isNull);
    // The honest limitation note exists in all three languages.
    for (final lang in <String>['en', 'hi', 'bn']) {
      expect(JuneLang.femaleVoiceNote(lang), isNotEmpty);
    }
    // And the auto-select never persisted the male voice as June's.
    expect(maleOnly.voicePrefs.voiceId, isNot('bn-in-x-sfg#male_1-local'));
  });

  test('Gemini TTS voice is always female, even from corrupted preferences', () {
    // June's default Gemini voice is the verified female Gacrux
    // (documented female, mature, calm).
    expect(const GeminiTtsPrefs().voiceName, 'Gacrux');
    expect(JuneVoiceIdentity.geminiDefaultVoice, 'Gacrux');
    expect(JuneVoiceIdentity.isFemaleGeminiVoice('Gacrux'), isTrue);

    // A hand-edited / corrupted preference naming a MALE Gemini voice
    // (e.g. Puck) is sanitized back into the female registry.
    expect(
      GeminiTtsPrefs.fromJson(<String, dynamic>{'voiceName': 'Puck'}).voiceName,
      'Gacrux',
    );
    expect(
      GeminiTtsPrefs.fromJson(<String, dynamic>{
        'enabled': true,
        'voiceName': 'Charon',
      }).voiceName,
      'Gacrux',
    );
    // Legit female choices pass through untouched.
    expect(
      GeminiTtsPrefs.fromJson(<String, dynamic>{'voiceName': 'Aoede'}).voiceName,
      'Aoede',
    );
    expect(
      GeminiTtsPrefs.fromJson(<String, dynamic>{'voiceName': 'despina'}).voiceName,
      'Despina',
    );
    // Every voice offered in the registry is documented female.
    for (final v in RyvoGeminiTtsClient.femaleVoices) {
      expect(JuneVoiceIdentity.isFemaleGeminiVoice(v.voiceName), isTrue);
    }
    expect(JuneVoiceIdentity.isFemaleGeminiVoice('Puck'), isFalse);
    expect(JuneVoiceIdentity.isFemaleGeminiVoice('Orus'), isFalse);
  });

  test('Controller reports honestly when no verified female phone voice exists', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final june = JuneController(
      prefs: prefs,
      room: null,
      identity: JuneIdentityManager.openMode(),
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(
        prefs,
        tts: _FakeTts(const <VoiceInfo>[
          VoiceInfo(
            voiceId: 'en-in-x-ene-network', // known MALE
            name: 'en-in-x-ene-network',
            locale: 'en-IN',
            localService: false,
          ),
        ]),
      ),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: _MemSecrets()),
    );
    await june.init();
    expect(june.ttsStatusNote, 'Phone voice (no verified female voice)');
    june.dispose();
  });

  test('Voice identity is consistent across both June entry points', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());

    // Entry point 1: standalone June selects + persists the female voice.
    final standalone = RyvoVoice(
      prefs,
      tts: _FakeTts(const <VoiceInfo>[
        VoiceInfo(
          voiceId: 'en-in-x-ene-network',
          name: 'en-in-x-ene-network',
          locale: 'en-IN',
          localService: false,
        ),
        VoiceInfo(
          voiceId: 'en-in-x-ena-network',
          name: 'en-in-x-ena-network',
          locale: 'en-IN',
          localService: false,
        ),
      ]),
    );
    await standalone.refreshVoices();

    // Entry point 2: the Ryvo shell's June loads the SAME persisted
    // prefs — identical voice, identical verification.
    final shell = RyvoVoice(
      prefs,
      tts: _FakeTts(const <VoiceInfo>[
        VoiceInfo(
          voiceId: 'en-in-x-ene-network',
          name: 'en-in-x-ene-network',
          locale: 'en-IN',
          localService: false,
        ),
        VoiceInfo(
          voiceId: 'en-in-x-ena-network',
          name: 'en-in-x-ena-network',
          locale: 'en-IN',
          localService: false,
        ),
      ]),
    );
    await shell.refreshVoices();

    expect(shell.voicePrefs.voiceId, standalone.voicePrefs.voiceId);
    expect(
      shell.selectedVoice?.voice.voiceId,
      standalone.selectedVoice?.voice.voiceId,
    );
    expect(shell.selectedFemaleVerified, standalone.selectedFemaleVerified);
    expect(shell.selectedFemaleVerified, isTrue);
  });
}
