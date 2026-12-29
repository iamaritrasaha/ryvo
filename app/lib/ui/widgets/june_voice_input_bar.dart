import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/june/offline_model_manager.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

/// Native short labels for the EN / HI / BN selector.
const List<(String code, String label, String semantic)> kJuneLangChoices =
    <(String, String, String)>[
      ('en', 'EN', 'English'),
      ('hi', 'हिं', 'Hindi'),
      ('bn', 'বাং', 'Bengali'),
    ];

/// Shared native-script language label for a code (`en` | `hi` | `bn`).
String juneLangShortLabel(String code) => switch (code) {
  'hi' => 'हिं',
  'bn' => 'বাং',
  _ => 'EN',
};

/// Compact hardware-styled mode strip shared by BOTH June screens:
/// live LED status dot, inline `EN | हिं | বাং` push-to-talk switcher with
/// comfortable touch targets, and a clear `STOP` chip while June is speaking.
class JuneVoiceModeStrip extends StatelessWidget {
  const JuneVoiceModeStrip({
    super.key,
    required this.june,
  });

  final JuneController june;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final lang = june.offlineVoicePrefs.sttLang;
    final langLabel = juneLangShortLabel(lang);
    final muted = june.voice.voicePrefs.muted;

    final (Color ledColor, String statusText, bool pulse) =
        switch (june.sttUiState) {
          JuneSttUiState.listening => (c.accent, 'LISTENING · $langLabel', true),
          JuneSttUiState.transcribing => (
            c.accent,
            'TRANSCRIBING · $langLabel',
            true,
          ),
          JuneSttUiState.modelMissing => (
            c.warn,
            'MODEL MISSING · $langLabel',
            false,
          ),
          JuneSttUiState.error => (c.danger, 'MIC ERROR', false),
          JuneSttUiState.idle =>
            june.busy
                ? (c.accent, 'THINKING · $langLabel', true)
                : (muted
                      ? (c.ink3, 'MUTED · $langLabel', false)
                      : (june.speaking
                            ? (c.accent, 'SPEAKING · $langLabel', true)
                            : (c.ok, 'OFFLINE · $langLabel', false))),
        };

    final switcherLocked = june.listening || june.transcribing;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 5, 10, 5),
      decoration: BoxDecoration(
        color: c.plate,
        border: Border(bottom: BorderSide(color: c.line)),
      ),
      child: Row(
        children: <Widget>[
          _StatusLed(color: ledColor, pulse: pulse),
          const SizedBox(width: 8),
          Expanded(
            child: RyvoAnimatedValue(
              valueKey: statusText,
              duration: RyvoMotion.quick,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: june.sttUiState == JuneSttUiState.idle &&
                            !june.speaking &&
                            !june.busy
                        ? c.ink3
                        : ledColor,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          // Inline EN / हिं / বাং selector with comfortable tap height.
          Semantics(
            label: 'Speech language',
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: c.bg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.line),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: kJuneLangChoices.map((choice) {
                  final (code, label, semantic) = choice;
                  final sel = lang == code;
                  return Semantics(
                    button: true,
                    selected: sel,
                    enabled: !switcherLocked,
                    label: '$semantic speech input',
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: ValueKey<String>('june-lang-$code'),
                        borderRadius: BorderRadius.circular(6),
                        onTap: switcherLocked
                            ? null
                            : () => june.setOfflineVoicePrefs(
                                june.offlineVoicePrefs.copyWith(sttLang: code),
                              ),
                        child: AnimatedContainer(
                          duration: RyvoMotion.of(context, RyvoMotion.quick),
                          curve: RyvoMotion.curve,
                          constraints: const BoxConstraints(
                            minWidth: 38,
                            minHeight: 34,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: sel ? c.tileOn : Colors.transparent,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: sel ? c.accent : Colors.transparent,
                            ),
                          ),
                          child: Text(
                            label,
                            style: (code == 'en'
                                    ? RyvoTheme.monoBase
                                    : const TextStyle())
                                .copyWith(
                                  fontSize: code == 'en' ? 10.5 : 12,
                                  fontWeight: FontWeight.w700,
                                  height: 1.1,
                                  color: sel ? c.accent : c.ink2,
                                ),
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared conversation list used by both `JuneView` and `JuneStandaloneScreen`.
class JuneChatList extends StatelessWidget {
  const JuneChatList({
    super.key,
    required this.june,
    required this.scrollController,
  });

  final JuneController june;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) {
    final msgs = june.messages;
    final lastAssistantIdx = msgs.lastIndexWhere((x) => !x.fromUser);
    return ListView.builder(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      itemCount: msgs.length + (june.busy ? 1 : 0),
      itemBuilder: (context, idx) {
        if (idx == msgs.length) {
          return RyvoReveal(
            key: const ValueKey<String>('june-thinking-bubble'),
            offsetY: 8,
            duration: RyvoMotion.quick,
            child: JuneThinkingBubble(
              heardText: june.lastHeardTranscript,
            ),
          );
        }
        final m = msgs[idx];
        final isActiveSpeaking =
            june.speaking && !m.fromUser && idx == lastAssistantIdx;
        return RyvoReveal(
          key: ValueKey<String>('june-msg-$idx-${m.atMs}'),
          offsetY: 10,
          duration: RyvoMotion.standard,
          child: JuneMessageBubble(
            msg: m,
            speaking: isActiveSpeaking,
            onConfirm: () => june.confirmPending(m),
            onCancel: june.cancelPending,
          ),
        );
      },
    );
  }
}

/// Shared thinking bubble showing what June heard when triggered via voice.
class JuneThinkingBubble extends StatelessWidget {
  const JuneThinkingBubble({
    super.key,
    this.heardText = '',
  });

  final String heardText;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final heard = heardText.trim();
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        label: heard.isNotEmpty
            ? 'Heard $heard. June is thinking.'
            : 'June is thinking.',
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.84,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          decoration: BoxDecoration(
            color: c.bg,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(15),
              topRight: Radius.circular(15),
              bottomRight: Radius.circular(15),
              bottomLeft: Radius.circular(5),
            ),
            border: Border.all(color: c.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (heard.isNotEmpty) ...<Widget>[
                Text(
                  'HEARD',
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                    color: c.accent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '“$heard”',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 7),
              ],
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _ThinkingDots(color: c.accent),
                  const SizedBox(width: 8),
                  Text(
                    'Thinking…',
                    style: TextStyle(fontSize: 12.5, color: c.ink2),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared chat bubble used by BOTH `JuneView` and `JuneStandaloneScreen`.
/// Switch confirmations are always clear, large on-screen buttons.
class JuneMessageBubble extends StatelessWidget {
  const JuneMessageBubble({
    super.key,
    required this.msg,
    this.speaking = false,
    required this.onConfirm,
    required this.onCancel,
  });

  final JuneChatMessage msg;
  final bool speaking;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final isUser = msg.fromUser;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: AnimatedContainer(
        duration: RyvoMotion.of(context, RyvoMotion.quick),
        margin: const EdgeInsets.only(bottom: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.85,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          color: isUser ? c.ink : c.bg,
          border: Border.all(
            color: speaking ? c.accent : (isUser ? c.ink : c.line),
            width: speaking ? 1.3 : 1,
          ),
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
                height: 1.45,
                color: isUser ? c.bg : c.ink,
              ),
            ),
            if (speaking) const JuneSpeakingBars(),
            if (msg.hasPendingConfirm) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.only(top: 10),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: c.line)),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    RyvoPressScale(
                      child: FilledButton(
                        onPressed: onConfirm,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 42),
                          backgroundColor: c.accent,
                          foregroundColor: c.accentInk,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                        child: Text(
                          msg.confirmLabel.isNotEmpty
                              ? msg.confirmLabel
                              : 'Turn all 8 on',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    RyvoPressScale(
                      child: OutlinedButton(
                        onPressed: onCancel,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 42),
                          foregroundColor: c.ink,
                          backgroundColor: c.plate,
                          side: BorderSide(color: c.lineStrong),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                        child: Text(
                          msg.cancelLabel.isNotEmpty
                              ? msg.cancelLabel
                              : 'Cancel',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Gentle animated wave shown inside June's active reply bubble while speaking.
class JuneSpeakingBars extends StatelessWidget {
  const JuneSpeakingBars({super.key});

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        padding: const EdgeInsets.only(top: 7),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.line)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            RepaintBoundary(
              child: _GentleWaveBars(
                count: 5,
                barWidth: 2.5,
                maxHeight: 13,
                color: c.accent,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'SPEAKING',
                overflow: TextOverflow.ellipsis,
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: c.accent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared offline-only push-to-talk + text composer used by both June screens
/// (`JuneView` and `JuneStandaloneScreen`). Never calls Google speech.
class JuneVoiceInputBar extends StatelessWidget {
  const JuneVoiceInputBar({
    super.key,
    required this.june,
    required this.inputController,
    required this.onSend,
  });

  final JuneController june;
  final TextEditingController inputController;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final models = june.offlineModels;
    final listenable = models != null
        ? Listenable.merge(<Listenable>[june, models])
        : june;

    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final langSpec = june.currentSttSpec;
        final langName =
            langSpec?.displayName ?? june.offlineVoicePrefs.sttLang.toUpperCase();
        final dlStatus = (models != null && langSpec != null)
            ? models.statusOf(langSpec.id)
            : const OfflineModelStatus(state: OfflineModelState.notInstalled);

        final showMissing = june.sttUiState == JuneSttUiState.modelMissing;
        final showError =
            june.sttUiState == JuneSttUiState.error && june.sttError.isNotEmpty;
        final showListening = june.sttUiState == JuneSttUiState.listening;
        final showTranscribing = june.sttUiState == JuneSttUiState.transcribing;
        final showDownloading = dlStatus.isBusy;
        final showSpeaking =
            june.speaking &&
            !showListening &&
            !showTranscribing &&
            !showMissing &&
            !showDownloading &&
            !showError;

        Widget strip = const SizedBox.shrink();
        if (showMissing || showDownloading) {
          strip = _MissingOrDownloadingStrip(
            key: const ValueKey<String>('strip-download'),
            langName: langName,
            status: dlStatus,
            onDownload: models == null ? null : june.downloadMissingSttModel,
            onCancel: langSpec == null
                ? null
                : () => models?.cancelDownload(langSpec.id),
          );
        } else if (showListening) {
          strip = _ListeningStrip(
            key: const ValueKey<String>('strip-listening'),
            langName: langName,
            micMeter: june.micMeter,
            onCancel: june.cancelPushToTalk,
          );
        } else if (showTranscribing) {
          strip = _TranscribingStrip(
            key: const ValueKey<String>('strip-transcribing'),
            langName: langName,
            heardText: june.lastHeardTranscript,
          );
        } else if (showSpeaking) {
          strip = _SpeakingStrip(
            key: const ValueKey<String>('strip-speaking'),
            replyText: june.activeSpeakingText,
            onStop: june.stopAllVoice,
          );
        } else if (showError) {
          strip = _ErrorStrip(
            key: ValueKey<String>('strip-error-${june.sttError}'),
            error: june.sttError,
            showOpenSettings: june.micPermissionDenied,
            onOpenSettings: june.openMicSettings,
            onDismiss: june.dismissSttError,
          );
        }

        final hasStrip = showMissing ||
            showDownloading ||
            showListening ||
            showTranscribing ||
            showSpeaking ||
            showError;

        final micDisabled = june.busy || june.transcribing;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            RyvoCollapsible(
              open: hasStrip,
              child: strip,
            ),
            // Input row: 48x48 push-to-talk mic + text + 48x48 send.
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                color: c.plate,
                border: Border(top: BorderSide(color: c.line)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Semantics(
                    button: true,
                    enabled: !micDisabled,
                    label: showListening
                        ? 'Stop recording and send'
                        : 'Hold or tap to speak in $langName',
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Stack(
                        alignment: Alignment.center,
                        clipBehavior: Clip.none,
                        children: <Widget>[
                          if (showListening)
                            RepaintBoundary(
                              child: ValueListenableBuilder<JuneMicMeterState>(
                                valueListenable: june.micMeter,
                                builder: (_, meter, _) => _PulseRing(
                                  color: c.accent,
                                  size: 46,
                                  amplitude: meter.amplitude,
                                ),
                              ),
                            ),
                          GestureDetector(
                            onLongPressStart: micDisabled
                                ? null
                                : (_) => june.startPushToTalk(),
                            onLongPressEnd: june.listening
                                ? (_) => june.stopPushToTalk()
                                : null,
                            child: RyvoPressScale(
                              scale: 0.92,
                              enabled: !micDisabled,
                              child: OutlinedButton(
                                key: const ValueKey<String>('june-mic-button'),
                                onPressed: micDisabled
                                    ? null
                                    : () {
                                        if (june.listening) {
                                          june.stopPushToTalk();
                                        } else {
                                          june.startPushToTalk();
                                        }
                                      },
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                  padding: EdgeInsets.zero,
                                  shape: const CircleBorder(),
                                  side: BorderSide(
                                    color: showListening
                                        ? c.accent
                                        : (showError
                                              ? c.dangerLine
                                              : (showTranscribing
                                                    ? c.accent
                                                    : c.lineStrong)),
                                    width: showListening ? 1.6 : 1.1,
                                  ),
                                  backgroundColor: showListening
                                      ? c.accent
                                      : c.tile,
                                  foregroundColor: showListening
                                      ? c.accentInk
                                      : (showError
                                            ? c.danger
                                            : (showTranscribing
                                                  ? c.accent
                                                  : c.ink)),
                                ),
                                child: AnimatedSwitcher(
                                  duration: RyvoMotion.of(
                                    context,
                                    RyvoMotion.quick,
                                  ),
                                  child: Icon(
                                    showTranscribing
                                        ? Icons.hourglass_top_rounded
                                        : (showListening
                                              ? Icons.stop_rounded
                                              : Icons.mic_none_outlined),
                                    key: ValueKey<String>(
                                      '$showListening-$showTranscribing',
                                    ),
                                    size: 21,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Center(
                        child: TextField(
                          controller: inputController,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => onSend(),
                          minLines: 1,
                          maxLines: 3,
                          style: TextStyle(fontSize: 14, color: c.ink),
                          decoration: InputDecoration(
                            hintText: 'Message June…',
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 15,
                              vertical: 12,
                            ),
                            filled: true,
                            fillColor: c.tile,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide(color: c.line),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide(color: c.line),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide(
                                color: c.accent,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Semantics(
                    button: true,
                    enabled: !june.busy,
                    label: 'Send message',
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: RyvoPressScale(
                        scale: 0.92,
                        enabled: !june.busy,
                        child: FilledButton(
                          key: const ValueKey<String>('june-send-button'),
                          onPressed: june.busy ? null : onSend,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            padding: EdgeInsets.zero,
                            shape: const CircleBorder(),
                            backgroundColor: c.accent,
                            foregroundColor: c.accentInk,
                          ),
                          child: const Icon(Icons.arrow_forward, size: 20),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ListeningStrip extends StatelessWidget {
  const _ListeningStrip({
    super.key,
    required this.langName,
    required this.micMeter,
    required this.onCancel,
  });

  final String langName;
  final ValueListenable<JuneMicMeterState> micMeter;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: c.accentSoft,
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    _StatusLed(color: c.accent, pulse: true),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        'Listening ($langName)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ValueListenableBuilder<JuneMicMeterState>(
                      valueListenable: micMeter,
                      builder: (_, meter, _) {
                        final mm = (meter.seconds ~/ 60).toString().padLeft(
                          2,
                          '0',
                        );
                        final ss = (meter.seconds % 60).toString().padLeft(
                          2,
                          '0',
                        );
                        return Text(
                          '$mm:$ss',
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: c.accent,
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                RepaintBoundary(
                  child: ValueListenableBuilder<JuneMicMeterState>(
                    valueListenable: micMeter,
                    builder: (_, meter, _) => _MicLevelWaveform(
                      levels: meter.levels,
                      currentLevel: meter.amplitude,
                      color: c.accent,
                      trackColor: c.lineStrong,
                      height: 26,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Semantics(
            button: true,
            label: 'Cancel recording',
            child: OutlinedButton(
              key: const ValueKey<String>('june-listen-cancel'),
              onPressed: onCancel,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 42),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                backgroundColor: c.plate,
                foregroundColor: c.danger,
                side: BorderSide(color: c.dangerLine),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Text(
                'CANCEL',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TranscribingStrip extends StatelessWidget {
  const _TranscribingStrip({
    super.key,
    required this.langName,
    this.heardText = '',
  });

  final String langName;
  final String heardText;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final heard = heardText.trim();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: c.accentSoft,
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              _StatusLed(color: c.accent, pulse: true),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Transcribing offline ($langName)…',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
              ),
            ],
          ),
          if (heard.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              '“$heard”',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: c.ink2),
            ),
          ],
          const SizedBox(height: 7),
          RepaintBoundary(
            child: _ScanShimmer(trackColor: c.line, barColor: c.accent),
          ),
        ],
      ),
    );
  }
}

class _SpeakingStrip extends StatelessWidget {
  const _SpeakingStrip({
    super.key,
    required this.replyText,
    required this.onStop,
  });

  final String replyText;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 9, 10, 9),
      decoration: BoxDecoration(
        color: c.bgSubtle,
        border: Border(top: BorderSide(color: c.accent.withValues(alpha: 0.45))),
      ),
      child: Row(
        children: <Widget>[
          RepaintBoundary(
            child: _GentleWaveBars(
              count: 5,
              barWidth: 2.5,
              maxHeight: 18,
              color: c.accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'SPEAKING',
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: c.accent,
                  ),
                ),
                if (replyText.trim().isNotEmpty)
                  Text(
                    replyText.trim(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.3,
                      color: c.ink2,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            button: true,
            label: 'Stop speaking',
            child: OutlinedButton.icon(
              key: const ValueKey<String>('june-speak-stop'),
              onPressed: onStop,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 42),
                padding: const EdgeInsets.symmetric(horizontal: 11),
                backgroundColor: c.dangerSoft,
                foregroundColor: c.danger,
                side: BorderSide(color: c.dangerLine),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.stop_rounded, size: 16),
              label: Text(
                'STOP',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MissingOrDownloadingStrip extends StatelessWidget {
  const _MissingOrDownloadingStrip({
    super.key,
    required this.langName,
    required this.status,
    required this.onDownload,
    required this.onCancel,
  });

  final String langName;
  final OfflineModelStatus status;
  final VoidCallback? onDownload;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final busy = status.isBusy;
    final pct = (status.progress * 100).round();
    final msg = busy
        ? (status.state == OfflineModelState.downloading
              ? 'Downloading $langName speech model… $pct%'
              : (status.state == OfflineModelState.verifying
                    ? 'Verifying $langName speech model (SHA-256)…'
                    : 'Extracting $langName speech model…'))
        : 'Download $langName speech model';

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: c.accentSoft,
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                busy
                    ? Icons.downloading_rounded
                    : Icons.download_for_offline_outlined,
                size: 18,
                color: c.accent,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      msg,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                      ),
                    ),
                    if (!busy)
                      Text(
                        'Offline only · SHA-256 verified',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 9.5,
                          color: c.ink3,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (busy)
                OutlinedButton(
                  onPressed: onCancel,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    foregroundColor: c.danger,
                    side: BorderSide(color: c.dangerLine),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: Text(
                    'CANCEL',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              else
                FilledButton(
                  onPressed: onDownload,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 42),
                    backgroundColor: c.accent,
                    foregroundColor: c.accentInk,
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: const Text(
                    'Download',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          if (busy) ...<Widget>[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: status.state == OfflineModelState.downloading
                    ? status.progress.clamp(0.0, 1.0)
                    : null,
                minHeight: 4,
                color: c.accent,
                backgroundColor: c.line,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Plain error message + ONE clear action (Open Settings for mic permission,
/// otherwise Dismiss).
class _ErrorStrip extends StatelessWidget {
  const _ErrorStrip({
    super.key,
    required this.error,
    required this.showOpenSettings,
    required this.onOpenSettings,
    required this.onDismiss,
  });

  final String error;
  final bool showOpenSettings;
  final VoidCallback onOpenSettings;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return _SoftShake(
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        decoration: BoxDecoration(
          color: c.dangerSoft,
          border: Border(top: BorderSide(color: c.dangerLine)),
        ),
        child: Row(
          children: <Widget>[
            Icon(Icons.error_outline, size: 18, color: c.danger),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                error,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.35,
                  color: c.danger,
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: showOpenSettings ? onOpenSettings : onDismiss,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 11),
                backgroundColor: c.plate,
                foregroundColor: c.danger,
                side: BorderSide(color: c.dangerLine),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Text(
                showOpenSettings ? 'SETTINGS' : 'DISMISS',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Real mic-level waveform painted directly from `JuneController.micLevels`.
/// Quiet mic renders quiet ticks; loud speech rises proportionally per bar.
class _MicLevelWaveform extends StatelessWidget {
  const _MicLevelWaveform({
    required this.levels,
    required this.currentLevel,
    required this.color,
    required this.trackColor,
    required this.height,
  });

  final List<double> levels;
  final double currentLevel;
  final Color color;
  final Color trackColor;
  final double height;

  @override
  Widget build(BuildContext context) {
    final samples = levels.isEmpty ? <double>[currentLevel] : levels;
    return Semantics(
      label: 'Microphone level ${(currentLevel.clamp(0.0, 1.0) * 100).round()} percent',
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _MicWaveformPainter(
            levels: samples,
            color: color,
            trackColor: trackColor,
          ),
        ),
      ),
    );
  }
}

class _MicWaveformPainter extends CustomPainter {
  const _MicWaveformPainter({
    required this.levels,
    required this.color,
    required this.trackColor,
  });

  final List<double> levels;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final count = levels.length;
    if (count == 0) return;
    final gap = 3.5;
    final rawW = (size.width - gap * (count - 1)) / count;
    final barW = rawW.clamp(2.5, 4.0);
    final totalW = barW * count + gap * (count - 1);
    final startX = (size.width - totalW) / 2;
    final midY = size.height / 2;
    final activePaint = Paint()..color = color;
    final idlePaint = Paint()..color = trackColor;

    for (var i = 0; i < count; i++) {
      final level = levels[i].clamp(0.0, 1.0);
      final h = math.max(3.5, level * size.height);
      final x = startX + i * (barW + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, midY - h / 2, barW, h),
        const Radius.circular(999),
      );
      canvas.drawRRect(rect, level > 0.04 ? activePaint : idlePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _MicWaveformPainter oldDelegate) {
    if (oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.levels.length != levels.length) {
      return true;
    }
    for (var i = 0; i < levels.length; i++) {
      if ((oldDelegate.levels[i] - levels[i]).abs() > 0.01) return true;
    }
    return false;
  }
}

class _StatusLed extends StatefulWidget {
  const _StatusLed({required this.color, this.pulse = false});

  final Color color;
  final bool pulse;

  @override
  State<_StatusLed> createState() => _StatusLedState();
}

class _StatusLedState extends State<_StatusLed>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  bool _canAnimate = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _canAnimate =
        TickerMode.valuesOf(context).enabled &&
        !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);
    _sync();
  }

  @override
  void didUpdateWidget(covariant _StatusLed oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.pulse && _canAnimate) {
      if (!_ctrl.isAnimating) _ctrl.repeat(reverse: true);
    } else {
      _ctrl.stop();
      _ctrl.value = 1.0;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(shape: BoxShape.circle, color: widget.color),
    );
    if (!widget.pulse || !_canAnimate) return dot;
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) => Opacity(
        opacity: 0.35 + 0.65 * _ctrl.value,
        child: child,
      ),
      child: dot,
    );
  }
}

class _PulseRing extends StatefulWidget {
  const _PulseRing({
    required this.color,
    required this.size,
    this.amplitude = 0.0,
  });

  final Color color;
  final double size;
  final double amplitude;

  @override
  State<_PulseRing> createState() => _PulseRingState();
}

class _PulseRingState extends State<_PulseRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );
  bool _canAnimate = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _canAnimate =
        TickerMode.valuesOf(context).enabled &&
        !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);
    if (_canAnimate) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else {
      _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_canAnimate) return const SizedBox.shrink();
    final boost = 0.25 + 0.35 * widget.amplitude.clamp(0.0, 1.0);
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, _) {
        final t = Curves.easeOutCubic.transform(_ctrl.value);
        return Transform.scale(
          scale: 1.0 + boost * t,
          child: Opacity(
            opacity: (1.0 - t) * 0.45,
            child: Container(
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.color,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Gentle staggered bar animation synced to June speaking (pauses off-screen
/// and under reduced-motion).
class _GentleWaveBars extends StatefulWidget {
  const _GentleWaveBars({
    required this.count,
    required this.barWidth,
    required this.maxHeight,
    required this.color,
  });

  final int count;
  final double barWidth;
  final double maxHeight;
  final Color color;

  @override
  State<_GentleWaveBars> createState() => _GentleWaveBarsState();
}

class _GentleWaveBarsState extends State<_GentleWaveBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  );
  bool _canAnimate = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _canAnimate =
        TickerMode.valuesOf(context).enabled &&
        !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);
    if (_canAnimate) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else {
      _ctrl.stop();
      _ctrl.value = 0.4;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.maxHeight,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, _) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List<Widget>.generate(widget.count, (i) {
              final phase = _canAnimate
                  ? (_ctrl.value * 2 * math.pi + i * 0.9)
                  : (i * 0.8);
              final wave = 0.30 + 0.70 * (0.5 + 0.5 * math.sin(phase));
              final h = math.max(3.5, widget.maxHeight * wave);
              return Container(
                width: widget.barWidth,
                height: h,
                margin: EdgeInsets.only(right: i == widget.count - 1 ? 0 : 2.5),
                decoration: BoxDecoration(
                  color: widget.color,
                  borderRadius: BorderRadius.circular(999),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}

class _ThinkingDots extends StatefulWidget {
  const _ThinkingDots({required this.color});

  final Color color;

  @override
  State<_ThinkingDots> createState() => _ThinkingDotsState();
}

class _ThinkingDotsState extends State<_ThinkingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1050),
  );
  bool _canAnimate = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _canAnimate =
        TickerMode.valuesOf(context).enabled &&
        !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);
    if (_canAnimate) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else {
      _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: List<Widget>.generate(3, (i) {
          final wave = _canAnimate
              ? 0.35 + 0.65 * (0.5 + 0.5 * math.sin((_ctrl.value * 2 * math.pi) - i * 0.9))
              : 0.75;
          return Container(
            width: 5.5,
            height: 5.5,
            margin: EdgeInsets.only(right: i == 2 ? 0 : 4),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.color.withValues(alpha: wave),
            ),
          );
        }),
      ),
    );
  }
}

class _ScanShimmer extends StatefulWidget {
  const _ScanShimmer({required this.trackColor, required this.barColor});

  final Color trackColor;
  final Color barColor;

  @override
  State<_ScanShimmer> createState() => _ScanShimmerState();
}

class _ScanShimmerState extends State<_ScanShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );
  bool _canAnimate = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _canAnimate =
        TickerMode.valuesOf(context).enabled &&
        !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);
    if (_canAnimate) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else {
      _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_canAnimate) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 3.5,
          color: widget.trackColor,
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: 0.45,
            child: Container(color: widget.barColor),
          ),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 3.5,
        child: LayoutBuilder(
          builder: (_, box) {
            final barW = box.maxWidth * 0.34;
            return Stack(
              children: <Widget>[
                Container(color: widget.trackColor),
                AnimatedBuilder(
                  animation: _ctrl,
                  builder: (_, _) {
                    final t = Curves.easeInOut.transform(_ctrl.value);
                    final left = -barW + (box.maxWidth + barW) * t;
                    return Positioned(
                      left: left,
                      top: 0,
                      bottom: 0,
                      width: barW,
                      child: Container(
                        decoration: BoxDecoration(
                          color: widget.barColor,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    );
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SoftShake extends StatefulWidget {
  const _SoftShake({required this.child});

  final Widget child;

  @override
  State<_SoftShake> createState() => _SoftShakeState();
}

class _SoftShakeState extends State<_SoftShake>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final allow =
        TickerMode.valuesOf(context).enabled &&
        !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);
    if (allow && !_started) {
      _started = true;
      _ctrl.forward();
    } else if (!allow) {
      _ctrl.stop();
      _ctrl.value = 1.0;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) {
        final dx = math.sin(_ctrl.value * math.pi * 3) * (1.0 - _ctrl.value) * 4;
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: widget.child,
    );
  }
}
