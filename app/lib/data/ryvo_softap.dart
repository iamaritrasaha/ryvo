import 'package:flutter/services.dart';

class SoftApResult {
  const SoftApResult({required this.ok, this.reason = '', this.message = ''});

  final bool ok;
  final String reason; // '' | unsupported | denied | timeout | lost | error
  final String message;
}

/// Abstract bridge for joining/releasing a Ryvo board's setup SoftAP hotspot.
/// On Android 10+ (API 29+), uses `WifiNetworkSpecifier` + process binding so
/// the phone keeps no persistent hotspot entry and returns to home Wi-Fi cleanly
/// the instant `disconnectSoftAp()` is called.
abstract class SoftApConnector {
  Future<SoftApResult> connect({
    required String ssid,
    required String password,
  });

  Future<void> disconnect();
}

class MethodChannelSoftApConnector implements SoftApConnector {
  MethodChannelSoftApConnector({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName);

  static const String _channelName = 'com.iamaritrasaha.ryvo/wifi_ap';
  final MethodChannel _channel;

  @override
  Future<SoftApResult> connect({
    required String ssid,
    required String password,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'connectSoftAp',
        <String, dynamic>{'ssid': ssid, 'password': password},
      );
      final ok = res?['ok'] == true;
      final reason = '${res?['reason'] ?? ''}';
      final msg = '${res?['message'] ?? ''}';
      return SoftApResult(ok: ok, reason: reason, message: msg);
    } on MissingPluginException {
      return const SoftApResult(
        ok: false,
        reason: 'unsupported',
        message: 'Automatic hotspot joining is unavailable on this device.',
      );
    } on PlatformException catch (e) {
      return SoftApResult(
        ok: false,
        reason: e.code,
        message: e.message ?? 'Could not join the board hotspot automatically.',
      );
    }
  }

  @override
  Future<void> disconnect() async {
    try {
      await _channel.invokeMethod<void>('disconnectSoftAp');
    } catch (_) {
      // Best-effort cleanup so home Wi-Fi reconnect always proceeds.
    }
  }
}
