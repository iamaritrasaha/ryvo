// buildUI: constructs the whole DOM once at boot. The ids created here are what renderers and wireEvents talk to.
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
      mkStepper(ENTITY.fanThreshold, "dFanThresh", (d) => adjustNumber(ENTITY.fanThreshold, state.fanThresh, d * 0.5, 18, 40)),
      mkStepper(ENTITY.motionTimeout, "dMotTimeout", (d) => adjustNumber(ENTITY.motionTimeout, state.motionTimeout, d * 10, 10, 600))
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

    sBody.append(swSec, themeSec, voiceSec, aiSec, rtSec, memSec, buildUpdateSection(), histSec, lockSec);
    sheet.append(sHead, sBody);
    backdrop.appendChild(sheet);
    document.body.appendChild(backdrop);
  }

