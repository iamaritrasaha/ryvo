<p align="center">
  <img src="store/ryvo-icon-512.png" alt="Ryvo app icon (golden yellow)" width="120"/>
</p>

<h1 align="center">Ryvo</h1>

<p align="center">
  <strong>A private, local-first smart room controller built around ESP32.</strong><br/>
  Set up with a QR card over Wi-Fi, control 8 switches and Relay LEDs, run routines on the board, and talk to June without depending on a cloud hub.
</p>

<p align="center">
  <img src="store/feature-graphic.png" alt="Ryvo feature graphic with golden yellow house mark: Your room, on your phone." width="100%"/>
</p>

<table>
  <tr>
    <td align="center" width="20%">
      <img src="store/playstore/01_control.png" alt="Your Room, One Tap: Control 8 switches over encrypted Wi-Fi" width="100%"/><br/>
      <sub><strong>Room Plate</strong></sub>
    </td>
    <td align="center" width="20%">
      <img src="store/playstore/02_june.png" alt="Meet June: Natural control in English, Hindi and Bengali" width="100%"/><br/>
      <sub><strong>June Assistant</strong></sub>
    </td>
    <td align="center" width="20%">
      <img src="store/playstore/03_routines.png" alt="Timers and Routines running natively on the ESP32" width="100%"/><br/>
      <sub><strong>Timers &amp; Routines</strong></sub>
    </td>
    <td align="center" width="20%">
      <img src="store/playstore/04_settings.png" alt="Light and dark themes, switch names, and Relay LEDs" width="100%"/><br/>
      <sub><strong>Settings &amp; LEDs</strong></sub>
    </td>
    <td align="center" width="20%">
      <img src="store/playstore/05_security.png" alt="QR Wi-Fi onboarding, AES-256-GCM encryption, signed OTA rollback, and 10 s reset" width="100%"/><br/>
      <sub><strong>Setup &amp; Security</strong></sub>
    </td>
  </tr>
</table>

---

## What is Ryvo?

Ryvo is a local-first ESP32 room controller built with **ESPHome 2026.6.5** (ESP-IDF 5.5.4) and a native **Flutter Android app** (`app/`, package `com.iamaritrasaha.ryvo`, version `1.1.0+18`).

In the paired-only product build (`firmware/nodes/ryvo-room1-public.yaml`), each board ships with a unique per-board ID, setup code, hotspot name (`ryvo-<id6>-setup`), and hostname (`ryvo-<id6>.local`). The Android app and firmware communicate exclusively over mutually authenticated, AES-256-GCM encrypted `/ryvo/v1/*` endpoints served by a dedicated ESP-IDF HTTP server (`16 KB` task stack, `CONFIG_LWIP_MAX_SOCKETS=16`). Legacy Basic Auth sign-in, manual IP login, and discovery of non-paired boards have been removed from the app.

> **Release status:** End-to-end Wi-Fi QR pairing and encrypted LAN reconnect are proven on real hardware (`ESP32-D0WD-V3` rev `3.1`, board `ryvo-7d2106`). Signed firmware `v1.1.0` (`16 KB` `httpd` stack, exact HTTP status codes) is live at [GitHub Releases](https://github.com/iamaritrasaha/ryvo/releases/tag/v1.1.0). The latest post-audit firmware and paired-only Android app (`1.1.0+18`) are built, signed, and verified locally; the Play Store listing kit is ready in [store/LISTING.md](store/LISTING.md). Legacy firmware and `firmware/web/` remain in Git for reference.

## Features

### Wi-Fi QR onboarding (no Bluetooth, no PC)
- Open Ryvo, tap **Add device**, and scan the printed A7 setup card (manual typed code and hotspot fallbacks included).
- Joins the board's unique 2.4 GHz hotspot (`ryvo-<id6>-setup`), scans 2.4 GHz networks over an encrypted handshake, pairs with P-256 ECDH, finds `ryvo-<id6>.local` (with strict `_ryvo._tcp` NSD and RFC1918 `/24` port-80 probe fallbacks, cryptographically verified by `board_id` and `board_proof`), and lets you name your room and switches.
- Resumable if interrupted after pairing, cancels pending hotspot joins safely on Back or close, retries by rejoining the setup hotspot automatically, and reconnects your phone to home Wi-Fi when setup finishes or cancels.
- Hold the onboard **BOOT** button (`GPIO0`) for **10 seconds** to wipe pairings and Wi-Fi while keeping the printed card's code, hotspot password, and room/LED settings intact.

### Room Plate, Relay LEDs & automation
- **8 relay channels** (`Relay 1` to `8`), defaulting to `Light`, `Fan`, and `Spare 3` to `8`. All relays stay safely **OFF** during boot, setup, reset, and OTA updates.
- **8-LED WS2812 strip on `GPIO13`** (`GRB`): sync toggle, global brightness, per-LED relay mapping mask, and independent ON/OFF colors persisted in NVS across reboots, resets, and updates.
- **Safety confirmations:** "All On" always requires explicit confirmation. "All Off" stops active routines first and verifies idle state.
- **Indoor sensors:** BME280 (`Temperature`, `Humidity`, `Pressure`), PIR `Motion`, `WiFi Signal`, hardware health flags, and `MQ-2 Voltage` indicator (always marked **Not a safety alarm**).
- **Auto Mode:** Motion drives `Relay 1` (Light) and temperature drives `Relay 2` (Fan), with NVS-persisted thresholds.
- **ESP32-native timers & routines:** Up to 8 countdown timers and 6 NVS routine slots (`16` steps max, `255 B` UTF-8 limit, no all-on wire representation) running even when your phone is closed.

### June home-automation assistant
- Specialized to Ryvo hardware, Relay LEDs, room sensors, timers, and routines (no creator verification gate).
- Understands **English, Hindi, and Bengali** (native and Latin script), with follow-up context and explicit ambiguity clarification.
- Supports local memory (refuses passwords/keys/OTPs), native Android TTS/STT, and optional Gemini chat/TTS using your own API key stored in Android Keystore.

### Security & signed OTA updates
- **Paired encryption & reliability:** P-256 ECDH pairing, HKDF-SHA256 session keys, AES-256-GCM body encryption, monotonic per-session SSE nonces, serialized client request sequencing, strictly increasing replay counters, and a deadlock-free main-loop command/state pipeline on `/ryvo/v1/*` (web control page, Basic Auth, native API, and native OTA are disabled in `ryvo-room1-public.yaml`).
- **Signed firmware (ESP32 rev 3.0+):** RSA-3072 signature verification on update, embedded `RYMT` metadata (`project_name` + `version`) at offset `288`, strict semver anti-downgrade (anti-rollback eFuses stay off), strict `chipFamily: "ESP32"` manifest parsing, HTTPS-only 302 redirect handling for GitHub Releases, partition-bounded OTA uploads, and automatic bootloader rollback on failed boot (`boot_is_good_after: 1min`).
- **One-tap app updates:** Checks `https://github.com/iamaritrasaha/ryvo/releases/latest/download/manifest.json` over verified HTTPS (following HTTPS-only redirects), displays release notes, shows progress, guards against concurrent upload/download races, and confirms the new version after reboot.
- **Factory provisioning tool:** [tools/factory_provision.py](tools/factory_provision.py) defaults to dry run, refuses chip revisions below `3.0`, signs and verifies before flashing, protects already-set-up boards with verified full-flash backups and double confirmation, runs the unclaimed USB-serial RGB LED test (`RYVO_FACTORY_LED_TEST <id6>`, zero HTTP surface, never switches relays), prevents `--skip-led-test` from emitting a green `PASSED` card without `--pending-led`, verifies the rendered A7 card PNG pixels with [tools/qr_verify.py](tools/qr_verify.py), and parses the decoded QR with the app's own `PairingQrPayload.tryParse`.

## Hardware & wiring (Room 1)

Target board: **ESP32 DevKit WROOM-32, chip revision 3.0+** (`firmware/boards/esp32-room1.yaml`). Logic connections only (not a mains wiring diagram).

<p align="center">
  <img src="docs/images/ryvo-room1-wiring.svg" alt="Pin-by-pin ESP32 wiring diagram for relays, I2C sensors, wall switches, PIR motion, and MQ-2 voltage divider" width="100%"/>
</p>

| Function | ESP32 pin | Terminal / device | Notes |
| --- | --- | --- | --- |
| Relays 1 to 8 | `GPIO16`, `GPIO17`, `GPIO18`, `GPIO19`, `GPIO23`, `GPIO25`, `GPIO26`, `GPIO33` | Relay board `IN1` to `IN8` | `relay_active_low: "true"`. Always start **OFF**. |
| Relay LED strip | `GPIO13` | 8-LED **WS2812** `DIN` (`GRB`) | External `5V` supply + common `GND`; optional `330` to `470` ohm series resistor. |
| I2C bus | `GPIO21` (SDA), `GPIO22` (SCL), `3V3`, `GND` | BME280 (`0x76`), MCP23017 (`0x20`) | `100kHz`, 3.3 V pull-ups only. |
| Wall switches 1 to 8 | Via MCP23017 | `GPA0` to `GPA7` to `GND` | Low-voltage dry contact only (`50 ms` debounce). |
| PIR motion | `GPIO27` | HC-SR501-style `OUT` | Confirm `OUT` never exceeds **3.3 V**. |
| MQ-2 indicator | `GPIO34` (input-only) | `AO` via `10 kΩ` / `20 kΩ` divider | `mq2_divider_ratio: "1.5"`. **Not a safety alarm.** |
| BOOT reset button | `GPIO0` | Onboard BOOT button | Hold `10 s` to reset pairings and Wi-Fi (keeps card code). |
| Onboard LED | `GPIO2` (internal PWM) | DevKit blue LED | Setup pulse / breathing glow. |

> **Mains wiring warning:** Working with AC mains electricity can cause fatal shock or fire. Use proper isolation, enclosures, fusing, and a qualified electrician. Bench-test all low-voltage logic with no mains load attached.

## Quick Commands

### One command for everything
```powershell
# Already-flashed board -> run RGB LED test, verify QR, generate & open A7 card:
.\tools\ryvo_all.ps1 -Mode card -Port COM5

# Same, when the 8-LED strip is not wired yet (marks card PENDING instead of PASSED):
.\tools\ryvo_all.ps1 -Mode card -Port COM5 -PendingLed

# Build firmware + signed OTA bundle + signed APK + signed AAB + run all tests:
.\tools\ryvo_all.ps1 -Mode build

# Full guarded erase, backup (if already set up), flash, verify, LED test & open card:
.\tools\ryvo_all.ps1 -Mode provision -Port COM5

# Everything end-to-end (build all artifacts + provision board + open card):
.\tools\ryvo_all.ps1 -Mode all -Port COM5
```

### Firmware validation & tests
```powershell
node june/test_pairing_firmware.mjs
node june/test_firmware_config.mjs
node june/test_entity_contract.mjs
.\.venv\Scripts\python.exe tools/test_make_release.py
.\.venv\Scripts\python.exe tools/test_factory_provision.py
.\.venv\Scripts\python.exe -m esphome compile firmware\nodes\ryvo-room1-public.yaml
```

### Factory provisioning (defaults to dry run)
```powershell
# Dry run (reads board info, signs & verifies in temp dir, writes nothing)
.\.venv\Scripts\python.exe tools/factory_provision.py --port COM5 `
  --key D:\Development\Ryvo-signing\ryvo-release-key.pem `
  --pub-key firmware\keys\ryvo-release-pub.pem `
  --out-dir D:\RyvoCards

# Execute (requires typed MAC, verified backup if already set up, and visual OFF/PASS checks)
.\.venv\Scripts\python.exe tools/factory_provision.py --port COM5 `
  --key D:\Development\Ryvo-signing\ryvo-release-key.pem `
  --pub-key firmware\keys\ryvo-release-pub.pem `
  --backup-file D:\RyvoBackups\board-backup.bin `
  --out-dir D:\RyvoCards --execute
```

### Android app analyze, test, and build
```powershell
Push-Location app
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --release --no-pub
flutter build appbundle --release --no-pub
Pop-Location
```

Release signing credentials live outside the repository (`RYVO_KEY_PROPERTIES` env var or `~/.ryvo-keys/key.properties`). Never commit `.pem`, `.jks`, `.keystore`, `key.properties`, or `secrets.yaml`.

**Android upload signing certificate** (created 2026-12-29, alias `upload`, RSA-4096, valid until 2054-05-16):
- **Owner:** `CN=Ryvo, O=Aritra Saha, C=IN`
- **SHA-256:** `64:7B:85:11:BE:B2:91:1F:3E:E5:20:FF:ED:9B:10:5A:4F:3E:EF:EC:73:53:C4:FA:CB:B8:3F:6E:DF:B1:D4:11`
- **SHA-1:** `BB:F5:83:04:47:18:30:C6:33:41:F4:0A:C7:FD:99:1B:A2:E3:E9:63`

## Project layout

```text
ryvo/
├── .github/workflows/release.yml   # Manual draft/test signed release workflow (until Stage 7 finishes)
├── app/                            # Flutter Android app (com.iamaritrasaha.ryvo, v1.1.0+18)
│   ├── android/                    # Manifest, SoftAP/crypto/NSD/TTS/STT/SAF, yellow launcher icons
│   ├── lib/                        # core, data, june, state, ui (QR wizard, Room Plate, Settings, OTA)
│   ├── test/                       # 160 unit and widget tests
│   └── tool/                       # Dart QR encoder helper & PairingQrPayload verifier test
├── docs/                           # Architecture, Room 1 wiring SVGs, API and OTA design notes
├── firmware/
│   ├── boards/                     # esp32-room1.yaml (GPIO13 WS2812), esp8266-example.yaml
│   ├── keys/ryvo-release-pub.pem   # RSA-3072 public verification key (private key kept offline)
│   ├── modules/                    # pairing, pairing_api, ota_meta, factory_led_test, relay_leds, etc.
│   ├── nodes/                      # ryvo-room1-public.yaml (sell build) & legacy configs
│   └── web/                        # Legacy self-hosted web files (kept in Git until Stage 8)
├── june/                           # Firmware/web tests & bundle builder
├── store/                          # Yellow icon, feature graphic, Play Store pack & LISTING.md
└── tools/                          # make_release.py, factory_provision.py, qr_verify.py & tests
```

## Documentation

- [Play Store listing kit & asset specs](store/LISTING.md)
- [ESPHome REST, SSE, timers, routines and NVS API](docs/api.md)
- [Setup, OTA update, signing, and USB restore plan](docs/setup-update-plan.md)
- [Board contract and how to add a board](firmware/boards/README.md)
- [Module configuration notes](firmware/modules/README.md)

---

<p align="center">
  <strong>Ryvo</strong><br/>
  Private local control. Signed updates. No cloud hub required.
</p>
