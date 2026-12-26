import 'package:flutter/services.dart';
import 'package:ryvo/june/ryvo_voice.dart';

/// Native Android `TextToSpeech` backend via MethodChannel (zero plugins, zero permissions).
class AndroidTtsBackend implements RyvoTtsBackend {
  AndroidTtsBackend({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName);

  static const String _channelName = 'com.iamaritrasaha.ryvo/tts';
  final MethodChannel _channel;

  @override
  Future<List<VoiceInfo>> getVoices() async {
    try {
      final raw = await _channel.invokeListMethod<dynamic>('getVoices');
      if (raw == null) return const <VoiceInfo>[];
      final out = <VoiceInfo>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final id = '${item['voiceId'] ?? ''}';
        final name = '${item['name'] ?? ''}';
        final locale = '${item['locale'] ?? ''}';
        if (id.isEmpty || locale.isEmpty) continue;
        out.add(
          VoiceInfo(
            voiceId: id,
            name: name.isNotEmpty ? name : id,
            locale: locale,
            localService: item['localService'] != false,
          ),
        );
      }
      return out;
    } on MissingPluginException {
      return const <VoiceInfo>[];
    } on PlatformException {
      return const <VoiceInfo>[];
    }
  }

  @override
  Future<bool> speak({
    required String text,
    required String locale,
    required double rate,
    required double pitch,
    VoiceInfo? voice,
  }) async {
    try {
      final res = await _channel.invokeMethod<bool>(
        'speak',
        <String, dynamic>{
          'text': text,
          'locale': locale,
          'rate': rate,
          'pitch': pitch,
          'voiceId': voice?.voiceId ?? '',
        },
      );
      return res == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }
}

/// Native Android `RecognizerIntent.ACTION_RECOGNIZE_SPEECH` wrapper.
/// Delegates to the system speech dialog — works on plain LAN HTTP and needs
/// NO `RECORD_AUDIO` permission in the app manifest.
class AndroidSttBackend implements RyvoSttBackend {
  AndroidSttBackend({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName);

  static const String _channelName = 'com.iamaritrasaha.ryvo/stt';
  final MethodChannel _channel;

  @override
  Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<String?> listen({
    String? localeId,
    void Function(String partial)? onPartial,
  }) async {
    try {
      return await _channel.invokeMethod<String>(
        'listen',
        <String, dynamic>{'locale': localeId ?? 'en-IN'},
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<void> cancel() async {}
}
