import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/offline_model_manager.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/june/sherpa_offline_engine.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/ui/widgets/june_voice_input_bar.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';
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
  Future<void> writePassword(String pw) async {}
}

class _PreviewOfflineStt implements OfflineSttEngine {
  _PreviewOfflineStt({
    this.installed = const <String>{'en', 'hi', 'bn'},
    this.startError = '',
    this.permissionDenied = false,
    this.transcribeCompleter,
  });

  final Set<String> installed;
  final String startError;
  final bool permissionDenied;
  final List<double> ampSeq = const <double>[
    0.12, 0.25, 0.62, 0.85, 0.54, 0.30, 0.14, 0.72,
    0.95, 0.68, 0.42, 0.18, 0.58, 0.82, 0.48, 0.22,
  ];
  final Completer<OfflineSttTranscribeResult>? transcribeCompleter;
  final String transcript = 'Turn on the study light';
  int _idx = 0;

  @override
  bool canTranscribe(String lang) => installed.contains(lang);

  @override
  Future<bool> ensureMicPermission() async => !permissionDenied;

  @override
  Future<void> cancel() async {}

  @override
  void dispose() {}

  @override
  Future<double> getMicAmplitude() async {
    final v = ampSeq[_idx % ampSeq.length];
    _idx++;
    return v;
  }

  @override
  Future<bool> openAppSettings() async => true;

  @override
  Future<OfflineSttStartResult> startRecording() async {
    if (startError.isNotEmpty) {
      return OfflineSttStartResult(
        ok: false,
        permissionDenied: permissionDenied,
        error: startError,
      );
    }
    return const OfflineSttStartResult(ok: true);
  }

  @override
  Future<OfflineSttTranscribeResult> stopAndTranscribe(String lang) async {
    if (transcribeCompleter != null) {
      return transcribeCompleter!.future;
    }
    return OfflineSttTranscribeResult(text: transcript);
  }
}

class _PreviewOfflineTts implements OfflineTtsEngine {
  final Completer<bool> completer = Completer<bool>();

  @override
  bool canSpeak(String lang) => true;

  @override
  void dispose() {}

  @override
  Future<bool> speak({
    required String text,
    required String lang,
    double speed = 1.0,
  }) => completer.future;

  @override
  Future<void> stop() async {
    if (!completer.isCompleted) completer.complete(false);
  }
}

Future<void> _loadRealFonts() async {
  Future<void> load(String family, String path) async {
    final f = File(path);
    if (!f.existsSync()) return;
    final bytes = await f.readAsBytes();
    final loader = FontLoader(family)
      ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await loader.load();
  }

  await load('NotoSans', '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf');
  await load(
    'NotoSans',
    '/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf',
  );
  await load(
    'NotoSansDevanagari',
    '/usr/share/fonts/truetype/noto/NotoSansDevanagari-Regular.ttf',
  );
  await load(
    'NotoSansBengali',
    '/usr/share/fonts/truetype/noto/NotoSansBengali-Regular.ttf',
  );
  await load(
    'monospace',
    '/usr/share/fonts/truetype/jetbrains-mono/JetBrainsMono-Regular.ttf',
  );
  await load(
    'MaterialIcons',
    '/home/hrik/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
}

ThemeData _previewTheme(Brightness brightness) {
  final base = brightness == Brightness.dark
      ? RyvoTheme.dark()
      : RyvoTheme.light();
  return base.copyWith(
    textTheme: base.textTheme.apply(
      fontFamily: 'NotoSans',
      fontFamilyFallback: const <String>[
        'NotoSansDevanagari',
        'NotoSansBengali',
      ],
    ),
  );
}

Widget _phoneFrame({
  required Brightness brightness,
  required JuneController june,
  required TextEditingController inputCtrl,
  required String caption,
  double width = 360,
  double height = 560,
  double bottomInset = 0,
  Widget? customBody,
}) {
  final theme = _previewTheme(brightness);
  final c = brightness == Brightness.dark ? RyvoColors.dark : RyvoColors.light;
  return Theme(
    data: theme,
    child: MediaQuery(
      data: MediaQueryData(
        size: Size(width, height),
        devicePixelRatio: 1.0,
        viewInsets: EdgeInsets.only(bottom: bottomInset),
        disableAnimations: false,
      ),
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: c.bg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: c.lineStrong, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: c.bg,
          child: Column(
            children: <Widget>[
              // Simulated header bar
              Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                decoration: BoxDecoration(
                  color: c.plate,
                  border: Border(bottom: BorderSide(color: c.line)),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'JUNE',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 2.2,
                              color: c.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          RyvoStatusPill(
                            label: caption,
                            color: brightness == Brightness.dark
                                ? c.ok
                                : c.ok,
                            haloColor: c.okSoft,
                          ),
                        ],
                      ),
                    ),
                    RyvoToolButton(
                      tooltip: 'Settings',
                      onPressed: () {},
                      child: const Icon(Icons.settings_outlined),
                    ),
                  ],
                ),
              ),
              JuneVoiceModeStrip(june: june),
              Expanded(
                child: Container(
                  color: c.tile,
                  child: customBody ??
                      JuneChatList(
                        june: june,
                        scrollController: ScrollController(),
                      ),
                ),
              ),
              JuneVoiceInputBar(
                june: june,
                inputController: inputCtrl,
                onSend: () {},
              ),
              if (bottomInset > 0)
                Container(
                  height: 52,
                  color: c.bgSubtle,
                  alignment: Alignment.center,
                  child: Text(
                    'KEYBOARD OPEN',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 10,
                      letterSpacing: 1,
                      color: c.ink3,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> _savePreviewPair(
  WidgetTester tester, {
  required String outDir,
  required String filename,
  required String title,
  required JuneController june,
  required String caption,
  double phoneWidth = 360,
  double phoneHeight = 560,
  double bottomInset = 0,
  Widget? Function(Brightness)? customBodyBuilder,
}) async {
  final key = GlobalKey();
  final inputLight = TextEditingController();
  final inputDark = TextEditingController();
  addTearDown(() {
    inputLight.dispose();
    inputDark.dispose();
  });

  final canvasW = phoneWidth * 2 + 64;
  final canvasH = phoneHeight + 84;
  tester.view.physicalSize = Size(canvasW, canvasH);
  tester.view.devicePixelRatio = 1.0;

  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF202220),
        body: RepaintBoundary(
          key: key,
          child: Container(
            width: canvasW,
            height: canvasH,
            color: const Color(0xFF202220),
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        title,
                        style: const TextStyle(
                          fontFamily: 'NotoSans',
                          fontFamilyFallback: <String>[
                            'NotoSansDevanagari',
                            'NotoSansBengali',
                          ],
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFF1EEE8),
                        ),
                      ),
                      const Text(
                        'LIGHT  ·  DARK',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                          color: Color(0xFFB4AEA3),
                        ),
                      ),
                    ],
                  ),
                ),
                Row(
                  children: <Widget>[
                    _phoneFrame(
                      brightness: Brightness.light,
                      june: june,
                      inputCtrl: inputLight,
                      caption: caption,
                      width: phoneWidth,
                      height: phoneHeight,
                      bottomInset: bottomInset,
                      customBody: customBodyBuilder?.call(Brightness.light),
                    ),
                    const SizedBox(width: 24),
                    _phoneFrame(
                      brightness: Brightness.dark,
                      june: june,
                      inputCtrl: inputDark,
                      caption: caption,
                      width: phoneWidth,
                      height: phoneHeight,
                      bottomInset: bottomInset,
                      customBody: customBodyBuilder?.call(Brightness.dark),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  // Pump a few frames so entrance animations reveal fully without hanging on repeat().
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
  expect(tester.takeException(), isNull);

  if (outDir.isNotEmpty) {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final bytes = await tester.runAsync<Uint8List?>(() async {
      final img = await boundary.toImage(pixelRatio: 1.5);
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      return byteData?.buffer.asUint8List();
    });
    if (bytes != null) {
      final outFile = File('$outDir/$filename');
      outFile.parent.createSync(recursive: true);
      outFile.writeAsBytesSync(bytes);
    }
  }
}

void main() {
  final outDir = Platform.environment['RYVO_PREVIEW_DIR'] ?? '';

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await _loadRealFonts();
  });

  testWidgets('Render & verify all June voice states (light & dark)', (
    tester,
  ) async {
    final nowMs = DateTime(2026, 12, 29, 14, 55).millisecondsSinceEpoch;
    final seededHistory = jsonEncode(<Map<String, dynamic>>[
      <String, dynamic>{
        'u': false,
        't': "Hi, I'm June. Ready when you are — speak or type in English, Hindi, or Bengali.",
        'at': nowMs - 20000,
      },
      <String, dynamic>{
        'u': true,
        't': 'What can you do offline?',
        'at': nowMs - 10000,
      },
      <String, dynamic>{
        'u': false,
        't': 'Room control, timers, routines, memory, and natural conversation. No cloud speech needed.',
        'at': nowMs - 5000,
      },
    ]);

    // 1. IDLE
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ryvo_june_history': seededHistory,
    });
    final prefs1 = RyvoPrefs(await SharedPreferences.getInstance());
    final idleJune = JuneController(
      prefs: prefs1,
      memoryStore: JuneMemoryStore(prefs1),
      voice: RyvoVoice(prefs1),
      gemini: RyvoGeminiClient(prefs: prefs1, secrets: _MemSecrets()),
      offlineStt: _PreviewOfflineStt(),
    );
    await idleJune.init();
    await _savePreviewPair(
      tester,
      outDir: outDir,
      filename: '01_idle.png',
      title: '1. Idle — EN / हिं / বাং & 48dp Mic',
      june: idleJune,
      caption: 'LIVE · ROOM 1',
    );
    idleJune.dispose();

    // 2. LISTENING (real mic-level waveform)
    final listenJune = JuneController(
      prefs: prefs1,
      memoryStore: JuneMemoryStore(prefs1),
      voice: RyvoVoice(prefs1),
      gemini: RyvoGeminiClient(prefs: prefs1, secrets: _MemSecrets()),
      offlineStt: _PreviewOfflineStt(),
    );
    await listenJune.init();
    await listenJune.startPushToTalk();
    // Feed real mic polling samples (24 bars).
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 70));
    }
    await _savePreviewPair(
      tester,
      outDir: outDir,
      filename: '02_listening.png',
      title: '2. Listening — Real Mic-Level Waveform + Cancel',
      june: listenJune,
      caption: 'LIVE · ROOM 1',
    );
    await listenJune.cancelPushToTalk();
    listenJune.dispose();

    // 3. TRANSCRIBING & THINKING (showing what June heard)
    final txCompleter = Completer<OfflineSttTranscribeResult>();
    final txJune = JuneController(
      prefs: prefs1,
      memoryStore: JuneMemoryStore(prefs1),
      voice: RyvoVoice(prefs1),
      gemini: RyvoGeminiClient(prefs: prefs1, secrets: _MemSecrets()),
      offlineStt: _PreviewOfflineStt(transcribeCompleter: txCompleter),
    );
    await txJune.init();
    await txJune.setOfflineVoicePrefs(
      txJune.offlineVoicePrefs.copyWith(sttLang: 'hi'),
    );
    await txJune.startPushToTalk();
    final stopFut = txJune.stopPushToTalk();
    await tester.pump(const Duration(milliseconds: 60));
    await _savePreviewPair(
      tester,
      outDir: outDir,
      filename: '03_transcribing_thinking.png',
      title: '3. Transcribing & Thinking — Shows What June Heard',
      june: txJune,
      caption: 'LIVE · ROOM 1',
      customBodyBuilder: (_) => ListView(
        padding: const EdgeInsets.all(14),
        children: <Widget>[
          JuneMessageBubble(
            msg: JuneChatMessage(
              fromUser: false,
              text: 'Ready when you are — speak in Hindi, Bengali, or English.',
              atMs: nowMs,
            ),
            onConfirm: () {},
            onCancel: () {},
          ),
          const JuneThinkingBubble(
            heardText: 'पंखा और लाइट चालू कर दो',
          ),
        ],
      ),
    );
    txCompleter.complete(const OfflineSttTranscribeResult(text: ''));
    await stopFut;
    txJune.dispose();

    // 4. SPEAKING
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ryvo_june_history': seededHistory,
    });
    final prefsSpeak = RyvoPrefs(await SharedPreferences.getInstance());
    final tts = _PreviewOfflineTts();
    final speakJune = JuneController(
      prefs: prefsSpeak,
      memoryStore: JuneMemoryStore(prefsSpeak),
      voice: RyvoVoice(prefsSpeak),
      gemini: RyvoGeminiClient(prefs: prefsSpeak, secrets: _MemSecrets()),
      offlineStt: _PreviewOfflineStt(),
      offlineTts: tts,
    );
    await speakJune.init();
    await speakJune.send('hello');
    await tester.pump(const Duration(milliseconds: 120));
    await _savePreviewPair(
      tester,
      outDir: outDir,
      filename: '04_speaking.png',
      title: '4. Speaking — Gentle Wave, Reply Text & Stop Button',
      june: speakJune,
      caption: 'LIVE · ROOM 1',
    );
    await tts.stop();
    speakJune.dispose();

    // 5. ERROR (mic permission denied -> single SETTINGS action)
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ryvo_june_history': seededHistory,
    });
    final prefsErr = RyvoPrefs(await SharedPreferences.getInstance());
    final errJune = JuneController(
      prefs: prefsErr,
      memoryStore: JuneMemoryStore(prefsErr),
      voice: RyvoVoice(prefsErr),
      gemini: RyvoGeminiClient(prefs: prefsErr, secrets: _MemSecrets()),
      offlineStt: _PreviewOfflineStt(
        startError: 'Microphone permission denied. Allow mic access in Settings.',
        permissionDenied: true,
      ),
    );
    await errJune.init();
    await errJune.startPushToTalk();
    await _savePreviewPair(
      tester,
      outDir: outDir,
      filename: '05_error.png',
      title: '5. Error — Plain Message + Single Action',
      june: errJune,
      caption: 'LIVE · ROOM 1',
    );
    errJune.dispose();

    // 6. MISSING MODEL (single Download action)
    final tmpDir = Directory.systemTemp.createTempSync('ryvo_preview_models_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });
    final previewModels = OfflineModelManager(
      modelsDirProvider: () async => tmpDir.path,
      freeBytesProvider: () async => 2 * 1024 * 1024 * 1024,
    );
    await tester.runAsync(() => previewModels.init());
    final missJune = JuneController(
      prefs: prefsErr,
      memoryStore: JuneMemoryStore(prefsErr),
      voice: RyvoVoice(prefsErr),
      gemini: RyvoGeminiClient(prefs: prefsErr, secrets: _MemSecrets()),
      offlineModels: previewModels,
      offlineStt: _PreviewOfflineStt(installed: const <String>{}),
    );
    await missJune.init();
    await missJune.setOfflineVoicePrefs(
      missJune.offlineVoicePrefs.copyWith(sttLang: 'bn'),
    );
    await missJune.startPushToTalk();
    await _savePreviewPair(
      tester,
      outDir: outDir,
      filename: '06_missing_model.png',
      title: '6. Missing Model — Bengali + Single Download Action',
      june: missJune,
      caption: 'LIVE · ROOM 1',
    );
    missJune.dispose();

    // 7. CONFIRMATION + LONG HINDI/BENGALI + SMALL SCREEN (320px) + KEYBOARD
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ryvo_june_history': jsonEncode(<Map<String, dynamic>>[
        <String, dynamic>{
          'u': true,
          't': 'সব আটটা সুইচ এবং ঘরের লাইট-পাখা একসাথে চালু করো',
          'at': nowMs - 8000,
        },
        <String, dynamic>{
          'u': false,
          't': 'क्या मैं सब आठों स्विच चालू कर दूँ? पहले सुनिश्चित करें कि सभी लोड सुरक्षित हैं।',
          'at': nowMs - 2000,
        },
      ]),
    });
    final prefsConf = RyvoPrefs(await SharedPreferences.getInstance());
    final confJune = JuneController(
      prefs: prefsConf,
      memoryStore: JuneMemoryStore(prefsConf),
      voice: RyvoVoice(prefsConf),
      gemini: RyvoGeminiClient(prefs: prefsConf, secrets: _MemSecrets()),
      offlineStt: _PreviewOfflineStt(),
    );
    await confJune.init();
    await _savePreviewPair(
      tester,
      outDir: outDir,
      filename: '07_confirm_small_bn_hi.png',
      title: '7. Switch Confirm + Long BN/HI + 320px Small Screen',
      june: confJune,
      caption: 'LIVE · ROOM 1',
      phoneWidth: 320,
      phoneHeight: 540,
      bottomInset: 52,
      customBodyBuilder: (_) => ListView(
        padding: const EdgeInsets.all(12),
        children: <Widget>[
          JuneMessageBubble(
            msg: JuneChatMessage(
              fromUser: true,
              text: 'সব আটটা সুইচ এবং ঘরের লাইট-পাখা একসাথে চালু করো',
              atMs: nowMs - 5000,
            ),
            onConfirm: () {},
            onCancel: () {},
          ),
          JuneMessageBubble(
            msg: JuneChatMessage(
              fromUser: false,
              text: 'क्या मैं सब आठों स्विच चालू कर दूँ? पहले सुनिश्चित करें कि सभी उपकरण सुरक्षित हैं।',
              atMs: nowMs,
              confirmType: 'all_on',
              confirmLabel: 'सभी 8 चालू करें',
              cancelLabel: 'रद्द करें',
              confirmExpiresAtMs: nowMs + 60000,
            ),
            onConfirm: () {},
            onCancel: () {},
          ),
        ],
      ),
    );
    confJune.dispose();
  });

  testWidgets('Animations stop cleanly under TickerMode disabled & reduced motion', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final tts = _PreviewOfflineTts();
    final june = JuneController(
      prefs: prefs,
      memoryStore: JuneMemoryStore(prefs),
      voice: RyvoVoice(prefs),
      gemini: RyvoGeminiClient(prefs: prefs, secrets: _MemSecrets()),
      offlineStt: _PreviewOfflineStt(),
      offlineTts: tts,
    );
    await june.init();
    await june.send('hello');
    final inputCtrl = TextEditingController();
    addTearDown(inputCtrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: RyvoTheme.dark(),
        home: TickerMode(
          enabled: false,
          child: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: Column(
                children: <Widget>[
                  JuneVoiceModeStrip(june: june),
                  const JuneSpeakingBars(),
                  const JuneThinkingBubble(heardText: 'Light on'),
                  JuneVoiceInputBar(
                    june: june,
                    inputController: inputCtrl,
                    onSend: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tts.stop();
    june.dispose();
  });
}
