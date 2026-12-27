import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';
import 'package:ryvo/ui/widgets/ryvo_chrome.dart';

/// Requests CAMERA permission ONLY when opened and scans a `ryvo://pair?...` QR.
/// Matches Ryvo's Light & Dark Room Plate theme and falls back cleanly to
/// manual code entry when camera permission is denied.
class QrScanScreen extends StatefulWidget {
  const QrScanScreen({super.key, this.crypto, this.onToggleTheme});

  final RyvoCryptoBackend? crypto;
  final VoidCallback? onToggleTheme;

  @override
  State<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<QrScanScreen> {
  late final RyvoCryptoBackend _crypto;
  MobileScannerController? _scanner;
  bool _checking = true;
  bool _granted = false;
  bool _handled = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _crypto = widget.crypto ?? MethodChannelRyvoCrypto();
    _requestPermission();
  }

  Future<void> _requestPermission() async {
    final ok = await _crypto.requestCameraPermission();
    if (!mounted) return;
    if (ok) {
      _scanner = MobileScannerController(
        detectionSpeed: DetectionSpeed.noDuplicates,
        formats: const <BarcodeFormat>[BarcodeFormat.qrCode],
      );
    }
    setState(() {
      _checking = false;
      _granted = ok;
    });
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw == null || raw.isEmpty) continue;
      final parsed = PairingQrPayload.tryParse(raw);
      if (parsed != null) {
        _handled = true;
        Navigator.of(context).pop(parsed);
        return;
      }
      setState(() => _error = 'Not a Ryvo pairing QR code. Try another code.');
    }
  }

  @override
  void dispose() {
    _scanner?.dispose();
    super.dispose();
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
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      RyvoToolButton(
                        tooltip: 'Back',
                        onPressed: () => Navigator.of(context).pop(null),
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
                              'Scan pairing QR',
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
                      if (widget.onToggleTheme != null) ...<Widget>[
                        const SizedBox(width: 8),
                        RyvoToolButton(
                          tooltip: 'Toggle light or dark mode',
                          onPressed: widget.onToggleTheme,
                          child: Icon(
                            isDark
                                ? Icons.wb_sunny_outlined
                                : Icons.dark_mode_outlined,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_checking)
                    Container(
                      padding: const EdgeInsets.all(36),
                      decoration: BoxDecoration(
                        color: c.plate,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.line),
                      ),
                      child: Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: c.accent,
                        ),
                      ),
                    )
                  else if (!_granted)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: c.plate,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Center(
                            child: Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: c.bgSubtle,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: c.line),
                              ),
                              child: Icon(
                                Icons.camera_alt_outlined,
                                size: 26,
                                color: c.ink2,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Camera permission denied',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Ryvo uses the camera only to scan pairing QR codes. '
                            'You can type the setup code instead.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: c.ink3,
                            ),
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            height: 46,
                            child: FilledButton(
                              onPressed: () => Navigator.of(context).pop(null),
                              style: FilledButton.styleFrom(
                                backgroundColor: c.accent,
                                foregroundColor: c.accentInk,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              child: Text(
                                'TYPE THE CODE INSTEAD',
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
                    )
                  else
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: c.plate,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(11),
                            child: SizedBox(
                              height: 360,
                              child: Stack(
                                fit: StackFit.expand,
                                children: <Widget>[
                                  MobileScanner(
                                    controller: _scanner,
                                    onDetect: _onDetect,
                                  ),
                                  IgnorePointer(
                                    child: Center(
                                      child: SizedBox(
                                        width: 204,
                                        height: 204,
                                        child: CustomPaint(
                                          painter: _ReticlePainter(c.accent),
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (_error != null)
                                    Positioned(
                                      left: 12,
                                      right: 12,
                                      bottom: 12,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 11,
                                          vertical: 9,
                                        ),
                                        decoration: BoxDecoration(
                                          color: c.dangerSoft,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            color: c.dangerLine,
                                          ),
                                        ),
                                        child: Text(
                                          _error!,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: c.danger,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Align the QR inside the frame. Camera is used only '
                            'to scan your Ryvo pairing code.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, color: c.ink3),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 42,
                            child: OutlinedButton(
                              onPressed: () => Navigator.of(context).pop(null),
                              style: OutlinedButton.styleFrom(
                                backgroundColor: c.tile,
                                foregroundColor: c.ink,
                                side: BorderSide(color: c.lineStrong),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              child: Text(
                                'TYPE THE CODE INSTEAD',
                                style: RyvoTheme.monoBase.copyWith(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.7,
                                ),
                              ),
                            ),
                          ),
                        ],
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

class _ReticlePainter extends CustomPainter {
  const _ReticlePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const len = 28.0;
    final w = size.width;
    final h = size.height;

    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(0, len)
        ..lineTo(0, 6)
        ..quadraticBezierTo(0, 0, 6, 0)
        ..lineTo(len, 0),
      p,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(w - len, 0)
        ..lineTo(w - 6, 0)
        ..quadraticBezierTo(w, 0, w, 6)
        ..lineTo(w, len),
      p,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(0, h - len)
        ..lineTo(0, h - 6)
        ..quadraticBezierTo(0, h, 6, h)
        ..lineTo(len, h),
      p,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(w - len, h)
        ..lineTo(w - 6, h)
        ..quadraticBezierTo(w, h, w, h - 6)
        ..lineTo(w, h - len),
      p,
    );
  }

  @override
  bool shouldRepaint(covariant _ReticlePainter oldDelegate) =>
      oldDelegate.color != color;
}
