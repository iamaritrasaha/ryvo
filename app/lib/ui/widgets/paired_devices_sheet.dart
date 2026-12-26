import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';

/// Offline QR code widget rendered with the pure-Dart `qr` package.
class RyvoQrView extends StatelessWidget {
  const RyvoQrView({super.key, required this.data, this.size = 200});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final qrCode = QrCode(
      payload: QrPayload.fromString(data),
      errorCorrectLevel: QrErrorCorrectLevel.medium,
    );
    final image = QrImage(qrCode);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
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
    final paint = Paint()..color = Colors.black;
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

/// Manages paired phones (up to 4), opens one-time 120 s LAN pairing window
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
    final res = await widget.client.openSecondPhoneWindow();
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke phone?'),
        content: Text(
          'Remove "${dev.label}" (Slot ${dev.keyId})? Its active sessions and '
          'live stream will stop immediately.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Revoke'),
          ),
        ],
      ),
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
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'PAIRED PHONES (${_devices.length}/4)',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                      color: c.ink2,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close, color: c.ink2),
                ),
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  _error!,
                  style: TextStyle(fontSize: 12.5, color: c.danger),
                ),
              ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...<Widget>[
              for (final d in _devices)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.smartphone_outlined,
                    color: d.keyId == widget.currentKeyId ? c.accent : c.ink2,
                  ),
                  title: Text(
                    d.label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: c.ink,
                    ),
                  ),
                  subtitle: Text(
                    d.keyId == widget.currentKeyId
                        ? 'Slot ${d.keyId} · This phone'
                        : 'Slot ${d.keyId}',
                    style: RyvoTheme.monoBase.copyWith(
                      fontSize: 11,
                      color: c.ink3,
                    ),
                  ),
                  trailing: d.keyId == widget.currentKeyId
                      ? null
                      : TextButton(
                          onPressed: () => _revoke(d),
                          child: Text(
                            'Revoke',
                            style: TextStyle(color: c.danger),
                          ),
                        ),
                ),
              const SizedBox(height: 12),
              if (qrPayload != null) ...<Widget>[
                Center(child: RyvoQrView(data: qrPayload, size: 190)),
                const SizedBox(height: 10),
                Text(
                  PairingQrPayload.formatCodeGrouped(_window!.token),
                  textAlign: TextAlign.center,
                  style: RyvoTheme.monoBase.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'One-time code expires in ${_remainingS}s. Scan or type on '
                  'the second phone.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: c.ink3),
                ),
              ] else
                FilledButton.icon(
                  onPressed: _devices.length >= 4 ? null : _openWindow,
                  style: FilledButton.styleFrom(
                    backgroundColor: c.accent,
                    foregroundColor: c.accentInk,
                  ),
                  icon: const Icon(Icons.qr_code_2),
                  label: const Text('Add another phone (120 s window)'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
