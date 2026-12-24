// Owner-login module contract (spike 1, ota-updates branch).
//
// ESPHome's web_server auth is compile-time only, so the public build
// needs NVS-backed owner credentials applied at runtime. This test pins
// the mechanism the plan depends on: the credentials persist (NVS),
// are applied on boot, fall back to the build-time login when empty,
// and can be changed live through authenticated entities only.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const read = (p) => fs.readFileSync(path.resolve(__dirname, "..", p), "utf8");

const loginYaml = read("firmware/modules/owner_login.yaml");
const webUiYaml = read("firmware/modules/web_ui.yaml");

// The whole on_boot block, up to the top-level globals: key. Comments
// between keys are fine, so we do not pin the exact layout.
const boot = /on_boot:([\s\S]*?)(?=\r?\nglobals:)/.exec(loginYaml);

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}

test("credentials live in NVS-backed globals", () => {
  for (const g of ["owner_user", "owner_pass"]) {
    assert.match(loginYaml, new RegExp(`id: ${g}\\s*\\r?\\n\\s*type: std::string\\s*\\r?\\n\\s*restore_value: true`), `${g} must restore across reboots`);
  }
});

test("credentials are applied to the web server at boot", () => {
  assert.ok(boot, "on_boot block missing");
  assert.match(boot[1], /priority: 600/, "must run before the web server serves requests");
  assert.match(boot[1], /set_auth_username\(id\(owner_user\)\)/, "username setter must be called");
  assert.match(boot[1], /set_auth_password\(id\(owner_pass\)\)/, "password setter must be called");
});

test("empty credentials fall back to the build-time login", () => {
  // Never leave auth disabled or half-applied: both must be non-empty,
  // otherwise the compile-time login keeps protecting the device.
  assert.ok(boot, "on_boot block missing");
  assert.match(boot[1], /if \(id\(owner_user\)\.empty\(\) \|\| id\(owner_pass\)\.empty\(\)\)/, "guard must require BOTH credentials");
  assert.match(boot[1], /return;/, "empty credentials must not touch the web server");
});

test("credentials change at runtime through authenticated entities", () => {
  for (const e of ["Owner Username", "Owner Password"]) {
    assert.match(loginYaml, new RegExp(`name: "${e}"`), `${e} entity missing`);
  }
  assert.match(loginYaml, /mode: password/, "password entity must be masked in listings");
  // Live application from the set_action, guarded on both non-empty.
  const guards = (loginYaml.match(/if \(!id\(owner_user\)\.empty\(\) && !id\(owner_pass\)\.empty\(\)\)/g) || []).length;
  assert.equal(guards, 2, "both set_actions must guard on both credentials");
  assert.match(loginYaml, /sync_nvs_soon/, "password changes must persist immediately");
});

test("web_ui exposes the base id the module drives", () => {
  assert.match(webUiYaml, /web_server_base:\s*\r?\n\s*id: webbase/, "web_server_base must be declared with an id");
  assert.match(webUiYaml, /web_server_base_id: webbase/, "web_server must reference the base id");
  assert.match(loginYaml, /id\(webbase\)->set_auth_/, "module must address that id");
});

console.log(`owner_login: ${passed} checks passed`);
