import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/june/sherpa_offline_engine.dart';
import 'package:ryvo/main.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecrets implements SecretStore {
  @override
  Future<void> deleteGeminiKey() async {}
  @override
  Future<void> deleteLegacyJunePrincipalPasscode() async {}
  @override
  Future<void> deletePairKeyHex() async {}
  @override
  Future<void> deletePassword() async {}
  @override
  Future<String?> readGeminiKey() async => null;
  @override
  Future<String?> readPairKeyHex() async => null;
  @override
  Future<String?> readPassword() async => null;
  @override
  Future<void> writeGeminiKey(String apiKey) async {}
  @override
  Future<void> writePairKeyHex(String k) async {}
  @override
  Future<void> writePassword(String password) async {}
}

class _NoopDiscovery implements RyvoDiscoveryService {
  final _d = StreamController<List<DiscoveredDevice>>.broadcast();
  final _e = StreamController<String>.broadcast();
  @override
  Stream<List<DiscoveredDevice>> get devicesStream => _d.stream;
  @override
  Stream<String> get errorsStream => _e.stream;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  void dispose() {
    _d.close();
    _e.close();
  }
}

class _CountingPhoneTts implements RyvoTtsBackend {
  int getVoicesCalls = 0;
  @override
  Future<List<VoiceInfo>> getVoices() async {
    getVoicesCalls++;
    return const <VoiceInfo>[
      VoiceInfo(
        voiceId: 'en-in-x-sfg#female_1-local',
        name: 'en-in-x-sfg#female_1-local',
        locale: 'en-IN',
      ),
    ];
  }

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

class _FakeOfflineTts implements OfflineTtsEngine {
  _FakeOfflineTts({required this.langs});
  final Set<String> langs;
  @override
  bool canSpeak(String lang) => langs.contains(lang);
  @override
  Future<bool> speak({
    required String text,
    required String lang,
    double speed = 1.0,
  }) async => true;
  @override
  Future<void> stop() async {}
  @override
  void dispose() {}
}

void main() {
  testWidgets(
    'RyvoApp keeps 1.6s splash screen with animated spinner before transitioning',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await RyvoPrefs.load();
      final ctrl = RyvoSessionController(
        prefs: prefs,
        secrets: _MemSecrets(),
        api: RyvoApiClient(
          httpClient: MockClient((_) async => http.Response('{}', 401)),
        ),
        discovery: _NoopDiscovery(),
      );

      await tester.pumpWidget(
        RyvoApp(controller: ctrl, enableRoomTimers: true),
      );
      await ctrl.boot();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey<String>('gate-boot')), findsOneWidget);
      final rotStart = tester
          .widget<RotationTransition>(find.byType(RotationTransition).first)
          .turns
          .value;
      await tester.pump(const Duration(milliseconds: 500));
      final rotNext = tester
          .widget<RotationTransition>(find.byType(RotationTransition).first)
          .turns
          .value;
      expect(rotNext, isNot(equals(rotStart)));

      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const ValueKey<String>('gate-boot')), findsNothing);
      expect(find.byKey(const ValueKey<String>('gate-signin')), findsOneWidget);
    },
  );

  test(
    'JuneController.init skips Android TTS getVoices when offline TTS is ready',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await RyvoPrefs.load();
      final phoneTts = _CountingPhoneTts();
      final june = JuneController(
        prefs: prefs,
        room: null,
        memoryStore: JuneMemoryStore(prefs),
        voice: RyvoVoice(prefs, tts: phoneTts),
        gemini: RyvoGeminiClient(prefs: prefs, secrets: _MemSecrets()),
        offlineTts: _FakeOfflineTts(langs: const <String>{'en'}),
      );
      await june.init();
      expect(phoneTts.getVoicesCalls, 0);
      expect(june.ttsStatusNote, contains('Offline voice ready'));
      june.dispose();
    },
  );

  test(
    'JuneController.init queries Android TTS voices when no offline TTS is installed',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await RyvoPrefs.load();
      final phoneTts = _CountingPhoneTts();
      final june = JuneController(
        prefs: prefs,
        room: null,
        memoryStore: JuneMemoryStore(prefs),
        voice: RyvoVoice(prefs, tts: phoneTts),
        gemini: RyvoGeminiClient(prefs: prefs, secrets: _MemSecrets()),
        offlineTts: _FakeOfflineTts(langs: const <String>{}),
      );
      await june.init();
      expect(phoneTts.getVoicesCalls, 1);
      june.dispose();
    },
  );
}
