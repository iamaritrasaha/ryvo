import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_hotspot_service.dart';
import 'package:ryvo/data/ryvo_setup_client.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/state/ryvo_setup_controller.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';

/// Guided first-time setup wizard matching Ryvo's Light & Dark Room Plate theme.
class SetupWizardScreen extends StatefulWidget {
  const SetupWizardScreen({
    super.key,
    required this.session,
    this.setupClient,
    this.hotspot,
  });

  final RyvoSessionController session;
  final RyvoSetupClient? setupClient;
  final HotspotService? hotspot;

  @override
  State<SetupWizardScreen> createState() => _SetupWizardScreenState();
}

class _SetupWizardScreenState extends State<SetupWizardScreen> {
  late final RyvoSetupController _ctrl;
  late final TextEditingController _apSsidCtrl;
  late final TextEditingController _apPassCtrl;
  late final TextEditingController _wifiSsidCtrl;
  late final TextEditingController _wifiPassCtrl;
  late final TextEditingController _ownerUserCtrl;
  late final TextEditingController _ownerPassCtrl;
  late final TextEditingController _ownerConfirmCtrl;
  late final TextEditingController _manualIpCtrl;

  bool _obscureAp = true;
  bool _obscureWifi = true;
  bool _obscureOwner = true;
  bool _wifiHidden = false;
  bool _poppedDone = false;

  @override
  void initState() {
    super.initState();
    _ctrl = RyvoSetupController(
      session: widget.session,
      setupClient: widget.setupClient ?? RyvoSetupClient(),
      hotspot: widget.hotspot ?? AndroidHotspotService(),
    )..addListener(_onChanged);

    _apSsidCtrl = TextEditingController(text: RyvoConstants.fallbackApSsid);
    _apPassCtrl = TextEditingController();
    _wifiSsidCtrl = TextEditingController();
    _wifiPassCtrl = TextEditingController();
    _ownerUserCtrl = TextEditingController(text: 'ryvo');
    _ownerPassCtrl = TextEditingController();
    _ownerConfirmCtrl = TextEditingController();
    _manualIpCtrl = TextEditingController();
  }

  void _onChanged() {
    if (!mounted) return;
    if (_ctrl.step == SetupStep.done && !_ctrl.isWifiOnlyUpdate && !_poppedDone) {
      _poppedDone = true;
      _wifiPassCtrl.clear();
      _ownerPassCtrl.clear();
      _ownerConfirmCtrl.clear();
      Navigator.of(context).pop(true);
    }
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onChanged);
    _apPassCtrl.clear();
    _wifiPassCtrl.clear();
    _ownerPassCtrl.clear();
    _ownerConfirmCtrl.clear();
    _apSsidCtrl.dispose();
    _apPassCtrl.dispose();
    _wifiSsidCtrl.dispose();
    _wifiPassCtrl.dispose();
    _ownerUserCtrl.dispose();
    _ownerPassCtrl.dispose();
    _ownerConfirmCtrl.dispose();
    _manualIpCtrl.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return ListenableBuilder(
      listenable: _ctrl,
      builder: (context, _) {
        final stepIdx = switch (_ctrl.step) {
          SetupStep.hotspot => 0,
          SetupStep.wifi => 1,
          SetupStep.owner => 2,
          SetupStep.verifying || SetupStep.finding || SetupStep.done => 3,
        };
        return Scaffold(
          backgroundColor: c.bg,
          appBar: AppBar(
            backgroundColor: c.plate,
            foregroundColor: c.ink,
            elevation: 0,
            title: Text(
              'Add Ryvo Device',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Container(height: 1, color: c.line),
            ),
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _StepStrip(activeIndex: stepIdx),
                      const SizedBox(height: 14),
                      if (_ctrl.error != null) ...<Widget>[
                        Container(
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: c.dangerSoft,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: c.dangerLine),
                          ),
                          child: Text(
                            _ctrl.error!,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: c.danger,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      switch (_ctrl.step) {
                        SetupStep.hotspot => _buildHotspotStep(c),
                        SetupStep.wifi => _buildWifiStep(c),
                        SetupStep.owner => _buildOwnerStep(c),
                        SetupStep.verifying => _buildVerifyingStep(c),
                        SetupStep.finding || SetupStep.done =>
                          _buildFindingStep(c),
                      },
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHotspotStep(RyvoColors c) {
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            'Join the board setup hotspot',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'Every unprovisioned Ryvo board creates its own WPA2-protected '
            'hotspot (never an open network). Enter its hotspot password from '
            'your board sticker or USB serial log.',
            style: TextStyle(fontSize: 12.5, height: 1.4, color: c.ink2),
          ),
          const SizedBox(height: 14),
          _Label('Hotspot Name (SSID)'),
          const SizedBox(height: 4),
          TextField(
            controller: _apSsidCtrl,
            autocorrect: false,
            decoration: const InputDecoration(hintText: 'ryvo-room1-fallback'),
          ),
          const SizedBox(height: 10),
          _Label('Board Hotspot Password'),
          const SizedBox(height: 4),
          TextField(
            controller: _apPassCtrl,
            obscureText: _obscureAp,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              hintText: '16-character WPA2 password',
              suffixIcon: TextButton(
                onPressed: () => setState(() => _obscureAp = !_obscureAp),
                child: Text(
                  _obscureAp ? 'SHOW' : 'HIDE',
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 10.5,
                    color: c.ink3,
                  ),
                ),
              ),
            ),
          ),
          if (_ctrl.statusText.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              _ctrl.statusText,
              style: RyvoTheme.monoBase.copyWith(fontSize: 11, color: c.ink2),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            height: 46,
            child: FilledButton(
              onPressed: _ctrl.busy
                  ? null
                  : () => _ctrl.joinAndProbeHotspot(
                      ssid: _apSsidCtrl.text,
                      hotspotPassword: _apPassCtrl.text,
                    ),
              style: FilledButton.styleFrom(
                backgroundColor: c.accent,
                foregroundColor: c.accentInk,
              ),
              child: Text(_ctrl.busy ? 'JOINING…' : 'JOIN HOTSPOT'),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: _ctrl.busy
                      ? null
                      : () => _ctrl.hotspot.openWifiSettings(),
                  child: const Text('Wi-Fi Settings'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: _ctrl.busy
                      ? null
                      : () => _ctrl.joinAndProbeHotspot(
                          ssid: _apSsidCtrl.text,
                          hotspotPassword: _apPassCtrl.text,
                          skipNativeJoin: true,
                        ),
                  child: const Text('Already joined'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWifiStep(RyvoColors c) {
    final ps = _ctrl.portalStatus;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Choose home Wi-Fi',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _ctrl.scanning ? null : _ctrl.scanWifi,
                icon: const Icon(Icons.refresh, size: 14),
                label: Text(_ctrl.scanning ? 'Scanning…' : 'Scan'),
              ),
            ],
          ),
          if (ps != null && ps.friendlyName.isNotEmpty)
            Text(
              'Board: ${ps.friendlyName} (${ps.claimed ? 'already claimed' : 'unclaimed'})',
              style: RyvoTheme.monoBase.copyWith(fontSize: 11, color: c.ink3),
            ),
          const SizedBox(height: 10),
          if (_ctrl.networks.isNotEmpty) ...<Widget>[
            for (final net in _ctrl.networks) ...<Widget>[
              InkWell(
                borderRadius: BorderRadius.circular(9),
                onTap: () {
                  setState(() {
                    _wifiSsidCtrl.text = net.ssid;
                    _wifiHidden = false;
                  });
                  _ctrl.setWifiSelection(
                    ssid: net.ssid,
                    hidden: false,
                    locked: net.locked,
                  );
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: _wifiSsidCtrl.text.trim() == net.ssid
                        ? c.accentSoft
                        : c.tile,
                    borderRadius: BorderRadius.circular(9),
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
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                          ),
                        ),
                      ),
                      Text(
                        '${net.rssi != null ? '${net.rssi} dBm · ' : ''}'
                        '${net.locked ? 'Secured' : 'Open'}',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 10.5,
                          color: c.ink3,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
            ],
            if (_ctrl.hiddenCount > 0)
              Text(
                '${_ctrl.hiddenCount} hidden network(s) detected.',
                style: TextStyle(fontSize: 11.5, color: c.ink3),
              ),
            const SizedBox(height: 8),
          ],
          _Label('Network Name (SSID)'),
          const SizedBox(height: 4),
          TextField(
            controller: _wifiSsidCtrl,
            autocorrect: false,
            decoration: const InputDecoration(hintText: 'Home Wi-Fi name'),
            onChanged: (v) => _ctrl.setWifiSelection(
              ssid: v,
              hidden: _wifiHidden,
              locked: false,
            ),
          ),
          CheckboxListTile(
            value: _wifiHidden,
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              'Hidden network',
              style: TextStyle(fontSize: 13, color: c.ink2),
            ),
            onChanged: (v) {
              setState(() => _wifiHidden = v ?? false);
              _ctrl.setWifiSelection(
                ssid: _wifiSsidCtrl.text,
                hidden: _wifiHidden,
                locked: _ctrl.wifiSelectedLock,
              );
            },
          ),
          _Label('Wi-Fi Password'),
          const SizedBox(height: 4),
          TextField(
            controller: _wifiPassCtrl,
            obscureText: _obscureWifi,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              hintText: 'Password (blank for open)',
              suffixIcon: TextButton(
                onPressed: () => setState(() => _obscureWifi = !_obscureWifi),
                child: Text(
                  _obscureWifi ? 'SHOW' : 'HIDE',
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 10.5,
                    color: c.ink3,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 46,
            child: FilledButton(
              onPressed: () => _ctrl.submitWifiChoice(
                ssid: _wifiSsidCtrl.text,
                wifiPassword: _wifiPassCtrl.text,
                hidden: _wifiHidden,
              ),
              style: FilledButton.styleFrom(
                backgroundColor: c.accent,
                foregroundColor: c.accentInk,
              ),
              child: Text(
                _ctrl.isAlreadyClaimed
                    ? 'CONNECT TO WI-FI'
                    : 'NEXT: CREATE OWNER LOGIN',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOwnerStep(RyvoColors c) {
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            'Create owner login',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'No shared default password exists on this board. Your login is '
            'saved on the board only after "${_ctrl.wifiSsid}" verifies.',
            style: TextStyle(fontSize: 12.5, height: 1.4, color: c.ink2),
          ),
          const SizedBox(height: 12),
          _Label('Owner Username'),
          const SizedBox(height: 4),
          TextField(
            controller: _ownerUserCtrl,
            autocorrect: false,
            decoration: const InputDecoration(hintText: 'ryvo'),
          ),
          const SizedBox(height: 10),
          _Label('Owner Password (min 8 chars)'),
          const SizedBox(height: 4),
          TextField(
            controller: _ownerPassCtrl,
            obscureText: _obscureOwner,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              hintText: 'Choose a strong password',
              suffixIcon: TextButton(
                onPressed: () => setState(() => _obscureOwner = !_obscureOwner),
                child: Text(
                  _obscureOwner ? 'SHOW' : 'HIDE',
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 10.5,
                    color: c.ink3,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          _Label('Confirm Owner Password'),
          const SizedBox(height: 4),
          TextField(
            controller: _ownerConfirmCtrl,
            obscureText: _obscureOwner,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(hintText: 'Re-enter password'),
          ),
          const SizedBox(height: 12),
          const RyvoHttpRiskNotice(text: RyvoConstants.localHttpRiskNote),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: _ctrl.backToWifiStep,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 44),
                  ),
                  child: const Text('BACK'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: () => _ctrl.submitOwnerAndConnect(
                    ownerUsername: _ownerUserCtrl.text,
                    ownerPassword: _ownerPassCtrl.text,
                    confirmPassword: _ownerConfirmCtrl.text,
                  ),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    backgroundColor: c.accent,
                    foregroundColor: c.accentInk,
                  ),
                  child: const Text('CONNECT & CLAIM'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVerifyingStep(RyvoColors c) {
    return _Card(
      child: Column(
        children: <Widget>[
          const SizedBox(height: 10),
          CircularProgressIndicator(color: c.accent),
          const SizedBox(height: 14),
          Text(
            _ctrl.statusText.isNotEmpty
                ? _ctrl.statusText
                : 'Verifying Wi-Fi and claiming board…',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, color: c.ink),
          ),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: _ctrl.cancelConnect,
            child: const Text('CANCEL'),
          ),
        ],
      ),
    );
  }

  Widget _buildFindingStep(RyvoColors c) {
    if (_ctrl.step == SetupStep.done && _ctrl.isWifiOnlyUpdate) {
      return _Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Wi-Fi updated',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _ctrl.statusText,
              style: TextStyle(fontSize: 13, height: 1.4, color: c.ink2),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: () {
                _wifiPassCtrl.clear();
                Navigator.of(context).pop(false);
              },
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 44),
                backgroundColor: c.accent,
                foregroundColor: c.accentInk,
              ),
              child: const Text('BACK TO SIGN IN'),
            ),
          ],
        ),
      );
    }
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (!_ctrl.findingTimedOut) ...<Widget>[
            Center(child: CircularProgressIndicator(color: c.accent)),
            const SizedBox(height: 14),
            Text(
              _ctrl.statusText,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: c.ink),
            ),
          ] else ...<Widget>[
            Text(
              'Still looking for Ryvo',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _manualIpCtrl,
              decoration: const InputDecoration(
                labelText: 'Manual board IP (optional)',
                hintText: '192.168.0.225',
              ),
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: () => _ctrl.findAndSignIn(
                manualBaseUrl: _manualIpCtrl.text.trim(),
              ),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 44),
                backgroundColor: c.accent,
                foregroundColor: c.accentInk,
              ),
              child: const Text('RETRY SEARCH / SIGN IN'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _ctrl.backToHotspotStep,
              child: const Text('REJOIN HOTSPOT & RETRY WI-FI'),
            ),
          ],
        ],
      ),
    );
  }
}

class _StepStrip extends StatelessWidget {
  const _StepStrip({required this.activeIndex});

  final int activeIndex;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    const labels = <String>['1. Hotspot', '2. Wi-Fi', '3. Login', '4. Sign in'];
    return Row(
      children: <Widget>[
        for (var i = 0; i < labels.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 5),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 7),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: i == activeIndex ? c.accentSoft : c.bgSubtle,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: i == activeIndex ? c.accent : c.line,
                ),
              ),
              child: Text(
                labels[i],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: RyvoTheme.monoBase.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: i == activeIndex ? c.accent : c.ink3,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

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

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Text(
      text.toUpperCase(),
      style: RyvoTheme.monoBase.copyWith(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: c.ink2,
      ),
    );
  }
}
