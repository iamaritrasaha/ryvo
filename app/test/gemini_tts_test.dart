import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_gemini_tts.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/widgets/june_settings_sections.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecrets implements SecretStore {
  String? pw = 'p';
  String? gk = 'test-key-123';
  String? pk;
  @override
  Future<void> deleteGeminiKey() async => gk = null;
  @override
  Future<void> deletePairKeyHex() async => pk = null;
  String? junePass;
  @override
  Future<String?> readJunePrincipalPasscode() async => junePass;
  @override
  Future<void> writeJunePrincipalPasscode(String p) async => junePass = p;
  @override
  Future<void> deleteJunePrincipalPasscode() async => junePass = null;
  @override
  Future<void> deletePassword() async => pw = null;
  @override
  Future<String?> readGeminiKey() async => gk;
  @override
  Future<String?> readPairKeyHex() async => pk;
  @override
  Future<String?> readPassword() async => pw;
  @override
  Future<void> writeGeminiKey(String k) async => gk = k;
  @override
  Future<void> writePairKeyHex(String k) async => pk = k;
  @override
  Future<void> writePassword(String p) async => pw = p;
}

class _FakePlayer implements RyvoWavPlayer {
  final List<Uint8List> played = <Uint8List>[];
  @override
  Future<bool> playWav(Uint8List wavBytes) async {
    played.add(wavBytes);
    return true;
  }

  @override
  Future<void> stop() async {}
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

class _NoopSse implements RyvoEventStream {
  final _ev = StreamController<SseEvent>.broadcast();
  final _u = StreamController<void>.broadcast();
  final _d = StreamController<void>.broadcast();
  @override
  Stream<SseEvent> get events => _ev.stream;
  @override
  Stream<void> get onUnauthorized => _u.stream;
  @override
  Stream<void> get onDisconnected => _d.stream;
  @override
  void connect({required String baseUrl, required String username, required String password}) {}
  @override
  void kick() {}
  @override
  void disconnect() {}
  @override
  void dispose() {
    _ev.close();
    _u.close();
    _d.close();
  }
}

void main() {
  test('ensureWavBytes wraps raw L16 PCM in a 44-byte RIFF/WAVE header', () {
    final pcm = Uint8List.fromList(<int>[0, 1, 2, 3, 4, 5]);
    final wav = RyvoGeminiTtsClient.ensureWavBytes(pcm, 'audio/L16;rate=24000');
    expect(wav.length, 50);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    expect(RyvoGeminiTtsClient.ensureWavBytes(wav, 'audio/wav'), same(wav));
  });

  test('uses HTTPS, x-goog-api-key header, speechMetadata fallback, cache, and 429 cooldown', () async {
    var calls = 0;
    var mode = 'strip_style';
    var now = DateTime(2026, 12, 26, 12, 0);
    final secrets = _MemSecrets();
    final player = _FakePlayer();
    final mock = MockClient((req) async {
      calls++;
      expect(req.url.scheme, 'https');
      expect(req.url.queryParameters.containsKey('key'), isFalse);
      expect(req.headers['x-goog-api-key'], 'test-key-123');
      expect(req.url.path, contains('gemini-3.8-flash-lite-tts'));
      expect(req.followRedirects, isFalse);

      if (mode == 'strip_style' && req.body.contains('speechMetadata')) {
        return http.Response('{"error":{"message":"Unknown field speechMetadata"}}', 400);
      }
      if (mode == 'rate_limit') {
        return http.Response('{"error":{"message":"rate limit"}}', 429);
      }
      if (mode == 'offline') {
        throw const SocketException('no internet');
      }
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final gen = body['generationConfig'] as Map<String, dynamic>;
      expect(gen['responseModalities'], <String>['AUDIO']);
      final vName = gen['speechConfig']['voiceConfig']['prebuiltVoiceConfig']['voiceName'];
      expect(vName, 'Aoede');

      final pcm = base64Encode(Uint8List.fromList(<int>[0, 0, 1, 0]));
      return http.Response(
        jsonEncode(<String, dynamic>{
          'candidates': <Map<String, dynamic>>[
            <String, dynamic>{
              'content': <String, dynamic>{
                'parts': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'inlineData': <String, dynamic>{
                      'mimeType': 'audio/L16;rate=24000',
                      'data': pcm,
                    },
                  },
                ],
              },
            },
          ],
        }),
        200,
      );
    });

    final client = RyvoGeminiTtsClient(
      secrets: secrets,
      httpClient: mock,
      player: player,
      nowFn: () => now,
    );

    // 1. Retries once without speechMetadata on HTTP 400, caches result
    final r1 = await client.speakAndPlay(
      text: 'Hello room',
      voiceName: 'Aoede',
      useCache: true,
    );
    expect(r1.ok, isTrue);
    expect(calls, 2);
    expect(player.played.length, 1);

    // 2. Cache hit does not hit network
    final r2 = await client.speakAndPlay(
      text: 'Hello room',
      voiceName: 'Aoede',
      useCache: true,
    );
    expect(r2.ok, isTrue);
    expect(calls, 2);

    // 3. Secret-like text is never sent to Google
    final rSec = await client.synthesize(
      text: 'My password is 1234',
      voiceName: 'Aoede',
    );
    expect(rSec.ok, isFalse);
    expect(rSec.reason, GeminiTtsFallbackReason.sensitiveText);
    expect(calls, 2);

    // 4. 429 triggers 45s cooldown
    mode = 'rate_limit';
    final r429 = await client.synthesize(text: 'Another reply', voiceName: 'Aoede');
    expect(r429.ok, isFalse);
    expect(r429.reason, GeminiTtsFallbackReason.rateLimited);
    expect(client.isCoolingDown, isTrue);
    final rCool = await client.synthesize(text: 'During cooldown', voiceName: 'Aoede');
    expect(rCool.reason, GeminiTtsFallbackReason.rateLimited);
    expect(calls, 3); // no extra HTTP request during cooldown

    // 5. After cooldown, offline SocketException returns offline fallback
    now = now.add(const Duration(seconds: 50));
    mode = 'offline';
    final rOff = await client.synthesize(text: 'After cooldown', voiceName: 'Aoede');
    expect(rOff.ok, isFalse);
    expect(rOff.reason, GeminiTtsFallbackReason.offline);
  });

  test('has 8 curated female voices and EN/HI/BN native-script samples', () {
    expect(RyvoGeminiTtsClient.femaleVoices.length, 8);
    expect(RyvoGeminiTtsClient.previewLanguages.keys, containsAll(<String>['en', 'hi', 'bn']));
    expect(RyvoGeminiTtsClient.previewLanguages['hi']!.sample, contains('नमस्ते'));
    expect(RyvoGeminiTtsClient.previewLanguages['bn']!.sample, contains('নমস্কার'));
  });

  testWidgets('Voice settings card discloses Google privacy, pricing, and EN/HI/BN preview chips', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await RyvoPrefs.load();
    final secrets = _MemSecrets();
    final session = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(httpClient: MockClient((_) async => http.Response('{}', 200))),
      discovery: _NoopDiscovery(),
    );
    final room = RyvoRoomController(session: session, sse: _NoopSse(), enableTimers: false);
    final june = JuneController(
      prefs: prefs,
      room: room,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(
        prefs: prefs,
        secrets: secrets,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => SingleChildScrollView(
              child: Column(
                children: buildJuneSettingsSections(context: context, june: june),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('gemini-3.8-flash-lite-tts'), findsWidgets);
    expect(find.textContaining("Google's Gemini API"), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(find.text('हिंदी'), findsOneWidget);
    expect(find.text('বাংলা'), findsOneWidget);
    expect(find.text('Aoede'), findsOneWidget);
    expect(find.text('Despina'), findsOneWidget);
    june.dispose();
    room.dispose();
    session.dispose();
  });
}
