(() => {
  "use strict";

  const NLU = globalThis.RyvoNLU;
  const Voice = globalThis.RyvoVoice;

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

  function sleep(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
  }

  const prefersDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
  const savedTheme = safeGet("ryvo_theme", "");
  const voice = Voice.create({ defaultRate: 0.98, defaultPitch: 1.02 });

  const state = {
    theme: savedTheme === "dark" || savedTheme === "light" ? savedTheme : (prefersDark ? "dark" : "light"),
    view: "room",
    editing: false,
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
    timers: [],
    timersSyncedAt: 0,
    timerSig: "",
    timersBusy: false,
    allBusy: false,
    juneMemory: NLU.createMemory(),
    conn: "connecting",
    lastSeen: 0,
    gotAnyState: false,
  };

  // Serialize all timer register updates so concurrent taps/commands never interleave
  let timerQueue = Promise.resolve();
  function runTimerOp(fn) {
    const next = timerQueue.then(fn, fn);
    timerQueue = next.catch(() => {});
    return next;
  }

  function disableAllConfirmButtons() {
    document.querySelectorAll(".msg-confirm-row button").forEach((b) => {
      b.disabled = true;
    });
    document.querySelectorAll(".msg-confirm-row").forEach((row) => {
      row.style.opacity = "0.45";
    });
  }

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

  const $ = (id) => document.getElementById(id);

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
    left.append(brand, connPill);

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
        m.appendChild(el("div", "metric-note", noteText));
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
    autoMeta.append(autoTitle, el("div", "auto-desc", "Motion controls light. Temp controls fan. MQ-2 controls nothing."));
    const autoToggle = el("button", "toggle-pill");
    autoToggle.id = "autoToggle";
    autoToggle.type = "button";
    autoToggle.setAttribute("aria-pressed", "false");
    autoToggle.setAttribute("aria-label", "Toggle Auto Mode");
    autoStrip.append(autoMeta, autoToggle);

    // Active ESP32 Timers strip (auto-hidden when none active)
    const timersStrip = el("div", "timers-strip");
    timersStrip.id = "timersStrip";
    const timersHead = el("div", "timers-head");
    timersHead.appendChild(el("span", "plate-title", "Active ESP32 Timers"));
    const cancelAllBtn = el("button", "reset-link", "Cancel all");
    cancelAllBtn.id = "cancelAllTimersBtn";
    cancelAllBtn.type = "button";
    timersHead.appendChild(cancelAllBtn);
    const timersList = el("div", "timers-list");
    timersList.id = "timersList";
    timersStrip.append(timersHead, timersList);

    // Expandable node diagnostics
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

    // 8-channel wall plate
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
    roomPane.append(telemetry, autoStrip, timersStrip, detailsBar, plateWrap);

    // JUNE pane
    const junePane = el("aside", "june-pane hidden-pane");
    junePane.id = "junePane";
    const juneHead = el("div", "june-head");
    const juneMeta = el("div");
    juneMeta.append(el("div", "june-title", "JUNE"), el("div", "june-sub", "Local browser engine · ESP32 timers"));
    const juneHdrActions = el("div", "top-actions");
    const voiceSettingsBtn = el("button", "tool-btn", "Voice");
    voiceSettingsBtn.id = "voiceSettingsBtn";
    voiceSettingsBtn.type = "button";
    voiceSettingsBtn.setAttribute("aria-expanded", "false");
    const muteBtn = el("button", "tool-btn", "Sound ON");
    muteBtn.id = "ttsBtn";
    muteBtn.type = "button";
    juneHdrActions.append(voiceSettingsBtn, muteBtn);
    juneHead.append(juneMeta, juneHdrActions);

    // Voice Settings Drawer
    const voiceDrawer = el("div", "voice-drawer");
    voiceDrawer.id = "voiceDrawer";

    const vSelectRow = el("div", "voice-field");
    vSelectRow.appendChild(el("label", "voice-label", "Phone voice (prefers natural en-IN)"));
    const vSelect = document.createElement("select");
    vSelect.id = "voiceSelect";
    vSelect.className = "voice-select";
    vSelectRow.appendChild(vSelect);

    const vSliders = el("div", "voice-sliders");
    const mkSlider = (label, id, valId, min, max, step) => {
      const box = el("div", "voice-field");
      const lb = el("label", "voice-label");
      const sp = el("span", "", label);
      const vv = el("span", "voice-readout", "1.00");
      vv.id = valId;
      lb.append(sp, vv);
      const inp = document.createElement("input");
      inp.type = "range";
      inp.id = id;
      inp.min = String(min);
      inp.max = String(max);
      inp.step = String(step);
      inp.className = "voice-range";
      box.append(lb, inp);
      return box;
    };
    vSliders.append(
      mkSlider("Speed", "rateSlider", "rateReadout", 0.6, 1.6, 0.02),
      mkSlider("Pitch", "pitchSlider", "pitchReadout", 0.7, 1.4, 0.02)
    );

    const vActions = el("div", "voice-actions");
    const previewBtn = el("button", "btn-solid-accent", "Preview Voice");
    previewBtn.id = "previewVoiceBtn";
    previewBtn.type = "button";
    const stopSpeechBtn = el("button", "btn-ghost", "Stop");
    stopSpeechBtn.id = "stopSpeechBtn";
    stopSpeechBtn.type = "button";
    vActions.append(previewBtn, stopSpeechBtn);

    const vNote = el("div", "voice-note", "Voices come from your phone. Saved locally in this browser.");
    vNote.id = "voiceNote";

    voiceDrawer.append(vSelectRow, vSliders, vActions, vNote);

    const chatLog = el("div", "chat-log");
    chatLog.id = "chatLog";

    const chips = el("div", "chips");
    [
      ["Status", "status"],
      ["Time", "what time is it"],
      ["Light On", "turn on the light"],
      ["Fan Off 10m", "fan off in 10 minutes"],
      ["Timers", "active timers"],
      ["Cancel Timers", "cancel all timers"],
      ["All Off", "turn off everything"],
      ["All On", "turn on everything"],
    ].forEach(([label, cmd]) => {
      const b = el("button", "chip", label);
      b.type = "button";
      b.addEventListener("click", () => handleJune(cmd));
      chips.appendChild(b);
    });

    const hint = el("div", "composer-hint", "Use your phone keyboard mic button for voice typing (works over HTTP).");
    hint.id = "micHint";

    const composer = el("div", "composer");
    const micBtn = el("button", "mic-btn hidden", "Mic");
    micBtn.id = "micBtn";
    micBtn.type = "button";
    const chatInput = document.createElement("input");
    chatInput.id = "chatInput";
    chatInput.type = "text";
    chatInput.placeholder = "Type or voice-type a command…";
    chatInput.setAttribute("enterkeyhint", "send");
    chatInput.setAttribute("autocomplete", "off");
    const sendBtn = el("button", "send-btn", "Send");
    sendBtn.id = "chatSend";
    sendBtn.type = "button";
    composer.append(micBtn, chatInput, sendBtn);

    junePane.append(juneHead, voiceDrawer, chatLog, chips, hint, composer);
    workspace.append(roomPane, junePane);

    const footer = el("footer", "foot-meta");
    const footLeft = el("span", "", "ESPHome 2026.6.5 · Offline Local UI");
    footLeft.id = "footLeft";
    footer.append(footLeft, el("span", "", "Relays OFF at boot"));

    shell.append(topbar, errBanner, tabs, workspace, footer);
    mount.appendChild(shell);
  }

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

  function fmtClock(sec) {
    const s = Math.max(0, Math.round(sec));
    const h = Math.floor(s / 3600);
    const m = Math.floor((s % 3600) / 60);
    const r = s % 60;
    if (h > 0) return `${h}h ${m}m ${r}s`;
    if (m > 0) return `${m}m ${String(r).padStart(2, "0")}s`;
    return `${r}s`;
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

  function renderTimers(forceRebuild = false) {
    const strip = $("timersStrip");
    const list = $("timersList");
    const elapsed = state.timersSyncedAt ? Math.floor((Date.now() - state.timersSyncedAt) / 1000) : 0;
    const active = state.timers
      .map((t) => ({ ch: t.ch, act: t.act, rem: Math.max(0, t.rem - elapsed) }))
      .filter((t) => t.ch >= 1 && t.ch <= 8 && t.rem > 0);
    strip.classList.toggle("show", active.length > 0);
    const cancelAllBtn = $("cancelAllTimersBtn");
    cancelAllBtn.style.display = active.length > 1 ? "inline" : "none";
    cancelAllBtn.disabled = state.timersBusy;

    const sig = active.map((t) => `${t.ch}:${t.act}:${state.names[t.ch - 1] || ""}`).join("|") + `:${state.timersBusy}`;
    if (!forceRebuild && sig === state.timerSig && list.children.length === active.length) {
      for (let i = 0; i < active.length; i++) {
        const t = active[i];
        const name = state.names[t.ch - 1] || RELAY_NAMES[t.ch - 1];
        const actWord = t.act === 1 ? "ON" : "OFF";
        const span = list.children[i].querySelector(".timer-text");
        if (span) span.textContent = `${name} ${actWord} in ${fmtClock(t.rem)}`;
      }
      return;
    }

    state.timerSig = sig;
    list.textContent = "";
    for (const t of active) {
      const row = el("div", "timer-row");
      const name = state.names[t.ch - 1] || RELAY_NAMES[t.ch - 1];
      const actWord = t.act === 1 ? "ON" : "OFF";
      const txt = el("span", "timer-text", `${name} ${actWord} in ${fmtClock(t.rem)}`);
      const btn = el("button", "timer-cancel-btn", state.timersBusy ? "…" : "Cancel");
      btn.type = "button";
      btn.disabled = state.timersBusy;
      btn.addEventListener("click", async () => {
        const res = await cancelTimerCmd(t.ch);
        if (!res.ok) showError(res.error);
      });
      row.append(txt, btn);
      list.appendChild(row);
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
          renderTimers();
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
          throw new Error("Login required. Refresh the page to sign in again.");
        }
        throw new Error(`Node returned HTTP ${res.status}.`);
      }
      return res;
    } catch (err) {
      if (err && err.name === "AbortError") {
        throw new Error("Request timed out. Check Wi-Fi connection to the node.");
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

  async function setNumberRaw(entityName, value) {
    return apiFetch(`/number/${encodeURIComponent(entityName)}/set?value=${encodeURIComponent(value)}`, {
      method: "POST",
      body: "",
    });
  }

  function setTimerCmd(target, action, seconds) {
    return runTimerOp(async () => {
      state.timersBusy = true;
      renderTimers(true);
      try {
        await setNumberRaw("Timer Target", target);
        await setNumberRaw("Timer Action", action);
        await setNumberRaw("Timer Seconds", seconds);
        await sleep(45);
        await apiFetch("/button/Timer%20Apply/press", { method: "POST", body: "" });
        clearError();
        return { ok: true };
      } catch (err) {
        const message = `Could not set timer: ${err.message}`;
        showError(message);
        return { ok: false, error: message };
      } finally {
        state.timersBusy = false;
        renderTimers(true);
      }
    });
  }

  function cancelTimerCmd(target) {
    return runTimerOp(async () => {
      state.timersBusy = true;
      renderTimers(true);
      try {
        await setNumberRaw("Timer Target", target);
        await setNumberRaw("Timer Seconds", 0);
        await sleep(45);
        await apiFetch("/button/Timer%20Apply/press", { method: "POST", body: "" });
        clearError();
        return { ok: true };
      } catch (err) {
        const message = `Could not cancel timer: ${err.message}`;
        showError(message);
        return { ok: false, error: message };
      } finally {
        state.timersBusy = false;
        renderTimers(true);
      }
    });
  }

  function cancelAllTimersCmd() {
    return runTimerOp(async () => {
      state.timersBusy = true;
      renderTimers(true);
      try {
        await apiFetch("/button/Timer%20Cancel%20All/press", { method: "POST", body: "" });
        clearError();
        return { ok: true };
      } catch (err) {
        const message = `Could not cancel timers: ${err.message}`;
        showError(message);
        return { ok: false, error: message };
      } finally {
        state.timersBusy = false;
        renderTimers(true);
      }
    });
  }

  function setMasterBusy(busy) {
    state.allBusy = busy;
    $("allOffBtn").disabled = busy;
    $("allOnBtn").disabled = busy;
    $("allOnYes").disabled = busy;
  }

  async function toggleRelay(i) {
    if (state.busy[i]) return;
    state.busy[i] = true;
    renderPlate();
    const action = state.relays[i] === true ? "turn_off" : "turn_on";
    const res = await switchCmd(RELAY_NAMES[i], action, state.names[i]);
    if (res.ok) {
      state.relays[i] = action === "turn_on";
      state.juneMemory.lastRelays = [i];
      state.juneMemory.lastAction = action;
    }
    state.busy[i] = false;
    renderPlate();
  }

  async function setAllRelays(turnOn, fromRoomPlate = false) {
    if (state.allBusy) return { ok: false, failed: [], message: "Another all-switch command is already running." };
    setMasterBusy(true);
    const action = turnOn ? "turn_on" : "turn_off";
    const succeeded = [];
    const failed = [];
    let abortMsg = "";
    try {
      for (let i = 0; i < 8; i++) {
        state.busy[i] = true;
        renderPlate();
        const res = await switchCmd(RELAY_NAMES[i], action, state.names[i]);
        state.busy[i] = false;
        if (res.ok) {
          state.relays[i] = turnOn;
          succeeded.push(state.names[i]);
        } else {
          failed.push(state.names[i]);
          // Fail fast on unreachable/timeout/401 instead of stalling 40s
          if (/timed out|Network error|Login required/i.test(res.error || "")) {
            abortMsg = res.error;
            for (let j = i + 1; j < 8; j++) failed.push(state.names[j]);
            break;
          }
        }
      }
      if (fromRoomPlate && succeeded.length > 0 && failed.length === 0) {
        state.juneMemory.lastRelays = [0, 1, 2, 3, 4, 5, 6, 7];
        state.juneMemory.lastAction = turnOn ? "all_on" : "all_off";
      }
    } finally {
      setMasterBusy(false);
      renderPlate();
    }
    if (failed.length) {
      const msg = abortMsg
        ? (succeeded.length
            ? `Turned ${turnOn ? "on" : "off"} ${succeeded.join(", ")}, then stopped. ${abortMsg}`
            : abortMsg)
        : `Turned ${turnOn ? "on" : "off"} ${succeeded.length} switches. Failed: ${failed.join(", ")}.`;
      showError(msg);
      return { ok: false, succeeded, failed, message: msg };
    }
    return { ok: true, succeeded, failed: [] };
  }

  async function adjustNumber(entityName, current, delta, minV, maxV) {
    const base = isValidNum(current) ? current : (entityName === "Fan Temp Threshold" ? 28.0 : 60);
    const next = Math.min(maxV, Math.max(minV, Math.round((base + delta) * 10) / 10));
    try {
      await setNumberRaw(entityName, next);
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
    const id = msg.name_id || msg.id || "";
    const val = msg.value;
    const rawState = msg.state;
    const num = typeof val === "number" ? val : parseFloat(rawState);

    if (id.startsWith("switch/Relay ")) {
      const idx = parseInt(id.slice("switch/Relay ".length), 10) - 1;
      if (idx >= 0 && idx < 8) {
        state.relays[idx] = Boolean(val);
        // Never wipe focus mid-rename; plate re-renders when user clicks Done
        if (!state.editing) renderPlate();
        return;
      }
    }
    if (id === "text_sensor/Active Timers") {
      try {
        const parsed = JSON.parse(typeof rawState === "string" && rawState ? rawState : (val || "[]"));
        if (Array.isArray(parsed)) {
          state.timers = parsed.filter(
            (t) => t && typeof t === "object" && Number.isFinite(t.ch) && Number.isFinite(t.act) && Number.isFinite(t.rem)
          );
          state.timersSyncedAt = Date.now();
          renderTimers(true);
        }
      } catch {}
      return;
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
      setInterval(sequentialFallbackRefresh, 10000);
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
      ["text_sensor", "Active Timers"],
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

  // Voice UI
  function updateMuteBtn() {
    const muted = voice.getPrefs().muted;
    $("ttsBtn").textContent = muted ? "Muted" : "Sound ON";
    $("ttsBtn").classList.toggle("active", !muted);
  }

  function populateVoices() {
    const sel = $("voiceSelect");
    const note = $("voiceNote");
    if (!voice.isSupported()) {
      sel.disabled = true;
      $("previewVoiceBtn").disabled = true;
      note.textContent = "Speech playback is not supported in this browser.";
      return;
    }
    const list = voice.getVoices();
    const selected = voice.getSelectedVoice();
    sel.textContent = "";
    if (!list.length) {
      const opt = document.createElement("option");
      opt.value = "";
      opt.textContent = "Loading phone voices…";
      sel.appendChild(opt);
      note.textContent = "Waiting for your browser to list installed voices.";
      return;
    }
    sel.disabled = false;
    $("previewVoiceBtn").disabled = false;
    for (const v of list) {
      const opt = document.createElement("option");
      opt.value = v.voiceURI;
      const tags = [];
      if (v.isEnIn) tags.push("en-IN");
      else if (v.lang) tags.push(v.lang);
      if (v.isNatural) tags.push("Natural");
      opt.textContent = `${v.name} (${tags.join(" · ")})`;
      if (selected && v.voiceURI === selected.voiceURI) opt.selected = true;
      sel.appendChild(opt);
    }
    note.textContent = selected && selected.isEnIn
      ? `Using Indian English voice: ${selected.name}. Saved on this phone.`
      : "No en-IN voice found yet. Pick any voice above; saved on this phone.";
  }

  function syncVoiceControls() {
    const prefs = voice.getPrefs();
    $("rateSlider").value = String(prefs.rate);
    $("rateReadout").textContent = prefs.rate.toFixed(2) + "×";
    $("pitchSlider").value = String(prefs.pitch);
    $("pitchReadout").textContent = prefs.pitch.toFixed(2);
    updateMuteBtn();
    populateVoices();
  }

  // JUNE Dialogue
  function addMsg(role, text, confirmLabel = "") {
    const box = el("div", "msg " + role);
    box.appendChild(el("div", "", text));
    if (confirmLabel) {
      const row = el("div", "msg-confirm-row");
      const y = el("button", "btn-solid-accent", confirmLabel);
      const n = el("button", "btn-ghost", "Cancel");
      y.type = "button";
      n.type = "button";
      const disable = () => { y.disabled = true; n.disabled = true; row.style.opacity = "0.45"; };
      y.addEventListener("click", () => {
        disable();
        handleJune("yes", true);
      });
      n.addEventListener("click", () => {
        disable();
        handleJune("cancel", true);
      });
      row.append(y, n);
      box.appendChild(row);
    }
    $("chatLog").appendChild(box);
    $("chatLog").scrollTop = $("chatLog").scrollHeight;
    if (role === "bot") voice.speak(text);
  }

  function currentTimers() {
    const elapsed = state.timersSyncedAt ? Math.floor((Date.now() - state.timersSyncedAt) / 1000) : 0;
    return state.timers
      .map((t) => ({ ch: t.ch, act: t.act, rem: Math.max(0, t.rem - elapsed) }))
      .filter((t) => t.ch >= 1 && t.ch <= 8 && t.rem > 0);
  }

  function buildNluCtx() {
    return {
      names: state.names,
      relays: state.relays,
      autoMode: state.autoMode,
      bmeConnected: state.bmeConnected,
      mcpConnected: state.mcpConnected,
      temp: state.temp,
      hum: state.hum,
      press: state.press,
      mq2: state.mq2,
      motion: state.motion,
      rssi: state.rssi,
      timers: currentTimers(),
      memory: state.juneMemory,
      now: new Date(),
    };
  }

  async function executeActions(actions) {
    const succeeded = [];
    const failed = [];
    const okRelays = [];
    for (const a of actions) {
      if (a.type === "switch") {
        state.busy[a.idx] = true;
        if (!state.editing) renderPlate();
        const r = await switchCmd(RELAY_NAMES[a.idx], a.action, state.names[a.idx]);
        if (r.ok) {
          if (a.action === "toggle") {
            if (state.relays[a.idx] === null) {
              try {
                const fr = await apiFetch(`/switch/${encodeURIComponent(RELAY_NAMES[a.idx])}`);
                const fd = await fr.json();
                state.relays[a.idx] = Boolean(fd.value);
              } catch {}
            } else {
              state.relays[a.idx] = !state.relays[a.idx];
            }
          } else {
            state.relays[a.idx] = a.action === "turn_on";
          }
          succeeded.push(state.names[a.idx]);
          okRelays.push(a.idx);
        } else {
          failed.push(r.error);
        }
        state.busy[a.idx] = false;
        if (!state.editing) renderPlate();
      } else if (a.type === "all_switches") {
        const r = await setAllRelays(a.action === "turn_on", false);
        if (r.ok) succeeded.push("all switches");
        else failed.push(r.message);
      } else if (a.type === "auto_mode") {
        const r = await switchCmd("Auto Mode", a.action, "Auto Mode");
        if (r.ok) {
          if (a.action === "toggle") {
            if (state.autoMode === null) {
              try {
                const fr = await apiFetch(`/switch/${encodeURIComponent("Auto Mode")}`);
                const fd = await fr.json();
                state.autoMode = Boolean(fd.value);
              } catch {}
            } else {
              state.autoMode = !state.autoMode;
            }
          } else {
            state.autoMode = a.action === "turn_on";
          }
          succeeded.push("Auto Mode");
          renderTelemetry();
        } else {
          failed.push(r.error);
        }
      } else if (a.type === "timer_set") {
        const r = await setTimerCmd(a.target, a.action, a.seconds);
        if (r.ok) succeeded.push("timer");
        else failed.push(r.error);
      } else if (a.type === "timer_cancel") {
        const r = await cancelTimerCmd(a.target);
        if (r.ok) succeeded.push("timer cancel");
        else failed.push(r.error);
      } else if (a.type === "timer_cancel_all") {
        const r = await cancelAllTimersCmd();
        if (r.ok) succeeded.push("cancel all timers");
        else failed.push(r.error);
      }
    }
    return { succeeded, failed, okRelays };
  }

  async function handleJune(raw, fromConfirmBtn = false) {
    const msg = String(raw || "").trim().slice(0, 320);
    if (!msg) return;
    // Always stop ongoing speech and disable any prior confirmation buttons
    voice.stop();
    disableAllConfirmButtons();
    if (!fromConfirmBtn) addMsg("user", msg);

    const prevMemory = state.juneMemory;
    const out = NLU.process(msg, buildNluCtx());

    if (out.actions && out.actions.length > 0) {
      const { succeeded, failed, okRelays } = await executeActions(out.actions);
      if (failed.length > 0) {
        if (succeeded.length > 0) {
          state.juneMemory = {
            ...out.memory,
            lastRelays: okRelays.length ? okRelays : prevMemory.lastRelays,
          };
          addMsg("bot", `Done for ${succeeded.join(", ")}. Something else failed. ${failed[0]}`);
        } else {
          // Preserve prior context memory if nothing actually succeeded
          state.juneMemory = { ...prevMemory, pendingConfirm: null };
          addMsg("bot", `Nothing changed. ${failed[0]}`);
        }
        return;
      }
    }
    state.juneMemory = out.memory;
    addMsg("bot", out.reply, out.needsConfirmation ? (out.confirmLabel || "Confirm All On") : "");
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
    rec.onstart = () => { voice.stop(); listening = true; micBtn.classList.add("listening"); micBtn.textContent = "Stop"; };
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
      else {
        try {
          rec.start();
        } catch {}
      }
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
      renderTimers();
    });
    $("autoToggle").addEventListener("click", async () => {
      const action = state.autoMode === true ? "turn_off" : "turn_on";
      const res = await switchCmd("Auto Mode", action, "Auto Mode");
      if (res.ok) {
        state.autoMode = action === "turn_on";
        renderTelemetry();
      }
    });
    $("cancelAllTimersBtn").addEventListener("click", async () => {
      const res = await cancelAllTimersCmd();
      if (!res.ok) showError(res.error);
    });
    $("detailsToggle").addEventListener("click", () => {
      const open = $("detailsBody").classList.toggle("open");
      $("detailsArrow").textContent = open ? "−" : "+";
    });
    $("allOffBtn").addEventListener("click", () => {
      $("allOnConfirm").classList.remove("show");
      setAllRelays(false, true);
    });
    $("allOnBtn").addEventListener("click", () => $("allOnConfirm").classList.add("show"));
    $("allOnCancel").addEventListener("click", () => $("allOnConfirm").classList.remove("show"));
    $("allOnYes").addEventListener("click", () => {
      $("allOnConfirm").classList.remove("show");
      setAllRelays(true, true);
    });
    $("errClose").addEventListener("click", clearError);
    $("authBtn").addEventListener("click", () => {
      setView("june");
      addMsg("bot", "Login is enforced on the ESP32 using HTTP Basic Auth for the page, scripts, live events, timers, and all switch commands.");
    });

    // Voice controls
    $("voiceSettingsBtn").addEventListener("click", () => {
      const open = $("voiceDrawer").classList.toggle("open");
      $("voiceSettingsBtn").classList.toggle("active", open);
      $("voiceSettingsBtn").setAttribute("aria-expanded", String(open));
      if (open) populateVoices();
    });
    $("ttsBtn").addEventListener("click", () => {
      const nextMuted = !voice.getPrefs().muted;
      voice.setPrefs({ muted: nextMuted });
      updateMuteBtn();
    });
    $("voiceSelect").addEventListener("change", () => {
      voice.setPrefs({ voiceURI: $("voiceSelect").value });
      populateVoices();
    });
    $("rateSlider").addEventListener("input", () => {
      const r = Number($("rateSlider").value);
      $("rateReadout").textContent = r.toFixed(2) + "×";
      voice.setPrefs({ rate: r });
    });
    $("pitchSlider").addEventListener("input", () => {
      const p = Number($("pitchSlider").value);
      $("pitchReadout").textContent = p.toFixed(2);
      voice.setPrefs({ pitch: p });
    });
    $("previewVoiceBtn").addEventListener("click", () => voice.preview());
    $("stopSpeechBtn").addEventListener("click", () => voice.stop());

    voice.onVoicesChange(populateVoices);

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
    syncVoiceControls();
    renderTelemetry();
    renderPlate();
    renderTimers();
    wireEvents();
    setupMic();
    addMsg("bot", "Hi, I'm June. I run right here from your ESP32 with no PC needed. Ask me to switch things, set a timer, or check the time.");
    startSSE();

    setTimeout(() => {
      if (!state.gotAnyState) sequentialFallbackRefresh();
    }, 4000);

    // Smooth 1s countdown display for active ESP32 timers (synced every 5s via SSE)
    setInterval(() => {
      if (state.timers.length > 0) renderTimers();
    }, 1000);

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
