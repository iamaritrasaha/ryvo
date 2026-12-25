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
  assert.match(css, /\.upd-card/, "card style present");
  assert.match(css, /\.upd-file-card/, "file upload card style present");
  assert.match(css, /\.upd-steps/, "steps list style present");
});

test("section keeps 'Install from a file' and leaves app header untouched", () => {
  assert.match(updJs, /"Install from a file"/, "manual upload heading preserved");
  assert.match(buildJs, /const topbar = el\("header", "topbar"\);/, "topbar header remains intact");
  assert.match(updJs, /updNotesBox/, "release notes container exists");
  assert.match(updJs, /updWarnBox/, "restart warning container exists");
  assert.match(updJs, /updSteps/, "real steps container exists");
  assert.match(updJs, /updErrBox/, "real error box exists");
});

test("only real ESPHome states, error codes, and URLs are surfaced", () => {
  // No fabricated verification sub-steps.
  assert.doesNotMatch(updJs, /Verifying signature|Checking MD5|Erasing flash/i, "must not invent unreported sub-steps");
  // Error map uses exact codes from ota_http_request.h / ota_backend.h.
  assert.match(updJs, /139:\s*"MD5 checksum mismatch\."/, "0x8B MD5 mismatch");
  assert.match(updJs, /141:\s*"Invalid firmware signature\."/, "0x8D signature invalid");
  assert.match(updJs, /18:\s*"Connection error while downloading firmware\."/, "0x12 connection error");
  // Safe URL guard blocks javascript: links.
  assert.match(updJs, /\^https\?:\\\/\\\//i, "release_url must be http/https only");
  // Manual upload checks response text (ESPHome returns HTTP 200 even on failure).
  assert.match(updJs, /Update Successful/, "upload checks device success body");
  assert.match(updJs, /Update Failed/, "upload checks device failure body");
});

// ---- Behavioral smoke test of 55_update_ui.js state transitions -------
import vm from "node:vm";

function makeDomHarness(opts = {}) {
  const byId = new Map();
  class FakeClassList {
    constructor(node) {
      this.node = node;
      this.set = new Set();
    }
    _syncFrom(cls) {
      this.set = new Set(String(cls || "").split(/\s+/).filter(Boolean));
    }
    _syncTo() {
      this.node._className = [...this.set].join(" ");
    }
    add(...xs) { xs.forEach((x) => this.set.add(x)); this._syncTo(); }
    remove(...xs) { xs.forEach((x) => this.set.delete(x)); this._syncTo(); }
    toggle(x, force) {
      const has = this.set.has(x);
      const next = force !== undefined ? Boolean(force) : !has;
      if (next) this.set.add(x); else this.set.delete(x);
      this._syncTo();
      return next;
    }
    contains(x) { return this.set.has(x); }
  }
  class FakeEl {
    constructor(tag) {
      this.tagName = tag.toUpperCase();
      this.children = [];
      this.attrs = {};
      this.listeners = {};
      this.style = {};
      this.disabled = false;
      this.files = [];
      this._className = "";
      this._text = "";
      this._id = "";
      this.classList = new FakeClassList(this);
    }
    get id() { return this._id; }
    set id(v) { this._id = v; byId.set(v, this); }
    get className() { return this._className; }
    set className(v) { this._className = v; this.classList._syncFrom(v); }
    get textContent() {
      if (this.children.length) return this.children.map((c) => c.textContent).join("");
      return this._text;
    }
    set textContent(v) {
      this.children = [];
      this._text = String(v ?? "");
    }
    append(...xs) { xs.forEach((x) => this.children.push(typeof x === "string" ? new FakeText(x) : x)); }
    appendChild(x) { this.append(x); return x; }
    setAttribute(k, v) { this.attrs[k] = String(v); if (k === "id") this.id = String(v); }
    removeAttribute(k) { delete this.attrs[k]; }
    addEventListener(ev, fn) { (this.listeners[ev] ||= []).push(fn); }
    click() { (this.listeners.click || []).forEach((fn) => fn()); }
  }
  class FakeText {
    constructor(t) { this.textContent = t; }
  }

  const toasts = [];
  const doc = {
    createElement: (t) => new FakeEl(t),
    createElementNS: (_ns, t) => new FakeEl(t),
    getElementById: (id) => byId.get(id) || null,
  };
  const state = { uptime: opts.uptime ?? 120 };
  const UPDATE_URL = {
    status: "/update/Firmware%20Update?detail=all",
    install: "/update/Firmware%20Update/install",
    check: "/button/Check%20for%20Updates/press",
    progress: "/sensor/Update%20Download%20Progress",
    statusText: "/text_sensor/Update%20Status",
    upload: "/update",
  };
  let xhrBehavior = opts.xhrBehavior || null;
  class FakeXHR {
    constructor() { this.upload = {}; this.status = 0; this.responseText = ""; }
    open() {}
    send() { if (xhrBehavior) xhrBehavior(this); }
  }
  class FakeFormData { append() {} }

  const ctx = {
    document: doc,
    UPDATE_URL,
    state,
    isValidNum: (v) => typeof v === "number" && Number.isFinite(v),
    el: (tag, cls, text) => {
      const n = new FakeEl(tag);
      if (cls) n.className = cls;
      if (text !== undefined) n.textContent = text;
      return n;
    },
    svgEl: (m) => { const n = new FakeEl("svg"); n._markup = m; return n; },
    $: (id) => byId.get(id) || null,
    showToast: (msg, kind) => toasts.push({ msg, kind }),
    apiFetch: opts.apiFetch || (async () => ({ json: async () => ({}) })),
    sleep: opts.sleep || (async () => {}),
    setInterval: opts.setInterval || ((fn) => { ctx._lastInterval = fn; return 1; }),
    clearInterval: () => {},
    Date: opts.Date || Date,
    XMLHttpRequest: FakeXHR,
    FormData: FakeFormData,
    console,
    Math, Number, String, Boolean, Promise, RegExp, Object, Array,
    setTimeout, clearTimeout,
  };
  vm.runInNewContext(updJs, ctx, { filename: "55_update_ui.js" });
  ctx.buildUpdateSection();
  ctx.initUpdateUi();
  return { ctx, byId, toasts, state, setXhr: (fn) => { xhrBehavior = fn; } };
}

test("render states: up to date, update available (notes + unsafe URL stripped), error parsing, null progress", () => {
  const h = makeDomHarness();
  const $ = (id) => h.byId.get(id);

  h.ctx.updRenderStatus({ state: "NO UPDATE", current_version: "1.0.0", value: "1.0.0" }, "");
  assert.equal($("updBadge").textContent, "Up to date");
  assert.equal($("updCurrentVersion").textContent, "1.0.0");
  assert.ok($("updInstallBtn").classList.contains("hidden-el"));
  assert.ok($("updNotesBox").classList.contains("hidden-el"));
  assert.ok($("updWarnBox").classList.contains("hidden-el"));

  h.ctx.updRenderStatus({
    state: "UPDATE AVAILABLE",
    current_version: "1.0.0",
    value: "1.0.1",
    title: "Ryvo Room 1",
    summary: "Faster switch sync and reconnect fixes.",
    release_url: "javascript:alert(1)",
  }, "Error 139");
  assert.equal($("updBadge").textContent, "Update available");
  assert.equal($("updNotesText").textContent, "Faster switch sync and reconnect fixes.");
  assert.ok($("updReleaseLink").classList.contains("hidden-el"), "unsafe release_url must stay hidden");
  assert.ok(!$("updWarnBox").classList.contains("hidden-el"), "restart warning shown");
  assert.ok(!$("updInstallBtn").classList.contains("hidden-el"), "install button shown");
  assert.match($("updErrRaw").textContent, /Error 139/);
  assert.match($("updErrHint").textContent, /MD5 checksum mismatch/);

  // Missing summary shows honest empty text; valid https URL is shown.
  h.ctx.updRenderStatus({
    state: "UPDATE AVAILABLE",
    current_version: "1.0.0",
    value: "1.0.2",
    summary: "",
    release_url: "https://github.com/iamaritrasaha/ryvo/releases/tag/v1.0.2",
  }, "Error 99");
  assert.equal($("updNotesText").textContent, "No release notes provided in the manifest.");
  assert.ok(!$("updReleaseLink").classList.contains("hidden-el"));
  assert.equal($("updReleaseLink").href, "https://github.com/iamaritrasaha/ryvo/releases/tag/v1.0.2");
  assert.equal($("updErrRaw").textContent, "Last reported status: Error 99");
  assert.equal($("updErrHint").textContent, "", "unknown error code must not guess a hint");

  // Confirm gate: Install button reveals confirm box.
  assert.ok(!$("updConfirmRow").classList.contains("show"));
  $("updInstallBtn").click();
  assert.ok($("updConfirmRow").classList.contains("show"));
});

async function runAsyncTests() {
  // null progress sensor must NOT coerce to 0%
  {
    const h = makeDomHarness({
      apiFetch: async (url) => {
        if (url.includes("Progress")) return { json: async () => ({ value: null }) };
        return { json: async () => ({ value: "" }) };
      },
    });
    const aux = await h.ctx.updReadAux();
    assert.equal(aux.pct, null, "null progress must stay null");
    passed++;
  }

  // Reconnect confirmation: GitHub OTA confirms new version -> Updated
  {
    let fakeNow = 1000;
    let calls = 0;
    const h = makeDomHarness({
      Date: { now: () => fakeNow },
      sleep: async (ms) => { fakeNow += ms; },
      apiFetch: async (url) => {
        if (url.includes("Firmware%20Update?detail=all")) {
          calls++;
          if (calls === 1) throw new Error("disconnect");
          return { json: async () => ({ state: "UNKNOWN", current_version: "1.0.1", value: "" }) };
        }
        return { json: async () => ({ value: "" }) };
      },
    });
    await h.ctx.updWaitForReconnectAndConfirm({
      mode: "ota",
      targetVer: "1.0.1",
      prevVer: "1.0.0",
      preUptime: 100,
    });
    assert.equal(h.byId.get("updBadge").textContent, "Updated");
    assert.equal(h.byId.get("updCurrentVersion").textContent, "1.0.1");
    passed++;
  }

  // Reconnect confirmation: GitHub OTA comes back on OLD version -> Failed (not Updated!)
  {
    let fakeNow = 1000;
    let calls = 0;
    const h = makeDomHarness({
      Date: { now: () => fakeNow },
      sleep: async (ms) => { fakeNow += ms; },
      apiFetch: async (url) => {
        if (url.includes("Firmware%20Update?detail=all")) {
          calls++;
          if (calls === 1) throw new Error("disconnect");
          return { json: async () => ({ state: "UNKNOWN", current_version: "1.0.0", value: "" }) };
        }
        return { json: async () => ({ value: "" }) };
      },
    });
    await h.ctx.updWaitForReconnectAndConfirm({
      mode: "ota",
      targetVer: "1.0.1",
      prevVer: "1.0.0",
      preUptime: 100,
    });
    assert.equal(h.byId.get("updBadge").textContent, "Failed");
    assert.match(h.byId.get("updErrRaw").textContent, /1\.0\.0.*1\.0\.1/);
    passed++;
  }

  // Manual upload returning HTTP 200 with "Update Failed!" -> Failed
  {
    const h = makeDomHarness({
      xhrBehavior: (xhr) => {
        xhr.status = 200;
        xhr.responseText = "Update Failed!";
        xhr.onload();
      },
    });
    h.byId.get("updFileInput").files = [{ name: "ryvo.bin", size: 102400 }];
    h.ctx.uploadFirmware();
    assert.equal(h.byId.get("updBadge").textContent, "Upload failed");
    assert.match(h.byId.get("updErrRaw").textContent, /Update Failed!/);
    passed++;
  }

  // Manual upload reconnecting on SAME version -> Unconfirmed (never false Updated!)
  {
    let fakeNow = 1000;
    let calls = 0;
    const h = makeDomHarness({
      Date: { now: () => fakeNow },
      sleep: async (ms) => { fakeNow += ms; },
      apiFetch: async (url) => {
        if (url.includes("Firmware%20Update?detail=all")) {
          calls++;
          if (calls === 1) throw new Error("disconnect");
          return { json: async () => ({ state: "UNKNOWN", current_version: "1.0.0", value: "" }) };
        }
        return { json: async () => ({ value: "" }) };
      },
    });
    await h.ctx.updWaitForReconnectAndConfirm({
      mode: "upload",
      targetVer: "",
      prevVer: "1.0.0",
      preUptime: 100,
      uploadDetail: "1.09 MB",
    });
    assert.equal(h.byId.get("updBadge").textContent, "Unconfirmed");
    assert.match(h.byId.get("updHeadline").textContent, /unchanged/);
    passed++;
  }

  console.log(`update_ui: ${passed} checks passed`);
}

await runAsyncTests();
