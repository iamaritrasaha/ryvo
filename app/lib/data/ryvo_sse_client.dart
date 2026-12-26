import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:ryvo/core/local_http_policy.dart';
import 'package:ryvo/core/ryvo_constants.dart';

/// Parsed Server-Sent Event frame.
class SseEvent {
  const SseEvent({required this.event, required this.data});

  final String event;
  final String data;
}

/// Incremental W3C SSE line parser safe across arbitrary TCP chunk boundaries.
class SseParser {
  String _buffer = '';
  String _event = 'message';
  final List<String> _dataLines = <String>[];

  List<SseEvent> addChunk(String chunk) {
    final events = <SseEvent>[];
    _buffer += chunk;

    while (true) {
      final nl = _buffer.indexOf('\n');
      final cr = _buffer.indexOf('\r');
      if (nl < 0 && cr < 0) break;

      int end;
      int nextStart;
      if (cr >= 0 && (nl < 0 || cr < nl)) {
        end = cr;
        if (cr + 1 < _buffer.length && _buffer.codeUnitAt(cr + 1) == 0x0A) {
          nextStart = cr + 2;
        } else if (cr + 1 == _buffer.length) {
          // Wait for the next chunk in case `\r\n` splits across chunks.
          break;
        } else {
          nextStart = cr + 1;
        }
      } else {
        end = nl;
        nextStart = nl + 1;
      }

      final line = _buffer.substring(0, end);
      _buffer = _buffer.substring(nextStart);

      if (line.isEmpty) {
        if (_dataLines.isNotEmpty) {
          events.add(SseEvent(event: _event, data: _dataLines.join('\n')));
        }
        _event = 'message';
        _dataLines.clear();
        continue;
      }
      if (line.startsWith(':')) continue;

      final colon = line.indexOf(':');
      final field = colon < 0 ? line : line.substring(0, colon);
      var value = colon < 0 ? '' : line.substring(colon + 1);
      if (value.startsWith(' ')) value = value.substring(1);

      if (field == 'event') {
        _event = value.isEmpty ? 'message' : value;
      } else if (field == 'data') {
        _dataLines.add(value);
      }
    }
    return events;
  }
}

/// Abstract SSE stream source (injectable for unit and widget tests).
abstract class RyvoEventStream {
  Stream<SseEvent> get events;
  Stream<void> get onUnauthorized;
  Stream<void> get onDisconnected;

  void connect({
    required String baseUrl,
    required String username,
    required String password,
  });

  void kick();
  void disconnect();
  void dispose();
}

/// Authenticated `/events` SSE client with backoff reconnect and clean teardown.
class HttpRyvoSseClient implements RyvoEventStream {
  HttpRyvoSseClient({http.Client Function()? clientFactory})
    : _clientFactory = clientFactory ?? http.Client.new;

  final http.Client Function() _clientFactory;
  final StreamController<SseEvent> _eventsCtrl =
      StreamController<SseEvent>.broadcast();
  final StreamController<void> _unauthCtrl = StreamController<void>.broadcast();
  final StreamController<void> _discCtrl = StreamController<void>.broadcast();

  String? _baseUrl;
  String? _username;
  String? _password;
  bool _active = false;
  bool _disposed = false;
  int _generation = 0;
  int _backoffStep = 0;
  DateTime _lastKickAt = DateTime.fromMillisecondsSinceEpoch(0);
  http.Client? _currentClient;
  Timer? _retryTimer;

  static const List<Duration> _backoffSchedule = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
    Duration(seconds: 15),
  ];

  @override
  Stream<SseEvent> get events => _eventsCtrl.stream;

  @override
  Stream<void> get onUnauthorized => _unauthCtrl.stream;

  @override
  Stream<void> get onDisconnected => _discCtrl.stream;

  @override
  void connect({
    required String baseUrl,
    required String username,
    required String password,
  }) {
    if (_disposed) return;
    _baseUrl = baseUrl;
    _username = username;
    _password = password;
    _active = true;
    _backoffStep = 0;
    _openStream();
  }

  @override
  void kick() {
    if (_disposed || !_active) return;
    final now = DateTime.now();
    if (now.difference(_lastKickAt) < RyvoConstants.sseKickThrottle) return;
    _lastKickAt = now;
    _openStream();
  }

  @override
  void disconnect() {
    _active = false;
    _generation++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _currentClient?.close();
    _currentClient = null;
    _password = null;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    disconnect();
    unawaited(_eventsCtrl.close());
    unawaited(_unauthCtrl.close());
    unawaited(_discCtrl.close());
  }

  void _openStream() {
    final baseUrl = _baseUrl;
    final user = _username;
    final pass = _password;
    if (!_active || _disposed || baseUrl == null || user == null || pass == null) {
      return;
    }

    _retryTimer?.cancel();
    _retryTimer = null;
    _currentClient?.close();
    final gen = ++_generation;

    final Uri uri;
    final String authHeader;
    try {
      final origin = LocalHttpPolicy.normalizeDeviceBaseUrl(baseUrl);
      uri = origin.resolve(RyvoConstants.eventsPath);
      authHeader = LocalHttpPolicy.buildBasicAuthHeader(
        targetUri: uri,
        username: user,
        password: pass,
      );
    } catch (_) {
      _notifyDisconnect(gen);
      return;
    }

    final client = _clientFactory();
    _currentClient = client;

    unawaited(_runStream(gen, client, uri, authHeader));
  }

  Future<void> _runStream(
    int gen,
    http.Client client,
    Uri uri,
    String authHeader,
  ) async {
    try {
      final req = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['Authorization'] = authHeader
        ..headers['Accept'] = 'text/event-stream'
        ..headers['Cache-Control'] = 'no-cache';

      final resp = await client.send(req).timeout(RyvoConstants.commandTimeout);
      if (gen != _generation || !_active || _disposed) return;

      if (resp.statusCode == 401 || resp.statusCode == 403) {
        disconnect();
        if (!_disposed && !_unauthCtrl.isClosed) _unauthCtrl.add(null);
        return;
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        _scheduleRetry(gen);
        return;
      }

      _backoffStep = 0;
      final parser = SseParser();
      await for (final chunk in resp.stream.transform(utf8.decoder)) {
        if (gen != _generation || !_active || _disposed) return;
        for (final evt in parser.addChunk(chunk)) {
          if (!_disposed && !_eventsCtrl.isClosed) {
            _eventsCtrl.add(evt);
          }
        }
      }
      // Stream closed by server — schedule reconnect.
      _scheduleRetry(gen);
    } on SocketException {
      _scheduleRetry(gen);
    } on TimeoutException {
      _scheduleRetry(gen);
    } on http.ClientException {
      _scheduleRetry(gen);
    } catch (_) {
      _scheduleRetry(gen);
    } finally {
      if (gen == _generation) {
        _currentClient = null;
      }
      client.close();
    }
  }

  void _notifyDisconnect(int gen) {
    if (gen == _generation && !_disposed && !_discCtrl.isClosed) {
      _discCtrl.add(null);
    }
  }

  void _scheduleRetry(int gen) {
    if (gen != _generation || !_active || _disposed) return;
    _notifyDisconnect(gen);
    final delay = _backoffSchedule[
        _backoffStep.clamp(0, _backoffSchedule.length - 1)];
    if (_backoffStep < _backoffSchedule.length - 1) _backoffStep++;
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      if (gen == _generation && _active && !_disposed) {
        _openStream();
      }
    });
  }
}
