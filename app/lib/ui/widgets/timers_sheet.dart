import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/routine_codec.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';

/// Opens the modal sheet to schedule an ESP32-native countdown timer.
Future<void> showSetTimerSheet(
  BuildContext context,
  RyvoRoomController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _SetTimerSheet(controller: controller),
  );
}

class _SetTimerSheet extends StatefulWidget {
  const _SetTimerSheet({required this.controller});

  final RyvoRoomController controller;

  @override
  State<_SetTimerSheet> createState() => _SetTimerSheetState();
}

class _SetTimerSheetState extends State<_SetTimerSheet> {
  int _target = 2; // Default Fan (Relay 2)
  bool _turnOn = false;
  late final TextEditingController _hCtrl;
  late final TextEditingController _mCtrl;
  late final TextEditingController _sCtrl;
  bool _confirmAllOn = false;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _hCtrl = TextEditingController(text: '0');
    _mCtrl = TextEditingController(text: '10');
    _sCtrl = TextEditingController(text: '0');
  }

  @override
  void dispose() {
    _hCtrl.dispose();
    _mCtrl.dispose();
    _sCtrl.dispose();
    super.dispose();
  }

  int _totalSeconds() {
    final h = int.tryParse(_hCtrl.text.trim()) ?? 0;
    final m = int.tryParse(_mCtrl.text.trim()) ?? 0;
    final s = int.tryParse(_sCtrl.text.trim()) ?? 0;
    if (h < 0 || m < 0 || s < 0) return -1;
    return h * 3600 + m * 60 + s;
  }

  void _applyPreset(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    setState(() {
      _hCtrl.text = '$h';
      _mCtrl.text = '$m';
      _sCtrl.text = '$s';
      _validationError = null;
      _confirmAllOn = false;
    });
  }

  Future<void> _submit({bool confirmedAllOn = false}) async {
    final total = _totalSeconds();
    if (total < 1 || total > RyvoConstants.routineMaxWaitSeconds) {
      setState(() {
        _validationError = 'Enter a duration between 1 second and 24 hours.';
      });
      return;
    }
    if (_target == 9 && _turnOn && !confirmedAllOn) {
      setState(() {
        _validationError = null;
        _confirmAllOn = true;
      });
      return;
    }

    final res = await widget.controller.setTimer(
      target: _target,
      turnOn: _turnOn,
      seconds: total,
      confirmed: confirmedAllOn,
    );
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _validationError = res.message;
        _confirmAllOn = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final s = widget.controller.state;
        final total = _totalSeconds();
        final busy = s.timersBusy;

        return Container(
          decoration: BoxDecoration(
            color: c.plate,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            border: Border(top: BorderSide(color: c.line)),
          ),
          padding: EdgeInsets.fromLTRB(16, 12, 16, 20 + bottomInset),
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
                          'Set ESP32 Timer',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(
                          'Close',
                          style: TextStyle(
                            color: c.ink2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    'Runs on Ryvo even with the app closed. Cleared on restart.',
                    style: TextStyle(fontSize: 12, color: c.ink3),
                  ),
                  const SizedBox(height: 14),

                  Text(
                    'SWITCH',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<int>(
                    initialValue: _target,
                    decoration: const InputDecoration(),
                    items: <DropdownMenuItem<int>>[
                      for (var i = 0; i < RyvoConstants.switchCount; i++)
                        DropdownMenuItem<int>(
                          value: i + 1,
                          child: Text('${i + 1}. ${s.names[i]}'),
                        ),
                      const DropdownMenuItem<int>(
                        value: 9,
                        child: Text('All 8 switches'),
                      ),
                    ],
                    onChanged: busy
                        ? null
                        : (v) {
                            if (v == null) return;
                            setState(() {
                              _target = v;
                              _confirmAllOn = false;
                            });
                          },
                  ),
                  const SizedBox(height: 12),

                  Text(
                    'ACTION',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _ChoicePill(
                          label: 'TURN OFF',
                          selected: !_turnOn,
                          accent: c.ink,
                          accentInk: c.bg,
                          onTap: busy
                              ? null
                              : () => setState(() {
                                  _turnOn = false;
                                  _confirmAllOn = false;
                                }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _ChoicePill(
                          label: 'TURN ON',
                          selected: _turnOn,
                          accent: c.accent,
                          accentInk: c.accentInk,
                          onTap: busy
                              ? null
                              : () => setState(() {
                                  _turnOn = true;
                                  _confirmAllOn = false;
                                }),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  Text(
                    'DURATION',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final (label, sec) in const <(String, int)>[
                        ('5m', 300),
                        ('10m', 600),
                        ('30m', 1800),
                        ('1h', 3600),
                      ])
                        ActionChip(
                          label: Text(
                            label,
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                            ),
                          ),
                          backgroundColor: c.tile,
                          side: BorderSide(color: c.lineStrong),
                          onPressed: busy ? null : () => _applyPreset(sec),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: _hCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Hours'),
                          onChanged: (_) => setState(() => _confirmAllOn = false),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _mCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Mins'),
                          onChanged: (_) => setState(() => _confirmAllOn = false),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _sCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Secs'),
                          onChanged: (_) => setState(() => _confirmAllOn = false),
                        ),
                      ),
                    ],
                  ),

                  if (_validationError != null) ...<Widget>[
                    const SizedBox(height: 10),
                    Text(
                      _validationError!,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: c.danger,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],

                  if (_confirmAllOn) ...<Widget>[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.accent, width: 1.5),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Text(
                            'Schedule all 8 switches ON in '
                            '${formatDuration(total)}? Make sure connected '
                            'loads are safe before confirming.',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: c.ink,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: busy
                                      ? null
                                      : () => setState(
                                          () => _confirmAllOn = false,
                                        ),
                                  child: const Text('CANCEL'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: FilledButton(
                                  onPressed: busy
                                      ? null
                                      : () => _submit(confirmedAllOn: true),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: c.accent,
                                    foregroundColor: c.accentInk,
                                  ),
                                  child: const Text('CONFIRM'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ] else ...<Widget>[
                    const SizedBox(height: 14),
                    SizedBox(
                      height: 46,
                      child: FilledButton(
                        onPressed: busy ? null : () => _submit(),
                        style: FilledButton.styleFrom(
                          backgroundColor: c.accent,
                          foregroundColor: c.accentInk,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: Text(
                          busy ? 'CONFIRMING…' : 'SET TIMER',
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.9,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ChoicePill extends StatelessWidget {
  const _ChoicePill({
    required this.label,
    required this.selected,
    required this.accent,
    required this.accentInk,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accent;
  final Color accentInk;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? accent : c.tile,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: selected ? accent : c.lineStrong),
        ),
        child: Text(
          label,
          style: RyvoTheme.monoBase.copyWith(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: selected ? accentInk : c.ink,
          ),
        ),
      ),
    );
  }
}
