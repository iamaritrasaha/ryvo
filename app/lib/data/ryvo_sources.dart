import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/data/room_state.dart';
import 'package:ryvo/data/ryvo_prefs.dart';

/// Definition for each environmental parameter matching `ryvo_sources.js`.
class WeatherParamDef {
  const WeatherParamDef({
    required this.key,
    required this.label,
    required this.shortLabel,
    required this.unit,
    required this.decimals,
    required this.min,
    required this.max,
    required this.hasPhysical,
    required this.apiField,
    required this.expectedUnits,
    required this.defaultMode,
    required this.allowedModes,
  });

  final String key;
  final String label;
  final String shortLabel;
  final String unit;
  final int decimals;
  final double min;
  final double max;
  final bool hasPhysical;
  final String apiField;
  final List<String> expectedUnits;
  final String defaultMode;
  final List<String> allowedModes;
}

class GeoCoords {
  const GeoCoords({required this.lat, required this.lon});

  final double lat;
  final double lon;

  bool matches(GeoCoords other) =>
      (lat - other.lat).abs() < 0.001 && (lon - other.lon).abs() < 0.001;

  Map<String, double> toJson() => <String, double>{'lat': lat, 'lon': lon};
}

class WeatherEntry {
  const WeatherEntry({
    required this.value,
    required this.unit,
    required this.timestampMs,
    required this.fetchedAtMs,
  });

  final double value;
  final String unit;
  final int timestampMs;
  final int fetchedAtMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'value': value,
    'unit': unit,
    'timestamp': timestampMs,
    'fetchedAt': fetchedAtMs,
  };
}

class WeatherCacheBundle {
  const WeatherCacheBundle({
    required this.coords,
    required this.fetchedAtMs,
    required this.readings,
  });

  final GeoCoords coords;
  final int fetchedAtMs;
  final Map<String, WeatherEntry?> readings;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'coords': coords.toJson(),
    'fetchedAt': fetchedAtMs,
    'readings': <String, dynamic>{
      for (final e in readings.entries) e.key: e.value?.toJson(),
    },
  };
}

class SourceReading {
  const SourceReading({
    required this.parameter,
    required this.value,
    required this.unit,
    required this.source,
    required this.sourceLabel,
    required this.environment,
    required this.timestampMs,
    required this.fetchedAtMs,
    required this.available,
    this.isEstimated = false,
    this.isStale = false,
    this.isCached = false,
    this.isFallback = false,
    this.reason = '',
    this.lastKnown,
  });

  final String parameter;
  final double? value;
  final String unit;
  final String source; // bme280 | phone_weather | none
  final String sourceLabel;
  final String environment; // indoor | outdoor | none
  final int timestampMs;
  final int fetchedAtMs;
  final bool available;
  final bool isEstimated;
  final bool isStale;
  final bool isCached;
  final bool isFallback;
  final String reason;
  final SourceReading? lastKnown;

  SourceReading copyWith({bool? isFallback}) => SourceReading(
    parameter: parameter,
    value: value,
    unit: unit,
    source: source,
    sourceLabel: sourceLabel,
    environment: environment,
    timestampMs: timestampMs,
    fetchedAtMs: fetchedAtMs,
    available: available,
    isEstimated: isEstimated,
    isStale: isStale,
    isCached: isCached,
    isFallback: isFallback ?? this.isFallback,
    reason: reason,
    lastKnown: lastKnown,
  );
}

class PhysicalSnapshot {
  const PhysicalSnapshot({
    this.bmeConnected,
    this.temperature,
    this.humidity,
    this.pressure,
    this.timestampsMs = const <String, int>{},
  });

  final bool? bmeConnected;
  final double? temperature;
  final double? humidity;
  final double? pressure;
  final Map<String, int> timestampsMs;

  double? valueFor(String key) => switch (key) {
    'temperature' => temperature,
    'humidity' => humidity,
    'pressure' => pressure,
    _ => null,
  };
}

class WeatherFetchResult {
  const WeatherFetchResult({
    required this.ok,
    this.skipped = false,
    this.reason = '',
    this.error = '',
    this.validCount = 0,
  });

  final bool ok;
  final bool skipped;
  final String reason;
  final String error;
  final int validCount;
}

class OpenMeteoParseResult {
  const OpenMeteoParseResult({
    required this.ok,
    this.error = '',
    this.fetchedAtMs = 0,
    this.timestampMs = 0,
    this.readings = const <String, WeatherEntry?>{},
    this.rejected = const <String>[],
    this.validCount = 0,
  });

  final bool ok;
  final String error;
  final int fetchedAtMs;
  final int timestampMs;
  final Map<String, WeatherEntry?> readings;
  final List<String> rejected;
  final int validCount;
}

/// Pure-Dart port of `firmware/web/src/ryvo_sources.js`.
/// Strictly HTTPS (`https://api.open-meteo.com/v1/forecast`), zero location
/// permissions (manual latitude/longitude only), zero Basic Auth sent off-LAN.
abstract final class RyvoSources {
  static const String openMeteoBaseUrl = 'https://api.open-meteo.com/v1/forecast';
  static const Duration refreshInterval = Duration(minutes: 15);
  static const Duration weatherFresh = Duration(minutes: 30);
  static const Duration physicalFresh = Duration(seconds: 90);
  static const Duration fetchTimeout = Duration(seconds: 10);
  static const Duration minManualGap = Duration(seconds: 10);
  static const Duration maxFutureSkew = Duration(minutes: 10);

  static const List<String> bmeModes = <String>[
    'bme280',
    'phone_weather',
    'auto',
    'prefer_bme280',
    'prefer_phone',
  ];

  static const List<String> weatherOnlyModes = <String>['phone_weather', 'off'];

  static const Map<String, String> modeLabels = <String, String>{
    'bme280': 'BME280 (only)',
    'phone_weather': 'Phone · Weather API (only)',
    'auto': 'Automatic (BME280 first)',
    'prefer_bme280': 'Prefer BME280 (fallback)',
    'prefer_phone': 'Prefer Weather API (fallback)',
    'off': 'Off',
  };

  static const List<String> compass = <String>[
    'N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW',
  ];

  static const List<WeatherParamDef> params = <WeatherParamDef>[
    WeatherParamDef(
      key: 'temperature',
      label: 'Temperature',
      shortLabel: 'Temp',
      unit: '°C',
      decimals: 1,
      min: -60,
      max: 65,
      hasPhysical: true,
      apiField: 'temperature_2m',
      expectedUnits: <String>['°C', 'C'],
      defaultMode: 'bme280',
      allowedModes: bmeModes,
    ),
    WeatherParamDef(
      key: 'humidity',
      label: 'Humidity',
      shortLabel: 'Humidity',
      unit: '%',
      decimals: 0,
      min: 0,
      max: 100,
      hasPhysical: true,
      apiField: 'relative_humidity_2m',
      expectedUnits: <String>['%'],
      defaultMode: 'bme280',
      allowedModes: bmeModes,
    ),
    WeatherParamDef(
      key: 'pressure',
      label: 'Pressure',
      shortLabel: 'Pressure',
      unit: 'hPa',
      decimals: 0,
      min: 300,
      max: 1150,
      hasPhysical: true,
      apiField: 'surface_pressure',
      expectedUnits: <String>['hPa'],
      defaultMode: 'bme280',
      allowedModes: bmeModes,
    ),
    WeatherParamDef(
      key: 'wind_speed',
      label: 'Wind Speed',
      shortLabel: 'Wind Speed',
      unit: 'km/h',
      decimals: 1,
      min: 0,
      max: 410,
      hasPhysical: false,
      apiField: 'wind_speed_10m',
      expectedUnits: <String>['km/h'],
      defaultMode: 'phone_weather',
      allowedModes: weatherOnlyModes,
    ),
    WeatherParamDef(
      key: 'wind_direction',
      label: 'Wind Direction',
      shortLabel: 'Wind Dir',
      unit: '°',
      decimals: 0,
      min: 0,
      max: 360,
      hasPhysical: false,
      apiField: 'wind_direction_10m',
      expectedUnits: <String>['°'],
      defaultMode: 'phone_weather',
      allowedModes: weatherOnlyModes,
    ),
    WeatherParamDef(
      key: 'uv_index',
      label: 'UV Index',
      shortLabel: 'UV Index',
      unit: '',
      decimals: 1,
      min: 0,
      max: 20,
      hasPhysical: false,
      apiField: 'uv_index',
      expectedUnits: <String>[''],
      defaultMode: 'phone_weather',
      allowedModes: weatherOnlyModes,
    ),
    WeatherParamDef(
      key: 'rain_probability',
      label: 'Rain Probability',
      shortLabel: 'Rain Prob',
      unit: '%',
      decimals: 0,
      min: 0,
      max: 100,
      hasPhysical: false,
      apiField: 'precipitation_probability',
      expectedUnits: <String>['%'],
      defaultMode: 'phone_weather',
      allowedModes: weatherOnlyModes,
    ),
  ];

  static final Map<String, WeatherParamDef> paramByKey = <String, WeatherParamDef>{
    for (final p in params) p.key: p,
  };

  static Map<String, String> defaultModes() => <String, String>{
    for (final p in params) p.key: p.defaultMode,
  };

  static Map<String, String> sanitizeModes(Object? raw) {
    final out = defaultModes();
    if (raw is! Map) return out;
    for (final p in params) {
      final v = raw[p.key];
      if (v is String && p.allowedModes.contains(v)) {
        out[p.key] = v;
      }
    }
    return out;
  }

  static bool isValidReadingValue(String paramKey, Object? v) {
    final def = paramByKey[paramKey];
    if (def == null || v is! num || !v.isFinite) return false;
    final d = v.toDouble();
    return d >= def.min && d <= def.max;
  }

  static bool isValidTimestamp(int? tsMs, int nowMs) {
    if (tsMs == null || tsMs <= 0) return false;
    return tsMs <= nowMs + maxFutureSkew.inMilliseconds;
  }

  static GeoCoords? normalizeCoords(Object? latRaw, Object? lonRaw) {
    final lat = _parseCoord(latRaw, -90, 90);
    final lon = _parseCoord(lonRaw, -180, 180);
    if (lat == null || lon == null) return null;
    return GeoCoords(
      lat: (lat * 10000).round() / 10000,
      lon: (lon * 10000).round() / 10000,
    );
  }

  static double? _parseCoord(Object? raw, double lo, double hi) {
    double? n;
    if (raw is num && raw.isFinite) {
      n = raw.toDouble();
    } else if (raw is String) {
      final s = raw.trim();
      if (s.isEmpty) return null;
      n = double.tryParse(s);
    }
    if (n == null || !n.isFinite || n < lo || n > hi) return null;
    return n;
  }

  static Uri buildOpenMeteoUri(GeoCoords coords) {
    final fields = params.map((p) => p.apiField).join(',');
    final uri = Uri.parse(openMeteoBaseUrl).replace(
      queryParameters: <String, String>{
        'latitude': '${coords.lat}',
        'longitude': '${coords.lon}',
        'current': fields,
        'temperature_unit': 'celsius',
        'wind_speed_unit': 'kmh',
        'timeformat': 'unixtime',
        'timezone': 'auto',
      },
    );
    if (uri.scheme != 'https') {
      throw StateError('Open-Meteo weather requests must use HTTPS.');
    }
    return uri;
  }

  static OpenMeteoParseResult parseOpenMeteoResponse(Object? data, int nowMs) {
    if (data is! Map) {
      return const OpenMeteoParseResult(
        ok: false,
        error: 'Malformed weather response.',
      );
    }
    if (data['error'] == true) {
      final reason = data['reason'];
      final msg = reason is String && reason.trim().isNotEmpty
          ? (reason.trim().length > 120
                ? reason.trim().substring(0, 120)
                : reason.trim())
          : 'Weather provider returned an error.';
      return OpenMeteoParseResult(ok: false, error: msg);
    }
    final cur = data['current'];
    if (cur is! Map) {
      return const OpenMeteoParseResult(
        ok: false,
        error: 'Weather response missing current measurements.',
      );
    }
    final units = data['current_units'] is Map ? data['current_units'] as Map : null;

    var obsTs = nowMs;
    final rawTime = cur['time'];
    if (rawTime is num && rawTime.isFinite && rawTime > 0) {
      final candidate = (rawTime * 1000).round();
      if (isValidTimestamp(candidate, nowMs)) obsTs = candidate;
    }

    final readings = <String, WeatherEntry?>{};
    final rejected = <String>[];
    var validCount = 0;

    for (final p in params) {
      if (units != null && units.containsKey(p.apiField)) {
        final rawUnit = units[p.apiField];
        final u = rawUnit is String ? rawUnit.trim() : '';
        if (u.isNotEmpty && !p.expectedUnits.contains(u)) {
          readings[p.key] = null;
          rejected.add(p.key);
          continue;
        }
      }
      final rawVal = cur[p.apiField];
      if (!isValidReadingValue(p.key, rawVal)) {
        readings[p.key] = null;
        if (rawVal != null) rejected.add(p.key);
        continue;
      }
      readings[p.key] = WeatherEntry(
        value: (rawVal as num).toDouble(),
        unit: p.unit,
        timestampMs: obsTs,
        fetchedAtMs: nowMs,
      );
      validCount++;
    }

    if (validCount == 0) {
      return OpenMeteoParseResult(
        ok: false,
        error: 'No valid weather readings in response.',
        readings: readings,
        rejected: rejected,
      );
    }
    return OpenMeteoParseResult(
      ok: true,
      fetchedAtMs: nowMs,
      timestampMs: obsTs,
      readings: readings,
      rejected: rejected,
      validCount: validCount,
    );
  }

  static String compassDir(double? deg) {
    if (deg == null || !deg.isFinite) return '';
    final norm = ((deg % 360) + 360) % 360;
    return compass[(norm / 45).round() % 8];
  }

  static String formatValue(SourceReading? reading) {
    if (reading == null || !reading.available || reading.value == null) {
      return '--';
    }
    final def = paramByKey[reading.parameter];
    if (def == null) return '${reading.value}';
    final val = reading.value!;
    final numText = def.decimals == 0
        ? '${val.round()}'
        : val.toStringAsFixed(def.decimals);
    if (reading.parameter == 'wind_direction') {
      return '$numText° ${compassDir(val)}'.trim();
    }
    if (def.unit == '°C' || def.unit == '%') return '$numText${def.unit}';
    return def.unit.isNotEmpty ? '$numText ${def.unit}' : numText;
  }

  static String formatAge(int tsMs, int nowMs) {
    if (tsMs <= 0) return '';
    final sec = ((nowMs - tsMs) ~/ 1000).clamp(0, 1 << 30);
    if (sec < 60) return 'just now';
    final min = sec ~/ 60;
    if (min < 60) return '${min}m ago';
    final hr = min ~/ 60;
    return '${hr}h ${min % 60}m ago';
  }

  static String describeSource(SourceReading? reading) {
    if (reading == null) return 'Unavailable';
    if (!reading.available) {
      if (reading.reason == 'disabled') return 'Off';
      if (reading.reason == 'stale' && reading.isCached) {
        return 'Cached · Stale';
      }
      return 'Unavailable';
    }
    final env = reading.environment == 'indoor'
        ? 'Indoor'
        : (reading.environment == 'outdoor' ? 'Outdoor' : '');
    final parts = <String>[
      reading.sourceLabel,
      if (env.isNotEmpty) env,
      if (reading.isCached) 'Cached',
    ];
    return parts.join(' · ');
  }

  static SourceReading makeUnavailable(
    String paramKey,
    String reason, {
    bool isStale = false,
    bool isCached = false,
    bool isFallback = false,
    SourceReading? lastKnown,
  }) {
    final def = paramByKey[paramKey];
    return SourceReading(
      parameter: paramKey,
      value: null,
      unit: def?.unit ?? '',
      source: 'none',
      sourceLabel: reason == 'disabled' ? 'Off' : 'Unavailable',
      environment: 'none',
      timestampMs: 0,
      fetchedAtMs: 0,
      available: false,
      isStale: isStale,
      isCached: isCached,
      isFallback: isFallback,
      reason: reason,
      lastKnown: lastKnown,
    );
  }
}

/// Manages Data Sources preferences, manual lat/lon, HTTPS Open-Meteo cache,
/// and resolution against live ESP32 BME280 readings.
class DataSourcesController extends ChangeNotifier {
  DataSourcesController({
    required this.prefs,
    http.Client? httpClient,
    int Function()? nowMs,
  }) : _client = httpClient ?? http.Client(),
       _ownsClient = httpClient == null,
       _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _loadPrefs();
    _loadCache();
  }

  final RyvoPrefs prefs;
  final http.Client _client;
  final bool _ownsClient;
  final int Function() _nowMs;

  Map<String, String> _modes = RyvoSources.defaultModes();
  GeoCoords? _location;
  WeatherCacheBundle? _liveWeather;
  WeatherCacheBundle? _cachedWeather;
  bool _inFlight = false;
  int _lastAttemptMs = 0;
  String _lastError = '';
  bool _disposed = false;

  Map<String, String> get modes => Map<String, String>.unmodifiable(_modes);
  GeoCoords? get location => _location;
  bool get inFlight => _inFlight;
  String get lastError => _lastError;
  bool get isCached => _liveWeather == null && _cachedWeather != null;
  int get lastFetchedAtMs =>
      _liveWeather?.fetchedAtMs ?? _cachedWeather?.fetchedAtMs ?? 0;

  bool get needsWeather => RyvoSources.params.any((p) {
    final m = _modes[p.key];
    return m == 'phone_weather' ||
        m == 'auto' ||
        m == 'prefer_bme280' ||
        m == 'prefer_phone';
  });

  bool get isFresh {
    final f = lastFetchedAtMs;
    final now = _nowMs();
    return f > 0 &&
        RyvoSources.isValidTimestamp(f, now) &&
        (now - f) <= RyvoSources.weatherFresh.inMilliseconds;
  }

  bool get isStale => lastFetchedAtMs > 0 && !isFresh;

  void _loadPrefs() {
    final raw = prefs.getDataSourcesPrefsJson();
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      _modes = RyvoSources.sanitizeModes(decoded['modes']);
      final loc = decoded['location'];
      if (loc is Map) {
        _location = RyvoSources.normalizeCoords(loc['lat'], loc['lon']);
      }
    } catch (_) {}
  }

  void _loadCache() {
    final loc = _location;
    if (loc == null) return;
    final raw = prefs.getWeatherCacheJson();
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final coordsMap = decoded['coords'];
      final coords = coordsMap is Map
          ? RyvoSources.normalizeCoords(coordsMap['lat'], coordsMap['lon'])
          : null;
      if (coords == null || !coords.matches(loc)) return;
      final rawReadings = decoded['readings'];
      if (rawReadings is! Map) return;
      final now = _nowMs();
      final fetchedAt = decoded['fetchedAt'] is num
          ? (decoded['fetchedAt'] as num).round()
          : 0;
      if (!RyvoSources.isValidTimestamp(fetchedAt, now)) return;
      final parsed = <String, WeatherEntry?>{};
      var count = 0;
      for (final p in RyvoSources.params) {
        final item = rawReadings[p.key];
        if (item is! Map || !RyvoSources.isValidReadingValue(p.key, item['value'])) {
          parsed[p.key] = null;
          continue;
        }
        final ts = item['timestamp'] is num
            ? (item['timestamp'] as num).round()
            : fetchedAt;
        final fa = item['fetchedAt'] is num
            ? (item['fetchedAt'] as num).round()
            : fetchedAt;
        if (!RyvoSources.isValidTimestamp(ts, now) ||
            !RyvoSources.isValidTimestamp(fa, now)) {
          parsed[p.key] = null;
          continue;
        }
        parsed[p.key] = WeatherEntry(
          value: (item['value'] as num).toDouble(),
          unit: p.unit,
          timestampMs: ts,
          fetchedAtMs: fa,
        );
        count++;
      }
      if (count > 0) {
        _cachedWeather = WeatherCacheBundle(
          coords: coords,
          fetchedAtMs: fetchedAt,
          readings: parsed,
        );
      }
    } catch (_) {}
  }

  Future<void> _savePrefs() async {
    await prefs.setDataSourcesPrefsJson(
      jsonEncode(<String, dynamic>{
        'modes': _modes,
        'location': _location?.toJson(),
        'locationSource': _location != null ? 'manual' : 'none',
      }),
    );
  }

  Future<bool> setMode(String paramKey, String mode) async {
    final def = RyvoSources.paramByKey[paramKey];
    if (def == null || !def.allowedModes.contains(mode)) return false;
    _modes = Map<String, String>.of(_modes)..[paramKey] = mode;
    await _savePrefs();
    if (!_disposed) notifyListeners();
    return true;
  }

  Future<String?> setLocation(String latRaw, String lonRaw) async {
    final coords = RyvoSources.normalizeCoords(latRaw, lonRaw);
    if (coords == null) {
      return 'Enter valid latitude (-90 to 90) and longitude (-180 to 180).';
    }
    final changed = _location == null || !_location!.matches(coords);
    _location = coords;
    if (changed) {
      _liveWeather = null;
      _cachedWeather = null;
      _lastError = '';
      _lastAttemptMs = 0;
      await prefs.setWeatherCacheJson(null);
    }
    await _savePrefs();
    if (!_disposed) notifyListeners();
    return null;
  }

  Future<void> clearLocation() async {
    _location = null;
    _liveWeather = null;
    _cachedWeather = null;
    _lastError = '';
    _lastAttemptMs = 0;
    await prefs.setWeatherCacheJson(null);
    await _savePrefs();
    if (!_disposed) notifyListeners();
  }

  bool shouldAutoRefresh() {
    if (_location == null || !needsWeather || _inFlight) return false;
    final now = _nowMs();
    if (_lastAttemptMs > 0 &&
        now - _lastAttemptMs < RyvoSources.refreshInterval.inMilliseconds) {
      return false;
    }
    final last = lastFetchedAtMs;
    if (last > 0 && now - last < RyvoSources.refreshInterval.inMilliseconds) {
      return false;
    }
    return true;
  }

  Future<WeatherFetchResult> fetchWeather({bool manual = false}) async {
    final target = _location;
    if (target == null) {
      _lastError = 'Set latitude and longitude to load outdoor weather.';
      if (!_disposed) notifyListeners();
      return WeatherFetchResult(
        ok: false,
        reason: 'no_location',
        error: _lastError,
      );
    }
    if (_inFlight) {
      return const WeatherFetchResult(
        ok: false,
        skipped: true,
        reason: 'in_flight',
      );
    }
    final now = _nowMs();
    if (manual &&
        _lastAttemptMs > 0 &&
        now - _lastAttemptMs < RyvoSources.minManualGap.inMilliseconds) {
      return const WeatherFetchResult(
        ok: false,
        skipped: true,
        reason: 'cooldown',
      );
    }

    _inFlight = true;
    _lastAttemptMs = now;
    if (!_disposed) notifyListeners();
    try {
      final uri = RyvoSources.buildOpenMeteoUri(target);
      final req = http.Request('GET', uri)..followRedirects = false;
      final streamed = await _client.send(req).timeout(RyvoSources.fetchTimeout);
      final bodyBytes = await streamed.stream
          .toBytes()
          .timeout(RyvoSources.fetchTimeout);
      final body = utf8.decode(bodyBytes, allowMalformed: true);
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        _lastError = 'Weather API returned HTTP ${streamed.statusCode}.';
        return WeatherFetchResult(
          ok: false,
          reason: 'http_error',
          error: _lastError,
        );
      }
      final Object? decoded;
      try {
        decoded = jsonDecode(body);
      } catch (_) {
        _lastError = 'Received an unreadable weather response.';
        return WeatherFetchResult(
          ok: false,
          reason: 'parse_error',
          error: _lastError,
        );
      }
      final parsed = RyvoSources.parseOpenMeteoResponse(decoded, _nowMs());
      if (!parsed.ok) {
        _lastError = parsed.error;
        return WeatherFetchResult(
          ok: false,
          reason: 'invalid_response',
          error: _lastError,
        );
      }
      // Discard response if user changed/cleared location while in flight.
      if (_location == null || !_location!.matches(target)) {
        return const WeatherFetchResult(
          ok: false,
          skipped: true,
          reason: 'location_changed',
        );
      }

      final merged = <String, WeatherEntry?>{};
      for (final p in RyvoSources.params) {
        merged[p.key] =
            parsed.readings[p.key] ??
            _liveWeather?.readings[p.key] ??
            _cachedWeather?.readings[p.key];
      }
      _liveWeather = WeatherCacheBundle(
        coords: target,
        fetchedAtMs: parsed.fetchedAtMs,
        readings: parsed.readings,
      );
      _cachedWeather = WeatherCacheBundle(
        coords: target,
        fetchedAtMs: parsed.fetchedAtMs,
        readings: merged,
      );
      await prefs.setWeatherCacheJson(jsonEncode(_cachedWeather!.toJson()));
      _lastError = '';
      return WeatherFetchResult(ok: true, validCount: parsed.validCount);
    } on TimeoutException {
      _lastError = 'Weather request timed out.';
      return WeatherFetchResult(
        ok: false,
        reason: 'timeout',
        error: _lastError,
      );
    } on SocketException {
      _lastError = 'Could not reach weather API.';
      return WeatherFetchResult(
        ok: false,
        reason: 'network_error',
        error: _lastError,
      );
    } on http.ClientException {
      _lastError = 'Could not reach weather API.';
      return WeatherFetchResult(
        ok: false,
        reason: 'network_error',
        error: _lastError,
      );
    } finally {
      _inFlight = false;
      if (!_disposed) notifyListeners();
    }
  }

  PhysicalSnapshot snapshotFromRoomState(RoomState rs) {
    final ts = rs.lastSeen?.millisecondsSinceEpoch ?? 0;
    return PhysicalSnapshot(
      bmeConnected: rs.bmeConnected,
      temperature: rs.temp,
      humidity: rs.hum,
      pressure: rs.press,
      timestampsMs: <String, int>{
        if (rs.temp != null) 'temperature': ts,
        if (rs.hum != null) 'humidity': ts,
        if (rs.press != null) 'pressure': ts,
      },
    );
  }

  SourceReading _physicalCandidate(
    String paramKey,
    PhysicalSnapshot snap,
    int now,
  ) {
    final def = RyvoSources.paramByKey[paramKey];
    if (def == null || !def.hasPhysical) {
      return RyvoSources.makeUnavailable(paramKey, 'unsupported');
    }
    if (snap.bmeConnected == null) {
      return RyvoSources.makeUnavailable(paramKey, 'connecting');
    }
    if (snap.bmeConnected != true) {
      return RyvoSources.makeUnavailable(paramKey, 'disconnected');
    }
    final rawVal = snap.valueFor(paramKey);
    if (rawVal == null) {
      return RyvoSources.makeUnavailable(paramKey, 'missing');
    }
    if (!RyvoSources.isValidReadingValue(paramKey, rawVal)) {
      return RyvoSources.makeUnavailable(paramKey, 'invalid');
    }
    final ts = snap.timestampsMs[paramKey] ?? 0;
    if (!RyvoSources.isValidTimestamp(ts, now)) {
      return RyvoSources.makeUnavailable(paramKey, 'missing');
    }
    if (now - ts > RyvoSources.physicalFresh.inMilliseconds) {
      final staleObj = SourceReading(
        parameter: paramKey,
        value: rawVal,
        unit: def.unit,
        source: 'bme280',
        sourceLabel: 'BME280',
        environment: 'indoor',
        timestampMs: ts,
        fetchedAtMs: 0,
        available: false,
        isStale: true,
        reason: 'stale',
      );
      return RyvoSources.makeUnavailable(
        paramKey,
        'stale',
        isStale: true,
        lastKnown: staleObj,
      );
    }
    return SourceReading(
      parameter: paramKey,
      value: rawVal,
      unit: def.unit,
      source: 'bme280',
      sourceLabel: 'BME280',
      environment: 'indoor',
      timestampMs: ts,
      fetchedAtMs: 0,
      available: true,
    );
  }

  SourceReading _weatherCandidate(String paramKey, int now) {
    if (_location == null) {
      return RyvoSources.makeUnavailable(paramKey, 'no_location');
    }
    final liveItem = _liveWeather?.readings[paramKey];
    final cacheItem = _cachedWeather?.readings[paramKey];
    final item = liveItem ?? cacheItem;
    final fromCache = liveItem == null && cacheItem != null;
    if (item == null) {
      return RyvoSources.makeUnavailable(
        paramKey,
        _lastError.isNotEmpty ? 'error' : 'missing',
      );
    }
    final def = RyvoSources.paramByKey[paramKey]!;
    if (!RyvoSources.isValidReadingValue(paramKey, item.value)) {
      return RyvoSources.makeUnavailable(paramKey, 'invalid');
    }
    final maxAge = RyvoSources.weatherFresh.inMilliseconds;
    final fresh =
        RyvoSources.isValidTimestamp(item.timestampMs, now) &&
        RyvoSources.isValidTimestamp(item.fetchedAtMs, now) &&
        (now - item.timestampMs) <= maxAge &&
        (now - item.fetchedAtMs) <= maxAge;
    if (!fresh) {
      final staleObj = SourceReading(
        parameter: paramKey,
        value: item.value,
        unit: def.unit,
        source: 'phone_weather',
        sourceLabel: 'Phone · Weather API',
        environment: 'outdoor',
        timestampMs: item.timestampMs,
        fetchedAtMs: item.fetchedAtMs,
        available: false,
        isEstimated: true,
        isStale: true,
        isCached: true,
        reason: 'stale',
      );
      return RyvoSources.makeUnavailable(
        paramKey,
        'stale',
        isStale: true,
        isCached: true,
        lastKnown: staleObj,
      );
    }
    return SourceReading(
      parameter: paramKey,
      value: item.value,
      unit: def.unit,
      source: 'phone_weather',
      sourceLabel: 'Phone · Weather API',
      environment: 'outdoor',
      timestampMs: item.timestampMs,
      fetchedAtMs: item.fetchedAtMs,
      available: true,
      isEstimated: true,
      isCached: fromCache,
    );
  }

  SourceReading resolveReading(
    String paramKey,
    PhysicalSnapshot snap, [
    int? nowMs,
  ]) {
    final def = RyvoSources.paramByKey[paramKey];
    if (def == null) {
      return RyvoSources.makeUnavailable(paramKey, 'unsupported');
    }
    final now = nowMs ?? _nowMs();
    final mode = _modes[paramKey] ?? def.defaultMode;
    if (mode == 'off') return RyvoSources.makeUnavailable(paramKey, 'disabled');
    if (!def.hasPhysical) return _weatherCandidate(paramKey, now);

    final phys = _physicalCandidate(paramKey, snap, now);
    final wx = _weatherCandidate(paramKey, now);

    return switch (mode) {
      'bme280' => phys,
      'phone_weather' => wx,
      'auto' => phys.available
          ? phys
          : (wx.available
                ? wx.copyWith(isFallback: true)
                : RyvoSources.makeUnavailable(
                    paramKey,
                    phys.reason.isNotEmpty ? phys.reason : wx.reason,
                    isStale: phys.isStale || wx.isStale,
                    isCached: wx.isCached,
                    lastKnown: phys.lastKnown ?? wx.lastKnown,
                  )),
      'prefer_bme280' => phys.available
          ? phys
          : (wx.available
                ? wx.copyWith(isFallback: true)
                : RyvoSources.makeUnavailable(
                    paramKey,
                    phys.reason,
                    isStale: phys.isStale,
                    lastKnown: phys.lastKnown ?? wx.lastKnown,
                  )),
      'prefer_phone' => wx.available
          ? wx
          : (phys.available
                ? phys.copyWith(isFallback: true)
                : RyvoSources.makeUnavailable(
                    paramKey,
                    wx.reason,
                    isStale: wx.isStale,
                    isCached: wx.isCached,
                    lastKnown: wx.lastKnown ?? phys.lastKnown,
                  )),
      _ => phys,
    };
  }

  Map<String, SourceReading> resolveAll(PhysicalSnapshot snap, [int? nowMs]) {
    final now = nowMs ?? _nowMs();
    return <String, SourceReading>{
      for (final p in RyvoSources.params) p.key: resolveReading(p.key, snap, now),
    };
  }

  @override
  void dispose() {
    _disposed = true;
    if (_ownsClient) _client.close();
    super.dispose();
  }
}
