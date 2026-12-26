import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_gemini_tts.dart';
import 'package:ryvo/state/june_controller.dart';

/// Builds the Voice, AI Chat (Gemini), June's Memory, and Chat History sections
/// inside `RyvoSettingsSheet`.
List<Widget> buildJuneSettingsSections({
  required BuildContext context,
  required JuneController june,
}) {
  return <Widget>[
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
                margin: const EdgeInsets.only(top: 6, bottom: 10),
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${RyvoGeminiTtsClient.privacyDisclosure}\n'
                  '${RyvoGeminiTtsClient.pricingNote}',
                  style: TextStyle(fontSize: 11, height: 1.35, color: c.ink2),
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
              Wrap(
                spacing: 6,
                children: RyvoGeminiTtsClient.previewLanguages.entries.map((e) {
                  final sel = _previewLang == e.key;
                  return ChoiceChip(
                    label: Text(e.value.label),
                    selected: sel,
                    onSelected: (_) => setState(() => _previewLang = e.key),
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              for (final opt in RyvoGeminiTtsClient.femaleVoices)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Material(
                    color: gp.voiceName == opt.voiceName ? c.accentSoft : c.bg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                      side: BorderSide(
                        color: gp.voiceName == opt.voiceName ? c.accent : c.line,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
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
                              size: 17,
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
                                      fontWeight: FontWeight.w600,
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
                            TextButton(
                              onPressed: june.previewingVoice
                                  ? null
                                  : () => june.previewGeminiVoice(
                                      voiceName: opt.voiceName,
                                      langKey: _previewLang,
                                    ),
                              child: const Text('Preview'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: june.stopAllVoice,
                  child: const Text('Stop preview'),
                ),
              ),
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
              const SizedBox(height: 6),
              if (voices.isNotEmpty) ...<Widget>[
                DropdownButtonFormField<String>(
                  initialValue: voices.any((v) => v.voice.voiceId == vp.voiceId)
                      ? vp.voiceId
                      : voices.first.voice.voiceId,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Phone voice (prefers en-IN)',
                    isDense: true,
                  ),
                  items: voices
                      .take(25)
                      .map(
                        (v) => DropdownMenuItem<String>(
                          value: v.voice.voiceId,
                          child: Text(
                            '${v.voice.name} (${v.voice.locale})',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, color: c.ink),
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (id) {
                    if (id == null) return;
                    june.setVoicePrefs(vp.copyWith(voiceId: id));
                  },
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
              Text(
                'Rate: ${vp.rate.toStringAsFixed(2)}×',
                style: RyvoTheme.monoBase.copyWith(fontSize: 10.5, color: c.ink2),
              ),
              Slider(
                value: vp.rate,
                min: 0.6,
                max: 1.6,
                activeColor: c.accent,
                onChanged: (v) => june.setVoicePrefs(vp.copyWith(rate: v)),
              ),
              Text(
                'Pitch: ${vp.pitch.toStringAsFixed(2)}',
                style: RyvoTheme.monoBase.copyWith(fontSize: 10.5, color: c.ink2),
              ),
              Slider(
                value: vp.pitch,
                min: 0.7,
                max: 1.4,
                activeColor: c.accent,
                onChanged: (v) => june.setVoicePrefs(vp.copyWith(pitch: v)),
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: june.voice.preview,
                      child: const Text('Preview phone'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: june.stopAllVoice,
                      child: const Text('Stop'),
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
              const SizedBox(height: 10),
              TextField(
                controller: _keyCtrl,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: widget.june.gemini.hasKey
                      ? 'Replace Gemini API key'
                      : 'Gemini API key',
                  isDense: true,
                  suffixIcon: TextButton(
                    onPressed: () => setState(() => _obscure = !_obscure),
                    child: Text(
                      _obscure ? 'SHOW' : 'HIDE',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10,
                        color: c.ink3,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _modelCtrl,
                autocorrect: false,
                style: RyvoTheme.monoBase.copyWith(fontSize: 12, color: c.ink),
                decoration: const InputDecoration(
                  labelText: 'Model ID',
                  hintText: RyvoGeminiClient.defaultModel,
                  isDense: true,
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
                        backgroundColor: c.accent,
                        foregroundColor: c.accentInk,
                      ),
                      child: const Text('Save AI Settings'),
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
                      child: Text(
                        'Remove',
                        style: TextStyle(color: c.danger),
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

class _MemorySettingsCardState extends State<_MemorySettingsCard> {
  final TextEditingController _ctrl = TextEditingController();
  String? _err;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return ListenableBuilder(
      listenable: widget.june,
      builder: (context, _) {
        final mems = widget.june.memories;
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
                        setState(() => _err = null);
                      } else {
                        setState(
                          () => _err = res.reason == 'secret'
                              ? "I won't store passwords or keys in my memory."
                              : (res.reason == 'full'
                                    ? 'Memory is full (50 max).'
                                    : 'Enter a note first.'),
                        );
                      }
                    },
                    child: const Text('Add'),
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
              if (mems.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                for (var i = 0; i < mems.length; i++)
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          mems[i].text,
                          style: TextStyle(fontSize: 12.5, color: c.ink),
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close, size: 16, color: c.ink3),
                        onPressed: () => widget.june.deleteMemory(i),
                      ),
                    ],
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: widget.june.clearMemories,
                    child: Text(
                      'Clear all memories',
                      style: TextStyle(fontSize: 12, color: c.danger),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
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
        return _CardShell(
          title: 'Chat History',
          badge: '${june.messages.length} msgs',
          child: OutlinedButton(
            onPressed: june.messages.isEmpty ? null : june.clearHistory,
            child: Text(
              'Clear chat history',
              style: TextStyle(color: c.danger),
            ),
          ),
        );
      },
    );
  }
}
