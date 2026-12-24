# Ryvo

Ryvo is a local-first smart room controller built on ESP32 and ESPHome `2026.6.5` (`esp-idf`). It hosts its own offline web UI and built-in assistant (**June**) directly from the ESP32 flash, with no PC, cloud hub, CDN, or paid service required.

## Highlights

- **ESP32-hosted custom UI:** Zero external CDNs or assets. Served gzipped from flash at `/0.css` and `/0.js`, protected by HTTP Basic Auth.
- **Room Plate controls:** 8 relay channels (`relay_1` to `relay_8`) with live SSE updates (`/events`), light and dark themes, connection indicator, and hardware health diagnostics.
- **June assistant (in-browser):**
  - Runs local rule-based commands first so switching, status, timers, context follow-ups, and negations work offline with zero API quota.
  - Supports natural phrasing, multiple actions in one message, context memory (`"turn it off"`), negations (`"don't turn on the light"`), and clarifications instead of guessing.
  - Optional direct-browser **Gemini API (free tier)** integration using `gemini-3.1-flash-lite` by default. Your API key is stored only in your browser's `localStorage`, sent over HTTPS in the `x-goog-api-key` header, and never placed in firmware, logs, or Git.
  - Strict validated tool allowlist for AI function calling: `set_switch` (1-8), `all_off`, `get_status`, `set_timer`, and `cancel_timer`. All-8-on (immediate or timed) always requires on-screen user confirmation.
  - Built-in speech output (`speechSynthesis`) with a voice picker preferring natural Indian English (`en-IN`) voices, speed and pitch sliders, preview button, mute toggle, interrupt-on-send, and emoji/symbol sanitization.
- **ESP32-native countdown timers:** Run directly on the ESP32 (`interval: 1s`), so scheduled actions keep counting down even when your phone page is closed.
- **Persistent settings:**
  - Switch names and hidden spare switches persist in ESP32 NVS flash (`sync_nvs_soon`) and sync live across every phone.
  - Chat history (last 50 messages, with a Clear button), theme, voice settings, and Gemini key/model persist in browser `localStorage` with readback verification and on-screen save/error feedback.
- **Hardware resilience:** The node keeps working normally even if the BME280, MCP23017, motion sensor, or MQ-2 is disconnected. Missing I2C sensors display as `not connected`.

## Safety and Recovery Rules

- All 8 relays and `Auto Mode` force `ALWAYS_OFF` on boot, restart, and OTA updates.
- Relay polarity is controlled by a single `relay_active_low` substitution in `firmware/nodes/ryvo-room1-full.yaml`.
- The MQ-2 gas sensor is an uncalibrated divider-voltage indicator only. It is **not** a safety alarm and controls nothing.
- Wall-switch automations are guarded by `!id(mcp_hub).is_failed() && millis() > 5000` so a disconnected MCP23017 or boot read never toggles a relay.
- OTA password, fallback hotspot (`ryvo-room1-fallback`, `192.168.4.1`), captive portal, `safe_mode`, and encrypted native API (port `6053`) remain enabled in `firmware/common/base.yaml`.
- `wifi: reboot_timeout: 0s` and `api: reboot_timeout: 0s` ensure local switches keep running with no router or server.
- HTTP Basic Auth protects `/`, `/0.css`, `/0.js`, `/events`, switch/auto-mode controls, timers, `Switch Names`, and `Hidden Switches`.

## Hardware Mapping (Room 1, ESP32 DevKit WROOM-32)

| Function | Pin / Address | Notes |
| --- | --- | --- |
| Relay 1 (Light) to Relay 8 | GPIO `16, 17, 18, 19, 23, 25, 26, 33` | `ALWAYS_OFF` at boot; `relay_active_low` toggle |
| I2C bus (`bus_a`) | SDA `GPIO21`, SCL `GPIO22` | `100 kHz`, `scan: true` |
| BME280 sensor | I2C `0x76` (configurable to `0x77`) | Temperature, humidity, pressure |
| MCP23017 wall switches | I2C `0x20`, `GPA0` to `GPA7` | Pull-up, inverted, 50 ms debounce |
| Motion sensor (PIR) | `GPIO27` | Internal pulldown; drives Light only in Auto Mode |
| MQ-2 analog indicator | `GPIO34` (ADC1_CH6, `12db`) | Via voltage divider; indicator only |

## Project Layout

```text
Ryvo/
├── docs/
│   └── api.md                    # ESPHome REST, SSE, timer, and NVS API reference
├── firmware/
│   ├── common/base.yaml          # Shared Wi-Fi, OTA, AP, captive portal, safe mode, API
│   ├── modules/all.yaml          # Web server, sensors, relays, switches, timers, NVS config
│   ├── nodes/
│   │   ├── ryvo-room1.yaml       # Minimal Step 1 recovery baseline (Wi-Fi + OTA only)
│   │   ├── ryvo-room1-full.yaml  # Active Room 1 full node configuration
│   │   └── secrets.yaml          # Local credentials (gitignored, never commit)
│   └── web/
│       ├── src/
│       │   ├── june_nlu.js       # Local-first natural-language engine
│       │   ├── ryvo_voice.js     # SpeechSynthesis ranking, prefs, and sanitizer
│       │   ├── ryvo_gemini.js    # Optional Gemini API client and tool validator
│       │   └── ryvo_app.js       # Room Plate UI, June chat, and unified Settings sheet
│       ├── ryvo.css              # Stylesheet (gzipped into /0.css)
│       └── ryvo.js               # Bundled script (gzipped into /0.js)
└── june/
    ├── build_web.mjs             # Bundles firmware/web/src/*.js into firmware/web/ryvo.js
    ├── test_june_nlu.mjs         # NLU unit tests (124 tests)
    ├── test_voice.mjs            # Voice module tests (15 tests)
    ├── test_gemini.mjs           # Gemini client & validator tests (9 tests)
    └── june.py                   # Optional legacy PC bridge (not needed for normal use)
```

## Setup and Flashing

### Prerequisites

- Python virtual environment at `.venv` with ESPHome `2026.6.5`
- `PLATFORMIO_CORE_DIR=D:\pio`
- Node.js (only needed when rebuilding `firmware/web/ryvo.js` or running JS tests)

### 1. Create `firmware/nodes/secrets.yaml`

This file is gitignored. Never commit it or share its contents. Required keys:

```yaml
wifi_ssid: "YOUR_WIFI_SSID"
wifi_password: "YOUR_WIFI_PASSWORD"
fallback_ap_password: "STRONG_AP_PASSWORD"
ota_password: "STRONG_OTA_PASSWORD"
api_encryption_key: "BASE64_32BYTE_KEY"
web_username: "ryvo"
web_password: "STRONG_WEB_PASSWORD"
```

### 2. Rebuild Web Assets and Run Tests (after editing `firmware/web/src/`)

```powershell
node june/build_web.mjs
node --check firmware/web/ryvo.js
node june/test_june_nlu.mjs
node june/test_voice.mjs
node june/test_gemini.mjs
```

### 3. Validate, Compile, and Upload

Run from the repository root (`D:\Development\Ryvo`):

```powershell
$env:PLATFORMIO_CORE_DIR="D:\pio"

# Validate config
.\.venv\Scripts\python.exe -m esphome config firmware\nodes\ryvo-room1-full.yaml

# Compile only
.\.venv\Scripts\python.exe -m esphome compile firmware\nodes\ryvo-room1-full.yaml

# Upload over OTA (first flash on a new board uses USB: --device COM5)
.\.venv\Scripts\python.exe -m esphome upload firmware\nodes\ryvo-room1-full.yaml --device 192.168.0.225

# Stream logs
.\.venv\Scripts\python.exe -m esphome logs firmware\nodes\ryvo-room1-full.yaml
```

### Firmware Size (Room 1)

- Flash: `983,559 B` (`53.6%` of the `1,835,008 B` OTA partition, `851,449 B` free)
- RAM: `50,084 B` (`15.3%` of `327,680 B`)

## Using Ryvo and June

1. Open `http://192.168.0.225/` on your phone and sign in with `web_username` and `web_password` from `firmware/nodes/secrets.yaml`.
2. Use the **Room Plate** tab to toggle switches, check sensor status, toggle `Auto Mode`, or run `All Off` / `All On` (with confirmation).
3. Use the **June** tab for natural chat commands, multi-action requests, context follow-ups, negations, time/status queries, and ESP32 timers (`"fan off in 10 minutes"`, `"cancel fan timer"`).
4. Tap the **Settings** gear in June to:
   - Rename switches and hide unused spares (saved to ESP32 NVS for all phones).
   - Switch between Light and Dark themes.
   - Choose June's voice, adjust speed and pitch, preview speech, or mute replies.
   - Paste or remove a free-tier Gemini API key from Google AI Studio and select the Flash-Lite model ID.
   - View or clear the saved 50-message chat history.

> **Note on microphone input:** On plain HTTP (`http://192.168.0.225/`), mobile browsers typically restrict the in-page Web Speech API mic button. Use your phone keyboard's built-in mic button for voice typing.

## Documentation

See [docs/api.md](docs/api.md) for full ESPHome REST, SSE, timer, and NVS entity documentation.

## License

No license file is currently set. Add one before publishing if you want others to reuse or modify the project.
