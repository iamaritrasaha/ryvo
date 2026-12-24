// B10 queue-cancel semantics: EXPLICIT intent only.
//
// The first B10 implementation cancelled the pending queue whenever the
// relays reached the all-off STATE (on_turn_off hooks + "all 8 off?"
// check). That fired for causes nobody asked for: a routine's own 0:0
// all-off step (wiping its own queued successors), timers expiring,
// Auto Mode shutting the light/fan, or one switch flipped off. Only an
// explicit Stop or a human "all off" may cancel.
//
// These are source-contract checks (no device), same style as
// test_conn_recovery.mjs: the firmware YAML and the app source are read
// as text and pinned to the exact human-reviewed lines.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { appSrc } from "./app_src.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const read = (p) => fs.readFileSync(path.resolve(__dirname, "..", p), "utf8");

// Shared firmware logic lives in per-feature files under firmware/modules;
// read the whole directory as one config (see test_firmware_config.mjs).
const modulesDir = path.resolve(__dirname, "..", "firmware", "modules");
const moduleYaml = fs
  .readdirSync(modulesDir)
  .filter((f) => f.endsWith(".yaml"))
  .sort()
  .map((f) => `# ==== module: ${f} ====\n` + fs.readFileSync(path.join(modulesDir, f), "utf8"))
  .join("\n");

const bundle = read("firmware/web/ryvo.js");

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}

// --- Firmware: no state-derived cancel remains --------------------------
test("no relay on_turn_off hook exists (queue cancel is not state-derived)", () => {
  assert.ok(!moduleYaml.includes("on_turn_off:"), "relay switches must not hook the queue");
  assert.ok(!moduleYaml.includes("routine_queue_clear_if_all_off"), "the all-relays-off state check script must be gone");
});

test("explicit Routine Queue Cancel button exists (additive, queue-only)", () => {
  const m = /id: routine_queue_cancel\s*\n\s*name: "Routine Queue Cancel"([\s\S]*?)(?=\n# -{3,})/.exec(moduleYaml);
  assert.ok(m, "routine_queue_cancel button missing");
  const block = m[0];
  // Clears the pending queue...
  assert.match(block, /id\(routine_q_head\) = 0;/);
  assert.match(block, /id\(routine_q_len\) = 0;/);
  // ...republishes so every phone sees q:0...
  assert.match(block, /id\(publish_routine_state\)\.execute\(\);/);
  // ...and never touches the RUNNING routine (only Routine Stop aborts it).
  assert.ok(!block.includes("routine_run_slot"), "queue cancel must not abort the running routine");
  assert.ok(!block.includes("routine_run_wait"), "queue cancel must not touch the running routine's delay");
});

test("Routine Stop still aborts the running routine AND clears the queue", () => {
  const m = /id: routine_stop\s*\n\s*name: "Routine Stop"([\s\S]*?)(?=\n  # B10: explicit queue cancel)/.exec(moduleYaml);
  assert.ok(m, "routine_stop button missing");
  assert.match(m[0], /id\(routine_run_slot\) = -1;/, "Stop must abort the running routine");
  assert.match(m[0], /id\(routine_q_len\) = 0;/, "Stop must clear the queue");
});

test("queue globals are non-restoring: any restart clears the queue", () => {
  for (const g of ["routine_q ", "routine_q_head", "routine_q_len"]) {
    const m = new RegExp(`id: ${g.trim()}\\s*\\n\\s*type: int(\\[[^\\]]*\\])?\\s*\\n\\s*restore_value: false`).exec(moduleYaml);
    assert.ok(m, `${g.trim()} must be restore_value: false`);
  }
});

// --- Client: every human all-off funnels through setAllRelays ----------
test("setAllRelays(false) presses Queue Cancel BEFORE switching relays off", () => {
  const m = /async function setAllRelays\(turnOn, fromRoomPlate = false\) \{([\s\S]*?)\n  \}/.exec(appSrc);
  assert.ok(m, "setAllRelays not found");
  const body = m[1];
  // The press URL itself lives in the app config (00_open.js); here we
  // require the guarded press + its position before the relay loop.
  const pressIdx = body.indexOf("apiFetch(BUTTON_URL.queueCancel");
  const loopIdx = body.indexOf(`for (let i = 0; i < SWITCH_COUNT; i++)`);
  assert.ok(pressIdx >= 0, "All Off must press Routine Queue Cancel");
  assert.ok(loopIdx > pressIdx, "queue cancel must be pressed before the relay loop");
  // Guarded by !turnOn: All On must NOT cancel the queue.
  assert.match(body.slice(0, pressIdx), /if \(!turnOn\) \{/, "press must be guarded by if (!turnOn)");
  // Best effort: a failed press must not block the all-off safety action.
  assert.match(body.slice(pressIdx, pressIdx + 400), /catch/, "press failure must be caught, not thrown");
});

test("all three human all-off paths go through setAllRelays(false)", () => {
  // UI All Off button, June's all_switches turn_off, Gemini's all_off tool.
  assert.match(appSrc, /\$\("allOffBtn"\)[\s\S]{0,200}setAllRelays\(false, true\);/, "UI All Off button");
  assert.match(appSrc, /a\.type === "all_switches"[\s\S]{0,120}setAllRelays\(a\.action === "turn_on", false\)/, "June all_switches");
  assert.match(appSrc, /name === "all_off"[\s\S]{0,120}setAllRelays\(false, false\)/, "Gemini all_off tool");
});

test("single-switch and toggle paths never cancel the queue", () => {
  const m = /async function toggleRelay\(i\) \{([\s\S]*?)\n  \}/.exec(appSrc);
  assert.ok(m, "toggleRelay not found");
  assert.ok(!m[1].includes("Queue%20Cancel"), "a single switch flip must not cancel the queue");
  // And exactly one press site in the whole app source.
  assert.equal((appSrc.match(/Routine%20Queue%20Cancel/g) || []).length, 1, "one press site: setAllRelays only");
});

test("committed bundle ryvo.js carries the queue-cancel press (rebuilt)", () => {
  assert.ok(bundle.includes("/button/Routine%20Queue%20Cancel/press"), "bundle out of date: run node june/build_web.mjs");
});

console.log(`PASS: ${passed} queue-cancel tests passed (0 failed).`);
