import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/setup_wizard_screen.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';

/// Stage 1 screen: find Ryvo via mDNS (or manual IP / .local) and verify Basic Auth.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.controller});

  final RyvoSessionController controller;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  bool _obscurePassword = true;
  DiscoveredDevice? _selectedDevice;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: widget.controller.savedUrl);
    _userCtrl = TextEditingController(text: widget.controller.savedUsername);
    _passCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _userCtrl.dispose();
    // Wipe password buffer on screen exit.
    _passCtrl.clear();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final ok = await widget.controller.signIn(
      baseUrl: _urlCtrl.text,
      username: _userCtrl.text,
      password: _passCtrl.text,
      deviceName: _selectedDevice?.friendlyName,
      mac: _selectedDevice?.mac,
    );
    if (ok && mounted) {
      _passCtrl.clear();
    }
  }

  void _selectDevice(DiscoveredDevice device) {
    setState(() {
      _selectedDevice = device;
      _urlCtrl.text = device.baseUrl;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ctrl = widget.controller;

    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // Header
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'RYVO',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 3.0,
                                color: c.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Connect to your room controller',
                              style: TextStyle(fontSize: 12.5, color: c.ink3),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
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
                      const SizedBox(width: 8),
                      RyvoToolButton(
                        tooltip: 'Toggle light or dark mode',
                        onPressed: () => ctrl.cycleTheme(context),
                        child: Icon(
                          isDark
                              ? Icons.wb_sunny_outlined
                              : Icons.dark_mode_outlined,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Nearby Ryvo boards (mDNS / NSD)
                  Container(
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
                                'NEARBY RYVO BOARDS',
                                style: RyvoTheme.monoBase.copyWith(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.8,
                                  color: c.ink2,
                                ),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: ctrl.startDiscovery,
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                foregroundColor: c.accent,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                              ),
                              icon: Icon(
                                ctrl.scanning ? Icons.radar : Icons.refresh,
                                size: 14,
                              ),
                              label: Text(
                                ctrl.scanning ? 'Scanning…' : 'Scan',
                                style: RyvoTheme.monoBase.copyWith(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (ctrl.discovered.isEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: c.bg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: c.line),
                            ),
                            child: Text(
                              ctrl.discoveryError ??
                                  (ctrl.scanning
                                      ? 'Looking for Ryvo boards on your Wi-Fi… You can also enter the address below.'
                                      : 'No Ryvo boards found automatically. Enter the IP address below.'),
                              style: TextStyle(fontSize: 12, color: c.ink3),
                            ),
                          )
                        else
                          ...ctrl.discovered.map((device) {
                            final selected =
                                _selectedDevice?.serviceName ==
                                    device.serviceName ||
                                _urlCtrl.text.trim() == device.baseUrl;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 7),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => _selectDevice(device),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selected ? c.accentSoft : c.tile,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: selected ? c.accent : c.line,
                                      width: selected ? 1.5 : 1,
                                    ),
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: <Widget>[
                                            Text(
                                              device.friendlyName,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                color: c.ink,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              device.subtitle,
                                              style: RyvoTheme.monoBase.copyWith(
                                                fontSize: 11,
                                                color: c.ink2,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (selected)
                                        Text(
                                          'SELECTED',
                                          style: RyvoTheme.monoBase.copyWith(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: c.accent,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }),
                        const SizedBox(height: 6),
                        Text(
                          'Or enter a manual IP (e.g. 192.168.0.225) or setup '
                          'hotspot ${RyvoConstants.fallbackApIp}.',
                          style: TextStyle(fontSize: 11.5, color: c.ink3),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Manual address + credentials form
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: c.plate,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: c.line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _FieldLabel('Device Address'),
                        const SizedBox(height: 5),
                        TextField(
                          controller: _urlCtrl,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.next,
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 13,
                            color: c.ink,
                          ),
                          decoration: const InputDecoration(
                            hintText: 'http://ryvo-room1.local',
                          ),
                          onChanged: (_) {
                            if (_selectedDevice != null) {
                              setState(() => _selectedDevice = null);
                            }
                          },
                        ),
                        const SizedBox(height: 11),
                        _FieldLabel('Username'),
                        const SizedBox(height: 5),
                        TextField(
                          controller: _userCtrl,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.next,
                          style: TextStyle(fontSize: 14, color: c.ink),
                          decoration: const InputDecoration(hintText: 'ryvo'),
                        ),
                        const SizedBox(height: 11),
                        _FieldLabel('Password'),
                        const SizedBox(height: 5),
                        TextField(
                          controller: _passCtrl,
                          obscureText: _obscurePassword,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.done,
                          style: TextStyle(fontSize: 14, color: c.ink),
                          onSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            hintText: 'Ryvo web password',
                            suffixIcon: TextButton(
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                              child: Text(
                                _obscurePassword ? 'SHOW' : 'HIDE',
                                style: RyvoTheme.monoBase.copyWith(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: c.ink3,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (ctrl.authError != null) ...<Widget>[
                          const SizedBox(height: 11),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: c.dangerSoft,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: c.dangerLine),
                            ),
                            child: Text(
                              ctrl.authError!,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: c.danger,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        SizedBox(
                          height: 46,
                          child: FilledButton(
                            onPressed: ctrl.signingIn ? null : _submit,
                            style: FilledButton.styleFrom(
                              backgroundColor: c.accent,
                              foregroundColor: c.accentInk,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: ctrl.signingIn
                                ? SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: c.accentInk,
                                    ),
                                  )
                                : Text(
                                    'SIGN IN & VERIFY',
                                    style: RyvoTheme.monoBase.copyWith(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.9,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  const RyvoHttpRiskNotice(text: RyvoConstants.localHttpRiskNote),
                  const SizedBox(height: 12),

                  OutlinedButton.icon(
                    onPressed: ctrl.signingIn
                        ? null
                        : () {
                            Navigator.of(context).push<bool>(
                              MaterialPageRoute<bool>(
                                builder: (_) => SetupWizardScreen(
                                  session: ctrl,
                                ),
                              ),
                            );
                          },
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      foregroundColor: c.ink,
                      side: BorderSide(color: c.lineStrong),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.add_circle_outline, size: 17),
                    label: Text(
                      'ADD DEVICE (FIRST-TIME SETUP)',
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  Text(
                    'First-time board setup uses each board\'s unique hotspot '
                    'password (never an open network).',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11.5, color: c.ink3),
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
