// Cross-contract test: the browser app and the firmware must agree.
//
// The app's REST calls address ESPHome entities BY NAME, and the app's
// saved data (switch names, hidden mask) is stored in firmware NVS
// entities. If either side renames an entity, the other breaks at
// runtime with no compile-time error. This suite fails loudly instead.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { appSrc } from "./app_src.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const read = (p) => fs.readFileSync(path.resolve(__dirname, "..", p), "utf8");

const modulesDir = path.resolve(__dirname, "..", "firmware", "modules");
const moduleYaml = fs
  .readdirSync(modulesDir)
  .filter((f) => f.endsWith(".yaml"))
  .sort()
  .map((f) => fs.readFileSync(path.join(modulesDir, f), "utf8"))
  .join("\n");
const nodeYaml = read("firmware/nodes/ryvo-room1-full.yaml");

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}

test("app entity constants exist in the app config block", () => {
  for (const k of ["autoMode", "switchNames", "hiddenSwitches", "timerCommand", "fanThreshold", "motionTimeout"]) {
    assert.match(appSrc, new RegExp(`${k}: "[^"]+"`), `ENTITY.${k} must be defined in 00_open.js`);
  }
  for (const k of ["queueCancel", "timerCancelAll", "stop"]) {
    assert.match(appSrc, new RegExp(`${k}: "/button/[^"]+"`), `BUTTON_URL.${k} must be defined`);
  }
});

test("every entity name the app addresses exists verbatim in the firmware", () => {
  // Switch entities.
  for (let i = 1; i <= 8; i++) {
    assert.ok(moduleYaml.includes(`name: "Relay ${i}"`), `Relay ${i} entity missing`);
  }
  // ENTITY.* names are ESPHome entity names.
  const entityVals = [...appSrc.matchAll(/\n\s{4}(\w+): "([^"]+)",/g)]
    .filter((m) => ["autoMode", "switchNames", "hiddenSwitches", "timerCommand", "fanThreshold", "motionTimeout"].includes(m[1]))
    .map((m) => m[2]);
  assert.equal(entityVals.length, 6, "expected six ENTITY entries");
  for (const name of entityVals) {
    assert.ok(moduleYaml.includes(`name: "${name}"`), `firmware has no entity named "${name}"`);
  }
  // BUTTON_URL paths decode to real firmware buttons.
  for (const name of ["Routine Stop", "Routine Queue Cancel", "Timer Cancel All", "Routine Run 1", "Routine Run 6"]) {
    assert.ok(moduleYaml.includes(`name: "${name}"`), `firmware has no button named "${name}"`);
  }
  const enc = (s) => s.replace(/ /g, "%20");
  assert.match(appSrc, new RegExp(`stop: "/button/${enc("Routine Stop")}/press"`));
  assert.match(appSrc, new RegExp(`queueCancel: "/button/${enc("Routine Queue Cancel")}/press"`));
});

test("channel count and default names agree with the firmware config", () => {
  // JS: SWITCH_COUNT derives from RELAY_NAMES; firmware: switch_count.
  const relayNames = (appSrc.match(/"Relay \d"/g) || []).length;
  const fwCount = /switch_count: "(\d+)"/.exec(nodeYaml);
  assert.ok(fwCount, "switch_count missing from node config");
  assert.equal(relayNames, Number(fwCount[1]), "app RELAY_NAMES length must equal firmware switch_count");
  // Default labels match the NVS factory default exactly.
  const fwDefaults = /default_switch_names: "([^"]+)"/.exec(nodeYaml);
  assert.ok(fwDefaults, "default_switch_names missing from node config");
  const jsDefaults = appSrc.match(/const DEFAULT_NAMES = \[([\s\S]*?)\];/)[1];
  const labels = [...jsDefaults.matchAll(/"([^"]+)"/g)].map((m) => m[1]);
  assert.equal(labels.join("|"), fwDefaults[1], "JS DEFAULT_NAMES must match firmware default_switch_names");
});

console.log(`PASS: ${passed} entity-contract tests passed (0 failed).`);
