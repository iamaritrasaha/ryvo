# Ryvo Room 1 API Reference

Reference for the ESPHome 2026.6.5 web server on `ryvo-room1` (`192.168.0.225`, port `80`), including the self-hosted custom UI + browser-side JUNE chat (`firmware/web/ryvo.css`, `firmware/web/ryvo.js`). The PC-hosted `june/june.py` bridge is kept only as an optional legacy fallback.

> **Security:** Never commit or paste values from `firmware/nodes/secrets.yaml`. HTTP Basic Auth (`web_username` / `web_password` from `firmware/nodes/secrets.yaml`) protects `/`, `/0.css`, `/0.js`, `/events`, and all entity GET/POST endpoints.

---

## 1. ESPHome Node (`http://192.168.0.225`)

- **Firmware version:** ESPHome `2026.6.5` (`esp-idf`, `esp32dev` / WROOM-32)
- **Web server:** port `80`, `version: 2`, `local: false`, `css_url: ""`, `js_url: ""`, `css_include: ../web/ryvo.css`, `js_include: ../web/ryvo.js`, `log: false`, `ota: false` (no external CDN, server, or PC required; OTA stays on native `esphome` port `3232` with `ota_password`)
- **Compiled size:** `983,559 B` (`53.6%` of `1,835,008 B` OTA partition; `RAM 15.3%` / `50,084 B`; `851,449 B` free OTA headroom)
- **Authentication:** HTTP Basic Auth (`Authorization: Basic ...`, `web_username` / `web_password`) protecting page, assets, SSE stream, and commands
- **Fallback hotspot (unauthenticated captive portal):** `http://192.168.4.1/` when Wi-Fi is unreachable
- **Native encrypted API:** TCP port `6053` (`api_encryption_key`)
- **OTA upload:** TCP port `3232` (`ota_password`)
- **Safe mode:** enabled (`num_attempts: 10`)

### URL format note (ESPHome 2026.6.5)

ESPHome `2026.6.5` prefers **URL-encoded entity names** (`/{domain}/{Entity%20Name}/{action}`). Object-ID URLs (`/{domain}/{object_id}/{action}`) still work as a fallback in `2026.6.5` but emit a deprecation warning and are scheduled for removal in `2026.7.0`.

For `POST` actions, include a `Content-Length` header (e.g., empty body `data=b""` or `-X POST -H "Content-Length: 0"`).

### Switches

All 8 relays and `Auto Mode` use `restore_mode: ALWAYS_OFF` (guaranteed OFF at boot, restart, and OTA). Relay polarity is controlled by the single `relay_active_low` substitution in `firmware/nodes/ryvo-room1-full.yaml` (currently `"true"`).

| ID | Entity Name | GPIO | Role |
| --- | --- | --- | --- |
| `relay_1` | `Relay 1` | GPIO16 | Light |
| `relay_2` | `Relay 2` | GPIO17 | Fan |
| `relay_3` | `Relay 3` | GPIO18 | Spare channel 3 |
| `relay_4` | `Relay 4` | GPIO19 | Spare channel 4 |
| `relay_5` | `Relay 5` | GPIO23 | Spare channel 5 |
| `relay_6` | `Relay 6` | GPIO25 | Spare channel 6 |
| `relay_7` | `Relay 7` | GPIO26 | Spare channel 7 |
| `relay_8` | `Relay 8` | GPIO33 | Spare channel 8 |
| `auto_mode` | `Auto Mode` | template | Motion→Light (`relay_1`), Temp→Fan (`relay_2`); OFF at boot |

Endpoints:

- `GET /switch/{Entity%20Name}` — returns JSON state (`id`, `name`, `state`, `value`, ...)
- `POST /switch/{Entity%20Name}/turn_on` — turns switch ON (`200`)
- `POST /switch/{Entity%20Name}/turn_off` — turns switch OFF (`200`)
- `POST /switch/{Entity%20Name}/toggle` — toggles switch (`200`)

Example (`curl`):

```bash
curl -u "$RYVO_USER:$RYVO_PASS" http://192.168.0.225/switch/Relay%201
curl -u "$RYVO_USER:$RYVO_PASS" -X POST -H "Content-Length: 0" http://192.168.0.225/switch/Relay%201/turn_on
curl -u "$RYVO_USER:$RYVO_PASS" -X POST -H "Content-Length: 0" http://192.168.0.225/switch/Relay%201/turn_off
curl -u "$RYVO_USER:$RYVO_PASS" -X POST -H "Content-Length: 0" http://192.168.0.225/switch/Auto%20Mode/turn_on
```

### Auto Mode Numbers

| ID | Entity Name | Default | Range | Effect |
| --- | --- | --- | --- | --- |
| `fan_temp_threshold` | `Fan Temp Threshold` | `28.0 °C` | `18–40 °C` (step `0.5`) | Fan turns ON at `>= threshold`, OFF at `<= threshold - 1.5 °C` |
| `motion_light_timeout` | `Motion Light Timeout` | `60 s` | `10–600 s` (step `10`) | Hold delay after motion clears before Light turns OFF |

Endpoints:

- `GET /number/{Entity%20Name}` — read current value
- `POST /number/{Entity%20Name}/set?value=29.0` — update threshold/timeout (persisted in flash)

### Sensors

| ID | Entity Name | Interface | Notes |
| --- | --- | --- | --- |
| `room_temperature` | `Room Temperature` | I2C BME280 (`SDA 21`, `SCL 22`, `${bme280_address}`, default `0x76`) | Feeds Auto Mode fan control when connected; ignored when `NAN`/failed |
| `room_humidity` | `Room Humidity` | I2C BME280 | Relative humidity (%) |
| `room_pressure` | `Room Pressure` | I2C BME280 | Barometric pressure (hPa) |
| `mq2_voltage` | `MQ-2 Voltage` | ADC `GPIO34` (`12db`, 5 samples, via divider) | **Indicator only — controls nothing.** Multiplier `${mq2_divider_ratio}` defaults to `1.0` (raw pin voltage) |
| `wifi_rssi` | `WiFi Signal` | internal | RSSI (dBm) |

Endpoints:

- `GET /sensor/{Entity%20Name}` — returns JSON reading

### Binary Sensors

| ID | Entity Name | Interface | Notes |
| --- | --- | --- | --- |
| `motion_sensor` | `Motion` | `GPIO27` (internal pulldown) | Drives `relay_1` only when `Auto Mode` is ON |
| `wall_switch_1` … `wall_switch_8` | `Wall Switch 1` … `Wall Switch 8` | MCP23017 (`0x20`, `GPA0`–`GPA7`, pull-up, inverted) | Toggle `relay_1` … `relay_8` on state change (`50 ms` debounce). Guarded by `!mcp_hub.is_failed() && millis() > 5000`. If MCP23017 is disconnected, raw reads return `0` (shown as `ON` due to inversion) and automations ignore them. |
| `bme280_connected` | `BME280 Connected` | diagnostic template | `ON` if BME280 initialized at boot |
| `mcp23017_connected` | `MCP23017 Connected` | diagnostic template | `ON` if MCP23017 initialized at boot |

Endpoints:

- `GET /binary_sensor/{Entity%20Name}` — returns JSON state

### ESP32 Countdown Timers (Offline, Authenticated)

Timers run directly on the ESP32 (`interval: 1s`, non-restoring `globals:`) so they keep counting down when the phone page is closed. All timer entities are standard ESPHome entities protected by HTTP Basic Auth.

| Domain & Entity Name | Values | Purpose |
| --- | --- | --- |
| `number` `Timer Target` | `1–8` (relay 1–8), `9` (all 8) | Target channel for `Timer Apply` |
| `number` `Timer Action` | `0` (`OFF`), `1` (`ON`) | Action to run when timer expires |
| `number` `Timer Seconds` | `0–86400` (`0` cancels) | Countdown duration in seconds |
| `button` `Timer Apply` | `POST .../press` | Atomically applies `(target, action, seconds)` and publishes `Active Timers` |
| `button` `Timer Cancel All` | `POST .../press` | Clears all 8 timer slots immediately |
| `text_sensor` `Active Timers` | JSON array | Compact `[{"ch":2,"act":0,"rem":595}]`, pushed on change and every `5 s` while active |

### Persistent Room Config (ESP32 NVS, Authenticated)

Stored in ESP32 NVS flash with immediate `sync_nvs_soon` flush (`100 ms` delay + `global_preferences->sync()`) so changes survive an ESP32 restart and sync live to every connected phone via `/events`. All relays and `Auto Mode` still force `ALWAYS_OFF` after a restart.

| Domain & Entity Name | Values | Purpose |
| --- | --- | --- |
| `text` `Switch Names` | Pipe-delimited (`max_length: 200`) | 8 friendly switch labels shared across all phones |
| `number` `Hidden Switches` | Bitmask `0–255` | Bit `i` hides switch `i+1` on the Room Plate (June still controls it by number/name) |

### Server-Sent Events (Live Stream)

- `GET /events` — ESPHome SSE stream emitting `ping` (`log: false`) and `state` events (`name_id`, `value`, `state`) used by the custom UI for live updates (authenticated).

### Embedded Custom Assets

- `GET /` — minimal `191 B` HTML loader referencing `/0.css`, `/0.js`, and `<esp-app></esp-app>` (authenticated)
- `GET /0.css` — gzipped `firmware/web/ryvo.css` (`4,608 B` gzip / `24,528 B` raw, authenticated)
- `GET /0.js` — gzipped `firmware/web/ryvo.js` (`34,974 B` gzip / `123,230 B` raw, authenticated), bundled from `firmware/web/src/{june_nlu.js,ryvo_voice.js,ryvo_gemini.js,ryvo_app.js}` via `node june/build_web.mjs`. Keeps the Room Plate layout intact (hiding spares marked hidden in ESP32 NVS) while simplifying **June's** pane (slim header with dot + Settings gear, no shortcut chips or technical text, fixed bottom input, unified Settings sheet, verified `localStorage` saving for last 50 chat messages, theme, voice settings, and Gemini key/model, plus live AI status badge and `Saved`/error toasts).

---

## 2. Optional Legacy PC Bridge (`june/june.py`)

No longer required for normal phone use because JUNE now runs in the browser directly from the ESP32 (`http://192.168.0.225/`). Kept only if you want an optional PC-side HTTPS proxy (`--https`) for in-page Web Speech microphone capture.

- **Default HTTP:** port `8080` (`http://<PC-IP>:8080/`)
- **Optional HTTPS:** pass `--https` for port `8443` (`https://<PC-IP>:8443/`) using an auto-generated self-signed certificate in `june/.certs/` (gitignored). Required by most mobile browsers to unlock the built-in Web Speech microphone button; keyboard voice typing works on both HTTP and HTTPS.
- **Auth:** Cookie session (`HttpOnly`, `SameSite=Lax`, `Secure` in `--https` mode), constant-time credential verification, 5-failure / 30 s per-IP lockout, and same-origin checks on `POST` routes.
- **Credentials:** Reads `web_username`/`web_password` from `firmware/nodes/secrets.yaml` for both ESPHome and JUNE login (override JUNE login with `june_username`/`june_password` in `secrets.yaml` or `JUNE_USERNAME`/`JUNE_PASSWORD` env vars; override node creds with `RYVO_WEB_USERNAME`/`RYVO_WEB_PASSWORD`).

### Endpoints

| Method & Path | Auth | Purpose |
| --- | --- | --- |
| `GET /health` | None | Returns `{"ok": true, "service": "june"}` |
| `GET /login` | None | Mobile-friendly login page |
| `POST /api/login` | None | JSON `{username, password}`; sets signed session cookie |
| `POST /api/logout` | Cookie optional | Clears session cookie and any pending confirmation |
| `GET /` | Session cookie | Main chat/voice UI (redirects to `/login` when unauthenticated) |
| `GET /api/status` | Session cookie | Queries relays, `Auto Mode`, sensors, and I2C connectivity from the node (fails fast if offline) |
| `POST /api/chat` | Session cookie | JSON `{message}`; executes single/multi-relay, `all_off`, `auto_mode`, sensor, status, or diagnostic commands. Requests to turn **everything ON** return `needs_confirmation: true` with a one-time 60 s `confirmation_token` without switching any relay. |
| `POST /api/confirm` | Session cookie | JSON `{token, approve}`; executes `all_on` only with a valid matching token from the same session (`409` if expired/invalid). |

### CLI Options

```powershell
.\.venv\Scripts\python.exe june\june.py [--host 0.0.0.0] [--port 8080] [--node http://192.168.0.225] [--https] [--secrets firmware\nodes\secrets.yaml]
```

### Supported Voice / Chat Phrases

- Relays: `"turn on the light"`, `"fan off"`, `"toggle relay 3"`, `"turn off relays 1, 2 and 3"`
- Everything OFF: `"turn off everything"`, `"all off"`
- Everything ON (asks confirmation first): `"turn on everything"`, `"all on"`, then confirm via button or `"yes"` / `"confirm"` (cancel via button or `"no"` / `"cancel"`)
- Auto mode: `"auto mode on"`, `"auto mode off"`, `"manual mode"`, `"is auto mode on"`
- Sensors / health: `"status"`, `"temperature"`, `"humidity"`, `"pressure"`, `"motion"`, `"mq2"`, `"diagnostics"`
