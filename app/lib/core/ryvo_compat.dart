/// App-to-board protocol and semver compatibility checks.
abstract final class RyvoCompat {
  static const int supportedProtoVer = 1;
  static const String currentAppVer = '1.1.1';

  /// Parses strict `X.Y.Z` (optional leading `v`) into integer components.
  static (int, int, int)? parseSemver(String? raw) {
    if (raw == null) return null;
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    final m = RegExp(r'^(\d{1,6})\.(\d{1,6})\.(\d{1,6})$').firstMatch(s);
    if (m == null) return null;
    return (
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
    );
  }

  /// Returns >0 when `a > b`, 0 when equal, <0 when `a < b`, or null if invalid.
  static int? compareSemver(String? a, String? b) {
    final pa = parseSemver(a);
    final pb = parseSemver(b);
    if (pa == null || pb == null) return null;
    if (pa.$1 != pb.$1) return pa.$1.compareTo(pb.$1);
    if (pa.$2 != pb.$2) return pa.$2.compareTo(pb.$2);
    return pa.$3.compareTo(pb.$3);
  }

  /// True strictly when both parse as valid semver and `incoming > current`.
  static bool isNewerSemver(String? incoming, String? current) {
    final cmp = compareSemver(incoming, current);
    return cmp != null && cmp > 0;
  }

  /// Checks whether the connected board is compatible with this app version.
  /// Returns null when compatible (or when older pre-compat metadata is absent
  /// during migration); returns a user-facing error message when incompatible.
  static String? checkBoardCompat({
    int? protoVer,
    String? minAppVer,
    String? appVer,
  }) {
    if (protoVer != null && protoVer != supportedProtoVer) {
      return protoVer > supportedProtoVer
          ? 'This Ryvo board requires a newer version of the Ryvo app (protocol v$protoVer).'
          : 'This Ryvo board uses an older protocol (v$protoVer). Update its firmware first.';
    }
    if (minAppVer != null && minAppVer.trim().isNotEmpty) {
      final cmp = compareSemver(appVer ?? currentAppVer, minAppVer);
      if (cmp != null && cmp < 0) {
        return 'Update the Ryvo app to v$minAppVer or newer to control this board safely.';
      }
    }
    return null;
  }
}
