# Ryvo

<p align="center">
  <strong>A local-first smart room controller, built around ESP32.</strong><br/>
  Control your room, automate routines, and talk to June - without depending on a cloud hub.
</p>

<p align="center">
  <img src="docs/images/ryvo-architecture.svg" alt="Ryvo system architecture: browser UI and June connect to the ESP32, which connects to relays, sensors and persistent automation" width="100%"/>
</p>

<p align="center">
  <em>One ESP32. A self-hosted interface. Room automation that keeps working locally.</em>
</p>

---

## What is Ryvo?

Ryvo is an ESP32-based room automation system built with ESPHome and ESP-IDF. The ESP32 hosts its own authenticated web interface and serves the JavaScript and CSS directly from flash. Open the interface from a phone or computer on the local network; no separate web server, cloud hub, CDN, or PC process is required for normal operation.

Its built-in assistant, **June**, lives in the browser. She understands Bengali, Hindi, and English, handles natural-language switch commands, and can use ESP32-native timers and routines.

## System architecture

The diagram above shows the main connections. The important distinction is where each responsibility lives:

| Component | Runs where | Responsibility |
| --- | --- | --- |
| Room Plate UI | Browser, served by ESP32 | Switch controls, room status, settings and live updates |
| June | Browser | Language understanding, chat, voice, browser-local memory and optional Gemini requests |
| ESPHome web server | ESP32 | Authenticated UI delivery, entity REST endpoints and SSE state stream |
| Relay and automation logic | ESP32 | GPIO relay outputs, motion/temperature automation, timers and routine execution |
| Room configuration and routines | ESP32 NVS | Persistent switch names, hidden-switch configuration and routine definitions |
| June preferences and memories | Browser localStorage | Chat history, voice/theme preferences, Gemini settings and user-approved memories |

### Control and data flow

- **Manual control:** The browser sends an authenticated request to the ESP32 web server. ESPHome changes the selected relay entity and the ESP32 drives its GPIO output.
- **Live state:** The browser subscribes to the authenticated `/events` Server-Sent Events stream. ESPHome publishes entity changes to connected clients.
- **June commands:** June parses supported commands locally first. Validated actions are sent to the ESP32 through the same authenticated entity interface. Unknown requests can optionally use Gemini.
- **Automatic control:** Motion can control the light and room temperature can control the fan, but only while Auto Mode is enabled.
- **Timers and routines:** These execute on the ESP32. They continue while the browser is closed.
- **Persistence:** Room-wide settings and routine definitions are stored in ESP32 NVS. June's browser-specific data stays in that browser's localStorage.

## Features

### Room control

- Eight relay channels, with the first two assigned to Light and Fan by default.
- Live state updates through Server-Sent Events.
- Switch naming and hidden spare channels.
- Light and dark themes, connection status and hardware diagnostics.
- Authenticated control endpoints and local asset hosting.

### June - the room assistant

- Bengali, Hindi and English, including native and Latin-script input and mixed-language messages.
- Local-first command parsing for switches, status, timers, routines, follow-up context and negations.
- Clarification instead of guessing when a command is ambiguous.
- Browser speech output with voice selection, speed, pitch, preview and mute controls.
- User-directed memory: June remembers facts only when asked and supports viewing, editing and deletion.
- Optional Gemini API integration using `gemini-3.1-flash-lite` by default.
- Strict tool allowlist: `set_switch`, `all_off`, `get_status`, `set_timer` and `cancel_timer`.
- Turning all eight relays on requires explicit on-screen confirmation.

### ESP32-native automation

- **Countdown timers:** Run on the ESP32 at a one-second interval; they do not depend on an open browser page.
- **Routines:** Up to six stored routines, with switch actions, all-off and delays. Daily schedules use SNTP time in `Asia/Kolkata`.
- **Auto Mode:** Motion controls Relay 1 (Light); temperature controls Relay 2 (Fan).
- **Offline resilience:** Loss of Wi-Fi or a disconnected optional sensor does not intentionally reboot the node or disable manual relay control.

## Hardware wiring: Room 1

Target board: **ESP32 DevKit WROOM-32**.

The diagram is a pin-to-device guide for the current `ryvo-room1-full.yaml`. Follow the GPIO number and connect it to the terminal named in the same row. This shows low-voltage connections only. It is not a mains wiring diagram.

<p align="center">
  <img src="docs/images/ryvo-room1-wiring.svg" alt="Pin-by-pin ESP32 wiring diagram for relay inputs, shared I2C devices, wall switches, PIR motion sensor and MQ-2 divider" width="100%"/>
</p>

### 1. Relay module: eight control inputs

Connect each ESP32 GPIO to the matching relay board input:

| ESP32 pin | Relay board terminal | Ryvo channel | Default label |
| --- | --- | --- | --- |
| GPIO16 | IN1 | Relay 1 | Light |
| GPIO17 | IN2 | Relay 2 | Fan |
| GPIO18 | IN3 | Relay 3 | Spare 3 |
| GPIO19 | IN4 | Relay 4 | Spare 4 |
| GPIO23 | IN5 | Relay 5 | Spare 5 |
| GPIO25 | IN6 | Relay 6 | Spare 6 |
| GPIO26 | IN7 | Relay 7 | Spare 7 |
| GPIO33 | IN8 | Relay 8 | Spare 8 |

Connect ESP32 GND to the relay module logic GND when that module requires a common ground. Power the relay board using the voltage and terminal arrangement specified by its manufacturer. Verify that its input circuitry accepts 3.3 V ESP32 logic. Some boards have separate VCC and JD-VCC terminals, so do not guess the jumper or supply arrangement.

The firmware currently sets `relay_active_low: "true"`. Change this only after verifying the relay board's input polarity. All eight relays start OFF.

### 2. I2C bus: BME280 and MCP23017 share the same wires

Connect both modules in parallel to the ESP32 I2C bus:

| ESP32 pin | Connect to | Devices |
| --- | --- | --- |
| 3V3 | VCC / VDD | BME280 and MCP23017 logic supply, if the breakout supports 3.3 V |
| GND | GND | Both modules |
| GPIO21 | SDA | BME280 SDA and MCP23017 SDA |
| GPIO22 | SCL | BME280 SCL and MCP23017 SCL |

Both devices share GPIO21 and GPIO22. They do not have separate I2C pins.

| I2C device | Address | Purpose |
| --- | --- | --- |
| BME280 | `0x76` by default, configurable to `0x77` | Temperature, humidity and pressure |
| MCP23017 | `0x20` | Eight wall-switch inputs |

Check the voltage requirements on your breakout boards before applying power. Keep I2C pull-ups connected to 3.3 V, not 5 V. ESP32 GPIO pins are not 5 V tolerant.

### 3. MCP23017: eight wall switches

The wall switches do **not** connect directly to ESP32 GPIO pins. They connect to the MCP23017 GPIOA pins. The MCP23017 communicates with the ESP32 over I2C.

For each switch, connect one contact to the listed MCP23017 input and the other contact to GND:

| Wall switch | MCP23017 terminal | Toggles |
| --- | --- | --- |
| Switch 1 | GPA0 | Relay 1, Light |
| Switch 2 | GPA1 | Relay 2, Fan |
| Switch 3 | GPA2 | Relay 3 |
| Switch 4 | GPA3 | Relay 4 |
| Switch 5 | GPA4 | Relay 5 |
| Switch 6 | GPA5 | Relay 6 |
| Switch 7 | GPA6 | Relay 7 |
| Switch 8 | GPA7 | Relay 8 |

The firmware enables the MCP23017 input pull-ups and inverts the input state. Each switch contact therefore connects its GPA input to GND when closed. The code uses 50 ms debounce and toggles the matching relay whenever the switch state changes.

**Important:** These are low-voltage dry-contact inputs only. Never connect mains voltage or a mains-live wire to GPA0 through GPA7, the MCP23017, or the ESP32. If you intend to reuse mains wall switches, use an appropriately rated isolated interface designed by a qualified electrician.

### 4. PIR motion sensor

The firmware expects an HC-SR501-style PIR signal on GPIO27:

| PIR terminal | Connect to |
| --- | --- |
| OUT | ESP32 GPIO27 |
| GND | ESP32 GND |
| VCC | Supply required by your exact PIR module. HC-SR501 boards commonly use 5 V. |

Confirm that the PIR OUT signal never exceeds 3.3 V before connecting it to GPIO27. When Auto Mode is enabled, detected motion turns Relay 1 (Light) on. When motion clears, the configured hold timer controls when the light turns off.

### 5. MQ-2 analog indicator and voltage divider

Do not connect MQ-2 AO directly to GPIO34 if it can exceed 3.3 V. The diagram shows a 10 kΩ and 20 kΩ divider for a module output that can reach 5 V:

1. MQ-2 AO goes through a **10 kΩ** resistor to the ADC measurement point.
2. The ADC measurement point connects to ESP32 GPIO34.
3. A **20 kΩ** resistor connects the ADC measurement point to GND.
4. MQ-2 GND and ESP32 GND must be common.
5. Power the MQ-2 module according to its specifications. Many MQ-2 boards use 5 V.

With this exact divider, `mq2_divider_ratio` must be `1.5` in `firmware/nodes/ryvo-room1-full.yaml` so the displayed voltage is scaled back to the module AO voltage. It is set to `1.5` for this wiring; change it only if you change the divider.

GPIO34 is input-only and is used only for this analog reading. The MQ-2 value is an uncalibrated voltage indicator. It is not a gas alarm, certified detector, or safety device, and it controls nothing.

### Quick pin checklist

| ESP32 pin | Connects to |
| --- | --- |
| GPIO16 | Relay IN1 |
| GPIO17 | Relay IN2 |
| GPIO18 | Relay IN3 |
| GPIO19 | Relay IN4 |
| GPIO23 | Relay IN5 |
| GPIO25 | Relay IN6 |
| GPIO26 | Relay IN7 |
| GPIO33 | Relay IN8 |
| GPIO21 | BME280 SDA and MCP23017 SDA |
| GPIO22 | BME280 SCL and MCP23017 SCL |
| GPIO27 | PIR OUT |
| GPIO34 | MQ-2 AO through the voltage divider |
| 3V3 | I2C module logic supply, if supported by both breakouts |
| GND | Common low-voltage reference for connected modules |

Before powering the assembly, check every connection against the pin labels printed on your specific modules. Do not connect mains wiring based on this logic-level diagram.

## Safety and recovery

Ryvo applies conservative defaults to prevent unexpected switching:

- All eight relays and Auto Mode start **OFF** after boot, restart and OTA updates.
- Timers and active routine execution state are non-restoring; a reboot does not resume an interrupted run.
- Routines support individual switch actions, all-off and delays. Their format has no all-on operation.
- Scheduled routines run only after SNTP time is valid. Missed schedule times are not replayed.
- All-eight-on requests require explicit browser confirmation.
- MCP23017 wall-switch automation checks that the device is available before acting.
- The MQ-2 is an uncalibrated voltage indicator, not a gas alarm or safety device.
- OTA, fallback access point, captive portal and ESPHome safe mode remain enabled for recovery.

**Mains wiring requires appropriate isolation, enclosure, fusing and qualified electrical work.** Verify relay-board input compatibility and polarity on the bench before connecting mains loads.

### Network security

- **Never expose the node to the internet.** Port-forwarding, UPnP or DMZ placement of the ESP32 (or of the optional PC bridge) is not supported. The web login is HTTP Basic Auth sent base64 (not encrypted) on your LAN, and ESPHome's web server has no CSRF protection: another web page open in a browser that has cached your Ryvo login could auto-POST switch commands to the node. Keep Ryvo on a trusted home LAN, ideally on a separate IoT SSID/VLAN, and don't browse random sites in a browser that is signed in to Ryvo.
- All control traffic stays on your LAN by design. The only optional outbound connections are SNTP (time sync) and June's optional Gemini calls made directly from your phone's browser.
- With no MQ-2 module attached, GPIO34 floats and still shows a stray voltage; the MQ-2 reading is meaningful only with the divider wired as above.

## Repository layout

```text
ryvo/
├── docs/
│   ├── api.md
│   ├── two-board-plan.md        # Approved design for a second board (not started)
│   └── images/
│       └── ryvo-architecture.svg
├── firmware/
│   ├── boards/                  # MCU profiles: platform, framework, pins, ADC
│   │   ├── README.md            # Board contract + how to add a board
│   │   ├── esp32-room1.yaml     # Live board (ESP32 DevKit WROOM-32, esp-idf)
│   │   └── esp8266-example.yaml # Schema-checked template, never flashed
│   ├── common/
│   │   └── base.yaml            # Board-agnostic services: Wi-Fi, OTA, API, recovery
│   ├── modules/                 # Shared, board-agnostic feature files
│   │   ├── README.md            # Module table + how to add a module
│   │   ├── relays.yaml          # 8 relay switches (pins from the board file)
│   │   ├── wall_switches.yaml   # MCP23017 inputs + expander health
│   │   ├── sensors.yaml         # BME280, RSSI, freshness bookkeeping
│   │   ├── auto_mode.yaml       # Motion->light, temperature->fan
│   │   ├── timers.yaml          # Countdown timer engine + Timer Command
│   │   ├── routines.yaml        # Routine engine, queue, schedules, SNTP
│   │   ├── room_config.yaml    # NVS: switch names + hidden mask
│   │   ├── web_ui.yaml          # Local web server + embedded UI (auth)
│   │   ├── owner_login.yaml     # NVS owner credentials for the web login
│   │   └── ota_update.yaml      # Settings firmware update: check/install/upload
│   ├── nodes/
│   │   ├── ryvo-room1-full.yaml  # Active Room 1: identity + room config + packages
│   │   ├── ryvo-room1.yaml       # Minimal recovery baseline
│   │   └── ryvo-esp8266-example.yaml # Portability proof, never flashed
│   └── web/
│       ├── src/
│       │   ├── june_nlu.js       # Local command understanding
│       │   ├── june_lang.js      # Language detection and localized replies
│       │   ├── ryvo_memory.js     # Browser-local memory
│       │   ├── ryvo_voice.js      # Speech preferences and output
│       │   ├── ryvo_gemini.js     # Optional Gemini client and tool validation
│       │   └── ryvo_app/          # The app, split by concern:
│       │       ├── 00_open.js     #   IIFE open + the app's single config block
│       │       ├── …               #   storage, state, DOM, UI, API, live SSE, June
│       │       └── 99_boot.js     #   boot + IIFE close
│       ├── ryvo.css
│       └── ryvo.js                # Generated browser bundle (committed)
└── june/
    ├── build_web.mjs             # Builds the browser bundle
    ├── test_*.mjs                # JavaScript test suites
    └── june.py                   # Optional legacy PC bridge
```

### Where configuration lives (one place per concern)

| Concern | Place |
| --- | --- |
| MCU, framework, physical pins, ADC, I2C bus | `firmware/boards/*.yaml` |
| Room identity, wiring, tunable defaults, engine limits (counts, timezone, queue depth, default names) | `firmware/nodes/ryvo-room1-full.yaml` `substitutions:` |
| App entity names, button endpoints, timing knobs | `firmware/web/src/ryvo_app/00_open.js` |
| Languages and localized replies | `firmware/web/src/june_lang.js` |
| Shared service behaviour (Wi-Fi, OTA, API, recovery) | `firmware/common/base.yaml` |

Entity names and storage keys are API surface shared between firmware
and the app; `june/test_entity_contract.mjs` fails if the two sides
drift apart.

## Getting started

### Requirements

- ESP32 DevKit WROOM-32.
- Python virtual environment with ESPHome **2026.6.5**.
- Node.js for rebuilding browser assets and running JavaScript tests.
- USB connection for the first flash; Wi-Fi/OTA can be used afterward.
- A configured Wi-Fi network and the credentials listed below.

The commands below use PowerShell and the repository's existing Windows development setup.

### 1. Configure secrets

Create `firmware/nodes/secrets.yaml`. This file is gitignored. Never commit it or share its values.

```yaml
wifi_ssid: "YOUR_WIFI_SSID"
wifi_password: "YOUR_WIFI_PASSWORD"
fallback_ap_password: "STRONG_AP_PASSWORD"
ota_password: "STRONG_OTA_PASSWORD"
api_encryption_key: "BASE64_32BYTE_KEY"
web_username: "ryvo"
web_password: "STRONG_WEB_PASSWORD"
```

### 2. Build browser assets and run tests

Run these commands after changing files under `firmware/web/src/`:

```powershell
node june/build_web.mjs
node --check firmware/web/ryvo.js

node june/test_june_nlu.mjs
node june/test_june_lang.mjs
node june/test_june_memory.mjs
node june/test_voice.mjs
node june/test_gemini.mjs
```

The build script concatenates the source modules into `firmware/web/ryvo.js`. ESPHome embeds the generated JavaScript and stylesheet in the firmware.

### 3. Validate and compile firmware

Run from the repository root:

```powershell
$env:PLATFORMIO_CORE_DIR="D:\pio"

.\.venv\Scripts\python.exe -m esphome config firmware\nodes\ryvo-room1-full.yaml
.\.venv\Scripts\python.exe -m esphome compile firmware\nodes\ryvo-room1-full.yaml
```

### 4. Flash the ESP32

For the first installation, connect the board over USB and select its serial port:

```powershell
.\.venv\Scripts\python.exe -m esphome upload firmware\nodes\ryvo-room1-full.yaml --device COM5
```

After the node is connected to Wi-Fi, OTA can be used:

```powershell
.\.venv\Scripts\python.exe -m esphome upload firmware\nodes\ryvo-room1-full.yaml --device 192.168.0.225
.\.venv\Scripts\python.exe -m esphome logs firmware\nodes\ryvo-room1-full.yaml
```

Replace the example IP and COM port with the values for your network and device.

## Using Ryvo

1. Connect your phone or computer to the same local network as the ESP32.
2. Open the node's IP address in a browser, for example `http://192.168.0.225/`.
3. Sign in with `web_username` and `web_password` from `secrets.yaml`.
4. Use **Room Plate** for manual switching, status and Auto Mode.
5. Open **June** to issue commands, manage routines, and configure voice and memory settings.

Example requests:

```text
Turn on the light.
Fan off.
Turn off relay 3 and relay 4.
What's the temperature?
Turn the fan off in 10 minutes.
Remember that the fan is above my desk.
Create a routine called good night: light off, fan off.
```

Routines and timers execute on the ESP32. June's remembered facts and chat preferences are browser-local.

> **Microphone note:** Mobile browsers generally restrict the Web Speech API microphone on plain local HTTP. Use your keyboard's built-in voice typing, or the optional legacy PC bridge where HTTPS microphone access is needed.

## Optional Gemini integration

June works for supported local commands without Gemini. Gemini is an optional fallback for requests outside the local command set.

- Configure the API key and model from June's Settings.
- The key is stored in that browser's `localStorage`.
- Requests are sent directly from the browser to Google's API over HTTPS.
- The key is not embedded in the ESP32 firmware or committed to this repository.

An internet connection and a valid Gemini API key are required for this optional feature.

## Firmware footprint

Recorded Room 1 build:

| Resource | Usage |
| --- | ---: |
| Flash | 1,026,615 B |
| OTA partition usage | 55.9% |
| OTA partition free | 808,393 B |
| RAM | 53,628 B (16.4%) |

These are recorded build figures, not a guarantee for every future firmware build.

## Documentation

- [ESPHome REST, SSE, timers, routines and NVS API](docs/api.md)
- [Firmware configuration notes](firmware/README.md)
- [Module configuration notes](firmware/modules/README.md)
- [Board contract and how to add a board](firmware/boards/README.md)
- [Two-board system plan (approved, not started)](docs/two-board-plan.md)

---

<p align="center">
  <strong>Ryvo</strong><br/>
  Local control. Explicit automation. No cloud hub required.
</p>
