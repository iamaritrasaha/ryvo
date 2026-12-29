import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/core/switch_config_codec.dart';
import 'package:ryvo/data/room_state.dart';
import 'package:ryvo/data/ryvo_sources.dart';
import 'package:ryvo/data/ryvo_wifi_client.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/widgets/paired_devices_sheet.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';

/// Unified Settings modal sheet matching Ryvo's Light & Dark Room Plate theme.
/// Stages 5 & 6 plug into `juneSections` and `firmwareSection`.
class RyvoSettingsSheet extends StatefulWidget {
  const RyvoSettingsSheet({
    super.key,
    required this.session,
    required this.room,
    required this.sources,
    this.wifiClient,
    this.juneSections = const <Widget>[],
    this.firmwareSection,
  });

  final RyvoSessionController session;
  final RyvoRoomController room;
  final DataSourcesController sources;
  final RyvoWifiClient? wifiClient;
  final List<Widget> juneSections;
  final Widget? firmwareSection;

  @override
  State<RyvoSettingsSheet> createState() => _RyvoSettingsSheetState();
}

class _RyvoSettingsSheetState extends State<RyvoSettingsSheet> {
  late final RyvoWifiController _wifi;
  late final TextEditingController _roomNameCtrl;
  late final List<TextEditingController> _nameCtrls;
  late List<bool> _draftHidden;
  bool _savingSwitches = false;
  String? _switchFeedback;
  bool _switchFeedbackErr = false;

  late final TextEditingController _latCtrl;
  late final TextEditingController _lonCtrl;
  String? _sourceFeedback;
  bool _sourceFeedbackErr = false;

  late final TextEditingController _wifiSsidCtrl;
  late final TextEditingController _wifiPassCtrl;
  bool _wifiHidden = false;
  bool _wifiLocked = false;
  bool _obscureWifi = true;

  @override
  void initState() {
    super.initState();
    _wifi = RyvoWifiController(
      session: widget.session,
      client: widget.wifiClient,
    );
    _wifi.refreshStatus();

    final s = widget.room.state;
    _roomNameCtrl = TextEditingController(
      text: s.roomTitle ?? widget.session.node?.deviceName ?? '',
    );
    _nameCtrls = List<TextEditingController>.generate(
      RyvoConstants.switchCount,
      (i) => TextEditingController(text: s.names[i]),
    );
    _draftHidden = List<bool>.of(s.hidden);

    final loc = widget.sources.location;
    _latCtrl = TextEditingController(text: loc != null ? '${loc.lat}' : '');
    _lonCtrl = TextEditingController(text: loc != null ? '${loc.lon}' : '');

    _wifiSsidCtrl = TextEditingController();
    _wifiPassCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _wifiPassCtrl.clear();
    _wifiPassCtrl.dispose();
    _wifiSsidCtrl.dispose();
    _latCtrl.dispose();
    _lonCtrl.dispose();
    _roomNameCtrl.dispose();
    for (final c in _nameCtrls) {
      c.dispose();
    }
    _wifi.dispose();
    super.dispose();
  }

  Future<void> _saveSwitches() async {
    if (_savingSwitches) return;
    setState(() {
      _savingSwitches = true;
      _switchFeedback = null;
      _switchFeedbackErr = false;
    });
    if (widget.session.isPairedMode &&
        _roomNameCtrl.text.trim().isNotEmpty &&
        _roomNameCtrl.text.trim() != (widget.room.state.roomTitle ?? '').trim()) {
      final roomRes = await widget.room.setRoomName(_roomNameCtrl.text.trim());
      if (!roomRes.ok) {
        if (mounted) {
          setState(() {
            _savingSwitches = false;
            _switchFeedback = roomRes.message ?? 'Could not save room name.';
            _switchFeedbackErr = true;
          });
        }
        return;
      }
    }
    final names = _nameCtrls.map((c) => c.text).toList();
    final nameRes = await widget.room.saveSwitchNames(names);
    if (!nameRes.ok) {
      if (mounted) {
        setState(() {
          _savingSwitches = false;
          _switchFeedback = nameRes.message ?? 'Could not save names.';
          _switchFeedbackErr = true;
        });
      }
      return;
    }
    final maskRes = await widget.room.saveHiddenSwitches(_draftHidden);
    if (!mounted) return;
    setState(() {
      _savingSwitches = false;
      _switchFeedback = maskRes.ok
          ? 'Confirmed switch names & visibility on Ryvo.'
          : (maskRes.message ?? 'Could not save visibility.');
      _switchFeedbackErr = !maskRes.ok;
    });
  }

  void _resetSwitchDefaults() {
    setState(() {
      for (var i = 0; i < RyvoConstants.switchCount; i++) {
        _nameCtrls[i].text = RyvoConstants.defaultSwitchNames[i];
        _draftHidden[i] = false;
      }
      _switchFeedback = null;
    });
  }

  Future<void> _saveLocation() async {
    final err = await widget.sources.setLocation(_latCtrl.text, _lonCtrl.text);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _sourceFeedback = err;
        _sourceFeedbackErr = true;
      });
      return;
    }
    setState(() {
      _sourceFeedback = 'Saved location. Refreshing outdoor weather…';
      _sourceFeedbackErr = false;
    });
    final res = await widget.sources.fetchWeather(manual: true);
    if (!mounted) return;
    setState(() {
      if (res.ok) {
        _sourceFeedback = 'Weather updated (${res.validCount} readings).';
        _sourceFeedbackErr = false;
      } else if (res.skipped) {
        _sourceFeedback = 'Location saved.';
        _sourceFeedbackErr = false;
      } else {
        _sourceFeedback = res.error;
        _sourceFeedbackErr = true;
      }
    });
  }

  Future<void> _refreshWeather() async {
    final res = await widget.sources.fetchWeather(manual: true);
    if (!mounted) return;
    setState(() {
      if (res.ok) {
        _sourceFeedback = 'Weather updated (${res.validCount} readings).';
        _sourceFeedbackErr = false;
      } else if (res.reason == 'cooldown') {
        _sourceFeedback = 'Please wait a few seconds before refreshing again.';
        _sourceFeedbackErr = false;
      } else {
        _sourceFeedback = res.error.isNotEmpty ? res.error : 'Refresh skipped.';
        _sourceFeedbackErr = !res.skipped;
      }
    });
  }

  Future<void> _connectWifi() async {
    FocusScope.of(context).unfocus();
    final pass = _wifiPassCtrl.text;
    final ok = await _wifi.connect(
      ssid: _wifiSsidCtrl.text,
      wifiPassword: pass,
      hidden: _wifiHidden,
      locked: _wifiLocked,
    );
    if (ok && mounted) {
      _wifiPassCtrl.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        widget.session,
        widget.room,
        widget.sources,
        _wifi,
      ]),
      builder: (context, _) {
        final bottomInset = MediaQuery.of(context).viewInsets.bottom;
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.92,
          ),
          decoration: BoxDecoration(
            color: c.bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            border: Border(top: BorderSide(color: c.line)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: <Widget>[
                // Sheet header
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
                              'Settings',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: c.ink,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => Navigator.of(context).pop(),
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

                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(14, 14, 14, 24 + bottomInset),
                    children: <Widget>[
                      _buildAppearanceSection(c),
                      const SizedBox(height: 14),
                      _buildSwitchesSection(c),
                      const SizedBox(height: 14),
                      _buildRelayLedSection(c),
                      const SizedBox(height: 14),
                      _buildDataSourcesSection(c),
                      const SizedBox(height: 14),
                      _buildWifiSection(c),
                      for (final sec in widget.juneSections) ...<Widget>[
                        const SizedBox(height: 14),
                        sec,
                      ],
                      if (widget.firmwareSection != null) ...<Widget>[
                        const SizedBox(height: 14),
                        widget.firmwareSection!,
                      ],
                      const SizedBox(height: 14),
                      _buildAccountSection(c),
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

  // -------------------------------------------------------------------
  // Relay LED Synchronisation: per-LED ON/OFF colours, mapping enable,
  // global sync and brightness. Writes go through the authenticated
  // room controller capability methods only.
  // -------------------------------------------------------------------
  Widget _buildRelayLedSection(RyvoColors c) {
    final led = widget.room.state.relayLed;
    return _SectionCard(
      title: 'Relay LED Sync',
      badge: led == null
          ? 'Not detected'
          : (led.sync == true ? 'Synced' : 'Off'),
      badgeColor: led == null
          ? c.ink3
          : (led.sync == true ? c.ok : c.warn),
      child: led == null
          ? Text(
              'Relay LED entities were not reported by this board. The '
              'feature needs firmware with modules/relay_leds.yaml.',
              style: TextStyle(fontSize: 12, height: 1.35, color: c.ink3),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'Each LED mirrors its relay. Colours, mapping and '
                  'brightness are saved to Ryvo NVS and survive reboots.',
                  style: TextStyle(fontSize: 12, height: 1.35, color: c.ink3),
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    'Synchronise LEDs with relays',
                    style: TextStyle(fontSize: 13, color: c.ink),
                  ),
                  value: led.sync == true,
                  activeThumbColor: c.accent,
                  onChanged: (on) => widget.room.setRelayLedSync(on: on),
                ),
                const SizedBox(height: 2),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'BRIGHTNESS ${led.brightness ?? 100}%',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: c.ink2,
                        ),
                      ),
                    ),
                    _LedStepButton(
                      icon: Icons.remove,
                      onTap: () => widget.room.setRelayLedBrightness(
                        ((led.brightness ?? 100) - 5)
                            .clamp(0, RyvoConstants.relayLedBrightnessMax),
                      ),
                    ),
                    const SizedBox(width: 6),
                    _LedStepButton(
                      icon: Icons.add,
                      onTap: () => widget.room.setRelayLedBrightness(
                        ((led.brightness ?? 100) + 5)
                            .clamp(0, RyvoConstants.relayLedBrightnessMax),
                      ),
                    ),
                  ],
                ),
                const Divider(height: 16),
                for (var i = 0; i < RyvoConstants.switchCount; i++) ...<Widget>[
                  _RelayLedRow(
                    channel: i,
                    name: widget.room.state.names[i],
                    config: led,
                    room: widget.room,
                  ),
                  if (i != RyvoConstants.switchCount - 1)
                    const SizedBox(height: 6),
                ],
              ],
            ),
    );
  }

  Widget _buildAppearanceSection(RyvoColors c) {    final mode = widget.session.themeMode;
    return _SectionCard(
      title: 'Appearance',
      badge: switch (mode) {
        ThemeMode.light => 'Light',
        ThemeMode.dark => 'Dark',
        ThemeMode.system => 'System',
      },
      child: Row(
        children: <Widget>[
          for (final entry in <(ThemeMode, String)>[
            (ThemeMode.system, 'System'),
            (ThemeMode.light, 'Light'),
            (ThemeMode.dark, 'Dark'),
          ]) ...<Widget>[
            if (entry.$1 != ThemeMode.system) const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton(
                onPressed: () => widget.session.setThemeMode(entry.$1),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  backgroundColor: mode == entry.$1 ? c.accentSoft : c.tile,
                  foregroundColor: mode == entry.$1 ? c.accent : c.ink2,
                  side: BorderSide(
                    color: mode == entry.$1 ? c.accent : c.line,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                child: Text(
                  entry.$2.toUpperCase(),
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSwitchesSection(RyvoColors c) {
    final encoded = SwitchConfigCodec.encodeNames(
      _nameCtrls.map((e) => e.text).toList(),
    );
    final usedBytes = SwitchConfigCodec.utf8ByteLength(encoded);
    final overLimit = usedBytes > RyvoConstants.switchNamesMaxBytes;
    return _SectionCard(
      title: 'Switches',
      badge: '$usedBytes / ${RyvoConstants.switchNamesMaxBytes} B',
      badgeColor: overLimit ? c.danger : c.ink3,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            'Names and visibility are saved to Ryvo NVS and confirmed by the board. '
            'Hidden switches are still controlled by All On / All Off.',
            style: TextStyle(fontSize: 12, height: 1.35, color: c.ink3),
          ),
          if (widget.session.isPairedMode) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              'ROOM NAME',
              style: RyvoTheme.monoBase.copyWith(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.7,
                color: c.ink3,
              ),
            ),
            const SizedBox(height: 4),
            TextField(
              controller: _roomNameCtrl,
              maxLength: 40,
              style: TextStyle(fontSize: 13.5, color: c.ink),
              decoration: const InputDecoration(
                isDense: true,
                counterText: '',
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                hintText: 'e.g. Living Room',
              ),
            ),
          ],
          const SizedBox(height: 10),
          for (var i = 0; i < RyvoConstants.switchCount; i++) ...<Widget>[
            Row(
              children: <Widget>[
                SizedBox(
                  width: 24,
                  child: Text(
                    '0${i + 1}',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 10.5,
                      color: c.ink3,
                    ),
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: _nameCtrls[i],
                    maxLength: RyvoConstants.switchNameMaxChars,
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(fontSize: 13.5, color: c.ink),
                    decoration: InputDecoration(
                      isDense: true,
                      counterText: '',
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                      hintText: RyvoConstants.defaultSwitchNames[i],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  _draftHidden[i] ? 'Hidden' : 'Shown',
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 9.5,
                    color: _draftHidden[i] ? c.ink3 : c.ok,
                  ),
                ),
                Checkbox(
                  value: !_draftHidden[i],
                  visualDensity: VisualDensity.compact,
                  activeColor: c.accent,
                  onChanged: (show) =>
                      setState(() => _draftHidden[i] = !(show ?? true)),
                ),
              ],
            ),
            if (i < RyvoConstants.switchCount - 1) const SizedBox(height: 5),
          ],
          if (_switchFeedback != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              _switchFeedback!,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _switchFeedbackErr ? c.danger : c.ok,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              OutlinedButton(
                onPressed: _savingSwitches ? null : _resetSwitchDefaults,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  side: BorderSide(color: c.lineStrong),
                  foregroundColor: c.ink2,
                ),
                child: const Text('Defaults'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: _savingSwitches || overLimit ? null : _saveSwitches,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    backgroundColor: c.accent,
                    foregroundColor: c.accentInk,
                  ),
                  child: Text(
                    _savingSwitches ? 'CONFIRMING…' : 'SAVE SWITCHES',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDataSourcesSection(RyvoColors c) {
    final sources = widget.sources;
    final snap = sources.snapshotFromRoomState(widget.room.state);
    final resolved = sources.resolveAll(snap);
    final fetched = sources.lastFetchedAtMs;
    final badgeText = sources.inFlight
        ? 'Loading…'
        : (sources.location == null
              ? 'No location'
              : (sources.isFresh
                    ? (sources.isCached ? 'Cached' : 'Fresh')
                    : (fetched > 0 ? 'Stale' : 'Ready')));
    return _SectionCard(
      title: 'Data Sources',
      badge: badgeText,
      badgeColor: sources.isFresh ? c.ok : c.ink3,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            'Enter latitude and longitude manually for optional outdoor weather '
            '(Open-Meteo over HTTPS). No Android location permission is requested. '
            'Auto Mode always uses the ESP32 BME280 sensor only.',
            style: TextStyle(fontSize: 12, height: 1.35, color: c.ink3),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'LATITUDE',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: c.ink3,
                      ),
                    ),
                    const SizedBox(height: 5),
                    TextField(
                      controller: _latCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: true,
                        decimal: true,
                      ),
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 12.5,
                        color: c.ink,
                      ),
                      decoration: const InputDecoration(
                        hintText: '22.5726',
                        isDense: true,
                        contentPadding: EdgeInsets.fromLTRB(12, 11, 12, 11),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'LONGITUDE',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: c.ink3,
                      ),
                    ),
                    const SizedBox(height: 5),
                    TextField(
                      controller: _lonCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: true,
                        decimal: true,
                      ),
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 12.5,
                        color: c.ink,
                      ),
                      decoration: const InputDecoration(
                        hintText: '88.3639',
                        isDense: true,
                        contentPadding: EdgeInsets.fromLTRB(12, 11, 12, 11),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              FilledButton(
                onPressed: sources.inFlight ? null : _saveLocation,
                style: FilledButton.styleFrom(
                  backgroundColor: c.accent,
                  foregroundColor: c.accentInk,
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('Save Location'),
              ),
              OutlinedButton(
                onPressed: sources.inFlight || sources.location == null
                    ? null
                    : _refreshWeather,
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('Refresh Weather'),
              ),
              if (sources.location != null)
                TextButton(
                  onPressed: sources.inFlight
                      ? null
                      : () async {
                          await sources.clearLocation();
                          _latCtrl.clear();
                          _lonCtrl.clear();
                          if (mounted) {
                            setState(() {
                              _sourceFeedback = 'Location cleared.';
                              _sourceFeedbackErr = false;
                            });
                          }
                        },
                  child: Text('Clear', style: TextStyle(color: c.danger)),
                ),
            ],
          ),
          if (_sourceFeedback != null || sources.lastError.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              _sourceFeedback ?? sources.lastError,
              style: TextStyle(
                fontSize: 12,
                color: _sourceFeedbackErr || sources.lastError.isNotEmpty
                    ? c.danger
                    : c.ok,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 10),
          for (final p in RyvoSources.params) ...<Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          p.label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                          ),
                        ),
                      ),
                      Text(
                        RyvoSources.formatValue(resolved[p.key]),
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: c.ink2,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  DropdownButtonFormField<String>(
                    initialValue: sources.modes[p.key] ?? p.defaultMode,
                    isExpanded: true,
                    isDense: true,
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      helperText: RyvoSources.describeSource(resolved[p.key]),
                      helperStyle: RyvoTheme.monoBase.copyWith(
                        fontSize: 9.5,
                        color: c.ink3,
                      ),
                    ),
                    items: p.allowedModes
                        .map(
                          (m) => DropdownMenuItem<String>(
                            value: m,
                            child: Text(
                              RyvoSources.modeLabels[m] ?? m,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, color: c.ink),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val != null) sources.setMode(p.key, val);
                    },
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWifiSection(RyvoColors c) {
    final st = _wifi.status;
    final msgColor = switch (_wifi.messageKind) {
      WifiMsgKind.ok => c.ok,
      WifiMsgKind.warn => c.warn,
      WifiMsgKind.err => c.danger,
      WifiMsgKind.none => c.ink3,
    };
    return _SectionCard(
      title: 'Connectivity (Wi-Fi)',
      badge: st == null
          ? 'Unknown'
          : (st.connected ? (st.ssid.isNotEmpty ? st.ssid : 'Connected') : 'Offline'),
      badgeColor: st?.connected == true ? c.ok : c.ink3,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (st != null) ...<Widget>[
            _MiniInfo('Network', st.ssid.isNotEmpty ? st.ssid : '--'),
            _MiniInfo('IP', st.ip.isNotEmpty ? st.ip : '--', mono: true),
            _MiniInfo(
              'Signal',
              st.rssi != null
                  ? '${st.rssi} dBm (${WifiSignalQuality.fromRssi(st.rssi).label})'
                  : '--',
              mono: true,
            ),
            _MiniInfo('Saved cred', st.credSource, mono: true),
            const SizedBox(height: 8),
          ],
          Row(
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: _wifi.scanning || _wifi.connecting
                    ? null
                    : _wifi.startScan,
                icon: const Icon(Icons.wifi_find, size: 15),
                label: Text(_wifi.scanning ? 'Scanning…' : 'Scan Wi-Fi'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _wifi.connecting ? null : _wifi.refreshStatus,
                child: const Text('Refresh'),
              ),
            ],
          ),
          if (_wifi.networks.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            for (final n in _wifi.networks) ...<Widget>[
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _wifi.connecting
                    ? null
                    : () => setState(() {
                        _wifiSsidCtrl.text = n.ssid;
                        _wifiHidden = false;
                        _wifiLocked = n.locked;
                      }),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: _wifiSsidCtrl.text.trim() == n.ssid
                        ? c.accentSoft
                        : c.tile,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _wifiSsidCtrl.text.trim() == n.ssid
                          ? c.accent
                          : c.line,
                    ),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          n.ssid,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                          ),
                        ),
                      ),
                      Text(
                        '${n.quality.label}${n.locked ? ' · Secured' : ' · Open'}',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 10,
                          color: c.ink3,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 5),
            ],
            if (_wifi.hiddenCount > 0)
              Text(
                '${_wifi.hiddenCount} hidden network(s) nearby.',
                style: TextStyle(fontSize: 11.5, color: c.ink3),
              ),
          ],
          const SizedBox(height: 8),
          Text(
            'NETWORK NAME (SSID)',
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
              color: c.ink3,
            ),
          ),
          const SizedBox(height: 5),
          TextField(
            controller: _wifiSsidCtrl,
            enabled: !_wifi.connecting,
            autocorrect: false,
            style: RyvoTheme.monoBase.copyWith(fontSize: 12.5, color: c.ink),
            decoration: const InputDecoration(
              hintText: 'Enter Wi-Fi SSID',
              isDense: true,
              contentPadding: EdgeInsets.fromLTRB(12, 11, 12, 11),
            ),
            onChanged: (_) => setState(() => _wifiLocked = false),
          ),
          CheckboxListTile(
            value: _wifiHidden,
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              'Hidden network',
              style: TextStyle(fontSize: 12.5, color: c.ink2),
            ),
            onChanged: _wifi.connecting
                ? null
                : (v) => setState(() => _wifiHidden = v ?? false),
          ),
          Text(
            'WI-FI PASSWORD',
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
              color: c.ink3,
            ),
          ),
          const SizedBox(height: 5),
          TextField(
            controller: _wifiPassCtrl,
            enabled: !_wifi.connecting,
            obscureText: _obscureWifi,
            autocorrect: false,
            enableSuggestions: false,
            style: RyvoTheme.monoBase.copyWith(fontSize: 12.5, color: c.ink),
            decoration: InputDecoration(
              hintText: 'Blank for open network',
              isDense: true,
              contentPadding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
              suffixIconConstraints: const BoxConstraints(
                minWidth: 0,
                minHeight: 0,
              ),
              suffixIcon: Padding(
                padding: const EdgeInsets.only(right: 10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(4),
                  onTap: () => setState(() => _obscureWifi = !_obscureWifi),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Text(
                      _obscureWifi ? 'SHOW' : 'HIDE',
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
          if (_wifi.message.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              _wifi.message,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: msgColor,
              ),
            ),
          ],
          if (_wifi.recoveryHint) ...<Widget>[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: c.bgSubtle,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.lineStrong),
              ),
              child: Text(
                'Recovery: try ${_wifi.recovery.mdnsUrl.isNotEmpty ? _wifi.recovery.mdnsUrl : "http://ryvo-room1.local/"} '
                'or join hotspot ${_wifi.recovery.apSsid} at ${_wifi.recovery.apUrl}.',
                style: RyvoTheme.monoBase.copyWith(fontSize: 10.5, color: c.ink2),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              if (_wifi.connecting) ...<Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: _wifi.cancel,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 42),
                    ),
                    child: const Text('CANCEL'),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _wifi.connecting ? null : _connectWifi,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 42),
                    backgroundColor: c.accent,
                    foregroundColor: c.accentInk,
                  ),
                  child: Text(
                    _wifi.connecting ? 'VERIFYING…' : 'CONNECT & SAVE',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Ryvo verifies the new Wi-Fi before saving and restores the '
            'previous network if it fails. The Wi-Fi password is never stored on your phone.',
            style: TextStyle(fontSize: 11, color: c.ink3),
          ),
        ],
      ),
    );
  }

  Widget _buildAccountSection(RyvoColors c) {
    final ctrl = widget.session;
    final node = ctrl.node;
    final paired = ctrl.isPairedMode && ctrl.activePairedClient != null;
    final boardId = ctrl.pairBoardId ?? '';
    return _SectionCard(
      title: 'Account & Device',
      badge: paired ? 'Encrypted' : 'Local',
      badgeColor: paired ? c.ok : c.ink3,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (node != null) ...<Widget>[
            _MiniInfo('Board', node.deviceName),
            _MiniInfo('Address', node.baseUrl, mono: true),
            if (paired) ...<Widget>[
              if (boardId.isNotEmpty)
                _MiniInfo(
                  'Board ID',
                  boardId.length > 12
                      ? '${boardId.substring(0, 12)}…'
                      : boardId,
                  mono: true,
                ),
              if (ctrl.pairKeyId != null)
                _MiniInfo(
                  'Phone slot',
                  'Slot ${ctrl.pairKeyId} of 4',
                  mono: true,
                ),
            ] else
              _MiniInfo('Username', ctrl.savedUsername),
            if (node.projectVersion != null)
              _MiniInfo('Firmware', 'v${node.projectVersion}', mono: true),
            const SizedBox(height: 8),
          ],
          if (paired) ...<Widget>[
            OutlinedButton.icon(
              onPressed: () {
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => PairedDevicesSheet(
                    client: ctrl.activePairedClient!,
                    currentKeyId: ctrl.pairKeyId ?? 0,
                    boardHost: node?.baseUrl ?? ctrl.savedUrl,
                  ),
                );
              },
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 42),
              ),
              icon: const Icon(Icons.devices_rounded, size: 16),
              label: const Text('PAIRED PHONES'),
            ),
            const SizedBox(height: 8),
          ] else ...<Widget>[
            const RyvoHttpRiskNotice(text: RyvoConstants.pairedSecurityNote),
            const SizedBox(height: 10),
          ],
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: ctrl.signingIn
                      ? null
                      : () {
                          ctrl.reverifySession();
                          widget.room.sequentialFallbackRefresh();
                        },
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 42),
                  ),
                  child: Text(ctrl.signingIn ? 'Checking…' : 'REFRESH'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    ctrl.signOut();
                  },
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 42),
                    backgroundColor: c.ink,
                    foregroundColor: c.bg,
                  ),
                  child: Text(paired ? 'DISCONNECT' : 'SIGN OUT'),
                ),
              ),
            ],
          ),
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              ctrl.signOut(forgetDevice: true);
            },
            child: Text(
              paired
                  ? 'Forget paired board & phone key'
                  : 'Forget saved board & password',
              style: TextStyle(fontSize: 12.5, color: c.danger),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.child,
    this.badge,
    this.badgeColor,
  });

  final String title;
  final String? badge;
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
                if (badge != null)
                  Flexible(
                    child: Text(
                      badge!,
                      overflow: TextOverflow.ellipsis,
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: badgeColor ?? c.ink3,
                      ),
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

class _MiniInfo extends StatelessWidget {
  const _MiniInfo(this.label, this.value, {this.mono = false});

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 82,
            child: Text(
              label.toUpperCase(),
              style: RyvoTheme.monoBase.copyWith(fontSize: 10, color: c.ink3),
            ),
          ),
          Expanded(
            child: Text(
              value,
              overflow: TextOverflow.ellipsis,
              style: (mono ? RyvoTheme.monoBase : const TextStyle()).copyWith(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: c.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------
// Relay LED Sync: one row per relay with ON/OFF colour swatches and a
// mapping toggle, plus the shared preset palette. All writes go
// through the authenticated room-controller capability methods.
// ---------------------------------------------------------------------

/// Packed 0x00RRGGBB firmware value -> Flutter colour.
Color _ledPackedToColor(int packed) {
  return Color(0xFF000000 | (packed & 0xFFFFFF));
}

class _LedStepButton extends StatelessWidget {
  const _LedStepButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return SizedBox(
      width: 36,
      height: 36,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: const Size(36, 36),
          side: BorderSide(color: c.lineStrong),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        child: Icon(icon, size: 16, color: c.ink2),
      ),
    );
  }
}

class _LedColorSwatch extends StatelessWidget {
  const _LedColorSwatch({
    required this.label,
    required this.packed,
    required this.onTap,
  });

  final String label;
  final int packed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(7),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: c.tile,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: c.lineStrong),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 13,
              height: 13,
              decoration: BoxDecoration(
                color: _ledPackedToColor(packed),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: c.lineStrong),
              ),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: RyvoTheme.monoBase.copyWith(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                color: c.ink2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RelayLedRow extends StatelessWidget {
  const _RelayLedRow({
    required this.channel,
    required this.name,
    required this.config,
    required this.room,
  });

  final int channel;
  final String name;
  final RelayLedConfig config;
  final RyvoRoomController room;

  Future<void> _pickColor(BuildContext context, {required bool on}) async {
    final c = RyvoColors.of(context);
    final current =
        (on ? config.onColors[channel] : config.offColors[channel]) ??
            (on ? 0x00FF00 : 0x000000);
    final picked = await showRyvoDialog<int>(
      context: context,
      eyebrow: 'Relay LED Sync',
      title: 'LED ${channel + 1} ${on ? 'ON' : 'OFF'} colour',
      content: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          for (final preset in _RelayLedPaletteDialog._presets)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => Navigator.of(context).pop(preset),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _ledPackedToColor(preset),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: preset == current ? c.accent : c.lineStrong,
                    width: preset == current ? 2 : 1,
                  ),
                ),
              ),
            ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
    if (picked != null && context.mounted) {
      await room.setRelayLedColor(channel, on: on, rgb: picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final mapped = config.mapped(channel);
    return Opacity(
      opacity: config.sync == true ? 1.0 : 0.45,
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 24,
            child: Text(
              '0${channel + 1}',
              style:
                  RyvoTheme.monoBase.copyWith(fontSize: 10.5, color: c.ink3),
            ),
          ),
          Expanded(
            child: Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: c.ink),
            ),
          ),
          _LedColorSwatch(
            label: 'ON',
            packed: config.onColors[channel] ?? 0x00FF00,
            onTap: () => _pickColor(context, on: true),
          ),
          const SizedBox(width: 6),
          _LedColorSwatch(
            label: 'OFF',
            packed: config.offColors[channel] ?? 0x000000,
            onTap: () => _pickColor(context, on: false),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 32,
            height: 32,
            child: OutlinedButton(
              onPressed: () =>
                  room.setRelayLedEnabled(channel, enabled: !mapped),
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 32),
                backgroundColor: mapped ? c.accentSoft : c.tile,
                side: BorderSide(color: mapped ? c.accent : c.lineStrong),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Icon(
                mapped ? Icons.lightbulb : Icons.lightbulb_outline,
                size: 16,
                color: mapped ? c.accent : c.ink3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Preset palette for one LED colour in the app's dialog style.
/// Pops with the picked packed 0x00RRGGBB value, or null on cancel.
class _RelayLedPaletteDialog extends StatelessWidget {
  const _RelayLedPaletteDialog({required this.title, required this.current});

  final String title;
  final int current;

  static const List<int> _presets = <int>[
    0x000000, // off / black
    0xFFFFFF, // white
    0xFF0000, // red
    0xFF6A00, // orange
    0xFFD000, // amber
    0xFFEE00, // yellow
    0x64DD17, // lime
    0x00FF00, // green (firmware default ON)
    0x00B894, // teal
    0x00BCD4, // cyan
    0x2196F3, // blue
    0x3D5AFE, // indigo
    0x9C27B0, // purple
    0xE040FB, // magenta
    0xFF80AB, // pink
    0xFFB74D, // warm
  ];

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return AlertDialog(
      backgroundColor: c.plate,
      title: Text(title, style: TextStyle(color: c.ink)),
      content: SizedBox(
        width: 300,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final preset in _presets)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => Navigator.of(context).pop(preset),
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: _ledPackedToColor(preset),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: preset == current ? c.accent : c.lineStrong,
                      width: preset == current ? 2 : 1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
