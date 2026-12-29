import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/room_state.dart';
import 'package:ryvo/data/ryvo_ota_client.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/data/ryvo_sources.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/june/android_speech.dart';
import 'package:ryvo/june/june_identity_manager.dart';
import 'package:ryvo/june/offline_model_manager.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';
import 'package:ryvo/june/ryvo_voice.dart';
import 'package:ryvo/june/sherpa_offline_engine.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/pair_wizard_screen.dart';
import 'package:ryvo/ui/widgets/firmware_update_card.dart';
import 'package:ryvo/ui/widgets/june_settings_sections.dart';
import 'package:ryvo/ui/widgets/june_view.dart';
import 'package:ryvo/ui/widgets/room_plate_view.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';
import 'package:ryvo/ui/widgets/settings_sheet.dart';

/// Release manifest source for app-driven firmware updates. Defaults to the
/// GitHub Releases URL baked into `RyvoOtaClient`; a build may override it
/// with `--dart-define=RYVO_MANIFEST_URL=...` (e.g. a private LAN test source).
final Uri? _kManifestUrlOverride = () {
  const raw = String.fromEnvironment('RYVO_MANIFEST_URL');
  if (raw.trim().isEmpty) return null;
  return Uri.tryParse(raw.trim());
}();

/// Main single-screen Ryvo shell with live SSE Room Plate and Stage 5 June tab.
class MainShellScreen extends StatefulWidget {
  const MainShellScreen({
    super.key,
    required this.controller,
    this.sseFactory,
    this.enableRoomTimers = true,
    this.juneIdentity,
  });

  final RyvoSessionController controller;
  final RyvoEventStream Function()? sseFactory;
  final bool enableRoomTimers;

  /// Optional June identity manager shared with the standalone June
  /// screen (never required to open or use June).
  final JuneIdentityManager? juneIdentity;

  @override
  State<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends State<MainShellScreen>
    with WidgetsBindingObserver {
  late final RyvoRoomController _room;
  RyvoEventStream? _ownedSse;
  late final DataSourcesController _sources;
  late final JuneController _june;
  late final RyvoOtaController _ota;
  int _tabIndex = 0;
  bool _editing = false;
  bool _disposed = false;
  Completer<void>? _resumeWaitCompleter;
  VoidCallback? _resumeWaitListener;
  List<String> _draftNames = List<String>.of(RyvoConstants.defaultSwitchNames);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sources = DataSourcesController(prefs: widget.controller.prefs);
    final sse = widget.sseFactory != null
        ? widget.sseFactory!()
        : (_ownedSse = PairedRyvoSseClient(
            pairedClient: widget.controller.activePairedClient!,
          ));
    _room = RyvoRoomController(
      session: widget.controller,
      sse: sse,
      enableTimers: widget.enableRoomTimers,
    );
    final offlineModels = widget.enableRoomTimers ? OfflineModelManager() : null;
    final offlineVoice = offlineModels != null
        ? SherpaOfflineVoice(models: offlineModels)
        : null;
    _june = JuneController(
      prefs: widget.controller.prefs,
      room: _room,
      identity: widget.juneIdentity,
      memoryStore: JuneMemoryStore(widget.controller.prefs),
      voice: RyvoVoice(
        widget.controller.prefs,
        tts: widget.enableRoomTimers ? AndroidTtsBackend() : null,
      ),
      gemini: RyvoGeminiClient(
        prefs: widget.controller.prefs,
        secrets: widget.controller.secrets,
      ),
      offlineModels: offlineModels,
      offlineTts: offlineVoice,
      offlineStt: offlineVoice,
    );
    _ota = RyvoOtaController(
      session: widget.controller,
      uptimeGetter: () => _room.state.uptimeSeconds ?? 0,
      // Release manifest source: GitHub by default; a --dart-define lets a
      // test build point at a private/local source without code changes.
      manifestUrl: _kManifestUrlOverride,
      fileHasher: widget.controller.isPairedMode
          ? (path) => widget.controller.activePairedClient!
                .pairingCrypto
                .backend
                .sha256File(path)
          : null,
    );
    _room.start();
    _june.init();
    if (widget.enableRoomTimers && _sources.shouldAutoRefresh()) {
      _sources.fetchWeather();
    }
    if (widget.enableRoomTimers && widget.controller.isPairedMode) {
      Future<void>.delayed(Duration.zero, () {
        if (mounted) _ota.autoCheckIfDue();
      });
    }
    if (widget.controller.isPairedMode &&
        widget.controller.prefs.isOnboardingNamingPending()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_disposed) {
          unawaited(_autoOpenResumeNamingWhenReady());
        }
      });
    }
  }

  bool _resumeOpened = false;

  Future<void> _autoOpenResumeNamingWhenReady() async {
    if (!_room.state.gotAnyState && !_disposed) {
      final completer = Completer<void>();
      void listener() {
        if (_room.state.gotAnyState && !completer.isCompleted) {
          completer.complete();
        }
      }

      _resumeWaitCompleter = completer;
      _resumeWaitListener = listener;
      _room.addListener(listener);
      try {
        await completer.future.timeout(
          const Duration(seconds: 3),
          onTimeout: () {},
        );
      } finally {
        if (!_disposed && _resumeWaitListener == listener) {
          _room.removeListener(listener);
        }
        if (_resumeWaitListener == listener) _resumeWaitListener = null;
        if (_resumeWaitCompleter == completer) _resumeWaitCompleter = null;
      }
    }
    if (mounted &&
        !_disposed &&
        widget.controller.isPairedMode &&
        widget.controller.prefs.isOnboardingNamingPending()) {
      _openResumeNaming();
    }
  }

  void _openResumeNaming() {
    if (_resumeOpened || !mounted) return;
    _resumeOpened = true;
    Navigator.of(context).push(
      RyvoPageRoute<bool>(
        builder: (_) => PairWizardScreen(
          prefs: widget.controller.prefs,
          secrets: widget.controller.secrets,
          resumeAtNaming: true,
          initialRoomName: _room.state.roomTitle ?? widget.controller.node?.deviceName ?? 'Ryvo Room 1',
          initialSwitchNames: _room.state.names,
          onSaveRoomAndSwitches: (roomName, switchNames) async {
            final rRes = await _room.setRoomName(roomName);
            if (!rRes.ok) return rRes.message ?? 'Could not save room name.';
            final sRes = await _room.saveSwitchNames(switchNames);
            if (!sRes.ok) return sRes.message ?? 'Could not save switch names.';
            await widget.controller.prefs.setOnboardingNamingPending(false);
            return null;
          },
          onToggleTheme: () => widget.controller.cycleTheme(context),
        ),
      ),
    ).then((_) {
      _resumeOpened = false;
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _room.handleAppPaused();
      unawaited(_june.handleAppPaused());
    } else if (state == AppLifecycleState.resumed) {
      _room.handleAppResumed();
      if (widget.enableRoomTimers && _sources.shouldAutoRefresh()) {
        _sources.fetchWeather();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    final waitListener = _resumeWaitListener;
    if (waitListener != null) {
      _room.removeListener(waitListener);
      _resumeWaitListener = null;
    }
    final waitCompleter = _resumeWaitCompleter;
    if (waitCompleter != null && !waitCompleter.isCompleted) {
      waitCompleter.complete();
    }
    _resumeWaitCompleter = null;
    _ota.dispose();
    _june.dispose();
    _sources.dispose();
    _room.dispose();
    _ownedSse?.dispose();
    super.dispose();
  }

  void _openSettingsSheet() {
    _ota.refreshStatus();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => RyvoSettingsSheet(
        session: widget.controller,
        room: _room,
        sources: _sources,
        juneSections: buildJuneSettingsSections(
          context: context,
          june: _june,
        ),
        firmwareSection: FirmwareUpdateCard(ota: _ota),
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
                      if (ctrl.isPairedMode) ...<Widget>[
                        _InfoRow('Security', 'Paired · AES-256-GCM', mono: true),
                        if (ctrl.pairKeyId != null)
                          _InfoRow(
                            'Phone slot',
                            'Slot ${ctrl.pairKeyId} of 4',
                            mono: true,
                          ),
                      ] else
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
                      text: RyvoConstants.pairedSecurityNote,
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
                              ctrl.isPairedMode ? 'DISCONNECT' : 'SIGN OUT',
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
                        ctrl.isPairedMode
                            ? 'Forget paired board & phone key'
                            : 'Forget saved board & password',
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

                // Segmented Room Plate | June tabs with sliding indicator
                Container(
                  decoration: BoxDecoration(
                    color: c.plate,
                    border: Border(bottom: BorderSide(color: c.line)),
                  ),
                  child: Column(
                    children: <Widget>[
                      Row(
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
                      SizedBox(
                        height: 2,
                        child: AnimatedAlign(
                          duration: RyvoMotion.of(context, RyvoMotion.standard),
                          curve: RyvoMotion.emphasized,
                          alignment: _tabIndex == 0
                              ? Alignment.centerLeft
                              : Alignment.centerRight,
                          child: FractionallySizedBox(
                            widthFactor: 0.5,
                            child: ColoredBox(color: c.accent),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Non-blocking auto-detected update banner (1-tap install)
                ListenableBuilder(
                  listenable: _ota,
                  builder: (context, _) {
                    if (_ota.phase != OtaPhase.available ||
                        _ota.bannerDismissed ||
                        _ota.info == null) {
                      return const SizedBox.shrink();
                    }
                    final info = _ota.info!;
                    return Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(14, 9, 8, 9),
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        border: Border(bottom: BorderSide(color: c.accent)),
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            Icons.arrow_circle_down_outlined,
                            size: 18,
                            color: c.accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  'Update v${info.latestVersion} available',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: c.ink,
                                  ),
                                ),
                                if (info.summary.isNotEmpty)
                                  Text(
                                    info.summary,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: c.ink2,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          FilledButton(
                            onPressed: _ota.busy
                                ? null
                                : () {
                                    _openSettingsSheet();
                                    _ota.setShowConfirm(true);
                                  },
                            style: FilledButton.styleFrom(
                              backgroundColor: c.accent,
                              foregroundColor: c.accentInk,
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                            ),
                            child: const Text('Install'),
                          ),
                          IconButton(
                            icon: Icon(Icons.close, size: 17, color: c.ink3),
                            visualDensity: VisualDensity.compact,
                            onPressed: _ota.dismissUpdateBanner,
                          ),
                        ],
                      ),
                    );
                  },
                ),

                // Resumable naming reminder if dismissed earlier
                if (widget.controller.isPairedMode &&
                    widget.controller.prefs.isOnboardingNamingPending())
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
                    decoration: BoxDecoration(
                      color: c.bgSubtle,
                      border: Border(bottom: BorderSide(color: c.lineStrong)),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            'Finish naming your room and switches',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: c.ink,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _openResumeNaming,
                          child: const Text('Finish'),
                        ),
                      ],
                    ),
                  ),

                // Active view body with smooth cross-fade + slide
                Expanded(
                  child: AnimatedSwitcher(
                    duration: RyvoMotion.of(context, RyvoMotion.standard),
                    switchInCurve: RyvoMotion.emphasized,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) {
                      final isJune =
                          child.key == const ValueKey<String>('tab-june');
                      return FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: Offset(isJune ? 0.04 : -0.04, 0),
                            end: Offset.zero,
                          ).animate(anim),
                          child: child,
                        ),
                      );
                    },
                    child: _tabIndex == 0
                        ? RoomPlateView(
                            key: const ValueKey<String>('tab-room'),
                            controller: _room,
                            sources: _sources,
                            editing: _editing,
                            draftNames: _draftNames,
                            onDraftNameChanged: (idx, value) {
                              _draftNames[idx] = value;
                            },
                            onResetDefaultNames: _resetDefaultNames,
                          )
                        : JuneView(
                            key: const ValueKey<String>('tab-june'),
                            june: _june,
                            room: _room,
                          ),
                  ),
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
          alignment: Alignment.center,
          child: AnimatedDefaultTextStyle(
            duration: RyvoMotion.of(context, RyvoMotion.quick),
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.9,
              color: active ? c.ink : c.ink3,
            ),
            child: Text(label.toUpperCase()),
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
