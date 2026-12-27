import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/ryvo_softap.dart';
import 'package:ryvo/data/ryvo_wifi_client.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/ui/qr_scan_screen.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

enum _PairStep {
  scanQr,
  typeCode,
  hotspot,
  wifi,
  namePhone,
  progress,
  nameRoom,
  error,
  success,
}

/// Step-by-step Wi-Fi-only pairing & onboarding flow matching Ryvo's Room Plate theme.
/// Auto-joins the board's unique setup hotspot (with manual fallback), scans true
/// 2.4 GHz networks over the encrypted SoftAP session, releases the hotspot binding
/// on cancel/fail/close/finish so the phone reconnects to home Wi-Fi, strictly binds
/// to the scanned board's unique hostname (never a fixed `ryvo-room1.local` fallback),
/// and persists resumable room & switch naming state.
class PairWizardScreen extends StatefulWidget {
  const PairWizardScreen({
    super.key,
    required this.prefs,
    required this.secrets,
    this.pairedClient,
    this.crypto,
    this.softAp,
    this.resumeAtNaming = false,
    this.initialRoomName = '',
    this.initialSwitchNames,
    this.onPaired,
    this.onActivatePairedSession,
    this.onSaveRoomAndSwitches,
    this.onToggleTheme,
    this.readAuthError,
  });

  final RyvoPrefs prefs;
  final SecretStore secrets;
  final RyvoPairedClient? pairedClient;
  final RyvoPairingCrypto? crypto;
  final SoftApConnector? softAp;
  final bool resumeAtNaming;
  final String initialRoomName;
  final List<String>? initialSwitchNames;
  final VoidCallback? onPaired;
  final Future<bool> Function({
    required String baseUrl,
    required String boardId,
    required int keyId,
    required String pairKeyHex,
    String? deviceName,
    String? projectVersion,
    String? mac,
    String? hostname,
    String? apSsid,
  })? onActivatePairedSession;
  final Future<String?> Function(String roomName, List<String> switchNames)?
  onSaveRoomAndSwitches;
  final VoidCallback? onToggleTheme;
  final String? Function()? readAuthError;

  @override
  State<PairWizardScreen> createState() => _PairWizardScreenState();
}

class _PairWizardScreenState extends State<PairWizardScreen>
    with WidgetsBindingObserver {
  static const List<String> _namePresets = <String>[
    'My Phone',
    'Bedroom',
    'Desk',
    'Spare',
  ];

  late final RyvoPairingCrypto _crypto;
  late final RyvoPairedClient _client;
  late final SoftApConnector _softAp;
  late final bool _ownsClient;

  _PairStep _step = _PairStep.scanQr;
  String _mode = 'ap'; // 'ap' | 'lan'
  String _boardId = '';
  String _boardHostname = '';
  String _apSsid = '';
  String _apPassword = '';
  bool _movingForward = true;
  bool _advancedOpen = false;
  bool _wifiHidden = false;
  bool _obscureWifi = true;
  bool _qrLoaded = false;
  bool _softApHeld = false;
  bool _softApPending = false;
  int _softApGen = 0;
  bool _joiningHotspot = false;
  bool _scanningWifi = false;
  int _wifiScanGen = 0;
  bool _savingNames = false;
  ActivePairingHandshake? _activeHs;
  String _activeHsLabel = '';
  List<WifiNetworkEntry> _scannedNetworks = const <WifiNetworkEntry>[];
  String? _wifiScanNote;

  int _progressStage = 0; // 0 connecting, 1 verifying, 2 joining/saving, 3 done
  bool _activating = false;
  String? _error;
  PairingHandshakeResult? _result;

  final TextEditingController _hostCtrl = TextEditingController(
    text: RyvoConstants.fallbackApIp,
  );
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _labelCtrl = TextEditingController(
    text: 'My Phone',
  );
  final TextEditingController _wifiSsidCtrl = TextEditingController();
  final TextEditingController _wifiPassCtrl = TextEditingController();
  final TextEditingController _roomNameCtrl = TextEditingController();
  late final List<TextEditingController> _switchNameCtrls;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _crypto = widget.crypto ?? RyvoPairingCrypto(MethodChannelRyvoCrypto());
    _softAp = widget.softAp ?? MethodChannelSoftApConnector();
    _ownsClient = widget.pairedClient == null;
    _client = widget.pairedClient ?? RyvoPairedClient(crypto: _crypto);
    final seedNames = widget.initialSwitchNames ?? RyvoConstants.defaultSwitchNames;
    _switchNameCtrls = List<TextEditingController>.generate(
      RyvoConstants.switchCount,
      (i) => TextEditingController(
        text: i < seedNames.length
            ? seedNames[i]
            : RyvoConstants.defaultSwitchNames[i],
      ),
    );
    _roomNameCtrl.text = widget.initialRoomName.trim().isNotEmpty
        ? widget.initialRoomName.trim()
        : (widget.prefs.getDeviceName() ?? 'Ryvo Room 1');
    if (widget.resumeAtNaming) {
      _step = _PairStep.nameRoom;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached &&
        (_softApHeld || _softApPending)) {
      unawaited(_releaseSoftAp());
    }
  }

  Future<void> _releaseSoftAp() async {
    _softApGen++;
    final shouldDisconnect = _softApHeld || _softApPending;
    _softApHeld = false;
    _softApPending = false;
    if (shouldDisconnect) {
      await _softAp.disconnect();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _wifiScanGen++;
    if (_softApHeld || _softApPending) {
      unawaited(_releaseSoftAp());
    }
    _wifiPassCtrl.clear();
    _wifiPassCtrl.dispose();
    _wifiSsidCtrl.dispose();
    _codeCtrl.clear();
    _codeCtrl.dispose();
    _hostCtrl.dispose();
    _labelCtrl.dispose();
    _roomNameCtrl.dispose();
    for (final c in _switchNameCtrls) {
      c.dispose();
    }
    if (_ownsClient) _client.close();
    super.dispose();
  }

  void _handleBack() {
    _movingForward = false;
    switch (_step) {
      case _PairStep.scanQr:
        if (_mode == 'lan') {
          setState(() {
            _mode = 'ap';
            _hostCtrl.text = RyvoConstants.fallbackApIp;
            _error = null;
          });
        } else {
          unawaited(_releaseSoftAp());
          Navigator.of(context).pop(false);
        }
      case _PairStep.typeCode:
        setState(() {
          _step = _PairStep.scanQr;
          _error = null;
        });
      case _PairStep.hotspot:
        _wifiScanGen++;
        unawaited(_releaseSoftAp());
        setState(() {
          _joiningHotspot = false;
          _activeHs = null;
          _activeHsLabel = '';
          _step = _qrLoaded ? _PairStep.scanQr : _PairStep.typeCode;
          _error = null;
        });
      case _PairStep.wifi:
        _wifiScanGen++;
        setState(() {
          _scanningWifi = false;
          _step = _apSsid.isNotEmpty
              ? _PairStep.hotspot
              : (_qrLoaded ? _PairStep.scanQr : _PairStep.typeCode);
          _error = null;
        });
      case _PairStep.namePhone:
        setState(() {
          _step = _mode == 'ap'
              ? _PairStep.wifi
              : (_qrLoaded ? _PairStep.scanQr : _PairStep.typeCode);
          _error = null;
        });
      case _PairStep.progress:
        break;
      case _PairStep.nameRoom:
        Navigator.of(context).pop(false);
      case _PairStep.error:
        _wifiScanGen++;
        unawaited(_releaseSoftAp());
        setState(() {
          _activeHs = null;
          _activeHsLabel = '';
          _step = _mode == 'ap' && _apSsid.isNotEmpty
              ? _PairStep.hotspot
              : _PairStep.namePhone;
          _error = null;
        });
      case _PairStep.success:
        unawaited(_releaseSoftAp());
        Navigator.of(context).pop(_result?.committed == true);
    }
  }

  void _switchToSecondPhone() {
    _wifiScanGen++;
    unawaited(_releaseSoftAp());
    setState(() {
      _movingForward = true;
      _mode = 'lan';
      _boardId = '';
      _boardHostname = '';
      _apSsid = '';
      _apPassword = '';
      _activeHs = null;
      _activeHsLabel = '';
      _joiningHotspot = false;
      _scanningWifi = false;
      _qrLoaded = false;
      _advancedOpen = false;
      _hostCtrl.text = '';
      _step = _PairStep.scanQr;
      _error = null;
    });
  }

  Future<void> _scanQr() async {
    final payload = await Navigator.of(context).push<PairingQrPayload?>(
      RyvoPageRoute<PairingQrPayload?>(
        builder: (_) => QrScanScreen(
          crypto: _crypto.backend,
          onToggleTheme: widget.onToggleTheme,
        ),
      ),
    );
    if (!mounted) return;
    _movingForward = true;
    if (payload == null) {
      setState(() {
        _step = _PairStep.typeCode;
        _error = null;
      });
      return;
    }
    setState(() {
      _mode = payload.mode;
      _boardId = payload.boardId;
      _boardHostname = payload.host.trim().toLowerCase();
      _codeCtrl.text = PairingQrPayload.formatCodeGrouped(payload.code);
      _qrLoaded = true;
      _activeHs = null;
      _error = null;
      if (payload.mode == 'ap') {
        _apSsid = payload.apSsid;
        _apPassword = payload.apPassword;
        _hostCtrl.text = RyvoConstants.fallbackApIp;
        _step = _apSsid.isNotEmpty ? _PairStep.hotspot : _PairStep.wifi;
      } else {
        _hostCtrl.text = payload.host;
        _step = _PairStep.namePhone;
      }
    });
  }

  Future<void> _autoJoinHotspot() async {
    if (_joiningHotspot || _apSsid.isEmpty) return;
    final gen = ++_softApGen;
    _softApPending = true;
    setState(() {
      _joiningHotspot = true;
      _error = null;
    });
    final res = await _softAp.connect(
      ssid: _apSsid,
      password: _apPassword,
    );
    if (!mounted || gen != _softApGen) {
      if (res.ok) {
        unawaited(_softAp.disconnect());
      }
      if (gen == _softApGen) {
        _softApPending = false;
      }
      return;
    }
    _softApPending = false;
    if (res.ok) {
      _softApHeld = true;
      setState(() {
        _joiningHotspot = false;
        _movingForward = true;
        _step = _PairStep.wifi;
      });
      unawaited(_scan24GhzWifi());
    } else {
      await _releaseSoftAp();
      if (!mounted) return;
      setState(() {
        _joiningHotspot = false;
        _error = res.message.isNotEmpty
            ? res.message
            : 'Could not join "$_apSsid" automatically. Join it manually in Wi-Fi settings, then continue.';
      });
    }
  }

  Future<void> _scan24GhzWifi() async {
    if (_scanningWifi || _mode != 'ap' || _step != _PairStep.wifi) return;
    final gen = ++_wifiScanGen;
    setState(() {
      _scanningWifi = true;
      _wifiScanNote = 'Scanning 2.4 GHz networks from board…';
    });
    try {
      var hs = _activeHs;
      if (hs == null) {
        final phoneLabel = _labelCtrl.text.trim().isEmpty
            ? 'My Phone'
            : _labelCtrl.text.trim();
        final started = await _client.pairStartSession(
          baseUrl: _hostCtrl.text.trim(),
          mode: 'ap',
          code: _codeCtrl.text.trim(),
          phoneLabel: phoneLabel,
          expectedBoardId: _boardId.isNotEmpty ? _boardId : null,
        );
        if (!mounted || gen != _wifiScanGen || _step != _PairStep.wifi) {
          if (mounted && gen == _wifiScanGen) {
            setState(() => _scanningWifi = false);
          }
          return;
        }
        if (started.handshake == null) {
          setState(() {
            _scanningWifi = false;
            _wifiScanNote =
                'Enter your 2.4 GHz Wi-Fi name manually (${started.error ?? 'board unreachable'}).';
          });
          return;
        }
        hs = started.handshake!;
        _activeHs = hs;
        _activeHsLabel = phoneLabel;
        if (hs.hostname.isNotEmpty) _boardHostname = hs.hostname;
        if (hs.apSsid.isNotEmpty) _apSsid = hs.apSsid;
      }
      await _client.sendPairWifiOp(hs, 'scan');
      for (var i = 0; i < 10 && mounted; i++) {
        if (gen != _wifiScanGen || _step != _PairStep.wifi) {
          if (gen == _wifiScanGen) setState(() => _scanningWifi = false);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 600));
        if (!mounted || gen != _wifiScanGen || _step != _PairStep.wifi) {
          if (mounted && gen == _wifiScanGen) {
            setState(() => _scanningWifi = false);
          }
          return;
        }
        final data = await _client.sendPairWifiOp(hs, 'results');
        if (!mounted || gen != _wifiScanGen || _step != _PairStep.wifi) {
          if (mounted && gen == _wifiScanGen) {
            setState(() => _scanningWifi = false);
          }
          return;
        }
        final parsed = WifiScanResult.fromJson(data);
        if (parsed != null && !parsed.scanning) {
          setState(() {
            _scannedNetworks = parsed.networks;
            _scanningWifi = false;
            _wifiScanNote = parsed.networks.isEmpty
                ? 'No visible 2.4 GHz networks found. Enter SSID manually.'
                : 'Tap your 2.4 GHz network below.';
          });
          return;
        }
      }
      if (mounted && gen == _wifiScanGen) {
        setState(() {
          _scanningWifi = false;
          _wifiScanNote = 'Scan timed out. Enter your 2.4 GHz Wi-Fi name manually.';
        });
      }
    } catch (_) {
      if (mounted && gen == _wifiScanGen) {
        setState(() {
          _scanningWifi = false;
          _wifiScanNote =
              'Could not scan Wi-Fi right now. Enter your 2.4 GHz network name manually.';
        });
      }
    }
  }

  void _continueFromCode() {
    FocusScope.of(context).unfocus();
    final norm = PairingQrPayload.normalizeCode(_codeCtrl.text);
    if (norm.length < 8) {
      setState(
        () => _error = 'Enter the full pairing code shown during setup.',
      );
      return;
    }
    if (_mode == 'lan' && _hostCtrl.text.trim().isEmpty) {
      setState(() {
        _advancedOpen = true;
        _error = 'Enter the board address (.local or LAN IP).';
      });
      return;
    }
    setState(() {
      _movingForward = true;
      _codeCtrl.text = PairingQrPayload.formatCodeGrouped(norm);
      _qrLoaded = false;
      _error = null;
      _step = _mode == 'ap' ? _PairStep.wifi : _PairStep.namePhone;
    });
  }

  void _continueFromWifi() {
    FocusScope.of(context).unfocus();
    if (_wifiSsidCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Enter your home Wi-Fi network name.');
      return;
    }
    _wifiScanGen++;
    setState(() {
      _scanningWifi = false;
      _movingForward = true;
      _error = null;
      _step = _PairStep.namePhone;
    });
  }

  void _retryPairing() {
    if (_mode == 'ap') {
      _wifiScanGen++;
      setState(() {
        _activeHs = null;
        _activeHsLabel = '';
        _error = null;
        if (_apSsid.isNotEmpty) {
          _movingForward = false;
          _step = _PairStep.hotspot;
        } else {
          _movingForward = false;
          _step = _PairStep.wifi;
        }
      });
      if (_apSsid.isNotEmpty) {
        unawaited(_autoJoinHotspot());
      }
      return;
    }
    unawaited(_startPairing());
  }

  Future<void> _startPairing() async {
    FocusScope.of(context).unfocus();
    if (_codeCtrl.text.trim().isEmpty) {
      setState(() {
        _error = 'Enter the pairing code or re-scan the QR code.';
        _step = _PairStep.typeCode;
      });
      return;
    }
    if (_mode == 'ap' && _wifiSsidCtrl.text.trim().isEmpty) {
      setState(() {
        _error = 'Enter your home Wi-Fi network name.';
        _step = _PairStep.wifi;
      });
      return;
    }

    setState(() {
      _movingForward = true;
      _step = _PairStep.progress;
      _progressStage = 1;
      _error = null;
      _result = null;
    });

    PairingHandshakeResult res;
    try {
      final phoneLabel = _labelCtrl.text.trim().isEmpty
          ? 'My Phone'
          : _labelCtrl.text.trim();
      final prevHs = _activeHs;
      final prevHsLabel = _activeHsLabel;
      _activeHs = null;
      _activeHsLabel = '';
      final reusePrevHs =
          prevHs != null && _mode == 'ap' && prevHsLabel == phoneLabel;
      if (reusePrevHs) {
        res = await _client.pairFinishSession(
          prevHs,
          wifiSsid: _wifiSsidCtrl.text.trim(),
          wifiPassword: _wifiPassCtrl.text,
          wifiHidden: _wifiHidden,
        );
        // The board's initial scan handshake expires after 90 s; retry once cleanly
        // with a fresh handshake while still connected to the board hotspot.
        if (!res.ok && res.errorCode == 'no_handshake') {
          res = await _client.pairWithBoard(
            baseUrl: _hostCtrl.text.trim(),
            mode: _mode,
            code: _codeCtrl.text.trim(),
            phoneLabel: phoneLabel,
            expectedBoardId: _boardId.isNotEmpty ? _boardId : null,
            wifiSsid: _wifiSsidCtrl.text.trim(),
            wifiPassword: _wifiPassCtrl.text,
            wifiHidden: _wifiHidden,
          );
        }
      } else {
        res = await _client.pairWithBoard(
          baseUrl: _hostCtrl.text.trim(),
          mode: _mode,
          code: _codeCtrl.text.trim(),
          phoneLabel: phoneLabel,
          expectedBoardId: _boardId.isNotEmpty ? _boardId : null,
          wifiSsid: _mode == 'ap' ? _wifiSsidCtrl.text.trim() : null,
          wifiPassword: _mode == 'ap' ? _wifiPassCtrl.text : null,
          wifiHidden: _wifiHidden,
        );
      }
    } catch (e) {
      res = PairingHandshakeResult(
        ok: false,
        error:
            'Could not finish pairing ($e). Tap Retry pairing to reconnect and try again.',
      );
    } finally {
      // Release SoftAP immediately after pairing finishes or fails so Android
      // reconnects the phone to home Wi-Fi cleanly.
      if (_mode == 'ap') {
        await _releaseSoftAp();
      }
    }

    if (!mounted) return;
    if (!res.ok) {
      setState(() {
        _step = _PairStep.error;
        _error = res.error ?? 'Pairing did not complete. Please try again.';
      });
      return;
    }

    final resolvedHost = res.hostname.isNotEmpty
        ? res.hostname
        : _boardHostname;
    final resolvedAp = res.apSsid.isNotEmpty ? res.apSsid : _apSsid;
    final homeBaseUrl = _mode == 'ap'
        ? (resolvedHost.isNotEmpty ? 'http://$resolvedHost' : '')
        : _hostCtrl.text.trim();

    setState(() => _progressStage = 2);
    await widget.secrets.writePairKeyHex(res.pairKeyHex);
    await widget.prefs.savePairingMeta(
      baseUrl: homeBaseUrl,
      deviceName: res.friendlyName,
      boardId: res.boardId,
      keyId: res.keyId,
      projectVersion: res.fwVersion,
      mac: res.mac,
      hostname: resolvedHost,
      apSsid: resolvedAp,
    );
    // Persist resumable naming flag before searching LAN or opening main UI.
    await widget.prefs.setOnboardingNamingPending(true);
    _wifiPassCtrl.clear();

    if (!mounted) return;
    setState(() {
      _progressStage = 3;
      _result = res;
      _boardHostname = resolvedHost;
      _apSsid = resolvedAp;
      _roomNameCtrl.text = res.friendlyName;
      _step = _PairStep.success;
    });
    if (res.committed) {
      widget.onPaired?.call();
      if (widget.onActivatePairedSession != null) {
        await _connectPairedNow();
      }
    }
  }

  Future<void> _connectPairedNow() async {
    final res = _result;
    final activator = widget.onActivatePairedSession;
    if (res == null || activator == null || _activating) return;
    final targetHost = res.hostname.isNotEmpty ? res.hostname : _boardHostname;
    final targetUrl = _mode == 'ap'
        ? (targetHost.isNotEmpty ? 'http://$targetHost' : '')
        : _hostCtrl.text.trim();
    if (targetUrl.isEmpty) {
      setState(() {
        _error =
            'Missing board hostname from setup card. Re-scan your card to find this board.';
      });
      return;
    }
    setState(() {
      _activating = true;
      _error = null;
    });
    final ok = await activator(
      baseUrl: targetUrl,
      boardId: res.boardId,
      keyId: res.keyId,
      pairKeyHex: res.pairKeyHex,
      deviceName: res.friendlyName,
      projectVersion: res.fwVersion,
      mac: res.mac,
      hostname: targetHost,
      apSsid: res.apSsid.isNotEmpty ? res.apSsid : _apSsid,
    );
    if (!mounted) return;
    setState(() => _activating = false);
    if (ok) {
      if (widget.onSaveRoomAndSwitches != null) {
        setState(() {
          _movingForward = true;
          _step = _PairStep.nameRoom;
        });
      } else {
        Navigator.of(context).pop(true);
      }
    } else {
      final detail = widget.readAuthError?.call()?.trim();
      setState(() {
        _error = (detail != null && detail.isNotEmpty)
            ? detail
            : 'Could not reach ${res.friendlyName} ($targetHost) yet. Make sure your phone is '
                  'back on "${_wifiSsidCtrl.text.trim()}" and wait a few seconds, then tap retry.';
      });
    }
  }

  Future<void> _saveRoomAndSwitches() async {
    if (_savingNames) return;
    final roomName = _roomNameCtrl.text.trim();
    if (roomName.isEmpty) {
      setState(() => _error = 'Enter a room name.');
      return;
    }
    final switchNames = _switchNameCtrls.map((c) => c.text.trim()).toList();
    setState(() {
      _savingNames = true;
      _error = null;
    });
    final saver = widget.onSaveRoomAndSwitches;
    if (saver != null) {
      final err = await saver(roomName, switchNames);
      if (!mounted) return;
      if (err != null) {
        setState(() {
          _savingNames = false;
          _error = err;
        });
        return;
      }
    }
    await widget.prefs.setOnboardingNamingPending(false);
    if (!mounted) return;
    setState(() => _savingNames = false);
    Navigator.of(context).pop(true);
  }

  String _subtitleForStep() {
    if (_step == _PairStep.progress) return 'Pairing in progress';
    if (_step == _PairStep.error) return 'Setup needs a retry';
    if (_step == _PairStep.success) return 'Ready to use';
    return _mode == 'lan'
        ? 'Add a second phone'
        : 'Set up your room controller';
  }

  String _maskedCode() {
    final norm = PairingQrPayload.normalizeCode(_codeCtrl.text);
    if (norm.length <= 8) return PairingQrPayload.formatCodeGrouped(norm);
    return '${norm.substring(0, 4)}-••••-${norm.substring(norm.length - 4)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        backgroundColor: c.bg,
        body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 20),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _buildHeader(c, isDark),
                  const SizedBox(height: 16),
                  _buildStepStrip(c),
                  const SizedBox(height: 14),
                  AnimatedSwitcher(
                    duration: RyvoMotion.of(context, RyvoMotion.standard),
                    switchInCurve: RyvoMotion.emphasized,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) {
                      final dx = _movingForward ? 0.08 : -0.08;
                      return FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: Offset(dx, 0),
                            end: Offset.zero,
                          ).animate(anim),
                          child: child,
                        ),
                      );
                    },
                    child: Column(
                      key: ValueKey<String>('$_mode-${_step.name}'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: _buildStepBody(c),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  }

  Widget _buildHeader(RyvoColors c, bool isDark) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        RyvoToolButton(
          tooltip: 'Back',
          onPressed: _step == _PairStep.progress ? null : _handleBack,
          child: const Icon(Icons.arrow_back),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'RYVO',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 3.0,
                  color: c.ink,
                ),
              ),
              Text(
                _subtitleForStep(),
                style: TextStyle(fontSize: 12.5, color: c.ink3),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: c.okSoft,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.lock_outline, size: 13, color: c.ok),
              const SizedBox(width: 4),
              Text(
                'LOCAL',
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: c.ok,
                ),
              ),
            ],
          ),
        ),
        if (widget.onToggleTheme != null) ...<Widget>[
          const SizedBox(width: 8),
          RyvoToolButton(
            tooltip: 'Toggle light or dark mode',
            onPressed: widget.onToggleTheme,
            child: Icon(
              isDark ? Icons.wb_sunny_outlined : Icons.dark_mode_outlined,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildStepStrip(RyvoColors c) {
    final labels = _mode == 'lan'
        ? const <String>['1. CODE', '2. NAME', '3. DONE']
        : const <String>['1. CARD', '2. WI-FI', '3. PAIR', '4. ROOM'];
    final activeIdx = switch (_step) {
      _PairStep.scanQr || _PairStep.typeCode => 0,
      _PairStep.hotspot || _PairStep.wifi => 1,
      _PairStep.namePhone => _mode == 'lan' ? 1 : 2,
      _PairStep.progress => _mode == 'lan' ? 2 : 2,
      _PairStep.nameRoom => _mode == 'lan' ? 2 : 3,
      _PairStep.error => _mode == 'lan' ? 1 : 2,
      _PairStep.success => labels.length,
    };

    return Row(
      children: <Widget>[
        for (var i = 0; i < labels.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: AnimatedContainer(
              duration: RyvoMotion.of(context, RyvoMotion.standard),
              curve: RyvoMotion.curve,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              decoration: BoxDecoration(
                color: i < activeIdx
                    ? c.okSoft
                    : (i == activeIdx ? c.accentSoft : c.bgSubtle),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: i == activeIdx ? c.accent : Colors.transparent,
                ),
              ),
              child: Text(
                i < activeIdx ? '✓ ${labels[i]}' : labels[i],
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  color: i < activeIdx
                      ? c.ok
                      : (i == activeIdx ? c.accent : c.ink3),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  List<Widget> _buildStepBody(RyvoColors c) {
    return switch (_step) {
      _PairStep.scanQr => _buildScanQrStep(c),
      _PairStep.typeCode => _buildTypeCodeStep(c),
      _PairStep.hotspot => _buildHotspotStep(c),
      _PairStep.wifi => _buildWifiStep(c),
      _PairStep.namePhone => _buildNamePhoneStep(c),
      _PairStep.progress => _buildProgressStep(c),
      _PairStep.nameRoom => _buildNameRoomStep(c),
      _PairStep.error => _buildErrorStep(c),
      _PairStep.success => _buildSuccessStep(c),
    };
  }

  List<Widget> _buildHotspotStep(RyvoColors c) {
    return <Widget>[
      _PlateCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const _SectionLabel('Step 2 · Board hotspot'),
            const SizedBox(height: 6),
            Text(
              'Connect to "$_apSsid"',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'Ryvo joins your board\'s temporary setup Wi-Fi automatically '
              'and disconnects back to your home Wi-Fi as soon as pairing finishes, fails, or closes.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: c.ink3),
            ),
            const SizedBox(height: 12),
            _SummaryRow(label: 'Hotspot', value: _apSsid, mono: true),
            if (_apPassword.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              _SummaryRow(label: 'Password', value: _apPassword, mono: true),
            ],
            if (_boardHostname.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              _SummaryRow(label: 'Board host', value: _boardHostname, mono: true),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 10),
              _ErrorCallout(text: _error!),
            ],
            const SizedBox(height: 14),
            _PrimaryButton(
              label: _joiningHotspot ? 'Joining hotspot…' : 'Join hotspot automatically',
              onPressed: _joiningHotspot ? null : _autoJoinHotspot,
            ),
            const SizedBox(height: 8),
            _SecondaryButton(
              label: 'I joined it manually',
              onPressed: _joiningHotspot
                  ? null
                  : () {
                      setState(() {
                        _movingForward = true;
                        _error = null;
                        _step = _PairStep.wifi;
                      });
                      unawaited(_scan24GhzWifi());
                    },
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildNameRoomStep(RyvoColors c) {
    return <Widget>[
      _PlateCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const _SectionLabel('Final step · Personalize'),
            const SizedBox(height: 6),
            Text(
              'Name your room & switches',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'Saved directly on your Ryvo board so every paired phone sees the same names.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: c.ink3),
            ),
            const SizedBox(height: 12),
            const _FieldLabel('Room name'),
            const SizedBox(height: 5),
            TextField(
              controller: _roomNameCtrl,
              maxLength: 40,
              style: TextStyle(fontSize: 14, color: c.ink),
              decoration: const InputDecoration(
                counterText: '',
                hintText: 'e.g. Living Room',
              ),
            ),
            const SizedBox(height: 11),
            const _FieldLabel('Switch names'),
            const SizedBox(height: 6),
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
                      controller: _switchNameCtrls[i],
                      maxLength: RyvoConstants.switchNameMaxChars,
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
                ],
              ),
              if (i < RyvoConstants.switchCount - 1) const SizedBox(height: 5),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 10),
              _ErrorCallout(text: _error!),
            ],
            const SizedBox(height: 14),
            _PrimaryButton(
              label: _savingNames ? 'Saving…' : 'Save & finish setup',
              onPressed: _savingNames ? null : _saveRoomAndSwitches,
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildScanQrStep(RyvoColors c) {
    final isSecond = _mode == 'lan';
    return <Widget>[
      _PlateCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _SectionLabel(
              isSecond
                  ? 'Already paired phone required'
                  : 'Step 1 · Find your board',
            ),
            const SizedBox(height: 6),
            Text(
              isSecond ? 'Join from a paired phone' : 'Scan the pairing QR code',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              isSecond
                  ? 'On your first phone, open Settings → Paired phones → Add '
                        'another phone, then scan its temporary QR code here.'
                  : 'Point your camera at the QR printed during board setup. '
                        'The camera opens only while you scan.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: c.ink3),
            ),
            const SizedBox(height: 12),
            Container(
              height: 152,
              decoration: BoxDecoration(
                color: c.bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.line),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  SizedBox(
                    width: 74,
                    height: 74,
                    child: Stack(
                      alignment: Alignment.center,
                      children: <Widget>[
                        CustomPaint(
                          size: const Size.square(74),
                          painter: _MiniCornerPainter(c.accent),
                        ),
                        Icon(Icons.qr_code_2, size: 44, color: c.ink2),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Ready to scan · Works completely offline',
                    style: TextStyle(fontSize: 11.5, color: c.ink3),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _PrimaryButton(
              label: 'Scan QR code',
              onPressed: () {
                _movingForward = true;
                _scanQr();
              },
            ),
            const SizedBox(height: 6),
            Center(
              child: TextButton(
                onPressed: () => setState(() {
                  _movingForward = true;
                  _step = _PairStep.typeCode;
                  _error = null;
                }),
                style: TextButton.styleFrom(
                  foregroundColor: c.accent,
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text(
                  'Type the code instead',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
      if (!isSecond) ...<Widget>[
        const SizedBox(height: 16),
        Center(
          child: TextButton.icon(
            onPressed: _switchToSecondPhone,
            style: TextButton.styleFrom(
              foregroundColor: c.ink2,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            icon: Icon(Icons.smartphone_outlined, size: 15, color: c.ink2),
            label: const Text(
              'Add a second phone',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _buildTypeCodeStep(RyvoColors c) {
    final isSecond = _mode == 'lan';
    return <Widget>[
      _PlateCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: _SectionLabel(
                    isSecond
                        ? 'Step 1 · Enter pairing code'
                        : 'Step 1 · Enter setup code',
                  ),
                ),
                TextButton(
                  onPressed: _scanQr,
                  style: TextButton.styleFrom(
                    foregroundColor: c.accent,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: const Text(
                    'Scan QR',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              isSecond ? 'Type the pairing code' : 'Type the setup code',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              isSecond
                  ? 'Enter the one-time code shown on your already paired phone.'
                  : 'Join the board\'s setup hotspot first, then type the '
                        '20-character code shown during setup.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: c.ink3),
            ),
            const SizedBox(height: 12),
            const _FieldLabel('Pairing code'),
            const SizedBox(height: 5),
            TextField(
              controller: _codeCtrl,
              autocorrect: false,
              textCapitalization: TextCapitalization.characters,
              style: RyvoTheme.monoBase.copyWith(fontSize: 13, color: c.ink),
              decoration: const InputDecoration(
                hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX',
              ),
            ),
            if (isSecond) ...<Widget>[
              const SizedBox(height: 11),
              _buildAdvancedBox(
                c,
                label: 'Board address (.local or LAN IP)',
                hint: 'ryvo-a1b2c3.local',
                helper:
                    'Enter the unique hostname printed on the board card or shown in Paired Phones.',
              ),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 10),
              _ErrorCallout(text: _error!),
            ],
            const SizedBox(height: 14),
            _PrimaryButton(
              label: isSecond ? 'Continue' : 'Continue to Wi-Fi',
              onPressed: _continueFromCode,
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _TipBox(
        text: isSecond
            ? 'One-time codes expire after 2 minutes. Generate a fresh code if it times out.'
            : 'Letters O, I, and L are automatically matched to 0 and 1. You only need this code once.',
      ),
      if (!isSecond) ...<Widget>[
        const SizedBox(height: 12),
        Center(
          child: TextButton.icon(
            onPressed: _switchToSecondPhone,
            style: TextButton.styleFrom(
              foregroundColor: c.ink2,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            icon: Icon(Icons.smartphone_outlined, size: 15, color: c.ink2),
            label: const Text(
              'Add a second phone',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _buildWifiStep(RyvoColors c) {
    return <Widget>[
      if (_qrLoaded) ...<Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: c.accentSoft,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.accent),
          ),
          child: Text(
            _softApHeld && _apSsid.isNotEmpty
                ? 'Connected to "$_apSsid". Choose your home 2.4 GHz Wi-Fi below.'
                : (_apPassword.isNotEmpty
                      ? 'QR loaded. Join hotspot "$_apSsid" before finishing setup.'
                      : 'QR loaded. Make sure your phone is on "$_apSsid" before continuing.'),
            style: TextStyle(fontSize: 12.5, height: 1.4, color: c.ink),
          ),
        ),
        const SizedBox(height: 12),
      ],
      _PlateCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const _SectionLabel('Step 2 · Home Wi-Fi'),
            const SizedBox(height: 6),
            Text(
              'Choose your Wi-Fi',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'Your password is sent privately to this board and saved only '
              'after the board connects.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: c.ink3),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                const Expanded(child: _FieldLabel('2.4 GHz Wi-Fi networks')),
                TextButton.icon(
                  onPressed: _scanningWifi ? null : _scan24GhzWifi,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: c.accent,
                  ),
                  icon: const Icon(Icons.refresh, size: 15),
                  label: Text(_scanningWifi ? 'Scanning…' : 'Scan'),
                ),
              ],
            ),
            if (_wifiScanNote != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  _wifiScanNote!,
                  style: TextStyle(fontSize: 11.5, color: c.ink3),
                ),
              ),
            if (_scannedNetworks.isNotEmpty) ...<Widget>[
              for (final net in _scannedNetworks) ...<Widget>[
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() {
                    _wifiSsidCtrl.text = net.ssid;
                    _wifiHidden = false;
                  }),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: _wifiSsidCtrl.text.trim() == net.ssid
                          ? c.accentSoft
                          : c.tile,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _wifiSsidCtrl.text.trim() == net.ssid
                            ? c.accent
                            : c.line,
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            net.ssid,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: c.ink,
                            ),
                          ),
                        ),
                        Text(
                          '${net.quality.label}${net.locked ? ' · Secured' : ' · Open'}',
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
              const SizedBox(height: 6),
            ],
            const _FieldLabel('Wi-Fi network name (SSID)'),
            const SizedBox(height: 5),
            TextField(
              controller: _wifiSsidCtrl,
              textInputAction: TextInputAction.next,
              style: TextStyle(fontSize: 14, color: c.ink),
              decoration: const InputDecoration(
                hintText: 'Enter network name',
              ),
            ),
            const SizedBox(height: 11),
            const _FieldLabel('Wi-Fi password'),
            const SizedBox(height: 5),
            TextField(
              controller: _wifiPassCtrl,
              obscureText: _obscureWifi,
              autocorrect: false,
              enableSuggestions: false,
              style: TextStyle(fontSize: 14, color: c.ink),
              decoration: InputDecoration(
                hintText: 'Blank for open network',
                suffixIcon: TextButton(
                  onPressed: () =>
                      setState(() => _obscureWifi = !_obscureWifi),
                  child: Text(
                    _obscureWifi ? 'SHOW' : 'HIDE',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink3,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              activeColor: c.accent,
              title: Text(
                'Hidden network',
                style: TextStyle(fontSize: 13, color: c.ink2),
              ),
              value: _wifiHidden,
              onChanged: (v) => setState(() => _wifiHidden = v == true),
            ),
            const SizedBox(height: 6),
            _buildAdvancedBox(
              c,
              label: 'Setup hotspot address',
              hint: RyvoConstants.fallbackApIp,
              helper:
                  'Leave as ${RyvoConstants.fallbackApIp} unless you changed the board\'s hotspot subnet.',
            ),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 10),
              _ErrorCallout(text: _error!),
            ],
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: _SecondaryButton(label: 'Back', onPressed: _handleBack),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: _PrimaryButton(
                    label: 'Continue',
                    onPressed: _continueFromWifi,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildNamePhoneStep(RyvoColors c) {
    return <Widget>[
      _PlateCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _SectionLabel(
              _mode == 'lan'
                  ? 'Step 2 · Label this phone'
                  : 'Step 3 · Label this phone',
            ),
            const SizedBox(height: 6),
            Text(
              'Name this phone',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'Helps you recognize this phone later in Paired Phones if you '
              'ever want to remove it.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: c.ink3),
            ),
            const SizedBox(height: 12),
            const _FieldLabel('Phone name'),
            const SizedBox(height: 5),
            TextField(
              controller: _labelCtrl,
              maxLength: 24,
              style: TextStyle(fontSize: 14, color: c.ink),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'e.g. Living Room Phone',
                counterText: '',
              ),
            ),
            const SizedBox(height: 9),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: _namePresets.map((preset) {
                final selected = _labelCtrl.text.trim() == preset;
                return InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() => _labelCtrl.text = preset),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: selected ? c.accentSoft : c.tile,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: selected ? c.accent : c.line),
                    ),
                    child: Text(
                      preset,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: selected ? c.accent : c.ink2,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            _SummaryRow(label: 'Pairing code', value: _maskedCode(), mono: true),
            const SizedBox(height: 6),
            _SummaryRow(
              label: _mode == 'ap' ? 'Home Wi-Fi' : 'Board',
              value: _mode == 'ap'
                  ? _wifiSsidCtrl.text.trim()
                  : _hostCtrl.text.trim(),
              mono: _mode != 'ap',
            ),
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: _SecondaryButton(label: 'Back', onPressed: _handleBack),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: _PrimaryButton(
                    label: 'Pair phone',
                    onPressed: _startPairing,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildProgressStep(RyvoColors c) {
    final thirdLabel = _mode == 'ap'
        ? 'Joining "${_wifiSsidCtrl.text.trim()}"…'
        : 'Saving phone pairing…';
    return <Widget>[
      _PlateCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const _SectionLabel('Connecting'),
            const SizedBox(height: 6),
            Text(
              'Setting up your Ryvo board',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              _mode == 'ap'
                  ? 'Keep your phone nearby while we verify the board and hand off Wi-Fi details.'
                  : 'Keep your phone on the same Wi-Fi while we verify this pairing.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: c.ink3),
            ),
            const SizedBox(height: 12),
            _ProgressRow(
              index: 1,
              label: 'Connected to board',
              done: _progressStage >= 1,
              active: _progressStage == 0,
            ),
            const SizedBox(height: 8),
            _ProgressRow(
              index: 2,
              label: 'Verified board pairing',
              done: _progressStage >= 2,
              active: _progressStage == 1,
            ),
            const SizedBox(height: 8),
            _ProgressRow(
              index: 3,
              label: thirdLabel,
              done: _progressStage >= 3,
              active: _progressStage == 2,
            ),
            const SizedBox(height: 8),
            _ProgressRow(
              index: 4,
              label: 'Finish setup',
              done: _progressStage >= 4,
              active: false,
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _TipBox(
        text: _mode == 'ap'
            ? 'If the board cannot reach your router, its hotspot stays open so you can check the password and retry.'
            : 'Do not close Ryvo until verification finishes.',
      ),
    ];
  }

  List<Widget> _buildErrorStep(RyvoColors c) {
    return <Widget>[
      _PlateCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const _SectionLabel('Couldn\'t finish pairing'),
            const SizedBox(height: 6),
            Text(
              'Pairing didn\'t complete',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 10),
            _ErrorCallout(
              text: _error ?? 'Could not complete pairing. Please try again.',
            ),
            const SizedBox(height: 10),
            Text(
              _mode == 'ap'
                  ? (_apSsid.isNotEmpty
                        ? 'Your board has not been changed. Tap Retry pairing to reconnect to "$_apSsid" and try again.'
                        : 'Your board has not been changed. Make sure your phone is connected to the board setup hotspot before retrying.')
                  : 'Check that the pairing window on your first phone is still open before retrying.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: c.ink3),
            ),
            const SizedBox(height: 14),
            _PrimaryButton(label: 'Retry pairing', onPressed: _retryPairing),
            const SizedBox(height: 9),
            Row(
              children: <Widget>[
                Expanded(
                  child: _SecondaryButton(
                    label: 'Edit code',
                    onPressed: () => setState(() {
                      _step = _PairStep.typeCode;
                      _error = null;
                    }),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: _SecondaryButton(
                    label: _mode == 'ap' ? 'Edit Wi-Fi' : 'Edit name',
                    onPressed: () => setState(() {
                      _step = _mode == 'ap'
                          ? _PairStep.wifi
                          : _PairStep.namePhone;
                      _error = null;
                    }),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildSuccessStep(RyvoColors c) {
    final res = _result!;
    final phoneName = _labelCtrl.text.trim().isEmpty
        ? 'My Phone'
        : _labelCtrl.text.trim();
    return <Widget>[
      _PlateCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'PAIRED & VERIFIED',
              style: RyvoTheme.monoBase.copyWith(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
                color: c.ok,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${res.friendlyName} is ready',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                color: c.okSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.ok),
              ),
              child: Text(
                res.committed
                    ? '✓ Saved "$phoneName" (Slot ${res.keyId}) privately on this phone.'
                    : '✓ Verified "$phoneName" (Slot ${res.keyId}). Switch your phone back to "${_wifiSsidCtrl.text.trim()}". Pairing finishes automatically once the board joins your Wi-Fi.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  fontWeight: FontWeight.w600,
                  color: c.ok,
                ),
              ),
            ),
            const SizedBox(height: 12),
            _SummaryRow(label: 'Board', value: res.friendlyName),
            const SizedBox(height: 6),
            _SummaryRow(
              label: 'Phone slot',
              value: 'Slot ${res.keyId} of 4',
              mono: true,
            ),
            if (_mode == 'ap') ...<Widget>[
              const SizedBox(height: 6),
              _SummaryRow(
                label: 'Home Wi-Fi',
                value: _wifiSsidCtrl.text.trim(),
              ),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: c.danger,
                ),
              ),
            ],
            const SizedBox(height: 14),
            if (widget.onActivatePairedSession != null) ...<Widget>[
              _PrimaryButton(
                label: _activating ? 'Connecting…' : 'Connect to Ryvo',
                onPressed: _activating ? null : _connectPairedNow,
              ),
              const SizedBox(height: 8),
              _SecondaryButton(
                label: 'Done',
                onPressed: _activating
                    ? null
                    : () => Navigator.of(context).pop(res.committed),
              ),
            ] else
              _PrimaryButton(
                label: res.committed ? 'Open room plate' : 'Done',
                onPressed: () => Navigator.of(context).pop(res.committed),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      const _TipBox(
        text:
            'Need another phone? Open Settings → Paired phones once connected to generate a one-time 2-minute QR code.',
        title: 'Note',
      ),
    ];
  }

  Widget _buildAdvancedBox(
    RyvoColors c, {
    required String label,
    required String hint,
    required String helper,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        InkWell(
          borderRadius: _advancedOpen
              ? const BorderRadius.vertical(top: Radius.circular(8))
              : BorderRadius.circular(8),
          onTap: () => setState(() => _advancedOpen = !_advancedOpen),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
            decoration: BoxDecoration(
              color: c.bg,
              borderRadius: _advancedOpen
                  ? const BorderRadius.vertical(top: Radius.circular(8))
                  : BorderRadius.circular(8),
              border: Border.all(color: c.line),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'ADVANCED',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                      color: c.ink2,
                    ),
                  ),
                ),
                AnimatedRotation(
                  turns: _advancedOpen ? 0.5 : 0.0,
                  duration: RyvoMotion.of(context, RyvoMotion.quick),
                  curve: RyvoMotion.curve,
                  child: Icon(
                    Icons.keyboard_arrow_down,
                    size: 18,
                    color: c.ink2,
                  ),
                ),
              ],
            ),
          ),
        ),
        RyvoCollapsible(
          open: _advancedOpen,
          child: Container(
            padding: const EdgeInsets.fromLTRB(11, 10, 11, 11),
            decoration: BoxDecoration(
              color: c.bg,
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(8),
              ),
              border: Border(
                left: BorderSide(color: c.line),
                right: BorderSide(color: c.line),
                bottom: BorderSide(color: c.line),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _FieldLabel(label),
                const SizedBox(height: 5),
                TextField(
                  controller: _hostCtrl,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 13,
                    color: c.ink,
                  ),
                  decoration: InputDecoration(hintText: hint),
                ),
                const SizedBox(height: 6),
                Text(
                  helper,
                  style: TextStyle(fontSize: 11.5, color: c.ink3),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PlateCard extends StatelessWidget {
  const _PlateCard({required this.child});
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
        padding: const EdgeInsets.all(14),
        child: child,
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Text(
      text.toUpperCase(),
      style: RyvoTheme.monoBase.copyWith(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
        color: c.ink2,
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Text(
      text.toUpperCase(),
      style: RyvoTheme.monoBase.copyWith(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.7,
        color: c.ink2,
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({required this.label, required this.onPressed});
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return SizedBox(
      height: 46,
      child: RyvoPressScale(
        enabled: onPressed != null,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: c.accent,
            foregroundColor: c.accentInk,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Text(
            label.toUpperCase(),
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.9,
            ),
          ),
        ),
      ),
    );
  }
}

class _SecondaryButton extends StatelessWidget {
  const _SecondaryButton({required this.label, required this.onPressed});
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return SizedBox(
      height: 42,
      child: RyvoPressScale(
        enabled: onPressed != null,
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            backgroundColor: c.tile,
            foregroundColor: c.ink,
            side: BorderSide(color: c.lineStrong),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Text(
            label.toUpperCase(),
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
            ),
          ),
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.label,
    required this.value,
    this.mono = false,
  });

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.line),
      ),
      child: Row(
        children: <Widget>[
          Text(label, style: TextStyle(fontSize: 12.5, color: c.ink3)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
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

class _ProgressRow extends StatelessWidget {
  const _ProgressRow({
    required this.index,
    required this.label,
    required this.done,
    required this.active,
  });

  final int index;
  final String label;
  final bool done;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final dur = RyvoMotion.of(context, RyvoMotion.standard);
    return AnimatedContainer(
      duration: dur,
      curve: RyvoMotion.curve,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: done ? c.okSoft : (active ? c.accentSoft : c.bg),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: done ? c.ok : (active ? c.accent : c.line),
        ),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 18,
            height: 18,
            child: AnimatedSwitcher(
              duration: dur,
              transitionBuilder: (w, anim) => ScaleTransition(scale: anim, child: w),
              child: done
                  ? CircleAvatar(
                      key: const ValueKey<String>('done'),
                      backgroundColor: c.ok,
                      child: const Icon(
                        Icons.check,
                        size: 12,
                        color: Colors.white,
                      ),
                    )
                  : active
                  ? SizedBox(
                      key: const ValueKey<String>('act'),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.accent,
                      ),
                    )
                  : CircleAvatar(
                      key: const ValueKey<String>('idle'),
                      backgroundColor: c.bgSubtle,
                      child: Text(
                        '$index',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: c.ink3,
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: done ? c.ok : c.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorCallout extends StatelessWidget {
  const _ErrorCallout({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      decoration: BoxDecoration(
        color: c.dangerSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.dangerLine),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          height: 1.4,
          fontWeight: FontWeight.w600,
          color: c.danger,
        ),
      ),
    );
  }
}

class _TipBox extends StatelessWidget {
  const _TipBox({required this.text, this.title = 'Tip'});
  final String text;
  final String title;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: c.bgSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.lineStrong),
      ),
      child: RichText(
        text: TextSpan(
          style: TextStyle(fontSize: 11.5, height: 1.4, color: c.ink2),
          children: <TextSpan>[
            TextSpan(
              text: '$title: ',
              style: TextStyle(fontWeight: FontWeight.w700, color: c.warn),
            ),
            TextSpan(text: text),
          ],
        ),
      ),
    );
  }
}

class _MiniCornerPainter extends CustomPainter {
  const _MiniCornerPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const len = 16.0;
    final w = size.width;
    final h = size.height;

    canvas.drawPath(
      Path()
        ..moveTo(0, len)
        ..lineTo(0, 4)
        ..quadraticBezierTo(0, 0, 4, 0)
        ..lineTo(len, 0),
      p,
    );
    canvas.drawPath(
      Path()
        ..moveTo(w - len, 0)
        ..lineTo(w - 4, 0)
        ..quadraticBezierTo(w, 0, w, 4)
        ..lineTo(w, len),
      p,
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, h - len)
        ..lineTo(0, h - 4)
        ..quadraticBezierTo(0, h, 4, h)
        ..lineTo(len, h),
      p,
    );
    canvas.drawPath(
      Path()
        ..moveTo(w - len, h)
        ..lineTo(w - 4, h)
        ..quadraticBezierTo(w, h, w, h - 4)
        ..lineTo(w, h - len),
      p,
    );
  }

  @override
  bool shouldRepaint(covariant _MiniCornerPainter oldDelegate) =>
      oldDelegate.color != color;
}
