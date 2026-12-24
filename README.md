# Ryvo

<p align="center">
  <strong>A local-first smart room controller, built around ESP32.</strong><br/>
  Control your room, automate routines, and talk to June — without depending on a cloud hub.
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

### June — the room assistant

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

## Hardware — Room 1

Target board: **ESP32 DevKit WROOM-32**.

| Device / function | ESP32 connection | Notes |
| --- | --- | --- |
| Relay 1–8 | GPIO 16, 17, 18, 19, 23, 25, 26, 33 | Light, Fan and six spare channels |
| I²C bus | SDA GPIO21 · SCL GPIO22 | 100 kHz; shared bus |
| BME280 | I²C address `0x76` (or `0x77`) | Temperature, humidity and pressure |
| MCP23017 | I²C address `0x20` | Eight wall-switch inputs on GPA0–GPA7 |
| PIR motion sensor | GPIO27 | Controls Light only when Auto Mode is enabled |
| MQ-2 analog output | GPIO34 / ADC1_CH6 | Voltage-divider indicator only; not a safety alarm |

The BME280 and MCP23017 share the same I²C bus. The MQ-2 is informational and does not control any relay.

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

## Repository layout

```text
ryvo/
├── docs/
│   ├── api.md
│   └── images/
│       └── ryvo-architecture.svg
├── firmware/
│   ├── common/
│   │   └── base.yaml              # Board, Wi-Fi, OTA, API and recovery
│   ├── modules/
│   │   └── all.yaml               # Web server, entities and automation
│   ├── nodes/
│   │   ├── ryvo-room1-full.yaml   # Active Room 1 configuration
│   │   └── ryvo-room1.yaml       # Minimal recovery baseline
│   └── web/
│       ├── src/
│       │   ├── june_nlu.js        # Local command understanding
│       │   ├── june_lang.js       # Language detection and localized replies
│       │   ├── ryvo_memory.js     # Browser-local memory
│       │   ├── ryvo_voice.js      # Speech preferences and output
│       │   ├── ryvo_gemini.js     # Optional Gemini client and tool validation
│       │   └── ryvo_app.js        # Room Plate, June and Settings
│       ├── ryvo.css
│       └── ryvo.js                # Generated browser bundle
└── june/
    ├── build_web.mjs              # Builds the browser bundle
    ├── test_*.mjs                 # JavaScript test suites
    └── june.py                    # Optional legacy PC bridge
```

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
| Flash | 1,020,751 B |
| OTA partition usage | 55.6% |
| OTA partition free | 814,257 B |
| RAM | 52,988 B (16.2%) |

These are recorded build figures, not a guarantee for every future firmware build.

## Documentation

- [ESPHome REST, SSE, timers, routines and NVS API](docs/api.md)
- [Firmware configuration notes](firmware/README.md)
- [Module configuration notes](firmware/modules/README.md)

---

<p align="center">
  <strong>Ryvo</strong><br/>
  Local control. Explicit automation. No cloud hub required.
</p>
