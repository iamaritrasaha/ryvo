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

**Where signature checks run (without hardware secure boot).** ESPHome sets
`CONFIG_SECURE_SIGNED_APPS_NO_SECURE_BOOT` + `CONFIG_SECURE_SIGNED_ON_UPDATE_NO_SECURE_BOOT`
plus the scheme flag (`CONFIG_SECURE_SIGNED_APPS_RSA_SCHEME`). In ESP-IDF
(`bootloader_support/src/esp_image_format.c:31-47`):
the **bootloader** verifies app signatures at boot when built with these flags;
the **running app** verifies incoming OTA images at `esp_ota_end` against
"the keys used to sign this app" (`secure_boot.c:151-171`). The public
verification key is embedded into **both binaries at build** via
`signature_verification_key.bin` (`bootloader_support/CMakeLists.txt`).
Two hard consequences:
1. A verification build must itself be **signed** — an unsigned app with
   check-on-update enabled calls `abort()` at boot
   (`secure_boot.c:153-164`). First flash and every OTA image must be signed.
2. Without eFuses this protects against **remote/network** attackers, not
   physical ones (IDF Kconfig help text) — an attacker with USB can always
   reflash; that is the accepted threat model.

**Can the current Room 1 board adopt signing over OTA?** Partially, and only
app-side: its bootloader was built before any of this, contains no key and
never checks signatures; an OTA only replaces the app partition. OTA-flashing
a signed verification build onto it works — the new app then refuses
*unsigned future updates* (app-side check). Boot-time refusal of unsigned
apps requires the key in the bootloader, i.e. a **serial bootloader reflash**
— that happens once, at the public build's first flash. Room 1 can stay
unsigned (private, native-OTA scheme) unless you later accept one serial
reflash.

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
   image refused; deliberate bad-build rollback test.
3. **Size cost** — measured flash/RAM of the full feature set vs today's
   1,028,163 B / 53,452 B, signed and unsigned.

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
