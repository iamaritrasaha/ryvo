import 'dart:async';

import 'package:flutter/services.dart';
import 'package:ryvo/data/ryvo_device.dart';

/// Contract for discovering local Ryvo boards (injectable for tests).
abstract class RyvoDiscoveryService {
  Stream<List<DiscoveredDevice>> get devicesStream;
  Stream<String> get errorsStream;
  Future<void> start();
  Future<void> stop();
  void dispose();
}

/// Native Android NSD (mDNS) discovery via `MainActivity` MethodChannel.
class AndroidNsdDiscovery implements RyvoDiscoveryService {
  AndroidNsdDiscovery({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName) {
    _channel.setMethodCallHandler(_handleCall);
  }

  static const String _channelName = 'com.iamaritrasaha.ryvo/discovery';

  final MethodChannel _channel;
  final DiscoveredDeviceRegistry _registry = DiscoveredDeviceRegistry();
  final StreamController<List<DiscoveredDevice>> _devicesCtrl =
      StreamController<List<DiscoveredDevice>>.broadcast();
  final StreamController<String> _errorsCtrl =
      StreamController<String>.broadcast();
  bool _disposed = false;

  @override
  Stream<List<DiscoveredDevice>> get devicesStream => _devicesCtrl.stream;

  @override
  Stream<String> get errorsStream => _errorsCtrl.stream;

  @override
  Future<void> start() async {
    if (_disposed) return;
    _registry.clear();
    _emitDevices();
    try {
      await _channel.invokeMethod<void>('startDiscovery');
    } on MissingPluginException {
      _emitError('Auto-discovery is unavailable on this platform. Enter the IP manually.');
    } on PlatformException catch (e) {
      _emitError(e.message ?? 'Could not scan the local network.');
    }
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    try {
      await _channel.invokeMethod<void>('stopDiscovery');
    } catch (_) {
      // Stopping discovery is best-effort on teardown.
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(
      _channel.invokeMethod<void>('stopDiscovery').catchError((_) {}),
    );
    _channel.setMethodCallHandler(null);
    unawaited(_devicesCtrl.close());
    unawaited(_errorsCtrl.close());
  }

  Future<void> _handleCall(MethodCall call) async {
    if (_disposed) return;
    final args = call.arguments;
    switch (call.method) {
      case 'onServiceFound':
        if (args is Map) {
          final txtRaw = args['txt'];
          final txt = <String, String>{};
          if (txtRaw is Map) {
            for (final entry in txtRaw.entries) {
              if (entry.key is String && entry.value is String) {
                txt[entry.key as String] = entry.value as String;
              }
            }
          }
          final changed = _registry.upsert(
            serviceName: '${args['serviceName'] ?? ''}',
            serviceType: '${args['serviceType'] ?? ''}',
            ip: args['ip'] as String?,
            port: (args['port'] as num?)?.toInt() ?? 80,
            txt: txt,
          );
          if (changed) _emitDevices();
        }
      case 'onServiceLost':
        if (args is Map) {
          final changed = _registry.remove(
            '${args['serviceName'] ?? ''}',
            '${args['serviceType'] ?? ''}',
          );
          if (changed) _emitDevices();
        }
      case 'onDiscoveryError':
        if (args is String && args.isNotEmpty) {
          _emitError(args);
        }
    }
  }

  void _emitDevices() {
    if (!_disposed && !_devicesCtrl.isClosed) {
      _devicesCtrl.add(_registry.devices);
    }
  }

  void _emitError(String message) {
    if (!_disposed && !_errorsCtrl.isClosed) {
      _errorsCtrl.add(message);
    }
  }
}
