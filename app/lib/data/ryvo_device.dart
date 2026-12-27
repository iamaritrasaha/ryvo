import 'package:ryvo/core/local_http_policy.dart';
import 'package:ryvo/core/ryvo_constants.dart';

/// Represents a Ryvo board discovered via Android NSD (mDNS).
class DiscoveredDevice {
  const DiscoveredDevice({
    required this.serviceName,
    required this.ip,
    required this.httpPort,
    required this.friendlyName,
    this.projectName = '',
    this.projectVersion = '',
    this.mac = '',
    this.board = '',
    this.hasEsphomeTxt = false,
  });

  final String serviceName;
  final String ip;
  final int httpPort;
  final String friendlyName;
  final String projectName;
  final String projectVersion;
  final String mac;
  final String board;
  final bool hasEsphomeTxt;

  /// Canonical `.local` hostname built from the mDNS service instance name.
  String get localHostname => '${serviceName.toLowerCase()}.local';

  /// Base URL using the resolved IP (preferred when Android DNS skips `.local`).
  String get baseUrl {
    final host = ip.isNotEmpty ? ip : localHostname;
    final formattedHost = host.contains(':') && !host.startsWith('[')
        ? '[$host]'
        : host;
    final portSuffix = httpPort == 80 ? '' : ':$httpPort';
    return 'http://$formattedHost$portSuffix';
  }

  /// Display subtitle showing hostname, version, or IP cleanly.
  String get subtitle {
    final parts = <String>[
      if (ip.isNotEmpty) ip else localHostname,
      if (projectVersion.isNotEmpty) 'v$projectVersion',
      if (httpPort != 80) ':$httpPort',
    ];
    return parts.join(' · ');
  }

  DiscoveredDevice copyWith({
    String? ip,
    int? httpPort,
    String? friendlyName,
    String? projectName,
    String? projectVersion,
    String? mac,
    String? board,
    bool? hasEsphomeTxt,
  }) {
    return DiscoveredDevice(
      serviceName: serviceName,
      ip: ip ?? this.ip,
      httpPort: httpPort ?? this.httpPort,
      friendlyName: friendlyName ?? this.friendlyName,
      projectName: projectName ?? this.projectName,
      projectVersion: projectVersion ?? this.projectVersion,
      mac: mac ?? this.mac,
      board: board ?? this.board,
      hasEsphomeTxt: hasEsphomeTxt ?? this.hasEsphomeTxt,
    );
  }
}

/// Maintains discovered `_ryvo._tcp.` paired-only Ryvo boards.
class DiscoveredDeviceRegistry {
  final Map<String, DiscoveredDevice> _devices = <String, DiscoveredDevice>{};
  final Map<String, Set<String>> _activeTypes = <String, Set<String>>{};

  static String _canonicalType(String serviceType) {
    final lower = serviceType.trim().toLowerCase();
    if (lower.contains('_ryvo._tcp')) return '_ryvo._tcp';
    return lower;
  }

  static bool isRyvoService({
    required String serviceName,
    required Map<String, String> txt,
  }) {
    final proto = (txt['proto'] ?? '').toLowerCase();
    if (proto.isNotEmpty && proto != 'ryvo-v1') return false;
    final project = (txt['project_name'] ?? '').toLowerCase();
    final friendly = (txt['friendly_name'] ?? '').toLowerCase();
    final name = serviceName.toLowerCase();
    return proto == 'ryvo-v1' ||
        project.startsWith('ryvo.') ||
        project == 'ryvo' ||
        friendly.contains('ryvo') ||
        name.startsWith('ryvo');
  }

  /// Processes a resolved NSD record. Only paired-capable `_ryvo._tcp.` boards
  /// are accepted; non-paired ESPHome and generic HTTP services are ignored.
  bool upsert({
    required String serviceName,
    required String serviceType,
    required String? ip,
    required int port,
    required Map<String, String> txt,
  }) {
    final cleanName = serviceName.trim();
    if (cleanName.isEmpty) return false;
    final key = cleanName.toLowerCase();
    final canon = _canonicalType(serviceType);
    if (canon != '_ryvo._tcp') return false;

    final cleanIp = (ip ?? '').trim();
    if (cleanIp.isNotEmpty && !LocalHttpPolicy.isLocalHost(cleanIp)) {
      return false;
    }
    if (!isRyvoService(serviceName: cleanName, txt: txt)) return false;

    final existing = _devices[key];
    final validPort = port > 0 && port <= 65535
        ? port
        : (existing?.httpPort ?? 80);
    final friendly = (txt['friendly_name'] ?? '').trim();
    _activeTypes.putIfAbsent(key, () => <String>{}).add(canon);
    _devices[key] = DiscoveredDevice(
      serviceName: cleanName,
      ip: cleanIp.isNotEmpty ? cleanIp : (existing?.ip ?? ''),
      httpPort: validPort,
      friendlyName: friendly.isNotEmpty
          ? friendly
          : (existing?.friendlyName ?? _prettyName(cleanName)),
      projectName: (txt['project_name'] ?? existing?.projectName ?? '').trim(),
      projectVersion:
          (txt['project_version'] ?? existing?.projectVersion ?? '').trim(),
      mac: (txt['mac'] ?? existing?.mac ?? '').trim(),
      board: (txt['board'] ?? existing?.board ?? '').trim(),
      hasEsphomeTxt: true,
    );
    return true;
  }

  /// Removes a lost service instance. Returns true if the visible list changed.
  bool remove(String serviceName, String serviceType) {
    final key = serviceName.trim().toLowerCase();
    final canon = _canonicalType(serviceType);
    if (canon != '_ryvo._tcp') return false;
    final types = _activeTypes[key];
    if (types != null) {
      types.remove(canon);
      if (types.isNotEmpty) return false;
      _activeTypes.remove(key);
    }
    return _devices.remove(key) != null;
  }

  void clear() {
    _devices.clear();
    _activeTypes.clear();
  }

  List<DiscoveredDevice> get devices {
    final list = _devices.values.toList()
      ..sort((a, b) => a.friendlyName.compareTo(b.friendlyName));
    return list;
  }

  static String _prettyName(String serviceName) {
    return serviceName
        .split(RegExp(r'[-_]+'))
        .where((s) => s.isNotEmpty)
        .map((s) => '${s[0].toUpperCase()}${s.substring(1)}')
        .join(' ');
  }
}

/// Verified identity and initial Relay 1 state returned after login.
class VerifiedNodeInfo {
  const VerifiedNodeInfo({
    required this.baseUrl,
    required this.deviceName,
    required this.relay1On,
    this.projectVersion,
    this.mdnsHostname,
    this.wifiSsid,
    this.wifiIp,
    this.mac,
  });

  final String baseUrl;
  final String deviceName;
  final bool relay1On;
  final String? projectVersion;
  final String? mdnsHostname;
  final String? wifiSsid;
  final String? wifiIp;
  final String? mac;

  String get roomTag {
    final stripped = deviceName.replaceFirst(RegExp(r'^Ryvo\s+', caseSensitive: false), '').trim();
    return stripped.isNotEmpty ? stripped : deviceName;
  }

  String get defaultFallbackHost => RyvoConstants.defaultHostname;
}
