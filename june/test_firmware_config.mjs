// Firmware configuration invariants for Ryvo Room 1.
//
// These tests pin down the substitutions and safety settings that the
// browser UI and docs rely on. They intentionally read the YAML as text
// (no YAML parser dependency) and check exact, human-reviewed lines.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const read = (p) => fs.readFileSync(path.resolve(__dirname, "..", p), "utf8");

// Shared logic is split into per-feature files; most tests treat the whole
// modules/ directory as one config. Joined in filename order with a
// `# ==== module: <file> ====` banner (chosen so it cannot collide with
// the `# ---` section headers the bounded-region regexes look for).
const modulesDir = path.resolve(__dirname, "..", "firmware", "modules");
const moduleYaml = fs
  .readdirSync(modulesDir)
  .filter((f) => f.endsWith(".yaml"))
  .sort()
  .map((f) => `# ==== module: ${f} ====\n` + fs.readFileSync(path.join(modulesDir, f), "utf8"))
  .join("\n");

const nodeYaml = read("firmware/nodes/ryvo-room1-full.yaml");
const baseYaml = read("firmware/common/base.yaml");
const boardYaml = read("firmware/boards/esp32-room1.yaml");

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}

// --- Board vs shared separation (ESP8266-ready) ------------------------
test("board file owns the ESP32 platform, framework and every MCU pin", () => {
  assert.match(boardYaml, /esp32:\s*\n\s*board: esp32dev\s*\n\s*framework:\s*\n\s*type: esp-idf/, "platform block in board file");
  const PINS = ["GPIO16", "GPIO17", "GPIO18", "GPIO19", "GPIO23", "GPIO25", "GPIO26", "GPIO33", "GPIO27", "GPIO21", "GPIO22", "GPIO34"];
  for (const pin of PINS) {
    assert.ok(boardYaml.includes(pin), `board file must define ${pin}`);
  }
  // The MQ-2 ADC sensor (board-specific platform) lives in the board file.
  assert.match(boardYaml, /platform: adc[\s\S]*?id: mq2_voltage[\s\S]*?name: "MQ-2 Voltage"/);
  assert.match(boardYaml, /attenuation: 12db/);
  assert.match(boardYaml, /multiply: \$\{mq2_divider_ratio\}/);
});

test("shared base and modules are board-agnostic (no MCU pins, no esp32 block)", () => {
  assert.ok(!baseYaml.includes("esp32:"), "base.yaml must not carry the esp32: block");
  assert.match(baseYaml, /comment: "Ryvo node \(\$\{board_comment\}\)"/, "comment comes from the board file");
  assert.equal((moduleYaml.match(/GPIO\d+/g) || []).length, 0, "modules must reference pins only via substitutions");
  assert.ok(!moduleYaml.includes("platform: adc"), "adc platform is board-specific");
  assert.ok(!moduleYaml.includes("attenuation:"), "attenuation is board-specific");
});

test("both nodes include the board profile", () => {
  for (const f of ["firmware/nodes/ryvo-room1-full.yaml", "firmware/nodes/ryvo-room1.yaml"]) {
    const y = read(f);
    assert.match(y, /board: !include \.\.\/boards\/esp32-room1\.yaml/, `${f} must include the board file`);
  }
});

test("ESP8266 example proves the shared modules are board-agnostic", () => {
  const board = read("firmware/boards/esp8266-example.yaml");
  const node = read("firmware/nodes/ryvo-esp8266-example.yaml");
  // Different MCU, same contract: platform block, framework implied
  // (Arduino-only on ESP8266), pin numbers, and its own ADC (no
  // attenuation schema on ESP8266).
  assert.match(board, /esp8266:\s*\n\s*board: nodemcuv2/);
  assert.ok(!board.includes("attenuation:"), "ESP8266 adc has no attenuation option");
  assert.match(board, /pin: A0/);
  assert.ok(!board.includes("esp32:"), "board files must not mix platforms");
  // The example node includes the shared modules that make sense with
  // no I2C / motion pins left (all GPIOs drive relays).
  for (const m of ["relays", "timers", "routines", "room_config", "web_ui"]) {
    assert.match(node, new RegExp(`${m}: !include \\.\\./modules/${m}\\.yaml`), `example node must include ${m}`);
  }
  for (const m of ["wall_switches", "sensors", "auto_mode"]) {
    assert.ok(!node.includes(`modules/${m}.yaml`), `example node must not include ${m} (no I2C pins free)`);
  }
  assert.match(node, /board: !include \.\.\/boards\/esp8266-example\.yaml/);
  assert.ok(node.includes("TEMPLATE, never flash"), "the example must be clearly marked as never-flashed");
});

// --- MQ-2 divider ------------------------------------------------------
// Room 1 uses a 10k/20k divider (5V module output -> 3.33V at GPIO34),
// so the displayed voltage must be scaled back up by 30/20 = 1.5.
test("mq2_divider_ratio is 1.5 for the 10k/20k divider", () => {
  const m = /mq2_divider_ratio:\s*"([0-9.]+)"/.exec(boardYaml);
  assert.ok(m, "mq2_divider_ratio substitution missing from the board file");
  assert.equal(m[1], "1.5", "10k/20k divider requires 1.5 (raw pin voltage * 1.5 = module AO voltage)");
});

// --- Relay pins and boot safety ---------------------------------------
test("relay switches use the board pin substitutions and start ALWAYS_OFF", () => {
  const PINS = ["relay_1", "relay_2", "relay_3", "relay_4", "relay_5", "relay_6", "relay_7", "relay_8"];
  for (const id of PINS) {
    const re = new RegExp(`id: ${id}[\\s\\S]*?number: \\$\\{${id}_pin\\}[\\s\\S]*?restore_mode: ALWAYS_OFF`);
    assert.ok(re.test(moduleYaml), `${id} must use \${${id}_pin} and ALWAYS_OFF`);
  }
});

test("all switches and Auto Mode start ALWAYS_OFF", () => {
  // 8 relays + Auto Mode + the relay LED strip light (starts dark; the
  // sync interval paints the true relay states on its first tick).
  assert.equal((moduleYaml.match(/restore_mode: ALWAYS_OFF/g) || []).length, 10, "8 relays + Auto Mode + LED strip");
});

// --- Offline resilience -------------------------------------------------
test("node never reboots on lost Wi-Fi or missing API client", () => {
  assert.match(baseYaml, /reboot_timeout: 0s/g);
  assert.equal((baseYaml.match(/reboot_timeout: 0s/g) || []).length, 2, "wifi + api reboot_timeout: 0s");
});

test("OTA, captive portal and safe mode stay enabled", () => {
  assert.match(baseYaml, /captive_portal:/);
  assert.match(baseYaml, /safe_mode:/);
  assert.match(baseYaml, /platform: esphome/);
});

// --- NVS-backed configuration limits -------------------------------------
// Switch Names is a text entity with max_length 200 (BYTES, not chars).
// The browser must enforce this limit because ESPHome silently drops
// over-long values (TextCall::validate_) while still returning HTTP 200.
test("Switch Names text entity is capped at 200 bytes", () => {
  const m = /id: switch_names_cfg[\s\S]*?max_length: (\d+)/.exec(moduleYaml);
  assert.ok(m, "switch_names_cfg max_length missing");
  assert.equal(m[1], "200");
});

test("routine slots are capped at 255 bytes and there are six", () => {
  const slots = moduleYaml.match(/id: routine_slot_[1-6][\s\S]*?max_length: 255/g) || [];
  assert.equal(slots.length, 6);
});

// --- Timer engine ---------------------------------------------------------
test("timer engine has 8 non-restoring slots", () => {
  assert.match(moduleYaml, /id: timer_rem_arr[\s\S]*?restore_value: false[\s\S]*?'\{0, 0, 0, 0, 0, 0, 0, 0\}'/);
  assert.match(moduleYaml, /id: timer_act_arr[\s\S]*?restore_value: false[\s\S]*?'\{-1, -1, -1, -1, -1, -1, -1, -1\}'/);
});

test("bme280 staleness guards exist (B7)", () => {
  // last-good timestamp global
  assert.match(moduleYaml, /id: temp_fresh_ms[\s\S]*?restore_value: false[\s\S]*?initial_value: '0'/);
  // updated on every good temperature reading
  assert.match(moduleYaml, /id: room_temperature[\s\S]*?id\(temp_fresh_ms\) = millis\(\)/);
  // fan decisions skip stale readings (60 s) and connectivity requires 90 s freshness
  assert.match(moduleYaml, /evaluate_fan_auto[\s\S]*?\(uint32_t\) \(millis\(\) - id\(temp_fresh_ms\)\) > 60000/);
  assert.match(moduleYaml, /id: bme280_connected[\s\S]*?\(uint32_t\) \(millis\(\) - id\(temp_fresh_ms\)\) < 90000/);
});

test("atomic Timer Command entity exists and legacy entities stay (B6)", () => {
  assert.match(moduleYaml, /id: timer_command_cfg[\s\S]*?name: "Timer Command"[\s\S]*?restore_value: false/);
  assert.match(moduleYaml, /set_action:[\s\S]*?if \(t < 1 \|\| t > 9 \|\| a < 0 \|\| a > 1 \|\| sec < 0 \|\| sec > 86400\) return;/, "range validation");
  // The legacy register entities and Apply button must remain untouched.
  for (const legacy of ["Timer Target", "Timer Action", "Timer Seconds", "Timer Apply", "Timer Cancel All"]) {
    assert.ok(moduleYaml.includes(`name: "${legacy}"`), `${legacy} must stay`);
  }
});

// --- Engine limits: one config place -----------------------------------
test("counts, timezone and default names come from the node config only", () => {
  for (const sub of ["switch_count", "routine_slots", "routine_max_steps", "routine_queue_depth", "timezone", "default_switch_names"]) {
    assert.match(nodeYaml, new RegExp(`^\\s*${sub}: `, "m"), `${sub} must be defined in the node file`);
  }
  assert.match(nodeYaml, /switch_count: "8"/);
  assert.match(nodeYaml, /routine_slots: "6"/);
  assert.match(nodeYaml, /routine_queue_depth: "8"/);
  assert.match(nodeYaml, /timezone: "Asia\/Kolkata"/);
  // Modules reference the substitutions, never the literals.
  assert.match(moduleYaml, /timezone: "\$\{timezone\}"/, "timezone from config");
  assert.equal((moduleYaml.match(/int\[\$\{switch_count\}\]/g) || []).length, 2, "two timer slot arrays");
  assert.match(moduleYaml, /type: int\[\$\{routine_queue_depth\}\]/, "queue array sized from config");
  assert.ok((moduleYaml.match(/i < \$\{switch_count\}/g) || []).length >= 6, "relay loops use switch_count");
  assert.match(moduleYaml, /s >= \$\{routine_slots\}/, "slot range check from config");
  assert.match(moduleYaml, /id\(routine_run_step\) > \$\{routine_max_steps\}/, "step cap from config");
  assert.match(moduleYaml, /initial_value: "\$\{default_switch_names\}"/, "default names from config");
  assert.ok(!moduleYaml.includes("Asia/Kolkata"), "no hardcoded timezone in modules");
});

test("routine queue exists: start-or-queue, stop cancels, depth published (B10)", () => {
  assert.match(moduleYaml, /id: routine_q\b[\s\S]*?initial_value: '\{-1, -1, -1, -1, -1, -1, -1, -1\}'/);
  assert.match(moduleYaml, /id: routine_request[\s\S]*?if \(id\(routine_q_len\) >= \$\{routine_queue_depth\}\)/, "bounded queue");
  // Run buttons route through the queue request script.
  assert.equal((moduleYaml.match(/id\(routine_req_slot\) = \d;/g) || []).length, 6, "six run buttons request");
  assert.equal((moduleYaml.match(/- script\.execute: routine_request/g) || []).length, 6, "six button script calls");
  assert.match(moduleYaml, /id\(routine_req_slot\) = s;\s*\n\s*id\(routine_request\)\.execute\(\);/, "scheduled trigger queues too");
  // Stop clears the queue.
  assert.match(moduleYaml, /id: routine_stop[\s\S]*?id\(routine_q_len\) = 0;/);
  // Engine pops the queue when a run finishes; state JSON carries "q".
  assert.match(moduleYaml, /if \(id\(routine_q_len\) > 0\) \{[\s\S]*?id\(routine_q_head\) = \(id\(routine_q_head\) \+ 1\) % \$\{routine_queue_depth\};/);
  assert.ok(moduleYaml.includes(String.raw`\"q\":%d`), "state JSON carries the queue depth");
  // The queue is non-restoring: a restart clears it (part of B10).
  for (const g of ["routine_req_slot", "routine_q_head", "routine_q_len"]) {
    assert.match(moduleYaml, new RegExp(`id: ${g}\\b[\\s\\S]*?restore_value: false`), `${g} must not survive restart`);
  }
});

// --- Relay LED Synchronisation -------------------------------------------
test("relay LED strip: internal light, board substitutions, sentinel pin", () => {
  const ledYaml = read("firmware/modules/relay_leds.yaml");
  // The light entity lives in the feature module and consumes the
  // board's physical substitutions; the board keeps NO light of its own
  // (the recovery/public nodes include the board and must stay
  // flashable even while the LED data pin is unset).
  assert.match(
    ledYaml,
    /platform: esp32_rmt_led_strip[\s\S]*?id: relay_led_strip[\s\S]*?internal: true[\s\S]*?pin: \$\{relay_led_strip_pin\}[\s\S]*?chipset: \$\{relay_led_strip_chipset\}[\s\S]*?rgb_order: \$\{relay_led_strip_rgb_order\}[\s\S]*?restore_mode: ALWAYS_OFF[\s\S]*?default_transition_length: 0s/,
    "light must be internal, substitution-driven and start dark",
  );
  assert.match(ledYaml, /num_leds: 8/, "one LED per relay");
  assert.equal((ledYaml.match(/GPIO\d+/g) || []).length, 0, "module must not invent a pin");
  assert.ok(!boardYaml.includes("esp32_rmt_led_strip"), "board file must not define the LED light");
  // The repository does not record the strip's data pin, so the board
  // documents it as an INTENTIONAL INVALID sentinel: `esphome config`
  // fails loudly until the real pin replaces it. Chipset/RGB order are
  // adjustable substitutions (WS2812-family default, GRB).
  assert.match(boardYaml, /relay_led_strip_pin: GPIO255/, "unknown pin must stay a loud sentinel");
  assert.match(boardYaml, /relay_led_strip_chipset: WS2812/);
  assert.match(boardYaml, /relay_led_strip_rgb_order: GRB/);
});

test("only nodes that opt into relay LED sync pay for the unset pin", () => {
  assert.match(nodeYaml, /relay_leds: !include \.\.\/modules\/relay_leds\.yaml/, "full node opts in");
  for (const f of ["firmware/nodes/ryvo-room1.yaml", "firmware/nodes/ryvo-room1-public.yaml"]) {
    assert.ok(!read(f).includes("modules/relay_leds.yaml"), `${f} must not require the LED pin`);
  }
});

test("one authoritative mapping: single script, 150 ms poll, real states", () => {
  const ledYaml = read("firmware/modules/relay_leds.yaml");
  // Exactly one mapping script, driven by exactly one fast interval.
  assert.equal((ledYaml.match(/id: update_relay_leds/g) || []).length, 1, "single mapping script");
  assert.match(ledYaml, /interval: 150ms[\s\S]*?script\.execute: update_relay_leds/);
  // It reads the ACTUAL relay states, so manual/REST/Auto/timers/
  // routines/wall switches/boot restore are all covered without any
  // per-handler LED code.
  assert.match(ledYaml, /id\(relay_1\)\.state[\s\S]*?id\(relay_8\)\.state/);
  // Every config entity marks the frame dirty: colour/brightness/mask
  // edits repaint even when relay states did not change.
  assert.equal((ledYaml.match(/id\(relay_led_dirty\) = true;/g) || []).length, 20, "18 numbers + sync on/off");
  assert.match(ledYaml, /id: relay_led_dirty[\s\S]*?restore_value: false[\s\S]*?initial_value: 'true'/);
});

test("relay LED config persists in NVS with the documented defaults", () => {
  const ledYaml = read("firmware/modules/relay_leds.yaml");
  // 18 template numbers (brightness, map, 8 ON + 8 OFF colours), all
  // NVS-restoring so the configuration survives reboots.
  const nums = ledYaml.match(/- platform: template[\s\S]*?id: relay_led_\w+[\s\S]*?restore_value: true/g) || [];
  assert.equal(nums.length, 18, "18 persisted LED numbers");
  assert.match(ledYaml, /id: relay_led_brightness[\s\S]*?min_value: 0[\s\S]*?max_value: 100[\s\S]*?step: 5[\s\S]*?initial_value: 100/);
  assert.match(ledYaml, /id: relay_led_map[\s\S]*?max_value: 255[\s\S]*?initial_value: 255/, "all eight LEDs mapped by default");
  assert.match(ledYaml, /id: relay_led_1_on[\s\S]*?initial_value: 65280/, "ON default green 0x00FF00");
  assert.match(ledYaml, /id: relay_led_1_off[\s\S]*?initial_value: 0/, "OFF default black");
  assert.equal((ledYaml.match(/max_value: 16777215/g) || []).length, 16, "colours capped at 0x00RRGGBB");
  assert.match(ledYaml, /id: relay_led_sync[\s\S]*?restore_mode: RESTORE_DEFAULT_ON/, "sync on after reboot");
});

console.log(`PASS: ${passed} firmware config tests passed (0 failed).`);
