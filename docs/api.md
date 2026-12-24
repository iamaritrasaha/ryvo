# Ryvo Room 1 API Reference

Reference for the ESPHome 2026.6.5 web server on `ryvo-room1` (`192.168.0.225`, port `80`), including the self-hosted custom UI + browser-side JUNE chat (`firmware/web/ryvo.css`, `firmware/web/ryvo.js`). The PC-hosted `june/june.py` bridge is kept only as an optional legacy fallback.

> **Security:** Never commit or paste values from `firmware/nodes/secrets.yaml`. HTTP Basic Auth (`web_username` / `web_password` from `firmware/nodes/secrets.yaml`) protects `/`, `/0.css`, `/0.js`, `/events`, and all entity GET/POST endpoints.

---

## 1. ESPHome Node (`http://192.168.0.225`)

- **Firmware version:** ESPHome `2026.6.5` (`esp-idf`, `esp32dev` / WROOM-32)
- **Web server:** port `80`, `version: 2`, `local: false`, `css_url: ""`, `js_url: ""`, `css_include: ../web/ryvo.css`, `js_include: ../web/ryvo.js`, `log: false`, `ota: false` (no external CDN, server, or PC required; OTA stays on native `esphome` port `3232` with `ota_password`)
- **Compiled size:** `1,026,615 B` (`55.9%` of `1,835,008 B` OTA partition; `RAM 16.4%` / `53,628 B`; `808,393 B` free OTA headroom)
- **SNTP time source:** `node_time` (`Asia/Kolkata`). Required by routine daily schedules; the UI shows a "time not synced" warning until the clock is valid, and scheduled routines simply do not fire (nothing is replayed later)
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
| `mq2_voltage` | `MQ-2 Voltage` | ADC `GPIO34` (`12db`, 5 samples, via divider) | **Indicator only — controls nothing.** Multiplier `${mq2_divider_ratio}` is `1.5` (10k/20k divider: pin voltage x 1.5 = module AO voltage) |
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
| `text` `Timer Command` | `t\|a\|s` (`t` 1-8 or 9 = all, `a` 0/1, `s` 0-86400; `s` 0 cancels) | **Atomic apply** (B6): one POST sets or cancels a timer slot, so two writers can never interleave. Malformed values are ignored. The legacy entities below remain for compatibility |
| `number` `Timer Target` | `1–8` (relay 1–8), `9` (all 8) | Target channel for `Timer Apply` (legacy register flow) |
| `number` `Timer Action` | `0` (`OFF`), `1` (`ON`) | Action to run when timer expires (legacy register flow) |
| `number` `Timer Seconds` | `0–86400` (`0` cancels) | Countdown duration in seconds (legacy register flow) |
| `button` `Timer Apply` | `POST .../press` | Applies `(target, action, seconds)` from the legacy numbers and publishes `Active Timers` |
| `button` `Timer Cancel All` | `POST .../press` | Clears all 8 timer slots immediately |
| `text_sensor` `Active Timers` | JSON array | Compact `[{"ch":2,"act":0,"rem":595}]`, pushed on change and every `5 s` while active |

Example: `curl -u "$RYVO_USER:$RYVO_PASS" -X POST -H "Content-Length: 0" "http://192.168.0.225/text/Timer%20Command/set?value=2%7C0%7C600"` sets `fan off in 10 minutes`; `9|0|0` cancels all timers.

### Routines (ESP32, Authenticated)

Routines are saved and executed entirely on the ESP32 (`interval: 1s` engine), so they survive restarts and keep running with the phone page closed. Only switch actions, all-off, and delays are representable — the wire format has **no encoding for "turn everything on"**, so no routine can bypass the on-screen all-on confirmation. Malformed or oversized slots are ignored (the run finishes without touching any relay). A restart never switches anything on by itself: all relays stay `ALWAYS_OFF` at boot, the run state and the queue are non-restoring, and missed schedule minutes are never replayed (per-slot fired-minute dedup uses non-restoring globals, and schedules only fire once SNTP time is valid and the node has been up for at least 65 s). Run requests that arrive while another routine is running are queued (up to 8) and executed in order when the current one finishes. The queue is cancelled **only by explicit intent**: `Routine Stop`, the `Routine Queue Cancel` button (the app presses it as part of a deliberate human "all off" — All Off button, June voice, Gemini tool, another phone), or a restart. Relays merely *becoming* all off never cancels it: a routine's own `0:0` step, timers expiring, Auto Mode, or a single switch flipped off leave pending routines untouched.

| Domain & Entity Name | Values | Purpose |
| --- | --- | --- |
| `text` `Routine Slot 1` … `Routine Slot 6` | `max_length: 255`, NVS-restored (`sync_nvs_soon`) | Routine definition wire string (format below); empty string = free slot |
| `button` `Routine Run 1` … `Routine Run 6` | `POST .../press` | Requests that slot's routine; the 1 s engine validates it before acting. A request while another routine is running is **queued** (up to 8) instead of preempting — the running routine always finishes. `Routine State` reports the queue depth in `q` |
| `button` `Routine Stop` | `POST .../press` | Stops the running routine, clears its pending delay and **cancels the whole queue** |
| `button` `Routine Queue Cancel` | `POST .../press` | Cancels the **pending queue only**; a running routine is never affected (only `Routine Stop` aborts it). The app presses this automatically before a deliberate human "all off" |
| `text_sensor` `Routine State` | JSON, pushed on change, every `5 s` while running and once a minute while idle | `{"sync":1,"clk":"22:31:05","q":0,"run":null}` or `{"sync":1,"clk":"22:31:05","q":2,"run":{"slot":0,"name":"good night","step":1,"of":4,"wait":3599}}` (`sync` = SNTP clock valid, `q` = queued routines; the idle minute publish keeps the UI's copy of the node clock fresh) |

Wire format: `name|sched|steps`

- `name` — friendly name, up to 24 characters (the app strips `|`, `\`, `"`, `/`, newlines, and tabs)
- `sched` — `-` (manual only, no schedule) or `HHMM;DDDDDDD` where `DDDDDDD` are day bits `Mon..Sun` (e.g. `2300;1100011` = 23:00 on Mon/Tue/Sun; `1111111` = every day)
- `steps` — comma-separated list of `ch:act` (channel `1-8`, `0` = off / `1` = on), `0:0` (all off), `w<seconds>` (delay, `1-86400`); capped to 16 steps

Example: `good night|2300;1111111|1:0,2:1,w3600,2:0` — at 23:00 daily: light off, fan on, wait 1 h, fan off.

Endpoints (all authenticated, URL-encoded names as usual):

```bash
curl -u "$RYVO_USER:$RYVO_PASS" http://192.168.0.225/text/Routine%20Slot%203
curl -u "$RYVO_USER:$RYVO_PASS" -X POST -H "Content-Length: 0" "http://192.168.0.225/text/Routine%20Slot%203/set?value=good%20night%7C-%7C1%3A0"
curl -u "$RYVO_USER:$RYVO_PASS" -X POST -H "Content-Length: 0" http://192.168.0.225/button/Routine%20Run%203/press
curl -u "$RYVO_USER:$RYVO_PASS" -X POST -H "Content-Length: 0" http://192.168.0.225/button/Routine%20Stop/press
```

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
- `GET /0.css` — gzipped `firmware/web/ryvo.css` (`5,083 B` gzip / `27,229 B` raw, authenticated)
- `GET /0.js` — gzipped `firmware/web/ryvo.js` (`57,656 B` gzip / `202,787 B` raw, authenticated), bundled from `firmware/web/src/{june_nlu.js,june_lang.js,ryvo_memory.js,ryvo_voice.js,ryvo_gemini.js,ryvo_app.js}` via `node june/build_web.mjs`. Keeps the Room Plate layout intact (hiding spares marked hidden in ESP32 NVS) while simplifying **June's** pane (slim header with dot + Settings gear, no shortcut chips or technical text, fixed bottom input, unified Settings sheet, verified `localStorage` saving for last 50 chat messages, theme, voice settings, Gemini key/model, June's memory list, and the routine editor with day chips and time-sync badge; live AI status badge and `Saved`/error toasts; offline Bengali/Hindi/English command parsing with localized replies and matching `bn-IN`/`hi-IN` speech voices).

---

## 2. June Chat Commands (Browser, Offline)

June parses these locally in the browser — zero API quota, no internet needed for switching. Bengali, Hindi, and English are understood in native or Latin script, including mixed messages; June replies in the language used and reads replies with a matching voice when the phone has one installed (she says so in text if not). Anything unrecognized falls through to optional Gemini chat. When unsure, June asks instead of switching.

- **Switches:** `"turn on the light"`, `"fan off"`, `"toggle relay 3"`, `"turn off relays 1, 2 and 3"`, context follow-ups (`"turn it on"`, `"turn it back on"`), negations (`"don't turn on the light"`)
- **Everything:** `"all off"`, `"turn off everything"`; `"all on"`, `"turn on everything"` always asks the on-screen confirmation (60 s expiry; `yes` / `go ahead` / `no` / `cancel` or localized confirm words also answer it)
- **Timers (ESP32-run):** `"fan off in 10 minutes"`, `"set a timer for relay 2 off in 10 minutes"`, `"turn off everything in 5 minutes"` and `"all on in 10 minutes"` (both ask confirmation), `"cancel fan timer"`, `"cancel all timers"`, `"any timers running?"`
- **Memory (this browser only):** `"remember that the fan is above my desk"`, `"what do you remember"`, `"forget that"`, `"forget the fan memory"` (asks when ambiguous); view, edit, and delete in Settings. June refuses to store anything that looks like a password, key, or token — in English, Hindi, or Bengali — and says so.
- **Routines:** `"create a routine called good night: light off, fan on, fan off after 1 hour"` with an optional schedule (`"every day at 10:30 pm"`, `"weekdays at 6:30 am"`, `"weekends at 9 am"`, `"monday at 7am"`); `"run good night"`, `"what routines do i have"`, `"delete routine good night"`, `"cancel the routine"`. All-on steps are refused (`"create a routine called blast: turn everything on"` asks you to tap the confirmation instead). Bare `"good night"` still means the all-off sleep shortcut; routines need `"run good night"`. Create, edit, run, and delete also work from Settings.
- **Status / sensors:** `"status"`, `"temperature"`, `"humidity"`, `"what time is it"` (answered from the ESP32's SNTP clock while it is synced and fresh, falling back to the phone clock)
- **Identity:** `"who made you"` — June knows she was made by Aritra Saha, who goes by Hrik.

---

## 3. Optional Legacy PC Bridge (`june/june.py`)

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
