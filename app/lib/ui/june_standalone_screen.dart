import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/android_speech.dart';
import 'package:ryvo/june/june_identity_manager.dart';
import 'package:ryvo/june/offline_model_manager.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/june/sherpa_offline_engine.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/ui/widgets/june_settings_sections.dart';
import 'package:ryvo/ui/widgets/june_voice_input_bar.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

/// Independent June experience, opened from the controller sign-in screen.
/// Uses the exact same shared June components (`JuneVoiceModeStrip`,
/// `JuneChatList`, `JuneVoiceInputBar`, `buildJuneSettingsSections`) as the
/// authenticated Ryvo shell.
class JuneStandaloneScreen extends StatefulWidget {
  const JuneStandaloneScreen({
    super.key,
    required this.prefs,
    required this.secrets,
    this.enableVoiceServices = true,
    this.juneIdentity,
  });

  final RyvoPrefs prefs;
  final SecretStore secrets;
  final bool enableVoiceServices;
  final JuneIdentityManager? juneIdentity;

  @override
  State<JuneStandaloneScreen> createState() => _JuneStandaloneScreenState();
}

class _JuneStandaloneScreenState extends State<JuneStandaloneScreen>
    with WidgetsBindingObserver {
  late final JuneController _june;
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  int _lastCount = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final voiceOn = widget.enableVoiceServices;
    final offlineModels = voiceOn ? OfflineModelManager() : null;
    final offlineVoice = offlineModels != null
        ? SherpaOfflineVoice(models: offlineModels)
        : null;
    _june = JuneController(
      prefs: widget.prefs,
      room: null,
      identity: widget.juneIdentity,
      memoryStore: JuneMemoryStore(widget.prefs),
      voice: RyvoVoice(
        widget.prefs,
        tts: voiceOn ? AndroidTtsBackend() : null,
      ),
      gemini: RyvoGeminiClient(
        prefs: widget.prefs,
        secrets: widget.secrets,
      ),
      offlineModels: offlineModels,
      offlineTts: offlineVoice,
      offlineStt: offlineVoice,
      greeting:
          "Hi, I'm June. I can chat, remember things for you, and speak "
          'English, Hindi, or Bengali, no controller needed. Connect and '
          'sign in to a Ryvo board whenever you want room control.',
    );
    _june.init();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      unawaited(_june.handleAppPaused());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    _june.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    _inputCtrl.clear();
    await _june.send(text);
  }

  void _scrollToBottomIfNeeded(int count) {
    if (count == _lastCount) return;
    _lastCount = count;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: RyvoMotion.of(context, RyvoMotion.quick),
          curve: RyvoMotion.curve,
        );
      }
    });
  }

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return ListenableBuilder(
          listenable: _june,
          builder: (context, _) {
            final c = RyvoColors.of(context);
            final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
            final sections = buildJuneSettingsSections(
              context: sheetCtx,
              june: _june,
            );
            return Container(
              key: const ValueKey<String>('june-settings-sheet'),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.92,
              ),
              decoration: BoxDecoration(
                color: c.bg,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
                border: Border(top: BorderSide(color: c.line)),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                      decoration: BoxDecoration(
                        color: c.plate,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(20),
                        ),
                        border: Border(bottom: BorderSide(color: c.line)),
                      ),
                      child: Column(
                        children: <Widget>[
                          Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: c.lineStrong,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  'June Settings',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: c.ink,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () => Navigator.of(sheetCtx).pop(),
                                child: Text(
                                  'Done',
                                  style: TextStyle(
                                    color: c.accent,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: ListView(
                        key: const ValueKey<String>('june-settings-list'),
                        shrinkWrap: true,
                        padding: EdgeInsets.fromLTRB(
                          14,
                          14,
                          14,
                          24 + bottomInset,
                        ),
                        children: <Widget>[
                          for (var i = 0; i < sections.length; i++) ...<Widget>[
                            if (i > 0) const SizedBox(height: 14),
                            sections[i],
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return ListenableBuilder(
      listenable: _june,
      builder: (context, _) {
        _scrollToBottomIfNeeded(
          _june.messages.length + (_june.busy ? 1 : 0),
        );

        return Scaffold(
          key: const ValueKey<String>('june-standalone'),
          backgroundColor: c.bg,
          body: SafeArea(
            child: Column(
              children: <Widget>[
                // Header: back, June identity, controller availability.
                Container(
                  padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
                  decoration: BoxDecoration(
                    color: c.plate,
                    border: Border(bottom: BorderSide(color: c.line)),
                  ),
                  child: Row(
                    children: <Widget>[
                      RyvoToolButton(
                        tooltip: 'Back to Ryvo sign in',
                        onPressed: () => Navigator.of(context).maybePop(),
                        child: const Icon(Icons.arrow_back),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'JUNE',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 2.5,
                                color: c.ink,
                              ),
                            ),
                            const SizedBox(height: 3),
                            RyvoStatusPill(
                              label: 'NO RYVO CONTROLLER',
                              color: c.warn,
                              haloColor: c.accentSoft,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      RyvoToolButton(
                        tooltip: 'June settings',
                        onPressed: _openSettingsSheet,
                        child: const Icon(Icons.settings_outlined),
                      ),
                    ],
                  ),
                ),

                // Shared mode strip (LED status + EN / हिं / বাং selector).
                JuneVoiceModeStrip(june: _june),

                // Shared messages list (includes heard-transcript thinking bubble).
                Expanded(
                  child: Container(
                    color: c.tile,
                    child: JuneChatList(
                      june: _june,
                      scrollController: _scrollCtrl,
                    ),
                  ),
                ),

                // Shared offline-only push-to-talk + text composer.
                JuneVoiceInputBar(
                  june: _june,
                  inputController: _inputCtrl,
                  onSend: _send,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
