import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

/// Offline QR code widget rendered with the pure-Dart `qr` package.
class RyvoQrView extends StatelessWidget {
  const RyvoQrView({super.key, required this.data, this.size = 190});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final qrCode = QrCode(
      payload: QrPayload.fromString(data),
      errorCorrectLevel: QrErrorCorrectLevel.medium,
    );
    final image = QrImage(qrCode);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.line),
      ),
      child: CustomPaint(
        size: Size.square(size),
        painter: _QrPainter(image),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.image);
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    final cell = size.width / count;
    final paint = Paint()..color = const Color(0xFF1A1816);
    for (var r = 0; r < count; r++) {
      for (var c = 0; c < count; c++) {
        if (image.isDark(r, c)) {
          canvas.drawRect(
            Rect.fromLTWH(c * cell, r * cell, cell + 0.25, cell + 0.25),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) => false;
}

/// Manages paired phones (up to 4), opens a one-time 120 s LAN pairing window
/// with QR + grouped typed code, and allows revoking any other phone instantly.
class PairedDevicesSheet extends StatefulWidget {
  const PairedDevicesSheet({
    super.key,
    required this.client,
    required this.currentKeyId,
    required this.boardHost,
  });

  final RyvoPairedClient client;
  final int currentKeyId;
  final String boardHost;

  @override
  State<PairedDevicesSheet> createState() => _PairedDevicesSheetState();
}

class _PairedDevicesSheetState extends State<PairedDevicesSheet> {
  List<PairedDeviceInfo> _devices = const <PairedDeviceInfo>[];
  bool _loading = true;
  String? _error;
  OpenLanWindowResult? _window;
  int _remainingS = 0;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.client.listPairedDevices();
      if (mounted) {
        setState(() {
          _devices = list;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _openWindow() async {
    setState(() => _error = null);
    final OpenLanWindowResult res;
    try {
      res = await widget.client.openSecondPhoneWindow();
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not open pairing window: $e');
      }
      return;
    }
    if (!mounted) return;
    if (!res.ok) {
      setState(() => _error = res.error ?? 'Could not open pairing window.');
      return;
    }
    _tick?.cancel();
    setState(() {
      _window = res;
      _remainingS = res.expiresInS;
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_remainingS <= 1) {
        t.cancel();
        setState(() {
          _window = null;
          _remainingS = 0;
        });
      } else {
        setState(() => _remainingS--);
      }
    });
  }

  Future<void> _revoke(PairedDeviceInfo dev) async {
    final c = RyvoColors.of(context);
    final confirmed = await showRyvoDialog<bool>(
      context: context,
      eyebrow: 'Paired Phones',
      title: 'Revoke phone?',
      content: Text(
        'Remove "${dev.label}" (Slot ${dev.keyId})? Its active connection '
        'will stop immediately.',
        style: TextStyle(color: c.ink2, fontSize: 13, height: 1.45),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text('Cancel', style: TextStyle(color: c.ink2)),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: c.danger,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Revoke'),
        ),
      ],
    );
    if (confirmed != true) return;
    try {
      await widget.client.revokePairedDevice(dev.keyId);
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final host = widget.boardHost.replaceFirst(RegExp(r'^https?://'), '');
    final qrPayload = _window == null
        ? null
        : PairingQrPayload(
            mode: 'lan',
            boardId: _window!.boardId,
            host: host.isNotEmpty ? host : _window!.mdns,
            code: _window!.token,
          ).toUriString();

    return Container(
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(top: BorderSide(color: c.line)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Paired phones',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                      Text(
                        'Manage phones allowed to control this room',
                        style: TextStyle(fontSize: 12, color: c.ink3),
                      ),
                    ],
                  ),
                ),
                RyvoToolButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (_error != null) ...<Widget>[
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
                  _error!,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: c.danger,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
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
                          'PAIRED PHONES (${_devices.length}/4)',
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: c.ink2,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: c.okSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'ACTIVE',
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: c.ok,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_loading)
                    Padding(
                      padding: const EdgeInsets.all(18),
                      child: Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: c.accent,
                        ),
                      ),
                    )
                  else
                    for (var i = 0; i < _devices.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: c.tile,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: c.line),
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    _devices[i].label,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: c.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _devices[i].keyId == widget.currentKeyId
                                        ? 'Slot ${_devices[i].keyId} · This phone'
                                        : 'Slot ${_devices[i].keyId}',
                                    style: RyvoTheme.monoBase.copyWith(
                                      fontSize: 10.5,
                                      color: c.ink3,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (_devices[i].keyId != widget.currentKeyId)
                              InkWell(
                                borderRadius: BorderRadius.circular(7),
                                onTap: () => _revoke(_devices[i]),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: c.dangerSoft,
                                    borderRadius: BorderRadius.circular(7),
                                    border: Border.all(color: c.dangerLine),
                                  ),
                                  child: Text(
                                    'REVOKE',
                                    style: RyvoTheme.monoBase.copyWith(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: c.danger,
                                    ),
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
            const SizedBox(height: 12),
            AnimatedSwitcher(
              duration: RyvoMotion.of(context, RyvoMotion.standard),
              switchInCurve: RyvoMotion.emphasized,
              child: qrPayload != null
                  ? Container(
                      key: const ValueKey<String>('qr-open'),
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
                                  'ADD ANOTHER PHONE',
                                  style: RyvoTheme.monoBase.copyWith(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.8,
                                    color: c.ink2,
                                  ),
                                ),
                              ),
                              RyvoAnimatedValue(
                                valueKey: _remainingS,
                                child: Text(
                                  '${_remainingS}s LEFT',
                                  style: RyvoTheme.monoBase.copyWith(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: c.warn,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Center(
                            child: RyvoQrView(data: qrPayload, size: 170),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            PairingQrPayload.formatCodeGrouped(_window!.token),
                            textAlign: TextAlign.center,
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                              color: c.ink,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            'Scan this QR or type the code on the second phone '
                            'before the timer ends. Single-use only.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 11.5, color: c.ink3),
                          ),
                        ],
                      ),
                    )
                  : Container(
                      key: const ValueKey<String>('qr-btn'),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: c.plate,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.line),
                      ),
                      child: SizedBox(
                        height: 46,
                        child: RyvoPressScale(
                          enabled: !_loading && _devices.length < 4,
                          child: FilledButton(
                            onPressed: _loading || _devices.length >= 4
                                ? null
                                : _openWindow,
                            style: FilledButton.styleFrom(
                              backgroundColor: c.accent,
                              foregroundColor: c.accentInk,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Text(
                              'ADD ANOTHER PHONE',
                              style: RyvoTheme.monoBase.copyWith(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.9,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
