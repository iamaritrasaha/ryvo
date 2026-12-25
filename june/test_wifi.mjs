// Dynamic Wi-Fi provisioning unit & firmware-contract tests.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";
import { appSrc } from "./app_src.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const read = (p) => fs.readFileSync(path.resolve(__dirname, "..", p), "utf8");

const wifiJs = read("firmware/web/src/ryvo_wifi.js");
const wifiHeader = read("firmware/modules/ryvo_wifi_manager.h");
const wifiYaml = read("firmware/modules/wifi_manager.yaml");
const baseYaml = read("firmware/common/base.yaml");
const nodeYaml = read("firmware/nodes/ryvo-room1-full.yaml");
const buildScript = read("june/build_web.mjs");
const bundle = read("firmware/web/ryvo.js");

const ctx = { globalThis: {}, URLSearchParams };
ctx.globalThis = ctx;
vm.runInNewContext(wifiJs, ctx, { filename: "ryvo_wifi.js" });
const WF = ctx.RyvoWifi;

function jsonRes(status, data) {
  return { ok: status >= 200 && status < 300, status, async json() { return data; } };
}

let passed = 0;
async function test(name, fn) {
  await fn();
  console.log(`PASS  ${name}`);
  passed++;
}

await test("exports and compact module size (< 20 KB raw, < 6 KB gzip)", () => {
  const raw = Buffer.byteLength(wifiJs, "utf8");
  const gz = zlib.gzipSync(Buffer.from(wifiJs, "utf8"), { level: 9 }).length;
  console.log(`      ryvo_wifi.js raw=${raw} B, gzip=${gz} B`);
  assert.ok(WF && typeof WF.create === "function");
  assert.ok(raw < 20 * 1024);
  assert.ok(gz < 6 * 1024);
});

await test("scan response parsing deduplicates, keeps strongest RSSI, sorts, skips empty SSID", () => {
  const parsed = WF.parseScanResponse({
    scanning: false,
    hidden_count: 2,
    networks: [
      { ssid: "HomeNet", rssi: -72, lock: true, channel: 6 },
      { ssid: "HomeNet", rssi: -48, lock: true, channel: 11 },
      { ssid: "", rssi: -40, lock: true, channel: 1 },
      { ssid: "CafeOpen", rssi: -63, lock: false, channel: 1 },
      { ssid: "Neighbor", rssi: -85, lock: 1, channel: 3 },
      { ssid: "Bad\u0007Name", rssi: -55, lock: true, channel: 1 },
    ],
  });
  assert.equal(parsed.ok, true);
  assert.equal(parsed.hiddenCount, 2);
  assert.equal(parsed.networks.length, 4);
  assert.equal(parsed.networks[0].ssid, "HomeNet");
  assert.equal(parsed.networks[0].rssi, -48);
  assert.equal(parsed.networks[0].quality.label, "Strong");
  assert.equal(parsed.networks[1].ssid, "BadName");
  assert.equal(parsed.networks[2].ssid, "CafeOpen");
  assert.equal(parsed.networks[2].lock, false);
  assert.equal(parsed.networks[3].ssid, "Neighbor");
  assert.equal(parsed.networks[3].quality.label, "Weak");

  assert.equal(WF.parseScanResponse(null).ok, false);
  assert.equal(WF.parseScanResponse("bad").ok, false);
});

await test("credential validation enforces SSID/password rules without leaking passwords", () => {
  assert.equal(WF.validateCredentials({ ssid: "", password: "password123" }).ok, false);
  assert.equal(WF.validateCredentials({ ssid: "a".repeat(33), password: "password123" }).ok, false);
  assert.equal(WF.validateCredentials({ ssid: "Bad\nSSID", password: "password123" }).ok, false);
  assert.equal(WF.validateCredentials({ ssid: "Test", password: "short" }).ok, false);
  assert.equal(WF.validateCredentials({ ssid: "Test", password: "x".repeat(65) }).ok, false);
  const bad = WF.validateCredentials({ ssid: "Test", password: "sec\nr" });
  assert.equal(bad.ok, false);
  assert.ok(!bad.message.includes("sec"));
  assert.equal(WF.validateCredentials({ ssid: "SecuredNet", password: "", lock: true }).error, "password_required");
  assert.equal(WF.validateCredentials({ ssid: "OpenNet", password: "", lock: false }).ok, true);
  assert.equal(WF.validateCredentials({ ssid: "HiddenNet", password: "", hidden: true, lock: true }).ok, true);
  assert.equal(WF.validateCredentials({ ssid: "GoodNet", password: "secretpassword" }).ok, true);

  // UTF-8 byte length check for non-ASCII SSIDs.
  assert.equal(WF.validateCredentials({ ssid: "বাড়িবাড়িবাড়ি", password: "password123" }).ok, false);
});

await test("provisioning request uses form-urlencoded body matching ESPHome web_server_idf", () => {
  const body = WF.buildFormBody({ ssid: "My Home & Office", password: "p@ss=word+1", hidden: true });
  const params = new URLSearchParams(body);
  assert.equal(params.get("ssid"), "My Home & Office");
  assert.equal(params.get("password"), "p@ss=word+1");
  assert.equal(params.get("hidden"), "1");
});

await test("status parsing strips any password/psk fields and validates enums", () => {
  const parsed = WF.parseStatusResponse({
    connected: true,
    ssid: "HomeNet",
    password: "must-never-appear",
    psk: "also-never",
    rssi: -52,
    ip: "192.168.0.225",
    mdns: "ryvo-room1.local",
    ap_active: false,
    ap_ssid: "ryvo-room1-fallback",
    cred_source: "saved",
    saved_ssid: "HomeNet",
    has_saved: true,
    state: "bogus",
  });
  assert.equal(parsed.ok, true);
  assert.equal(parsed.status.state, "idle");
  assert.ok(!("password" in parsed.status));
  assert.ok(!("psk" in parsed.status));
  assert.ok(!JSON.stringify(parsed.status).includes("must-never-appear"));
});

await test("successful scan and connect flow verifies matching SSID and IP", async () => {
  let step = 0;
  let now = 0;
  let capturedBody = "";
  const mgr = WF.create({
    nowFn: () => now,
    sleepFn: async (ms) => { now += ms; },
    fetchFn: async (url, opts) => {
      if (url === WF.SCAN_URL && opts.method === "POST") return jsonRes(202, { ok: true, scanning: true });
      if (url === WF.SCAN_URL && opts.method === "GET") {
        step++;
        if (step === 1) return jsonRes(200, { scanning: true, networks: [] });
        return jsonRes(200, { scanning: false, hidden_count: 1, networks: [{ ssid: "NewRouter", rssi: -50, lock: true, channel: 6 }] });
      }
      if (url === WF.CONNECT_URL && opts.method === "POST") {
        assert.equal(opts.headers["Content-Type"], "application/x-www-form-urlencoded");
        capturedBody = opts.body;
        return jsonRes(202, { ok: true, state: "connecting", target_ssid: "NewRouter" });
      }
      if (url === WF.STATUS_URL) {
        return jsonRes(200, {
          connected: true,
          ssid: "NewRouter",
          rssi: -51,
          ip: "192.168.1.44",
          mdns: "ryvo-room1.local",
          ap_ssid: "ryvo-room1-fallback",
          cred_source: "saved",
          state: "connected",
          last_result: "connected",
        });
      }
      throw new Error(`unexpected ${url}`);
    },
  });

  const scanRes = await mgr.startScan();
  assert.equal(scanRes.ok, true);
  assert.equal(scanRes.networks[0].ssid, "NewRouter");

  const connRes = await mgr.connect({ ssid: "NewRouter", password: "NewPassword123", hidden: false, lock: true });
  assert.equal(connRes.ok, true);
  assert.equal(connRes.status.ssid, "NewRouter");
  assert.equal(connRes.status.ip, "192.168.1.44");
  assert.ok(capturedBody.includes("ssid=NewRouter"));
  assert.ok(!JSON.stringify(mgr.getSnapshot()).includes("NewPassword123"));
});

await test("wrong password and network_not_found report failure and restoring state", async () => {
  for (const [code, expectWord] of [["wrong_password", "Password rejected"], ["network_not_found", "not found"]]) {
    let poll = 0;
    let now = 0;
    const states = [];
    const mgr = WF.create({
      nowFn: () => now,
      sleepFn: async (ms) => { now += ms; },
      onUpdate: (s) => states.push(s.message),
      fetchFn: async (url, opts) => {
        if (url === WF.CONNECT_URL && opts.method === "POST") {
          return jsonRes(202, { ok: true, state: "connecting", target_ssid: "TestNet" });
        }
        poll++;
        if (poll === 1) {
          return jsonRes(200, { connected: false, state: "restoring", error: code, last_result: "failed", mdns: "ryvo-room1.local" });
        }
        return jsonRes(200, { connected: true, ssid: "OldNet", ip: "192.168.0.225", state: "failed", error: code, last_result: "failed", mdns: "ryvo-room1.local" });
      },
    });
    const res = await mgr.connect({ ssid: "TestNet", password: "badpassword123", hidden: false });
    assert.equal(res.ok, false);
    assert.equal(res.error, code);
    assert.ok(res.message.includes(expectWord));
    assert.ok(!res.message.includes("badpassword123"));
    assert.ok(states.some((m) => m.includes("Reconnecting to previous network")));
  }
});

await test("IP change / unreachable transition exposes mDNS and fallback AP recovery URLs", async () => {
  let now = 0;
  const mgr = WF.create({
    nowFn: () => now,
    sleepFn: async (ms) => { now += ms; },
    fetchFn: async (url, opts) => {
      if (url === WF.STATUS_URL && !opts?.body && now === 0) {
        return jsonRes(200, { connected: true, ssid: "OldNet", ip: "192.168.0.225", mdns: "ryvo-room1.local", ap_ssid: "ryvo-room1-fallback", state: "idle" });
      }
      if (url === WF.CONNECT_URL) return jsonRes(202, { ok: true, state: "connecting" });
      throw new TypeError("Failed to fetch");
    },
  });
  await mgr.refreshStatus();
  const res = await mgr.connect({ ssid: "OtherRouter", password: "Password1234", hidden: false });
  assert.equal(res.ok, false);
  assert.equal(res.error, "timeout");
  assert.equal(res.recoveryHint, true);
  const snap = mgr.getSnapshot();
  assert.equal(snap.recovery.mdnsUrl, "http://ryvo-room1.local/");
  assert.equal(snap.recovery.apUrl, "http://192.168.4.1/");
  assert.equal(snap.recovery.apSsid, "ryvo-room1-fallback");
});

await test("firmware header enforces auth, transactional NVS, rollback, and zero password logging", () => {
  assert.ok(buildScript.includes('"ryvo_wifi.js"'), "build_web.mjs must include ryvo_wifi.js");
  assert.ok(nodeYaml.includes("wifi_manager: !include ../modules/wifi_manager.yaml"), "room1 node must include wifi_manager");
  assert.ok(wifiYaml.includes("ryvo_wifi::init();"), "wifi_manager.yaml must initialize ryvo_wifi");
  assert.ok(wifiHeader.includes("global_web_server_base->add_handler(&this->http_handler_)"), "dashboard Wi-Fi handler must use authenticated add_handler()");
  assert.equal((wifiHeader.match(/add_handler_without_auth/g) || []).length, 1, "only captive-portal-gated SetupHandler may register without Basic Auth");
  assert.ok(wifiHeader.includes("add_handler_without_auth(&this->setup_handler_)"), "unauthenticated handler must be SetupHandler only");
  assert.ok(wifiHeader.includes("global_captive_portal->is_active()"), "SetupHandler must stay dormant unless captive portal is active");
  assert.ok(wifiHeader.includes("calc_crc32"), "must verify NVS record integrity with CRC32");
  assert.ok(wifiHeader.includes("this->prev_sta_ = wifi->get_sta()"), "must snapshot previous working creds in RAM");
  assert.ok(wifiHeader.includes("elapsed >= 600 && wifi->is_connected()"), "must verify live connection + elapsed guard before saving");
  assert.ok(wifiHeader.includes("this->begin_restore_("), "must roll back on failure");
  assert.ok(wifiHeader.includes("wipe_bytes("), "must wipe transient password buffers");
  assert.ok(wifiHeader.includes("register_early()"), "setup handler must register before WebServer and CaptivePortal");
  assert.ok(wifiHeader.includes('url == "/wifisave"'), "must intercept stock /wifisave through transactional Manager");
  assert.ok(wifiHeader.includes("wifi->set_ap_timeout(1)"), "fresh device with no credentials must activate setup AP immediately");
  assert.ok(wifiHeader.includes("wifi->clear_sta()"), "failed fresh setup must clear bad candidate and retain AP");
  assert.ok(wifiHeader.includes('memcmp(url.c_str(), "/ryvo/wifi/", 11) == 0'), "authenticated /ryvo/wifi/* routes must stay behind Basic Auth");
  assert.ok(wifiHeader.includes("httpd_resp_set_status(*request, http_status_line(code))"), "must override web_server_idf status line so 202/400/503 do not turn into 500");
  assert.ok(wifiHeader.includes("ap.set_hidden(true);"), "must isolate candidate retry to requested SSID during verification");
  assert.ok(wifiYaml.includes("priority: 600"), "wifi_manager.yaml must register SetupHandler early");
  assert.ok(!/ESP_LOG[A-Z]*\([^;]*password/i.test(wifiHeader), "must never log Wi-Fi passwords");
  assert.ok(!wifiHeader.includes('\\"password\\"'), "must never return password in JSON");
  assert.ok(!wifiHeader.includes("LOG_SECRET"), "must not even log secrets via LOG_SECRET");
  // Existing recovery config must remain intact in base.yaml.
  assert.equal((baseYaml.match(/reboot_timeout: 0s/g) || []).length, 2);
  assert.ok(baseYaml.includes("captive_portal:"));
  assert.ok(baseYaml.includes("${node_name}-fallback"));
  assert.ok(baseYaml.includes("platform: esphome"));
});

await test("UI wiring never stores Wi-Fi credentials in localStorage and bundle is in sync", () => {
  const codeOnly = wifiJs.replace(/\/\/.*$/gm, "").replace(/\/\*[\s\S]*?\*\//g, "");
  assert.ok(!codeOnly.includes("localStorage"), "ryvo_wifi.js must never touch localStorage");
  assert.ok(appSrc.includes('"Connectivity"'), "Connectivity section must exist in Settings");
  assert.ok(appSrc.includes("wifiMgr.refreshStatus()"), "Settings must sync Wi-Fi status");
  assert.ok(appSrc.includes('$("wifiPassInput").value = "";'), "password input must clear immediately on submit");
  assert.ok(bundle.includes("G.RyvoWifi"), "rebuilt ryvo.js must include RyvoWifi");
});

console.log(`\nPASS: ${passed}/${passed} Wi-Fi provisioning tests passed (0 failed).`);
