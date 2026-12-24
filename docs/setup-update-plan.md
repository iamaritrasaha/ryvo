# PC-free setup and updates — corrected plan (branch `ota-updates`)

Branch: `ota-updates`, from `42b86cf` (Phase 3 docs). Scope decided:
**ESP32 gets the Update button, signed updates and manual upload. ESP8266 gets
manual upload only — planned, never claimed working until tested on hardware.**
No two-board code here; the deferred header item stays untouched. Every fact
below was verified in the installed ESPHome 2026.6.5 / ESP-IDF source, with
file references.

## Corrections from source (supersede the earlier draft)

**What each update path verifies (2026.6.5):**

| Path | Device-side check | Source |
| --- | --- | --- |
| `ota: platform: http_request` | MD5 only (`AUTO_LOAD=["md5"]`, 32-char; url + one of `md5`/`md5_url`) | `components/http_request/ota/__init__.py` |
| `update: platform: http_request` | manifest JSON requires `name`, `version`, `ota:{path, md5}` — MD5 only | `http_request/update/http_request_update.cpp:136-161` |
| `ota: platform: web_server` (upload) | none of its own — streams bytes to the OTA backend | `web_server/ota/ota_web_server.cpp` |
| `signed_ota_verification` (rsa3072) | signature — the only real authenticity check | `esp32/__init__.py:111-163,2305-2329` |

So: HTTPS protects the channel, MD5 catches corruption, **RSA-3072 signing is
the tamper protection**. SHA-256 stays CI/human-side only.

**Where signature checks run (without hardware secure boot) — corrected by
the spike's built binaries, not just source reading.** ESPHome sets
`CONFIG_SECURE_SIGNED_APPS_NO_SECURE_BOOT` + `CONFIG_SECURE_SIGNED_ON_UPDATE_NO_SECURE_BOOT`
plus `CONFIG_SECURE_SIGNED_APPS_RSA_SCHEME` (all three confirmed in the
built `sdkconfig.h`). The gates in `bootloader_support/src/esp_image_format.c:31-44`
are: the **bootloader** checks signatures only under
`CONFIG_SECURE_SIGNED_ON_BOOT` — which ESPHome does *not* set here — while
the **app** checks under `CONFIG_SECURE_SIGNED_ON_UPDATE`, which is set.
Binary inspection of the spike build confirms it: the PEM public key
(`BEGIN PUBLIC KEY`) is embedded in **`firmware.bin` only**;
`bootloader.bin` carries no key (+48 B vs the unsigned build = noise).
So the trust chain is: **the running app verifies every incoming OTA image
at `esp_ota_end` against the key embedded in itself**
(`esp_secure_boot_verify_sbv2_signature_block` is linked into the app).
Consequences:
1. **No boot-time signature check in this mode.** The stock bootloader
   never verifies — which also means the Room 1 board can adopt the whole
   scheme with a plain OTA (no serial bootloader reflash needed for the
   update-time check; boot-time enforcement never exists without full
   hardware secure boot anyway).
2. Without eFuses this protects against **remote/network** attackers, not
   physical ones — an attacker with USB can always reflash; that is the
   accepted threat model. It also assumes the *currently running* app is
   trusted: anyone who can already write the app partition could embed
   their own key. The check's value: a tampered GitHub artifact can never
   be installed by a legitimate running app.
3. **Chip revision decides the scheme.** On the original ESP32,
   `rsa3072` requires chip revision 3.0+ (enforced by esphome's validator,
   `esp32/__init__.py:1180-1192`); older revisions must use `ecdsa_v1`
   (ECDSA-256, V1 — original-ESP32 only). The Room 1 board's actual
   revision gets read over USB (`espefuse summary` / `esptool chip_id`),
   under the same approval as all hardware steps, before any scheme is
   committed.

**Can the current Room 1 board adopt signing over OTA?** Yes, and simpler
than the earlier draft said: since the bootloader plays no role in this
mode (spike-verified above), **a plain OTA to the signed verification build
is the whole adoption** — from then on the app refuses unsigned future
updates. Boot-time refusal of unsigned apps would need full hardware
secure boot (eFuses) — not planned, not needed for the LAN threat model.

**Safe mode — verified from our own generated `main.cpp`.** Components set
up in priority order: logger(1), captive portal(2), Wi-Fi(3), mDNS(4),
network(5), **native esphome OTA(6)**, preferences(7), **safe mode(8)** —
then `should_enter_safe_mode(10, 300000, 60000)` **returns early** and
nothing later is registered: web-server OTA(9), API(10), web server(11),
all entities. The captive portal **serves no OTA** (source-verified: zero
upload handling in `captive_portal`). Therefore:
- In safe mode the **web UI does not run** and neither does browser upload.
- Without native OTA, safe mode offers **no OTA at all** — by design.
- Native OTA (port 3232) is a PC/HA-only protocol anyway — useless to a
  phone-only user. Dropping it from the **public build costs those users
  nothing**; the private build keeps it as the PC rescue path.

**Rescue matrix (no shared password anywhere):**

| State | Phone-only recovery | Needs PC |
| --- | --- | --- |
| Bad update image | ESP32 bootloader rollback to previous app — automatic, no interaction | — |
| App boots but misbehaves | Manual upload via Settings (web OTA) or a repeat GitHub update | — |
| Boot loop → safe mode | **USB serial reflash from the phone** (Android + Chrome + Web Serial + factory bin). ROM bootloader is always reachable; safe mode's Wi-Fi/captive portal still helps re-enter Wi-Fi | Optional: native OTA on the private build |
| Bricked bootloader (worst case) | Same USB reflash, including the bootloader, via factory bin | — |

**Fallback AP password: random per board, not MAC-derived.** Generated during
first install and injected over the phone's USB connection: the install page
(a GitHub Pages web app, Web Serial in Chrome) flashes the factory bin, then
generates a strong random setup password client-side, sends it to the board
over a small serial provisioning step, the board stores it in NVS (AP password
+ first web login) and the page displays it to save/copy before closing. The
phone-only user gets it **in the install flow itself**; nothing shared, nothing
printed on hardware. Fallback (if the serial step proves brittle): the board
generates it at first boot and prints it to the serial console, which the same
install page displays. Spike/hardware test decides.

## Design summary (ESP32)

- **Update button in Settings**: `update: platform: http_request` (manifest:
  version + md5 per build; polling off, manual check), `ota: platform:
  http_request` (TLS, `verify_ssl`), progress via `on_progress` → app progress
  bar; `esphome: project: version` baked per release. URL pinned to a release
  (GitHub Pages/redirect-safe; `http_request` buffer raised for redirects).
- **Manual upload**: `ota: platform: web_server` behind the existing Basic
  Auth login — works with zero internet on the device.
- **Signed updates**: `signed_ota_verification: {verification_key,
  signing_scheme: rsa3072}` on the public board profile. Repo holds only the
  public key; CI signs with the private key from a protected environment
  secret (or fully offline signing). Key backup: encrypted offline copy +
  printed copy in a physical safe. Loss = no OTA to fielded boards (serial
  reflash each); compromise = serial reflash of all boards; rotation possible
  only with a new bootloader + first flash. Consequences documented, not
  improvised.
- **Login**: owner credentials in NVS, applied at boot — feasible, verified:
  `WebServerBase::set_auth_username/set_auth_password`
  (`web_server_base.h:120-121`) mutate a credentials struct the auth
  middleware dereferences **per request** (`web_server_base.h:56-85`) —
  runtime changes take effect immediately. First-boot claiming: install page
  sends username+password over the serial provisioning step; a future claim
  endpoint can use `add_handler_without_auth()`
  (`web_server_base.h:124-132`, documented for intentionally unauthenticated
  endpoints). NVS-stored password is plaintext — disclosed: a physical
  flash reader gets it; that is outside the LAN threat model, same as today's
  secrets.
- **Data survival**: OTA only rewrites the app partition; NVS (names, hidden
  mask, routine slots, thresholds) and per-phone localStorage are untouched;
  entity names and storage keys are pinned by `test_entity_contract.mjs`.
  Relays are ALWAYS_OFF across every update — an update never switches
  anything on; timers/routines/queue stay non-restoring.

## Spikes (this branch; hardware steps only after your approval)

1. **Login** — module `owner_login.yaml` (NVS globals + on_boot apply +
   settable owner credentials), compiled against the real web server API.
   Hardware proof: set owner password → reboot → old password rejected,
   new one accepted; empty credentials → config login still works.
2. **Signed update** — verification-key build, external signing with a
   throwaway spike key (kept outside the repo), local signature verification,
   sdkconfig flag proof. Hardware proof: signed image boots; unsigned/tampered
   image refused by the update check; deliberate bad-build rollback test.
3. **Size cost** — measured flash/RAM of the full feature set vs today's
   1,028,163 B / 53,452 B, signed and unsigned.

### Spike results so far (compile/tool-level; no hardware touched)

| Build (full Room 1 config) | Flash | RAM |
| --- | --- | --- |
| Baseline (main `42b86cf`) | 1,028,163 B (56.0%) | 53,452 B (16.3%) |
| + owner login (`ryvo-login-spike`) | 1,029,411 B (56.1%) — **+1,248 B** | 53,900 B (16.4%) — +448 B |
| + signed verification (`ryvo-signed-spike`) | 1,029,827 B (56.1%) — **+416 B** | 53,884 B (16.4%) — −16 B (noise) |
| + update features, unsigned (`ryvo-update-spike`) | 1,148,083 B (62.6%) — **+118,672 B** | 54,716 B (16.7%) — +1,816 B |
| Full public shape: update + signed (`ryvo-signed-upd-spike`) | 1,146,795 B (62.5%) — **+118,632 B total** | 54,684 B (16.7%) — +1,232 B total |
| Signed OTA artifact (app + signature sector) | +4,096 B sector + ~2 KB padding per download | — |

- **Login spike: proven.** Config validates, compiles, 5-check contract test
  (`june/test_owner_login.mjs`), full suite green. Pure YAML — the module
  only needs `web_server_base` to declare an id (one additive change in
  `web_ui.yaml`). Committed.
- **Signed spike: proven at compile/tool level.** `verification_key`-only
  build (public key in the repo's future, private key never in the build)
  validates with `minimum_chip_revision: "3.0"` (compile-only claim —
  see the chip-revision constraint above). `sdkconfig.h` carries the three
  flags; the build prints "build-time signing disabled… sign the firmware
  externally". External signing (the exact CI pattern):
  `espsecure sign-data --version 2 --keyfile key.pem` pads the image to a
  sector boundary and appends a 4,096-B signature sector.
  `espsecure verify-signature` then: **signed image ✓ passes; unsigned
  image ✗ rejected; one flipped byte in the app data ✗ rejected**
  ("image digest does not match"). Cost: +416 B flash in the app
  (verification code + embedded PEM key), ~0 RAM, +4,096 B sector +
  ~2 KB padding on each OTA artifact, bootloader +48 B (no key in it).
- **Update-feature spike: measured.** The whole Update story
  (`http_request` with `buffer_size_rx: 2048`, `ota: platform:
  http_request`, `update: platform: http_request`, `ota: platform:
  web_server` for manual upload, `esphome: project`) costs **~116 KB
  flash / ~1.8 KB RAM** — the TLS client stack (`esp-tls`, mbedtls TLS
  client, HTTP parser; confirmed in the link map) is nearly all of it.
  The full public-build shape lands at 62.5% of the 4 MB app partition
  — comfortable headroom, and every feature still fits. Two schema
  facts found: web upload is enabled by `ota: platform: web_server`
  (not `web_server: ota: true`), and `update:` **defaults to 6-hour
  polling** — pinned to `update_interval: never` so the device talks
  to the internet only on a button press.
- **Spike-key regeneration** (nodes reference a key outside the repo by
  path; keys are never committed):
  `python -m espsecure generate-signing-key --version 2 --scheme rsa3072 key.pem`
  then `python -m espsecure extract-public-key --version 2 --keyfile key.pem pub.bin`
  in the path the spike nodes name.
- **Still hardware-only:** boot behaviour of a verification build, the
  live `esp_ota_end` refusal on device, and the rollback test — none of
  these are claimed until the board is on USB with your approval.

## Implementation status (what now exists, compile/test-verified)

- `firmware/modules/ota_update.yaml` — the real module: `http_request`
  (2048 RX, TLS), `update: Firmware Update` (`update_interval: never`),
  `button: Check for Updates` (→ `update.check`; the REST API has no
  check action), `ota: http_request` (GitHub download) +
  `ota: web_server` (manual upload), progress/status mirror entities
  fed by the OTA triggers. Wired into `ryvo-room1-full.yaml` (project
  name/version + manifest URL live in the node file).
- Settings → Firmware section in the web UI (`55_update_ui.js`):
  current/latest version, check with poll-until-definite, install with
  an explicit confirm, download % from the local progress sensor,
  manual .bin upload with byte progress; all behind the same Basic
  Auth; contract-pinned by `june/test_update_ui.mjs` (which caught two
  real wiring misses — a missing platform and a stale `ota: false`).
- `tools/make_release.py` + `tools/test_make_release.py` — builds the
  release folder (signed artifact + `manifest.json` in the exact
  2026.6.5 parser shape: `name`, `version`, `builds[].chipFamily`,
  `ota.{path,md5,summary?,release_url?}`); 12 checks green including
  sign/verify/tamper with a throwaway key.
- Real signing key pair (RSA-3072): private at
  `D:\Development\Ryvo-signing\` (OUTSIDE the repo — back it up per
  `firmware/keys/README.md`), public committed at
  `firmware/keys/ryvo-release-pub.pem`. Chip-revision caveat applies
  (see above) — regenerate with `ecdsa_v1` if the board is older.
- `.github/workflows/release.yml` — tag-driven CI build+sign+release.
  NOT yet tested in CI: needs the `RYVO_SIGNING_KEY` secret and this
  branch on main. Until then the local path in the workflow header
  works.
- NOT done on purpose: no release published, no flash without
  approval, ESP8266 update paths still plan-only.

## Security risks (updated)

1. Signed OTA protects the network path, not USB — physical access remains
   total control (accepted, documented).
2. Basic Auth plaintext on the LAN until a digest-auth ESPHome (2026.6.7+,
   still static) — unchanged; never expose the device to the internet.
3. The device gains an internet-facing fetch role (GitHub) — explicit
   button-press only, pinned URLs, MD5 + signature verification.
4. Web OTA endpoint enlarges the authenticated surface by one endpoint.
5. Public-build supply chain = the GitHub account; 2FA, branch protection,
   CI-generated manifest with digests, no hand-written manifests.

## Appendix: exact USB restore steps (ESP32 DevKit, before any spike flash)

Room 1 backup first: `esphome compile firmware\nodes\ryvo-room1-full.yaml`
(the current, known-good binary) — keep it. Then, with the board on USB:

1. Hold **BOOT**, tap **RST**, release **BOOT** → ROM bootloader mode.
2. `esptool.py --chip esp32 --port COMx --baud 460800 erase_flash` (wipes
   everything, including NVS — the honest full restore).
3. Reflash factory image:
   `esphome upload firmware\nodes\ryvo-room1-full.yaml --device COMx`
   (or `esptool.py write_flash 0x0 firmware.factory.bin`).
4. The node comes up as `ryvo-room1-fallback` hotspot → captive portal →
   re-enter Wi-Fi → OTA/USB as usual. Switch names, routines and hidden
   mask are lost only if you ran `erase_flash`; a plain `write_flash`
   over the app partitions leaves NVS intact.
5. If a spike build is on the board and won't boot: steps 1-3 restore the
   known-good firmware; the bootloader/partition layout is unchanged by the
   spikes (signed-verification bootloader changes are spike-board-only and
   never flashed without this procedure agreed first).

Nothing in this plan is flashed yet; the one ESP32 stays untouched until
you approve each flash explicitly.
