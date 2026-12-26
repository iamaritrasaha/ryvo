import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/ui/qr_scan_screen.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

enum _PairStep { scanQr, typeCode, wifi, namePhone, progress, error, success }

/// Step-by-step pairing flow matching Ryvo's Light & Dark Room Plate theme.
/// Keeps the exact pairing protocol in [RyvoPairedClient] untouched.
class PairWizardScreen extends StatefulWidget {
  const PairWizardScreen({
    super.key,
    required this.prefs,
    required this.secrets,
    this.pairedClient,
    this.crypto,
    this.onPaired,
    this.onToggleTheme,
  });

  final RyvoPrefs prefs;
  final SecretStore secrets;
  final RyvoPairedClient? pairedClient;
  final RyvoPairingCrypto? crypto;
  final VoidCallback? onPaired;
  final VoidCallback? onToggleTheme;

  @override
  State<PairWizardScreen> createState() => _PairWizardScreenState();
}

class _PairWizardScreenState extends State<PairWizardScreen> {
  static const List<String> _namePresets = <String>[
    'My Phone',
    'Bedroom',
    'Desk',
    'Spare',
  ];

  late final RyvoPairingCrypto _crypto;
  late final RyvoPairedClient _client;
  late final bool _ownsClient;

  _PairStep _step = _PairStep.scanQr;
  String _mode = 'ap'; // 'ap' | 'lan'
  String _boardId = '';
  String _apSsid = '${RyvoConstants.defaultHostname.split('.').first}-setup';
  String _apPassword = '';
  bool _movingForward = true;
  bool _advancedOpen = false;
  bool _wifiHidden = false;
  bool _obscureWifi = true;
  bool _qrLoaded = false;

  int _progressStage = 0; // 0 connecting, 1 verifying, 2 joining/saving, 3 done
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

  @override
  void initState() {
    super.initState();
    _crypto = widget.crypto ?? RyvoPairingCrypto(MethodChannelRyvoCrypto());
    _ownsClient = widget.pairedClient == null;
    _client = widget.pairedClient ?? RyvoPairedClient(crypto: _crypto);
  }

  @override
  void dispose() {
    _wifiPassCtrl.clear();
    _wifiPassCtrl.dispose();
    _wifiSsidCtrl.dispose();
    _codeCtrl.clear();
    _codeCtrl.dispose();
    _hostCtrl.dispose();
    _labelCtrl.dispose();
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
          Navigator.of(context).pop(false);
        }
      case _PairStep.typeCode:
        setState(() {
          _step = _PairStep.scanQr;
          _error = null;
        });
      case _PairStep.wifi:
        setState(() {
          _step = _qrLoaded ? _PairStep.scanQr : _PairStep.typeCode;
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
      case _PairStep.error:
        setState(() {
          _step = _PairStep.namePhone;
          _error = null;
        });
      case _PairStep.success:
        Navigator.of(context).pop(_result?.committed == true);
    }
  }

  void _switchToSecondPhone() {
    setState(() {
      _movingForward = true;
      _mode = 'lan';
      _boardId = '';
      _apPassword = '';
      _qrLoaded = false;
      _advancedOpen = false;
      _hostCtrl.text = RyvoConstants.defaultHostname;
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
      _codeCtrl.text = PairingQrPayload.formatCodeGrouped(payload.code);
      _qrLoaded = true;
      _error = null;
      if (payload.mode == 'ap') {
        if (payload.apSsid.isNotEmpty) _apSsid = payload.apSsid;
        _apPassword = payload.apPassword;
        _hostCtrl.text = RyvoConstants.fallbackApIp;
        _step = _PairStep.wifi;
      } else {
        _hostCtrl.text = payload.host.isNotEmpty
            ? payload.host
            : RyvoConstants.defaultHostname;
        _step = _PairStep.namePhone;
      }
    });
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
    setState(() {
      _movingForward = true;
      _error = null;
      _step = _PairStep.namePhone;
    });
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

    final res = await _client.pairWithBoard(
      baseUrl: _hostCtrl.text.trim(),
      mode: _mode,
      code: _codeCtrl.text.trim(),
      phoneLabel: _labelCtrl.text.trim().isEmpty
          ? 'My Phone'
          : _labelCtrl.text.trim(),
      expectedBoardId: _boardId.isNotEmpty ? _boardId : null,
      wifiSsid: _mode == 'ap' ? _wifiSsidCtrl.text.trim() : null,
      wifiPassword: _mode == 'ap' ? _wifiPassCtrl.text : null,
      wifiHidden: _wifiHidden,
    );

    if (!mounted) return;
    if (!res.ok) {
      setState(() {
        _step = _PairStep.error;
        _error = res.error ?? 'Pairing did not complete. Please try again.';
      });
      return;
    }

    setState(() => _progressStage = 2);
    await widget.secrets.writePairKeyHex(res.pairKeyHex);
    await widget.prefs.savePairingMeta(
      baseUrl: _mode == 'ap'
          ? 'http://${RyvoConstants.defaultHostname}'
          : _hostCtrl.text.trim(),
      deviceName: res.friendlyName,
      boardId: res.boardId,
      keyId: res.keyId,
      projectVersion: res.fwVersion,
      mac: res.mac,
    );
    _wifiPassCtrl.clear();

    if (!mounted) return;
    setState(() {
      _progressStage = 3;
      _result = res;
      _step = _PairStep.success;
    });
    if (res.committed) {
      widget.onPaired?.call();
    }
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
    return Scaffold(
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
        : const <String>['1. PAIR', '2. WI-FI', '3. NAME', '4. DONE'];
    final activeIdx = switch (_step) {
      _PairStep.scanQr || _PairStep.typeCode => 0,
      _PairStep.wifi => 1,
      _PairStep.namePhone => _mode == 'lan' ? 1 : 2,
      _PairStep.progress => _mode == 'lan' ? 2 : 3,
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
      _PairStep.wifi => _buildWifiStep(c),
      _PairStep.namePhone => _buildNamePhoneStep(c),
      _PairStep.progress => _buildProgressStep(c),
      _PairStep.error => _buildErrorStep(c),
      _PairStep.success => _buildSuccessStep(c),
    };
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
                hint: RyvoConstants.defaultHostname,
                helper:
                    'Leave as ryvo-room1.local unless your board uses a custom name or IP.',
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
            _apPassword.isNotEmpty
                ? 'QR loaded. Join hotspot "$_apSsid" before finishing setup.'
                : 'QR loaded. Make sure your phone is on "$_apSsid" before continuing.',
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
                  ? 'Your board has not been changed. If Wi-Fi failed earlier, rejoin "$_apSsid" before retrying.'
                  : 'Check that the pairing window on your first phone is still open before retrying.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: c.ink3),
            ),
            const SizedBox(height: 14),
            _PrimaryButton(label: 'Retry pairing', onPressed: _startPairing),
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
                    : '✓ Verified "$phoneName" (Slot ${res.keyId}). Switch your phone back to "${_wifiSsidCtrl.text.trim()}" — pairing finishes automatically once the board joins your Wi-Fi.',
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
            const SizedBox(height: 14),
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
