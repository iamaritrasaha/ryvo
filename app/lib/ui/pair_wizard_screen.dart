import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/ui/qr_scan_screen.dart';

/// Pairs this Android phone with a Ryvo paired-only board (`ryvo-room1-public.yaml`).
/// Supports both:
///   - First-time AP claim (`mode: 'ap'`, `http://192.168.4.1`, encrypts Wi-Fi creds)
///   - Second phone on LAN (`mode: 'lan'`, scans QR from phone #1 or types code)
class PairWizardScreen extends StatefulWidget {
  const PairWizardScreen({
    super.key,
    required this.prefs,
    required this.secrets,
    this.pairedClient,
    this.crypto,
    this.onPaired,
  });

  final RyvoPrefs prefs;
  final SecretStore secrets;
  final RyvoPairedClient? pairedClient;
  final RyvoPairingCrypto? crypto;
  final VoidCallback? onPaired;

  @override
  State<PairWizardScreen> createState() => _PairWizardScreenState();
}

class _PairWizardScreenState extends State<PairWizardScreen> {
  late final RyvoPairingCrypto _crypto;
  late final RyvoPairedClient _client;
  late final bool _ownsClient;

  String _mode = 'ap'; // 'ap' | 'lan'
  String _boardId = '';
  String _apSsid = '${RyvoConstants.defaultHostname.split('.').first}-setup';
  String _apPassword = '';

  final TextEditingController _hostCtrl = TextEditingController(
    text: RyvoConstants.fallbackApIp,
  );
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _labelCtrl = TextEditingController(text: 'My Phone');
  final TextEditingController _wifiSsidCtrl = TextEditingController();
  final TextEditingController _wifiPassCtrl = TextEditingController();
  bool _wifiHidden = false;
  bool _obscureWifi = true;
  bool _busy = false;
  String? _error;
  String? _status;
  bool _needsWifiRetry = false;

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

  Future<void> _scanQr() async {
    final payload = await Navigator.of(context).push<PairingQrPayload?>(
      MaterialPageRoute<PairingQrPayload?>(
        builder: (_) => QrScanScreen(crypto: _crypto.backend),
      ),
    );
    if (payload == null || !mounted) return;
    setState(() {
      _mode = payload.mode;
      _boardId = payload.boardId;
      _codeCtrl.text = PairingQrPayload.formatCodeGrouped(payload.code);
      if (payload.mode == 'ap') {
        if (payload.apSsid.isNotEmpty) _apSsid = payload.apSsid;
        _apPassword = payload.apPassword;
        _hostCtrl.text = RyvoConstants.fallbackApIp;
      } else if (payload.host.isNotEmpty) {
        _hostCtrl.text = payload.host;
      }
      _error = null;
      _status = payload.mode == 'ap'
          ? 'QR loaded! Join hotspot "$_apSsid" (password copied from QR) and enter your home Wi-Fi.'
          : 'QR loaded! Tap "Pair phone" to finish over your home Wi-Fi.';
    });
  }

  Future<void> _submitPair() async {
    FocusScope.of(context).unfocus();
    final code = _codeCtrl.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Scan the pairing QR or enter the pairing code.');
      return;
    }
    if (_mode == 'ap' && _wifiSsidCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Enter your home Wi-Fi network name.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _needsWifiRetry = false;
      _status = 'Running P-256 ECDH pairing & verifying board…';
    });

    final res = await _client.pairWithBoard(
      baseUrl: _hostCtrl.text.trim(),
      mode: _mode,
      code: code,
      phoneLabel: _labelCtrl.text.trim(),
      expectedBoardId: _boardId.isNotEmpty ? _boardId : null,
      wifiSsid: _mode == 'ap' ? _wifiSsidCtrl.text.trim() : null,
      wifiPassword: _mode == 'ap' ? _wifiPassCtrl.text : null,
      wifiHidden: _wifiHidden,
    );

    if (!mounted) return;
    if (!res.ok) {
      setState(() {
        _busy = false;
        _error = res.error ?? 'Pairing failed.';
        _status = null;
        if (_mode == 'ap') _needsWifiRetry = true;
      });
      return;
    }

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
    _codeCtrl.clear();

    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = res.committed
          ? 'Paired with ${res.friendlyName} (Slot ${res.keyId})!'
          : 'Board verified! Connecting to "${_wifiSsidCtrl.text.trim()}" — switch '
                'your phone back to home Wi-Fi. Pairing commits automatically '
                'once the board gets an IP. If Wi-Fi fails, rejoin "$_apSsid" and retry.';
    });
    if (res.committed) {
      widget.onPaired?.call();
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: const Text('Pair Ryvo Board'),
        backgroundColor: c.bg,
        foregroundColor: c.ink,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SegmentedButton<String>(
                    segments: const <ButtonSegment<String>>[
                      ButtonSegment<String>(
                        value: 'ap',
                        label: Text('First-time setup'),
                      ),
                      ButtonSegment<String>(
                        value: 'lan',
                        label: Text('Second phone'),
                      ),
                    ],
                    selected: <String>{_mode},
                    onSelectionChanged: (s) {
                      setState(() {
                        _mode = s.first;
                        _hostCtrl.text = _mode == 'ap'
                            ? RyvoConstants.fallbackApIp
                            : RyvoConstants.defaultHostname;
                        _error = null;
                        _status = null;
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : _scanQr,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Scan QR code (uses camera only now)'),
                  ),
                  const SizedBox(height: 12),
                  if (_mode == 'ap' && _apPassword.isNotEmpty) ...<Widget>[
                    Material(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          'Join hotspot "$_apSsid" (WPA2 password from QR) '
                          'before tapping Pair.',
                          style: TextStyle(fontSize: 12.5, color: c.ink),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    controller: _hostCtrl,
                    decoration: InputDecoration(
                      labelText: _mode == 'ap'
                          ? 'Setup hotspot address'
                          : 'Ryvo address (.local or LAN IP)',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _codeCtrl,
                    autocorrect: false,
                    textCapitalization: TextCapitalization.characters,
                    style: RyvoTheme.monoBase.copyWith(fontSize: 13, color: c.ink),
                    decoration: const InputDecoration(
                      labelText: 'Pairing code (typed or from QR)',
                      hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _labelCtrl,
                    maxLength: 24,
                    decoration: const InputDecoration(
                      labelText: 'Name for this phone',
                      isDense: true,
                      counterText: '',
                    ),
                  ),
                  if (_mode == 'ap') ...<Widget>[
                    const SizedBox(height: 12),
                    Text(
                      'HOME WI-FI (SENT ENCRYPTED VIA AES-256-GCM)',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: c.ink3,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _wifiSsidCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Wi-Fi network name (SSID)',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _wifiPassCtrl,
                      obscureText: _obscureWifi,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: 'Wi-Fi password (blank for open)',
                        isDense: true,
                        suffixIcon: TextButton(
                          onPressed: () =>
                              setState(() => _obscureWifi = !_obscureWifi),
                          child: Text(
                            _obscureWifi ? 'SHOW' : 'HIDE',
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 10,
                              color: c.ink3,
                            ),
                          ),
                        ),
                      ),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Hidden network'),
                      value: _wifiHidden,
                      onChanged: (v) => setState(() => _wifiHidden = v == true),
                    ),
                  ],
                  if (_error != null) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: c.danger,
                      ),
                    ),
                  ],
                  if (_status != null) ...<Widget>[
                    const SizedBox(height: 8),
                    Material(
                      color: c.okSoft,
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          _status!,
                          style: TextStyle(fontSize: 12.5, color: c.ok),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: _busy ? null : _submitPair,
                    style: FilledButton.styleFrom(
                      backgroundColor: c.accent,
                      foregroundColor: c.accentInk,
                    ),
                    child: _busy
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(
                            _needsWifiRetry
                                ? 'Retry pairing & Wi-Fi'
                                : 'Pair phone',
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
}
