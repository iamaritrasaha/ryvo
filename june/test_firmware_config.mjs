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
  assert.equal((moduleYaml.match(/restore_mode: ALWAYS_OFF/g) || []).length, 9, "8 relays + Auto Mode");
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

console.log(`PASS: ${passed} firmware config tests passed (0 failed).`);
