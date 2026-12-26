// Contract checks for the secrets-free public first-time setup firmware.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const read = (p) => fs.readFileSync(path.resolve(__dirname, "..", p), "utf8");

const publicNode = read("firmware/nodes/ryvo-room1-public.yaml");
const setupHdr = read("firmware/modules/ryvo_setup_security.h");
const wifiMgr = read("firmware/modules/ryvo_wifi_manager.h");
const fullNode = read("firmware/nodes/ryvo-room1-full.yaml");

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}

test("public node contains zero !secret references and enables RYVO_PUBLIC_SETUP", () => {
  const nonComment = publicNode.replace(/#.*$/gm, "");
  assert.ok(!nonComment.includes("!secret"), "public node must not reference !secret");
  assert.match(publicNode, /-DRYVO_PUBLIC_SETUP=1/, "must enable RYVO_PUBLIC_SETUP");
  assert.match(publicNode, /ryvo_setup::apply_boot_security\(\);/, "must apply boot security at priority 600");
  assert.match(publicNode, /priority:\s*600/, "must run before WiFi (250) and WebServer (249)");
});

test("public node omits api: and native esphome ota: and advertises _ryvo._tcp", () => {
  assert.ok(!/^api:/m.test(publicNode), "public node must omit native api:");
  assert.ok(!/base\.yaml/.test(publicNode), "public node must not pull in secrets-bearing base.yaml");
  assert.match(publicNode, /service:\s*"_ryvo"/, "must advertise _ryvo._tcp over mDNS");
  assert.match(publicNode, /ota_update:\s*!include\s+\.\.\/modules\/ota_update\.yaml/);
});

test("setup header enforces random per-board AP password and locked unclaimed auth", () => {
  assert.match(setupHdr, /esp_random\(\)/, "must use hardware CSPRNG esp_random()");
  assert.match(setupHdr, /random_token\(16,/, "must generate 16-char WPA2 hotspot password");
  assert.match(setupHdr, /random_token\(32,/, "must lock unclaimed web auth with random 32-char token");
  assert.match(setupHdr, /is_softap_client\(httpd_req_t \*req\)/, "must restrict claim to SoftAP subnet");
  assert.match(setupHdr, /oct\[0\] == 192 && oct\[1\] == 168 && oct\[2\] == 4/);
  assert.ok(!setupHdr.includes("password\":\""), "must never serialize any password in status JSON");
});

test("wifi manager hooks stage/wipe/commit owner login atomically", () => {
  assert.match(wifiMgr, /ryvo_setup::is_softap_client\(\*request\)/);
  assert.match(wifiMgr, /ryvo_setup::stage_owner\(/);
  assert.match(wifiMgr, /ryvo_setup::clear_pending_owner\(\)/);
  assert.match(wifiMgr, /ryvo_setup::commit_pending_owner\(\)/);
  assert.match(wifiMgr, /ryvo_setup::append_status_fields\(out\)/);
});

test("existing Room 1 private node remains unchanged", () => {
  assert.match(fullNode, /common:\s*!include\s+\.\.\/common\/base\.yaml/);
  assert.match(fullNode, /web_ui:\s*!include\s+\.\.\/modules\/web_ui\.yaml/);
});

console.log(`PASS: ${passed} public-setup firmware contract tests passed (0 failed).`);
