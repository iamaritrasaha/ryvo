import 'dart:convert';

import 'package:ryvo/core/ryvo_constants.dart';

/// Codec for Ryvo NVS Switch Names (pipe-delimited, 200-byte UTF-8 max) and
/// Hidden Switches bitmask (0..255). Mirrors firmware/web/src/ryvo_app/10_storage.js.
abstract final class SwitchConfigCodec {
  static String cleanSwitchName(String? raw, int index) {
    final cleaned = (raw ?? '').replaceAll('|', ' ').trim();
    if (cleaned.isEmpty) return RyvoConstants.defaultSwitchNames[index];
    if (cleaned.length <= RyvoConstants.switchNameMaxChars) return cleaned;
    return cleaned.substring(0, RyvoConstants.switchNameMaxChars).trim().isEmpty
        ? RyvoConstants.defaultSwitchNames[index]
        : cleaned.substring(0, RyvoConstants.switchNameMaxChars);
  }

  static List<String> parseNames(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return List<String>.of(RyvoConstants.defaultSwitchNames);
    }
    final parts = raw.split('|');
    return List<String>.generate(
      RyvoConstants.switchCount,
      (i) => cleanSwitchName(
        i < parts.length && parts[i].trim().isNotEmpty
            ? parts[i]
            : RyvoConstants.defaultSwitchNames[i],
        i,
      ),
    );
  }

  static String encodeNames(List<String> names) {
    return List<String>.generate(
      RyvoConstants.switchCount,
      (i) => cleanSwitchName(i < names.length ? names[i] : '', i),
    ).join('|');
  }

  static int utf8ByteLength(String value) => utf8.encode(value).length;

  /// Validates the ESPHome `max_length: 200` byte cap before sending.
  /// ESPHome silently drops oversized text values while returning HTTP 200.
  static String? validateNamesByteLength(String encoded) {
    if (utf8ByteLength(encoded) > RyvoConstants.switchNamesMaxBytes) {
      return 'Names are too long for Ryvo (200-byte limit; native-script names '
          'use up to 3 bytes per character). Shorten them.';
    }
    return null;
  }

  static List<bool> maskToHidden(num? mask) {
    final m = (mask != null && mask.isFinite) ? (mask.round() & 0xFF) : 0;
    return List<bool>.generate(
      RyvoConstants.switchCount,
      (i) => (m & (1 << i)) != 0,
    );
  }

  static int hiddenToMask(List<bool> hidden) {
    var m = 0;
    for (var i = 0; i < RyvoConstants.switchCount && i < hidden.length; i++) {
      if (hidden[i]) m |= (1 << i);
    }
    return m;
  }
}
