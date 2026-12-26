<p align="center">
  <img src="store/ryvo-icon-512.png" alt="Ryvo app icon" width="120"/>
</p>

<h1 align="center">Ryvo</h1>

<p align="center">
  <strong>A local-first smart room controller built around ESP32.</strong><br/>
  Control your room, automate routines, and talk to June &mdash; without depending on a cloud hub.
</p>

<p align="center">
  <img src="store/feature-graphic.png" alt="Ryvo feature graphic: local-first smart room controller with ESP32 and June assistant" width="100%"/>
</p>

<p align="center">
  <em>One ESP32. A self-hosted web UI and a native Android app. Room automation that keeps working locally.</em>
</p>

<table>
  <tr>
    <td align="center" width="25%">
      <img src="store/screenshots/01_switches.png" alt="Ryvo Room Plate screen showing Light and Fan on, Desk Lamp and Bedside off, indoor BME280 readings, motion status, MQ-2 voltage indicator, Auto Mode toggle, and All Off and All On buttons" width="100%"/><br/>
      <sub><strong>Switches &amp; sensors</strong> (Light)</sub>
    </td>
    <td align="center" width="25%">
      <img src="store/screenshots/02_june_chat.png" alt="Ryvo June chat screen showing an active fan countdown banner, English command replies, and explicit on-screen confirmation buttons before turning all 8 switches on" width="100%"/><br/>
      <sub><strong>June chat &amp; safety gate</strong> (Light)</sub>
    </td>
    <td align="center" width="25%">
      <img src="store/screenshots/03_timers_routines.png" alt="Ryvo Routines section in dark theme showing synced ESP32 clock time and saved routines Night Off, Morning Fan, and Study Mode with Run, Edit, and Delete actions" width="100%"/><br/>
      <sub><strong>ESP32 routines</strong> (Dark)</sub>
    </td>
    <td align="center" width="25%">
      <img src="store/screenshots/04_settings.png" alt="Ryvo Settings sheet in dark theme showing System, Light, and Dark appearance controls and the 8-channel switch name and visibility editor" width="100%"/><br/>
      <sub><strong>Settings &amp; visibility</strong> (Dark)</sub>
    </td>
  </tr>
</table>

---

## What is Ryvo?

Ryvo is a local-first ESP32 room automation system built with **ESPHome 2026.6.5** and **ESP-IDF**. The ESP32 hosts its own authenticated web interface directly from flash, and this repository also includes a native **Flutter Android app** (`app/`, package `com.iamaritrasaha.ryvo`, version `1.1.0+3`) that talks to the same authenticated REST and Server-Sent Events (`/events`) API.

> **Status note:** The Android app is built locally (signed APK for phone testing and signed AAB for build verification). It has **not** been released on Google Play. **First-time setup from the app is not available yet** on `main` (it is parked separately on tag `archive/first-time-setup`); boards are currently flashed via USB and configured through `secrets.yaml` or the fallback hotspot captive portal (`http://192.168.4.1/`).

## System architecture

<p align="center">
  <img src="docs/images/ryvo-architecture.svg" alt="Ryvo system architecture: browser UI, Android app, and June connect to the ESP32 over the LAN, which controls relays, sensors, timers, and routines" width="100%"/>
</p>

| Component | Runs where | Responsibility |
| --- | --- | --- |
| Room Plate UI | Browser (served from ESP32 flash) and Android app (`app/`) | Switch controls, live sensors, Auto Mode, timers, routines, Settings, and firmware updates |
| June assistant | Browser and Android app | Local English, Hindi, and Bengali command parsing, speech I/O, local-only memory, and optional Gemini fallback |
| ESPHome web server | ESP32 | HTTP Basic Auth, self-hosted web assets, entity REST API, `/events` SSE stream, `/ryvo/wifi/*`, and `/update` |
| Relay & automation logic | ESP32 | 8 GPIO relays, Auto Mode (motion &rarr; light, temperature &rarr; fan), countdown timers, and routine execution |
| Room config & routines | ESP32 NVS | Persistent switch names (`200 B` UTF-8 max), `Hidden Switches` mask, thresholds, Wi-Fi credentials, and 6 routine slots (`255 B` max) |
| App secrets & preferences | Android Keystore / `SharedPreferences` | Basic Auth password and optional Gemini API key in `flutter_secure_storage` (Keystore); non-secret UI prefs, chat history, memories, and weather cache in `SharedPreferences` |

## Features

### Room Plate & live control
- Eight relay channels (`Relay 1`&ndash;`8`), defaulting to `Light`, `Fan`, and `Spare 3`&ndash;`8`, with live updates over authenticated SSE (`/events`) and polling fallback.
- Shared switch renaming (`200 B` UTF-8 limit) and `Hidden Switches` bitmask (`0`&ndash;`255`) stored in ESP32 NVS.
- Indoor telemetry from BME280 (`Temperature`, `Humidity`, `Pressure`), PIR `Motion`, `WiFi Signal`, hardware health (`BME280 Connected`, `MCP23017 Connected`), and `MQ-2 Voltage` indicator (always marked **Not a safety alarm**).
- **Auto Mode:** Motion controls `Relay 1` (Light) and temperature controls `Relay 2` (Fan), using flash-persisted `Fan Temp Threshold` and `Motion Light Timeout`.
- **Light, Dark, and System themes** matching `firmware/web/ryvo.css` tokens.

### Safety-first controls (Android app & web UI)
- **All On always requires confirmation** across Room Plate, timers, June local commands, and Gemini tool batches (including blocking 8 individual `set_switch(..., "on")` calls or `set_timer(9, "on")`).
- **All Off stops routines first** in the Android app (presses `Routine Stop` and checks `Routine State` is idle before turning all 8 relays off). Note: the current embedded web app presses `Routine Queue Cancel` (clears pending queue only).
- **Board-confirmed state:** The Android app never marks a switch, name, visibility mask, timer, routine, Wi-Fi change, or firmware update successful until confirmed by SSE or read-back `GET` (and for OTA, reconnect + `current_version` verification).

### Timers & routines (ESP32-native)
- Up to 8 non-restoring countdown timers (`Timer Command`), ticking offline every second on the ESP32 even when phones are disconnected.
- Up to 6 NVS routine slots (`name|sched|steps`, max `16` steps, `255 B` UTF-8 limit, exact-second waits). The wire format has **no all-on representation**.
- Daily/weekday/weekend schedules use SNTP time in `Asia/Kolkata` and run only when time is synced.

### Settings, Data Sources & Wi-Fi (Android app & web UI)
- **Switches:** Rename and show/hide channels with a live UTF-8 byte counter.
- **Data Sources:** Optional outdoor weather from `https://api.open-meteo.com/v1/forecast` (HTTPS only, cached, stale detection, no Basic Auth sent off-LAN). In the Android app, latitude and longitude are **manual only** &mdash; zero location permission is requested. Auto Mode always uses the ESP32 BME280 only.
- **Connectivity (Wi-Fi):** Scan nearby networks, connect via `/ryvo/wifi/*` with verify-before-save and rollback on failure, and recovery hints (`ryvo-room1.local` / `192.168.4.1`). Wi-Fi passwords are never persisted on the phone.
- **Firmware Update:** Manual GitHub release check (`update_interval: never`), release notes, restart warning, explicit `Install & restart` confirmation, ESPHome OTA error hints (`16`&ndash;`18`, `128`&ndash;`146`, `255`), reconnect + `current_version` confirmation, and offline `.bin` upload (`POST /update`). In the Android app, picking a `.bin` uses Android's `ACTION_OPEN_DOCUMENT` picker (no storage permission) and copies to app cache to avoid Binder size limits. Unchanged version after manual upload is reported honestly as **Unconfirmed**, never **Updated**.

### June &mdash; local-first room assistant
- **English, Hindi, and Bengali** (native and Latin script), with local NLU covering switch names/aliases, ranges, exceptions, negations, follow-up context, timers, routines, sensors, and node SNTP time.
- **Speech on Android:** Native Android `TextToSpeech` (prefers `en-IN` voices, rate/pitch/mute/preview/stop, speech sanitizer) and `RecognizerIntent.ACTION_RECOGNIZE_SPEECH` (works over plain LAN HTTP with **no `RECORD_AUDIO` permission** in the app manifest).
- **Local-only memory:** Up to 50 notes stored on the device, automatically refusing password/API key/PIN/OTP-like text across English, Hindi, and Bengali.
- **Optional Gemini chat:** Default model `gemini-3.1-flash-lite` over HTTPS only, key stored in Android Keystore on Android (or browser `localStorage` on web). Strict tool allowlist: `set_switch`, `all_off`, `get_status`, `set_timer`, `cancel_timer`.

## Hardware & wiring (Room 1)

Target board: **ESP32 DevKit WROOM-32** (`firmware/boards/esp32-room1.yaml`).

The diagram shows **low-voltage logic connections only** &mdash; it is **not** a mains wiring diagram.

<p align="center">
  <img src="docs/images/ryvo-room1-wiring.svg" alt="Pin-by-pin ESP32 wiring diagram for relay inputs, shared I2C BME280 and MCP23017 bus, wall switches, PIR motion sensor, and MQ-2 voltage divider" width="100%"/>
</p>

| Function | ESP32 pin | Terminal / device | Notes |
| --- | --- | --- | --- |
| Relays 1&ndash;8 | `GPIO16`, `GPIO17`, `GPIO18`, `GPIO19`, `GPIO23`, `GPIO25`, `GPIO26`, `GPIO33` | Relay board `IN1`&ndash;`IN8` | `relay_active_low: "true"` in `ryvo-room1-full.yaml`; verify polarity and 3.3 V logic compatibility. All relays start **OFF**. |
| I2C bus | `GPIO21` (SDA), `GPIO22` (SCL), `3V3`, `GND` | BME280 (`0x76`) &amp; MCP23017 (`0x20`) | Shared bus, `100kHz`. Keep pull-ups at **3.3 V** (ESP32 GPIOs are not 5 V tolerant). |
| Wall switches 1&ndash;8 | Via MCP23017 | MCP23017 `GPA0`&ndash;`GPA7` to `GND` | Low-voltage dry-contact inputs only (`50 ms` debounce, pull-ups enabled, inverted). **Never connect mains voltage to MCP23017 or ESP32.** |
| PIR motion | `GPIO27` | HC-SR501-style `OUT` | Confirm `OUT` never exceeds **3.3 V**. |
| MQ-2 analog indicator | `GPIO34` (input-only) | `AO` via `10 kΩ` / `20 kΩ` divider to `GND` | `mq2_divider_ratio: "1.5"`. **Uncalibrated indicator only &mdash; not a gas alarm or safety device; controls nothing.** Floats when disconnected. |
| Onboard LED | `GPIO2` (internal PWM) | DevKit blue LED | Setup pulse / breathing glow; internal only (not an API entity). |

> **Mains wiring warning:** Working with AC mains electricity can cause fatal shock or fire. Mains wiring requires appropriate isolation, enclosures, fusing, and a qualified electrician. Always bench-test relay logic polarity and low-voltage connections before any mains load is attached.

## Firmware setup

### Requirements
- ESP32 DevKit WROOM-32
- Python virtual environment with **ESPHome 2026.6.5**
- Node.js (to rebuild `firmware/web/ryvo.js` and run JavaScript tests)
- USB serial cable for the first flash

### 1. Create `firmware/nodes/secrets.yaml` (gitignored)

```yaml
wifi_ssid: "YOUR_WIFI_SSID"
wifi_password: "YOUR_WIFI_PASSWORD"
fallback_ap_password: "STRONG_AP_PASSWORD"
ota_password: "STRONG_OTA_PASSWORD"
api_encryption_key: "BASE64_32BYTE_KEY"
web_username: "ryvo"
web_password: "STRONG_WEB_PASSWORD"
```

Never commit `secrets.yaml` or share its values. Note: `owner_login.yaml` and `signed_ota_verification` are currently spike modules and are **not** included in the live `ryvo-room1-full.yaml`.

### 2. Rebuild web assets & run JS tests (if editing `firmware/web/src/`)

```powershell
node june/build_web.mjs
node --check firmware/web/ryvo.js
node june/test_entity_contract.mjs
node june/test_firmware_config.mjs
node june/test_june_nlu.mjs
node june/test_june_lang.mjs
node june/test_june_memory.mjs
node june/test_voice.mjs
node june/test_gemini.mjs
node june/test_wifi.mjs
node june/test_data_sources.mjs
node june/test_update_ui.mjs
```

### 3. Validate, compile, and flash

```powershell
# Optional: set PLATFORMIO_CORE_DIR if your PlatformIO cache lives outside your home dir.
.\.venv\Scripts\python.exe -m esphome config firmware\nodes\ryvo-room1-full.yaml
.\.venv\Scripts\python.exe -m esphome compile firmware\nodes\ryvo-room1-full.yaml

# First flash over USB (replace COMx with your board port):
.\.venv\Scripts\python.exe -m esphome upload firmware\nodes\ryvo-room1-full.yaml --device COMx

# Subsequent OTA updates (replace <board-ip> or use ryvo-room1.local):
.\.venv\Scripts\python.exe -m esphome upload firmware\nodes\ryvo-room1-full.yaml --device <board-ip>
```

Recorded baseline Room 1 build (before `ota_update.yaml`): `1,026,615 B` flash (`55.9%` of OTA partition), `53,628 B` RAM (`16.4%`). Adding `ota_update.yaml` (TLS client stack) brings ESP32 firmware spikes to ~`1.15 MB` (`~62.5%` of OTA partition, see `docs/setup-update-plan.md`).

## Building the Android app

### Requirements
- Flutter **3.50.3** (stable) / Dart **^3.14.3**
- JDK **17** and Android SDK (`minSdk 23`, Kotlin/Java 17)
- A release signing keystore stored **outside** the repository

### Release signing setup (keep keys outside Git)

`app/android/app/build.gradle.kts` loads release signing credentials in this order and refuses to build release artifacts if none exist:
1. `RYVO_KEY_PROPERTIES` environment variable
2. `~/.ryvo-keys/key.properties`
3. `app/android/key.properties` (gitignored)

The properties file expects `storeFile`, `storePassword`, `keyAlias`, and `keyPassword`. Never commit `.jks`, `.keystore`, or `key.properties` files.

### Analyze, test, and build

```powershell
Push-Location app
flutter analyze
flutter test -r expanded
flutter build apk --release
flutter build appbundle --release
Pop-Location
```

Current app version: `1.1.0+3` (`com.iamaritrasaha.ryvo`). Outputs:
- APK: `app/build/app/outputs/flutter-apk/app-release.apk`
- AAB: `app/build/app/outputs/bundle/release/app-release.aab`

Android manifest permissions: `INTERNET`, `ACCESS_NETWORK_STATE`, and `CHANGE_WIFI_MULTICAST_STATE` only (no location, camera, microphone, or storage permissions; `android:allowBackup="false"`).

## Security & safety limits

- **Plain HTTP on the LAN:** The ESP32 web server does not support TLS. HTTP Basic Auth credentials (base64 only, **not encrypted**), switch/timer/routine commands, Wi-Fi passwords sent to `/ryvo/wifi/connect`, and `.bin` uploads travel in cleartext over your local Wi-Fi. Anyone sniffing or intercepting traffic on the same network can read credentials or spoof responses.
- **Keep Ryvo off the internet:** Never port-forward, enable UPnP, or place the ESP32 in a DMZ. Use a trusted home LAN (ideally an isolated IoT SSID/VLAN). ESPHome's web server has no CSRF protection, so avoid browsing untrusted sites in a browser signed in to Ryvo.
- **Android transport guard:** `network_security_config.xml` sets `cleartextTrafficPermitted="false"` by default, allowing cleartext only for `*.local` and `192.168.4.1`, and explicitly forbidding cleartext for cloud hosts (`generativelanguage.googleapis.com`, `googleapis.com`, `api.open-meteo.com`, `github.com`, `githubusercontent.com`). Because `dart:io`'s `HttpClient` ignores Android XML rules, `LocalHttpPolicy` in Dart also restricts plain HTTP to `.local` and private RFC1918 IPv4 addresses and blocks Basic Auth headers off-LAN and across redirects.
- **Credential storage:** On Android, the Ryvo password and optional Gemini API key are stored only in Android Keystore (`flutter_secure_storage`). On the web UI, Gemini keys are stored in browser `localStorage`.
- **Safe defaults:** All 8 relays and Auto Mode start **OFF** after boot, restart, or OTA update. Timers and active routine runs do not resume after reboot. `MQ-2` is an uncalibrated indicator only, **not a safety alarm**.

## Untested on real hardware

The Android app passes `flutter analyze` (0 issues) and 47/47 unit/widget tests against mock HTTP/SSE servers, and all 14 `june/test_*.mjs` suites pass. The following have **not** yet been verified on real hardware or a physical phone:

- Physical Android app verification of `/ryvo/wifi/connect` network switching and rollback, `Hidden Switches` NVS round-trips, and live mDNS/NSD discovery across home routers
- Real Android `TextToSpeech` playback, installed `en-IN` / `hi-IN` / `bn-IN` voices, and `RecognizerIntent` speech dialog on a phone
- Live Open-Meteo HTTPS weather fetches on mobile networks and live Gemini API calls (no live API key used in automated tests)
- Live GitHub release OTA download, reboot, rollback, and offline `.bin` multipart upload via `ACTION_OPEN_DOCUMENT` from the Android app to the ESP32
- On-device enforcement and rollback testing of `signed_ota_verification` (`ryvo-room1-full.yaml` does not yet enable it)
- `ryvo-room1-full.yaml` runtime owner-login changes (`owner_login.yaml` is only wired into spike configs)
- First-time setup flow from the Android app (not in `main`; parked at tag `archive/first-time-setup`, never flashed)
- `firmware/boards/esp8266-example.yaml` and `firmware/nodes/ryvo-esp8266-example.yaml` (schema/template only, never flashed)

## Project layout

```text
ryvo/
├── app/                         # Flutter Android app (com.iamaritrasaha.ryvo, v1.1.0+3)
│   ├── android/                 # Manifest, network_security_config, MainActivity (NSD/TTS/STT/SAF)
│   ├── lib/
│   │   ├── core/                # Theme tokens, LocalHttpPolicy, RoutineCodec, SwitchConfigCodec
│   │   ├── data/                # REST, SSE, NSD discovery, Data Sources, Wi-Fi, OTA, SecretStore
│   │   ├── june/                # EN/HI/BN NLU, language layer, memory, voice, Gemini client
│   │   ├── state/               # Session, Room, and June controllers
│   │   └── ui/                  # Sign-in, Room Plate, Timers, Routines, June, Settings, Firmware Update
│   └── test/                    # 47 unit & widget tests
├── docs/
│   ├── api.md                   # REST, SSE, timers, routines, and NVS API reference
│   ├── setup-update-plan.md     # OTA, signing, and recovery design notes
│   ├── two-board-plan.md        # Future second-board design (not started)
│   └── images/                  # Architecture and Room 1 wiring SVGs
├── firmware/
│   ├── boards/                  # MCU profiles (esp32-room1.yaml, esp8266-example.yaml)
│   ├── common/base.yaml         # Shared Wi-Fi, OTA, API, recovery
│   ├── modules/                 # relays, wall_switches, sensors, auto_mode, timers, routines,
│   │                            # room_config, web_ui, owner_login, ota_update, wifi_manager
│   ├── nodes/                   # ryvo-room1-full.yaml, minimal baseline, spike configs
│   └── web/                     # Self-hosted Room Plate + June web app & generated ryvo.js
├── june/                        # Web bundle builder (build_web.mjs), 14 test suites, legacy june.py
├── store/                       # README / store graphics and 1080x1920 RGB screenshots
└── tools/                       # make_release.py and test_make_release.py
```

## Documentation

- [ESPHome REST, SSE, timers, routines and NVS API](docs/api.md)
- [Setup, OTA update, signing, and USB restore plan](docs/setup-update-plan.md)
- [Board contract and how to add a board](firmware/boards/README.md)
- [Module configuration notes](firmware/modules/README.md)
- [Two-board system plan (not started)](docs/two-board-plan.md)

---

<p align="center">
  <strong>Ryvo</strong><br/>
  Local control. Explicit automation. No cloud hub required.
</p>
