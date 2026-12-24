(() => {
  "use strict";

  const DEFAULT_NAMES = [
    "Light",
    "Fan",
    "Spare 3",
    "Spare 4",
    "Spare 5",
    "Spare 6",
    "Spare 7",
    "Spare 8",
  ];
  const RELAY_NAMES = [
    "Relay 1",
    "Relay 2",
    "Relay 3",
    "Relay 4",
    "Relay 5",
    "Relay 6",
    "Relay 7",
    "Relay 8",
  ];
  const NUM_WORDS = {
    one: 1, first: 1, "1st": 1,
    two: 2, second: 2, "2nd": 2,
    three: 3, third: 3, "3rd": 3,
    four: 4, fourth: 4, "4th": 4,
    five: 5, fifth: 5, "5th": 5,
    six: 6, sixth: 6, "6th": 6,
    seven: 7, seventh: 7, "7th": 7,
    eight: 8, eighth: 8, "8th": 8,
  };
  const CONFIRM_TTL_MS = 60000;
  const CMD_TIMEOUT_MS = 5000;

  function safeGet(key, fallback) {
    try {
      const v = localStorage.getItem(key);
      return v === null ? fallback : v;
    } catch {
      return fallback;
    }
  }

  function safeSet(key, val) {
    try {
      localStorage.setItem(key, val);
    } catch {}
  }

  function loadNames() {
    try {
      const raw = safeGet("ryvo_names", "");
      if (raw) {
        const arr = JSON.parse(raw);
        if (Array.isArray(arr) && arr.length === 8) {
          return arr.map((s, i) => String(s || "").trim().slice(0, 22) || DEFAULT_NAMES[i]);
        }
      }
    } catch {}
    return [...DEFAULT_NAMES];
  }

  function saveNames() {
    safeSet("ryvo_names", JSON.stringify(state.names));
  }

  function ensureHeadTags() {
    document.title = "Ryvo · Room 1";
    if (!document.querySelector('meta[name="viewport"]')) {
      const vp = document.createElement("meta");
      vp.name = "viewport";
      vp.content = "width=device-width,initial-scale=1,viewport-fit=cover";
      document.head.appendChild(vp);
    }
    if (!document.querySelector('meta[name="theme-color"]')) {
      const tc = document.createElement("meta");
      tc.name = "theme-color";
      tc.id = "ryvo-theme-color";
      document.head.appendChild(tc);
    }
  }

  const prefersDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
  const savedTheme = safeGet("ryvo_theme", "");

  const state = {
    theme: savedTheme === "dark" || savedTheme === "light" ? savedTheme : (prefersDark ? "dark" : "light"),
    view: "room",
    editing: false,
    tts: safeGet("ryvo_tts", "1") !== "0",
    relays: Array(8).fill(null),
    busy: Array(8).fill(false),
    names: loadNames(),
    autoMode: null,
    bmeConnected: null,
    mcpConnected: null,
    temp: null,
    hum: null,
    press: null,
    mq2: null,
    motion: null,
    rssi: null,
    fanThresh: null,
    motionTimeout: null,
    uptime: null,
    conn: "connecting",
    lastSeen: 0,
    gotAnyState: false,
    pendingConfirmAt: 0,
  };

  function el(tag, cls, text) {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function svgEl(pathMarkup) {
    const s = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    s.setAttribute("viewBox", "0 0 24 24");
    s.setAttribute("fill", "none");
    s.setAttribute("stroke", "currentColor");
    s.innerHTML = pathMarkup;
    return s;
  }

  function buildUI() {
    ensureHeadTags();
    const mount = document.querySelector("esp-app") || document.body;
    mount.textContent = "";

    const shell = el("div", "app-shell");

    // Top bar
    const topbar = el("header", "topbar");
    const left = el("div");
    const brand = el("div", "brand");
    brand.appendChild(el("span", "wordmark", "RYVO"));
    const roomTag = el("span", "room-tag", "Room 1");
    roomTag.id = "roomTag";
    brand.appendChild(roomTag);
    const connPill = el("div", "conn-pill warn");
    connPill.id = "connPill";
    connPill.appendChild(el("span", "conn-dot"));
    const connText = el("span", "", "Connecting…");
    connText.id = "connText";
    connPill.appendChild(connText);
    left.appendChild(brand);
    left.appendChild(connPill);

    const actions = el("div", "top-actions");
    const renameBtn = el("button", "tool-btn", "Rename");
    renameBtn.id = "editNamesBtn";
    renameBtn.type = "button";
    const themeBtn = el("button", "tool-btn");
    themeBtn.id = "themeBtn";
    themeBtn.type = "button";
    themeBtn.title = "Toggle light/dark mode";
    themeBtn.setAttribute("aria-label", "Toggle light or dark mode");
    const authBtn = el("button", "tool-btn");
    authBtn.id = "authBtn";
    authBtn.type = "button";
    authBtn.title = "Protected by HTTP Basic Auth";
    authBtn.setAttribute("aria-label", "Authentication status");
    authBtn.appendChild(svgEl('<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>'));
    actions.append(renameBtn, themeBtn, authBtn);
    topbar.append(left, actions);

    // Error banner
    const errBanner = el("div", "err-banner");
    errBanner.id = "errBanner";
    errBanner.setAttribute("role", "alert");
    const errInner = el("div");
    errInner.appendChild(el("span", "err-title", "Command failed"));
    const errText = el("span");
    errText.id = "errText";
    errInner.appendChild(errText);
    const errClose = el("button", "err-close", "Dismiss");
    errClose.id = "errClose";
    errClose.type = "button";
    errBanner.append(errInner, errClose);

    // Mobile tabs
    const tabs = el("nav", "view-tabs");
    tabs.setAttribute("aria-label", "Views");
    const tabRoom = el("button", "view-tab active", "Room Plate");
    tabRoom.id = "tabRoom";
    tabRoom.type = "button";
    const tabJune = el("button", "view-tab", "JUNE Chat");
    tabJune.id = "tabJune";
    tabJune.type = "button";
    tabs.append(tabRoom, tabJune);

    // Workspace
    const workspace = el("div", "workspace");

    // Room pane
    const roomPane = el("section", "room-pane");
    roomPane.id = "roomPane";

    const telemetry = el("div", "telemetry");
    const mkMetric = (label, src, id, noteText) => {
      const m = el("div", "metric");
      const lb = el("div", "metric-label");
      lb.append(el("span", "", label), el("span", "", src));
      const val = el("div", "metric-val missing", "—");
      val.id = id;
      m.append(lb, val);
      if (noteText !== undefined) {
        const nt = el("div", "metric-note", noteText);
        nt.id = id + "Note";
        m.appendChild(nt);
      }
      return m;
    };
    telemetry.append(
      mkMetric("Temp", "BME280", "mTemp"),
      mkMetric("Humidity", "BME280", "mHum"),
      mkMetric("Motion", "GPIO27", "mMotion"),
      mkMetric("Gas Voltage", "MQ-2", "mGas", "Not a safety alarm")
    );
    const mMotionSub = el("div", "metric-sub", "waiting…");
    mMotionSub.id = "mMotionSub";
    telemetry.children[2].appendChild(mMotionSub);

    const autoStrip = el("div", "auto-strip");
    const autoMeta = el("div", "auto-meta");
    const autoTitle = el("div", "auto-title");
    autoTitle.appendChild(el("span", "", "Auto Mode"));
    const autoStateTag = el("span", "room-tag", "—");
    autoStateTag.id = "autoStateTag";
    autoTitle.appendChild(autoStateTag);
    autoMeta.append(autoTitle, el("div", "auto-desc", "Motion → Light · Temp → Fan · MQ-2 controls nothing"));
    const autoToggle = el("button", "toggle-pill");
    autoToggle.id = "autoToggle";
    autoToggle.type = "button";
    autoToggle.setAttribute("aria-pressed", "false");
    autoToggle.setAttribute("aria-label", "Toggle Auto Mode");
    autoStrip.append(autoMeta, autoToggle);

    const detailsBar = el("div", "details-bar");
    const detailsToggle = el("button", "details-toggle");
    detailsToggle.id = "detailsToggle";
    detailsToggle.type = "button";
    detailsToggle.appendChild(el("span", "", "Node Details & Diagnostics"));
    const detailsArrow = el("span", "", "+");
    detailsArrow.id = "detailsArrow";
    detailsToggle.appendChild(detailsArrow);

    const detailsBody = el("div", "details-body");
    detailsBody.id = "detailsBody";
    const mkDetail = (label, id) => {
      const box = el("div", "detail-kv");
      box.appendChild(el("span", "", label));
      const strong = el("strong", "", "—");
      strong.id = id;
      box.appendChild(strong);
      return box;
    };
    const mkStepper = (label, id, onDelta) => {
      const box = el("div", "detail-kv");
      box.appendChild(el("span", "", label));
      const row = el("div", "stepper");
      const minus = el("button", "step-btn", "−");
      minus.type = "button";
      const val = el("strong", "", "—");
      val.id = id;
      const plus = el("button", "step-btn", "+");
      plus.type = "button";
      minus.addEventListener("click", () => onDelta(-1));
      plus.addEventListener("click", () => onDelta(1));
      row.append(minus, val, plus);
      box.appendChild(row);
      return box;
    };
    detailsBody.append(
      mkDetail("Pressure", "dPress"),
      mkDetail("Wi-Fi Signal", "dWifi"),
      mkDetail("BME280 Sensor", "dBme"),
      mkDetail("MCP23017 Wall Switches", "dMcp"),
      mkStepper("Fan Temp Threshold", "dFanThresh", (d) => adjustNumber("Fan Temp Threshold", state.fanThresh, d * 0.5, 18, 40)),
      mkStepper("Motion Light Timeout", "dMotTimeout", (d) => adjustNumber("Motion Light Timeout", state.motionTimeout, d * 10, 10, 600))
    );
    detailsBar.append(detailsToggle, detailsBody);

    const plateWrap = el("div", "plate-wrap");
    const plateHead = el("div", "plate-head");
    plateHead.appendChild(el("span", "plate-title", "8-Channel Switch Plate"));
    const activeCount = el("span", "plate-count", "0 / 8 ON");
    activeCount.id = "activeCount";
    plateHead.appendChild(activeCount);

    const editHint = el("div", "edit-hint");
    editHint.id = "editHint";
    editHint.appendChild(el("span", "", "Tap any name to rename · saved on this phone"));
    const resetNamesBtn = el("button", "reset-link", "Reset defaults");
    resetNamesBtn.id = "resetNamesBtn";
    resetNamesBtn.type = "button";
    editHint.appendChild(resetNamesBtn);

    const switchPlate = el("div", "switch-plate");
    switchPlate.id = "switchPlate";

    const confirmSheet = el("div", "confirm-sheet");
    confirmSheet.id = "allOnConfirm";
    confirmSheet.appendChild(el("div", "confirm-copy", "Turn on all 8 switches? Make sure connected loads are safe before confirming."));
    const cActions = el("div", "confirm-actions");
    const allOnCancel = el("button", "btn-ghost", "Cancel");
    allOnCancel.id = "allOnCancel";
    allOnCancel.type = "button";
    const allOnYes = el("button", "btn-solid-accent", "Confirm All On");
    allOnYes.id = "allOnYes";
    allOnYes.type = "button";
    cActions.append(allOnCancel, allOnYes);
    confirmSheet.appendChild(cActions);

    const masterRow = el("div", "master-row");
    const allOffBtn = el("button", "master-btn master-off", "All Off");
    allOffBtn.id = "allOffBtn";
    allOffBtn.type = "button";
    const allOnBtn = el("button", "master-btn master-on", "All On");
    allOnBtn.id = "allOnBtn";
    allOnBtn.type = "button";
    masterRow.append(allOffBtn, allOnBtn);

    plateWrap.append(plateHead, editHint, switchPlate, confirmSheet, masterRow);
    roomPane.append(telemetry, autoStrip, detailsBar, plateWrap);

    // JUNE pane
    const junePane = el("aside", "june-pane hidden-pane");
    junePane.id = "junePane";
    const juneHead = el("div", "june-head");
    const juneMeta = el("div");
    juneMeta.append(el("div", "june-title", "JUNE"), el("div", "june-sub", "Local browser engine · No PC needed"));
    const ttsBtn = el("button", "tool-btn", "Voice: ON");
    ttsBtn.id = "ttsBtn";
    ttsBtn.type = "button";
    juneHead.append(juneMeta, ttsBtn);

    const chatLog = el("div", "chat-log");
    chatLog.id = "chatLog";

    const chips = el("div", "chips");
    [
      ["Status", "status"],
      ["Light On", "turn on the light"],
      ["Light Off", "turn off the light"],
      ["Fan On", "turn on the fan"],
      ["Fan Off", "turn off the fan"],
      ["Auto On", "auto mode on"],
      ["Auto Off", "auto mode off"],
      ["All Off", "turn off everything"],
      ["All On", "turn on everything"],
    ].forEach(([label, cmd]) => {
      const b = el("button", "chip", label);
      b.type = "button";
      b.addEventListener("click", () => handleJune(cmd));
      chips.appendChild(b);
    });

    const hint = el("div", "composer-hint", "Use your phone keyboard mic button for voice typing (works over HTTP, no HTTPS needed).");
    hint.id = "micHint";

    const composer = el("div", "composer");
    const micBtn = el("button", "mic-btn hidden", "Mic");
    micBtn.id = "micBtn";
    micBtn.type = "button";
    const chatInput = el("input");
    chatInput.id = "chatInput";
    chatInput.type = "text";
    chatInput.placeholder = "Type or voice-type a command…";
    chatInput.setAttribute("enterkeyhint", "send");
    chatInput.setAttribute("autocomplete", "off");
    const sendBtn = el("button", "send-btn", "Send");
    sendBtn.id = "chatSend";
    sendBtn.type = "button";
    composer.append(micBtn, chatInput, sendBtn);

    junePane.append(juneHead, chatLog, chips, hint, composer);
    workspace.append(roomPane, junePane);

    const footer = el("footer", "foot-meta");
    const footLeft = el("span", "", "ESPHome 2026.6.5 · Offline Local UI");
    footLeft.id = "footLeft";
    footer.append(footLeft, el("span", "", "Relays OFF at boot"));

    shell.append(topbar, errBanner, tabs, workspace, footer);
    mount.appendChild(shell);
  }

  const $ = (id) => document.getElementById(id);

  function showError(msg) {
    $("errText").textContent = msg;
    $("errBanner").classList.add("show");
  }

  function clearError() {
    $("errBanner").classList.remove("show");
  }

  function setTheme(t) {
    state.theme = t;
    document.documentElement.setAttribute("data-theme", t);
    safeSet("ryvo_theme", t);
    const meta = $("ryvo-theme-color");
    if (meta) meta.content = t === "dark" ? "#10110f" : "#f3f0ea";
    const btn = $("themeBtn");
    btn.textContent = "";
    btn.appendChild(
      svgEl(
        t === "dark"
          ? '<circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M4.9 4.9l1.4 1.4m11.4 11.4 1.4 1.4M2 12h2m16 0h2M4.9 19.1l1.4-1.4m11.4-11.4 1.4-1.4"/>'
          : '<path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8Z"/>'
      )
    );
  }

  function setConn(status, label) {
    state.conn = status;
    const pill = $("connPill");
    pill.className = "conn-pill" + (status === "live" ? "" : status === "offline" ? " offline" : " warn");
    $("connText").textContent = label;
  }

  function fmtUptime(sec) {
    if (sec === null || sec === undefined) return "";
    const h = Math.floor(sec / 3600);
    const m = Math.floor((sec % 3600) / 60);
    return h > 0 ? `Up ${h}h ${m}m` : `Up ${m}m`;
  }

  function isValidNum(v) {
    return typeof v === "number" && Number.isFinite(v);
  }

  function renderTelemetry() {
    const bmeOk = state.bmeConnected === true;
    const bmeUnknown = state.bmeConnected === null;

    if (bmeOk && isValidNum(state.temp)) {
      $("mTemp").textContent = state.temp.toFixed(1) + "°C";
      $("mTemp").className = "metric-val";
    } else {
      $("mTemp").textContent = bmeUnknown ? "connecting…" : "not connected";
      $("mTemp").className = "metric-val missing";
    }

    if (bmeOk && isValidNum(state.hum)) {
      $("mHum").textContent = Math.round(state.hum) + "%";
      $("mHum").className = "metric-val";
    } else {
      $("mHum").textContent = bmeUnknown ? "connecting…" : "not connected";
      $("mHum").className = "metric-val missing";
    }

    if (bmeOk && isValidNum(state.press)) {
      $("dPress").textContent = Math.round(state.press) + " hPa";
      $("dPress").className = "";
    } else {
      $("dPress").textContent = bmeUnknown ? "—" : "not connected";
      $("dPress").className = bmeUnknown ? "" : "missing";
    }

    if (state.motion === true) {
      $("mMotion").textContent = "Motion";
      $("mMotion").className = "metric-val motion-on";
      $("mMotionSub").textContent = "detected";
    } else if (state.motion === false) {
      $("mMotion").textContent = "Clear";
      $("mMotion").className = "metric-val";
      $("mMotionSub").textContent = "idle";
    } else {
      $("mMotion").textContent = "—";
      $("mMotion").className = "metric-val missing";
      $("mMotionSub").textContent = "waiting…";
    }

    if (isValidNum(state.mq2)) {
      $("mGas").textContent = state.mq2.toFixed(2) + " V";
      $("mGas").className = "metric-val";
    } else {
      $("mGas").textContent = state.gotAnyState ? "not connected" : "—";
      $("mGas").className = "metric-val missing";
    }

    $("dBme").textContent = state.bmeConnected === true ? "connected" : (state.bmeConnected === false ? "not connected" : "—");
    $("dBme").className = state.bmeConnected === false ? "missing" : "";
    $("dMcp").textContent = state.mcpConnected === true ? "connected" : (state.mcpConnected === false ? "not connected" : "—");
    $("dMcp").className = state.mcpConnected === false ? "missing" : "";
    $("dWifi").textContent = isValidNum(state.rssi) ? Math.round(state.rssi) + " dBm" : "—";
    $("dFanThresh").textContent = isValidNum(state.fanThresh) ? state.fanThresh.toFixed(1) + " °C" : "—";
    $("dMotTimeout").textContent = isValidNum(state.motionTimeout) ? Math.round(state.motionTimeout) + " s" : "—";

    const autoOn = state.autoMode === true;
    $("autoToggle").setAttribute("aria-pressed", String(autoOn));
    $("autoStateTag").textContent = state.autoMode === null ? "—" : (autoOn ? "ON · Auto" : "OFF · Manual");
    if (state.uptime !== null) {
      $("footLeft").textContent = `ESPHome 2026.6.5 · ${fmtUptime(state.uptime)}`;
    }
  }

  function renderPlate() {
    const plate = $("switchPlate");
    plate.textContent = "";
    const onCount = state.relays.filter((v) => v === true).length;
    $("activeCount").textContent = `${onCount} / 8 ON`;
    $("editHint").classList.toggle("show", state.editing);
    $("editNamesBtn").classList.toggle("active", state.editing);
    $("editNamesBtn").textContent = state.editing ? "Done" : "Rename";

    for (let i = 0; i < 8; i++) {
      const isOn = state.relays[i] === true;
      const isUnknown = state.relays[i] === null;
      const tile = el(state.editing ? "div" : "button", "sw-tile" + (isOn ? " on" : "") + (state.busy[i] ? " busy" : ""));
      if (!state.editing) {
        tile.type = "button";
        tile.disabled = state.busy[i];
        tile.addEventListener("click", () => toggleRelay(i));
      }

      const top = el("div", "sw-top");
      top.append(el("span", "sw-ch", String(i + 1).padStart(2, "0")), el("span", "led"));
      const mid = el("div", "sw-mid");

      if (state.editing) {
        const inp = document.createElement("input");
        inp.className = "sw-rename-input";
        inp.value = state.names[i];
        inp.maxLength = 22;
        inp.setAttribute("aria-label", `Name for switch ${i + 1}`);
        inp.addEventListener("input", () => {
          state.names[i] = inp.value.trim().slice(0, 22) || DEFAULT_NAMES[i];
          saveNames();
        });
        mid.appendChild(inp);
      } else {
        const nm = el("span", "sw-name", state.names[i]);
        const st = el("span", "sw-state", state.busy[i] ? "…" : (isUnknown ? "—" : (isOn ? "ON" : "OFF")));
        mid.append(nm, st);
      }
      tile.append(top, mid);
      plate.appendChild(tile);
    }
  }

  async function apiFetch(path, options = {}) {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), CMD_TIMEOUT_MS);
    try {
      const res = await fetch(path, {
        ...options,
        credentials: "same-origin",
        signal: ctrl.signal,
      });
      if (!res.ok) {
        if (res.status === 401) {
          throw new Error("Login required (HTTP 401). Refresh the page to sign in again.");
        }
        throw new Error(`Node returned HTTP ${res.status}.`);
      }
      return res;
    } catch (err) {
      if (err && err.name === "AbortError") {
        throw new Error("Request timed out — check Wi-Fi connection to the node.");
      }
      throw new Error(err && err.message ? err.message : "Network error reaching node.");
    } finally {
      clearTimeout(timer);
    }
  }

  async function switchCmd(entityName, action, label) {
    const url = `/switch/${encodeURIComponent(entityName)}/${action}`;
    try {
      await apiFetch(url, { method: "POST", body: "" });
      clearError();
      return { ok: true };
    } catch (err) {
      const message = `Could not ${action.replace("_", " ")} ${label}: ${err.message}`;
      showError(message);
      return { ok: false, error: message };
    }
  }

  async function toggleRelay(i) {
    if (state.busy[i]) return;
    state.busy[i] = true;
    renderPlate();
    const action = state.relays[i] === true ? "turn_off" : "turn_on";
    const res = await switchCmd(RELAY_NAMES[i], action, state.names[i]);
    if (res.ok) {
      state.relays[i] = action === "turn_on";
    }
    state.busy[i] = false;
    renderPlate();
  }

  async function setAllRelays(turnOn) {
    const action = turnOn ? "turn_on" : "turn_off";
    const failed = [];
    for (let i = 0; i < 8; i++) {
      state.busy[i] = true;
      renderPlate();
      const res = await switchCmd(RELAY_NAMES[i], action, state.names[i]);
      if (res.ok) state.relays[i] = turnOn;
      else failed.push(state.names[i]);
      state.busy[i] = false;
    }
    renderPlate();
    if (failed.length) {
      const msg = `Failed to turn ${turnOn ? "on" : "off"}: ${failed.join(", ")}.`;
      showError(msg);
      return { ok: false, failed, message: msg };
    }
    return { ok: true, failed: [] };
  }

  async function adjustNumber(entityName, current, delta, minV, maxV) {
    const base = isValidNum(current) ? current : (entityName === "Fan Temp Threshold" ? 28.0 : 60);
    const next = Math.min(maxV, Math.max(minV, Math.round((base + delta) * 10) / 10));
    try {
      await apiFetch(`/number/${encodeURIComponent(entityName)}/set?value=${encodeURIComponent(next)}`, {
        method: "POST",
        body: "",
      });
      if (entityName === "Fan Temp Threshold") state.fanThresh = next;
      if (entityName === "Motion Light Timeout") state.motionTimeout = next;
      clearError();
      renderTelemetry();
    } catch (err) {
      showError(`Could not update ${entityName}: ${err.message}`);
    }
  }

  function applyEntityState(msg) {
    state.gotAnyState = true;
    state.lastSeen = Date.now();
    const id = msg.name_id || "";
    const val = msg.value;
    const rawState = msg.state;
    const num = typeof val === "number" ? val : parseFloat(rawState);

    if (id.startsWith("switch/Relay ")) {
      const idx = parseInt(id.slice("switch/Relay ".length), 10) - 1;
      if (idx >= 0 && idx < 8) {
        state.relays[idx] = Boolean(val);
        renderPlate();
        return;
      }
    }
    if (id === "switch/Auto Mode") {
      state.autoMode = Boolean(val);
    } else if (id === "sensor/Room Temperature") {
      state.temp = Number.isFinite(num) ? num : null;
    } else if (id === "sensor/Room Humidity") {
      state.hum = Number.isFinite(num) ? num : null;
    } else if (id === "sensor/Room Pressure") {
      state.press = Number.isFinite(num) ? num : null;
    } else if (id === "sensor/MQ-2 Voltage") {
      state.mq2 = Number.isFinite(num) ? num : null;
    } else if (id === "sensor/WiFi Signal") {
      state.rssi = Number.isFinite(num) ? num : null;
    } else if (id === "binary_sensor/Motion") {
      state.motion = Boolean(val);
    } else if (id === "binary_sensor/BME280 Connected") {
      state.bmeConnected = Boolean(val);
    } else if (id === "binary_sensor/MCP23017 Connected") {
      state.mcpConnected = Boolean(val);
    } else if (id === "number/Fan Temp Threshold") {
      state.fanThresh = Number.isFinite(num) ? num : null;
    } else if (id === "number/Motion Light Timeout") {
      state.motionTimeout = Number.isFinite(num) ? num : null;
    }
    renderTelemetry();
  }

  function startSSE() {
    if (!("EventSource" in window)) {
      setConn("offline", "No SSE");
      sequentialFallbackRefresh();
      return;
    }
    const es = new EventSource("/events");
    es.addEventListener("ping", (ev) => {
      state.lastSeen = Date.now();
      setConn("live", "Live · SSE");
      try {
        const d = JSON.parse(ev.data);
        if (d.title) $("roomTag").textContent = d.title.replace(/^Ryvo\s+/i, "") || d.title;
        if (typeof d.uptime === "number") state.uptime = d.uptime;
        renderTelemetry();
      } catch {}
    });
    es.addEventListener("state", (ev) => {
      setConn("live", "Live · SSE");
      try {
        applyEntityState(JSON.parse(ev.data));
      } catch {}
    });
    es.onerror = () => {
      setConn("offline", "Reconnecting…");
    };
  }

  async function sequentialFallbackRefresh() {
    const items = [
      ...RELAY_NAMES.map((n) => ["switch", n]),
      ["switch", "Auto Mode"],
      ["binary_sensor", "BME280 Connected"],
      ["binary_sensor", "MCP23017 Connected"],
      ["binary_sensor", "Motion"],
      ["sensor", "Room Temperature"],
      ["sensor", "Room Humidity"],
      ["sensor", "Room Pressure"],
      ["sensor", "MQ-2 Voltage"],
      ["sensor", "WiFi Signal"],
      ["number", "Fan Temp Threshold"],
      ["number", "Motion Light Timeout"],
    ];
    for (const [dom, name] of items) {
      try {
        const r = await apiFetch(`/${dom}/${encodeURIComponent(name)}`);
        const d = await r.json();
        applyEntityState({ ...d, name_id: `${dom}/${name}` });
      } catch {
        setConn("offline", "Offline");
        return;
      }
    }
    setConn("live", "Live · Polled");
  }

  // JUNE In-Browser Rule Engine (matches june.py + custom renamed switches)
  function speak(text) {
    if (!state.tts || !("speechSynthesis" in window)) return;
    try {
      window.speechSynthesis.cancel();
      const u = new SpeechSynthesisUtterance(text);
      u.rate = 1.02;
      window.speechSynthesis.speak(u);
    } catch {}
  }

  function updateTtsBtn() {
    $("ttsBtn").textContent = state.tts ? "Voice: ON" : "Voice: OFF";
    $("ttsBtn").classList.toggle("active", state.tts);
  }

  function addMsg(role, text, withConfirm = false) {
    const box = el("div", "msg " + role);
    box.appendChild(el("div", "", text));
    if (withConfirm) {
      const row = el("div", "msg-confirm-row");
      const y = el("button", "btn-solid-accent", "Confirm All On");
      const n = el("button", "btn-ghost", "Cancel");
      y.type = "button";
      n.type = "button";
      const disable = () => { y.disabled = true; n.disabled = true; row.style.opacity = "0.45"; };
      y.addEventListener("click", async () => {
        disable();
        if (Date.now() > state.pendingConfirmAt) {
          return addMsg("bot", "Confirmation expired. Ask again if you want to turn everything on.");
        }
        state.pendingConfirmAt = 0;
        const r = await setAllRelays(true);
        addMsg("bot", r.ok ? "Turned on all 8 switches." : r.message);
      });
      n.addEventListener("click", () => {
        disable();
        state.pendingConfirmAt = 0;
        addMsg("bot", "Cancelled. Nothing was turned on.");
      });
      row.append(y, n);
      box.appendChild(row);
    }
    $("chatLog").appendChild(box);
    $("chatLog").scrollTop = $("chatLog").scrollHeight;
    if (role === "bot") speak(text);
  }

  function detectAction(t) {
    if (/\b(toggle|flip|switch over)\b/.test(t)) return "toggle";
    const offM = t.match(/\b(turn off|switch off|shut off|shut down|power off|disable|stop|off)\b/);
    const onM = t.match(/\b(turn on|switch on|power on|enable|start|on)\b/);
    if (offM && !onM) return "turn_off";
    if (onM && !offM) return "turn_on";
    if (offM && onM) return offM.index < onM.index ? "turn_off" : "turn_on";
    return null;
  }

  function escapeRe(s) {
    return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  }

  function extractRelayIndexes(t) {
    const found = [];
    const add = (i) => { if (i >= 0 && i < 8 && !found.includes(i)) found.push(i); };

    // Match user-defined friendly names first (longest first) and mask them so
    // a custom name like "Desk Lamp" on Relay 3 doesn't also trigger Relay 1 ("lamp").
    let rem = t;
    const pairs = state.names.map((nm, i) => [nm.toLowerCase().trim(), i]).sort((a, b) => b[0].length - a[0].length);
    for (const [nm, i] of pairs) {
      if (nm.length >= 2) {
        const re = new RegExp(`\\b${escapeRe(nm)}\\b`, "g");
        if (re.test(rem)) {
          add(i);
          rem = rem.replace(re, " ");
        }
      }
    }

    if (/\b(light|lights|lamp|lamps|bulb|bulbs)\b/.test(rem)) add(0);
    if (/\b(fan|fans|ceiling fan)\b/.test(rem)) add(1);

    for (const m of rem.matchAll(/\b(?:relay|relays|switch|switches|channel|channels|socket|sockets)\s+([0-9a-z ,and&]+)/g)) {
      const tokens = m[1].split(/[\s,&]+|\band\b/);
      for (const tok of tokens) {
        if (!tok) continue;
        if (/^[1-8]$/.test(tok)) add(Number(tok) - 1);
        else if (NUM_WORDS[tok]) add(NUM_WORDS[tok] - 1);
        else if (/^(on|off|toggle|flip|please|now|the|my|is|are|status)$/.test(tok)) break;
        else break;
      }
    }
    for (const m of rem.matchAll(/\br([1-8])\b/g)) add(Number(m[1]) - 1);
    for (const m of rem.matchAll(/\b(?:relay|switch|channel|socket)\s+(to|for)\b/g)) {
      add(m[1] === "to" ? 1 : 3);
    }
    return found;
  }

  async function handleJune(raw) {
    const msg = String(raw || "").trim().slice(0, 300);
    if (!msg) return;
    addMsg("user", msg);
    const t = msg.toLowerCase().replace(/[?!.,;:"'`()[\]{}]+/g, " ").replace(/\s+/g, " ").trim();

    const hasPending = state.pendingConfirmAt > Date.now();
    if (hasPending) {
      if (/^(yes|yeah|yep|yup|sure|ok|okay|confirm|confirmed|do it|proceed|go ahead|yes please|turn all on|turn everything on)$/.test(t)) {
        state.pendingConfirmAt = 0;
        const r = await setAllRelays(true);
        return addMsg("bot", r.ok ? "Turned on all 8 switches." : r.message);
      }
      if (/^(no|nope|nah|cancel|stop|abort|never mind|nevermind|dont|don t|no thanks)$/.test(t)) {
        state.pendingConfirmAt = 0;
        return addMsg("bot", "Cancelled. Nothing was turned on.");
      }
      state.pendingConfirmAt = 0;
    }

    const action = detectAction(t);
    const isQuestion = msg.includes("?") || /^(is|are|check|what|which|show|tell)\b/.test(t) || /\b(status|state)\b/.test(t);
    const hasCmdVerb = /\b(turn on|turn off|switch on|switch off|enable|disable|toggle|flip|start|stop|activate|deactivate|kill)\b/.test(t);
    const mentionsAll = /\b(everything|all|all relays|all switches|all channels|all eight|all 8|every relay|every switch|every light)\b/.test(t);

    if ((mentionsAll && action === "turn_on" && !t.includes("auto")) || /\b(turn everything on|everything on|all on)\b/.test(t)) {
      state.pendingConfirmAt = Date.now() + CONFIRM_TTL_MS;
      return addMsg("bot", "Are you sure you want to turn on all 8 switches? Confirm below or say yes.", true);
    }
    if ((mentionsAll && action === "turn_off" && !t.includes("auto")) || /\b(turn everything off|everything off|all off|shut everything down|kill all)\b/.test(t)) {
      const r = await setAllRelays(false);
      return addMsg("bot", r.ok ? "Turned off all 8 switches." : r.message);
    }

    if (/\b(auto mode|auto|automatic mode|automatic)\b/.test(t)) {
      if (isQuestion && !hasCmdVerb) {
        return addMsg("bot", state.autoMode === null ? "Auto mode status is unavailable." : `Auto mode is ${state.autoMode ? "ON" : "OFF"}.`);
      }
      if (action) {
        const res = await switchCmd("Auto Mode", action, "Auto Mode");
        if (!res.ok) return addMsg("bot", res.error);
        if (action === "turn_on") state.autoMode = true;
        else if (action === "turn_off") state.autoMode = false;
        else state.autoMode = !state.autoMode;
        renderTelemetry();
        const word = action === "turn_on" ? "enabled" : (action === "turn_off" ? "disabled" : "toggled");
        return addMsg("bot", `Auto mode ${word}. Motion controls the light and temperature controls the fan. MQ-2 controls nothing.`);
      }
      return addMsg("bot", state.autoMode === null ? "Auto mode status is unavailable." : `Auto mode is ${state.autoMode ? "ON" : "OFF"}.`);
    }
    if (/\bmanual mode\b/.test(t)) {
      const res = await switchCmd("Auto Mode", "turn_off", "Auto Mode");
      if (!res.ok) return addMsg("bot", res.error);
      state.autoMode = false;
      renderTelemetry();
      return addMsg("bot", "Auto mode disabled (manual mode).");
    }

    const rIdx = extractRelayIndexes(t);
    if (rIdx.length && action && !(isQuestion && !hasCmdVerb)) {
      if (action === "turn_on" && rIdx.length === 8) {
        state.pendingConfirmAt = Date.now() + CONFIRM_TTL_MS;
        return addMsg("bot", "Are you sure you want to turn on all 8 switches? Confirm below or say yes.", true);
      }
      const done = [];
      const failed = [];
      for (const i of rIdx) {
        state.busy[i] = true;
        renderPlate();
        const res = await switchCmd(RELAY_NAMES[i], action, state.names[i]);
        if (res.ok) {
          state.relays[i] = action === "toggle" ? !state.relays[i] : action === "turn_on";
          done.push(state.names[i]);
        } else {
          failed.push(state.names[i]);
        }
        state.busy[i] = false;
      }
      renderPlate();
      const verb = action === "toggle" ? "Toggled" : (action === "turn_on" ? "Turned on" : "Turned off");
      if (done.length && !failed.length) return addMsg("bot", `${verb} ${done.join(", ")}.`);
      if (done.length && failed.length) return addMsg("bot", `${verb} ${done.join(", ")}. Failed: ${failed.join(", ")}.`);
      return addMsg("bot", `Could not control ${failed.join(", ")}.`);
    }

    if (/\b(temp|temperature|how hot|how warm|how cold|degrees)\b/.test(t)) {
      return addMsg("bot", state.bmeConnected === true && isValidNum(state.temp) ? `Room temperature is ${state.temp.toFixed(1)}°C.` : "Temperature sensor (BME280) is not connected.");
    }
    if (/\b(humidity|humid|moisture)\b/.test(t)) {
      return addMsg("bot", state.bmeConnected === true && isValidNum(state.hum) ? `Room humidity is ${Math.round(state.hum)}%.` : "Humidity sensor (BME280) is not connected.");
    }
    if (/\b(pressure|barometer|barometric|hpa)\b/.test(t)) {
      return addMsg("bot", state.bmeConnected === true && isValidNum(state.press) ? `Room pressure is ${Math.round(state.press)} hPa.` : "Pressure sensor (BME280) is not connected.");
    }
    if (/\b(mq2|mq 2|gas|smoke|air quality)\b/.test(t)) {
      return addMsg("bot", isValidNum(state.mq2) ? `MQ-2 voltage is ${state.mq2.toFixed(2)} V. Indicator only — not a safety alarm and controls nothing.` : "MQ-2 reading is not connected.");
    }
    if (/\b(motion|movement|pir|anyone|somebody)\b/.test(t)) {
      return addMsg("bot", state.motion === true ? "Motion is currently detected." : (state.motion === false ? "No motion detected." : "Motion state unavailable."));
    }
    if (/\b(diagnostic|diagnostics|health|connected|mcp|bme|sensor|sensors|wifi|rssi|signal)\b/.test(t)) {
      const bme = state.bmeConnected === true ? "connected" : (state.bmeConnected === false ? "not connected" : "unknown");
      const mcp = state.mcpConnected === true ? "connected" : (state.mcpConnected === false ? "not connected" : "unknown");
      const rssi = isValidNum(state.rssi) ? `${Math.round(state.rssi)} dBm` : "unknown";
      return addMsg("bot", `BME280: ${bme}. MCP23017 wall switches: ${mcp}. Wi-Fi signal: ${rssi}.`);
    }
    if (/\b(status|report|state|what s on|whats on|which relays|which switches|overview|check)\b/.test(t) || rIdx.length) {
      const onNames = state.relays.map((v, i) => (v === true ? state.names[i] : null)).filter(Boolean);
      const tStr = state.bmeConnected === true && isValidNum(state.temp) ? `${state.temp.toFixed(1)}°C` : "not connected";
      const hStr = state.bmeConnected === true && isValidNum(state.hum) ? `${Math.round(state.hum)}%` : "not connected";
      const gStr = isValidNum(state.mq2) ? `${state.mq2.toFixed(2)} V` : "not connected";
      return addMsg("bot", `On: ${onNames.length ? onNames.join(", ") : "none"}. Auto: ${state.autoMode === true ? "ON" : "OFF"}. Temp: ${tStr}. Humidity: ${hStr}. MQ-2: ${gStr} (not a safety alarm).`);
    }
    if (/\b(help|commands|what can you do)\b/.test(t)) {
      return addMsg("bot", "Try: 'turn on the light', 'fan off', 'toggle relay 3', renamed switch names, 'all off', 'all on' (asks first), 'auto mode on', 'temp', 'mq2', 'diagnostics', or 'status'.");
    }
    if (/^(hi|hello|hey|hey june|hi june|hello june|good morning|good afternoon|good evening)$/.test(t)) {
      return addMsg("bot", "Hi! I'm JUNE, running right inside your browser from the ESP32. Tell me which switch to control or ask for room status.");
    }
    addMsg("bot", `I didn't understand "${msg}". Try 'turn on the light', 'fan off', 'all off', 'auto mode on', or 'status'.`);
  }

  function setupMic() {
    const SpeechRec = window.SpeechRecognition || window.webkitSpeechRecognition;
    if (!window.isSecureContext || !SpeechRec) return;
    const micBtn = $("micBtn");
    micBtn.classList.remove("hidden");
    $("micHint").textContent = "Tap Mic or use your phone keyboard mic button for voice typing.";
    const rec = new SpeechRec();
    rec.lang = "en-IN";
    rec.interimResults = false;
    rec.maxAlternatives = 1;
    let listening = false;
    rec.onstart = () => { listening = true; micBtn.classList.add("listening"); micBtn.textContent = "Stop"; };
    rec.onend = () => { listening = false; micBtn.classList.remove("listening"); micBtn.textContent = "Mic"; };
    rec.onerror = (ev) => {
      $("micHint").textContent = `Mic unavailable (${ev.error}). Use your phone keyboard mic button.`;
    };
    rec.onresult = (ev) => {
      const tr = ev.results && ev.results[0] && ev.results[0][0] ? ev.results[0][0].transcript : "";
      if (tr) handleJune(tr);
    };
    micBtn.addEventListener("click", () => {
      if (listening) rec.stop();
      else rec.start();
    });
  }

  function wireEvents() {
    $("themeBtn").addEventListener("click", () => setTheme(state.theme === "light" ? "dark" : "light"));
    $("editNamesBtn").addEventListener("click", () => {
      state.editing = !state.editing;
      renderPlate();
    });
    $("resetNamesBtn").addEventListener("click", () => {
      state.names = [...DEFAULT_NAMES];
      saveNames();
      renderPlate();
    });
    $("autoToggle").addEventListener("click", async () => {
      const action = state.autoMode === true ? "turn_off" : "turn_on";
      const res = await switchCmd("Auto Mode", action, "Auto Mode");
      if (res.ok) {
        state.autoMode = action === "turn_on";
        renderTelemetry();
      }
    });
    $("detailsToggle").addEventListener("click", () => {
      const open = $("detailsBody").classList.toggle("open");
      $("detailsArrow").textContent = open ? "−" : "+";
    });
    $("allOffBtn").addEventListener("click", () => {
      $("allOnConfirm").classList.remove("show");
      setAllRelays(false);
    });
    $("allOnBtn").addEventListener("click", () => $("allOnConfirm").classList.add("show"));
    $("allOnCancel").addEventListener("click", () => $("allOnConfirm").classList.remove("show"));
    $("allOnYes").addEventListener("click", () => {
      $("allOnConfirm").classList.remove("show");
      setAllRelays(true);
    });
    $("errClose").addEventListener("click", clearError);
    $("authBtn").addEventListener("click", () => {
      setView("june");
      addMsg("bot", "Login is enforced on the ESP32 via HTTP Basic Auth for the page, CSS/JS assets, live SSE stream, and all switch/number commands.");
    });
    $("ttsBtn").addEventListener("click", () => {
      state.tts = !state.tts;
      safeSet("ryvo_tts", state.tts ? "1" : "0");
      updateTtsBtn();
      if (!state.tts && "speechSynthesis" in window) window.speechSynthesis.cancel();
    });
    $("chatSend").addEventListener("click", () => {
      const v = $("chatInput").value;
      $("chatInput").value = "";
      handleJune(v);
    });
    $("chatInput").addEventListener("keydown", (e) => {
      if (e.key === "Enter") {
        e.preventDefault();
        const v = $("chatInput").value;
        $("chatInput").value = "";
        handleJune(v);
      }
    });

    function setView(v) {
      state.view = v;
      $("tabRoom").classList.toggle("active", v === "room");
      $("tabJune").classList.toggle("active", v === "june");
      $("roomPane").classList.toggle("hidden-pane", v !== "room");
      $("junePane").classList.toggle("hidden-pane", v !== "june");
    }
    $("tabRoom").addEventListener("click", () => setView("room"));
    $("tabJune").addEventListener("click", () => setView("june"));
  }

  function start() {
    buildUI();
    setTheme(state.theme);
    updateTtsBtn();
    renderTelemetry();
    renderPlate();
    wireEvents();
    setupMic();
    addMsg("bot", "Hi, I'm JUNE — running directly in your browser from the ESP32. No PC needed.");
    startSSE();

    // If SSE doesn't deliver initial state within 4s, do a single-socket fallback read
    setTimeout(() => {
      if (!state.gotAnyState) sequentialFallbackRefresh();
    }, 4000);

    // Watchdog: show stale/reconnecting if silent for >30s
    setInterval(() => {
      if (state.lastSeen && Date.now() - state.lastSeen > 30000) {
        setConn("offline", "Connection lost");
      }
    }, 5000);
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", start);
  } else {
    start();
  }
})();
