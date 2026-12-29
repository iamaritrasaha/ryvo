import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/routine_codec.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/room_state.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

/// Routines card rendered inside the Room Plate screen.
class RoutinesSection extends StatefulWidget {
  const RoutinesSection({super.key, required this.controller});

  final RyvoRoomController controller;

  @override
  State<RoutinesSection> createState() => _RoutinesSectionState();
}

class _RoutinesSectionState extends State<RoutinesSection> {
  int _armedDeleteSlot = -1;
  Timer? _disarmTimer;

  @override
  void dispose() {
    _disarmTimer?.cancel();
    super.dispose();
  }

  void _handleDeleteTap(int slot) {
    if (_armedDeleteSlot == slot) {
      _disarmTimer?.cancel();
      setState(() => _armedDeleteSlot = -1);
      widget.controller.deleteRoutine(slot);
      return;
    }
    _disarmTimer?.cancel();
    setState(() => _armedDeleteSlot = slot);
    _disarmTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _armedDeleteSlot = -1);
    });
  }

  void _openEditor(int slot) {
    final existing = slot >= 0 ? widget.controller.state.routines[slot] : null;
    if (slot < 0 && widget.controller.state.routines.every((r) => r != null)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All 6 routine slots are full. Delete one first.'),
        ),
      );
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _RoutineEditorSheet(
        controller: widget.controller,
        slot: slot,
        existing: existing,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final s = widget.controller.state;
    final rs = s.routineStatus;
    final busy = s.routineBusy;

    final (syncText, syncColor, syncBg) = switch (rs?.synced) {
      true => (
        rs!.clock.isNotEmpty ? 'Synced · ${rs.clock} IST' : 'Time synced',
        c.ok,
        c.okSoft,
      ),
      false => ('Time not synced', c.danger, c.dangerSoft),
      null => ('…', c.ink3, c.bgSubtle),
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(15, 0, 15, 18),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.plate,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'ROUTINES',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: c.ink2,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: syncBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    syncText,
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: syncColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              rs?.synced == false
                  ? "Warning: Ryvo's clock isn't synced, so daily schedules won't "
                        'run yet. Routines run on Ryvo, can never turn everything '
                        'on, and missed schedules are skipped after a restart.'
                  : 'Saved on Ryvo and run there even with this app closed. Only '
                        'switches, all-off, and delays, never all-on.',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: rs?.synced == false ? c.warn : c.ink3,
              ),
            ),

            // Running / queued strip (smooth expand/collapse)
            RyvoCollapsible(
              open: rs != null && (rs.isRunning || rs.queuedCount > 0),
              child: rs == null || (!rs.isRunning && rs.queuedCount == 0)
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: c.accentSoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: c.accent),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Text(
                              rs.isRunning
                                  ? 'Running "${_runningLabel(rs, s.routines)}": '
                                        'step ${(rs.runningStep + 1).clamp(1, rs.runningOf > 0 ? rs.runningOf : rs.runningStep + 1)} '
                                        'of ${rs.runningOf > 0 ? rs.runningOf : '?'}'
                                        '${rs.runningWaitSeconds > 0 ? ', ${formatDuration(rs.runningWaitSeconds)} left' : ''}'
                                        '${rs.queuedCount > 0 ? ' · ${rs.queuedCount} queued' : ''}'
                                  : '${rs.queuedCount} routine${rs.queuedCount == 1 ? '' : 's'} queued',
                              style: RyvoTheme.monoBase.copyWith(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: c.ink,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: busy
                                        ? null
                                        : widget.controller.stopRoutines,
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      foregroundColor: c.ink,
                                      side: BorderSide(color: c.lineStrong),
                                    ),
                                    child: const Text('Stop all'),
                                  ),
                                ),
                                if (rs.queuedCount > 0) ...<Widget>[
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton(
                              onPressed: busy
                                  ? null
                                  : widget.controller.cancelRoutineQueue,
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                foregroundColor: c.ink,
                                side: BorderSide(color: c.lineStrong),
                              ),
                              child: const Text('Clear queue'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              ),
            ),

            const SizedBox(height: 10),
            for (var i = 0; i < RyvoConstants.routineSlotCount; i++) ...<Widget>[
              if (i > 0) const SizedBox(height: 7),
              _buildSlotRow(i, s.routines[i], s.names, busy, c),
            ],

            const SizedBox(height: 12),
            SizedBox(
              height: 42,
              child: FilledButton(
                onPressed: busy ? null : () => _openEditor(-1),
                style: FilledButton.styleFrom(
                  backgroundColor: c.accent,
                  foregroundColor: c.accentInk,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                child: Text(
                  'NEW ROUTINE',
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSlotRow(
    int i,
    RoutineDef? def,
    List<String> switchNames,
    bool busy,
    RyvoColors c,
  ) {
    if (def == null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: c.bg,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: c.line),
        ),
        child: Text(
          'Slot ${i + 1} · empty',
          style: RyvoTheme.monoBase.copyWith(fontSize: 11, color: c.ink3),
        ),
      );
    }

    final armed = _armedDeleteSlot == i;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.tile,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  def.name,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
              ),
              Text(
                def.scheduleSummary(),
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10.5,
                  color: def.isScheduled ? c.accent : c.ink3,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            def.stepsSummary(switchNames),
            style: TextStyle(fontSize: 12, color: c.ink2),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              _MiniBtn(
                label: 'Run',
                onTap: busy ? null : () => widget.controller.runRoutine(i),
              ),
              const SizedBox(width: 6),
              _MiniBtn(
                label: 'Edit',
                onTap: busy ? null : () => _openEditor(i),
              ),
              const Spacer(),
              _MiniBtn(
                label: armed ? 'Confirm?' : 'Delete',
                danger: true,
                filledDanger: armed,
                onTap: busy ? null : () => _handleDeleteTap(i),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _runningLabel(RoutineRunStatus rs, List<RoutineDef?> list) {
    final slot = rs.runningSlot;
    if (slot != null && slot >= 0 && slot < list.length && list[slot] != null) {
      return list[slot]!.name;
    }
    return rs.runningName.isNotEmpty ? rs.runningName : 'Routine';
  }
}

class _MiniBtn extends StatelessWidget {
  const _MiniBtn({
    required this.label,
    required this.onTap,
    this.danger = false,
    this.filledDanger = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool danger;
  final bool filledDanger;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: filledDanger ? c.danger : c.plate,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: danger ? c.dangerLine : c.lineStrong),
        ),
        child: Text(
          label,
          style: RyvoTheme.monoBase.copyWith(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: filledDanger
                ? Theme.of(context).colorScheme.onError
                : (danger ? c.danger : c.ink),
          ),
        ),
      ),
    );
  }
}

class _DraftStep {
  _DraftStep({
    required this.kind,
    this.channel = 1,
    this.turnOn = false,
    this.waitSeconds = 60,
  }) : id = _nextId++;

  static int _nextId = 0;
  final int id;
  RoutineStepKind kind;
  int channel;
  bool turnOn;
  int waitSeconds;

  RoutineStep toStep() => switch (kind) {
    RoutineStepKind.switchAction => RoutineStep.switchAction(
      channel: channel,
      turnOn: turnOn,
    ),
    RoutineStepKind.allOff => const RoutineStep.allOff(),
    RoutineStepKind.wait => RoutineStep.wait(waitSeconds: waitSeconds),
  };
}

class _RoutineEditorSheet extends StatefulWidget {
  const _RoutineEditorSheet({
    required this.controller,
    required this.slot,
    required this.existing,
  });

  final RyvoRoomController controller;
  final int slot;
  final RoutineDef? existing;

  @override
  State<_RoutineEditorSheet> createState() => _RoutineEditorSheetState();
}

class _RoutineEditorSheetState extends State<_RoutineEditorSheet> {
  late final TextEditingController _nameCtrl;
  late List<_DraftStep> _steps;
  bool _schedOn = false;
  TimeOfDay _time = const TimeOfDay(hour: 22, minute: 0);
  int _daysMask = 0x7F;
  String? _error;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    _nameCtrl = TextEditingController(text: ex?.name ?? '');
    if (ex != null && ex.steps.isNotEmpty) {
      _steps = ex.steps
          .map(
            (st) => _DraftStep(
              kind: st.kind,
              channel: st.channel == 0 ? 1 : st.channel,
              turnOn: st.turnOn,
              waitSeconds: st.waitSeconds > 0 ? st.waitSeconds : 60,
            ),
          )
          .toList();
    } else {
      _steps = <_DraftStep>[
        _DraftStep(kind: RoutineStepKind.switchAction, channel: 1, turnOn: false),
      ];
    }
    if (ex != null && ex.isScheduled) {
      _schedOn = true;
      final parts = ex.time!.split(':');
      _time = TimeOfDay(
        hour: int.tryParse(parts[0]) ?? 22,
        minute: int.tryParse(parts[1]) ?? 0,
      );
      _daysMask = ex.daysMask ?? 0x7F;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  String get _time24 =>
      '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}';

  int _previewBytes() {
    final enc = RoutineCodec.encode(
      name: _nameCtrl.text.isEmpty ? 'x' : _nameCtrl.text,
      steps: _steps.map((d) => d.toStep()).toList(),
      time: _schedOn ? _time24 : null,
      daysMask: _schedOn ? (_daysMask == 0 ? 1 : _daysMask) : null,
    );
    return enc.encoded != null ? utf8.encode(enc.encoded!).length : 0;
  }

  Future<void> _save() async {
    final steps = _steps.map((d) => d.toStep()).toList();
    final res = await widget.controller.saveRoutine(
      slot: widget.slot,
      name: _nameCtrl.text,
      steps: steps,
      time: _schedOn ? _time24 : null,
      daysMask: _schedOn ? _daysMask : null,
    );
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop();
    } else {
      setState(() => _error = res.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final switchNames = widget.controller.state.names;
    final busy = widget.controller.state.routineBusy;
    final bytes = _previewBytes();
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.9,
      ),
      decoration: BoxDecoration(
        color: c.plate,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(top: BorderSide(color: c.line)),
      ),
      padding: EdgeInsets.fromLTRB(16, 12, 16, 18 + bottomInset),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.lineStrong,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      widget.slot >= 0 ? 'Edit Routine' : 'New Routine',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                  ),
                  Text(
                    '$bytes / ${RyvoConstants.routineMaxBytes} B',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 10.5,
                      color: bytes > RyvoConstants.routineMaxBytes
                          ? c.danger
                          : c.ink3,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameCtrl,
                maxLength: RyvoConstants.routineMaxNameChars,
                decoration: const InputDecoration(
                  labelText: 'Routine name (e.g. good night)',
                  counterText: '',
                ),
                onChanged: (_) => setState(() => _error = null),
              ),
              const SizedBox(height: 12),
              Text(
                'STEPS (MAX ${RyvoConstants.routineMaxSteps} · NO ALL-ON)',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: c.ink2,
                ),
              ),
              const SizedBox(height: 6),
              for (var i = 0; i < _steps.length; i++) ...<Widget>[
                _buildStepRow(i, switchNames, c),
                const SizedBox(height: 6),
              ],
              OutlinedButton.icon(
                onPressed: _steps.length >= RyvoConstants.routineMaxSteps
                    ? null
                    : () => setState(() {
                        _steps.add(
                          _DraftStep(
                            kind: RoutineStepKind.switchAction,
                            channel: 1,
                            turnOn: false,
                          ),
                        );
                      }),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add step'),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'DAILY SCHEDULE',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink2,
                    ),
                  ),
                  Switch(
                    value: _schedOn,
                    activeTrackColor: c.accent,
                    onChanged: (v) => setState(() {
                      _schedOn = v;
                      _error = null;
                    }),
                  ),
                ],
              ),
              if (_schedOn) ...<Widget>[
                Row(
                  children: <Widget>[
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await showTimePicker(
                          context: context,
                          initialTime: _time,
                        );
                        if (picked != null && mounted) {
                          setState(() => _time = picked);
                        }
                      },
                      icon: const Icon(Icons.schedule, size: 16),
                      label: Text(
                        RoutineCodec.format12h(_time24),
                        style: RyvoTheme.monoBase.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (var d = 0; d < 7; d++)
                      FilterChip(
                        label: Text(
                          RoutineCodec.dayAbbreviations[d],
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        selected: (_daysMask & (1 << d)) != 0,
                        selectedColor: c.accentSoft,
                        checkmarkColor: c.accent,
                        onSelected: (_) => setState(() {
                          _daysMask ^= (1 << d);
                          _error = null;
                        }),
                      ),
                  ],
                ),
              ],
              if (_error != null) ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: c.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: busy ? null : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 44),
                      ),
                      child: const Text('CANCEL'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: busy ? null : _save,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        backgroundColor: c.accent,
                        foregroundColor: c.accentInk,
                      ),
                      child: Text(busy ? 'SAVING…' : 'SAVE TO RYVO'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepRow(int idx, List<String> names, RyvoColors c) {
    final step = _steps[idx];
    return Container(
      key: ValueKey<int>(step.id),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: c.tile,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.line),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 96,
            child: DropdownButtonFormField<RoutineStepKind>(
              initialValue: step.kind,
              isExpanded: true,
              decoration: const InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              ),
              items: const <DropdownMenuItem<RoutineStepKind>>[
                DropdownMenuItem(
                  value: RoutineStepKind.switchAction,
                  child: Text('Switch', style: TextStyle(fontSize: 12.5)),
                ),
                DropdownMenuItem(
                  value: RoutineStepKind.allOff,
                  child: Text('All off', style: TextStyle(fontSize: 12.5)),
                ),
                DropdownMenuItem(
                  value: RoutineStepKind.wait,
                  child: Text('Wait', style: TextStyle(fontSize: 12.5)),
                ),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  step.kind = v;
                });
              },
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: switch (step.kind) {
              RoutineStepKind.switchAction => Row(
                children: <Widget>[
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: step.channel,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                      ),
                      items: <DropdownMenuItem<int>>[
                        for (var ch = 1; ch <= RyvoConstants.switchCount; ch++)
                          DropdownMenuItem<int>(
                            value: ch,
                            child: Text(
                              names[ch - 1],
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => step.channel = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 5),
                  SizedBox(
                    width: 64,
                    child: DropdownButtonFormField<bool>(
                      initialValue: step.turnOn,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 8,
                        ),
                      ),
                      items: const <DropdownMenuItem<bool>>[
                        DropdownMenuItem(
                          value: true,
                          child: Text('On', style: TextStyle(fontSize: 12.5)),
                        ),
                        DropdownMenuItem(
                          value: false,
                          child: Text('Off', style: TextStyle(fontSize: 12.5)),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => step.turnOn = v);
                      },
                    ),
                  ),
                ],
              ),
              RoutineStepKind.allOff => Text(
                'All 8 switches off',
                style: TextStyle(fontSize: 12, color: c.ink2),
              ),
              RoutineStepKind.wait => TextFormField(
                initialValue: '${step.waitSeconds}',
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  suffixText: 's',
                ),
                onChanged: (v) {
                  final parsed = int.tryParse(v.trim());
                  if (parsed != null) step.waitSeconds = parsed;
                },
              ),
            },
          ),
          IconButton(
            onPressed: _steps.length > 1
                ? () => setState(() => _steps.removeAt(idx))
                : null,
            icon: Icon(Icons.close, size: 17, color: c.ink3),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
