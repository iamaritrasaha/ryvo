import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/june/sherpa_offline_engine.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/ui/widgets/june_voice_input_bar.dart';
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

class _FakeStt implements OfflineSttEngine {
  double nextAmp = 0.0;
  int calls = 0;

  @override
  bool canTranscribe(String lang) => true;
  @override
  Future<bool> ensureMicPermission() async => true;
  @override
  Future<double> getMicAmplitude() async {
    calls++;
    nextAmp = 0.1 + ((calls % 9) / 10.0);
    return nextAmp;
  }

  @override
  Future<bool> openAppSettings() async => false;
  @override
  Future<OfflineSttStartResult> startRecording() async =>
      const OfflineSttStartResult(ok: true);
  @override
  Future<OfflineSttTranscribeResult> stopAndTranscribe(String lang) async =>
      const OfflineSttTranscribeResult(text: 'ok');
  @override
  Future<void> cancel() async {}
  @override
  void dispose() {}
}

void main() {
  testWidgets(
    'Mic level polling updates micMeter without rebuilding June screen/chat list',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await RyvoPrefs.load();
      final stt = _FakeStt();
      final june = JuneController(
        prefs: prefs,
        room: null,
        memoryStore: JuneMemoryStore(prefs),
        voice: RyvoVoice(prefs),
        gemini: RyvoGeminiClient(prefs: prefs, secrets: _MemSecrets()),
        offlineStt: stt,
      );
      await june.init();

      var screenBuilds = 0;
      var meterUpdates = 0;
      june.micMeter.addListener(() => meterUpdates++);

      final inputCtrl = TextEditingController();
      final scrollCtrl = ScrollController();

      await tester.pumpWidget(
        MaterialApp(
          theme: RyvoTheme.light(),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: june,
              builder: (context, _) {
                screenBuilds++;
                return Column(
                  children: <Widget>[
                    JuneVoiceModeStrip(june: june),
                    Expanded(
                      child: JuneChatList(
                        june: june,
                        scrollController: scrollCtrl,
                      ),
                    ),
                    JuneVoiceInputBar(
                      june: june,
                      inputController: inputCtrl,
                      onSend: () {},
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      await june.startPushToTalk();
      await tester.pump();
      final buildsAfterStart = screenBuilds;
      final meterBeforeTicks = meterUpdates;

      // Advance ~10 mic ticks (66 ms each).
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 70));
      }

      expect(stt.calls, greaterThanOrEqualTo(8));
      expect(meterUpdates, greaterThan(meterBeforeTicks));
      expect(screenBuilds, buildsAfterStart);
      expect(june.micAmplitude, greaterThan(0.0));
      expect(june.micLevels.last, june.micAmplitude);

      await june.cancelPushToTalk();
      inputCtrl.dispose();
      scrollCtrl.dispose();
      june.dispose();
    },
  );
}
