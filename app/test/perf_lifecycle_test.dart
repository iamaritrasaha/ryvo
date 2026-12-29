import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ryvo/data/room_state.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/june/sherpa_offline_engine.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecrets implements SecretStore {
  String? pw;
  @override
  Future<void> deleteGeminiKey() async {}
  @override
  Future<void> deleteLegacyJunePrincipalPasscode() async {}
  @override
  Future<void> deletePairKeyHex() async {}
  @override
  Future<void> deletePassword() async => pw = null;
  @override
  Future<String?> readGeminiKey() async => null;
  @override
  Future<String?> readPairKeyHex() async => null;
  @override
  Future<String?> readPassword() async => pw;
  @override
  Future<void> writeGeminiKey(String apiKey) async {}
  @override
  Future<void> writePairKeyHex(String k) async {}
  @override
  Future<void> writePassword(String password) async => pw = password;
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

class _CountingSse implements RyvoEventStream {
  final eventsCtrl = StreamController<SseEvent>.broadcast();
  final unauthCtrl = StreamController<void>.broadcast();
  final discCtrl = StreamController<void>.broadcast();
  int connectCalls = 0;
  int disconnectCalls = 0;
  int kickCalls = 0;

  @override
  Stream<SseEvent> get events => eventsCtrl.stream;
  @override
  Stream<void> get onUnauthorized => unauthCtrl.stream;
  @override
  Stream<void> get onDisconnected => discCtrl.stream;
  @override
  void connect({
    required String baseUrl,
    required String username,
    required String password,
  }) {
    connectCalls++;
  }

  @override
  void disconnect() {
    disconnectCalls++;
  }

  @override
  void kick() {
    kickCalls++;
  }

  @override
  void dispose() {
    eventsCtrl.close();
    unauthCtrl.close();
    discCtrl.close();
  }
}

class _FakePhoneTts implements RyvoTtsBackend {
  int stopCalls = 0;
  @override
  Future<List<VoiceInfo>> getVoices() async => const <VoiceInfo>[];
  @override
  Future<bool> speak({
    required String text,
    required String locale,
    required double rate,
    required double pitch,
    VoiceInfo? voice,
  }) async => true;
  @override
  Future<void> stop() async {
    stopCalls++;
  }
}

class _FakeOfflineVoice implements OfflineTtsEngine, OfflineSttEngine {
  int cancelCalls = 0;
  int stopTtsCalls = 0;
  int ampCalls = 0;

  @override
  bool canSpeak(String lang) => true;
  @override
  bool canTranscribe(String lang) => true;
  @override
  Future<bool> ensureMicPermission() async => true;
  @override
  Future<double> getMicAmplitude() async {
    ampCalls++;
    return 0.4;
  }

  @override
  Future<bool> openAppSettings() async => false;
  @override
  Future<OfflineSttStartResult> startRecording() async =>
      const OfflineSttStartResult(ok: true);
  @override
  Future<OfflineSttTranscribeResult> stopAndTranscribe(String lang) async =>
      const OfflineSttTranscribeResult(text: 'hi');
  @override
  Future<bool> speak({
    required String text,
    required String lang,
    double speed = 1.0,
  }) async => true;
  @override
  Future<void> stop() async {
    stopTtsCalls++;
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
  }

  @override
  void dispose() {}
}

void main() {
  test(
    'RyvoRoomController pauses SSE/watchdogs in background and reconnects + refreshes on resume',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await RyvoPrefs.load();
      final secrets = _MemSecrets();
      var getRequests = 0;
      final client = MockClient((req) async {
        getRequests++;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'name': 'Relay 1',
            'value': true,
            'state': 'ON',
          }),
          200,
        );
      });
      final session = RyvoSessionController(
        prefs: prefs,
        secrets: secrets,
        api: RyvoApiClient(httpClient: client),
        discovery: _NoopDiscovery(),
      );
      final attached = await session.attachMockHttpSessionForTest(
        baseUrl: 'http://192.168.1.50',
        username: 'admin',
        password: 'pw',
        deviceName: 'Ryvo Room 1',
      );
      expect(attached, isTrue);

      final sse = _CountingSse();
      final room = RyvoRoomController(
        session: session,
        sse: sse,
        enableTimers: true,
      );
      var notifications = 0;
      room.addListener(() => notifications++);

      room.start();
      expect(sse.connectCalls, 1);
      expect(room.isPaused, isFalse);

      // Simulate pause: disconnects SSE and suppresses disconnect notifications.
      room.handleAppPaused();
      expect(room.isPaused, isTrue);
      expect(sse.disconnectCalls, 1);
      notifications = 0;
      sse.discCtrl.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(notifications, 0);

      // Second pause is a no-op.
      room.handleAppPaused();
      expect(sse.disconnectCalls, 1);

      // Resume reconnects SSE and triggers a state refresh.
      final getsBeforeResume = getRequests;
      room.handleAppResumed();
      expect(room.isPaused, isFalse);
      expect(sse.connectCalls, 2);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(getRequests, greaterThan(getsBeforeResume));

      // Duplicate disconnect events don't spam notifyListeners.
      notifications = 0;
      sse.discCtrl.add(null);
      sse.discCtrl.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(notifications, 1);
      expect(room.state.connStatus, LiveConnStatus.reconnecting);

      room.dispose();
      session.dispose();
      sse.dispose();
    },
  );

  test(
    'JuneController.handleAppPaused cancels recording, stops polling, and stops TTS',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await RyvoPrefs.load();
      final secrets = _MemSecrets();
      final phoneTts = _FakePhoneTts();
      final offline = _FakeOfflineVoice();
      final june = JuneController(
        prefs: prefs,
        room: null,
        memoryStore: JuneMemoryStore(prefs),
        voice: RyvoVoice(prefs, tts: phoneTts),
        gemini: RyvoGeminiClient(prefs: prefs, secrets: secrets),
        offlineTts: offline,
        offlineStt: offline,
      );
      await june.init();

      await june.startPushToTalk();
      expect(june.listening, isTrue);

      await june.handleAppPaused();
      expect(june.listening, isFalse);
      expect(offline.cancelCalls, 1);
      expect(offline.stopTtsCalls, greaterThanOrEqualTo(1));
      expect(phoneTts.stopCalls, greaterThanOrEqualTo(1));

      final ampsAfterPause = offline.ampCalls;
      await Future<void>.delayed(const Duration(milliseconds: 160));
      expect(offline.ampCalls, ampsAfterPause);

      june.dispose();
    },
  );
}
