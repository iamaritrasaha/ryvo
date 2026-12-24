// Firmware-update feature contract (ota-updates branch): pins the wiring
// between the Settings UI, the ota_update module and the REST API, so a
// rename on either side fails here instead of silently breaking the
// Update button.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const read = (p) => fs.readFileSync(path.resolve(__dirname, "..", p), "utf8");

const openJs = read("firmware/web/src/ryvo_app/00_open.js");
const updJs = read("firmware/web/src/ryvo_app/55_update_ui.js");
const buildJs = read("firmware/web/src/ryvo_app/20_ui_build.js");
const eventsJs = read("firmware/web/src/ryvo_app/90_events.js");
const css = read("firmware/web/ryvo.css");
const moduleYaml = read("firmware/modules/ota_update.yaml");
const webUiYaml = read("firmware/modules/web_ui.yaml");
const nodeYaml = read("firmware/nodes/ryvo-room1-full.yaml");

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}

// ---- REST paths match the ESPHome entity names exactly ----------------

test("UPDATE_URL paths encode the firmware entity names", () => {
  assert.match(openJs, /const UPDATE_URL = \{/, "config place missing");
  assert.match(openJs, /status: "\/update\/Firmware%20Update\?detail=all"/, "status needs ?detail=all for current_version");
  assert.match(openJs, /install: "\/update\/Firmware%20Update\/install"/, "install path");
  assert.match(openJs, /check: "\/button\/Check%20for%20Updates\/press"/, "check button path");
  assert.match(openJs, /progress: "\/sensor\/Update%20Download%20Progress"/, "progress sensor path");
  assert.match(openJs, /statusText: "\/text_sensor\/Update%20Status"/, "status text path");
  assert.match(openJs, /upload: "\/update"/, "manual upload endpoint");
});

test("firmware module declares those exact entity names", () => {
  assert.match(moduleYaml, /name: "Firmware Update"/, "update entity name");
  assert.match(moduleYaml, /name: "Check for Updates"/, "check button name");
  assert.match(moduleYaml, /name: "Update Download Progress"/, "progress sensor name");
  assert.match(moduleYaml, /name: "Update Status"/, "status text_sensor name");
});

test("the UI polls only while an operation runs", () => {
  // No background polling: the check is a press, and install polls the
  // LOCAL progress sensor (not the internet-facing update entity).
  assert.match(moduleYaml, /update_interval: never/, "update entity must never poll on its own");
  assert.match(moduleYaml, /update\.check: firmware_update/, "button must trigger the check");
  assert.match(updJs, /function updClearTimer\(\) \{[\s\S]*?clearInterval\(updTimer\)/, "poll timers must be cleared");
  assert.equal((updJs.match(/setInterval\(/g) || []).length, 2, "exactly two poll loops: check + install");
  assert.ok((updJs.match(/updClearTimer\(\)/g) || []).length >= 2, "both loops must clear their timer");
});

test("progress and errors surface through real entities", () => {
  assert.match(moduleYaml, /on_progress:[\s\S]*?update_download_progress\)\.publish_state\(x\)/, "download % published");
  assert.match(moduleYaml, /on_error:[\s\S]*?update_status\)\.publish_state/, "error published");
  assert.match(updJs, /UPD_INSTALL_POLL_MS = 1000/, "install polls local sensors");
  assert.match(updJs, /e\.lengthComputable/, "manual upload shows byte progress");
});

test("install needs an explicit human confirmation", () => {
  assert.match(updJs, /updConfirmRow/, "confirm row exists");
  assert.match(updJs, /updConfirmYes/, "explicit yes button");
  assert.match(updJs, /\$\("updInstallBtn"\)\.addEventListener\("click", \(\) => \{\s*\$\("updConfirmRow"\)\.classList\.add\("show"\);/, "Install button only reveals the confirm");
});

test("module is wired into the app and the node", () => {
  assert.match(buildJs, /buildUpdateSection\(\)/, "settings sheet mounts the section");
  assert.match(eventsJs, /initUpdateUi\(\);/, "listeners wired");
  assert.match(eventsJs, /refreshUpdateStatus\(\);/, "status refreshed when Settings opens");
  assert.match(nodeYaml, /ota_update: !include \.\.\/modules\/ota_update\.yaml/, "room1 node includes the module");
  assert.match(nodeYaml, /ryvo_project_version:/, "node pins the project version");
  assert.match(nodeYaml, /update_manifest_url:/, "node pins the manifest URL");
});

test("web upload endpoint is reachable (web_ui must not disable it)", () => {
  assert.doesNotMatch(webUiYaml, /^\s*ota:\s*false\s*$/m, "web_server ota: false would compile the upload endpoint out");
  assert.match(moduleYaml, /- platform: web_server/, "ota web_server platform provides the endpoint");
  assert.match(moduleYaml, /- platform: http_request/, "ota http_request platform provides the GitHub download");
});

test("CSS keeps the section styled in both themes", () => {
  for (const cls of [".upd-ver-row", ".upd-bar", ".upd-bar-fill", ".upd-confirm", ".hidden-el"]) {
    assert.ok(css.includes(cls), `${cls} missing from ryvo.css`);
  }
  assert.match(css, /\.upd-bar-fill\s*\{[\s\S]*?var\(--accent\)/, "bar fill uses the theme accent");
});

console.log(`update_ui: ${passed} checks passed`);
