import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/offline_model_manifest.dart';
import 'package:ryvo/june/offline_model_manager.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/june/sherpa_offline_engine.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/ui/widgets/june_voice_input_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecrets implements SecretStore {
  String? password;
  String? geminiKey;
  String? pairKey;
  @override
  Future<void> deleteGeminiKey() async => geminiKey = null;
  @override
  Future<void> deletePairKeyHex() async => pairKey = null;
  @override
  Future<void> deletePassword() async => password = null;
  @override
  Future<void> deleteLegacyJunePrincipalPasscode() async {}
  @override
  Future<String?> readGeminiKey() async => geminiKey;
  @override
  Future<String?> readPairKeyHex() async => pairKey;
  @override
  Future<String?> readPassword() async => password;
  @override
  Future<void> writeGeminiKey(String apiKey) async => geminiKey = apiKey;
  @override
  Future<void> writePairKeyHex(String k) async => pairKey = k;
  @override
  Future<void> writePassword(String password) async => this.password = password;
}

class _FakePhoneTts implements RyvoTtsBackend {
  final List<String> spoken = <String>[];
  int stopCalls = 0;

  @override
  Future<List<VoiceInfo>> getVoices() async => const <VoiceInfo>[
    VoiceInfo(
      voiceId: 'en-in-x-sfg#female_1-local',
      name: 'en-in-x-sfg#female_1-local',
      locale: 'en-IN',
    ),
    VoiceInfo(
      voiceId: 'hi-in-x-hia#female_1-local',
      name: 'hi-in-x-hia#female_1-local',
      locale: 'hi-IN',
    ),
  ];

  @override
  Future<bool> speak({
    required String text,
    required String locale,
    required double rate,
    required double pitch,
    VoiceInfo? voice,
  }) async {
    spoken.add(text);
    return true;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }
}

class _FakeOfflineTts implements OfflineTtsEngine {
  _FakeOfflineTts({this.installedLangs = const <String>{}, this.shouldFail = false});

  final Set<String> installedLangs;
  final bool shouldFail;
  final List<String> spoken = <String>[];
  int stopCalls = 0;
  Completer<bool>? pendingSpeak;

  @override
  bool canSpeak(String lang) => installedLangs.contains(lang);

  @override
  Future<bool> speak({
    required String text,
    required String lang,
    double speed = 1.0,
  }) async {
    spoken.add('$lang:$text');
    final p = pendingSpeak;
    if (p != null) {
      return p.future;
    }
    return !shouldFail;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    final p = pendingSpeak;
    if (p != null && !p.isCompleted) {
      p.complete(false);
    }
  }

  @override
  void dispose() {}
}

class _FakeOfflineStt implements OfflineSttEngine {
  _FakeOfflineStt({
    this.installedLangs = const <String>{},
    this.transcript,
    this.startError = '',
    this.transcribeError = '',
  });

  final Set<String> installedLangs;
  final String? transcript;
  final String startError;
  final String transcribeError;
  int startCalls = 0;
  int cancelCalls = 0;

  @override
  bool canTranscribe(String lang) => installedLangs.contains(lang);

  @override
  Future<bool> ensureMicPermission() async => true;

  @override
  Future<double> getMicAmplitude() async => 0.4;

  @override
  Future<bool> openAppSettings() async => true;

  @override
  Future<OfflineSttStartResult> startRecording() async {
    startCalls++;
    if (startError.isNotEmpty) {
      return OfflineSttStartResult(
        ok: false,
        permissionDenied: startError.toLowerCase().contains('permission'),
        error: startError,
      );
    }
    return const OfflineSttStartResult(ok: true);
  }

  @override
  Future<OfflineSttTranscribeResult> stopAndTranscribe(String lang) async {
    if (transcribeError.isNotEmpty) {
      return OfflineSttTranscribeResult(error: transcribeError);
    }
    return OfflineSttTranscribeResult(text: transcript);
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
  }

  @override
  void dispose() {}
}

class _StubHasher implements FileSha256Hasher {
  _StubHasher(this.digest);
  final String digest;
  @override
  Future<String?> sha256Hex(String filePath) async => digest;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Manifest locks final 3 TTS + 3 STT models with HTTPS & SHA-256 and no espeak-ng', () {
    expect(OfflineModelManifest.all.length, 6);
    expect(OfflineModelManifest.ttsEn.id, 'tts_en_kokoro_af_bella');
    expect(OfflineModelManifest.ttsEn.speakerId, 2);
    expect(OfflineModelManifest.ttsEn.files.single.skipPrefixes, contains('espeak-ng-data/'));
    expect(OfflineModelManifest.ttsHi.id, 'tts_hi_supertonic3_sid0');
    expect(OfflineModelManifest.ttsHi.speakerId, 0);
    expect(OfflineModelManifest.ttsHi.supertonicLang, 'hi');
    expect(OfflineModelManifest.ttsBn.id, 'tts_bn_coqui_custom_female');
    expect(OfflineModelManifest.ttsBn.speakerId, 0);

    final hexRe = RegExp(r'^[0-9a-f]{64}$');
    for (final spec in OfflineModelManifest.all) {
      for (final f in spec.files) {
        expect(Uri.parse(f.url).scheme, 'https');
        expect(f.sizeBytes, greaterThan(0));
        expect(hexRe.hasMatch(f.sha256), isTrue);
      }
    }
  });

  test('Safe TAR extraction rejects path traversal and strips espeak-ng-data/', () async {
    final tmp = await Directory.systemTemp.createTemp('ryvo_tar_test_');
    addTearDown(() => tmp.delete(recursive: true));

    // Traversal attack rejected.
    final evil = Archive()
      ..addFile(ArchiveFile.string('pkg/../../evil.txt', 'nope'));
    final evilErr = OfflineModelManager.extractTarBytesSafely(
      tarBytes: TarEncoder().encode(evil),
      destDirPath: tmp.path,
      stripPrefix: 'pkg/',
    );
    expect(evilErr, isNotNull);
    expect(evilErr, contains('unsafe'));

    // Normal extraction skips espeak-ng-data/.
    final good = Archive()
      ..addFile(ArchiveFile.string('pkg/model.int8.onnx', 'weights'))
      ..addFile(ArchiveFile.string('pkg/espeak-ng-data/phontab', 'gpl'));
    final okErr = OfflineModelManager.extractTarBytesSafely(
      tarBytes: TarEncoder().encode(good),
      destDirPath: tmp.path,
      stripPrefix: 'pkg/',
      skipPrefixes: const <String>['espeak-ng-data/'],
    );
    expect(okErr, isNull);
    expect(File('${tmp.path}/model.int8.onnx').existsSync(), isTrue);
    expect(File('${tmp.path}/espeak-ng-data/phontab').existsSync(), isFalse);
  });

  test('Downloader rejects SHA-256 mismatch and succeeds on verified download', () async {
    final tmp = await Directory.systemTemp.createTemp('ryvo_dl_test_');
    addTearDown(() => tmp.delete(recursive: true));

    final goodHash = 'a' * 64;
    final badHash = 'b' * 64;
    final spec = OfflineModelSpec(
      id: 'test_model',
      kind: OfflineModelKind.stt,
      lang: 'en',
      displayName: 'Test',
      voiceLabel: 'test',
      licenseSummary: 'MIT',
      licenseNote: 'test',
      installDirName: 'test_dir',
      files: <OfflineModelFile>[
        OfflineModelFile(
          url: 'https://example.com/model.bin',
          relativePath: 'model.bin',
          sizeBytes: 5,
          sha256: goodHash,
        ),
      ],
      requiredPaths: const <String>['model.bin'],
    );

    final badMgr = OfflineModelManager(
      modelsDirProvider: () async => tmp.path,
      httpClientFactory: () => MockClient((_) async => http.Response('hello', 200)),
      hasher: _StubHasher(badHash),
    );
    expect(await badMgr.downloadAndInstall(spec), isFalse);
    expect(badMgr.statusOf(spec.id).state, OfflineModelState.error);
    expect(badMgr.isInstalled(spec), isFalse);

    final goodMgr = OfflineModelManager(
      modelsDirProvider: () async => tmp.path,
      httpClientFactory: () => MockClient((_) async => http.Response('hello', 200)),
      hasher: _StubHasher(goodHash),
    );
    expect(await goodMgr.downloadAndInstall(spec), isTrue);
    expect(goodMgr.statusOf(spec.id).state, OfflineModelState.installed);
    await goodMgr.deleteModel(spec);
    expect(goodMgr.isInstalled(spec), isFalse);
  });

  test('Audio PCM16 conversion and sentence splitting handle EN/HI/BN punctuation', () {
    final samples = Float32List.fromList(<double>[0.0, 0.5, -0.5, 1.0, -1.0]);
    final pcm = float32ToPcm16(samples);
    final back = pcm16ToFloat32(pcm);
    expect(back.length, samples.length);
    for (var i = 0; i < samples.length; i++) {
      expect((back[i] - samples[i]).abs(), lessThan(0.002));
    }

    expect(splitForTts('First. Second? Third!').length, 3);
    expect(splitForTts('नमस्ते। लाइट चालू कर दी।').length, 2);
    expect(splitForTts('নমস্কার। লাইট চালু করেছি।').length, 2);
  });

  test('OfflineVoicePrefs normalizes invalid language codes', () {
    final p = OfflineVoicePrefs.fromJson(<String, dynamic>{'enabled': false, 'sttLang': 'fr'});
    expect(p.enabled, isFalse);
    expect(p.sttLang, 'en');
    expect(p.copyWith(sttLang: 'BN').sttLang, 'bn');
  });

  test('Push-to-talk interrupts speech, keeps switch confirmations, and falls back to phone voice', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final secrets = _MemSecrets()..geminiKey = 'AIzaTestKeyKeptForChat';

    final phoneTts = _FakePhoneTts();
    final offTts = _FakeOfflineTts(installedLangs: const <String>{'en'});
    final offStt = _FakeOfflineStt(
      installedLangs: const <String>{'en'},
      transcript: 'turn on everything',
    );
    final june = JuneController(
      prefs: prefs,
      room: null,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs, tts: phoneTts),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: secrets),
      offlineTts: offTts,
      offlineStt: offStt,
    );
    await june.init();

    // Existing Gemini chat key is preserved even though Gemini TTS was removed.
    expect(june.gemini.hasKey, isTrue);

    // Missing Hindi offline TTS falls back strictly to Android phone voice.
    await june.previewOfflineVoice('hi');
    expect(phoneTts.spoken.length, 1);

    // Offline TTS speaks English and can be interrupted cleanly by push-to-talk.
    offTts.pendingSpeak = Completer<bool>();
    await june.send('hello');
    await Future<void>.delayed(Duration.zero);
    expect(offTts.spoken, isNotEmpty);

    await june.startPushToTalk();
    expect(offTts.stopCalls, greaterThanOrEqualTo(1));
    expect(phoneTts.stopCalls, greaterThanOrEqualTo(1));
    expect(june.listening, isTrue);

    // Release push-to-talk with "turn on everything" -> routes through JuneController.send()
    // so confirmation / controller guard still applies.
    await june.stopPushToTalk();
    expect(june.listening, isFalse);
    expect(june.messages.last.fromUser, isFalse);
    expect(june.messages.last.text.toLowerCase(), contains('controller'));

    // Failing offline TTS falls back to phone voice (not Gemini).
    final failOffTts = _FakeOfflineTts(installedLangs: const <String>{'en'}, shouldFail: true);
    final phoneTts2 = _FakePhoneTts();
    final june2 = JuneController(
      prefs: prefs,
      room: null,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs, tts: phoneTts2),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: secrets),
      offlineTts: failOffTts,
    );
    await june2.init();
    await june2.send('hello');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(failOffTts.spoken.length, 1);
    expect(phoneTts2.spoken.length, 1);

    // Interrupting offline TTS must NOT trigger phone-voice fallback.
    final intOffTts = _FakeOfflineTts(installedLangs: const <String>{'en'});
    final phoneTts3 = _FakePhoneTts();
    final june3 = JuneController(
      prefs: prefs,
      room: null,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs, tts: phoneTts3),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: secrets),
      offlineTts: intOffTts,
    );
    await june3.init();
    intOffTts.pendingSpeak = Completer<bool>();
    await june3.send('hello');
    await Future<void>.delayed(Duration.zero);
    await june3.stopAllVoice();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(phoneTts3.spoken, isEmpty);

    june.dispose();
    june2.dispose();
    june3.dispose();
  });

  test('Automatic phone-voice fallback prefers installed local voice matching language', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final voice = RyvoVoice(
      prefs,
      tts: _MixedLocalRemoteTts(),
    );
    await voice.refreshVoices();

    // Even if a stale remote voiceId was saved, automatic fallback selects the
    // installed offline/local voice matching the reply language.
    await voice.setPrefs(const VoicePrefs(voiceId: 'en-in-x-ena-network'));
    expect(voice.selectedVoice?.voice.voiceId, 'en-in-x-sfg#female_1-local');
    expect(voice.voiceForLang('hi-IN')?.voice.voiceId, 'hi-in-x-hia-local');
    expect(voice.voiceForLang('bn-IN')?.voice.voiceId, 'bn-in-x-bnf#female_1-local');
    expect(OfflineModelManifest.ttsEn.displayName, 'English');
    expect(OfflineModelManifest.ttsHi.displayName, 'Hindi');
    expect(OfflineModelManifest.ttsBn.displayName, 'Bengali');
  });

  testWidgets('Google speech recognition is never called; missing model & errors render clearly', (tester) async {
    var googleSttCalls = 0;
    const googleChannel = MethodChannel('com.iamaritrasaha.ryvo/stt');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(googleChannel, (call) async {
          googleSttCalls++;
          fail('Google speech recognition channel must NEVER be called: ${call.method}');
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(googleChannel, null);
    });

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final secrets = _MemSecrets();
    final offStt = _FakeOfflineStt(installedLangs: const <String>{});
    final june = JuneController(
      prefs: prefs,
      room: null,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs, tts: _FakePhoneTts()),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: secrets),
      offlineStt: offStt,
    );
    await june.init();
    final inputCtrl = TextEditingController();
    addTearDown(inputCtrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: RyvoTheme.dark(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: june,
            builder: (context, _) => JuneVoiceInputBar(
              june: june,
              inputController: inputCtrl,
              onSend: () {},
            ),
          ),
        ),
      ),
    );

    // Tapping mic with missing English speech model NEVER calls Google STT and
    // shows "Download English speech model" with a Download button.
    await tester.tap(find.byKey(const ValueKey<String>('june-mic-button')));
    await tester.pumpAndSettle();
    expect(googleSttCalls, 0);
    expect(june.sttUiState, JuneSttUiState.modelMissing);
    expect(find.text('Download English speech model'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);

    // Switch to Hindi missing model: prompt updates to Hindi.
    await june.setOfflineVoicePrefs(june.offlineVoicePrefs.copyWith(sttLang: 'hi'));
    await tester.tap(find.byKey(const ValueKey<String>('june-mic-button')));
    await tester.pumpAndSettle();
    expect(googleSttCalls, 0);
    expect(find.text('Download Hindi speech model'), findsOneWidget);

    // Switch back to English for permission & transcription error checks.
    await june.setOfflineVoicePrefs(june.offlineVoicePrefs.copyWith(sttLang: 'en'));

    // Error state shows real reason.
    final errJune = JuneController(
      prefs: prefs,
      room: null,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs, tts: _FakePhoneTts()),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: secrets),
      offlineStt: _FakeOfflineStt(
        installedLangs: const <String>{'en'},
        startError: 'Microphone permission denied. Allow mic access in Android Settings.',
      ),
    );
    await errJune.init();
    await errJune.startPushToTalk();
    expect(errJune.sttUiState, JuneSttUiState.error);
    expect(errJune.micPermissionDenied, isTrue);
    expect(errJune.sttError, contains('Microphone permission denied'));

    // Transcription failure surfaces the real reason.
    final txErrJune = JuneController(
      prefs: prefs,
      room: null,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs, tts: _FakePhoneTts()),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: secrets),
      offlineStt: _FakeOfflineStt(
        installedLangs: const <String>{'en'},
        transcribeError: 'Could not load English speech model.',
      ),
    );
    await txErrJune.init();
    await txErrJune.startPushToTalk();
    expect(txErrJune.sttUiState, JuneSttUiState.listening);
    await txErrJune.stopPushToTalk();
    expect(txErrJune.sttUiState, JuneSttUiState.error);
    expect(txErrJune.sttError, contains('Could not load English speech model'));
    txErrJune.dispose();

    // Also fail if any Google RecognizerIntent reference remains in app source.
    final mainActivity = File('android/app/src/main/kotlin/com/iamaritrasaha/ryvo/MainActivity.kt').readAsStringSync();
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(mainActivity, isNot(contains('RecognizerIntent')));
    expect(mainActivity, isNot(contains('com.iamaritrasaha.ryvo/stt')));
    expect(manifest, isNot(contains('RECOGNIZE_SPEECH')));
    expect(manifest, isNot(contains('RecognitionService')));

    june.dispose();
    errJune.dispose();
  });

  test('Low-storage check reports clear error without starting network download', () async {
    final tmp = await Directory.systemTemp.createTemp('ryvo_low_disk_');
    addTearDown(() => tmp.delete(recursive: true));
    final lowDiskMgr = OfflineModelManager(
      modelsDirProvider: () async => tmp.path,
      freeBytesProvider: () async => 1024, // 1 KB available
      httpClientFactory: () => MockClient((_) async {
        fail('Should not hit network when storage is insufficient');
      }),
    );
    expect(await lowDiskMgr.downloadAndInstall(OfflineModelManifest.sttEn), isFalse);
    expect(lowDiskMgr.statusOf(OfflineModelManifest.sttEn.id).state, OfflineModelState.error);
    expect(lowDiskMgr.statusOf(OfflineModelManifest.sttEn.id).error, contains('Not enough storage'));
  });
}

class _MixedLocalRemoteTts implements RyvoTtsBackend {
  @override
  Future<List<VoiceInfo>> getVoices() async => const <VoiceInfo>[
    VoiceInfo(
      voiceId: 'en-in-x-ena-network',
      name: 'en-in-x-ena-network',
      locale: 'en-IN',
      localService: false,
    ),
    VoiceInfo(
      voiceId: 'en-in-x-sfg#female_1-local',
      name: 'en-in-x-sfg#female_1-local',
      locale: 'en-IN',
      localService: true,
    ),
    VoiceInfo(
      voiceId: 'hi-in-x-hia-network',
      name: 'hi-in-x-hia-network',
      locale: 'hi-IN',
      localService: false,
    ),
    VoiceInfo(
      voiceId: 'hi-in-x-hia-local',
      name: 'hi-in-x-hia-local',
      locale: 'hi-IN',
      localService: true,
    ),
    VoiceInfo(
      voiceId: 'bn-in-x-bnf#female_1-local',
      name: 'bn-in-x-bnf#female_1-local',
      locale: 'bn-IN',
      localService: true,
    ),
  ];

  @override
  Future<bool> speak({
    required String text,
    required String locale,
    required double rate,
    required double pitch,
    VoiceInfo? voice,
  }) async => true;

  @override
  Future<void> stop() async {}
}
