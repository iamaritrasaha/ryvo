import 'package:flutter/services.dart';

/// Result of attempting to join a board's WPA2 setup hotspot.
enum HotspotJoinResult { joined, manualRequired, invalidCredentials, unavailable }

abstract class HotspotService {
  Future<HotspotJoinResult> joinHotspot({
    required String ssid,
    required String passphrase,
  });

  Future<void> leaveHotspot();
  Future<bool> openWifiSettings();
}

/// Android 10+ `WifiNetworkSpecifier` wrapper (no location permission needed).
class AndroidHotspotService implements HotspotService {
  AndroidHotspotService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName);

  static const String _channelName = 'com.iamaritrasaha.ryvo/wifi_setup';
  final MethodChannel _channel;

  @override
  Future<HotspotJoinResult> joinHotspot({
    required String ssid,
    required String passphrase,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'joinHotspot',
        <String, String>{
          'ssid': ssid.trim(),
          'passphrase': passphrase,
        },
      );
      if (res?['ok'] == true) return HotspotJoinResult.joined;
      return switch (res?['error']) {
        'manual_required' => HotspotJoinResult.manualRequired,
        'invalid_credentials' => HotspotJoinResult.invalidCredentials,
        _ => HotspotJoinResult.unavailable,
      };
    } on MissingPluginException {
      return HotspotJoinResult.manualRequired;
    } on PlatformException {
      return HotspotJoinResult.unavailable;
    }
  }

  @override
  Future<void> leaveHotspot() async {
    try {
      await _channel.invokeMethod<void>('leaveHotspot');
    } catch (_) {}
  }

  @override
  Future<bool> openWifiSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openWifiSettings') ?? false;
    } catch (_) {
      return false;
    }
  }
}
