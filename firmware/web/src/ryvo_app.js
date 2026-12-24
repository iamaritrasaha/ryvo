(() => {
  "use strict";

  const NLU = globalThis.RyvoNLU;
  const Voice = globalThis.RyvoVoice;
  const Gemini = globalThis.RyvoGemini;
  const Lang = globalThis.RyvoLang;
  const Memory = globalThis.RyvoMemory;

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
  const CHAT_KEY = "ryvo_chat_history";
  const MAX_CHAT_HISTORY = 50;

  // Verified localStorage helpers: never swallow write errors silently
  function probeStorage() {
    try {
      const k = "__ryvo_probe__";
      localStorage.setItem(k, "1");
      const ok = localStorage.getItem(k) === "1";
      localStorage.removeItem(k);
      return ok;
    } catch {
      return false;
    }
  }

  function safeGet(key, fallback) {
    try {
      const v = localStorage.getItem(key);
      return v === null ? fallback : v;
    } catch {
      return fallback;
    }
  }

  function saveLocalVerified(key, val) {
    try {
      localStorage.setItem(key, val);
      if (localStorage.getItem(key) !== val) {
        return { ok: false, error: "Browser did not keep this setting." };
      }
      return { ok: true };
    } catch (err) {
      return {
        ok: false,
        error: err && err.name === "QuotaExceededError"
          ? "Browser storage is full."
          : "Browser blocked saving settings.",
      };
    }
  }

  function cleanSwitchName(raw, idx) {
    return String(raw || "").replace(/\|/g, " ").trim().slice(0, 22) || DEFAULT_NAMES[idx];
  }

  function parseNamesStr(raw) {
    if (typeof raw !== "string" || !raw.trim()) return [...DEFAULT_NAMES];
    const parts = raw.split("|");
    return DEFAULT_NAMES.map((def, i) => cleanSwitchName(parts[i] || def, i));
  }

  function namesToStr(arr) {
    return arr.map((s, i) => cleanSwitchName(s, i)).join("|");
  }

  function maskToHidden(mask) {
    const m = Number.isFinite(mask) ? (Math.round(mask) & 255) : 0;
    return Array.from({ length: 8 }, (_, i) => Boolean(m & (1 << i)));
  }

  function hiddenToMask(arr) {
    let m = 0;
    for (let i = 0; i < 8; i++) {
      if (arr[i]) m |= (1 << i);
    }
    return m;
  }

  function loadChatHistory() {
    try {
      const raw = safeGet(CHAT_KEY, "");
      if (!raw) return [];
      const arr = JSON.parse(raw);
      if (!Array.isArray(arr)) return [];
      return arr
        .filter((m) => m && (m.role === "user" || m.role === "bot") && typeof m.text === "string" && m.text.trim())
        .map((m) => ({ role: m.role, text: m.text.slice(0, 600) }))
        .slice(-MAX_CHAT_HISTORY);
    } catch {
      return [];
    }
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

  const storageAvailable = probeStorage();
  const prefersDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
  const savedTheme = safeGet("ryvo_theme", "");
  const voice = Voice.create({ defaultRate: 0.98, defaultPitch: 1.02 });
  const gemini = Gemini.create();
  const memory = Memory.create({ storage: storageAvailable ? window.localStorage : null });

  const state = {
    theme: savedTheme === "dark" || savedTheme === "light" ? savedTheme : (prefersDark ? "dark" : "light"),
    view: "room",
    editing: false,
    relays: Array(8).fill(null),
    busy: Array(8).fill(false),
    names: [...DEFAULT_NAMES],
    hidden: Array(8).fill(false),
    draftNames: [...DEFAULT_NAMES],
    draftHidden: Array(8).fill(false),
    chatHistory: loadChatHistory(),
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
    memories: memory.load(),
    routineSlots: Array(6).fill(""),
    routines: Array(6).fill(null),
    routineRunning: null,
    routineQueued: 0,
    timeSynced: null,
    nodeClock: "",
    routineStateAt: 0,
    routineBusy: false,
    rtEditSlot: -1,
    rtDraft: null,
  };

  // Seed Gemini context from persisted chat history (last 6 plain-text messages)
  gemini.setHistory(
    state.chatHistory.slice(-6).map((m) => ({
      role: m.role === "bot" ? "model" : "user",
      text: m.text,
    }))
  );

  // Serialize timer register writes so concurrent taps/commands never interleave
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

  let toastTimer = null;
  function showToast(msg, kind = "ok") {
    const t = $("ryvoToast");
    if (!t) return;
    t.textContent = msg;
    t.className = "ryvo-toast show " + kind;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      t.className = "ryvo-toast";
    }, kind === "err" ? 3200 : 2000);
  }

  function buildUI() {
    ensureHeadTags();
    const mount = document.querySelector("esp-app") || document.body;
    mount.textContent = "";

    const toast = el("div", "ryvo-toast", "Saved");
    toast.id = "ryvoToast";
    document.body.appendChild(toast);

    const shell = el("div", "app-shell");

    // Top bar (Room Plate unchanged)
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
    const tabJune = el("button", "view-tab", "June");
    tabJune.id = "tabJune";
    tabJune.type = "button";
    tabs.append(tabRoom, tabJune);

    const workspace = el("div", "workspace");

    // Room pane (unchanged layout; hides hidden spares)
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
    editHint.appendChild(el("span", "", "Tap Done to save names on Ryvo (all phones)"));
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

    // SIMPLIFIED JUNE PANE (consumer app feel)
    const junePane = el("aside", "june-pane hidden-pane");
    junePane.id = "junePane";

    const juneHead = el("div", "june-head");
    const juneBrand = el("div", "june-brand");
    juneBrand.appendChild(el("span", "june-title", "June"));
    const juneDot = el("span", "june-dot");
    juneDot.id = "juneDot";
    juneDot.title = "Connecting";
    juneDot.setAttribute("aria-label", "Connection status");
    juneBrand.appendChild(juneDot);

    const settingsBtn = el("button", "gear-btn");
    settingsBtn.id = "openSettingsBtn";
    settingsBtn.type = "button";
    settingsBtn.setAttribute("aria-label", "Settings");
    settingsBtn.appendChild(svgEl(
      '<circle cx="12" cy="12" r="3"/>'
      + '<path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9c0 .7.4 1.3 1 1.5H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1Z"/>'
    ));
    juneHead.append(juneBrand, settingsBtn);

    // Compact active timer bar (shown only when a timer is active)
    const juneTimerBar = el("div", "june-timer-bar");
    juneTimerBar.id = "juneTimerBar";
    const juneTimerText = el("span", "", "");
    juneTimerText.id = "juneTimerText";
    const juneTimerCancel = el("button", "", "Cancel");
    juneTimerCancel.id = "juneTimerCancel";
    juneTimerCancel.type = "button";
    juneTimerBar.append(juneTimerText, juneTimerCancel);

    // Clean chat thread (no chip row, no technical text)
    const chatLog = el("div", "chat-log");
    chatLog.id = "chatLog";

    // Fixed bottom composer
    const composer = el("div", "composer");
    const micBtn = el("button", "mic-btn hidden", "Mic");
    micBtn.id = "micBtn";
    micBtn.type = "button";
    const chatInput = document.createElement("input");
    chatInput.id = "chatInput";
    chatInput.type = "text";
    chatInput.placeholder = "Message June…";
    chatInput.setAttribute("enterkeyhint", "send");
    chatInput.setAttribute("autocomplete", "off");
    const sendBtn = el("button", "send-btn");
    sendBtn.id = "chatSend";
    sendBtn.type = "button";
    sendBtn.setAttribute("aria-label", "Send");
    sendBtn.appendChild(svgEl('<path d="M5 12h14M13 5l7 7-7 7"/>'));
    composer.append(micBtn, chatInput, sendBtn);

    junePane.append(juneHead, juneTimerBar, chatLog, composer);
    workspace.append(roomPane, junePane);

    const footer = el("footer", "foot-meta");
    const footLeft = el("span", "", "ESPHome 2026.6.5 · Offline Local UI");
    footLeft.id = "footLeft";
    footer.append(footLeft, el("span", "", "Relays OFF at boot"));

    shell.append(topbar, errBanner, tabs, workspace, footer);
    mount.appendChild(shell);

    // Unified Settings Sheet (mounted on body)
    const backdrop = el("div", "settings-backdrop");
    backdrop.id = "settingsBackdrop";
    const sheet = el("div", "settings-sheet");
    const sHead = el("div", "settings-head");
    sHead.appendChild(el("span", "settings-title", "Settings"));
    const closeSettingsBtn = el("button", "settings-pill-btn", "Done");
    closeSettingsBtn.id = "closeSettingsBtn";
    closeSettingsBtn.type = "button";
    sHead.appendChild(closeSettingsBtn);

    const sBody = el("div", "settings-body");

    if (!storageAvailable) {
      const warnBox = el("div", "s-badge err", "This browser is blocking saved settings. Switch names still save on Ryvo.");
      sBody.appendChild(warnBox);
    }

    // Switches section (saved on ESP32 NVS)
    const swSec = el("div", "s-sec");
    const swHead = el("div", "s-head");
    swHead.appendChild(el("span", "s-title", "Switches"));
    swHead.appendChild(el("span", "s-badge ok", "Saved on Ryvo"));
    swSec.append(swHead, el("div", "s-sub", "Shared across every phone. Hide unused spares to keep the Room Plate clean."));
    const swEditor = el("div", "s-sw-list");
    swEditor.id = "swEditor";
    const swBtns = el("div", "s-btn-row");
    const saveSwitchesBtn = el("button", "s-btn-primary", "Save switches");
    saveSwitchesBtn.id = "saveSwitchesBtn";
    saveSwitchesBtn.type = "button";
    const resetSwitchesBtn = el("button", "s-btn-secondary", "Reset defaults");
    resetSwitchesBtn.id = "resetSwitchesBtn";
    resetSwitchesBtn.type = "button";
    swBtns.append(saveSwitchesBtn, resetSwitchesBtn);
    swSec.append(swEditor, swBtns);

    // Appearance section
    const themeSec = el("div", "s-sec");
    themeSec.appendChild(el("span", "s-title", "Appearance"));
    const seg = el("div", "s-seg");
    const segLight = el("button", "", "Light");
    segLight.id = "segLight";
    segLight.type = "button";
    const segDark = el("button", "", "Dark");
    segDark.id = "segDark";
    segDark.type = "button";
    seg.append(segLight, segDark);
    themeSec.appendChild(seg);

    // Voice section
    const voiceSec = el("div", "s-sec");
    const voiceRow = el("div", "s-row");
    voiceRow.appendChild(el("span", "s-title", "June voice"));
    const speakToggle = el("button", "s-toggle on");
    speakToggle.id = "speakToggle";
    speakToggle.type = "button";
    speakToggle.setAttribute("aria-label", "Speak replies");
    voiceRow.appendChild(speakToggle);
    const vSelect = document.createElement("select");
    vSelect.id = "voiceSelect";
    vSelect.className = "s-field";
    const vRanges = el("div", "s-range-row");
    const mkRange = (label, id, valId, min, max, step) => {
      const box = el("div");
      const lb = document.createElement("label");
      lb.appendChild(el("span", "", label));
      const vv = el("strong", "", "1.00");
      vv.id = valId;
      lb.appendChild(vv);
      const inp = document.createElement("input");
      inp.type = "range";
      inp.id = id;
      inp.min = String(min);
      inp.max = String(max);
      inp.step = String(step);
      box.append(lb, inp);
      return box;
    };
    vRanges.append(
      mkRange("Speed", "rateSlider", "rateReadout", 0.6, 1.6, 0.02),
      mkRange("Pitch", "pitchSlider", "pitchReadout", 0.7, 1.4, 0.02)
    );
    const vBtnRow = el("div", "s-btn-row");
    const previewBtn = el("button", "s-btn-secondary", "Preview voice");
    previewBtn.id = "previewVoiceBtn";
    previewBtn.type = "button";
    const stopSpeechBtn = el("button", "s-btn-secondary", "Stop");
    stopSpeechBtn.id = "stopSpeechBtn";
    stopSpeechBtn.type = "button";
    vBtnRow.append(previewBtn, stopSpeechBtn);
    const vNote = el("div", "s-sub", "Voices come from your phone.");
    vNote.id = "voiceNote";
    voiceSec.append(voiceRow, vSelect, vRanges, vBtnRow, vNote);

    // AI chat section
    const aiSec = el("div", "s-sec");
    const aiHead = el("div", "s-head");
    aiHead.appendChild(el("span", "s-title", "AI chat"));
    const aiBadge = el("span", "s-badge", "Off");
    aiBadge.id = "aiBadge";
    aiHead.appendChild(aiBadge);
    const aiKeyInput = document.createElement("input");
    aiKeyInput.type = "password";
    aiKeyInput.id = "aiKeyInput";
    aiKeyInput.className = "s-field";
    aiKeyInput.placeholder = "Paste Gemini API key";
    aiKeyInput.setAttribute("autocomplete", "off");
    aiKeyInput.setAttribute("spellcheck", "false");
    const aiModelInput = document.createElement("input");
    aiModelInput.type = "text";
    aiModelInput.id = "aiModelInput";
    aiModelInput.className = "s-field";
    aiModelInput.setAttribute("list", "geminiModels");
    aiModelInput.setAttribute("autocomplete", "off");
    aiModelInput.setAttribute("spellcheck", "false");
    const dl = document.createElement("datalist");
    dl.id = "geminiModels";
    ["gemini-3.1-flash-lite", "gemini-3.5-flash-lite", "gemini-2.5-flash-lite"].forEach((m) => {
      const o = document.createElement("option");
      o.value = m;
      dl.appendChild(o);
    });
    const aiBtns = el("div", "s-btn-row");
    const aiSaveBtn = el("button", "s-btn-primary", "Save key");
    aiSaveBtn.id = "aiSaveBtn";
    aiSaveBtn.type = "button";
    const aiRemoveBtn = el("button", "s-btn-secondary", "Remove");
    aiRemoveBtn.id = "aiRemoveBtn";
    aiRemoveBtn.type = "button";
    aiBtns.append(aiSaveBtn, aiRemoveBtn);
    const aiNote = el(
      "div",
      "s-sub",
      "Saved only in this browser. Calls go straight to Google over HTTPS. Simple commands work offline."
    );
    aiNote.id = "aiNote";
    aiSec.append(aiHead, aiKeyInput, aiModelInput, dl, aiBtns, aiNote);

    // Chat history section
    const histSec = el("div", "s-sec");
    const histRow = el("div", "s-row");
    const histMeta = el("div");
    histMeta.appendChild(el("div", "s-title", "Chat history"));
    const histCount = el("div", "s-sub", "0 of 50 messages saved in this browser");
    histCount.id = "histCount";
    histMeta.appendChild(histCount);
    const clearChatBtn = el("button", "settings-pill-btn", "Clear");
    clearChatBtn.id = "clearChatBtn";
    clearChatBtn.type = "button";
    histRow.append(histMeta, clearChatBtn);
    histSec.appendChild(histRow);

    // Lock / safety note
    const lockSec = el("div", "s-sec");
    const lockRow = el("div", "s-row");
    const lockMeta = el("div");
    lockMeta.append(
      el("div", "s-title", "Protected by login"),
      el("div", "s-sub", "Your login protects this page and all switches. Switches stay off after a restart.")
    );
    lockRow.append(lockMeta, el("span", "s-badge ok", "Locked"));
    lockSec.appendChild(lockRow);

    // Routines section (saved and run on the ESP32)
    const rtSec = el("div", "s-sec");
    const rtHead = el("div", "s-head");
    rtHead.appendChild(el("span", "s-title", "Routines"));
    const rtSyncBadge = el("span", "s-badge", "…");
    rtSyncBadge.id = "rtSyncBadge";
    rtHead.appendChild(rtSyncBadge);
    const rtSub = el("div", "s-sub", "Saved on Ryvo and run there, even with this page closed. Only switches and delays: a routine can never turn everything on. After a restart nothing switches on by itself and missed schedules are skipped.");
    rtSub.id = "rtSub";
    const rtRunLine = el("div", "s-rt-run");
    rtRunLine.id = "rtRunLine";
    const rtRunText = el("span", "");
    rtRunText.id = "rtRunText";
    const rtStopBtn = el("button", "s-btn-secondary", "Stop");
    rtStopBtn.id = "rtStopBtn";
    rtStopBtn.type = "button";
    rtRunLine.append(rtRunText, rtStopBtn);
    const rtList = el("div", "");
    rtList.id = "rtList";
    const rtForm = el("div", "s-rt-form");
    rtForm.id = "rtForm";
    const rtNameInput = document.createElement("input");
    rtNameInput.type = "text";
    rtNameInput.id = "rtNameInput";
    rtNameInput.className = "s-field";
    rtNameInput.placeholder = "Routine name (e.g. good night)";
    rtNameInput.setAttribute("autocomplete", "off");
    rtNameInput.maxLength = 24;
    const rtStepList = el("div", "");
    rtStepList.id = "rtStepList";
    const rtAddStepBtn = el("button", "s-btn s-btn-secondary", "Add step");
    rtAddStepBtn.id = "rtAddStepBtn";
    rtAddStepBtn.type = "button";
    const rtSchedRow = el("div", "s-rt-schedrow");
    const rtSchedToggle = el("button", "s-toggle", "Daily");
    rtSchedToggle.id = "rtSchedToggle";
    rtSchedToggle.type = "button";
    rtSchedToggle.setAttribute("aria-label", "Run daily at a set time");
    const rtTimeInput = document.createElement("input");
    rtTimeInput.type = "time";
    rtTimeInput.id = "rtTimeInput";
    rtTimeInput.className = "s-field s-time";
    const rtDayWrap = el("div", "s-day-wrap");
    rtDayWrap.id = "rtDayWrap";
    ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"].forEach((d, i) => {
      const chip = el("button", "s-day-chip", d);
      chip.type = "button";
      chip.dataset.day = String(i);
      chip.addEventListener("click", () => {
        if (!state.rtDraft) return;
        state.rtDraft.sched.days ^= 1 << i;
        chip.classList.toggle("on", !!(state.rtDraft.sched.days & (1 << i)));
      });
      rtDayWrap.appendChild(chip);
    });
    rtSchedRow.append(rtSchedToggle, rtTimeInput, rtDayWrap);
    const rtFormBtns = el("div", "s-btn-row");
    const rtSaveBtn = el("button", "s-btn-primary", "Save to Ryvo");
    rtSaveBtn.id = "rtSaveBtn";
    rtSaveBtn.type = "button";
    const rtCancelBtn = el("button", "s-btn-secondary", "Cancel");
    rtCancelBtn.id = "rtCancelBtn";
    rtCancelBtn.type = "button";
    rtFormBtns.append(rtSaveBtn, rtCancelBtn);
    rtForm.append(rtNameInput, rtStepList, rtAddStepBtn, rtSchedRow, rtFormBtns);
    const rtBtns = el("div", "s-btn-row");
    const rtNewBtn = el("button", "s-btn-primary", "New routine");
    rtNewBtn.id = "rtNewBtn";
    rtNewBtn.type = "button";
    rtBtns.append(rtNewBtn);
    rtSec.append(rtHead, rtSub, rtRunLine, rtList, rtForm, rtBtns);

    // June's memory section (saved in this browser)
    const memSec = el("div", "s-sec");
    const memHead = el("div", "s-head");
    memHead.appendChild(el("span", "s-title", "June's memory"));
    memHead.appendChild(el("span", "s-badge ok", "This browser"));
    const memSub = el("div", "s-sub", "June only remembers what you ask, and uses it in replies. Say \"remember that…\" or \"forget that\". Never store passwords or keys here.");
    const memList = el("div", "");
    memList.id = "memList";
    const memAddRow = el("div", "s-rt-addrow");
    const memInput = document.createElement("input");
    memInput.type = "text";
    memInput.id = "memInput";
    memInput.className = "s-field";
    memInput.placeholder = "Ask June to remember something";
    memInput.setAttribute("autocomplete", "off");
    const memAddBtn = el("button", "s-btn s-btn-primary", "Remember");
    memAddBtn.id = "memAddBtn";
    memAddBtn.type = "button";
    memAddRow.append(memInput, memAddBtn);
    const memCount = el("div", "s-sub", "0 of 50 saved");
    memCount.id = "memCount";
    memSec.append(memHead, memSub, memList, memAddRow, memCount);

    sBody.append(swSec, themeSec, voiceSec, aiSec, rtSec, memSec, histSec, lockSec);
    sheet.append(sHead, sBody);
    backdrop.appendChild(sheet);
    document.body.appendChild(backdrop);
  }

  function showError(msg) {
    $("errText").textContent = msg;
    $("errBanner").classList.add("show");
  }

  function clearError() {
    $("errBanner").classList.remove("show");
  }

  function setTheme(t, persist = false) {
    state.theme = t;
    document.documentElement.setAttribute("data-theme", t);
    $("segLight").classList.toggle("active", t === "light");
    $("segDark").classList.toggle("active", t === "dark");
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
    if (persist) {
      const r = saveLocalVerified("ryvo_theme", t);
      showToast(r.ok ? "Saved" : `Couldn't save theme: ${r.error}`, r.ok ? "ok" : "err");
    }
  }

  function setConn(status, label) {
    state.conn = status;
    const pill = $("connPill");
    pill.className = "conn-pill" + (status === "live" ? "" : status === "offline" ? " offline" : " warn");
    $("connText").textContent = label;
    const jd = $("juneDot");
    jd.className = "june-dot" + (status === "live" ? " live" : status === "offline" ? " offline" : "");
    jd.title = status === "live" ? "Connected" : (status === "offline" ? "Reconnecting" : "Connecting");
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
    const jBar = $("juneTimerBar");
    const elapsed = state.timersSyncedAt ? Math.floor((Date.now() - state.timersSyncedAt) / 1000) : 0;
    const active = state.timers
      .map((t) => ({ ch: t.ch, act: t.act, rem: Math.max(0, t.rem - elapsed) }))
      .filter((t) => t.ch >= 1 && t.ch <= 8 && t.rem > 0);
    strip.classList.toggle("show", active.length > 0);
    const cancelAllBtn = $("cancelAllTimersBtn");
    cancelAllBtn.style.display = active.length > 1 ? "inline" : "none";
    cancelAllBtn.disabled = state.timersBusy;

    // Compact June timer bar (shows next soonest timer cleanly)
    jBar.classList.toggle("show", active.length > 0);
    if (active.length > 0) {
      const soonest = [...active].sort((a, b) => a.rem - b.rem)[0];
      const nm = state.names[soonest.ch - 1] || RELAY_NAMES[soonest.ch - 1];
      const extra = active.length > 1 ? ` (+${active.length - 1} more)` : "";
      $("juneTimerText").textContent = `${nm} ${soonest.act === 1 ? "on" : "off"} in ${fmtClock(soonest.rem)}${extra}`;
      $("juneTimerCancel").disabled = state.timersBusy;
      $("juneTimerCancel").dataset.ch = String(active.length > 1 ? 9 : soonest.ch);
      $("juneTimerCancel").textContent = active.length > 1 ? "Cancel all" : "Cancel";
    }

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
    let visibleCount = 0;
    let onCount = 0;
    for (let i = 0; i < 8; i++) {
      if (!state.editing && state.hidden[i]) continue;
      visibleCount++;
      if (state.relays[i] === true) onCount++;
    }
    $("activeCount").textContent = `${onCount} / ${visibleCount} ON`;
    $("editHint").classList.toggle("show", state.editing);
    $("editNamesBtn").classList.toggle("active", state.editing);
    $("editNamesBtn").textContent = state.editing ? "Done" : "Rename";

    for (let i = 0; i < 8; i++) {
      if (!state.editing && state.hidden[i]) continue;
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
        inp.value = state.draftNames[i];
        inp.maxLength = 22;
        inp.setAttribute("aria-label", `Name for switch ${i + 1}`);
        inp.addEventListener("input", () => {
          state.draftNames[i] = inp.value;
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

  function renderSwitchEditor() {
    const wrap = $("swEditor");
    wrap.textContent = "";
    for (let i = 0; i < 8; i++) {
      const row = el("div", "s-sw-row");
      row.appendChild(el("span", "s-sw-num", String(i + 1)));
      const inp = document.createElement("input");
      inp.className = "s-field";
      inp.value = state.draftNames[i];
      inp.maxLength = 22;
      inp.setAttribute("aria-label", `Switch ${i + 1} name`);
      inp.addEventListener("input", () => {
        state.draftNames[i] = inp.value;
      });
      const vis = el("button", "s-vis-btn" + (state.draftHidden[i] ? "" : " shown"), state.draftHidden[i] ? "Hidden" : "Shown");
      vis.type = "button";
      vis.addEventListener("click", () => {
        state.draftHidden[i] = !state.draftHidden[i];
        vis.className = "s-vis-btn" + (state.draftHidden[i] ? "" : " shown");
        vis.textContent = state.draftHidden[i] ? "Hidden" : "Shown";
      });
      row.append(inp, vis);
      wrap.appendChild(row);
    }
  }

  // ----- Routines (ESP32) -----
  function routineScheduleText(r) {
    if (!r.time) return "Manual";
    return `${NLU.daysDesc(r.days)} ${NLU.fmt12(r.time)}`;
  }

  function renderRoutines() {
    const list = $("rtList");
    if (!list) return;
    const badge = $("rtSyncBadge");
    if (badge) {
      if (state.timeSynced === true) {
        badge.textContent = state.nodeClock ? `Synced · ${state.nodeClock} IST` : "Time synced";
        badge.className = "s-badge ok";
      } else if (state.timeSynced === false) {
        badge.textContent = "Time not synced";
        badge.className = "s-badge err";
      } else {
        badge.textContent = "…";
        badge.className = "s-badge";
      }
    }
    const sub = $("rtSub");
    if (sub) {
      sub.textContent = state.timeSynced === false
        ? "Warning: Ryvo's clock isn't synced, so daily schedules won't run yet. It syncs on its own over the internet. Routines run on Ryvo with this page closed, can never turn everything on, and after a restart nothing switches on by itself."
        : "Saved on Ryvo and run there, even with this page closed. Only switches and delays: a routine can never turn everything on. After a restart nothing switches on by itself and missed schedules are skipped.";
    }
    const rl = $("rtRunLine");
    if (rl) {
      const run = state.routineRunning;
      const showLine = !!run || state.routineQueued > 0;
      rl.classList.toggle("show", showLine);
      if (run) {
        const nm = (state.routines[run.slot] && state.routines[run.slot].name) || run.name || "Routine";
        $("rtRunText").textContent = `Running "${nm}" — step ${Math.min(run.step + 1, run.of || run.step + 1)} of ${run.of || "?"}${run.wait > 0 ? `, ${fmtClock(run.wait)} left` : ""}${state.routineQueued > 0 ? ` · ${state.routineQueued} queued` : ""}`;
      } else if (showLine) {
        $("rtRunText").textContent = state.routineQueued === 1 ? "1 routine queued" : `${state.routineQueued} routines queued`;
      }
    }
    list.textContent = "";
    for (let i = 0; i < 6; i++) {
      const r = state.routines[i];
      const row = el("div", "s-rt-row");
      if (!r) {
        row.appendChild(el("span", "s-rt-empty", `Slot ${i + 1} · empty`));
        list.appendChild(row);
        continue;
      }
      const meta = el("div", "s-rt-meta");
      meta.appendChild(el("span", "s-rt-name", r.name));
      meta.appendChild(el("span", "s-rt-sched", routineScheduleText(r)));
      meta.appendChild(el("span", "s-rt-steps", NLU.describeSteps(r.steps, state.names)));
      const acts = el("div", "s-rt-actions");
      const runBtn = el("button", "s-btn s-btn-secondary", "Run");
      runBtn.type = "button";
      runBtn.addEventListener("click", async () => { await runRoutineCmd(i); });
      const editBtn = el("button", "s-btn s-btn-secondary", "Edit");
      editBtn.type = "button";
      editBtn.addEventListener("click", () => { openRtEditor(i); });
      const delBtn = el("button", "s-btn-danger", "Delete");
      delBtn.type = "button";
      delBtn.addEventListener("click", async () => {
        if (delBtn.dataset.armed === "1") {
          await deleteRoutineCmd(i);
        } else {
          delBtn.dataset.armed = "1";
          delBtn.textContent = "Confirm?";
          setTimeout(() => { delBtn.dataset.armed = ""; delBtn.textContent = "Delete"; }, 2500);
        }
      });
      acts.append(runBtn, editBtn, delBtn);
      row.append(meta, acts);
      list.appendChild(row);
    }
  }

  async function runRoutineCmd(i) {
    if (state.routineBusy) return;
    state.routineBusy = true;
    try {
      await apiFetch(`/button/Routine%20Run%20${i + 1}/press`, { method: "POST", body: "" });
      clearError();
      showToast("Routine started", "ok");
    } catch (err) {
      showError(`Could not start the routine: ${err.message}`);
    } finally {
      state.routineBusy = false;
    }
  }

  async function deleteRoutineCmd(i) {
    try {
      await setTextRaw(`Routine Slot ${i + 1}`, "");
      state.routineSlots[i] = "";
      state.routines[i] = null;
      renderRoutines();
      showToast("Routine deleted", "ok");
    } catch (err) {
      showError(`Could not delete the routine: ${err.message}`);
    }
  }

  function openRtEditor(slot) {
    const r = slot >= 0 ? state.routines[slot] : null;
    state.rtEditSlot = slot;
    state.rtDraft = {
      name: r ? r.name : "",
      steps: NLU.routineToDraftSteps(r ? r.steps : null),
      sched: r && r.time
        ? { on: true, time: r.time, days: r.days == null ? 127 : r.days }
        : { on: false, time: "22:00", days: 127 },
    };
    renderRtForm();
    $("rtForm").classList.add("open");
    $("rtNameInput").focus();
  }

  function closeRtEditor() {
    $("rtForm").classList.remove("open");
    state.rtEditSlot = -1;
    state.rtDraft = null;
  }

  function renderRtForm() {
    const d = state.rtDraft;
    if (!d) return;
    $("rtNameInput").value = d.name;
    const wrap = $("rtStepList");
    wrap.textContent = "";
    d.steps.forEach((st, idx) => {
      wrap.appendChild(rtStepRow(st, idx));
    });
    $("rtSchedToggle").classList.toggle("on", d.sched.on);
    $("rtSchedToggle").setAttribute("aria-pressed", String(d.sched.on));
    $("rtTimeInput").value = d.sched.time;
    $("rtTimeInput").disabled = !d.sched.on;
    $("rtDayWrap").classList.toggle("dim", !d.sched.on);
    [...$("rtDayWrap").children].forEach((chip) => {
      const i = Number(chip.dataset.day || "0");
      chip.classList.toggle("on", !!(d.sched.days & (1 << i)));
    });
  }

  function rtStepRow(st, idx) {
    const d = state.rtDraft;
    const row = el("div", "s-step-row");
    const kind = document.createElement("select");
    kind.className = "s-field s-step-kind";
    [["switch", "Switch"], ["alloff", "All off"], ["wait", "Wait"]].forEach(([v, t]) => {
      const o = document.createElement("option");
      o.value = v;
      o.textContent = t;
      if (st.kind === v) o.selected = true;
      kind.appendChild(o);
    });
    kind.addEventListener("change", () => {
      const nv = kind.value;
      d.steps[idx] = nv === "wait" ? { kind: "wait", sec: 60 } : nv === "alloff" ? { kind: "alloff" } : { kind: "switch", ch: 1, act: 0 };
      renderRtForm();
    });
    const mid = el("div", "s-step-mid");
    if (st.kind === "switch") {
      const chSel = document.createElement("select");
      chSel.className = "s-field";
      for (let c = 1; c <= 8; c++) {
        const o = document.createElement("option");
        o.value = String(c);
        o.textContent = `${c}. ${state.names[c - 1]}`;
        if (st.ch === c) o.selected = true;
        chSel.appendChild(o);
      }
      chSel.addEventListener("change", () => { st.ch = Number(chSel.value) || 1; });
      const actSel = document.createElement("select");
      actSel.className = "s-field";
      [["1", "On"], ["0", "Off"]].forEach(([v, t]) => {
        const o = document.createElement("option");
        o.value = v;
        o.textContent = t;
        if (String(st.act) === v) o.selected = true;
        actSel.appendChild(o);
      });
      actSel.addEventListener("change", () => { st.act = Number(actSel.value); });
      mid.append(chSel, actSel);
    } else if (st.kind === "wait") {
      const secIn = document.createElement("input");
      secIn.type = "number";
      secIn.className = "s-field s-step-sec";
      secIn.min = "1";
      secIn.max = "86400";
      secIn.value = String(st.sec || 60);
      secIn.setAttribute("aria-label", "Wait seconds");
      secIn.addEventListener("input", () => { st.sec = Math.max(1, Math.min(86400, Math.round(Number(secIn.value) || 60))); });
      mid.append(secIn, el("span", "s-step-note", "seconds (exact, survives edit)"));
    } else {
      mid.appendChild(el("span", "s-step-note", "Turns all 8 switches off"));
    }
    const del = el("button", "s-step-del", "×");
    del.type = "button";
    del.setAttribute("aria-label", "Remove step");
    del.addEventListener("click", () => {
      if (d.steps.length > 1) {
        d.steps.splice(idx, 1);
        renderRtForm();
      }
    });
    row.append(kind, mid, del);
    return row;
  }

  async function saveRtEditor() {
    const d = state.rtDraft;
    if (!d) return;
    const name = $("rtNameInput").value.replace(/[|"/\\]/g, " ").replace(/\s+/g, " ").trim().slice(0, 24);
    if (!name) { showToast("Give the routine a name", "err"); return; }
    if (!d.steps.length) { showToast("Add at least one step", "err"); return; }
    const steps = NLU.draftStepsToWire(d.steps);
    if (!steps) { showToast("Fix the steps first (waits are 1 to 86400 seconds, max 16 steps)", "err"); return; }
    const schedOn = d.sched.on && /^\d{2}:\d{2}$/.test(d.sched.time);
    if (schedOn && !(d.sched.days & 127)) {
      // A schedule with no days selected would save but never fire (R3).
      showToast("Pick at least one day for the schedule", "err");
      return;
    }
    const enc = NLU.encodeRoutine({
      name,
      steps,
      time: schedOn ? d.sched.time : null,
      days: schedOn ? (d.sched.days | 0) & 127 : null,
    });
    if (!enc) { showToast("That routine is too long to save", "err"); return; }
    let slot = state.rtEditSlot;
    if (slot < 0) {
      slot = state.routines.findIndex((r) => !r);
      if (slot < 0) { showToast("All 6 routine slots are full. Delete one first.", "err"); return; }
    }
    try {
      await setTextRaw(`Routine Slot ${slot + 1}`, enc);
      state.routineSlots[slot] = enc;
      state.routines[slot] = NLU.decodeRoutine(enc);
      closeRtEditor();
      renderRoutines();
      showToast("Saved to Ryvo", "ok");
    } catch (err) {
      showError(`Could not save the routine: ${err.message}`);
    }
  }

  // ----- June's memory (this browser) -----
  function renderMemoryList() {
    const wrap = $("memList");
    if (!wrap) return;
    wrap.textContent = "";
    if (!state.memories.length) {
      wrap.appendChild(el("div", "s-sub", "Nothing saved yet. Say \"remember that the fan is above my desk\"."));
      return;
    }
    state.memories.forEach((m, i) => {
      const row = el("div", "s-rt-row");
      const txt = el("span", "s-mem-text", m.text);
      const acts = el("div", "s-rt-actions");
      const editBtn = el("button", "s-btn s-btn-secondary", "Edit");
      editBtn.type = "button";
      editBtn.addEventListener("click", () => {
        const inp = document.createElement("input");
        inp.type = "text";
        inp.className = "s-field";
        inp.value = m.text;
        inp.maxLength = 300;
        const save = el("button", "s-btn s-btn-secondary", "Save");
        save.type = "button";
        const cancel = el("button", "s-btn s-btn-secondary", "Cancel");
        cancel.type = "button";
        const editRow = el("div", "s-step-row");
        editRow.append(inp, save, cancel);
        row.textContent = "";
        row.appendChild(editRow);
        inp.focus();
        cancel.addEventListener("click", () => renderMemoryList());
        save.addEventListener("click", () => {
          const res = memory.editAt(i, inp.value);
          if (res.ok) {
            state.memories = res.list;
            renderMemoryList();
            updateMemoryCount();
            showToast("Saved in this browser", "ok");
          } else if (res.reason === "secret") {
            showToast("June won't store passwords or keys", "err");
          } else {
            showToast(res.error || "Couldn't save", "err");
          }
        });
      });
      const delBtn = el("button", "s-btn-danger", "Delete");
      delBtn.type = "button";
      delBtn.addEventListener("click", () => {
        if (delBtn.dataset.armed === "1") {
          const res = memory.removeAt(i);
          if (res.ok) {
            state.memories = res.list;
            renderMemoryList();
            updateMemoryCount();
          }
        } else {
          delBtn.dataset.armed = "1";
          delBtn.textContent = "Confirm?";
          setTimeout(() => { delBtn.dataset.armed = ""; delBtn.textContent = "Delete"; }, 2500);
        }
      });
      acts.append(editBtn, delBtn);
      row.append(txt, acts);
      wrap.appendChild(row);
    });
  }

  function updateMemoryCount() {
    const c = $("memCount");
    if (c) c.textContent = `${state.memories.length} of ${Memory.MAX_MEMORIES} saved`;
  }

  function addMemoryFromInput() {
    const v = $("memInput").value.trim();
    if (!v) return;
    const res = memory.add(v);
    if (res.ok) {
      state.memories = res.list;
      $("memInput").value = "";
      renderMemoryList();
      updateMemoryCount();
      showToast("Saved in this browser", "ok");
    } else if (res.reason === "secret") {
      showToast("June won't store passwords or keys", "err");
    } else if (res.reason === "full") {
      showToast("Memory is full. Delete something first.", "err");
    } else {
      showToast(res.error || "Couldn't save", "err");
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
        throw new Error("Request timed out. Check Wi-Fi connection.");
      }
      throw new Error(err && err.message ? err.message : "Network error reaching Ryvo.");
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

  async function setTextRaw(entityName, value) {
    return apiFetch(`/text/${encodeURIComponent(entityName)}/set?value=${encodeURIComponent(value)}`, {
      method: "POST",
      body: "",
    });
  }

  async function saveSwitchesToEsp(namesDraft, hiddenDraft) {
    const cleanNames = namesDraft.map((s, i) => cleanSwitchName(s, i));
    const namesStr = namesToStr(cleanNames);
    // ESPHome silently drops text values over max_length (200 BYTES) while
    // still returning HTTP 200, so the limit must be enforced before saving
    // (B5). Bengali/Hindi names take up to 3 bytes per character.
    if (NLU.byteLen(namesStr) > 200) {
      const msg = "Names are too long for Ryvo (200-byte limit; native-script names use up to 3 bytes per character). Shorten them.";
      showToast(msg, "err");
      showError(`Couldn't save switches: ${msg}`);
      return { ok: false, error: msg };
    }
    const mask = hiddenToMask(hiddenDraft);
    const btn = $("saveSwitchesBtn");
    if (btn) btn.disabled = true;
    try {
      await setTextRaw("Switch Names", namesStr);
      await setNumberRaw("Hidden Switches", mask);
      state.names = cleanNames;
      state.hidden = hiddenDraft.map(Boolean);
      state.draftNames = [...state.names];
      state.draftHidden = [...state.hidden];
      renderPlate();
      renderTimers(true);
      showToast("Saved to Ryvo", "ok");
      return { ok: true };
    } catch (err) {
      const msg = `Couldn't save switches: ${err.message}`;
      showError(msg);
      showToast("Couldn't save switches", "err");
      return { ok: false, error: msg };
    } finally {
      if (btn) btn.disabled = false;
    }
  }

  function setTimerCmd(target, action, seconds) {
    return runTimerOp(async () => {
      state.timersBusy = true;
      renderTimers(true);
      try {
        // B6: one atomic POST. The legacy 3-number register + Timer Apply
        // flow could interleave between two phones and arm the wrong slot.
        await setTextRaw("Timer Command", `${target}|${action}|${seconds}`);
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
        // B6: seconds 0 cancels the target (9 = all), applied atomically.
        await setTextRaw("Timer Command", `${target}|0|0`);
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
    if (!turnOn) {
      // Human "all off" (All Off button, June voice, Gemini tool): cancel
      // pending routines EXPLICITLY. The firmware clears the queue only on
      // this press or Routine Stop — relays merely becoming all off (a
      // routine's own all-off step, a timer, Auto Mode, one switch flipped)
      // must never cancel it. Best effort: if the press fails we still turn
      // everything off; the queue then simply survives.
      try {
        await apiFetch("/button/Routine%20Queue%20Cancel/press", { method: "POST", body: "" });
      } catch (e) {
        console.warn("Routine Queue Cancel press failed:", e);
      }
    }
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
      showToast("Saved", "ok");
    } catch (err) {
      showError(`Could not update ${entityName}: ${err.message}`);
      showToast("Couldn't save", "err");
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
        if (!state.editing) renderPlate();
        return;
      }
    }
    if (id === "text/Switch Names") {
      const raw = typeof rawState === "string" && rawState ? rawState : (typeof val === "string" ? val : "");
      if (raw) {
        state.names = parseNamesStr(raw);
        if (!state.editing && !$("settingsBackdrop").classList.contains("open")) {
          state.draftNames = [...state.names];
        }
        if (!state.editing) renderPlate();
        renderTimers(true);
      }
      return;
    }
    if (id === "number/Hidden Switches") {
      if (Number.isFinite(num)) {
        state.hidden = maskToHidden(num);
        if (!$("settingsBackdrop").classList.contains("open")) {
          state.draftHidden = [...state.hidden];
        }
        if (!state.editing) renderPlate();
      }
      return;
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
    if (id.startsWith("text/Routine Slot ")) {
      const idx = parseInt(id.slice("text/Routine Slot ".length), 10) - 1;
      if (idx >= 0 && idx < 6) {
        const raw = typeof rawState === "string" ? rawState : (typeof val === "string" ? val : "");
        state.routineSlots[idx] = raw;
        state.routines[idx] = NLU.decodeRoutine(raw);
        renderRoutines();
      }
      return;
    }
    if (id === "text_sensor/Routine State") {
      try {
        const parsed = JSON.parse(typeof rawState === "string" && rawState ? rawState : (val || "{}"));
        if (parsed && typeof parsed === "object") {
          state.timeSynced = parsed.sync === 1 ? true : parsed.sync === 0 ? false : null;
          state.nodeClock = typeof parsed.clk === "string" ? parsed.clk : "";
          state.routineStateAt = Date.now();
          state.routineQueued = Number.isFinite(Number(parsed.q)) ? Math.max(0, Math.min(8, Number(parsed.q) || 0)) : 0;
          state.routineRunning = parsed.run && typeof parsed.run === "object" && Number.isFinite(parsed.run.slot) && parsed.run.slot >= 0 && parsed.run.slot < 6
            ? { slot: parsed.run.slot, name: String(parsed.run.name || ""), step: Number(parsed.run.step) || 0, of: Number(parsed.run.of) || 0, wait: Number(parsed.run.wait) || 0 }
            : null;
          renderRoutines();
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

  let eventSrc = null;
  let lastKickAt = 0;
  let refreshRunning = false;

  function kickConnection() {
    // After a phone lock, background suspend, bfcache restore or silent
    // network loss, the browser can keep a zombie EventSource: no error,
    // no events, UI stuck on "Connection lost" forever (R1). Closing and
    // recreating the stream is the only reliable revival.
    if (Date.now() - lastKickAt < 15000) return;
    lastKickAt = Date.now();
    if (eventSrc) {
      try { eventSrc.close(); } catch {}
      eventSrc = null;
    }
    startSSE();
  }

  function reviveIfStale() {
    const staleMs = state.lastSeen ? Date.now() - state.lastSeen : 0;
    if (state.gotAnyState && staleMs > 30000) kickConnection();
    if (!state.gotAnyState || staleMs > 15000) sequentialFallbackRefresh();
  }

  function startSSE() {
    if (!("EventSource" in window)) {
      setConn("offline", "No SSE");
      sequentialFallbackRefresh();
      setInterval(sequentialFallbackRefresh, 10000);
      return;
    }
    if (eventSrc) {
      try { eventSrc.close(); } catch {}
      eventSrc = null;
    }
    const es = new EventSource("/events");
    eventSrc = es;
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
    if (refreshRunning) return; // one poll loop at a time
    refreshRunning = true;
    const items = [
      ["text", "Switch Names"],
      ["number", "Hidden Switches"],
      ...RELAY_NAMES.map((n) => ["switch", n]),
      ["switch", "Auto Mode"],
      ["text_sensor", "Active Timers"],
      ...Array.from({ length: 6 }, (_, i) => ["text", `Routine Slot ${i + 1}`]),
      ["text_sensor", "Routine State"],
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
    try {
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
    } finally {
      refreshRunning = false;
    }
  }

  // Voice & AI settings sync
  function verifyVoiceSaved() {
    try {
      const ok = Boolean(localStorage.getItem("ryvo_voice_prefs"));
      showToast(ok ? "Saved" : "Couldn't save voice settings", ok ? "ok" : "err");
    } catch {
      showToast("Couldn't save voice settings", "err");
    }
  }

  function updateSpeakToggle() {
    const muted = voice.getPrefs().muted;
    $("speakToggle").classList.toggle("on", !muted);
    $("speakToggle").setAttribute("aria-pressed", String(!muted));
  }

  function populateVoices() {
    const sel = $("voiceSelect");
    const note = $("voiceNote");
    if (!voice.isSupported()) {
      sel.disabled = true;
      $("previewVoiceBtn").disabled = true;
      note.textContent = "Speech playback isn't supported in this browser.";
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
      note.textContent = "Waiting for your phone's voice list.";
      return;
    }
    sel.disabled = false;
    $("previewVoiceBtn").disabled = false;
    for (const v of list) {
      const opt = document.createElement("option");
      opt.value = v.voiceURI;
      const tags = [];
      if (v.isEnIn) tags.push("Indian English");
      else if (v.lang) tags.push(v.lang);
      if (v.isNatural) tags.push("natural");
      opt.textContent = tags.length ? `${v.name} (${tags.join(", ")})` : v.name;
      if (selected && v.voiceURI === selected.voiceURI) opt.selected = true;
      sel.appendChild(opt);
    }
    note.textContent = selected && selected.isEnIn
      ? `Using ${selected.name}. Saved in this browser.`
      : "No Indian English voice found. Pick any voice above.";
  }

  function syncVoiceControls() {
    const prefs = voice.getPrefs();
    $("rateSlider").value = String(prefs.rate);
    $("rateReadout").textContent = prefs.rate.toFixed(2) + "×";
    $("pitchSlider").value = String(prefs.pitch);
    $("pitchReadout").textContent = prefs.pitch.toFixed(2);
    updateSpeakToggle();
    populateVoices();
  }

  function syncAiControls() {
    const status = gemini.getAiStatus();
    const model = gemini.getModel();
    $("aiModelInput").value = model;
    $("aiRemoveBtn").disabled = status === "off";
    $("aiKeyInput").placeholder = status === "off"
      ? "Paste Gemini API key"
      : "Key saved (paste to replace)";
    const badge = $("aiBadge");
    if (status === "connected") {
      badge.textContent = "Connected";
      badge.className = "s-badge ok";
    } else if (status === "error") {
      badge.textContent = "Check key";
      badge.className = "s-badge err";
    } else if (status === "saved") {
      badge.textContent = "Key saved";
      badge.className = "s-badge warn";
    } else {
      badge.textContent = "Off";
      badge.className = "s-badge";
    }
  }

  function updateHistCount() {
    const n = state.chatHistory.length;
    $("histCount").textContent = `${n} of ${MAX_CHAT_HISTORY} messages saved in this browser`;
  }

  function persistChatHistory() {
    const trimmed = state.chatHistory.slice(-MAX_CHAT_HISTORY);
    state.chatHistory = trimmed;
    updateHistCount();
    const r = saveLocalVerified(CHAT_KEY, JSON.stringify(trimmed));
    if (!r.ok && storageAvailable) {
      showToast(`Chat not saved: ${r.error}`, "err");
    }
  }

  function appendMsgDom(role, text, confirmLabel = "", cancelLabel = "Cancel") {
    const box = el("div", "msg " + role);
    box.appendChild(el("div", "", text));
    if (confirmLabel) {
      const row = el("div", "msg-confirm-row");
      const y = el("button", "s-btn-primary", confirmLabel);
      const n = el("button", "s-btn-secondary", cancelLabel);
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
    return box;
  }

  function addMsg(role, text, confirmLabel = "", speakIt = true, persist = true, cancelLabel = "Cancel") {
    const box = appendMsgDom(role, text, confirmLabel, cancelLabel);
    if (persist) {
      state.chatHistory.push({ role, text: String(text || "").slice(0, 600) });
      persistChatHistory();
    }
    if (role === "bot" && speakIt) voice.speak(text);
    return box;
  }

  function renderChatHistory() {
    const log = $("chatLog");
    log.textContent = "";
    if (state.chatHistory.length === 0) {
      appendMsgDom("bot", "Hi, I'm June. Ask me to switch things, set a timer, or chat about anything.");
    } else {
      for (const m of state.chatHistory) {
        appendMsgDom(m.role, m.text);
      }
    }
    updateHistCount();
  }

  async function executeGeminiTool(call) {
    const { name, args } = call;
    if (name === "set_switch") {
      const idx = args.channel - 1;
      const action = args.state === "on" ? "turn_on" : "turn_off";
      state.busy[idx] = true;
      if (!state.editing) renderPlate();
      const res = await switchCmd(RELAY_NAMES[idx], action, state.names[idx]);
      state.busy[idx] = false;
      if (res.ok) {
        state.relays[idx] = args.state === "on";
        state.juneMemory.lastRelays = [idx];
        state.juneMemory.lastAction = action;
      }
      if (!state.editing) renderPlate();
      return res.ok
        ? { ok: true, channel: args.channel, name: state.names[idx], state: args.state }
        : { ok: false, error: res.error };
    }
    if (name === "all_off") {
      const res = await setAllRelays(false, false);
      if (res.ok) {
        state.juneMemory.lastRelays = [0, 1, 2, 3, 4, 5, 6, 7];
        state.juneMemory.lastAction = "all_off";
      }
      return res.ok
        ? { ok: true, all_switches: "off" }
        : { ok: false, error: res.message };
    }
    if (name === "get_status") {
      return {
        ok: true,
        switches: state.names.map((nm, i) => ({
          channel: i + 1,
          name: nm,
          state: state.relays[i] === true ? "on" : (state.relays[i] === false ? "off" : "unknown"),
        })),
        auto_mode: state.autoMode === true ? "on" : (state.autoMode === false ? "off" : "unknown"),
        sensors: {
          bme280: state.bmeConnected === true ? "connected" : "not connected",
          mcp23017: state.mcpConnected === true ? "connected" : "not connected",
          temperature_c: state.bmeConnected === true && isValidNum(state.temp) ? state.temp : null,
          humidity_pct: state.bmeConnected === true && isValidNum(state.hum) ? state.hum : null,
          motion: state.motion,
          mq2_voltage_v: isValidNum(state.mq2) ? state.mq2 : null,
          mq2_note: "uncalibrated indicator only, not a safety alarm, controls nothing",
        },
        active_timers: currentTimers().map((t) => ({
          channel: t.ch,
          name: state.names[t.ch - 1],
          action: t.act === 1 ? "on" : "off",
          remaining_seconds: t.rem,
        })),
      };
    }
    if (name === "set_timer") {
      const actNum = args.state === "on" ? 1 : 0;
      const res = await setTimerCmd(args.target, actNum, args.seconds);
      if (res.ok) state.juneMemory.lastTimerRelays = [args.target];
      return res.ok
        ? { ok: true, target: args.target, state: args.state, seconds: args.seconds }
        : { ok: false, error: res.error };
    }
    if (name === "cancel_timer") {
      const res = args.target === 9 ? await cancelAllTimersCmd() : await cancelTimerCmd(args.target);
      return res.ok
        ? { ok: true, target: args.target, cancelled: true }
        : { ok: false, error: res.error };
    }
    return { ok: false, error: "Tool not allowed." };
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
      // B12: prefer the ESP32's SNTP clock while it is fresh (the firmware
      // republishes Routine State every minute when idle), so a wrong phone
      // clock does not give a wrong time answer.
      now: (() => {
        const d = new Date();
        if (state.timeSynced === true && state.nodeClock && Date.now() - state.routineStateAt < 120000) {
          NLU.applyNodeClock(d, state.nodeClock);
        }
        return d;
      })(),
      memories: state.memories.map((m) => m && m.text ? m.text : "").filter(Boolean),
      routines: state.routines,
      runningRoutine: state.routineRunning,
    };
  }

  async function executeActions(actions) {
    const succeeded = [];
    const failed = [];
    const okRelays = [];
    let memBlocked = null;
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
      } else if (a.type === "memory_add") {
        const res = memory.add(a.text);
        if (res.ok) {
          state.memories = res.list;
          renderMemoryList();
          updateMemoryCount();
          succeeded.push("memory");
        } else {
          memBlocked = res.reason === "secret" ? "secret" : res.reason;
          failed.push(res.reason === "secret" ? "That looks like a password or key, so I won't store it."
            : res.reason === "full" ? "My memory is full. Delete something first."
            : (res.error || "Couldn't save that memory."));
        }
      } else if (a.type === "memory_del") {
        const res = memory.removeAt(a.idx);
        if (res.ok) {
          state.memories = res.list;
          renderMemoryList();
          updateMemoryCount();
          succeeded.push("memory");
        } else {
          failed.push("Couldn't delete that memory.");
        }
      } else if (a.type === "memory_del_last") {
        const res = memory.removeLast();
        if (res.ok) {
          state.memories = res.list;
          renderMemoryList();
          updateMemoryCount();
          succeeded.push("memory");
        } else {
          failed.push("Nothing to forget.");
        }
      } else if (a.type === "routine_save") {
        try {
          await setTextRaw(`Routine Slot ${a.slot + 1}`, a.encoded);
          state.routineSlots[a.slot] = a.encoded;
          state.routines[a.slot] = NLU.decodeRoutine(a.encoded);
          renderRoutines();
          succeeded.push("routine");
        } catch (err) {
          failed.push(`Could not save the routine: ${err.message}`);
        }
      } else if (a.type === "routine_delete") {
        try {
          await setTextRaw(`Routine Slot ${a.slot + 1}`, "");
          state.routineSlots[a.slot] = "";
          state.routines[a.slot] = null;
          renderRoutines();
          succeeded.push("routine");
        } catch (err) {
          failed.push(`Could not delete the routine: ${err.message}`);
        }
      } else if (a.type === "routine_run") {
        try {
          await apiFetch(`/button/Routine%20Run%20${a.slot + 1}/press`, { method: "POST", body: "" });
          clearError();
          succeeded.push("routine");
        } catch (err) {
          failed.push(`Could not start the routine: ${err.message}`);
        }
      } else if (a.type === "routine_stop") {
        try {
          await apiFetch("/button/Routine%20Stop/press", { method: "POST", body: "" });
          clearError();
          succeeded.push("routine stop");
        } catch (err) {
          failed.push(`Could not stop the routine: ${err.message}`);
        }
      }
    }
    return { succeeded, failed, okRelays, memBlocked };
  }

  function replyBot(text, confirmLabel, cancelLabel, lang) {
    let speakIt = true;
    let langTag = null;
    if (lang === "hi" || lang === "bn") {
      langTag = lang === "hi" ? "hi-IN" : "bn-IN";
      if (voice.hasVoiceFor && !voice.hasVoiceFor(langTag)) {
        text = `${text} ${Lang.voiceNote(lang)}`;
        speakIt = false;
        langTag = null;
      }
    }
    addMsg("bot", text, confirmLabel, false, true, cancelLabel || "Cancel");
    if (speakIt) voice.speak(text, false, langTag);
  }

  async function handleJune(raw, fromConfirmBtn = false) {
    const msg = String(raw || "").trim().slice(0, 320);
    if (!msg) return;
    voice.stop();
    disableAllConfirmButtons();
    if (!fromConfirmBtn) addMsg("user", msg, "", false, true);

    const prevMemory = state.juneMemory;
    const ctx = buildNluCtx();
    const routed = Lang && Lang.route ? Lang.route(msg, ctx) : { lang: "en", text: msg, meta: null };
    const isNonEn = routed.lang === "hi" || routed.lang === "bn";
    let out = null;
    if (routed.text) out = NLU.process(routed.text, ctx);

    if ((!out || !out.handled) && gemini.hasKey()) {
      state.juneMemory = { ...prevMemory, pendingConfirm: null };
      const thinkingBox = appendMsgDom("bot", routed.lang === "bn" ? "ভাবছি…" : (routed.lang === "hi" ? "सोच रही हूँ…" : "Thinking…"));
      const aiRes = await gemini.chat(msg, ctx, executeGeminiTool);
      if (thinkingBox && thinkingBox.parentNode) thinkingBox.parentNode.removeChild(thinkingBox);
      syncAiControls();
      let confirmLabel = "";
      let cancelLabel = "Cancel";
      if (aiRes.needsConfirmation) {
        state.juneMemory.pendingConfirm = {
          ...aiRes.needsConfirmation,
          expiresAt: Date.now() + 60000,
        };
        confirmLabel = aiRes.needsConfirmation.type === "timer_all_on"
          ? "Schedule all 8 on"
          : "Turn all 8 on";
      }
      replyBot(aiRes.reply || "I couldn't get a reply right now.", confirmLabel, cancelLabel, routed.lang);
      return;
    }

    if (!out) {
      // Input that translated to nothing ("karo" alone): reply with the
      // localized fallback instead of an empty bubble (B8). handled:false
      // makes Lang.render produce its "fb" message in the routed language.
      const rr = Lang.render({ handled: false, actions: [], memory: ctx.memory }, {}, ctx, routed.lang);
      replyBot(rr.text || "I didn't catch that. Try light on or status.", "", "Cancel", routed.lang);
      return;
    }

    if (isNonEn && routed.meta && routed.meta.memTextRaw) {
      (out.actions || []).forEach((a) => {
        if (a && a.type === "memory_add") a.text = routed.meta.memTextRaw;
      });
    }

    if (out.actions && out.actions.length > 0) {
      const { succeeded, failed, okRelays, memBlocked } = await executeActions(out.actions);
      if (memBlocked === "secret") {
        state.juneMemory = out.memory;
        replyBot(isNonEn ? Lang.secretRefusal(routed.lang) : "I won't store passwords or keys in my memory.", "", "Cancel", routed.lang);
        return;
      }
      if (failed.length > 0) {
        if (succeeded.length > 0) {
          state.juneMemory = {
            ...out.memory,
            lastRelays: okRelays.length ? okRelays : prevMemory.lastRelays,
          };
          addMsg("bot", `Done for ${succeeded.join(", ")}. Something else failed. ${failed[0]}`);
        } else {
          state.juneMemory = { ...prevMemory, pendingConfirm: null };
          addMsg("bot", `Nothing changed. ${failed[0]}`);
        }
        return;
      }
    }
    state.juneMemory = out.memory;
    if (isNonEn) {
      const rr = Lang.render(out, routed.meta || {}, ctx, routed.lang);
      replyBot(rr.text, rr.confirmLabel, rr.cancelLabel || "Cancel", routed.lang);
    } else {
      const reply = !out.handled && !gemini.hasKey()
        ? `${out.reply} Add a Gemini key in Settings to chat about anything.`
        : out.reply;
      replyBot(reply, out.needsConfirmation ? (out.confirmLabel || "Turn all 8 on") : "", "Cancel", "en");
    }
  }

  function setupMic() {
    const SpeechRec = window.SpeechRecognition || window.webkitSpeechRecognition;
    if (!window.isSecureContext || !SpeechRec) return;
    const micBtn = $("micBtn");
    micBtn.classList.remove("hidden");
    const rec = new SpeechRec();
    rec.lang = "en-IN";
    rec.interimResults = false;
    rec.maxAlternatives = 1;
    let listening = false;
    rec.onstart = () => { voice.stop(); listening = true; micBtn.classList.add("listening"); micBtn.textContent = "Stop"; };
    rec.onend = () => { listening = false; micBtn.classList.remove("listening"); micBtn.textContent = "Mic"; };
    rec.onerror = () => { showToast("Use keyboard mic for voice typing", "err"); };
    rec.onresult = (ev) => {
      const tr = ev.results && ev.results[0] && ev.results[0][0] ? ev.results[0][0].transcript : "";
      if (tr) handleJune(tr);
    };
    micBtn.addEventListener("click", () => {
      if (listening) rec.stop();
      else {
        try { rec.start(); } catch {}
      }
    });
  }

  function openSettings() {
    state.draftNames = [...state.names];
    state.draftHidden = [...state.hidden];
    renderSwitchEditor();
    syncVoiceControls();
    syncAiControls();
    updateHistCount();
    renderRoutines();
    renderMemoryList();
    updateMemoryCount();
    $("settingsBackdrop").classList.add("open");
  }

  function closeSettings() {
    $("settingsBackdrop").classList.remove("open");
  }

  function wireEvents() {
    // Room Plate controls (unchanged behavior; Rename now saves to ESP32 NVS)
    $("themeBtn").addEventListener("click", () => setTheme(state.theme === "light" ? "dark" : "light", true));
    $("editNamesBtn").addEventListener("click", async () => {
      if (!state.editing) {
        state.draftNames = [...state.names];
        state.editing = true;
        renderPlate();
      } else {
        state.editing = false;
        await saveSwitchesToEsp(state.draftNames, state.hidden);
      }
    });
    $("resetNamesBtn").addEventListener("click", async () => {
      state.editing = false;
      await saveSwitchesToEsp(DEFAULT_NAMES, state.hidden);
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
    $("juneTimerCancel").addEventListener("click", async () => {
      const ch = Number($("juneTimerCancel").dataset.ch || "0");
      const res = ch === 9 ? await cancelAllTimersCmd() : await cancelTimerCmd(ch);
      if (res.ok) showToast("Timer cancelled", "ok");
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
      showToast("Protected by Ryvo login", "ok");
    });

    // Unified Settings sheet
    $("openSettingsBtn").addEventListener("click", openSettings);
    $("closeSettingsBtn").addEventListener("click", closeSettings);
    $("settingsBackdrop").addEventListener("click", (e) => {
      if (e.target === $("settingsBackdrop")) closeSettings();
    });
    $("saveSwitchesBtn").addEventListener("click", () => saveSwitchesToEsp(state.draftNames, state.draftHidden));
    $("resetSwitchesBtn").addEventListener("click", async () => {
      state.draftNames = [...DEFAULT_NAMES];
      state.draftHidden = Array(8).fill(false);
      renderSwitchEditor();
      await saveSwitchesToEsp(state.draftNames, state.draftHidden);
    });
    $("segLight").addEventListener("click", () => setTheme("light", true));
    $("segDark").addEventListener("click", () => setTheme("dark", true));

    // Voice controls
    $("speakToggle").addEventListener("click", () => {
      const nextMuted = !voice.getPrefs().muted;
      voice.setPrefs({ muted: nextMuted });
      updateSpeakToggle();
      verifyVoiceSaved();
    });
    $("voiceSelect").addEventListener("change", () => {
      voice.setPrefs({ voiceURI: $("voiceSelect").value });
      populateVoices();
      verifyVoiceSaved();
    });
    $("rateSlider").addEventListener("input", () => {
      const r = Number($("rateSlider").value);
      $("rateReadout").textContent = r.toFixed(2) + "×";
      voice.setPrefs({ rate: r });
    });
    $("rateSlider").addEventListener("change", verifyVoiceSaved);
    $("pitchSlider").addEventListener("input", () => {
      const p = Number($("pitchSlider").value);
      $("pitchReadout").textContent = p.toFixed(2);
      voice.setPrefs({ pitch: p });
    });
    $("pitchSlider").addEventListener("change", verifyVoiceSaved);
    $("previewVoiceBtn").addEventListener("click", () => voice.preview());
    $("stopSpeechBtn").addEventListener("click", () => voice.stop());
    voice.onVoicesChange(populateVoices);

    // AI controls
    $("aiSaveBtn").addEventListener("click", () => {
      const k = $("aiKeyInput").value.trim();
      const savedModel = gemini.setModel($("aiModelInput").value);
      $("aiModelInput").value = savedModel;
      const modelErr = gemini.getLastStorageError();
      if (k) {
        const ok = gemini.setKey(k);
        if (ok) {
          $("aiKeyInput").value = "";
          $("aiNote").textContent = "Key saved in this browser. Calls go straight to Google over HTTPS.";
          showToast("Saved in this browser", "ok");
        } else {
          $("aiNote").textContent = gemini.getLastStorageError() || "Couldn't save API key.";
          showToast("Couldn't save key", "err");
        }
      } else if (modelErr) {
        $("aiNote").textContent = modelErr;
        showToast("Couldn't save model", "err");
      } else {
        $("aiNote").textContent = gemini.hasKey()
          ? `Model saved (${savedModel}).`
          : "Paste a Gemini API key to turn on AI chat.";
        showToast("Saved", "ok");
      }
      syncAiControls();
    });
    $("aiRemoveBtn").addEventListener("click", () => {
      const ok = gemini.removeKey();
      $("aiKeyInput").value = "";
      $("aiNote").textContent = ok
        ? "API key removed from this browser."
        : (gemini.getLastStorageError() || "Couldn't remove key.");
      showToast(ok ? "Key removed" : "Couldn't remove key", ok ? "ok" : "err");
      syncAiControls();
    });

    // Routines controls
    $("rtNewBtn").addEventListener("click", () => {
      if (state.routines.every((r) => r)) {
        showToast("All 6 routine slots are full. Delete one first.", "err");
        return;
      }
      openRtEditor(-1);
    });
    $("rtAddStepBtn").addEventListener("click", () => {
      if (state.rtDraft && state.rtDraft.steps.length < 16) {
        state.rtDraft.steps.push({ kind: "switch", ch: 1, act: 0 });
        renderRtForm();
      } else if (state.rtDraft) {
        showToast("Keep it to 16 steps or fewer", "err");
      }
    });
    $("rtSaveBtn").addEventListener("click", () => saveRtEditor());
    $("rtCancelBtn").addEventListener("click", () => closeRtEditor());
    $("rtNameInput").addEventListener("input", () => {
      if (state.rtDraft) state.rtDraft.name = $("rtNameInput").value;
    });
    $("rtSchedToggle").addEventListener("click", () => {
      if (!state.rtDraft) return;
      state.rtDraft.sched.on = !state.rtDraft.sched.on;
      renderRtForm();
    });
    $("rtTimeInput").addEventListener("input", () => {
      if (state.rtDraft) state.rtDraft.sched.time = $("rtTimeInput").value || "22:00";
    });
    $("rtStopBtn").addEventListener("click", async () => {
      try {
        await apiFetch("/button/Routine%20Stop/press", { method: "POST", body: "" });
        clearError();
        showToast("Routine stopped", "ok");
      } catch (err) {
        showError(`Could not stop the routine: ${err.message}`);
      }
    });

    // June's memory controls
    $("memAddBtn").addEventListener("click", () => addMemoryFromInput());
    $("memInput").addEventListener("keydown", (e) => {
      if (e.key === "Enter") {
        e.preventDefault();
        addMemoryFromInput();
      }
    });

    // Clear chat history
    $("clearChatBtn").addEventListener("click", () => {
      state.chatHistory = [];
      gemini.clearHistory();
      try {
        localStorage.removeItem(CHAT_KEY);
        updateHistCount();
        renderChatHistory();
        showToast("Chat cleared", "ok");
      } catch {
        showToast("Couldn't clear saved chat", "err");
      }
    });

    // Composer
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

    // Mobile view switch
    function setView(v) {
      state.view = v;
      $("tabRoom").classList.toggle("active", v === "room");
      $("tabJune").classList.toggle("active", v === "june");
      $("roomPane").classList.toggle("hidden-pane", v !== "room");
      $("junePane").classList.toggle("hidden-pane", v !== "june");
      if (v === "june") {
        $("chatLog").scrollTop = $("chatLog").scrollHeight;
      }
    }
    $("tabRoom").addEventListener("click", () => setView("room"));
    $("tabJune").addEventListener("click", () => setView("june"));
  }

  function start() {
    buildUI();
    setTheme(state.theme, false);
    syncVoiceControls();
    syncAiControls();
    renderTelemetry();
    renderPlate();
    renderTimers();
    renderChatHistory();
    wireEvents();
    setupMic();
    startSSE();

    setTimeout(() => {
      if (!state.gotAnyState) sequentialFallbackRefresh();
    }, 4000);

    setInterval(() => {
      if (state.timers.length > 0) renderTimers();
    }, 1000);

    setInterval(() => {
      if (state.lastSeen && Date.now() - state.lastSeen > 30000) {
        setConn("offline", "Connection lost");
        // A zombie stream never fires onerror; recreate it while visible (R1).
        if (document.visibilityState === "visible") kickConnection();
      }
    }, 5000);

    // Phone unlock / tab return: the stream is often dead without any error.
    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState === "visible") reviveIfStale();
    });
    // Network came back (e.g. Wi-Fi re-associated after being away).
    window.addEventListener("online", () => {
      state.lastSeen = 0;
      kickConnection();
      sequentialFallbackRefresh();
    });
    // Page restored from the back/forward cache (typical lock-then-return).
    window.addEventListener("pageshow", (e) => {
      if (e.persisted) {
        state.lastSeen = 0;
        kickConnection();
        sequentialFallbackRefresh();
      }
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", start);
  } else {
    start();
  }
})();
