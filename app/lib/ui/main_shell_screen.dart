import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/room_state.dart';
import 'package:ryvo/data/ryvo_sources.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/widgets/room_plate_view.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';
import 'package:ryvo/ui/widgets/settings_sheet.dart';

/// Main single-screen Ryvo shell with live SSE Room Plate and Stage 5 June tab.
class MainShellScreen extends StatefulWidget {
  const MainShellScreen({
    super.key,
    required this.controller,
    this.sseFactory,
    this.enableRoomTimers = true,
  });

  final RyvoSessionController controller;
  final RyvoEventStream Function()? sseFactory;
  final bool enableRoomTimers;

  @override
  State<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends State<MainShellScreen>
    with WidgetsBindingObserver {
  late final RyvoRoomController _room;
  late final DataSourcesController _sources;
  int _tabIndex = 0;
  bool _editing = false;
  List<String> _draftNames = List<String>.of(RyvoConstants.defaultSwitchNames);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sources = DataSourcesController(prefs: widget.controller.prefs);
    _room = RyvoRoomController(
      session: widget.controller,
      sse: (widget.sseFactory ?? HttpRyvoSseClient.new)(),
      enableTimers: widget.enableRoomTimers,
    );
    _room.start();
    if (widget.enableRoomTimers && _sources.shouldAutoRefresh()) {
      _sources.fetchWeather();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _room.handleAppResumed();
      if (widget.enableRoomTimers && _sources.shouldAutoRefresh()) {
        _sources.fetchWeather();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sources.dispose();
    _room.dispose();
    super.dispose();
  }

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => RyvoSettingsSheet(
        session: widget.controller,
        room: _room,
        sources: _sources,
      ),
    );
  }

  Future<void> _toggleRenameMode() async {
    if (!_editing) {
      setState(() {
        _draftNames = List<String>.of(_room.state.names);
        _editing = true;
      });
      return;
    }

    final res = await _room.saveSwitchNames(_draftNames);
    if (res.ok && mounted) {
      setState(() => _editing = false);
    }
  }

  Future<void> _resetDefaultNames() async {
    final defaults = List<String>.of(RyvoConstants.defaultSwitchNames);
    setState(() => _draftNames = defaults);
    final res = await _room.saveSwitchNames(defaults);
    if (res.ok && mounted) {
      setState(() => _editing = false);
    }
  }

  void _openConnectionSheet() {
    final ctrl = widget.controller;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[ctrl, _room]),
          builder: (context, _) {
            final c = RyvoColors.of(context);
            final node = ctrl.node;
            final rs = _room.state;
            return Container(
              decoration: BoxDecoration(
                color: c.plate,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
                border: Border(top: BorderSide(color: c.line)),
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 22),
              child: SafeArea(
                top: false,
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
                            'Connection & Security',
                            style: TextStyle(
                              fontSize: 17,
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
                    const SizedBox(height: 8),
                    if (node != null) ...<Widget>[
                      _InfoRow('Board', node.deviceName),
                      _InfoRow('Address', node.baseUrl, mono: true),
                      _InfoRow('Username', ctrl.savedUsername),
                      _InfoRow('Stream', _connLabel(rs.connStatus), mono: true),
                      if (node.projectVersion != null)
                        _InfoRow(
                          'Firmware',
                          'v${node.projectVersion}',
                          mono: true,
                        ),
                      if (node.mdnsHostname != null)
                        _InfoRow('Hostname', node.mdnsHostname!, mono: true),
                      if (node.wifiSsid != null)
                        _InfoRow('Wi-Fi SSID', node.wifiSsid!),
                      if (rs.rssi != null)
                        _InfoRow(
                          'Signal',
                          '${rs.rssi!.round()} dBm',
                          mono: true,
                        ),
                    ],
                    if (ctrl.authError != null) ...<Widget>[
                      const SizedBox(height: 8),
                      Text(
                        ctrl.authError!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: c.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    const RyvoHttpRiskNotice(
                      text: RyvoConstants.localHttpRiskNote,
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: OutlinedButton(
                            onPressed: ctrl.signingIn
                                ? null
                                : () {
                                    ctrl.reverifySession();
                                    _room.sequentialFallbackRefresh();
                                  },
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              side: BorderSide(color: c.lineStrong),
                              foregroundColor: c.ink,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Text(
                              ctrl.signingIn ? 'Checking…' : 'REFRESH',
                              style: RyvoTheme.monoBase.copyWith(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            onPressed: () {
                              Navigator.of(sheetCtx).pop();
                              ctrl.signOut();
                            },
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              backgroundColor: c.ink,
                              foregroundColor: c.bg,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Text(
                              'SIGN OUT',
                              style: RyvoTheme.monoBase.copyWith(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: () {
                        Navigator.of(sheetCtx).pop();
                        ctrl.signOut(forgetDevice: true);
                      },
                      child: Text(
                        'Forget saved board & password',
                        style: TextStyle(fontSize: 12.5, color: c.danger),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final node = widget.controller.node;
    if (node == null) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: _room,
      builder: (context, _) {
        final s = _room.state;
        final (connColor, connHalo) = switch (s.connStatus) {
          LiveConnStatus.liveSse || LiveConnStatus.livePolled => (
            c.ok,
            c.okSoft,
          ),
          LiveConnStatus.offline => (c.danger, c.dangerSoft),
          LiveConnStatus.connecting || LiveConnStatus.reconnecting => (
            c.warn,
            c.accentSoft,
          ),
        };
        final roomTag = (s.roomTitle ?? node.roomTag).toUpperCase();
        final uptime = _fmtUptime(s.uptimeSeconds);
        final footerLeft = <String>[
          node.projectVersion != null
              ? 'ryvo · v${node.projectVersion}'
              : node.baseUrl,
          if (uptime.isNotEmpty) uptime,
        ].join(' · ');

        return Scaffold(
          backgroundColor: c.bg,
          body: SafeArea(
            child: Column(
              children: <Widget>[
                // Top bar
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                  decoration: BoxDecoration(
                    color: c.plate,
                    border: Border(bottom: BorderSide(color: c.line)),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: <Widget>[
                                Text(
                                  'RYVO',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 2.5,
                                    color: c.ink,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    roomTag,
                                    overflow: TextOverflow.ellipsis,
                                    style: RyvoTheme.monoBase.copyWith(
                                      fontSize: 10.5,
                                      color: c.ink3,
                                      letterSpacing: 0.7,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            RyvoStatusPill(
                              label: _connLabel(s.connStatus),
                              color: connColor,
                              haloColor: connHalo,
                            ),
                          ],
                        ),
                      ),
                      if (_tabIndex == 0) ...<Widget>[
                        RyvoToolButton(
                          tooltip: _editing
                              ? 'Save switch names'
                              : 'Rename switches',
                          active: _editing,
                          onPressed: _toggleRenameMode,
                          child: Text(_editing ? 'DONE' : 'RENAME'),
                        ),
                        const SizedBox(width: 6),
                      ],
                      RyvoToolButton(
                        tooltip: 'Toggle light or dark mode',
                        onPressed: () => widget.controller.cycleTheme(context),
                        child: Icon(
                          isDark
                              ? Icons.wb_sunny_outlined
                              : Icons.dark_mode_outlined,
                        ),
                      ),
                      const SizedBox(width: 6),
                      RyvoToolButton(
                        tooltip: 'Settings',
                        onPressed: _openSettingsSheet,
                        child: const Icon(Icons.settings_outlined),
                      ),
                      const SizedBox(width: 6),
                      RyvoToolButton(
                        tooltip: 'Connection & security',
                        onPressed: _openConnectionSheet,
                        child: const Icon(Icons.lock_outline),
                      ),
                    ],
                  ),
                ),

                // Segmented Room Plate | June tabs
                Container(
                  decoration: BoxDecoration(
                    color: c.plate,
                    border: Border(bottom: BorderSide(color: c.line)),
                  ),
                  child: Row(
                    children: <Widget>[
                      _TabButton(
                        label: 'Room Plate',
                        active: _tabIndex == 0,
                        onTap: () => setState(() => _tabIndex = 0),
                      ),
                      _TabButton(
                        label: 'June',
                        active: _tabIndex == 1,
                        onTap: () => setState(() {
                          _tabIndex = 1;
                          _editing = false;
                        }),
                      ),
                    ],
                  ),
                ),

                // Active view body
                Expanded(
                  child: _tabIndex == 0
                      ? RoomPlateView(
                          controller: _room,
                          sources: _sources,
                          editing: _editing,
                          draftNames: _draftNames,
                          onDraftNameChanged: (idx, value) {
                            _draftNames[idx] = value;
                          },
                          onResetDefaultNames: _resetDefaultNames,
                        )
                      : const _JuneStage5Placeholder(),
                ),

                // Footer
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: c.plate,
                    border: Border(top: BorderSide(color: c.line)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          footerLeft,
                          overflow: TextOverflow.ellipsis,
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 10.5,
                            color: c.ink3,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Relays OFF at boot',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 10.5,
                          color: c.ink3,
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

  static String _connLabel(LiveConnStatus status) {
    return switch (status) {
      LiveConnStatus.liveSse => 'Live · SSE',
      LiveConnStatus.livePolled => 'Live · Polled',
      LiveConnStatus.connecting => 'Connecting…',
      LiveConnStatus.reconnecting => 'Reconnecting…',
      LiveConnStatus.offline => 'Offline',
    };
  }

  static String _fmtUptime(int? seconds) {
    if (seconds == null || seconds < 0) return '';
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    return h > 0 ? 'Up ${h}h ${m}m' : 'Up ${m}m';
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: active ? c.accent : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label.toUpperCase(),
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.9,
              color: active ? c.ink : c.ink3,
            ),
          ),
        ),
      ),
    );
  }
}

class _JuneStage5Placeholder extends StatelessWidget {
  const _JuneStage5Placeholder();

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: c.plate,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.line),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                'June arrives in Stage 5',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Local commands (English, Hindi, Bengali), native Android '
                'speech, and optional Gemini chat will live here.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, height: 1.45, color: c.ink2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.label, this.value, {this.mono = false});

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 84,
            child: Text(
              label.toUpperCase(),
              style: RyvoTheme.monoBase.copyWith(
                fontSize: 10.5,
                color: c.ink3,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: (mono ? RyvoTheme.monoBase : const TextStyle()).copyWith(
                fontSize: 13,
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
