(() => {
  "use strict";

  const NLU = globalThis.RyvoNLU;
  const Voice = globalThis.RyvoVoice;
  const Gemini = globalThis.RyvoGemini;
  const Lang = globalThis.RyvoLang;
  const Memory = globalThis.RyvoMemory;
  const Sources = globalThis.RyvoSources;
  const Wifi = globalThis.RyvoWifi;

  // ---- The app's single config place ----------------------------------
  // Everything contractual or tunable lives here. ENTITY names and the
  // BUTTON_URL paths are API surface: they must match the ESPHome
  // entity names exactly (pinned by june/test_entity_contract.mjs).
  // Language packs live in june_lang.js; firmware-side tunables live in
  // the node YAML substitutions (counts, timezone, defaults).
  const DEFAULT_NAMES = [
    "Light",
    "Fan",
    "Spare 3",
    "Spare 4",
    "Spare 5",
    "Spare 6",
    "Spare 7",
    "Spare 8",
  ];
  const RELAY_NAMES = [
    "Relay 1",
    "Relay 2",
    "Relay 3",
    "Relay 4",
    "Relay 5",
    "Relay 6",
    "Relay 7",
    "Relay 8",
  ];
  const SWITCH_COUNT = RELAY_NAMES.length;
  const ENTITY = {
    autoMode: "Auto Mode",
    switchNames: "Switch Names",
    hiddenSwitches: "Hidden Switches",
    timerCommand: "Timer Command",
    fanThreshold: "Fan Temp Threshold",
    motionTimeout: "Motion Light Timeout",
  };
  const BUTTON_URL = {
    run: (i) => `/button/Routine%20Run%20${i + 1}/press`,
    stop: "/button/Routine%20Stop/press",
    queueCancel: "/button/Routine%20Queue%20Cancel/press",
    timerCancelAll: "/button/Timer%20Cancel%20All/press",
  };
  // Firmware update endpoints (ota_update.yaml). "install" starts the
  // download; the board restarts itself when done.
  const UPDATE_URL = {
    status: "/update/Firmware%20Update?detail=all",
    install: "/update/Firmware%20Update/install",
    check: "/button/Check%20for%20Updates/press",
    progress: "/sensor/Update%20Download%20Progress",
    statusText: "/text_sensor/Update%20Status",
    upload: "/update",
  };
  // REST command timeout.
  const CMD_TIMEOUT_MS = 5000;
  // No state for this long = treat the connection as lost (R1).
  const SSE_STALE_MS = 30000;
  // Minimum spacing between EventSource recreations (kickConnection).
  const KICK_THROTTLE_MS = 15000;
  // Stale beyond this (or no state at all) = run a sequential refresh.
  const REFRESH_STALE_MS = 15000;
  // First fallback refresh after boot if no state ever arrived.
  const FALLBACK_FIRST_WAIT_MS = 4000;
  // How often staleness is checked from the boot interval.
  const STALE_POLL_MS = 5000;
  // Active-timer countdown repaint rate.
  const TIMER_RENDER_MS = 1000;
  // How often to check whether outdoor weather is due for a refresh.
  const WEATHER_POLL_MS = 60000;
  const CHAT_KEY = "ryvo_chat_history";
  const MAX_CHAT_HISTORY = 50;
