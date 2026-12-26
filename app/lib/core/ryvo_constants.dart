/// API and UI constants matching firmware/web/src/ryvo_app/00_open.js.
abstract final class RyvoConstants {
  static const String defaultHostname = 'ryvo-room1.local';
  static const String fallbackApIp = '192.168.4.1';
  static const String fallbackApSsid = 'ryvo-room1-fallback';
  static const String relay1Path = '/switch/Relay%201';
  static const String eventsPath = '/events';
  static const String updateStatusPath = '/update/Firmware%20Update?detail=all';
  static const String wifiStatusPath = '/ryvo/wifi/status';

  static const String entityAutoMode = 'Auto Mode';
  static const String entitySwitchNames = 'Switch Names';
  static const String entityHiddenSwitches = 'Hidden Switches';
  static const String entityFanThreshold = 'Fan Temp Threshold';
  static const String entityMotionTimeout = 'Motion Light Timeout';
  static const String entityTimerCommand = 'Timer Command';
  static const String entityActiveTimers = 'Active Timers';
  static const String entityRoutineState = 'Routine State';

  // Relay LED Synchronisation entities (firmware/modules/relay_leds.yaml).
  static const String entityRelayLedSync = 'Relay LED Sync';
  static const String entityRelayLedBrightness = 'Relay LED Brightness';
  static const String entityRelayLedMap = 'Relay LED Map';
  static const int relayLedColorMax = 16777215; // 0x00RRGGBB
  static const int relayLedBrightnessMax = 100;

  /// Entity name for one LED's ON/OFF colour, e.g. 'Relay LED 3 ON'.
  /// [channel] is 0-based (0 = Relay 1's LED).
  static String relayLedColorEntity(int channel, {required bool on}) =>
      'Relay LED ${channel + 1} ${on ? 'ON' : 'OFF'}';

  static const String buttonTimerCancelAll = '/button/Timer%20Cancel%20All/press';
  static const String buttonRoutineStop = '/button/Routine%20Stop/press';
  static const String buttonRoutineQueueCancel =
      '/button/Routine%20Queue%20Cancel/press';

  static String routineSlotEntity(int index) => 'Routine Slot ${index + 1}';
  static String routineRunButtonPath(int index) =>
      '/button/Routine%20Run%20${index + 1}/press';

  static const int switchCount = 8;
  static const int switchNamesMaxBytes = 200;
  static const int switchNameMaxChars = 22;
  static const int routineSlotCount = 6;
  static const int routineMaxSteps = 16;
  static const int routineMaxWaitSeconds = 86400;
  static const int routineMaxBytes = 255;
  static const int routineMaxNameChars = 24;
  static const int routineQueueDepth = 8;

  static const Duration commandTimeout = Duration(seconds: 5);
  static const Duration confirmTimeout = Duration(seconds: 3);
  static const Duration optionalProbeTimeout = Duration(seconds: 3);
  static const Duration sseStaleAfter = Duration(seconds: 30);
  static const Duration sseKickThrottle = Duration(seconds: 15);
  static const Duration refreshStaleAfter = Duration(seconds: 15);
  static const Duration fallbackFirstWait = Duration(seconds: 4);
  static const Duration stalePollInterval = Duration(seconds: 5);

  static const List<String> defaultSwitchNames = <String>[
    'Light',
    'Fan',
    'Spare 3',
    'Spare 4',
    'Spare 5',
    'Spare 6',
    'Spare 7',
    'Spare 8',
  ];

  static const List<String> relayNames = <String>[
    'Relay 1',
    'Relay 2',
    'Relay 3',
    'Relay 4',
    'Relay 5',
    'Relay 6',
    'Relay 7',
    'Relay 8',
  ];

  static const String localHttpRiskNote =
      'Your password is encrypted in Android Keystore, but the ESP32 serves '
      'plain HTTP on your LAN (not encrypted in transit). Only use Ryvo on a '
      'trusted home Wi-Fi network. External services (Gemini, Open-Meteo, '
      'GitHub) strictly require HTTPS.';
}
