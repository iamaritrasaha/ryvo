import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/core/switch_config_codec.dart';
import 'package:ryvo/data/room_state.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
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

/// Manages live SSE state, fallback polling, and board-confirmed Stage 2 controls.
///
/// Safety rules enforced at this layer (not only in UI widgets):
/// 1. `setAllRelays(turnOn: true)` refuses to execute unless `confirmed: true`.
/// 2. `setAllRelays(turnOn: false)` presses `Routine Stop` BEFORE switching
///    relays off, confirms `Routine State` is idle/empty, and reports loudly if
///    stopping routines could not be confirmed (while still turning relays off).
/// 3. No control reports success or mutates displayed entity state until the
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
      if (_disposed) return;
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
  bool _disposed = false;
  int _confirmPollEpoch = 0;
  final List<_StateWaiter> _waiters = <_StateWaiter>[];

  RoomState get state => _state;
  String? get errorMessage => _errorMessage;
  String? get noticeMessage => _noticeMessage;
  bool get noticeIsError => _noticeIsError;

  String? get _baseUrl => session.node?.baseUrl;
  String get _username => session.savedUsername;
  String? get _password => session.sessionPassword;

  /// Starts the authenticated SSE stream and staleness watchdogs.
  void start() {
    if (_started || _disposed) return;
    final baseUrl = _baseUrl;
    final pass = _password;
    if (baseUrl == null || pass == null) return;
    _started = true;

    sse.connect(baseUrl: baseUrl, username: _username, password: pass);

    if (enableTimers) {
      _firstFallbackTimer = Timer(RyvoConstants.fallbackFirstWait, () {
        if (!_disposed && !_state.gotAnyState) {
          unawaited(sequentialFallbackRefresh());
        }
      });
      _staleTimer = Timer.periodic(RyvoConstants.stalePollInterval, (_) {
        if (_disposed) return;
        final last = _state.lastSeen;
        if (last != null &&
            DateTime.now().difference(last) > RyvoConstants.sseStaleAfter) {
          _state = _state.copyWith(connStatus: LiveConnStatus.offline);
          notifyListeners();
          sse.kick();
        }
      });
    }
  }

  /// Called when the app returns to the foreground (zombie SSE revival).
  void handleAppResumed() {
    if (_disposed || !_started) return;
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
    }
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

    if (id.startsWith('switch/Relay ')) {
      final idx = int.tryParse(id.substring('switch/Relay '.length));
      final boolVal = RyvoApiClient.parseSwitchBool(msg);
      if (idx != null && idx >= 1 && idx <= RyvoConstants.switchCount && boolVal != null) {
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
    }

    _state = next;
    _checkWaiters();
    notifyListeners();
  }

  /// Sequential REST refresh matching `sequentialFallbackRefresh()` in 60_live.js.
  Future<void> sequentialFallbackRefresh() async {
    if (_refreshRunning || _disposed) return;
    final baseUrl = _baseUrl;
    final pass = _password;
    if (baseUrl == null || pass == null) return;

    _refreshRunning = true;
    const items = <(String, String)>[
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
    final baseUrl = _baseUrl;
    final pass = _password;
    if (baseUrl == null || pass == null) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    final label = _state.names[index];
    final entityName = RyvoConstants.relayNames[index];
    final action = turnOn ? 'turn_on' : 'turn_off';

    _setRelayBusy(index, true);
    try {
      await session.api.postSwitchAction(
        baseUrl: baseUrl,
        username: _username,
        password: pass,
        entityName: entityName,
        action: action,
      );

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
    final baseUrl = _baseUrl;
    final pass = _password;
    if (baseUrl == null || pass == null) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    _state = _state.copyWith(allBusy: true);
    notifyListeners();

    bool? routineStopConfirmed;
    final succeeded = <String>[];
    final failed = <String>[];
    var abortMsg = '';

    try {
      if (!turnOn) {
        // Safety rule (user decision #1): All Off stops running AND queued
        // routines via `Routine Stop` BEFORE switching relays off.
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
      _setNotice('Action incomplete — check banner', isError: true);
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

  Future<bool> _stopRoutinesAndConfirm() async {
    final baseUrl = _baseUrl;
    final pass = _password;
    if (baseUrl == null || pass == null) return false;
    try {
      await session.api.postButtonPress(
        baseUrl: baseUrl,
        username: _username,
        password: pass,
        buttonPath: RyvoConstants.buttonRoutineStop,
      );
      // Always perform at least one fresh GET after Routine Stop so a stale
      // pre-press idle snapshot can never pass as confirmation.
      final deadline = DateTime.now().add(confirmTimeout);
      while (!_disposed) {
        final data = await session.api.getEntity(
          baseUrl: baseUrl,
          username: _username,
          password: pass,
          domain: 'text_sensor',
          entityName: RyvoConstants.entityRoutineState,
        );
        if (_disposed) return false;
        applyEntityState(<String, dynamic>{
          ...data,
          'name_id': 'text_sensor/${RyvoConstants.entityRoutineState}',
        });
        final rs = _state.routineStatus;
        if (rs != null && !rs.isRunning && rs.queuedCount == 0) {
          return true;
        }
        if (!DateTime.now().isBefore(deadline)) {
          return false;
        }
        await Future<void>.delayed(const Duration(milliseconds: 220));
      }
      return false;
    } on RyvoApiException catch (e) {
      if (e.kind == RyvoAuthErrorKind.invalidCredentials) {
        _handleUnauthorized();
      }
      return false;
    }
  }

  /// Toggles Auto Mode and waits for board confirmation.
  Future<ActionResult> toggleAutoMode() async {
    if (_state.autoBusy || _state.allBusy) {
      return const ActionResult(ok: false, message: 'Auto Mode is busy.');
    }
    final baseUrl = _baseUrl;
    final pass = _password;
    if (baseUrl == null || pass == null) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    final targetOn = _state.autoMode != true;
    final action = targetOn ? 'turn_on' : 'turn_off';
    _state = _state.copyWith(autoBusy: true);
    notifyListeners();

    try {
      await session.api.postSwitchAction(
        baseUrl: baseUrl,
        username: _username,
        password: pass,
        entityName: RyvoConstants.entityAutoMode,
        action: action,
      );
      final confirmed = await _confirmEntity(
        domain: 'switch',
        entityName: RyvoConstants.entityAutoMode,
        predicate: (s) => s.autoMode == targetOn,
      );
      if (!confirmed) {
        final msg =
            'Board did not confirm Auto Mode ${targetOn ? 'ON' : 'OFF'}.';
        _setError(msg);
        return ActionResult(ok: false, message: msg);
      }
      clearError();
      _setNotice('Confirmed Auto Mode ${targetOn ? 'ON' : 'OFF'}');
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

  /// Adjusts Fan Temp Threshold or Motion Light Timeout and waits for readback.
  Future<ActionResult> adjustNumber({
    required String entityName,
    required double delta,
    required double minVal,
    required double maxVal,
  }) async {
    final baseUrl = _baseUrl;
    final pass = _password;
    if (baseUrl == null || pass == null) {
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
      await session.api.postNumberSet(
        baseUrl: baseUrl,
        username: _username,
        password: pass,
        entityName: entityName,
        value: next,
      );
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
    final baseUrl = _baseUrl;
    final pass = _password;
    if (baseUrl == null || pass == null) {
      return const ActionResult(ok: false, message: 'Not connected to Ryvo.');
    }

    try {
      await session.api.postTextSet(
        baseUrl: baseUrl,
        username: _username,
        password: pass,
        entityName: RyvoConstants.entitySwitchNames,
        value: encoded,
      );
      final confirmed = await _confirmEntity(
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

  /// Waits for SSE `state` OR follow-up `GET` readback to match `predicate`.
  Future<bool> _confirmEntity({
    required String domain,
    required String entityName,
    required bool Function(RoomState s) predicate,
  }) async {
    if (predicate(_state)) return true;
    final waiter = _StateWaiter(predicate);
    _waiters.add(waiter);
    final myEpoch = ++_confirmPollEpoch;
    final deadline = DateTime.now().add(confirmTimeout);

    unawaited(() async {
      while (!waiter.completer.isCompleted &&
          !_disposed &&
          DateTime.now().isBefore(deadline) &&
          myEpoch <= _confirmPollEpoch) {
        await Future<void>.delayed(const Duration(milliseconds: 220));
        if (waiter.completer.isCompleted || _disposed) return;
        final baseUrl = _baseUrl;
        final pass = _password;
        if (baseUrl == null || pass == null) break;
        try {
          final data = await session.api.getEntity(
            baseUrl: baseUrl,
            username: _username,
            password: pass,
            domain: domain,
            entityName: entityName,
          );
          if (!_disposed) {
            applyEntityState(<String, dynamic>{
              ...data,
              'name_id': '$domain/$entityName',
            });
          }
        } catch (_) {
          // Keep polling until deadline in case SSE arrives or board recovers.
        }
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
      if (run is Map<String, dynamic>) {
        final sRaw = run['slot'];
        if (sRaw is num && sRaw.isFinite) {
          final s = sRaw.round();
          if (s >= 0 && s < 6) {
            slot = s;
            runName = '${run['name'] ?? ''}';
          }
        }
      }
      return RoutineRunStatus(
        synced: sync,
        clock: clk,
        queuedCount: q,
        runningSlot: slot,
        runningName: runName,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _firstFallbackTimer?.cancel();
    _staleTimer?.cancel();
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
