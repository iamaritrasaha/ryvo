import 'package:ryvo/core/ryvo_constants.dart';

/// Live connection state matching the web UI's `conn` pill.
enum LiveConnStatus { connecting, liveSse, livePolled, reconnecting, offline }

/// Parsed payload from ESPHome `text_sensor/Routine State`.
class RoutineRunStatus {
  const RoutineRunStatus({
    required this.synced,
    required this.clock,
    required this.queuedCount,
    required this.runningSlot,
    required this.runningName,
  });

  final bool? synced;
  final String clock;
  final int queuedCount;
  final int? runningSlot;
  final String runningName;

  bool get isRunning => runningSlot != null;
}

/// Immutable snapshot of all Stage 2 room state received from the ESP32.
class RoomState {
  RoomState({
    List<bool?>? relays,
    List<bool>? busy,
    List<String>? names,
    List<bool>? hidden,
    this.autoMode,
    this.autoBusy = false,
    this.temp,
    this.hum,
    this.press,
    this.mq2,
    this.motion,
    this.rssi,
    this.bmeConnected,
    this.mcpConnected,
    this.fanThresh,
    this.fanThreshBusy = false,
    this.motionTimeout,
    this.motionTimeoutBusy = false,
    this.uptimeSeconds,
    this.roomTitle,
    this.routineStatus,
    this.allBusy = false,
    this.connStatus = LiveConnStatus.connecting,
    this.gotAnyState = false,
    this.lastSeen,
  }) : relays = List<bool?>.unmodifiable(
         relays ?? List<bool?>.filled(RyvoConstants.switchCount, null),
       ),
       busy = List<bool>.unmodifiable(
         busy ?? List<bool>.filled(RyvoConstants.switchCount, false),
       ),
       names = List<String>.unmodifiable(
         names ?? RyvoConstants.defaultSwitchNames,
       ),
       hidden = List<bool>.unmodifiable(
         hidden ?? List<bool>.filled(RyvoConstants.switchCount, false),
       );

  final List<bool?> relays;
  final List<bool> busy;
  final List<String> names;
  final List<bool> hidden;
  final bool? autoMode;
  final bool autoBusy;
  final double? temp;
  final double? hum;
  final double? press;
  final double? mq2;
  final bool? motion;
  final double? rssi;
  final bool? bmeConnected;
  final bool? mcpConnected;
  final double? fanThresh;
  final bool fanThreshBusy;
  final double? motionTimeout;
  final bool motionTimeoutBusy;
  final int? uptimeSeconds;
  final String? roomTitle;
  final RoutineRunStatus? routineStatus;
  final bool allBusy;
  final LiveConnStatus connStatus;
  final bool gotAnyState;
  final DateTime? lastSeen;

  RoomState copyWith({
    List<bool?>? relays,
    List<bool>? busy,
    List<String>? names,
    List<bool>? hidden,
    Object? autoMode = _keep,
    bool? autoBusy,
    Object? temp = _keep,
    Object? hum = _keep,
    Object? press = _keep,
    Object? mq2 = _keep,
    Object? motion = _keep,
    Object? rssi = _keep,
    Object? bmeConnected = _keep,
    Object? mcpConnected = _keep,
    Object? fanThresh = _keep,
    bool? fanThreshBusy,
    Object? motionTimeout = _keep,
    bool? motionTimeoutBusy,
    Object? uptimeSeconds = _keep,
    Object? roomTitle = _keep,
    Object? routineStatus = _keep,
    bool? allBusy,
    LiveConnStatus? connStatus,
    bool? gotAnyState,
    Object? lastSeen = _keep,
  }) {
    return RoomState(
      relays: relays ?? this.relays,
      busy: busy ?? this.busy,
      names: names ?? this.names,
      hidden: hidden ?? this.hidden,
      autoMode: autoMode == _keep ? this.autoMode : autoMode as bool?,
      autoBusy: autoBusy ?? this.autoBusy,
      temp: temp == _keep ? this.temp : temp as double?,
      hum: hum == _keep ? this.hum : hum as double?,
      press: press == _keep ? this.press : press as double?,
      mq2: mq2 == _keep ? this.mq2 : mq2 as double?,
      motion: motion == _keep ? this.motion : motion as bool?,
      rssi: rssi == _keep ? this.rssi : rssi as double?,
      bmeConnected:
          bmeConnected == _keep ? this.bmeConnected : bmeConnected as bool?,
      mcpConnected:
          mcpConnected == _keep ? this.mcpConnected : mcpConnected as bool?,
      fanThresh: fanThresh == _keep ? this.fanThresh : fanThresh as double?,
      fanThreshBusy: fanThreshBusy ?? this.fanThreshBusy,
      motionTimeout:
          motionTimeout == _keep ? this.motionTimeout : motionTimeout as double?,
      motionTimeoutBusy: motionTimeoutBusy ?? this.motionTimeoutBusy,
      uptimeSeconds:
          uptimeSeconds == _keep ? this.uptimeSeconds : uptimeSeconds as int?,
      roomTitle: roomTitle == _keep ? this.roomTitle : roomTitle as String?,
      routineStatus: routineStatus == _keep
          ? this.routineStatus
          : routineStatus as RoutineRunStatus?,
      allBusy: allBusy ?? this.allBusy,
      connStatus: connStatus ?? this.connStatus,
      gotAnyState: gotAnyState ?? this.gotAnyState,
      lastSeen: lastSeen == _keep ? this.lastSeen : lastSeen as DateTime?,
    );
  }
}

const Object _keep = Object();
