# Ryvo board profiles

A board file owns everything the MCU itself contributes; the shared
logic in `../modules/` and `../common/base.yaml` never mentions a pin,
a platform block or an ADC range (enforced by the portability test in
`june/test_firmware_config.mjs`).

| File | Board | Status |
| --- | --- | --- |
| `esp32-room1.yaml` | ESP32 DevKit (WROOM-32), esp-idf | Live (Room 1) |
| `esp8266-example.yaml` | ESP8266 (NodeMCU), Arduino implied | Schema-checked template, never flashed |

## Board contract

A board file must provide:

- The platform block (`esp32:` / `esp8266:`) with board and framework.
- `${board_comment}` - used by base.yaml's `esphome.comment`.
- `relay_1_pin` .. `relay_8_pin` - pin NUMBERS (substitution values are
  inserted as strings, so a whole pin mapping cannot ride through a
  substitution; the number-only shape is what lets relays.yaml stay
  shared).
- `i2c_sda_pin` / `i2c_scl_pin` + the `i2c:` bus (`id: bus_a`) if the
  node includes wall_switches or sensors.
- `motion_pin` if the node includes auto_mode.
- The MQ-2 `sensor:` (the `adc` platform is board-specific: ESP32 uses
  `pin: GPIO34` + `attenuation: 12db`; ESP8266 uses `pin: A0` with no
  attenuation and a 0-1 V range) with `id: mq2_voltage` and the entity
  name `"MQ-2 Voltage"` - both are API surface.
- `mq2_divider_ratio` - depends on the ADC's input range.

## Adding a board (e.g. a real ESP8266 room)

1. Copy `esp8266-example.yaml`, adjust pins/board, recompute the MQ-2
   divider ratio for the board's ADC range.
2. Write a node file in `../nodes/` that includes it plus
   `../common/base.yaml` and the modules that match the wiring. Mind
   the pin budget: an ESP8266 has 8 usable outputs, so 8 GPIO relays
   leave nothing for I2C - either drop spare relay channels, or put the
   relays on an MCP23017 (GPB port) with a small board-local relay
   module (the shared engines, storage and UI are unaffected).
3. Validate with `esphome config`, then compile and check RAM/flash
   before flashing - ESP8266 has ~80 KB RAM vs the ESP32's ~320 KB.
4. Never flash an example/template node; give real nodes their own
   `node_name` and secrets.
