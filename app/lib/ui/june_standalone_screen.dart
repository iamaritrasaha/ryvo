import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/june/android_speech.dart';
import 'package:ryvo/june/june_identity_manager.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_gemini_tts.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/ui/widgets/june_settings_sections.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

/// Independent June experience, opened from the controller sign-in screen.
///
/// This screen deliberately does NOT touch the Ryvo controller world: no
/// ESP32 credentials are read or required, no session is created or faked,
/// and no room controller is attached. It hosts the SAME shared June
/// intelligence layer (`JuneController` + NLU + memory + voice + optional
/// Gemini) that the authenticated Ryvo shell hosts, so conversation
/// history and memories persist across both entry points.
///
/// Room control is simply unavailable here: device-related requests get a
/// clear explanation, and Gemini never receives hardware-control tools.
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

  /// Mirrors `enableRoomTimers` on the main shell: disables native
  /// Android TTS/STT/Gemini-TTS platform channels in widget tests.
  final bool enableVoiceServices;

  /// Optional June identity manager shared with the Ryvo shell (never
  /// required to open, chat with, or use June).
  final JuneIdentityManager? juneIdentity;

  @override
  State<JuneStandaloneScreen> createState() => _JuneStandaloneScreenState();
}

class _JuneStandaloneScreenState extends State<JuneStandaloneScreen> {
  late final JuneController _june;
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  int _lastCount = 0;

  @override
  void initState() {
    super.initState();
    final voiceOn = widget.enableVoiceServices;
    _june = JuneController(
      prefs: widget.prefs,
      // No room controller: June runs independently here by design.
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
      geminiTts: voiceOn
          ? RyvoGeminiTtsClient(secrets: widget.secrets)
          : null,
      stt: voiceOn ? AndroidSttBackend() : null,
      greeting:
          "Hi, I'm June. I can chat, remember things for you, and speak "
          'English, Hindi, or Bengali — no controller needed. Connect and '
          'sign in to a Ryvo board whenever you want room control.',
    );
    _june.init();
  }

  @override
  void dispose() {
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
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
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
            final bottomInset = MediaQuery.of(context).viewInsets.bottom;
            final sections = buildJuneSettingsSections(
              context: sheetCtx,
              june: _june,
            );
            return Container(
              key: const ValueKey<String>('june-settings-sheet'),
              // Compact sheet: hugs its content (like the app's Connection
              // sheet) instead of forcing the full modal height.
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.92,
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
        final msgs = _june.messages;
        _scrollToBottomIfNeeded(msgs.length);

        final aiStatus = _june.gemini.status;
        final aiBadge = switch (aiStatus) {
          GeminiAiStatus.connected => 'AI · Connected',
          GeminiAiStatus.saved => 'AI · Ready',
          GeminiAiStatus.error => 'AI · Error',
          GeminiAiStatus.off => 'Local EN/HI/BN',
        };

        return Scaffold(
          key: const ValueKey<String>('june-standalone'),
          backgroundColor: c.bg,
          body: SafeArea(
            child: Column(
              children: <Widget>[
                // Header: back, June identity, controller availability.
                Container(
                  padding: const EdgeInsets.fromLTRB(8, 10, 12, 10),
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
                      const SizedBox(width: 8),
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

                // Compact mode strip (AI status + voice controls).
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: c.plate,
                    border: Border(bottom: BorderSide(color: c.line)),
                  ),
                  child: Row(
                    children: <Widget>[
                      Text(
                        aiBadge.toUpperCase(),
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: aiStatus == GeminiAiStatus.error
                              ? c.danger
                              : (aiStatus == GeminiAiStatus.connected
                                    ? c.ok
                                    : c.ink3),
                        ),
                      ),
                      const Spacer(),
                      if (_june.voice.voicePrefs.muted)
                        Text(
                          'MUTED',
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 9.5,
                            color: c.ink3,
                          ),
                        )
                      else
                        TextButton(
                          onPressed: _june.voice.stop,
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding:
                                const EdgeInsets.symmetric(horizontal: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            'STOP VOICE',
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 9.5,
                              color: c.ink3,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

                // Messages list.
                Expanded(
                  child: Container(
                    color: c.tile,
                    child: ListView.builder(
                      controller: _scrollCtrl,
                      padding: const EdgeInsets.all(14),
                      itemCount: msgs.length + (_june.busy ? 1 : 0),
                      itemBuilder: (context, idx) {
                        if (idx == msgs.length) {
                          return RyvoReveal(
                            offsetY: 8,
                            duration: RyvoMotion.quick,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 9),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: c.bg,
                                  borderRadius: const BorderRadius.only(
                                    topLeft: Radius.circular(15),
                                    topRight: Radius.circular(15),
                                    bottomRight: Radius.circular(15),
                                    bottomLeft: Radius.circular(5),
                                  ),
                                ),
                                child: Text(
                                  'Thinking…',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: c.ink3,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }
                        final m = msgs[idx];
                        return RyvoReveal(
                          key: ValueKey<String>('june-msg-$idx-${m.atMs}'),
                          offsetY: 10,
                          duration: RyvoMotion.standard,
                          child: _StandaloneBubble(
                            msg: m,
                            onConfirm: () => _june.confirmPending(m),
                            onCancel: _june.cancelPending,
                          ),
                        );
                      },
                    ),
                  ),
                ),

                // Input bar (native Android mic + text + send).
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: c.plate,
                    border: Border(top: BorderSide(color: c.line)),
                  ),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 40,
                        height: 40,
                        child: OutlinedButton(
                          onPressed:
                              _june.busy ||
                              _june.listening ||
                              !_june.sttAvailable
                              ? null
                              : () => _june.listenWithMic(),
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            shape: const CircleBorder(),
                            side: BorderSide(color: c.lineStrong),
                            backgroundColor: _june.listening
                                ? c.accentSoft
                                : c.tile,
                            foregroundColor: _june.listening
                                ? c.accent
                                : c.ink,
                          ),
                          child: Icon(
                            _june.listening
                                ? Icons.mic
                                : Icons.mic_none_outlined,
                            size: 18,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: TextField(
                          controller: _inputCtrl,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _send(),
                          style: TextStyle(fontSize: 14, color: c.ink),
                          decoration: InputDecoration(
                            hintText: 'Message June…',
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            filled: true,
                            fillColor: c.tile,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide: BorderSide(color: c.line),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide: BorderSide(color: c.line),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      SizedBox(
                        width: 40,
                        height: 40,
                        child: RyvoPressScale(
                          scale: 0.9,
                          enabled: !_june.busy,
                          child: FilledButton(
                            onPressed: _june.busy ? null : _send,
                            style: FilledButton.styleFrom(
                              padding: EdgeInsets.zero,
                              shape: const CircleBorder(),
                              backgroundColor: c.accent,
                              foregroundColor: c.accentInk,
                            ),
                            child: const Icon(Icons.arrow_forward, size: 18),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Chat bubble with inline confirm/cancel buttons. Standalone June never
/// creates pending confirms (room control is unavailable), but the widget
/// supports them so history rendered from a controller session stays intact.
class _StandaloneBubble extends StatelessWidget {
  const _StandaloneBubble({
    required this.msg,
    required this.onConfirm,
    required this.onCancel,
  });

  final JuneChatMessage msg;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final isUser = msg.fromUser;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 9),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.84,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: isUser ? c.ink : c.bg,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(15),
            topRight: const Radius.circular(15),
            bottomLeft: Radius.circular(isUser ? 15 : 5),
            bottomRight: Radius.circular(isUser ? 5 : 15),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              msg.text,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: isUser ? c.bg : c.ink,
              ),
            ),
            if (msg.hasPendingConfirm) ...<Widget>[
              const SizedBox(height: 8),
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: <Widget>[
                  FilledButton(
                    onPressed: onConfirm,
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: c.accent,
                      foregroundColor: c.accentInk,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                    ),
                    child: Text(
                      msg.confirmLabel.isNotEmpty
                          ? msg.confirmLabel
                          : 'Turn all 8 on',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  OutlinedButton(
                    onPressed: onCancel,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: c.ink,
                      side: BorderSide(color: c.lineStrong),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                    ),
                    child: Text(
                      msg.cancelLabel.isNotEmpty
                          ? msg.cancelLabel
                          : 'Cancel',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
