# Two-board Ryvo system — approved plan (not started)

Status: **design approved, implementation blocked** until the phone
tests on the current firmware are confirmed. No two-board code exists;
this document is the record of what was agreed.

## Approved decisions

- **Transport: ESP-NOW** (`espnow:` + `packet_transport: platform: espnow`),
  not UDP. Rationale: Ryvo is offline-first — relays, routines and
  timers all survive a router outage, and a UDP link would be the one
  part that dies with the router. Both boards join the same AP, so the
  ESP-NOW channel constraint is satisfied automatically.
- **One shared link key** for all boards (rotation = reflash all), via
  `packet_transport`'s shared-secret encryption. The ESP-NOW link layer
  itself has no encryption, so this layer IS the encryption. Peers are
  registered unicast (no broadcast); non-peer MACs are ignored.
- **Naming: the second board's switches are Relay 9-16** on the main
  board (additive entities; existing names and NVS keys untouched).
- **The second board's channel count is configurable**, not fixed at 8.
  Proxy entities, the names entity ("Switch Names 2"-style) and the
  wire format derive from a `leaf_channel_count`-style substitution.
- ESPHome **2026.6.5 supports both options** (packet_transport UDP since
  2025.5, the ESP-NOW platform since 2025.8). No upgrade required.
  Note: ESPHome 2026.12.0 reworked this area ("packet interface links",
  UDP point-to-point default) — a future ESPHome upgrade will need a
  small link-config migration, which is fine for a point-to-point pair.

## Architecture

The main board IS the system: web UI, June, login, NVS storage, timer
and routine engines, every existing entity name. The second board
("leaf") is stateless remote I/O: baseline services (Wi-Fi, OTA,
fallback AP, safe mode) + a board profile + a `remote_io_leaf` module.
It holds no UI and no user data. Its physical wall switches (if any)
toggle its relays locally and keep working with the link down.

The main board gains: proxy switches for the leaf channels (state
driven only by leaf reports — never optimistic), a `Board 2 Connected`
indicator (same pattern as `BME280 Connected`), proxied sensors, and
additive storage entities for the leaf's names/hidden mask. The
browser and June keep talking to one device.

## The five guarantees

1. **Encrypted link** — shared-secret encryption + our own monotonic
   sequence number in every payload (replay protection must not depend
   on the component's `rolling_code_enable` knob; verify whether 2026.6.5
   has it during the spike).
2. **Offline is visible** — leaf heartbeats state + sensors every 2 s;
   3 missed (6 s) = `Board 2 Connected` off; UI shows unreachable
   switches; June names them in errors.
3. **Commands are confirmed** — every command carries an id; the leaf
   applies, then ACKs with resulting state; main retries 3x / 150 ms;
   UI/June report success only after the ACK. Toggles are expanded to
   absolute on/off on the main board first, so a retry cannot
   double-toggle.
4. **Never switch on after reconnecting** — leaf relays `ALWAYS_OFF`;
   no command replay or backlog exists in the protocol; reconnect sync
   is read-only (updates the UI, never the relays); the leaf ignores
   packets in its first seconds after boot (same guard family as the
   wall switches); nothing fires in a boot minute.
5. **Names and saved data survive** — all NVS stays on the main board;
   the leaf stores only its Wi-Fi/OTA secrets. Every existing entity
   name, storage key and wire format untouched; everything new is
   additive.

## Required first step: the spike (before any real implementation)

Prove on the bench with two boards (the second board does not exist
yet — the user has no hardware; this waits for it):

- 2026.6.5 can do **encrypted commands with acknowledgement, retry and
  replay protection over ESP-NOW**.
- State **which parts are built in** (encryption, rolling code if
  present, send/receive triggers, peer management) **and which are
  custom** (command/ACK protocol, sequence numbers and replay window,
  heartbeat + offline detection, reconnect sync, proxy entities).
- **Reboot either board → no relay ever switches on** (ALWAYS_OFF +
  boot guards hold).
- **An old command cannot be replayed** (capture a packet, re-inject,
  the leaf must ignore it).
- If `packet_transport` cannot do this cleanly, **propose an
  alternative before continuing** (options: raw `espnow:` component
  with our own crypto, or UDP with the same protocol layer).

Spike results must be reported before any two-board implementation.

## Costs (estimates until the spike measures them)

| | Flash | RAM |
| --- | --- | --- |
| Main board today | 1,028,163 B (56.0% of OTA) | 53,452 B (16.3%) |
| + ESP-NOW + packet_transport | ~+20-30 KB | ~+3-5 KB |
| + Proxy layer (leaf channels, ACK machinery) | ~+8-15 KB | ~+1-2 KB |
| Leaf (thin firmware, no web/June bundle) | ~650-750 KB | ~35-45 KB |

## Third board later

Each leaf carries a board id in the packet header; commands address
(board, channel); heartbeats identify the sender. A third board = new
board profile + node file + additive entities. One shared key (chosen
above) keeps it simple. ESP8266 leaves are viable (250-byte ESP-NOW
payload cap is within our protocol).

**Open design item:** the packet header layout (user-flagged, deferred
by request). It must carry: board id, channel, sequence number, and
support the configurable leaf channel count.
