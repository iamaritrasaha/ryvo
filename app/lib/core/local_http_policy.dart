import 'dart:convert';
import 'dart:io';

/// Thrown when code attempts a disallowed plain-HTTP or malformed request.
class InsecureUrlException implements Exception {
  const InsecureUrlException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Client-side enforcement of Ryvo's local-only plain-HTTP rule.
///
/// Android's network_security_config.xml restricts platform stacks to `*.local`
/// and `192.168.4.1`, and forbids cleartext to external cloud domains. Because
/// `dart:io`'s `HttpClient` ignores Android XML policy, every Dart request
/// passes through this guard:
///   - `http://` is permitted ONLY for local Ryvo hosts (`*.local`, RFC1918
///     private IPv4, link-local, loopback, or private/link-local IPv6).
///   - Every non-local host (Gemini, Open-Meteo, GitHub, etc.) MUST use HTTPS.
///   - HTTP Basic Auth headers are never generated for off-LAN plain HTTP.
abstract final class LocalHttpPolicy {
  static final RegExp _controlChars = RegExp(r'[\u0000-\u001F\u007F]');
  static final RegExp _localDomainLabel = RegExp(
    r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*\.local$',
  );

  /// Normalizes a user-entered device address (IP, `.local` hostname, or URL)
  /// into a clean origin (`scheme://host[:port]`) validated by this policy.
  static Uri normalizeDeviceBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const InsecureUrlException(
        'Enter your Ryvo address (e.g. ryvo-room1.local or 192.168.0.225).',
      );
    }
    if (_controlChars.hasMatch(trimmed)) {
      throw const InsecureUrlException('Address contains invalid characters.');
    }

    final withScheme = trimmed.contains('://') ? trimmed : 'http://$trimmed';
    final Uri uri;
    try {
      uri = Uri.parse(withScheme);
    } on FormatException {
      throw const InsecureUrlException('Enter a valid device address.');
    }

    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw const InsecureUrlException('Only http:// or https:// is allowed.');
    }
    if (uri.host.isEmpty) {
      throw const InsecureUrlException('Enter a valid device hostname or IP.');
    }
    if (uri.userInfo.isNotEmpty) {
      throw const InsecureUrlException(
        'Do not put username or password inside the address.',
      );
    }
    if ((uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const InsecureUrlException(
        'Enter just the Ryvo host or IP without a path or query.',
      );
    }
    if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
      throw const InsecureUrlException('Port must be between 1 and 65535.');
    }

    validateDeviceUri(uri);

    final normalizedHost = uri.host.toLowerCase();
    final isDefaultPort =
        !uri.hasPort ||
        (uri.scheme == 'http' && uri.port == 80) ||
        (uri.scheme == 'https' && uri.port == 443);

    return Uri(
      scheme: uri.scheme,
      host: normalizedHost,
      port: isDefaultPort ? null : uri.port,
    );
  }

  /// Ensures a URI targeting a Ryvo node uses HTTPS or a permitted local host.
  static void validateDeviceUri(Uri uri) {
    if (uri.scheme == 'https' && uri.host.isNotEmpty) return;
    if (uri.scheme == 'http' && isLocalHost(uri.host)) return;
    throw const InsecureUrlException(
      'Plain HTTP is allowed only for local Ryvo addresses (.local or private '
      'LAN IPs like 192.168.x.x). Use https:// for external hosts.',
    );
  }

  /// Ensures external service calls (Gemini, Open-Meteo, GitHub) use HTTPS only.
  static void validateCloudHttpsUri(Uri uri) {
    if (uri.scheme != 'https' || uri.host.isEmpty) {
      throw const InsecureUrlException(
        'External service requests must use HTTPS.',
      );
    }
  }

  /// Builds an HTTP Basic Auth header only for local HTTP or HTTPS targets.
  static String buildBasicAuthHeader({
    required Uri targetUri,
    required String username,
    required String password,
  }) {
    validateDeviceUri(targetUri);
    final raw = '$username:$password';
    return 'Basic ${base64Encode(utf8.encode(raw))}';
  }

  /// True for `localhost`, valid `*.local` names, RFC1918 IPv4, link-local,
  /// loopback, and private/link-local IPv6 addresses.
  static bool isLocalHost(String rawHost) {
    var host = rawHost.trim().toLowerCase();
    if (host.isEmpty) return false;
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    // Strip IPv6 zone ID (e.g. fe80::1%wlan0) if present.
    final zoneIdx = host.indexOf('%');
    if (zoneIdx >= 0) {
      host = host.substring(0, zoneIdx);
    }

    if (host == 'localhost') return true;
    if (_localDomainLabel.hasMatch(host)) return true;

    final parsed = InternetAddress.tryParse(host);
    if (parsed == null) return false;

    final bytes = parsed.rawAddress;
    if (parsed.type == InternetAddressType.IPv4 && bytes.length == 4) {
      final a = bytes[0];
      final b = bytes[1];
      if (a == 10) return true; // 10.0.0.0/8
      if (a == 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12
      if (a == 192 && b == 168) return true; // 192.168.0.0/16
      if (a == 127) return true; // 127.0.0.0/8
      if (a == 169 && b == 254) return true; // 169.254.0.0/16 (link-local)
      return false;
    }

    if (parsed.type == InternetAddressType.IPv6 && bytes.length == 16) {
      // ::1 loopback
      final isLoopback =
          bytes.take(15).every((v) => v == 0) && bytes[15] == 1;
      if (isLoopback) return true;
      // fc00::/7 unique local
      if ((bytes[0] & 0xFE) == 0xFC) return true;
      // fe80::/10 link-local
      if (bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80) return true;
      // ::ffff:a.b.c.d IPv4-mapped IPv6
      final isV4Mapped =
          bytes.take(10).every((v) => v == 0) &&
          bytes[10] == 0xFF &&
          bytes[11] == 0xFF;
      if (isV4Mapped) {
        final a = bytes[12];
        final b = bytes[13];
        return a == 10 ||
            (a == 172 && b >= 16 && b <= 31) ||
            (a == 192 && b == 168) ||
            a == 127 ||
            (a == 169 && b == 254);
      }
      return false;
    }

    return false;
  }

  /// True for hosts explicitly allowlisted in Android's network_security_config.xml.
  static bool isXmlCleartextHost(String rawHost) {
    final host = rawHost.trim().toLowerCase();
    return host == '192.168.4.1' || _localDomainLabel.hasMatch(host);
  }
}
