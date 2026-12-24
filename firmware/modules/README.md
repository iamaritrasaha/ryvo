# Ryvo modules

Shared, board-agnostic feature files. A node composes its feature set by
listing these in its `packages:` block; nothing here runs until it is
included. Physical pins, the MCU platform and the ADC live in
`../boards/`, not here — see the portability test in
`june/test_firmware_config.mjs`, which fails if any module grows an MCU
pin or a board-specific platform.

| File | Contains |
| --- | --- |
| `relays.yaml` | The 8 relay switches (`relay_1`…`relay_8`, ALWAYS_OFF at boot; pins via board substitutions) |
| `wall_switches.yaml` | MCP23017 hub + 8 wall-switch inputs + expander health indicator |
| `sensors.yaml` | BME280 temperature/humidity/pressure, Wi-Fi RSSI, BME freshness global + connectivity indicators |
| `auto_mode.yaml` | Auto Mode switch, fan/motion parameter numbers, motion input, motion→light and temperature→fan scripts |
| `timers.yaml` | Countdown timer engine: globals, atomic `Timer Command`, legacy Target/Action/Seconds + Apply, Active Timers JSON, 1 s tick |
| `routines.yaml` | SNTP time, routine slots, request/queue logic, Run/Stop/Queue Cancel buttons, Routine State JSON, 1 s routine engine |
| `room_config.yaml` | NVS-persisted switch names + hidden mask, `sync_nvs_soon` |
| `web_ui.yaml` | Local web server with Basic Auth serving the embedded Ryvo UI + June |
| `owner_login.yaml` | NVS-backed owner web credentials applied at boot and on change (empty = build-time login) |
| `ota_update.yaml` | Settings firmware update: GitHub check/install over TLS + manual web upload; progress/status entities; NO background polling |

Cross-file references work because ESPHome merges every `packages:` file
into one config and all ids are global (e.g. `timers.yaml` switches
relays defined in `relays.yaml`; `sensors.yaml` owns `temp_fresh_ms`,
which `auto_mode.yaml` reads).

## Adding a module

1. Copy the header style of an existing file (why it exists, what safety
   invariant it carries). Keep it board-agnostic: pins come from
   `../boards/` substitutions, never literal pin numbers.
2. Add the file to the node's `packages:` list in
   `../nodes/ryvo-room1-full.yaml`.
3. Pin the new invariants in `june/test_firmware_config.mjs` (entity ids,
   safety settings, and the "no MCU pins in modules" rule).
4. Validate: `esphome config firmware\nodes\ryvo-room1-full.yaml`, run
   `node june/test_firmware_config.mjs`, then compile and check the size
   delta before flashing.
