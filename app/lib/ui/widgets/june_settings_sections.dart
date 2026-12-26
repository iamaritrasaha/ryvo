import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_gemini_tts.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/state/june_controller.dart';

/// Builds the Identity, Voice, AI Chat (Gemini), June's Memory, and Chat
/// History sections inside `RyvoSettingsSheet`.
List<Widget> buildJuneSettingsSections({
  required BuildContext context,
  required JuneController june,
}) {
  return <Widget>[
    _IdentitySettingsCard(june: june),
    _VoiceSettingsCard(june: june),
    _GeminiSettingsCard(june: june),
    _MemorySettingsCard(june: june),
    _HistorySettingsCard(june: june),
  ];
}

class _CardShell extends StatelessWidget {
  const _CardShell({
    required this.title,
    required this.badge,
    required this.child,
    this.badgeColor,
  });

  final String title;
  final String badge;
  final Color? badgeColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Material(
      color: c.plate,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: c.line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    title.toUpperCase(),
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: c.ink2,
                    ),
                  ),
                ),
                Text(
                  badge,
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: badgeColor ?? c.ink3,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}

/// June identity section: principal enrolment / verification / guest
/// switching. The ONLY surface where identity state can be changed —
/// all logic lives in the shared `JuneIdentityManager`, never here.
class _IdentitySettingsCard extends StatefulWidget {
  const _IdentitySettingsCard({required this.june});

  final JuneController june;

  @override
  State<_IdentitySettingsCard> createState() => _IdentitySettingsCardState();
}

class _IdentitySettingsCardState extends State<_IdentitySettingsCard> {
  String? _feedback;
  bool _feedbackOk = false;

  void _setFeedback(String text, {required bool ok}) {
    if (mounted) {
      setState(() {
        _feedback = text;
        _feedbackOk = ok;
      });
    }
  }

  Future<String?> _promptPasscode({
    required String title,
    required String actionLabel,
    String fieldLabel = 'PRINCIPAL PASSCODE',
    String? secondFieldLabel,
  }) {
    // The dialog OWNS its TextEditingControllers (created in initState,
    // disposed in dispose, which runs only after the route has fully
    // exited). Disposing controllers right after `await showDialog`
    // breaks the still-animating TextFields — controllers must outlive
    // the route's exit animation.
    return showDialog<String?>(
      context: context,
      builder: (ctx) => _PasscodeDialog(
        title: title,
        actionLabel: actionLabel,
        fieldLabel: fieldLabel,
        secondFieldLabel: secondFieldLabel,
      ),
    );
  }

  Future<void> _verify() async {
    final res = await _promptPasscode(
      title: 'Verify creator (optional)',
      actionLabel: 'Verify',
      fieldLabel: 'CREATOR PASSCODE',
    );
    if (res == null) return;
    final r = await widget.june.identity.verifyPrincipal(res);
    if (!mounted) return;
    if (r.ok) {
      _setFeedback('Creator relationship verified for this session.', ok: true);
    } else if (r.reason == 'wrong-passcode') {
      _setFeedback('Wrong passcode. June remains open to use.', ok: false);
    } else {
      _setFeedback('Could not verify.', ok: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final identity = widget.june.identity;
    return ListenableBuilder(
      listenable: identity,
      builder: (context, _) {
        final enrolled = identity.isEnrolled;
        final verified = identity.isPrincipalVerified;
        final canEnroll = identity.canEnroll;
        final badge = verified ? 'Creator' : 'Open';
        final badgeColor = verified ? c.ok : c.ink3;
        return _CardShell(
          title: 'June Identity',
          badge: badge,
          badgeColor: badgeColor,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                verified
                    ? 'Creator relationship verified for this session '
                          '(Aritra Saha / Hrik). June stays open to everyone '
                          'without requiring verification for chat or home '
                          'automation; hardware control still uses Ryvo board '
                          'authentication.'
                    : (enrolled
                          ? 'June is open to everyone — no verification is '
                                'required to chat or control Ryvo when a board '
                                'is connected. A legacy passcode is saved for '
                                'optional creator recognition only; unknown '
                                'speakers are not assumed to be the creator.'
                          : 'June is open to everyone — no enrollment or '
                                'verification is required to chat, ask '
                                'questions, or use Ryvo home automation. '
                                'Unknown speakers are not assumed to be the '
                                'creator, and hardware control always uses '
                                'Ryvo board authentication.'),
                style: TextStyle(fontSize: 12, height: 1.45, color: c.ink2),
              ),
              if (_feedback != null) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  _feedback!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _feedbackOk ? c.ok : c.danger,
                  ),
                ),
              ],
              if (canEnroll && enrolled) ...<Widget>[
                const SizedBox(height: 10),
                if (!verified)
                  FilledButton(
                    onPressed: _verify,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 42),
                      backgroundColor: c.accent,
                      foregroundColor: c.accentInk,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                    child: Text(
                      'VERIFY CREATOR (OPTIONAL)',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                      ),
                    ),
                  )
                else
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            widget.june.identity.clearCreatorVerification();
                            _setFeedback(
                              'Creator verification cleared. June remains open.',
                              ok: true,
                            );
                          },
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 42),
                            side: BorderSide(color: c.lineStrong),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                          child: Text(
                            'CLEAR CREATOR',
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                              color: c.ink,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () async {
                            final r = await widget.june.identity
                                .clearPrincipalPasscode();
                            if (!mounted) return;
                            _setFeedback(
                              r.ok
                                  ? 'Legacy passcode removed. Stored memories preserved.'
                                  : 'Could not remove legacy passcode.',
                              ok: r.ok,
                            );
                          },
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 42),
                            side: BorderSide(color: c.lineStrong),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                          child: Text(
                            'REMOVE PASSCODE',
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                              color: c.ink,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Passcode dialog that OWNS its TextEditingControllers. They are
/// created in initState and disposed in dispose — which the framework
/// runs only once the dialog route has fully exited, so the still
/// animating TextFields never touch a disposed controller.
class _PasscodeDialog extends StatefulWidget {
  const _PasscodeDialog({
    required this.title,
    required this.actionLabel,
    required this.fieldLabel,
    this.secondFieldLabel,
  });

  final String title;
  final String actionLabel;
  final String fieldLabel;
  final String? secondFieldLabel;

  @override
  State<_PasscodeDialog> createState() => _PasscodeDialogState();
}

class _PasscodeDialogState extends State<_PasscodeDialog> {
  final TextEditingController _first = TextEditingController();
  final TextEditingController _second = TextEditingController();

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final hasSecond = widget.secondFieldLabel != null;
    return AlertDialog(
      key: const ValueKey<String>('june-identity-dialog'),
      backgroundColor: c.plate,
      title: Text(widget.title, style: TextStyle(color: c.ink)),
      // Scrollable: keeps the fields reachable when the on-screen
      // keyboard shrinks the dialog on small screens.
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              widget.fieldLabel,
              style: RyvoTheme.monoBase.copyWith(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.7,
                color: c.ink3,
              ),
            ),
            const SizedBox(height: 5),
            TextField(
              key: const ValueKey<String>('june-identity-passcode-first'),
              controller: _first,
              autofocus: true,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              style: RyvoTheme.monoBase.copyWith(fontSize: 12, color: c.ink),
              decoration: const InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.fromLTRB(12, 12, 12, 12),
              ),
            ),
            if (widget.secondFieldLabel != null) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                widget.secondFieldLabel!,
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.7,
                  color: c.ink3,
                ),
              ),
              const SizedBox(height: 5),
              TextField(
                key: const ValueKey<String>('june-identity-passcode-second'),
                controller: _second,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 12,
                  color: c.ink,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.fromLTRB(12, 12, 12, 12),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: c.accent,
            foregroundColor: c.accentInk,
          ),
          onPressed: () => Navigator.of(context).pop(
            hasSecond
                ? '${_first.text}\u0000${_second.text}'
                : _first.text,
          ),
          child: Text(widget.actionLabel),
        ),
      ],
    );
  }
}

class _VoiceSettingsCard extends StatefulWidget {
  const _VoiceSettingsCard({required this.june});

  final JuneController june;

  @override
  State<_VoiceSettingsCard> createState() => _VoiceSettingsCardState();
}

class _VoiceSettingsCardState extends State<_VoiceSettingsCard> {
  String _previewLang = 'en';

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final june = widget.june;
    return ListenableBuilder(
      listenable: june,
      builder: (context, _) {
        final vp = june.voice.voicePrefs;
        final gp = june.geminiTtsPrefs;
        final voices = june.voice.rankedVoices;
        return _CardShell(
          title: 'Voice',
          badge: vp.muted
              ? 'Muted'
              : (gp.enabled && june.gemini.hasKey ? 'Gemini TTS' : 'Phone'),
          badgeColor: vp.muted ? c.ink3 : c.ok,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  'Speak June replies',
                  style: TextStyle(fontSize: 13, color: c.ink),
                ),
                value: !vp.muted,
                activeThumbColor: c.accent,
                onChanged: (on) => june.setVoicePrefs(vp.copyWith(muted: !on)),
              ),
              const Divider(height: 16),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  'Use Gemini voice (${RyvoGeminiTtsClient.defaultModel})',
                  style: TextStyle(fontSize: 12.5, color: c.ink),
                ),
                subtitle: Text(
                  june.ttsStatusNote,
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 10,
                    color: june.geminiTts?.isCoolingDown == true ? c.warn : c.ink3,
                  ),
                ),
                value: gp.enabled,
                activeThumbColor: c.accent,
                onChanged: (on) => june.setGeminiTtsPrefs(gp.copyWith(enabled: on)),
              ),
              Container(
                margin: const EdgeInsets.only(top: 6, bottom: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: c.bg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: c.line),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      width: 3,
                      height: 32,
                      margin: const EdgeInsets.only(right: 8, top: 2),
                      decoration: BoxDecoration(
                        color: c.accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            RyvoGeminiTtsClient.privacyDisclosure,
                            style: TextStyle(fontSize: 11, height: 1.35, color: c.ink2),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            RyvoGeminiTtsClient.pricingNote,
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 10,
                              height: 1.3,
                              color: c.ink3,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                'PREVIEW LANGUAGE',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.7,
                  color: c.ink3,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: c.bg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: c.line),
                ),
                child: Row(
                  children: RyvoGeminiTtsClient.previewLanguages.entries.map((e) {
                    final sel = _previewLang == e.key;
                    return Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => setState(() => _previewLang = e.key),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: sel ? c.tileOn : Colors.transparent,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: sel ? c.accent : Colors.transparent,
                            ),
                          ),
                          child: Text(
                            e.value.label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                              color: sel ? c.accent : c.ink2,
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 10),
              for (final opt in RyvoGeminiTtsClient.femaleVoices) ...<Widget>[
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Material(
                    color: gp.voiceName == opt.voiceName ? c.tileOn : c.bg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(
                        color: gp.voiceName == opt.voiceName ? c.accent : c.line,
                        width: gp.voiceName == opt.voiceName ? 1.2 : 1.0,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => june.setGeminiTtsPrefs(
                        gp.copyWith(voiceName: opt.voiceName),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              gp.voiceName == opt.voiceName
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_off,
                              size: 16,
                              color: gp.voiceName == opt.voiceName
                                  ? c.accent
                                  : c.ink3,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    opt.label,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: gp.voiceName == opt.voiceName
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      color: c.ink,
                                    ),
                                  ),
                                  Text(
                                    opt.tone,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: c.ink3,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: june.previewingVoice
                                  ? null
                                  : () => june.previewGeminiVoice(
                                      voiceName: opt.voiceName,
                                      langKey: _previewLang,
                                    ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: gp.voiceName == opt.voiceName
                                      ? c.accentSoft
                                      : c.tile,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: gp.voiceName == opt.voiceName
                                        ? c.accent
                                        : c.lineStrong,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      Icons.play_arrow_rounded,
                                      size: 13,
                                      color: gp.voiceName == opt.voiceName
                                          ? c.accent
                                          : c.ink2,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      'PREVIEW',
                                      style: RyvoTheme.monoBase.copyWith(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.5,
                                        color: gp.voiceName == opt.voiceName
                                            ? c.accent
                                            : c.ink2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              const Divider(height: 16),
              Text(
                'PHONE VOICE (OFFLINE & FALLBACK)',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.7,
                  color: c.ink3,
                ),
              ),
              const SizedBox(height: 8),
              if (voices.isNotEmpty) ...<Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: c.tile,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: c.lineStrong),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: voices.any((v) => v.voice.voiceId == vp.voiceId)
                          ? vp.voiceId
                          : voices.first.voice.voiceId,
                      isExpanded: true,
                      isDense: true,
                      dropdownColor: c.plate,
                      items: voices
                          .take(25)
                          .map(
                            (v) => DropdownMenuItem<String>(
                              value: v.voice.voiceId,
                              child: Text(
                                '${v.voice.name} (${v.voice.locale})',
                                overflow: TextOverflow.ellipsis,
                                style: RyvoTheme.monoBase.copyWith(
                                  fontSize: 12,
                                  color: c.ink,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (id) {
                        if (id == null) return;
                        june.setVoicePrefs(vp.copyWith(voiceId: id));
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ] else
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    'No Android TTS voices reported yet (install Google Speech '
                    'Services voices for en-IN / hi-IN / bn-IN).',
                    style: TextStyle(fontSize: 11.5, color: c.ink3),
                  ),
                ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _VoiceStepBox(
                      label: 'Rate',
                      value: '${vp.rate.toStringAsFixed(2)}×',
                      onDelta: (d) => june.setVoicePrefs(
                        vp.copyWith(
                          rate: (vp.rate + d * 0.05).clamp(0.6, 1.6),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _VoiceStepBox(
                      label: 'Pitch',
                      value: vp.pitch.toStringAsFixed(2),
                      onDelta: (d) => june.setVoicePrefs(
                        vp.copyWith(
                          pitch: (vp.pitch + d * 0.05).clamp(0.7, 1.4),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    flex: june.previewingVoice ? 1 : 2,
                    child: OutlinedButton.icon(
                      onPressed: june.voice.preview,
                      icon: const Icon(Icons.play_arrow_rounded, size: 16),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 42),
                        side: BorderSide(
                          color: june.previewingVoice ? c.line : c.accent,
                        ),
                        foregroundColor: june.previewingVoice ? c.ink2 : c.accent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      label: Text(
                        'PREVIEW PHONE',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: june.previewingVoice ? 2 : 1,
                    child: OutlinedButton.icon(
                      onPressed: june.stopAllVoice,
                      icon: const Icon(Icons.stop_rounded, size: 16),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 42),
                        side: BorderSide(
                          color: june.previewingVoice ? c.dangerLine : c.lineStrong,
                        ),
                        backgroundColor:
                            june.previewingVoice ? c.dangerSoft : Colors.transparent,
                        foregroundColor: june.previewingVoice ? c.danger : c.ink2,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      label: Text(
                        'STOP',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _GeminiSettingsCard extends StatefulWidget {
  const _GeminiSettingsCard({required this.june});

  final JuneController june;

  @override
  State<_GeminiSettingsCard> createState() => _GeminiSettingsCardState();
}

class _GeminiSettingsCardState extends State<_GeminiSettingsCard> {
  final TextEditingController _keyCtrl = TextEditingController();
  late final TextEditingController _modelCtrl;
  bool _obscure = true;
  String? _feedback;

  @override
  void initState() {
    super.initState();
    _modelCtrl = TextEditingController(text: widget.june.gemini.model);
  }

  @override
  void dispose() {
    _keyCtrl.clear();
    _keyCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return ListenableBuilder(
      listenable: widget.june,
      builder: (context, _) {
        final st = widget.june.gemini.status;
        final (label, col) = switch (st) {
          GeminiAiStatus.connected => ('Connected', c.ok),
          GeminiAiStatus.saved => ('Key saved', c.ok),
          GeminiAiStatus.error => ('Error', c.danger),
          GeminiAiStatus.off => ('Off', c.ink3),
        };
        return _CardShell(
          title: 'AI Chat (Gemini)',
          badge: label,
          badgeColor: col,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'Optional free Gemini API key for open-ended chat over HTTPS. '
                'Stored encrypted in Android Keystore. Local switch, timer, '
                'and routine commands work completely offline without a key.',
                style: TextStyle(fontSize: 12, height: 1.35, color: c.ink3),
              ),
              const SizedBox(height: 12),
              Text(
                widget.june.gemini.hasKey
                    ? 'REPLACE GEMINI API KEY'
                    : 'GEMINI API KEY',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.7,
                  color: c.ink3,
                ),
              ),
              const SizedBox(height: 5),
              TextField(
                controller: _keyCtrl,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                style: RyvoTheme.monoBase.copyWith(fontSize: 12, color: c.ink),
                decoration: InputDecoration(
                  hintText: 'AIzaSy…',
                  isDense: true,
                  contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                  suffixIconConstraints: const BoxConstraints(
                    minWidth: 0,
                    minHeight: 0,
                  ),
                  suffixIcon: Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(4),
                      onTap: () => setState(() => _obscure = !_obscure),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Text(
                          _obscure ? 'SHOW' : 'HIDE',
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: c.accent,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'MODEL ID',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.7,
                  color: c.ink3,
                ),
              ),
              const SizedBox(height: 5),
              TextField(
                controller: _modelCtrl,
                autocorrect: false,
                style: RyvoTheme.monoBase.copyWith(fontSize: 12, color: c.ink),
                decoration: const InputDecoration(
                  hintText: RyvoGeminiClient.defaultModel,
                  isDense: true,
                  contentPadding: EdgeInsets.fromLTRB(12, 12, 12, 12),
                ),
              ),
              if (_feedback != null) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  _feedback!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.ok,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: FilledButton(
                      onPressed: () async {
                        await widget.june.saveGeminiSettings(
                          modelId: _modelCtrl.text,
                          apiKey: _keyCtrl.text,
                        );
                        _keyCtrl.clear();
                        if (mounted) {
                          setState(
                            () => _feedback = 'Saved Gemini settings in Keystore.',
                          );
                        }
                      },
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 42),
                        backgroundColor: c.accent,
                        foregroundColor: c.accentInk,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                      child: Text(
                        'SAVE AI SETTINGS',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.7,
                        ),
                      ),
                    ),
                  ),
                  if (widget.june.gemini.hasKey) ...<Widget>[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () async {
                        await widget.june.removeGeminiKey();
                        if (mounted) {
                          setState(() => _feedback = 'API key removed.');
                        }
                      },
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 42),
                        side: BorderSide(color: c.lineStrong),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                      child: Text(
                        'REMOVE',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: c.danger,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MemorySettingsCard extends StatefulWidget {
  const _MemorySettingsCard({required this.june});

  final JuneController june;

  @override
  State<_MemorySettingsCard> createState() => _MemorySettingsCardState();
}

enum _MemoryFilter { active, uncertain, archived }

class _MemorySettingsCardState extends State<_MemorySettingsCard> {
  final TextEditingController _ctrl = TextEditingController();
  final TextEditingController _searchCtrl = TextEditingController();
  _MemoryFilter _filter = _MemoryFilter.active;
  final Set<String> _selectedIds = <String>{};
  String? _err;
  String? _info;
  bool _consolidating = false;

  @override
  void dispose() {
    _ctrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _correctDialog(JuneMemoryEntry entry) async {
    final next = await showDialog<String?>(
      context: context,
      builder: (ctx) => _MemoryEditDialog(initialText: entry.text),
    );
    if (next == null || next.trim().isEmpty || !mounted) return;
    final res = await widget.june.correctMemory(
      id: entry.id,
      newContent: next,
    );
    if (!mounted) return;
    if (res.ok) {
      setState(() {
        _err = null;
        _info = 'Updated memory.';
      });
    } else {
      setState(() {
        _info = null;
        _err = res.reason == 'secret'
            ? "I won't store passwords or keys in my memory."
            : 'Could not update that memory.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return ListenableBuilder(
      listenable: widget.june,
      builder: (context, _) {
        final mems = widget.june.memories;
        final uncertain = widget.june.uncertainMemories;
        final archived = widget.june.archivedMemories;
        final baseList = switch (_filter) {
          _MemoryFilter.active => mems,
          _MemoryFilter.uncertain => uncertain,
          _MemoryFilter.archived => archived,
        };
        final q = _searchCtrl.text.trim();
        final visible = q.isEmpty
            ? baseList
            : baseList
                  .where(
                    (e) =>
                        e.text.toLowerCase().contains(q.toLowerCase()) ||
                        e.category.name.contains(q.toLowerCase()) ||
                        e.topics.any((t) => t.contains(q.toLowerCase())),
                  )
                  .toList();
        final hasAny = mems.isNotEmpty || archived.isNotEmpty;
        final validVisibleIds = visible.map((e) => e.id).toSet();
        final activeSelection = _selectedIds.intersection(validVisibleIds);

        return _CardShell(
          title: "June's Memory",
          badge: '${mems.length} / 50',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'Stored locally on your phone. Passwords, API keys, OTPs, and '
                'PINs are automatically refused.',
                style: TextStyle(fontSize: 12, color: c.ink3),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      maxLength: 300,
                      decoration: const InputDecoration(
                        hintText: 'Add a note for June…',
                        isDense: true,
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () async {
                      final res = await widget.june.addMemory(_ctrl.text);
                      if (!mounted) return;
                      if (res.ok) {
                        _ctrl.clear();
                        setState(() {
                          _err = null;
                          _info = res.conflicts.isNotEmpty
                              ? 'Saved (conflicts with an earlier note — review Uncertain).'
                              : null;
                        });
                      } else {
                        setState(() {
                          _info = null;
                          _err = res.reason == 'secret'
                              ? "I won't store passwords or keys in my memory."
                              : (res.reason == 'full'
                                    ? 'Memory is full (50 max).'
                                    : 'Enter a note first.');
                        });
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 42),
                      side: BorderSide(color: c.lineStrong),
                      foregroundColor: c.ink,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: Text(
                      'ADD',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                ],
              ),
              if (_err != null) ...<Widget>[
                const SizedBox(height: 5),
                Text(
                  _err!,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: c.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (_info != null) ...<Widget>[
                const SizedBox(height: 5),
                Text(
                  _info!,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: c.ok,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (hasAny) ...<Widget>[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    _MemoryFilterChip(
                      label: 'Active (${mems.length})',
                      selected: _filter == _MemoryFilter.active,
                      onTap: () => setState(() {
                        _filter = _MemoryFilter.active;
                        _selectedIds.clear();
                      }),
                    ),
                    _MemoryFilterChip(
                      label: 'Uncertain (${uncertain.length})',
                      selected: _filter == _MemoryFilter.uncertain,
                      warn: uncertain.isNotEmpty,
                      onTap: () => setState(() {
                        _filter = _MemoryFilter.uncertain;
                        _selectedIds.clear();
                      }),
                    ),
                    _MemoryFilterChip(
                      label: 'Archived (${archived.length})',
                      selected: _filter == _MemoryFilter.archived,
                      onTap: () => setState(() {
                        _filter = _MemoryFilter.archived;
                        _selectedIds.clear();
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Recall or filter by subject…',
                    isDense: true,
                    prefixIcon: Icon(Icons.search, size: 16, color: c.ink3),
                    suffixIcon: q.isEmpty
                        ? null
                        : IconButton(
                            icon: Icon(Icons.clear, size: 16, color: c.ink3),
                            onPressed: () => setState(_searchCtrl.clear),
                          ),
                  ),
                ),
                const SizedBox(height: 8),
                if (visible.isEmpty)
                  Text(
                    q.isNotEmpty
                        ? 'No memories match "$q".'
                        : (_filter == _MemoryFilter.uncertain
                              ? 'No uncertain memories to review.'
                              : 'No archived memories.'),
                    style: TextStyle(fontSize: 12, color: c.ink3),
                  )
                else
                  for (final entry in visible)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        SizedBox(
                          width: 28,
                          height: 28,
                          child: Checkbox(
                            value: _selectedIds.contains(entry.id),
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            onChanged: (checked) => setState(() {
                              if (checked == true) {
                                _selectedIds.add(entry.id);
                              } else {
                                _selectedIds.remove(entry.id);
                              }
                            }),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                entry.text,
                                style: TextStyle(fontSize: 12.5, color: c.ink),
                              ),
                              Text(
                                <String>[
                                  entry.category.name.toUpperCase(),
                                  if (entry.isUncertain) 'UNCERTAIN',
                                  if (entry.hasContradiction) 'CONFLICT',
                                  if (entry.relations.isNotEmpty)
                                    '${entry.relations.length} link${entry.relations.length == 1 ? '' : 's'}',
                                ].join(' · '),
                                style: RyvoTheme.monoBase.copyWith(
                                  fontSize: 9.5,
                                  color: entry.hasContradiction || entry.isUncertain
                                      ? c.warn
                                      : c.ink3,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_filter == _MemoryFilter.archived)
                          IconButton(
                            tooltip: 'Restore',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(Icons.restore, size: 16, color: c.accent),
                            onPressed: () async {
                              await widget.june.restoreArchivedMemory(entry.id);
                            },
                          )
                        else ...<Widget>[
                          if (entry.isUncertain || entry.hasContradiction)
                            IconButton(
                              tooltip: 'Confirm',
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                Icons.check_circle_outline,
                                size: 16,
                                color: c.ok,
                              ),
                              onPressed: () async {
                                await widget.june.confirmMemory(
                                  entry.id,
                                  supersedeConflicts: entry.hasContradiction,
                                );
                              },
                            ),
                          IconButton(
                            tooltip: 'Correct',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.edit_outlined,
                              size: 16,
                              color: c.ink3,
                            ),
                            onPressed: () => _correctDialog(entry),
                          ),
                        ],
                        IconButton(
                          tooltip: 'Delete',
                          visualDensity: VisualDensity.compact,
                          icon: Icon(Icons.close, size: 16, color: c.ink3),
                          onPressed: () async {
                            _selectedIds.remove(entry.id);
                            await widget.june.deleteMemoryById(entry.id);
                          },
                        ),
                      ],
                    ),
                const SizedBox(height: 4),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 4,
                  children: <Widget>[
                    if (activeSelection.isNotEmpty)
                      TextButton(
                        onPressed: () async {
                          final ids = Set<String>.of(activeSelection);
                          await widget.june.deleteMemoriesByIds(ids);
                          if (mounted) {
                            setState(() {
                              _selectedIds.removeAll(ids);
                              _info = 'Deleted ${ids.length} selected.';
                            });
                          }
                        },
                        child: Text(
                          'Delete selected (${activeSelection.length})',
                          style: TextStyle(fontSize: 12, color: c.danger),
                        ),
                      ),
                    if (widget.june.gemini.hasKey && mems.length >= 2)
                      TextButton(
                        onPressed: _consolidating
                            ? null
                            : () async {
                                setState(() => _consolidating = true);
                                final rep = await widget.june
                                    .consolidateMemoriesWithAi();
                                if (mounted) {
                                  setState(() {
                                    _consolidating = false;
                                    _info =
                                        'Consolidated: ${rep.mergedDuplicates} merged, '
                                        '${rep.linksUpdated} links refreshed.';
                                  });
                                }
                              },
                        child: Text(
                          _consolidating ? 'Consolidating…' : 'Consolidate',
                          style: TextStyle(fontSize: 12, color: c.accent),
                        ),
                      ),
                    TextButton(
                      onPressed: () async {
                        _selectedIds.clear();
                        await widget.june.clearMemories();
                      },
                      child: Text(
                        'Clear all memories',
                        style: TextStyle(fontSize: 12, color: c.danger),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _MemoryFilterChip extends StatelessWidget {
  const _MemoryFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.warn = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? c.accentSoft : c.bg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? c.accent : (warn ? c.warn : c.line),
          ),
        ),
        child: Text(
          label,
          style: RyvoTheme.monoBase.copyWith(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: selected ? c.accent : (warn ? c.warn : c.ink2),
          ),
        ),
      ),
    );
  }
}

class _MemoryEditDialog extends StatefulWidget {
  const _MemoryEditDialog({required this.initialText});

  final String initialText;

  @override
  State<_MemoryEditDialog> createState() => _MemoryEditDialogState();
}

class _MemoryEditDialogState extends State<_MemoryEditDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return AlertDialog(
      backgroundColor: c.plate,
      title: Text('Correct memory', style: TextStyle(color: c.ink)),
      content: TextField(
        controller: _ctrl,
        maxLength: 300,
        autofocus: true,
        maxLines: 3,
        decoration: const InputDecoration(
          hintText: 'Enter corrected memory…',
          isDense: true,
          counterText: '',
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: c.accent,
            foregroundColor: c.accentInk,
          ),
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _HistorySettingsCard extends StatelessWidget {
  const _HistorySettingsCard({required this.june});

  final JuneController june;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return ListenableBuilder(
      listenable: june,
      builder: (context, _) {
        final hasMsgs = june.messages.isNotEmpty;
        return _CardShell(
          title: 'Chat History',
          badge: '${june.messages.length} msgs',
          child: OutlinedButton(
            onPressed: hasMsgs ? june.clearHistory : null,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 40),
              side: BorderSide(
                color: hasMsgs ? c.dangerLine : c.line,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: Text(
              'Clear chat history',
              style: TextStyle(
                color: hasMsgs ? c.danger : c.ink3,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Voice rate/pitch adjustment using the app's stepper-box idiom
/// (matches `_StepperBox` on the Room Plate — the app has no sliders).
class _VoiceStepBox extends StatelessWidget {
  const _VoiceStepBox({
    required this.label,
    required this.value,
    required this.onDelta,
  });

  final String label;
  final String value;
  final ValueChanged<int> onDelta;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: RyvoTheme.monoBase.copyWith(fontSize: 9.5, color: c.ink3),
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              _StepMiniBtn(label: '−', onTap: () => onDelta(-1)),
              Expanded(
                child: Text(
                  value,
                  textAlign: TextAlign.center,
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
              ),
              _StepMiniBtn(label: '+', onTap: () => onDelta(1)),
            ],
          ),
        ],
      ),
    );
  }
}

class _StepMiniBtn extends StatelessWidget {
  const _StepMiniBtn({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.tile,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: c.lineStrong),
        ),
        child: Text(
          label,
          style: RyvoTheme.monoBase.copyWith(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: c.ink,
          ),
        ),
      ),
    );
  }
}
