// Voice/AI settings sync + chat DOM. Keys stay in this browser; the Gemini key only ever goes to the Gemini endpoint.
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

