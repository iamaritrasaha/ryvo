import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/routine_codec.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/switch_config_codec.dart';
import 'package:ryvo/data/room_state.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_paired_client.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';

/// Result of a board-confirmed room action.
class ActionResult {
  const ActionResult({
    required this.ok,
    this.message,
    this.succeeded = const <String>[],
    this.failed = const <String>[],
    this.routinesStopConfirmed,
  });

  final bool ok;
  final String? message;
  final List<String> succeeded;
  final List<String> failed;
  final bool? routinesStopConfirmed;
}

class _StateWaiter {
  _StateWaiter(this.predicate);

  final bool Function(RoomState s) predicate;
  final Completer<bool> completer = Completer<bool>();
}

/// Manages live SSE state, fallback polling, and board-confirmed controls.
///
/// Safety rules enforced at this layer (not only in UI widgets):
/// 1. `setAllRelays(turnOn: true)` and `setTimer(target: 9, turnOn: true)`
///    refuse to execute unless `confirmed: true`.
/// 2. `setAllRelays(turnOn: false)` presses `Routine Stop` BEFORE switching
///    relays off, confirms `Routine State` is idle/empty, and reports loudly if
///    stopping routines could not be confirmed (while still turning relays off).
/// 3. Routine wire encoding has NO all-on representation and validates the
///    255-byte UTF-8 limit before sending.
/// 4. No control reports success or mutates displayed entity state until the
///    board confirms it via SSE `state` event or follow-up `GET` readback.
class RyvoRoomController extends ChangeNotifier {
  RyvoRoomController({
    required this.session,
    required this.sse,
    this.confirmTimeout = RyvoConstants.confirmTimeout,
    this.enableTimers = true,
  }) {
    final initialNode = session.node;
    final relays = List<bool?>.filled(RyvoConstants.switchCount, null);
    if (initialNode != null) {
      relays[0] = initialNode.relay1On;
    }
    _state = RoomState(
      relays: relays,
      roomTitle: initialNode?.roomTag,
    );

    _eventsSub = sse.events.listen(_handleSseEvent);
    _unauthSub = sse.onUnauthorized.listen((_) => _handleUnauthorized());
    _discSub = sse.onDisconnected.listen((_) {
      if (_disposed || _paused) return;
      if (_state.connStatus == LiveConnStatus.reconnecting) return;
      _state = _state.copyWith(connStatus: LiveConnStatus.reconnecting);
      notifyListeners();
    });
  }

  final RyvoSessionController session;
  final RyvoEventStream sse;
  final Duration confirmTimeout;
  final bool enableTimers;

  StreamSubscription<SseEvent>? _eventsSub;
  StreamSubscription<void>? _unauthSub;
  StreamSubscription<void>? _discSub;
  Timer? _firstFallbackTimer;
  Timer? _staleTimer;

  RoomState _state = RoomState();
  String? _errorMessage;
  String? _noticeMessage;
  bool _noticeIsError = false;
  bool _refreshRunning = false;
  bool _started = false;
  bool _paused = false;
  bool _disposed = false;
  int _confirmPollEpoch = 0;

  bool get isPaused => _paused;
  final List<_StateWaiter> _waiters = <_StateWaiter>[];
  Future<void> _timerQueue = Future<void>.value();
  Future<void> _relayLedQueue = Future<void>.value();

  RoomState get state => _state;
  String? get errorMessage => _errorMessage;
  String? get noticeMessage => _noticeMessage;
  bool get noticeIsError => _noticeIsError;

  String? get _baseUrl => session.node?.baseUrl;
  String get _username => session.savedUsername;
  String? get _password => session.sessionPassword;
  bool get _usePaired =>
      session.isPairedMode && session.activePairedClient != null;
  RyvoPairedClient? get _paired =>
      _usePaired ? session.activePairedClient : null;
  bool get _hasTransport =>
      _usePaired || (_baseUrl != null && _password != null);

  RyvoApiException _pairedToApiError(PairedApiException e) => RyvoApiException(
    e.statusCode == 401
        ? RyvoAuthErrorKind.invalidCredentials
        : RyvoAuthErrorKind.httpError,
    e.message,
    statusCode: e.statusCode,
  );

  Future<Map<String, dynamic>> _pairedGetState() async {
    try {
      return await _paired!.getState();
    } on PairedApiException catch (e) {
      throw _pairedToApiError(e);
    } catch (e) {
      throw RyvoApiException(RyvoAuthErrorKind.unreachable, '$e');
    }
  }

  Future<Map<String, dynamic>> _pairedSendCmd(
    String op, [
    Map<String, dynamic> args = const <String, dynamic>{},
  ]) async {
    try {
      return await _paired!.sendCmd(op, args);
    } on PairedApiException catch (e) {
      throw _pairedToApiError(e);
    } catch (e) {
      throw RyvoApiException(RyvoAuthErrorKind.unreachable, '$e');
    }
  }

  /// Serializes timer commands so concurrent taps never interleave.
  Future<ActionResult> _runTimerOp(Future<ActionResult> Function() op) {
    final completer = Completer<ActionResult>();
    _timerQueue = _timerQueue.then((_) async {
      try {
        completer.complete(await op());
      } catch (e) {
        completer.complete(ActionResult(ok: false, message: '$e'));
      }
    });
    return completer.future;
  }

  /// Serializes Relay LED writes so rapid taps never overwrite each other.
  Future<ActionResult> _runRelayLedOp(Future<ActionResult> Function() op) {
    final completer = Completer<ActionResult>();
    _relayLedQueue = _relayLedQueue.then((_) async {
      try {
        completer.complete(await op());
      } catch (e) {
        completer.complete(ActionResult(ok: false, message: '$e'));
      }
    });
    return completer.future;
  }

  /// Starts the authenticated SSE stream and staleness watchdogs.
  void start() {
    if (_started || _disposed) return;
    final baseUrl = _baseUrl;
    final pass = _password;
    if (!_hasTransport) return;
    _started = true;

    sse.connect(
      baseUrl: baseUrl ?? '',
      username: _username,
      password: pass ?? '',
    );

    _startWatchdogs();
  }

  void _startWatchdogs() {
    _stopWatchdogs();
    if (!enableTimers || _paused || _disposed) return;
    if (!_state.gotAnyState) {
      _firstFallbackTimer = Timer(RyvoConstants.fallbackFirstWait, () {
        if (!_disposed && !_paused && !_state.gotAnyState) {
          unawaited(sequentialFallbackRefresh());
        }
      });
    }
    _staleTimer = Timer.periodic(RyvoConstants.stalePollInterval, (_) {
      if (_disposed || _paused) return;
      final last = _state.lastSeen;
      if (last != null &&
          DateTime.now().difference(last) > RyvoConstants.sseStaleAfter) {
        if (_state.connStatus != LiveConnStatus.offline) {
          _state = _state.copyWith(connStatus: LiveConnStatus.offline);
          notifyListeners();
        }
        sse.kick();
      }
    });
  }

  void _stopWatchdogs() {
    _firstFallbackTimer?.cancel();
    _firstFallbackTimer = null;
    _staleTimer?.cancel();
    _staleTimer = null;
  }

  /// Called when the app moves into the background: stops timers and
  /// disconnects live SSE so no polling/reconnect loops burn battery.
  void handleAppPaused() {
    if (_disposed || !_started || _paused) return;
    _paused = true;
    _stopWatchdogs();
    sse.disconnect();
  }

  /// Called when the app returns to the foreground (reconnects SSE,
  /// restarts watchdogs, and refreshes live state from the board).
  void handleAppResumed() {
    if (_disposed || !_started) return;
    final wasPaused = _paused;
    _paused = false;
    if (wasPaused) {
      if (_hasTransport) {
        sse.connect(
          baseUrl: _baseUrl ?? '',
          username: _username,
          password: _password ?? '',
        );
      }
      _startWatchdogs();
      unawaited(sequentialFallbackRefresh());
      return;
    }
    final last = _state.lastSeen;
    final stale = last == null
        ? RyvoConstants.sseStaleAfter
        : DateTime.now().difference(last);
    if (_state.gotAnyState && stale > RyvoConstants.sseStaleAfter) {
      sse.kick();
    }
    if (!_state.gotAnyState || stale > RyvoConstants.refreshStaleAfter) {
      unawaited(sequentialFallbackRefresh());
    }
  }

  void clearError() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    notifyListeners();
  }

  void clearNotice() {
    if (_noticeMessage == null) return;
    _noticeMessage = null;
    notifyListeners();
  }

  void _setError(String message) {
    _errorMessage = message;
    notifyListeners();
  }

  void _setNotice(String message, {bool isError = false}) {
    _noticeMessage = message;
    _noticeIsError = isError;
    notifyListeners();
  }

  void _handleUnauthorized() {
    if (_disposed) return;
    _setError('Login required. Sign in again.');
    unawaited(session.signOut());
  }

  void _handleSseEvent(SseEvent evt) {
    if (_disposed) return;
    final now = DateTime.now();
    if (evt.event == 'ping') {
      String? title = _state.roomTitle;
      int? uptime = _state.uptimeSeconds;
      try {
        final decoded = jsonDecode(evt.data);
        if (decoded is Map<String, dynamic>) {
          final rawTitle = decoded['title'];
          if (rawTitle is String && rawTitle.trim().isNotEmpty) {
            final stripped = rawTitle
                .replaceFirst(RegExp(r'^Ryvo\s+', caseSensitive: false), '')
                .trim();
            title = stripped.isNotEmpty ? stripped : rawTitle.trim();
          }
          final rawUp = decoded['uptime'];
          if (rawUp is num && rawUp.isFinite) {
            uptime = rawUp.round();
          }
        }
      } catch (_) {}
      _state = _state.copyWith(
        connStatus: LiveConnStatus.liveSse,
        lastSeen: now,
        roomTitle: title,
        uptimeSeconds: uptime,
      );
      notifyListeners();
      return;
    }

    if (evt.event == 'state') {
      try {
        final decoded = jsonDecode(evt.data);
        if (decoded is Map<String, dynamic>) {
          applyEntityState(decoded, fromSse: true);
        }
      } catch (_) {}
      return;
    }

    if (evt.event == 'paired_state') {
      try {
        final decoded = jsonDecode(evt.data);
        if (decoded is Map<String, dynamic>) {
          applyPairedState(decoded, fromSse: true);
        }
      } catch (_) {}
    }
  }

  /// Applies a full encrypted `/ryvo/v1/state` snapshot to `RoomState`.
  void applyPairedState(Map<String, dynamic> s, {bool fromSse = false}) {
    final now = DateTime.now();
    final relays = List<bool?>.of(_state.relays);
    final rawRelays = s['relays'];
    if (rawRelays is List) {
      for (var i = 0; i < RyvoConstants.switchCount && i < rawRelays.length; i++) {
        if (rawRelays[i] is bool) relays[i] = rawRelays[i] as bool;
      }
    }

    final names = s['switch_names'] is String && (s['switch_names'] as String).isNotEmpty
        ? SwitchConfigCodec.parseNames(s['switch_names'] as String)
        : _state.names;
    final hiddenNum = _parseFiniteNum(s['hidden_switches']);
    final hidden = hiddenNum != null
        ? SwitchConfigCodec.maskToHidden(hiddenNum)
        : _state.hidden;

    final timersRaw = s['active_timers'] is String
        ? s['active_timers'] as String
        : '[]';
    final timers = s.containsKey('active_timers')
        ? ActiveTimer.parseList(timersRaw)
        : _state.timers;

    final slots = List<String>.of(_state.routineSlots);
    final defs = List<RoutineDef?>.of(_state.routines);
    final rawRoutines = s['routines'];
    if (rawRoutines is List) {
      for (var i = 0; i < RyvoConstants.routineSlotCount && i < rawRoutines.length; i++) {
        final raw = rawRoutines[i] is String ? rawRoutines[i] as String : '';
        slots[i] = raw;
        defs[i] = RoutineCodec.decode(raw);
      }
    }

    final routineStatus = s['routine_state'] is String
        ? (_parseRoutineState(s['routine_state'] as String) ?? _state.routineStatus)
        : _state.routineStatus;

    String? roomTitle = _state.roomTitle;
    final rawRoom = s['room_name'];
    final rawTitle = (rawRoom is String && rawRoom.trim().isNotEmpty)
        ? rawRoom
        : s['friendly_name'];
    if (rawTitle is String && rawTitle.trim().isNotEmpty) {
      final stripped = rawTitle
          .replaceFirst(RegExp(r'^Ryvo\s+', caseSensitive: false), '')
          .trim();
      roomTitle = stripped.isNotEmpty ? stripped : rawTitle.trim();
    }

    final upNum = _parseFiniteNum(s['uptime_s']);

    RelayLedConfig? relayLed = _state.relayLed;
    if (s.containsKey('relay_led')) {
      final rawLed = s['relay_led'];
      if (rawLed is Map) {
        final onColors = List<int?>.filled(RyvoConstants.switchCount, null);
        final offColors = List<int?>.filled(RyvoConstants.switchCount, null);
        final rawOn = rawLed['on'];
        final rawOff = rawLed['off'];
        if (rawOn is List) {
          for (var i = 0; i < RyvoConstants.switchCount && i < rawOn.length; i++) {
            final n = _parseFiniteNum(rawOn[i]);
            onColors[i] = n?.round();
          }
        }
        if (rawOff is List) {
          for (var i = 0; i < RyvoConstants.switchCount && i < rawOff.length; i++) {
            final n = _parseFiniteNum(rawOff[i]);
            offColors[i] = n?.round();
          }
        }
        relayLed = RelayLedConfig(
          sync: rawLed['sync'] is bool ? rawLed['sync'] as bool : null,
          brightness: _parseFiniteNum(rawLed['brightness'])?.round(),
          mapMask: _parseFiniteNum(rawLed['map'])?.round(),
          onColors: onColors,
          offColors: offColors,
        );
      } else {
        relayLed = null;
      }
    }

    _state = _state.copyWith(
      gotAnyState: true,
      lastSeen: now,
      connStatus: fromSse ? LiveConnStatus.liveSse : _state.connStatus,
      relays: relays,
      autoMode: s['auto_mode'] is bool ? s['auto_mode'] as bool : _state.autoMode,
      fanThresh: s.containsKey('fan_temp_threshold')
          ? _parseFiniteNum(s['fan_temp_threshold'])
          : _state.fanThresh,
      motionTimeout: s.containsKey('motion_light_timeout')
          ? _parseFiniteNum(s['motion_light_timeout'])
          : _state.motionTimeout,
      names: names,
      hidden: hidden,
      timers: timers,
      timersSyncedAt: s.containsKey('active_timers') ? now : _state.timersSyncedAt,
      routineSlots: slots,
      routines: defs,
      routineStatus: routineStatus,
      temp: s.containsKey('temp') ? _parseFiniteNum(s['temp']) : _state.temp,
      hum: s.containsKey('hum') ? _parseFiniteNum(s['hum']) : _state.hum,
      press: s.containsKey('press') ? _parseFiniteNum(s['press']) : _state.press,
      mq2: s.containsKey('mq2') ? _parseFiniteNum(s['mq2']) : _state.mq2,
      rssi: s.containsKey('rssi') ? _parseFiniteNum(s['rssi']) : _state.rssi,
      motion: s['motion'] is bool ? s['motion'] as bool : _state.motion,
      bmeConnected: s['bme_connected'] is bool
          ? s['bme_connected'] as bool
          : _state.bmeConnected,
      mcpConnected: s['mcp_connected'] is bool
          ? s['mcp_connected'] as bool
          : _state.mcpConnected,
      uptimeSeconds: upNum?.round() ?? _state.uptimeSeconds,
      roomTitle: roomTitle,
      relayLed: relayLed,
    );
    _checkWaiters();
    notifyListeners();
  }

  /// True when the entity id is a relay LED colour, e.g.
  /// `number/Relay LED 3 ON`.
  static bool _isRelayLedColorId(String id) =>
      id.startsWith('number/Relay LED ') && _parseRelayLedColorId(id) != null;

  /// Parses `number/Relay LED {1-8} {ON|OFF}` into (channel, isOn).
  static (int, bool)? _parseRelayLedColorId(String id) {
    final m = RegExp(
      r'^number/Relay LED ([1-8]) (ON|OFF)$',
    ).firstMatch(id);
    if (m == null) return null;
    return (int.parse(m.group(1)!) - 1, m.group(2) == 'ON');
  }

  /// Applies a single entity payload from SSE or sequential REST fallback.
  void applyEntityState(Map<String, dynamic> msg, {bool fromSse = false}) {
    final id = '${msg['name_id'] ?? msg['id'] ?? ''}';
    final val = msg['value'];
    final rawState = msg['state'];
    final numVal = _parseFiniteNum(val) ?? _parseFiniteNum(rawState);
    final now = DateTime.now();

    var next = _state.copyWith(
      gotAnyState: true,
      lastSeen: now,
      connStatus: fromSse ? LiveConnStatus.liveSse : _state.connStatus,
    );

    if (id == 'switch/${RyvoConstants.entityRelayLedSync}') {
      // Checked BEFORE the switch/Relay prefix branch: the LED sync
      // switch id also starts with 'switch/Relay '.
      final boolVal = RyvoApiClient.parseSwitchBool(msg);
      final led = (next.relayLed ?? RelayLedConfig()).copyWith(
        sync: boolVal,
      );
      next = next.copyWith(relayLed: led);
    } else if (id.startsWith('switch/Relay ')) {
      final idx = int.tryParse(id.substring('switch/Relay '.length));
      final boolVal = RyvoApiClient.parseSwitchBool(msg);
      if (idx != null &&
          idx >= 1 &&
          idx <= RyvoConstants.switchCount &&
          boolVal != null) {
        final relays = List<bool?>.of(next.relays);
        relays[idx - 1] = boolVal;
        next = next.copyWith(relays: relays);
      }
    } else if (id == 'switch/${RyvoConstants.entityAutoMode}') {
      final boolVal = RyvoApiClient.parseSwitchBool(msg);
      if (boolVal != null) {
        next = next.copyWith(autoMode: boolVal);
      }
    } else if (id == 'text/${RyvoConstants.entitySwitchNames}') {
      final raw = rawState is String && rawState.isNotEmpty
          ? rawState
          : (val is String ? val : '');
      if (raw.isNotEmpty) {
        next = next.copyWith(names: SwitchConfigCodec.parseNames(raw));
      }
    } else if (id == 'number/${RyvoConstants.entityHiddenSwitches}') {
      if (numVal != null) {
        next = next.copyWith(hidden: SwitchConfigCodec.maskToHidden(numVal));
      }
    } else if (id == 'text_sensor/${RyvoConstants.entityActiveTimers}') {
      final raw = rawState is String && rawState.isNotEmpty
          ? rawState
          : (val is String ? val : '[]');
      next = next.copyWith(
        timers: ActiveTimer.parseList(raw),
        timersSyncedAt: now,
      );
    } else if (id.startsWith('text/Routine Slot ')) {
      final idx = int.tryParse(id.substring('text/Routine Slot '.length));
      if (idx != null && idx >= 1 && idx <= RyvoConstants.routineSlotCount) {
        final raw = rawState is String
            ? rawState
            : (val is String ? val : '');
        final slots = List<String>.of(next.routineSlots);
        final defs = List<RoutineDef?>.of(next.routines);
        slots[idx - 1] = raw;
        defs[idx - 1] = RoutineCodec.decode(raw);
        next = next.copyWith(routineSlots: slots, routines: defs);
      }
    } else if (id == 'text_sensor/${RyvoConstants.entityRoutineState}') {
      final raw = rawState is String && rawState.isNotEmpty
          ? rawState
          : (val is String ? val : '');
      final parsed = _parseRoutineState(raw);
      if (parsed != null) {
        next = next.copyWith(routineStatus: parsed);
      }
    } else if (id == 'sensor/Room Temperature') {
      next = next.copyWith(temp: numVal);
    } else if (id == 'sensor/Room Humidity') {
      next = next.copyWith(hum: numVal);
    } else if (id == 'sensor/Room Pressure') {
      next = next.copyWith(press: numVal);
    } else if (id == 'sensor/MQ-2 Voltage') {
      next = next.copyWith(mq2: numVal);
    } else if (id == 'sensor/WiFi Signal') {
      next = next.copyWith(rssi: numVal);
    } else if (id == 'binary_sensor/Motion') {
      final boolVal = RyvoApiClient.parseSwitchBool(msg);
      if (boolVal != null) next = next.copyWith(motion: boolVal);
    } else if (id == 'binary_sensor/BME280 Connected') {
      final boolVal = RyvoApiClient.parseSwitchBool(msg);
      if (boolVal != null) next = next.copyWith(bmeConnected: boolVal);
    } else if (id == 'binary_sensor/MCP23017 Connected') {
      final boolVal = RyvoApiClient.parseSwitchBool(msg);
      if (boolVal != null) next = next.copyWith(mcpConnected: boolVal);
    } else if (id == 'number/${RyvoConstants.entityFanThreshold}') {
      next = next.copyWith(fanThresh: numVal);
    } else if (id == 'number/${RyvoConstants.entityMotionTimeout}') {
      next = next.copyWith(motionTimeout: numVal);
    } else if (id == 'number/${RyvoConstants.entityRelayLedBrightness}') {
      if (numVal != null) {
        final led = (next.relayLed ?? RelayLedConfig()).copyWith(
          brightness: numVal.round(),
        );
        next = next.copyWith(relayLed: led);
      }
    } else if (id == 'number/${RyvoConstants.entityRelayLedMap}') {
      if (numVal != null) {
        final led = (next.relayLed ?? RelayLedConfig()).copyWith(
          mapMask: numVal.round(),
        );
        next = next.copyWith(relayLed: led);
      }
    } else if (_isRelayLedColorId(id)) {
      final parsed = _parseRelayLedColorId(id);
      if (parsed != null) {
        final led = (next.relayLed ?? RelayLedConfig()).withColor(
          parsed.$1,
          on: parsed.$2,
          rgb: numVal?.round() ?? 0,
        );
        next = next.copyWith(relayLed: led);
      }
    }

    _state = next;
    _checkWaiters();
    notifyListeners();
  }

  /// Sequential REST refresh matching `sequentialFallbackRefresh()` in 60_live.js.
  Future<void> sequentialFallbackRefresh() async {
    if (_refreshRunning || _disposed) return;
    if (_usePaired) {
      _refreshRunning = true;
      try {
        final data = await _pairedGetState();
        if (_disposed) return;
        applyPairedState(data);
        if (_state.connStatus != LiveConnStatus.liveSse) {
          _state = _state.copyWith(connStatus: LiveConnStatus.livePolled);
          notifyListeners();
        }
      } on RyvoApiException catch (e) {
        if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
          _handleUnauthorized();
        } else if (!_disposed) {
          _state = _state.copyWith(connStatus: LiveConnStatus.offline);
          notifyListeners();
        }
      } finally {
        _refreshRunning = false;
      }
      return;
    }
    final baseUrl = _baseUrl;
    final pass = _password;
    if (baseUrl == null || pass == null) return;

    _refreshRunning = true;
    final items = <(String, String)>[
      ('text', RyvoConstants.entitySwitchNames),
      ('number', RyvoConstants.entityHiddenSwitches),
      ('switch', 'Relay 1'),
      ('switch', 'Relay 2'),
      ('switch', 'Relay 3'),
      ('switch', 'Relay 4'),
      ('switch', 'Relay 5'),
      ('switch', 'Relay 6'),
      ('switch', 'Relay 7'),
      ('switch', 'Relay 8'),
      ('switch', RyvoConstants.entityAutoMode),
      ('text_sensor', RyvoConstants.entityActiveTimers),
      ('text', 'Routine Slot 1'),
      ('text', 'Routine Slot 2'),
      ('text', 'Routine Slot 3'),
      ('text', 'Routine Slot 4'),
      ('text', 'Routine Slot 5'),
      ('text', 'Routine Slot 6'),
      ('text_sensor', RyvoConstants.entityRoutineState),
      ('binary_sensor', 'BME280 Connected'),
      ('binary_sensor', 'MCP23017 Connected'),
      ('binary_sensor', 'Motion'),
      ('sensor', 'Room Temperature'),
      ('sensor', 'Room Humidity'),
      ('sensor', 'Room Pressure'),
      ('sensor', 'MQ-2 Voltage'),
      ('sensor', 'WiFi Signal'),
      ('number', RyvoConstants.entityFanThreshold),
      ('number', RyvoConstants.entityMotionTimeout),
      ('switch', RyvoConstants.entityRelayLedSync),
      ('number', RyvoConstants.entityRelayLedBrightness),
      ('number', RyvoConstants.entityRelayLedMap),
      for (var i = 0; i < RyvoConstants.switchCount; i++) ...<(
        String,
        String
      )>[
        ('number', RyvoConstants.relayLedColorEntity(i, on: true)),
        ('number', RyvoConstants.relayLedColorEntity(i, on: false)),
      ],
    ];

    try {
      for (final (domain, name) in items) {
        if (_disposed) return;
        final data = await session.api.getEntity(
          baseUrl: baseUrl,
          username: _username,
          password: pass,
          domain: domain,
          entityName: name,
        );
        applyEntityState(<String, dynamic>{
          ...data,
          'name_id': '$domain/$name',
        });
      }
      if (!_disposed && _state.connStatus != LiveConnStatus.liveSse) {
        _state = _state.copyWith(connStatus: LiveConnStatus.livePolled);
        notifyListeners();
      }
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      } else if (!_disposed) {
        _state = _state.copyWith(connStatus: LiveConnStatus.offline);
        notifyListeners();
      }
    } finally {
      _refreshRunning = false;
    }
  }

  /// Toggles a single relay and waits for board confirmation before updating state.
  Future<ActionResult> toggleRelay(int index) async {
    if (index < 0 || index >= RyvoConstants.switchCount) {
      return const ActionResult(ok: false, message: 'Invalid switch channel.');
    }
    if (_state.busy[index] || _state.allBusy) {
      return const ActionResult(ok: false, message: 'Switch is busy.');
    }

    final current = _state.relays[index];
    final targetOn = current != true;
    final res = await _setRelayConfirmed(index, targetOn);
    if (res.ok) {
      _setNotice('Confirmed ${_state.names[index]} ${targetOn ? 'ON' : 'OFF'}');
    }
    return res;
  }

  Future<ActionResult> _setRelayConfirmed(int index, bool turnOn) async {
    if (!_hasTransport) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    final label = _state.names[index];
    final entityName = RyvoConstants.relayNames[index];
    final action = turnOn ? 'turn_on' : 'turn_off';

    _setRelayBusy(index, true);
    try {
      if (_usePaired) {
        await _pairedSendCmd('set_relay', <String, dynamic>{
          'ch': index + 1,
          'state': turnOn,
        });
      } else {
        await session.api.postSwitchAction(
          baseUrl: _baseUrl!,
          username: _username,
          password: _password!,
          entityName: entityName,
          action: action,
        );
      }

      final confirmed = await _confirmEntity(
        domain: 'switch',
        entityName: entityName,
        predicate: (s) => s.relays[index] == turnOn,
      );
      if (!confirmed) {
        final msg = 'Board did not confirm $label ${turnOn ? 'ON' : 'OFF'}.';
        _setError(msg);
        return ActionResult(ok: false, message: msg);
      }
      clearError();
      return ActionResult(ok: true, succeeded: <String>[label]);
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      final msg =
          'Could not ${action.replaceAll('_', ' ')} $label: ${e.message}';
      _setError(msg);
      return ActionResult(ok: false, message: msg);
    } finally {
      _setRelayBusy(index, false);
    }
  }

  /// Sets all 8 relays ON (requires `confirmed: true`) or OFF (presses
  /// `Routine Stop` FIRST to stop any running routine and clear the queue).
  /// Sets a single relay to an explicit ON/OFF target and waits for confirmation.
  Future<ActionResult> setRelay(int index, {required bool turnOn}) async {
    if (index < 0 || index >= RyvoConstants.switchCount) {
      return const ActionResult(ok: false, message: 'Invalid switch channel.');
    }
    if (_state.busy[index] || _state.allBusy) {
      return const ActionResult(ok: false, message: 'Switch is busy.');
    }
    return _setRelayConfirmed(index, turnOn);
  }

  Future<ActionResult> setAllRelays({
    required bool turnOn,
    bool confirmed = false,
  }) async {
    if (turnOn && !confirmed) {
      const msg = 'Turning all 8 switches on requires explicit confirmation.';
      _setError(msg);
      return const ActionResult(ok: false, message: msg);
    }
    if (_state.allBusy) {
      return const ActionResult(
        ok: false,
        message: 'Another all-switch command is already running.',
      );
    }
    if (!_hasTransport) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    if (!turnOn && _usePaired) {
      _state = _state.copyWith(allBusy: true);
      notifyListeners();
      try {
        _setNotice('Sending Routine Stop · confirming all OFF…');
        await _pairedSendCmd('all_off');
        final confirmed = await _confirmFreshEntity(
          domain: 'switch',
          entityName: 'all_off',
          predicate: (s) {
            final rs = s.routineStatus;
            final routinesStopped =
                rs != null && !rs.isRunning && rs.queuedCount == 0;
            final allOff = s.relays.every((r) => r == false);
            return routinesStopped && allOff;
          },
        );
        if (!confirmed) {
          final rs = _state.routineStatus;
          final routinesStopped =
              rs != null && !rs.isRunning && rs.queuedCount == 0;
          final failed = <String>[
            for (var i = 0; i < RyvoConstants.switchCount; i++)
              if (_state.relays[i] != false) _state.names[i],
          ];
          final succeeded = <String>[
            for (var i = 0; i < RyvoConstants.switchCount; i++)
              if (_state.relays[i] == false) _state.names[i],
          ];
          final msg = !routinesStopped
              ? 'Routine Stop could not be confirmed. '
                    'Unconfirmed switches: ${failed.join(', ')}.'
              : 'Board did not confirm OFF for: ${failed.join(', ')}.';
          _setError(msg);
          _setNotice('Action incomplete, check banner', isError: true);
          return ActionResult(
            ok: false,
            message: msg,
            succeeded: succeeded,
            failed: failed,
            routinesStopConfirmed: routinesStopped,
          );
        }
        clearError();
        _setNotice('Confirmed: routines stopped & all 8 OFF');
        return ActionResult(
          ok: true,
          succeeded: List<String>.of(_state.names),
          routinesStopConfirmed: true,
        );
      } on RyvoApiException catch (e) {
        if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
          _handleUnauthorized();
        }
        final msg = 'Could not turn off all switches: ${e.message}';
        _setError(msg);
        return ActionResult(ok: false, message: msg);
      } finally {
        _state = _state.copyWith(allBusy: false);
        notifyListeners();
      }
    }

    _state = _state.copyWith(allBusy: true);
    notifyListeners();

    bool? routineStopConfirmed;
    final succeeded = <String>[];
    final failed = <String>[];
    var abortMsg = '';

    try {
      if (!turnOn) {
        _setNotice('Sending Routine Stop · confirming all OFF…');
        routineStopConfirmed = await _stopRoutinesAndConfirm();
      } else {
        _setNotice('Turning all 8 switches on · awaiting confirmation…');
      }

      for (var i = 0; i < RyvoConstants.switchCount; i++) {
        final label = _state.names[i];
        final res = await _setRelayConfirmed(i, turnOn);
        if (res.ok) {
          succeeded.add(label);
        } else {
          failed.add(label);
          final err = res.message ?? '';
          if (err.contains('timed out') ||
              err.contains('Network error') ||
              err.contains('Login required')) {
            abortMsg = err;
            for (var j = i + 1; j < RyvoConstants.switchCount; j++) {
              failed.add(_state.names[j]);
            }
            break;
          }
        }
      }
    } finally {
      _state = _state.copyWith(allBusy: false);
      notifyListeners();
    }

    if (failed.isNotEmpty) {
      final verb = turnOn ? 'on' : 'off';
      var msg = abortMsg.isNotEmpty
          ? (succeeded.isNotEmpty
                ? 'Confirmed $verb for ${succeeded.join(', ')}, then stopped. $abortMsg'
                : abortMsg)
          : 'Confirmed $verb for ${succeeded.length} switches. '
                'Unconfirmed/failed: ${failed.join(', ')}.';
      if (!turnOn && routineStopConfirmed == false) {
        msg = 'Routine Stop could not be confirmed. $msg';
      }
      _setError(msg);
      _setNotice('Action incomplete, check banner', isError: true);
      return ActionResult(
        ok: false,
        message: msg,
        succeeded: succeeded,
        failed: failed,
        routinesStopConfirmed: routineStopConfirmed,
      );
    }

    if (!turnOn && routineStopConfirmed == false) {
      const msg =
          'All 8 switches confirmed OFF, but Routine Stop could not be confirmed. '
          'Check routines on the board.';
      _setError(msg);
      _setNotice('All 8 OFF · Routine Stop unconfirmed', isError: true);
      return ActionResult(
        ok: false,
        message: msg,
        succeeded: succeeded,
        routinesStopConfirmed: false,
      );
    }

    clearError();
    if (turnOn) {
      _setNotice('Confirmed all 8 switches ON');
    } else {
      _setNotice('Confirmed: routines stopped & all 8 OFF');
    }
    return ActionResult(
      ok: true,
      succeeded: succeeded,
      routinesStopConfirmed: routineStopConfirmed,
    );
  }

  // ---- Timers (atomic Timer Command, serialized queue, board-confirmed) ----

  /// Sets an ESP32 countdown timer. Target `9` = all 8 switches.
  /// Safety rule: target `9` + `turnOn: true` requires `confirmed: true`.
  Future<ActionResult> setTimer({
    required int target,
    required bool turnOn,
    required int seconds,
    bool confirmed = false,
  }) {
    if (target < 1 || target > 9) {
      return Future<ActionResult>.value(
        const ActionResult(ok: false, message: 'Timer target must be 1 to 9.'),
      );
    }
    if (seconds < 1 || seconds > RyvoConstants.routineMaxWaitSeconds) {
      return Future<ActionResult>.value(
        const ActionResult(
          ok: false,
          message: 'Timer duration must be 1 to 86400 seconds.',
        ),
      );
    }
    if (target == 9 && turnOn && !confirmed) {
      const msg = 'Scheduling all 8 switches on requires explicit confirmation.';
      _setError(msg);
      return Future<ActionResult>.value(
        const ActionResult(ok: false, message: msg),
      );
    }

    return _runTimerOp(() async {
      if (!_hasTransport) {
        return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
      }

      final act = turnOn ? 1 : 0;
      _state = _state.copyWith(timersBusy: true);
      notifyListeners();

      try {
        if (_usePaired) {
          await _pairedSendCmd('timer_cmd', <String, dynamic>{
            'cmd': '$target|$act|$seconds',
          });
        } else {
          await session.api.postTextSet(
            baseUrl: _baseUrl!,
            username: _username,
            password: _password!,
            entityName: RyvoConstants.entityTimerCommand,
            value: '$target|$act|$seconds',
          );
        }
        final ok = await _confirmFreshEntity(
          domain: 'text_sensor',
          entityName: RyvoConstants.entityActiveTimers,
          predicate: (s) {
            if (target == 9) {
              for (var ch = 1; ch <= RyvoConstants.switchCount; ch++) {
                if (!s.timers.any(
                  (t) =>
                      t.channel == ch &&
                      t.action == act &&
                      t.remainingSeconds > 0,
                )) {
                  return false;
                }
              }
              return true;
            }
            return s.timers.any(
              (t) =>
                  t.channel == target &&
                  t.action == act &&
                  t.remainingSeconds > 0,
            );
          },
        );
        if (!ok) {
          const msg = 'Board did not confirm the timer.';
          _setError(msg);
          return const ActionResult(ok: false, message: msg);
        }
        clearError();
        final label = target == 9 ? 'All 8 switches' : _state.names[target - 1];
        _setNotice(
          'Confirmed timer: $label ${turnOn ? 'ON' : 'OFF'} in ${formatDuration(seconds)}',
        );
        return const ActionResult(ok: true);
      } on RyvoApiException catch (e) {
        if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
          _handleUnauthorized();
        }
        final msg = 'Could not set timer: ${e.message}';
        _setError(msg);
        return ActionResult(ok: false, message: msg);
      } finally {
        _state = _state.copyWith(timersBusy: false);
        notifyListeners();
      }
    });
  }

  /// Cancels a single switch timer (`1..8`) or all timers (`9`) via atomic POST.
  Future<ActionResult> cancelTimer(int target) {
    if (target < 1 || target > 9) {
      return Future<ActionResult>.value(
        const ActionResult(ok: false, message: 'Timer target must be 1 to 9.'),
      );
    }
    return _runTimerOp(() async {
      if (!_hasTransport) {
        return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
      }

      _state = _state.copyWith(timersBusy: true);
      notifyListeners();

      try {
        if (_usePaired) {
          await _pairedSendCmd('timer_cmd', <String, dynamic>{
            'cmd': '$target|0|0',
          });
        } else {
          await session.api.postTextSet(
            baseUrl: _baseUrl!,
            username: _username,
            password: _password!,
            entityName: RyvoConstants.entityTimerCommand,
            value: '$target|0|0',
          );
        }
        final ok = await _confirmFreshEntity(
          domain: 'text_sensor',
          entityName: RyvoConstants.entityActiveTimers,
          predicate: (s) => target == 9
              ? s.timers.isEmpty
              : !s.timers.any((t) => t.channel == target),
        );
        if (!ok) {
          const msg = 'Board did not confirm timer cancellation.';
          _setError(msg);
          return const ActionResult(ok: false, message: msg);
        }
        clearError();
        _setNotice(target == 9 ? 'Confirmed all timers cancelled' : 'Confirmed timer cancelled');
        return const ActionResult(ok: true);
      } on RyvoApiException catch (e) {
        if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
          _handleUnauthorized();
        }
        final msg = 'Could not cancel timer: ${e.message}';
        _setError(msg);
        return ActionResult(ok: false, message: msg);
      } finally {
        _state = _state.copyWith(timersBusy: false);
        notifyListeners();
      }
    });
  }

  /// Cancels all 8 timers via `Timer Cancel All` button and confirms empty list.
  Future<ActionResult> cancelAllTimers() {
    return _runTimerOp(() async {
      if (!_hasTransport) {
        return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
      }

      _state = _state.copyWith(timersBusy: true);
      notifyListeners();

      try {
        if (_usePaired) {
          await _pairedSendCmd('timer_cancel_all');
        } else {
          await session.api.postButtonPress(
            baseUrl: _baseUrl!,
            username: _username,
            password: _password!,
            buttonPath: RyvoConstants.buttonTimerCancelAll,
          );
        }
        final ok = await _confirmFreshEntity(
          domain: 'text_sensor',
          entityName: RyvoConstants.entityActiveTimers,
          predicate: (s) => s.timers.isEmpty,
        );
        if (!ok) {
          const msg = 'Board did not confirm cancelling all timers.';
          _setError(msg);
          return const ActionResult(ok: false, message: msg);
        }
        clearError();
        _setNotice('Confirmed all timers cancelled');
        return const ActionResult(ok: true);
      } on RyvoApiException catch (e) {
        if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
          _handleUnauthorized();
        }
        final msg = 'Could not cancel timers: ${e.message}';
        _setError(msg);
        return ActionResult(ok: false, message: msg);
      } finally {
        _state = _state.copyWith(timersBusy: false);
        notifyListeners();
      }
    });
  }

  // ---- Routines (NVS slots 1..6, 255-byte cap, board-confirmed) ----

  /// Validates and saves a routine to `Routine Slot 1..6` (`slot == -1` picks
  /// the first empty slot). Confirms via fresh readback against silent drops.
  Future<ActionResult> saveRoutine({
    required int slot,
    required String name,
    required List<RoutineStep> steps,
    String? time,
    int? daysMask,
  }) async {
    final res = RoutineCodec.encode(
      name: name,
      steps: steps,
      time: time,
      daysMask: daysMask,
    );
    if (res.encoded == null) {
      final msg = res.error ?? 'Invalid routine.';
      _setError(msg);
      return ActionResult(ok: false, message: msg);
    }

    var targetSlot = slot;
    if (targetSlot < 0) {
      targetSlot = _state.routines.indexWhere((r) => r == null);
      if (targetSlot < 0) {
        const msg = 'All 6 routine slots are full. Delete one first.';
        _setError(msg);
        return const ActionResult(ok: false, message: msg);
      }
    } else if (targetSlot >= RyvoConstants.routineSlotCount) {
      return const ActionResult(ok: false, message: 'Invalid routine slot.');
    }

    if (!_hasTransport) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    final encoded = res.encoded!;
    final entityName = RyvoConstants.routineSlotEntity(targetSlot);
    _state = _state.copyWith(routineBusy: true);
    notifyListeners();

    try {
      if (_usePaired) {
        await _pairedSendCmd('routine_set', <String, dynamic>{
          'slot': targetSlot + 1,
          'value': encoded,
        });
      } else {
        await session.api.postTextSet(
          baseUrl: _baseUrl!,
          username: _username,
          password: _password!,
          entityName: entityName,
          value: encoded,
        );
      }
      final ok = await _confirmFreshEntity(
        domain: 'text',
        entityName: entityName,
        predicate: (s) => s.routineSlots[targetSlot].trim() == encoded,
      );
      if (!ok) {
        const msg = 'Board did not confirm saving the routine.';
        _setError(msg);
        return const ActionResult(ok: false, message: msg);
      }
      clearError();
      _setNotice('Confirmed routine saved to Ryvo');
      return const ActionResult(ok: true);
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      final msg = 'Could not save routine: ${e.message}';
      _setError(msg);
      return ActionResult(ok: false, message: msg);
    } finally {
      _state = _state.copyWith(routineBusy: false);
      notifyListeners();
    }
  }

  /// Clears `Routine Slot 1..6` and confirms via fresh readback.
  Future<ActionResult> deleteRoutine(int slot) async {
    if (slot < 0 || slot >= RyvoConstants.routineSlotCount) {
      return const ActionResult(ok: false, message: 'Invalid routine slot.');
    }
    if (!_hasTransport) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    final entityName = RyvoConstants.routineSlotEntity(slot);
    _state = _state.copyWith(routineBusy: true);
    notifyListeners();

    try {
      if (_usePaired) {
        await _pairedSendCmd('routine_set', <String, dynamic>{
          'slot': slot + 1,
          'value': '',
        });
      } else {
        await session.api.postTextSet(
          baseUrl: _baseUrl!,
          username: _username,
          password: _password!,
          entityName: entityName,
          value: '',
        );
      }
      final ok = await _confirmFreshEntity(
        domain: 'text',
        entityName: entityName,
        predicate: (s) => s.routineSlots[slot].trim().isEmpty,
      );
      if (!ok) {
        const msg = 'Board did not confirm deleting the routine.';
        _setError(msg);
        return const ActionResult(ok: false, message: msg);
      }
      clearError();
      _setNotice('Confirmed routine deleted');
      return const ActionResult(ok: true);
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      final msg = 'Could not delete routine: ${e.message}';
      _setError(msg);
      return ActionResult(ok: false, message: msg);
    } finally {
      _state = _state.copyWith(routineBusy: false);
      notifyListeners();
    }
  }

  /// Requests a routine run and confirms via fresh `Routine State` readback.
  Future<ActionResult> runRoutine(int slot) async {
    if (slot < 0 || slot >= RyvoConstants.routineSlotCount) {
      return const ActionResult(ok: false, message: 'Invalid routine slot.');
    }
    final def = _state.routines[slot];
    if (def == null) {
      return const ActionResult(ok: false, message: 'That routine slot is empty.');
    }
    if (_state.routineBusy) {
      return const ActionResult(ok: false, message: 'Routine action in progress.');
    }
    if (!_hasTransport) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    final prevQ = _state.routineStatus?.queuedCount ?? 0;
    final wasRunning = _state.routineStatus?.isRunning ?? false;
    _state = _state.copyWith(routineBusy: true);
    notifyListeners();

    try {
      if (_usePaired) {
        await _pairedSendCmd('routine_run', <String, dynamic>{
          'slot': slot + 1,
        });
      } else {
        await session.api.postButtonPress(
          baseUrl: _baseUrl!,
          username: _username,
          password: _password!,
          buttonPath: RyvoConstants.routineRunButtonPath(slot),
        );
      }
      final ok = await _confirmFreshEntity(
        domain: 'text_sensor',
        entityName: RyvoConstants.entityRoutineState,
        predicate: (s) {
          final rs = s.routineStatus;
          if (rs == null) return false;
          if (rs.runningSlot == slot) return true;
          if (rs.queuedCount > prevQ) return true;
          if (wasRunning && rs.isRunning && rs.queuedCount >= 1) return true;
          return false;
        },
      );
      if (!ok) {
        const msg = 'Board did not confirm starting the routine.';
        _setError(msg);
        return const ActionResult(ok: false, message: msg);
      }
      clearError();
      final rs = _state.routineStatus;
      final queued = rs != null && rs.runningSlot != slot && rs.queuedCount > 0;
      _setNotice(queued ? 'Queued "${def.name}"' : 'Confirmed running "${def.name}"');
      return const ActionResult(ok: true);
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      final msg = 'Could not start routine: ${e.message}';
      _setError(msg);
      return ActionResult(ok: false, message: msg);
    } finally {
      _state = _state.copyWith(routineBusy: false);
      notifyListeners();
    }
  }

  /// Stops the running routine AND clears the pending queue.
  Future<ActionResult> stopRoutines() async {
    _state = _state.copyWith(routineBusy: true);
    notifyListeners();
    try {
      final ok = await _stopRoutinesAndConfirm();
      if (!ok) {
        const msg = 'Board did not confirm stopping routines.';
        _setError(msg);
        return const ActionResult(ok: false, message: msg);
      }
      clearError();
      _setNotice('Confirmed routines stopped');
      return const ActionResult(ok: true);
    } finally {
      _state = _state.copyWith(routineBusy: false);
      notifyListeners();
    }
  }

  /// Clears only the pending queue (running routine continues).
  Future<ActionResult> cancelRoutineQueue() async {
    if (!_hasTransport) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    _state = _state.copyWith(routineBusy: true);
    notifyListeners();
    try {
      if (_usePaired) {
        await _pairedSendCmd('routine_queue_cancel');
      } else {
        await session.api.postButtonPress(
          baseUrl: _baseUrl!,
          username: _username,
          password: _password!,
          buttonPath: RyvoConstants.buttonRoutineQueueCancel,
        );
      }
      final ok = await _confirmFreshEntity(
        domain: 'text_sensor',
        entityName: RyvoConstants.entityRoutineState,
        predicate: (s) {
          final rs = s.routineStatus;
          return rs != null && rs.queuedCount == 0;
        },
      );
      if (!ok) {
        const msg = 'Board did not confirm clearing the routine queue.';
        _setError(msg);
        return const ActionResult(ok: false, message: msg);
      }
      clearError();
      _setNotice('Confirmed routine queue cleared');
      return const ActionResult(ok: true);
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      final msg = 'Could not clear routine queue: ${e.message}';
      _setError(msg);
      return ActionResult(ok: false, message: msg);
    } finally {
      _state = _state.copyWith(routineBusy: false);
      notifyListeners();
    }
  }

  Future<bool> _stopRoutinesAndConfirm() async {
    if (!_hasTransport) return false;
    try {
      if (_usePaired) {
        await _pairedSendCmd('routine_stop');
      } else {
        await session.api.postButtonPress(
          baseUrl: _baseUrl!,
          username: _username,
          password: _password!,
          buttonPath: RyvoConstants.buttonRoutineStop,
        );
      }
      return await _confirmFreshEntity(
        domain: 'text_sensor',
        entityName: RyvoConstants.entityRoutineState,
        predicate: (s) {
          final rs = s.routineStatus;
          return rs != null && !rs.isRunning && rs.queuedCount == 0;
        },
      );
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      return false;
    }
  }

  /// Sets Auto Mode to an explicit ON/OFF target and waits for board confirmation.
  Future<ActionResult> setAutoMode({required bool on}) async {
    if (_state.autoBusy || _state.allBusy) {
      return const ActionResult(ok: false, message: 'Auto Mode is busy.');
    }
    if (!_hasTransport) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    final action = on ? 'turn_on' : 'turn_off';
    final alreadyMatches = _state.autoMode == on;
    _state = _state.copyWith(autoBusy: true);
    notifyListeners();

    try {
      if (_usePaired) {
        await _pairedSendCmd('set_auto_mode', <String, dynamic>{'state': on});
      } else {
        await session.api.postSwitchAction(
          baseUrl: _baseUrl!,
          username: _username,
          password: _password!,
          entityName: RyvoConstants.entityAutoMode,
          action: action,
        );
      }
      final confirmed = await _confirmEntity(
        domain: 'switch',
        entityName: RyvoConstants.entityAutoMode,
        predicate: (s) => s.autoMode == on,
        requireFresh: alreadyMatches,
      );
      if (!confirmed) {
        final msg = 'Board did not confirm Auto Mode ${on ? 'ON' : 'OFF'}.';
        _setError(msg);
        return ActionResult(ok: false, message: msg);
      }
      clearError();
      _setNotice('Confirmed Auto Mode ${on ? 'ON' : 'OFF'}');
      return const ActionResult(ok: true);
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      final msg = 'Could not update Auto Mode: ${e.message}';
      _setError(msg);
      return ActionResult(ok: false, message: msg);
    } finally {
      _state = _state.copyWith(autoBusy: false);
      notifyListeners();
    }
  }

  /// Toggles Auto Mode and waits for board confirmation.
  Future<ActionResult> toggleAutoMode() async {
    if (_state.autoBusy || _state.allBusy) {
      return const ActionResult(ok: false, message: 'Auto Mode is busy.');
    }
    final targetOn = _state.autoMode != true;
    return setAutoMode(on: targetOn);
  }

  // -------------------------------------------------------------------
  // Relay LED Synchronisation: configuration writes, all through the
  // authenticated REST layer with board-confirmed readback. These are
  // the capability methods any client (settings UI, June) must use -
  // there is no other way to change LED behaviour.
  // -------------------------------------------------------------------

  /// Enables or disables global relay-to-LED synchronisation.
  ///
  /// No optimistic flip: displayed state changes only when the board's
  /// readback confirms it (controller safety rule 4).
  Future<ActionResult> setRelayLedSync({required bool on}) =>
      _runRelayLedOp(() async {
        if (!_hasTransport) {
          return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
        }
        final alreadyMatches = _state.relayLed?.sync == on;
        try {
          if (_usePaired) {
            await _pairedSendCmd(
              'set_relay_led_sync',
              <String, dynamic>{'state': on},
            );
          } else {
            await session.api.postSwitchAction(
              baseUrl: _baseUrl!,
              username: _username,
              password: _password!,
              entityName: RyvoConstants.entityRelayLedSync,
              action: on ? 'turn_on' : 'turn_off',
            );
          }
          final confirmed = await _confirmEntity(
            domain: 'switch',
            entityName: RyvoConstants.entityRelayLedSync,
            predicate: (s) => s.relayLed?.sync == on,
            requireFresh: alreadyMatches,
          );
          if (!confirmed) {
            final msg =
                'Board did not confirm Relay LED Sync ${on ? 'ON' : 'OFF'}.';
            _setError(msg);
            return ActionResult(ok: false, message: msg);
          }
          clearError();
          _setNotice('Confirmed Relay LED Sync ${on ? 'ON' : 'OFF'}');
          return const ActionResult(ok: true);
        } on RyvoApiException catch (e) {
          if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
            _handleUnauthorized();
          }
          final msg = 'Could not update Relay LED Sync: ${e.message}';
          _setError(msg);
          return ActionResult(ok: false, message: msg);
        }
      });

  /// Sets global LED brightness in percent (0-100).
  Future<ActionResult> setRelayLedBrightness(int value) => _runRelayLedOp(
    () => _setRelayLedNumber(
      entityName: RyvoConstants.entityRelayLedBrightness,
      value: value.clamp(0, RyvoConstants.relayLedBrightnessMax),
      stateOf: (led) => led?.brightness,
    ),
  );

  /// Enables or disables one relay's LED mapping (bit in the map mask).
  ///
  /// When the current mask has not been received yet (`null`), reads
  /// `Relay LED Map` from the board first so unknown channels are never
  /// overwritten with a guessed default.
  Future<ActionResult> setRelayLedEnabled(
    int channel, {
    required bool enabled,
  }) => _runRelayLedOp(() async {
    if (channel < 0 || channel >= RyvoConstants.switchCount) {
      return const ActionResult(ok: false, message: 'Invalid LED channel.');
    }
    if (!_hasTransport) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }
    int? mask = _state.relayLed?.mapMask;
    if (mask == null) {
      try {
        if (_usePaired) {
          final data = await _pairedGetState();
          applyPairedState(data);
        } else {
          final data = await session.api.getEntity(
            baseUrl: _baseUrl!,
            username: _username,
            password: _password!,
            domain: 'number',
            entityName: RyvoConstants.entityRelayLedMap,
          );
          applyEntityState(<String, dynamic>{
            ...data,
            'name_id': 'number/${RyvoConstants.entityRelayLedMap}',
          });
        }
        mask = _state.relayLed?.mapMask;
      } on RyvoApiException catch (e) {
        if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
          _handleUnauthorized();
        }
        final msg = 'Could not read Relay LED Map: ${e.message}';
        _setError(msg);
        return ActionResult(ok: false, message: msg);
      }
      if (mask == null) {
        const msg = 'Could not read current Relay LED Map from the board.';
        _setError(msg);
        return const ActionResult(ok: false, message: msg);
      }
    }
    final next = enabled
        ? (mask | (1 << channel)) & 0xFF
        : (mask & ~(1 << channel)) & 0xFF;
    return _setRelayLedNumber(
      entityName: RyvoConstants.entityRelayLedMap,
      value: next.clamp(0, 255),
      stateOf: (led) => led?.mapMask,
    );
  });

  /// Writes the whole per-LED mapping mask (bit N = LED N+1 enabled).
  Future<ActionResult> setRelayLedMap(int mask) => _runRelayLedOp(
    () => _setRelayLedNumber(
      entityName: RyvoConstants.entityRelayLedMap,
      value: mask.clamp(0, 255),
      stateOf: (led) => led?.mapMask,
    ),
  );

  /// Sets one LED's ON or OFF colour, packed 0x00RRGGBB.
  Future<ActionResult> setRelayLedColor(
    int channel, {
    required bool on,
    required int rgb,
  }) => _runRelayLedOp(() async {
    if (channel < 0 || channel >= RyvoConstants.switchCount) {
      return const ActionResult(ok: false, message: 'Invalid LED channel.');
    }
    return _setRelayLedNumber(
      entityName: RyvoConstants.relayLedColorEntity(channel, on: on),
      value: rgb.clamp(0, RyvoConstants.relayLedColorMax),
      stateOf: (led) => on ? led?.onColors[channel] : led?.offColors[channel],
    );
  });

  /// Shared write path: authenticated POST, board-confirmed readback,
  /// honest failure reporting. No optimistic state mutation.
  Future<ActionResult> _setRelayLedNumber({
    required String entityName,
    required int value,
    required int? Function(RelayLedConfig?) stateOf,
  }) async {
    if (!_hasTransport) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }
    final alreadyMatches = stateOf(_state.relayLed) == value;
    try {
      if (_usePaired) {
        if (entityName == RyvoConstants.entityRelayLedBrightness) {
          await _pairedSendCmd(
            'set_relay_led_brightness',
            <String, dynamic>{'value': value},
          );
        } else if (entityName == RyvoConstants.entityRelayLedMap) {
          await _pairedSendCmd(
            'set_relay_led_map',
            <String, dynamic>{'mask': value},
          );
        } else {
          final parsed = _parseRelayLedColorId('number/$entityName');
          if (parsed == null) {
            return const ActionResult(
              ok: false,
              message: 'Invalid Relay LED entity.',
            );
          }
          await _pairedSendCmd('set_relay_led_color', <String, dynamic>{
            'ch': parsed.$1 + 1,
            'on': parsed.$2,
            'rgb': value,
          });
        }
      } else {
        await session.api.postNumberSet(
          baseUrl: _baseUrl!,
          username: _username,
          password: _password!,
          entityName: entityName,
          value: value,
        );
      }
      final confirmed = await _confirmEntity(
        domain: 'number',
        entityName: entityName,
        predicate: (s) => stateOf(s.relayLed) == value,
        requireFresh: alreadyMatches,
      );
      if (!confirmed) {
        final msg = 'Board did not confirm $entityName = $value.';
        _setError(msg);
        return ActionResult(ok: false, message: msg);
      }
      clearError();
      _setNotice('Confirmed $entityName = $value');
      return const ActionResult(ok: true);
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      final msg = 'Could not update $entityName: ${e.message}';
      _setError(msg);
      return ActionResult(ok: false, message: msg);
    }
  }

  /// Adjusts Fan Temp Threshold or Motion Light Timeout and waits for readback.
  Future<ActionResult> adjustNumber({    required String entityName,
    required double delta,
    required double minVal,
    required double maxVal,
  }) async {
    if (!_hasTransport) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    final isFan = entityName == RyvoConstants.entityFanThreshold;
    final current = isFan ? _state.fanThresh : _state.motionTimeout;
    final fallback = isFan ? 28.0 : 60.0;
    final base = (current != null && current.isFinite) ? current : fallback;
    final next = ((base + delta).clamp(minVal, maxVal) * 10).round() / 10.0;

    _state = isFan
        ? _state.copyWith(fanThreshBusy: true)
        : _state.copyWith(motionTimeoutBusy: true);
    notifyListeners();

    try {
      if (_usePaired) {
        await _pairedSendCmd('set_threshold', <String, dynamic>{
          'which': isFan ? 'fan_temp' : 'motion_timeout',
          'value': next,
        });
      } else {
        await session.api.postNumberSet(
          baseUrl: _baseUrl!,
          username: _username,
          password: _password!,
          entityName: entityName,
          value: next,
        );
      }
      final confirmed = await _confirmEntity(
        domain: 'number',
        entityName: entityName,
        predicate: (s) {
          final actual = isFan ? s.fanThresh : s.motionTimeout;
          return actual != null && (actual - next).abs() < 0.05;
        },
      );
      if (!confirmed) {
        final msg = 'Board did not confirm $entityName = $next.';
        _setError(msg);
        return ActionResult(ok: false, message: msg);
      }
      clearError();
      _setNotice('Saved $entityName');
      return const ActionResult(ok: true);
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      final msg = 'Could not update $entityName: ${e.message}';
      _setError(msg);
      return ActionResult(ok: false, message: msg);
    } finally {
      _state = isFan
          ? _state.copyWith(fanThreshBusy: false)
          : _state.copyWith(motionTimeoutBusy: false);
      notifyListeners();
    }
  }

  /// Saves the room display name to NVS (`set_room_name`) in paired mode and confirms readback.
  Future<ActionResult> setRoomName(String rawName) async {
    final clean = rawName.trim();
    if (clean.isEmpty ||
        utf8.encode(clean).length > 40 ||
        RegExp(r'[\u0000-\u001F\u007F]').hasMatch(clean)) {
      const msg = 'Enter a valid room name (1 to 40 bytes).';
      _setError(msg);
      return const ActionResult(ok: false, message: msg);
    }
    if (!_usePaired) {
      return const ActionResult(
        ok: false,
        message: 'Room name persistence requires paired firmware.',
      );
    }
    final expectedTitle = clean
        .replaceFirst(RegExp(r'^Ryvo\s+', caseSensitive: false), '')
        .trim();
    final want = expectedTitle.isNotEmpty ? expectedTitle : clean;
    try {
      await _pairedSendCmd('set_room_name', <String, dynamic>{'name': clean});
      final confirmed = await _confirmFreshEntity(
        domain: 'text',
        entityName: 'room_name',
        predicate: (s) => (s.roomTitle ?? '').trim() == want,
      );
      if (!confirmed) {
        const msg = 'Board did not confirm saving the room name.';
        _setError(msg);
        return const ActionResult(ok: false, message: msg);
      }
      await session.updateDeviceName(clean);
      clearError();
      _setNotice('Saved room name "$clean"');
      return const ActionResult(ok: true);
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      final msg = "Couldn't save room name: ${e.message}";
      _setError(msg);
      return ActionResult(ok: false, message: msg);
    }
  }

  /// Validates the 200-byte UTF-8 cap, writes Switch Names, and confirms readback.
  Future<ActionResult> saveSwitchNames(List<String> draftNames) async {
    final encoded = SwitchConfigCodec.encodeNames(draftNames);
    final lengthErr = SwitchConfigCodec.validateNamesByteLength(encoded);
    if (lengthErr != null) {
      _setError(lengthErr);
      _setNotice('Names too long (200-byte max)', isError: true);
      return ActionResult(ok: false, message: lengthErr);
    }
    final expectedList = SwitchConfigCodec.parseNames(encoded);
    if (!_hasTransport) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    try {
      if (_usePaired) {
        await _pairedSendCmd('save_switches', <String, dynamic>{
          'names': encoded,
        });
      } else {
        await session.api.postTextSet(
          baseUrl: _baseUrl!,
          username: _username,
          password: _password!,
          entityName: RyvoConstants.entitySwitchNames,
          value: encoded,
        );
      }
      final confirmed = await _confirmFreshEntity(
        domain: 'text',
        entityName: RyvoConstants.entitySwitchNames,
        predicate: (s) {
          for (var i = 0; i < RyvoConstants.switchCount; i++) {
            if (s.names[i] != expectedList[i]) return false;
          }
          return true;
        },
      );
      if (!confirmed) {
        const msg =
            'Board did not confirm the saved switch names. '
            'Check UTF-8 length and connection.';
        _setError(msg);
        return const ActionResult(ok: false, message: msg);
      }
      clearError();
      _setNotice('Saved switch names to Ryvo');
      return const ActionResult(ok: true);
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      final msg = "Couldn't save switch names: ${e.message}";
      _setError(msg);
      return ActionResult(ok: false, message: msg);
    }
  }

  /// Writes the 8-bit `Hidden Switches` mask (0..255) and confirms readback.
  Future<ActionResult> saveHiddenSwitches(List<bool> hidden) async {
    final mask = SwitchConfigCodec.hiddenToMask(hidden);
    if (!_hasTransport) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    try {
      if (_usePaired) {
        await _pairedSendCmd('save_switches', <String, dynamic>{
          'hidden': mask,
        });
      } else {
        await session.api.postNumberSet(
          baseUrl: _baseUrl!,
          username: _username,
          password: _password!,
          entityName: RyvoConstants.entityHiddenSwitches,
          value: mask,
        );
      }
      final confirmed = await _confirmFreshEntity(
        domain: 'number',
        entityName: RyvoConstants.entityHiddenSwitches,
        predicate: (s) => SwitchConfigCodec.hiddenToMask(s.hidden) == mask,
      );
      if (!confirmed) {
        const msg = 'Board did not confirm the switch visibility change.';
        _setError(msg);
        return const ActionResult(ok: false, message: msg);
      }
      clearError();
      _setNotice('Saved switch visibility to Ryvo');
      return const ActionResult(ok: true);
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      final msg = "Couldn't save switch visibility: ${e.message}";
      _setError(msg);
      return ActionResult(ok: false, message: msg);
    }
  }

  /// Always performs at least one fresh GET after a mutating POST so a stale
  /// pre-command snapshot can never masquerade as confirmation.
  Future<bool> _confirmFreshEntity({
    required String domain,
    required String entityName,
    required bool Function(RoomState s) predicate,
  }) async {
    if (!_hasTransport) return false;
    final deadline = DateTime.now().add(confirmTimeout);
    while (!_disposed) {
      try {
        if (_usePaired) {
          final data = await _pairedGetState();
          if (_disposed) return false;
          applyPairedState(data);
        } else {
          final data = await session.api.getEntity(
            baseUrl: _baseUrl!,
            username: _username,
            password: _password!,
            domain: domain,
            entityName: entityName,
          );
          if (_disposed) return false;
          applyEntityState(<String, dynamic>{
            ...data,
            'name_id': '$domain/$entityName',
          });
        }
        if (predicate(_state)) return true;
      } on RyvoApiException catch (e) {
        if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
          _handleUnauthorized();
          return false;
        }
      }
      if (!DateTime.now().isBefore(deadline)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 220));
    }
    return false;
  }

  /// Waits for SSE `state` OR follow-up `GET` readback to match `predicate`.
  ///
  /// When [requireFresh] is true, never short-circuits on cached state:
  /// always performs a fresh `GET` readback (while still accepting a live
  /// SSE state event that arrives during the wait).
  Future<bool> _confirmEntity({
    required String domain,
    required String entityName,
    required bool Function(RoomState s) predicate,
    bool requireFresh = false,
  }) async {
    if (!requireFresh && predicate(_state)) return true;
    final waiter = _StateWaiter(predicate);
    _waiters.add(waiter);
    final myEpoch = ++_confirmPollEpoch;
    final deadline = DateTime.now().add(confirmTimeout);

    unawaited(() async {
      var first = true;
      while (!waiter.completer.isCompleted &&
          !_disposed &&
          DateTime.now().isBefore(deadline) &&
          myEpoch == _confirmPollEpoch) {
        if (!first || !requireFresh) {
          await Future<void>.delayed(const Duration(milliseconds: 220));
        }
        first = false;
        if (waiter.completer.isCompleted || _disposed) return;
        if (!_hasTransport) break;
        try {
          if (_usePaired) {
            final data = await _pairedGetState();
            if (!_disposed) applyPairedState(data);
          } else {
            final data = await session.api.getEntity(
              baseUrl: _baseUrl!,
              username: _username,
              password: _password!,
              domain: domain,
              entityName: entityName,
            );
            if (!_disposed) {
              applyEntityState(<String, dynamic>{
                ...data,
                'name_id': '$domain/$entityName',
              });
            }
          }
        } on RyvoApiException catch (e) {
          if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
            _handleUnauthorized();
            break;
          }
        } catch (_) {}
      }
      if (!waiter.completer.isCompleted) {
        waiter.completer.complete(false);
      }
    }());

    try {
      return await waiter.completer.future.timeout(
        confirmTimeout + const Duration(milliseconds: 150),
        onTimeout: () => false,
      );
    } finally {
      _waiters.remove(waiter);
    }
  }

  void _checkWaiters() {
    for (final w in List<_StateWaiter>.of(_waiters)) {
      if (!w.completer.isCompleted && w.predicate(_state)) {
        w.completer.complete(true);
      }
    }
  }

  void _setRelayBusy(int index, bool isBusy) {
    final busy = List<bool>.of(_state.busy);
    busy[index] = isBusy;
    _state = _state.copyWith(busy: busy);
    notifyListeners();
  }

  static double? _parseFiniteNum(Object? raw) {
    if (raw is num) return raw.isFinite ? raw.toDouble() : null;
    if (raw is String) {
      final parsed = double.tryParse(raw.trim());
      return (parsed != null && parsed.isFinite) ? parsed : null;
    }
    return null;
  }

  static RoutineRunStatus? _parseRoutineState(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final obj = jsonDecode(raw);
      if (obj is! Map<String, dynamic>) return null;
      final sync = obj['sync'] == 1
          ? true
          : (obj['sync'] == 0 ? false : null);
      final clk = obj['clk'] is String ? obj['clk'] as String : '';
      final qRaw = obj['q'];
      final q = qRaw is num && qRaw.isFinite ? qRaw.round().clamp(0, 8) : 0;
      final run = obj['run'];
      int? slot;
      String runName = '';
      var step = 0;
      var total = 0;
      var waitSec = 0;
      if (run is Map<String, dynamic>) {
        final sRaw = run['slot'];
        if (sRaw is num && sRaw.isFinite) {
          final s = sRaw.round();
          if (s >= 0 && s < RyvoConstants.routineSlotCount) {
            slot = s;
            runName = '${run['name'] ?? ''}';
            final stRaw = run['step'];
            final ofRaw = run['of'];
            final wRaw = run['wait'];
            step = stRaw is num && stRaw.isFinite ? stRaw.round() : 0;
            total = ofRaw is num && ofRaw.isFinite ? ofRaw.round() : 0;
            waitSec = wRaw is num && wRaw.isFinite ? wRaw.round() : 0;
          }
        }
      }
      return RoutineRunStatus(
        synced: sync,
        clock: clk,
        queuedCount: q,
        runningSlot: slot,
        runningName: runName,
        runningStep: step,
        runningOf: total,
        runningWaitSeconds: waitSec,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stopWatchdogs();
    for (final w in _waiters) {
      if (!w.completer.isCompleted) w.completer.complete(false);
    }
    _waiters.clear();
    unawaited(_eventsSub?.cancel());
    unawaited(_unauthSub?.cancel());
    unawaited(_discSub?.cancel());
    sse.disconnect();
    super.dispose();
  }
}
