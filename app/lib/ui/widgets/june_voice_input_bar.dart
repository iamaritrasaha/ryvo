import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/june/offline_model_manager.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

/// Compact hardware-styled mode strip shared by both June screens:
/// live LED status dot, inline `EN | HI | BN` push-to-talk switcher, and an
/// animated `STOP` chip that slides in only while June is speaking.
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
    final langUp = lang.toUpperCase();
    final muted = june.voice.voicePrefs.muted;

    final (Color ledColor, String statusText, bool pulse) = switch (june.sttUiState) {
      JuneSttUiState.listening => (c.accent, 'LISTENING · $langUp', true),
      JuneSttUiState.transcribing => (c.accent, 'TRANSCRIBING · $langUp', true),
      JuneSttUiState.modelMissing => (c.warn, 'MODEL MISSING · $langUp', false),
      JuneSttUiState.error => (c.danger, 'MIC ERROR', false),
      JuneSttUiState.idle => muted
          ? (c.ink3, 'MUTED · $langUp', false)
          : (june.speaking
                ? (c.accent, 'SPEAKING · $langUp', true)
                : (c.ok, 'OFFLINE · $langUp', false)),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: c.plate,
        border: Border(bottom: BorderSide(color: c.line)),
      ),
      child: Row(
        children: <Widget>[
          _StatusLed(color: ledColor, pulse: pulse),
          const SizedBox(width: 7),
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
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: june.sttUiState == JuneSttUiState.idle && !june.speaking
                        ? c.ink3
                        : ledColor,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          // Inline EN | HI | BN switcher (no detour to Settings needed).
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: c.bg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: c.line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: const <String>['en', 'hi', 'bn'].map((code) {
                final sel = lang == code;
                return InkWell(
                  borderRadius: BorderRadius.circular(4),
                  onTap: june.listening || june.transcribing
                      ? null
                      : () => june.setOfflineVoicePrefs(
                            june.offlineVoicePrefs.copyWith(sttLang: code),
                          ),
                  child: AnimatedContainer(
                    duration: RyvoMotion.of(context, RyvoMotion.quick),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: sel ? c.tileOn : Colors.transparent,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      code.toUpperCase(),
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: sel ? c.accent : c.ink3,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          AnimatedSize(
            duration: RyvoMotion.of(context, RyvoMotion.quick),
            curve: RyvoMotion.curve,
            child: june.speaking
                ? Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: RyvoPressScale(
                      scale: 0.92,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: june.stopAllVoice,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: c.dangerSoft,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: c.dangerLine),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: c.danger,
                                  borderRadius: BorderRadius.circular(1),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'STOP',
                                style: RyvoTheme.monoBase.copyWith(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.5,
                                  color: c.danger,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// 5-bar terracotta wave shown inside June's active reply bubble while speaking.
class JuneSpeakingBars extends StatelessWidget {
  const JuneSpeakingBars({super.key});

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Container(
        padding: const EdgeInsets.only(top: 6),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.line)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _AnimatedWaveBars(
              count: 5,
              barWidth: 2.5,
              maxHeight: 13,
              color: c.accent,
              amplitude: 0.85,
            ),
            const SizedBox(width: 8),
            Text(
              'SPEAKING · TAP MIC TO INTERRUPT',
              style: RyvoTheme.monoBase.copyWith(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: c.accent,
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
            amplitude: june.micAmplitude,
            seconds: june.recordingSeconds,
            onCancel: june.cancelPushToTalk,
          );
        } else if (showTranscribing) {
          strip = _TranscribingStrip(
            key: const ValueKey<String>('strip-transcribing'),
            langName: langName,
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
            showError;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            RyvoCollapsible(
              open: hasStrip,
              child: strip,
            ),
            // Input row: animated push-to-talk mic + text + send.
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: c.plate,
                border: Border(top: BorderSide(color: c.line)),
              ),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        if (showListening)
                          _PulseRing(color: c.accent, size: 40),
                        GestureDetector(
                          onLongPressStart: june.busy || june.transcribing
                              ? null
                              : (_) => june.startPushToTalk(),
                          onLongPressEnd: june.listening
                              ? (_) => june.stopPushToTalk()
                              : null,
                          child: RyvoPressScale(
                            scale: 0.9,
                            enabled: !june.busy && !june.transcribing,
                            child: OutlinedButton(
                              key: const ValueKey<String>('june-mic-button'),
                              onPressed: june.busy || june.transcribing
                                  ? null
                                  : () {
                                      if (june.listening) {
                                        june.stopPushToTalk();
                                      } else {
                                        june.startPushToTalk();
                                      }
                                    },
                              style: OutlinedButton.styleFrom(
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
                              child: Icon(
                                showTranscribing
                                    ? Icons.hourglass_top_rounded
                                    : (showListening
                                          ? Icons.stop_rounded
                                          : Icons.mic_none_outlined),
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: TextField(
                      controller: inputController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => onSend(),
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
                      enabled: !june.busy,
                      child: FilledButton(
                        onPressed: june.busy ? null : onSend,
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
        );
      },
    );
  }
}

class _ListeningStrip extends StatelessWidget {
  const _ListeningStrip({
    super.key,
    required this.langName,
    required this.amplitude,
    required this.seconds,
    required this.onCancel,
  });

  final String langName;
  final double amplitude;
  final int seconds;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final mm = (seconds ~/ 60).toString().padLeft(2, '0');
    final ss = (seconds % 60).toString().padLeft(2, '0');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: c.accentSoft,
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: Row(
        children: <Widget>[
          _AnimatedWaveBars(
            count: 9,
            barWidth: 3,
            maxHeight: 22,
            color: c.accent,
            amplitude: amplitude,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Listening ($langName)…',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                Text(
                  'Release or tap stop to send',
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 9.5,
                    color: c.ink3,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '$mm:$ss',
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: c.accent,
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onCancel,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: c.dangerLine),
              ),
              child: Text(
                'CANCEL',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: c.danger,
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
  const _TranscribingStrip({super.key, required this.langName});

  final String langName;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
              Text(
                'Transcribing offline ($langName)…',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: c.ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _ScanShimmer(trackColor: c.line, barColor: c.accent),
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
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
                size: 16,
                color: c.accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      msg,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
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
              if (busy)
                TextButton(
                  onPressed: onCancel,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'CANCEL',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      color: c.danger,
                    ),
                  ),
                )
              else
                FilledButton(
                  onPressed: onDownload,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: c.accent,
                    foregroundColor: c.accentInk,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: const Text(
                    'Download',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          if (busy) ...<Widget>[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: status.state == OfflineModelState.downloading
                    ? status.progress.clamp(0.0, 1.0)
                    : null,
                minHeight: 3,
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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: c.dangerSoft,
          border: Border(top: BorderSide(color: c.dangerLine)),
        ),
        child: Row(
          children: <Widget>[
            Icon(Icons.error_outline, size: 15, color: c.danger),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                error,
                style: TextStyle(fontSize: 12, height: 1.3, color: c.danger),
              ),
            ),
            if (showOpenSettings)
              TextButton(
                onPressed: onOpenSettings,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  'SETTINGS',
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: c.danger,
                  ),
                ),
              ),
            TextButton(
              onPressed: onDismiss,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                'OK',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: c.danger,
                ),
              ),
            ),
          ],
        ),
      ),
    );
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

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _StatusLed oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.pulse) {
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
    final disable = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final dot = Container(
      width: 6.5,
      height: 6.5,
      decoration: BoxDecoration(shape: BoxShape.circle, color: widget.color),
    );
    if (!widget.pulse || disable) return dot;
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
  const _PulseRing({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  State<_PulseRing> createState() => _PulseRingState();
}

class _PulseRingState extends State<_PulseRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      return const SizedBox.shrink();
    }
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, _) {
        final t = Curves.easeOutCubic.transform(_ctrl.value);
        return Transform.scale(
          scale: 1.0 + 0.42 * t,
          child: Opacity(
            opacity: (1.0 - t) * 0.55,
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

class _AnimatedWaveBars extends StatefulWidget {
  const _AnimatedWaveBars({
    required this.count,
    required this.barWidth,
    required this.maxHeight,
    required this.color,
    required this.amplitude,
  });

  final int count;
  final double barWidth;
  final double maxHeight;
  final Color color;
  final double amplitude;

  @override
  State<_AnimatedWaveBars> createState() => _AnimatedWaveBarsState();
}

class _AnimatedWaveBarsState extends State<_AnimatedWaveBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disable = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final amp = widget.amplitude.clamp(0.18, 1.0);
    return SizedBox(
      height: widget.maxHeight,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, _) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List<Widget>.generate(widget.count, (i) {
              final phase = disable ? 0.5 : (_ctrl.value * 2 * math.pi + i * 0.85);
              final wave = disable ? 0.6 : (0.32 + 0.68 * (0.5 + 0.5 * math.sin(phase)));
              final h = math.max(4.0, widget.maxHeight * wave * amp);
              return Container(
                width: widget.barWidth,
                height: h,
                margin: EdgeInsets.only(right: i == widget.count - 1 ? 0 : 3),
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
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: LinearProgressIndicator(
          minHeight: 3,
          color: widget.barColor,
          backgroundColor: widget.trackColor,
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 3,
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
    duration: const Duration(milliseconds: 300),
  )..forward();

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
        final dx = math.sin(_ctrl.value * math.pi * 3) * (1.0 - _ctrl.value) * 4.5;
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: widget.child,
    );
  }
}
