import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_pairing_crypto.dart';

/// Requests CAMERA permission ONLY when opened and scans a `ryvo://pair?...` QR.
/// If denied, offers a clean button to return and enter the pairing code manually.
class QrScanScreen extends StatefulWidget {
  const QrScanScreen({super.key, this.crypto});

  final RyvoCryptoBackend? crypto;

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
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: const Text('Scan Pairing QR'),
        backgroundColor: c.bg,
        foregroundColor: c.ink,
      ),
      body: SafeArea(
        child: _checking
            ? const Center(child: CircularProgressIndicator())
            : !_granted
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Icon(Icons.camera_alt_outlined, size: 48, color: c.ink3),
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
                      'Ryvo uses the camera only to scan pairing QR codes. You '
                      'can enter the pairing code manually instead.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: c.ink3),
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(null),
                      style: FilledButton.styleFrom(
                        backgroundColor: c.accent,
                        foregroundColor: c.accentInk,
                      ),
                      child: const Text('Type code instead'),
                    ),
                  ],
                ),
              )
            : Stack(
                children: <Widget>[
                  MobileScanner(
                    controller: _scanner,
                    onDetect: _onDetect,
                  ),
                  if (_error != null)
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 24,
                      child: Material(
                        color: c.dangerSoft,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: c.danger,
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
