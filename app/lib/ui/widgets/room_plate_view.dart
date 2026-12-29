import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/routine_codec.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/room_state.dart';
import 'package:ryvo/data/ryvo_sources.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/ui/widgets/routines_section.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';
import 'package:ryvo/ui/widgets/timers_sheet.dart';

/// Interactive Room Plate matching the approved Light & Dark preview.
class RoomPlateView extends StatefulWidget {
  const RoomPlateView({
    super.key,
    required this.controller,
    required this.editing,
    required this.draftNames,
    required this.onDraftNameChanged,
    required this.onResetDefaultNames,
    this.sources,
  });

  final RyvoRoomController controller;
  final bool editing;
  final List<String> draftNames;
  final void Function(int index, String value) onDraftNameChanged;
  final VoidCallback onResetDefaultNames;
  final DataSourcesController? sources;

  @override
  State<RoomPlateView> createState() => _RoomPlateViewState();
}

class _RoomPlateViewState extends State<RoomPlateView>
    with WidgetsBindingObserver {
  bool _detailsOpen = false;
  bool _showAllOnConfirm = false;
  bool _paused = false;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncCountdownTimer();
    widget.controller.addListener(_syncCountdownTimer);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _paused = true;
      _countdownTimer?.cancel();
      _countdownTimer = null;
    } else if (state == AppLifecycleState.resumed) {
      _paused = false;
      _syncCountdownTimer();
      if (mounted && widget.controller.state.currentTimers().isNotEmpty) {
        setState(() {});
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_syncCountdownTimer);
    _countdownTimer?.cancel();
    super.dispose();
  }

  void _syncCountdownTimer() {
    if (_paused) return;
    final hasActive = widget.controller.state.timers.isNotEmpty;
    if (hasActive && _countdownTimer == null) {
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {});
        if (widget.controller.state.currentTimers().isEmpty) {
          _countdownTimer?.cancel();
          _countdownTimer = null;
        }
      });
    } else if (!hasActive && _countdownTimer != null) {
      _countdownTimer?.cancel();
      _countdownTimer = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final s = widget.controller.state;
    final activeTimers = s.currentTimers();

    final visibleIndices = <int>[
      for (var i = 0; i < RyvoConstants.switchCount; i++)
        if (widget.editing || !s.hidden[i]) i,
    ];
    final onCount = visibleIndices.where((i) => s.relays[i] == true).length;

    return ListView(
      padding: EdgeInsets.zero,
      children: <Widget>[
        // Error banner (smooth expand/collapse)
        RyvoCollapsible(
          open: widget.controller.errorMessage != null,
          child: widget.controller.errorMessage == null
              ? const SizedBox.shrink()
              : Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: c.dangerSoft,
                    border: Border(bottom: BorderSide(color: c.dangerLine)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'Command failed',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: c.danger,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.controller.errorMessage!,
                              style: TextStyle(fontSize: 12.5, color: c.danger),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton(
                        onPressed: widget.controller.clearError,
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: c.danger,
                          side: BorderSide(color: c.dangerLine),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        child: const Text(
                          'Dismiss',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),

        // 2x2 Telemetry grid
        _buildTelemetryGrid(c, s),

        // Auto Mode strip
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
          decoration: BoxDecoration(
            color: c.bg,
            border: Border(bottom: BorderSide(color: c.line)),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          'Auto Mode',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          s.autoBusy
                              ? 'CONFIRMING…'
                              : (s.autoMode == null
                                    ? '--'
                                    : (s.autoMode!
                                          ? 'ON · AUTO'
                                          : 'OFF · MANUAL')),
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 10.5,
                            color: c.ink3,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Motion controls light. Temp controls fan. MQ-2 controls nothing.',
                      style: TextStyle(fontSize: 11.5, color: c.ink3),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _PillToggle(
                value: s.autoMode == true,
                busy: s.autoBusy || s.allBusy,
                onTap: widget.controller.toggleAutoMode,
              ),
            ],
          ),
        ),

        // Active ESP32 Timers strip (matches .timers-strip in ryvo.css)
        if (activeTimers.isNotEmpty)
          Container(
            padding: const EdgeInsets.fromLTRB(15, 10, 15, 12),
            decoration: BoxDecoration(
              color: c.accentSoft,
              border: Border(bottom: BorderSide(color: c.line)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      'ACTIVE ESP32 TIMERS',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: c.ink2,
                      ),
                    ),
                    if (activeTimers.length > 1)
                      TextButton(
                        onPressed: s.timersBusy
                            ? null
                            : widget.controller.cancelAllTimers,
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: c.ink2,
                          padding: EdgeInsets.zero,
                        ),
                        child: Text(
                          'Cancel all',
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 11,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                for (var i = 0; i < activeTimers.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: c.tile,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: c.line),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '${s.names[activeTimers[i].channel - 1]} '
                            '${activeTimers[i].isOn ? 'ON' : 'OFF'} in '
                            '${formatDuration(activeTimers[i].remainingSeconds)}',
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 12,
                              color: c.ink,
                            ),
                          ),
                        ),
                        OutlinedButton(
                          onPressed: s.timersBusy
                              ? null
                              : () => widget.controller.cancelTimer(
                                  activeTimers[i].channel,
                                ),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            foregroundColor: c.ink,
                            side: BorderSide(color: c.lineStrong),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                          ),
                          child: Text(
                            s.timersBusy ? '…' : 'Cancel',
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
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

        // Collapsible Node Details & Diagnostics
        Container(
          decoration: BoxDecoration(
            color: c.plate,
            border: Border(bottom: BorderSide(color: c.line)),
          ),
          child: Column(
            children: <Widget>[
              InkWell(
                onTap: () => setState(() => _detailsOpen = !_detailsOpen),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        'NODE DETAILS & DIAGNOSTICS',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 10.5,
                          letterSpacing: 0.7,
                          color: c.ink2,
                        ),
                      ),
                      AnimatedRotation(
                        turns: _detailsOpen ? 0.25 : 0.0,
                        duration: RyvoMotion.of(context, RyvoMotion.quick),
                        curve: RyvoMotion.curve,
                        child: Text(
                          _detailsOpen ? '−' : '+',
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: c.ink2,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              RyvoCollapsible(
                open: _detailsOpen,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(15, 2, 15, 14),
                  child: Column(
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _DetailBox(
                              label: 'Pressure',
                              value: s.bmeConnected == false
                                  ? 'not connected'
                                  : (s.press != null
                                        ? '${s.press!.round()} hPa'
                                        : '--'),
                              warn: s.bmeConnected == false,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _DetailBox(
                              label: 'Wi-Fi Signal',
                              value: s.rssi != null
                                  ? '${s.rssi!.round()} dBm'
                                  : '--',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _DetailBox(
                              label: 'BME280 Sensor',
                              value: s.bmeConnected == true
                                  ? 'connected'
                                  : (s.bmeConnected == false
                                        ? 'not connected'
                                        : '--'),
                              warn: s.bmeConnected == false,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _DetailBox(
                              label: 'MCP23017 Switches',
                              value: s.mcpConnected == true
                                  ? 'connected'
                                  : (s.mcpConnected == false
                                        ? 'not connected'
                                        : '--'),
                              warn: s.mcpConnected == false,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _StepperBox(
                              label: RyvoConstants.entityFanThreshold,
                              value: s.fanThresh != null
                                  ? '${s.fanThresh!.toStringAsFixed(1)} °C'
                                  : '--',
                              busy: s.fanThreshBusy,
                              onDelta: (d) => widget.controller.adjustNumber(
                                entityName: RyvoConstants.entityFanThreshold,
                                delta: d * 0.5,
                                minVal: 18,
                                maxVal: 40,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _StepperBox(
                              label: RyvoConstants.entityMotionTimeout,
                              value: s.motionTimeout != null
                                  ? '${s.motionTimeout!.round()} s'
                                  : '--',
                              busy: s.motionTimeoutBusy,
                              onDelta: (d) => widget.controller.adjustNumber(
                                entityName: RyvoConstants.entityMotionTimeout,
                                delta: d * 10,
                                minVal: 10,
                                maxVal: 600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),

        // 8-Channel Switch Plate
        Padding(
          padding: const EdgeInsets.fromLTRB(15, 14, 15, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '8-CHANNEL PLATE',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: c.ink2,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () =>
                        showSetTimerSheet(context, widget.controller),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: Size.zero,
                      foregroundColor: c.accent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                    ),
                    icon: const Icon(Icons.timer_outlined, size: 14),
                    label: Text(
                      'TIMER',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  RyvoAnimatedValue(
                    valueKey: '$onCount/${visibleIndices.length}',
                    child: Text(
                      '$onCount / ${visibleIndices.length} ON',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: c.ink3,
                      ),
                    ),
                  ),
                ],
              ),
              if (widget.editing) ...<Widget>[
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        'Tap Done to save names on Ryvo (all phones)',
                        style: TextStyle(fontSize: 11.5, color: c.ink2),
                      ),
                    ),
                    TextButton(
                      onPressed: widget.onResetDefaultNames,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: c.ink2,
                      ),
                      child: Text(
                        'Reset defaults',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 11,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Container(
                decoration: BoxDecoration(
                  color: c.line,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: c.lineStrong),
                ),
                clipBehavior: Clip.antiAlias,
                child: _SwitchGrid(
                  indices: visibleIndices,
                  state: s,
                  editing: widget.editing,
                  draftNames: widget.draftNames,
                  onToggle: (i) => widget.controller.toggleRelay(i),
                  onDraftNameChanged: widget.onDraftNameChanged,
                ),
              ),

              // Explicit All On confirmation card
              RyvoCollapsible(
                open: _showAllOnConfirm,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Container(
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: c.accent, width: 1.5),
                    ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        'Turn on all 8 switches? Make sure connected loads are '
                        'safe before confirming.',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          height: 1.35,
                          color: c.ink,
                        ),
                      ),
                      const SizedBox(height: 11),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton(
                              onPressed: s.allBusy
                                  ? null
                                  : () => setState(
                                      () => _showAllOnConfirm = false,
                                    ),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 42),
                                backgroundColor: c.plate,
                                side: BorderSide(color: c.lineStrong),
                                foregroundColor: c.ink,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              child: Text(
                                'CANCEL',
                                style: RyvoTheme.monoBase.copyWith(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: FilledButton(
                              onPressed: s.allBusy
                                  ? null
                                  : () async {
                                      setState(() => _showAllOnConfirm = false);
                                      await widget.controller.setAllRelays(
                                        turnOn: true,
                                        confirmed: true,
                                      );
                                    },
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 42),
                                backgroundColor: c.accent,
                                foregroundColor: c.accentInk,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              child: Text(
                                'CONFIRM ALL ON',
                                style: RyvoTheme.monoBase.copyWith(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                ),
              ),

              // Honest board-confirmation status note
              if (widget.controller.noticeMessage != null) ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  widget.controller.noticeMessage!,
                  textAlign: TextAlign.center,
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: widget.controller.noticeIsError ? c.danger : c.ok,
                  ),
                ),
              ],

              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: RyvoPressScale(
                        enabled: !s.allBusy,
                        child: FilledButton(
                          onPressed: s.allBusy
                              ? null
                              : () async {
                                  if (_showAllOnConfirm) {
                                    setState(() => _showAllOnConfirm = false);
                                  }
                                  await widget.controller.setAllRelays(
                                    turnOn: false,
                                  );
                                },
                          style: FilledButton.styleFrom(
                            backgroundColor: c.ink,
                            foregroundColor: c.bg,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: Text(
                            'ALL OFF',
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: RyvoPressScale(
                        enabled: !s.allBusy,
                        child: OutlinedButton(
                          onPressed: s.allBusy
                              ? null
                              : () => setState(() => _showAllOnConfirm = true),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: c.plate,
                            foregroundColor: c.accent,
                            side: BorderSide(color: c.accent, width: 1.5),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: Text(
                            'ALL ON',
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        // ESP32 Routines (slots 1..6, SNTP sync badge, Run/Stop/Edit/Delete)
        RoutinesSection(controller: widget.controller),
      ],
    );
  }

  Widget _buildTelemetryGrid(RyvoColors c, RoomState s) {
    final sources = widget.sources;
    Widget buildGrid(DataSourcesController? src) {
      String tempVal = _formatTemp(s);
      String tempSrc = 'BME280';
      String tempSub = 'Indoor';
      bool tempMiss = s.bmeConnected == false || s.temp == null;
      bool tempWarn = s.bmeConnected == false;

      String humVal = _formatHum(s);
      String humSrc = 'BME280';
      String humSub = 'Indoor';
      bool humMiss = s.bmeConnected == false || s.hum == null;
      bool humWarn = s.bmeConnected == false;

      final outdoorChips = <String>[];
      if (src != null) {
        final snap = src.snapshotFromRoomState(s);
        final tempMode = src.modes['temperature'] ?? 'bme280';
        if (tempMode != 'bme280') {
          final r = src.resolveReading('temperature', snap);
          tempVal = r.available
              ? (r.value != null ? '${r.value!.toStringAsFixed(1)} °C' : '--')
              : (r.reason == 'disabled' ? 'Off' : 'unavailable');
          tempSrc = r.available ? (r.source == 'bme280' ? 'BME280' : 'Weather') : 'Source';
          tempSub = RyvoSources.describeSource(r);
          tempMiss = !r.available;
          tempWarn = !r.available && r.reason != 'disabled';
        }
        final humMode = src.modes['humidity'] ?? 'bme280';
        if (humMode != 'bme280') {
          final r = src.resolveReading('humidity', snap);
          humVal = r.available ? RyvoSources.formatValue(r) : (r.reason == 'disabled' ? 'Off' : 'unavailable');
          humSrc = r.available ? (r.source == 'bme280' ? 'BME280' : 'Weather') : 'Source';
          humSub = RyvoSources.describeSource(r);
          humMiss = !r.available;
          humWarn = !r.available && r.reason != 'disabled';
        }
        for (final key in const <String>[
          'wind_speed',
          'uv_index',
          'rain_probability',
        ]) {
          final r = src.resolveReading(key, snap);
          if (r.available) {
            final def = RyvoSources.paramByKey[key]!;
            outdoorChips.add('${def.shortLabel} ${RyvoSources.formatValue(r)}');
          }
        }
      }

      return Container(
        decoration: BoxDecoration(
          color: c.plate,
          border: Border(bottom: BorderSide(color: c.line)),
        ),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: _MetricCell(
                    label: 'Temp',
                    source: tempSrc,
                    value: tempVal,
                    sub: tempSub,
                    missing: tempMiss,
                    warnMissing: tempWarn,
                    borderRight: true,
                    borderBottom: true,
                  ),
                ),
                Expanded(
                  child: _MetricCell(
                    label: 'Humidity',
                    source: humSrc,
                    value: humVal,
                    sub: humSub,
                    missing: humMiss,
                    warnMissing: humWarn,
                    borderBottom: true,
                  ),
                ),
              ],
            ),
            Row(
              children: <Widget>[
                Expanded(
                  child: _MetricCell(
                    label: 'Motion',
                    source: 'GPIO27',
                    value: s.motion == true
                        ? 'Motion'
                        : (s.motion == false ? 'Clear' : '--'),
                    sub: s.motion == true
                        ? 'detected'
                        : (s.motion == false ? 'idle' : 'waiting…'),
                    accentValue: s.motion == true,
                    missing: s.motion == null,
                    borderRight: true,
                  ),
                ),
                Expanded(
                  child: _MetricCell(
                    label: 'Gas Voltage',
                    source: 'MQ-2',
                    value: s.mq2 != null
                        ? '${s.mq2!.toStringAsFixed(2)} V'
                        : (s.gotAnyState ? 'not connected' : '--'),
                    sub: 'Not a safety alarm',
                    missing: s.mq2 == null,
                    warnMissing: s.gotAnyState && s.mq2 == null,
                    warnSub: true,
                  ),
                ),
              ],
            ),
            if (outdoorChips.isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: c.bgSubtle,
                  border: Border(top: BorderSide(color: c.line)),
                ),
                child: Text(
                  'OUTDOOR · ${outdoorChips.join('  ·  ')}',
                  overflow: TextOverflow.ellipsis,
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: c.ink2,
                  ),
                ),
              ),
          ],
        ),
      );
    }

    if (sources == null) return buildGrid(null);
    return ListenableBuilder(
      listenable: sources,
      builder: (context, _) => buildGrid(sources),
    );
  }

  static String _formatTemp(RoomState s) {
    if (s.bmeConnected == false) return 'not connected';
    if (s.temp != null) return '${s.temp!.toStringAsFixed(1)} °C';
    return '--';
  }

  static String _formatHum(RoomState s) {
    if (s.bmeConnected == false) return 'not connected';
    if (s.hum != null) return '${s.hum!.round()}%';
    return '--';
  }
}

class _SwitchGrid extends StatelessWidget {
  const _SwitchGrid({
    required this.indices,
    required this.state,
    required this.editing,
    required this.draftNames,
    required this.onToggle,
    required this.onDraftNameChanged,
  });

  final List<int> indices;
  final RoomState state;
  final bool editing;
  final List<String> draftNames;
  final ValueChanged<int> onToggle;
  final void Function(int index, String value) onDraftNameChanged;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var p = 0; p < indices.length; p += 2) {
      if (p > 0) rows.add(const SizedBox(height: 1));
      final left = indices[p];
      final right = p + 1 < indices.length ? indices[p + 1] : null;
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(child: _buildTile(left)),
              const SizedBox(width: 1),
              Expanded(
                child: right != null
                    ? _buildTile(right)
                    : Container(color: RyvoColors.of(context).bgSubtle),
              ),
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }

  Widget _buildTile(int i) {
    return _SwitchTile(
      key: ValueKey<String>('switch-tile-$i'),
      channelIndex: i,
      name: state.names[i],
      draftName: draftNames[i],
      isOn: state.relays[i],
      busy: state.busy[i],
      editing: editing,
      onTap: () => onToggle(i),
      onDraftChanged: (v) => onDraftNameChanged(i, v),
    );
  }
}

class _SwitchTile extends StatefulWidget {
  const _SwitchTile({
    super.key,
    required this.channelIndex,
    required this.name,
    required this.draftName,
    required this.isOn,
    required this.busy,
    required this.editing,
    required this.onTap,
    required this.onDraftChanged,
  });

  final int channelIndex;
  final String name;
  final String draftName;
  final bool? isOn;
  final bool busy;
  final bool editing;
  final VoidCallback onTap;
  final ValueChanged<String> onDraftChanged;

  @override
  State<_SwitchTile> createState() => _SwitchTileState();
}

class _SwitchTileState extends State<_SwitchTile> {
  late TextEditingController _nameCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.draftName);
  }

  @override
  void didUpdateWidget(covariant _SwitchTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.editing && !oldWidget.editing) {
      _nameCtrl.text = widget.draftName;
    } else if (widget.editing &&
        widget.draftName != _nameCtrl.text &&
        widget.draftName != oldWidget.draftName) {
      _nameCtrl.text = widget.draftName;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final on = widget.isOn == true;
    final stateLabel = widget.busy
        ? '…'
        : (widget.isOn == null ? '--' : (on ? 'ON' : 'OFF'));

    final dur = RyvoMotion.of(context, RyvoMotion.standard);
    final content = AnimatedOpacity(
      duration: RyvoMotion.of(context, RyvoMotion.quick),
      opacity: widget.busy ? 0.65 : 1.0,
      child: AnimatedContainer(
        duration: dur,
        curve: RyvoMotion.curve,
        constraints: const BoxConstraints(minHeight: 102),
        color: on ? c.tileOn : c.tile,
        padding: const EdgeInsets.fromLTRB(13, 13, 13, 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                AnimatedDefaultTextStyle(
                  duration: dur,
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: on ? c.accent : c.ink3,
                  ),
                  child: Text((widget.channelIndex + 1).toString().padLeft(2, '0')),
                ),
                AnimatedContainer(
                  duration: dur,
                  curve: RyvoMotion.curve,
                  width: on ? 28 : 22,
                  height: 5,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(2),
                    color: on ? c.accent : c.ledOff,
                    boxShadow: on
                        ? <BoxShadow>[
                            BoxShadow(color: c.accentSoft, blurRadius: 10, spreadRadius: 2),
                          ]
                        : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (widget.editing)
              TextField(
                controller: _nameCtrl,
                maxLength: RyvoConstants.switchNameMaxChars,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: c.ink,
                ),
                decoration: InputDecoration(
                  counterText: '',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 7,
                  ),
                  fillColor: c.plate,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(6),
                    borderSide: BorderSide(color: c.accent),
                  ),
                ),
                onChanged: widget.onDraftChanged,
              )
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      widget.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.25,
                        height: 1.15,
                        color: c.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  RyvoAnimatedValue(
                    valueKey: stateLabel,
                    child: Text(
                      stateLabel,
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: on ? c.accent : c.ink3,
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );

    if (widget.editing) return content;
    return RyvoPressScale(
      scale: 0.96,
      enabled: !widget.busy,
      child: Material(
        color: on ? c.tileOn : c.tile,
        child: InkWell(
          onTap: widget.busy ? null : widget.onTap,
          child: content,
        ),
      ),
    );
  }
}

class _PillToggle extends StatelessWidget {
  const _PillToggle({
    required this.value,
    required this.busy,
    required this.onTap,
  });

  final bool value;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final quick = RyvoMotion.of(context, RyvoMotion.quick);
    final std = RyvoMotion.of(context, RyvoMotion.standard);
    return Semantics(
      toggled: value,
      button: true,
      enabled: !busy,
      label: 'Toggle Auto Mode',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            child: AnimatedOpacity(
              duration: quick,
              opacity: busy ? 0.6 : 1.0,
              child: AnimatedContainer(
                duration: quick,
                width: 54,
                height: 30,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: value ? c.accent : c.bgSubtle,
                  border: Border.all(color: value ? c.accent : c.lineStrong),
                ),
                child: AnimatedAlign(
                  duration: std,
                  curve: RyvoMotion.snappy,
                  alignment: value
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: value ? c.accentInk : c.ink2,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MetricCell extends StatelessWidget {
  const _MetricCell({
    required this.label,
    required this.source,
    required this.value,
    required this.sub,
    this.missing = false,
    this.warnMissing = false,
    this.accentValue = false,
    this.warnSub = false,
    this.borderRight = false,
    this.borderBottom = false,
  });

  final String label;
  final String source;
  final String value;
  final String sub;
  final bool missing;
  final bool warnMissing;
  final bool accentValue;
  final bool warnSub;
  final bool borderRight;
  final bool borderBottom;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          right: borderRight ? BorderSide(color: c.line) : BorderSide.none,
          bottom: borderBottom ? BorderSide(color: c.line) : BorderSide.none,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                label.toUpperCase(),
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10,
                  letterSpacing: 0.9,
                  color: c.ink3,
                ),
              ),
              Text(
                source.toUpperCase(),
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10,
                  letterSpacing: 0.6,
                  color: c.ink3,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          RyvoAnimatedValue(
            valueKey: value,
            child: Text(
              value,
              style: missing
                  ? RyvoTheme.monoBase.copyWith(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: warnMissing ? c.warn : c.ink3,
                    )
                  : TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                      color: accentValue ? c.accent : c.ink,
                    ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 10,
              fontWeight: warnSub ? FontWeight.w700 : FontWeight.w400,
              color: warnSub ? c.warn : c.ink3,
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailBox extends StatelessWidget {
  const _DetailBox({
    required this.label,
    required this.value,
    this.warn = false,
  });

  final String label;
  final String value;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
            style: RyvoTheme.monoBase.copyWith(fontSize: 9.5, color: c.ink3),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: warn ? c.warn : c.ink,
            ),
          ),
        ],
      ),
    );
  }
}

class _StepperBox extends StatelessWidget {
  const _StepperBox({
    required this.label,
    required this.value,
    required this.busy,
    required this.onDelta,
  });

  final String label;
  final String value;
  final bool busy;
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
              _StepMiniBtn(
                label: '−',
                onTap: busy ? null : () => onDelta(-1),
              ),
              Expanded(
                child: Text(
                  busy ? '…' : value,
                  textAlign: TextAlign.center,
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
              ),
              _StepMiniBtn(
                label: '+',
                onTap: busy ? null : () => onDelta(1),
              ),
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
    final semantic = label == '−' ? 'Decrease' : 'Increase';
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: semantic,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.tile,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: c.lineStrong),
          ),
          child: Text(
            label,
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: onTap == null ? c.ink3 : c.ink,
            ),
          ),
        ),
      ),
    );
  }
}
