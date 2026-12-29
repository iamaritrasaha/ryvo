import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/june/offline_model_manifest.dart';
import 'package:ryvo/june/offline_model_manager.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/ui/widgets/june_voice_input_bar.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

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

/// June identity section: displays June's open-access status with no
/// enrollment, passcode, or creator verification controls.
class _IdentitySettingsCard extends StatelessWidget {
  const _IdentitySettingsCard({required this.june});

  final JuneController june;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return _CardShell(
      title: 'June Identity',
      badge: 'Open',
      badgeColor: c.ink3,
      child: Text(
        'June is open to everyone. No enrollment or verification is required '
        'to chat, ask questions, or use Ryvo home automation. Created by '
        'Aritra Saha (Hrik). Unknown speakers are not assumed to be the '
        'creator, and hardware control always uses Ryvo board authentication.',
        style: TextStyle(fontSize: 12, height: 1.45, color: c.ink2),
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
  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final june = widget.june;
    return ListenableBuilder(
      listenable: june.offlineModels != null
          ? Listenable.merge(<Listenable>[june, june.offlineModels!])
          : june,
      builder: (context, _) {
        final vp = june.voice.voicePrefs;
        final op = june.offlineVoicePrefs;
        final models = june.offlineModels;
        final anyOfflineTts =
            june.hasOfflineTtsFor('en') ||
            june.hasOfflineTtsFor('hi') ||
            june.hasOfflineTtsFor('bn');
        final ttsModels = OfflineModelManifest.all
            .where((m) => m.kind == OfflineModelKind.tts)
            .toList();
        final sttModels = OfflineModelManifest.all
            .where((m) => m.kind == OfflineModelKind.stt)
            .toList();
        return _CardShell(
          title: 'Voice',
          badge: vp.muted
              ? 'Muted'
              : (anyOfflineTts ? 'Offline' : 'Auto fallback'),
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
                  'Use offline voices',
                  style: TextStyle(fontSize: 12.5, color: c.ink),
                ),
                subtitle: Text(
                  june.ttsStatusNote,
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 10,
                    color: c.ink3,
                  ),
                ),
                value: op.enabled,
                activeThumbColor: c.accent,
                onChanged: (on) => june.setOfflineVoicePrefs(
                  op.copyWith(enabled: on),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'PUSH-TO-TALK LANGUAGE',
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
                  children: kJuneLangChoices.map((choice) {
                    final (code, label, semantic) = choice;
                    final sel = op.sttLang == code;
                    return Expanded(
                      child: Semantics(
                        button: true,
                        selected: sel,
                        label: '$semantic speech recognition language',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () => june.setOfflineVoicePrefs(
                            op.copyWith(sttLang: code),
                          ),
                          child: AnimatedContainer(
                            duration: RyvoMotion.of(context, RyvoMotion.quick),
                            curve: RyvoMotion.curve,
                            constraints: const BoxConstraints(minHeight: 40),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: sel ? c.tileOn : Colors.transparent,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: sel ? c.accent : Colors.transparent,
                              ),
                            ),
                            child: Text(
                              '$label · $semantic',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: sel
                                    ? FontWeight.w700
                                    : FontWeight.w500,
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
              if (models != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  'OFFLINE VOICES',
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                    color: c.ink3,
                  ),
                ),
                const SizedBox(height: 6),
                for (final spec in ttsModels) ...<Widget>[
                  _OfflineModelRow(
                    spec: spec,
                    status: models.statusOf(spec.id),
                    onDownload: () => models.downloadAndInstall(spec),
                    onCancel: () => models.cancelDownload(spec.id),
                    onDelete: () => models.deleteModel(spec),
                    onPreview: () => june.previewOfflineVoice(spec.lang),
                  ),
                  const SizedBox(height: 6),
                ],
                const SizedBox(height: 8),
                Text(
                  'OFFLINE SPEECH RECOGNITION',
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                    color: c.ink3,
                  ),
                ),
                const SizedBox(height: 6),
                for (final spec in sttModels) ...<Widget>[
                  _OfflineModelRow(
                    spec: spec,
                    status: models.statusOf(spec.id),
                    onDownload: () => models.downloadAndInstall(spec),
                    onCancel: () => models.cancelDownload(spec.id),
                    onDelete: () => models.deleteModel(spec),
                  ),
                  const SizedBox(height: 6),
                ],
              ],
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
    final editCtrl = TextEditingController(text: entry.text);
    final next = await showRyvoDialog<String?>(
      context: context,
      eyebrow: "June's Memory",
      title: 'Correct memory',
      content: TextField(
        controller: editCtrl,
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
          onPressed: () => Navigator.of(context).pop(editCtrl.text),
          child: const Text('Save'),
        ),
      ],
    );
    editCtrl.dispose();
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
                              ? 'Saved (conflicts with an earlier note; review Uncertain).'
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

class _HistorySettingsCard extends StatelessWidget {
  const _HistorySettingsCard({required this.june});

  final JuneController june;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return ListenableBuilder(
      listenable: june.offlineModels != null
          ? Listenable.merge(<Listenable>[june, june.offlineModels!])
          : june,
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

class _OfflineModelRow extends StatelessWidget {
  const _OfflineModelRow({
    required this.spec,
    required this.status,
    required this.onDownload,
    required this.onCancel,
    required this.onDelete,
    this.onPreview,
  });

  final OfflineModelSpec spec;
  final OfflineModelStatus status;
  final VoidCallback onDownload;
  final VoidCallback onCancel;
  final VoidCallback onDelete;
  final VoidCallback? onPreview;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final pct = (status.progress * 100).round();
    final Color ledColor = switch (status.state) {
      OfflineModelState.installed => c.ok,
      OfflineModelState.error => c.danger,
      OfflineModelState.notInstalled => c.ledOff,
      _ => c.accent,
    };
    final String metaLine = switch (status.state) {
      OfflineModelState.installed =>
        'Ready · ${spec.extractedSizeMb} MB · ${spec.licenseSummary}',
      OfflineModelState.downloading => 'Downloading · $pct%',
      OfflineModelState.verifying => 'Verifying SHA-256…',
      OfflineModelState.extracting => 'Extracting…',
      OfflineModelState.error => status.error.isNotEmpty ? status.error : 'Download failed',
      OfflineModelState.notInstalled =>
        '${spec.totalDownloadMb.round()} MB · ${spec.licenseSummary}',
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: status.isInstalled
              ? c.ok.withValues(alpha: 0.6)
              : (status.state == OfflineModelState.error
                    ? c.dangerLine
                    : c.line),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ledColor,
                  boxShadow: status.isInstalled
                      ? <BoxShadow>[
                          BoxShadow(color: c.okSoft, spreadRadius: 3),
                        ]
                      : null,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      spec.displayName,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                      ),
                    ),
                    Text(
                      metaLine,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 9.5,
                        color: status.state == OfflineModelState.error
                            ? c.danger
                            : (status.isBusy ? c.accent : c.ink3),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (status.isInstalled && onPreview != null) ...<Widget>[
                InkWell(
                  borderRadius: BorderRadius.circular(7),
                  onTap: onPreview,
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 36,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      'PLAY',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: c.accent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              if (status.isBusy)
                InkWell(
                  borderRadius: BorderRadius.circular(7),
                  onTap: onCancel,
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 36,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    alignment: Alignment.center,
                    child: Text(
                      'CANCEL',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: c.danger,
                      ),
                    ),
                  ),
                )
              else if (status.isInstalled)
                InkWell(
                  borderRadius: BorderRadius.circular(7),
                  onTap: onDelete,
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 36,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    alignment: Alignment.center,
                    child: Text(
                      'DEL',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: c.ink3,
                      ),
                    ),
                  ),
                )
              else
                InkWell(
                  borderRadius: BorderRadius.circular(7),
                  onTap: onDownload,
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 36,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: c.lineStrong),
                    ),
                    child: Text(
                      'GET',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: c.accent,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (status.isBusy) ...<Widget>[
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
