# Ryvo firmware

One ESPHome configuration per room or module.

```text
firmware/
├── common/     shared base, included by every node (board, Wi-Fi, OTA, API, safe mode)
├── modules/    reusable blocks, included by nodes that need them (sensors, relays, switches)
└── nodes/      one file per ESP32; secrets.yaml lives here too (never committed)
```

- `nodes/ryvo-room1.yaml` — Room 1, ESP32 DevKit (WROOM-32)
- `nodes/secrets.yaml` — Wi-Fi, OTA password, fallback hotspot password, API key. Gitignored.

## Commands (run from the project root, `D:\Development\Ryvo`)

```powershell
.\.venv\Scripts\python.exe -m esphome config  firmware\nodes\ryvo-room1.yaml   # validate only
.\.venv\Scripts\python.exe -m esphome compile firmware\nodes\ryvo-room1.yaml   # build, no upload
.\.venv\Scripts\python.exe -m esphome run     firmware\nodes\ryvo-room1.yaml   # build + upload
.\.venv\Scripts\python.exe -m esphome logs    firmware\nodes\ryvo-room1.yaml   # follow logs
```

Add `--device COM5` for the USB flash, and `--device ryvo-room1.local` for OTA.

## Rules that stay true for every node

1. First flash over USB, every later update over OTA with a password.
2. Never remove: the OTA password, the fallback hotspot, `captive_portal`, `safe_mode`.
3. Never re-enable reboot timeouts: `wifi: reboot_timeout: 0s` and `api: reboot_timeout: 0s`.
   Switches and automations must keep working with no router and no server.
4. Relays are off at boot, restart and OTA.
5. Stable IDs: `relay_1` … `relay_8`. Relay 1 is the light, relay 2 is the fan.
6. The MQ-2 is an indicator only. It controls nothing.

## Unverified / to confirm

- Relay module polarity (active-low vs active-high) — the user is being asked.
- Whether the relay board's opto inputs pull enough current at 3.3 V to latch reliably;
  measured on the bench before any mains wiring.
