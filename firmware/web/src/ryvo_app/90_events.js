// Event wiring: every listener. Nothing renders here; actions are called and renderers re-run.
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
    syncDataSourcesInputs();
    renderDataSourcesSettings();
    renderWifiSettings();
    wifiMgr.refreshStatus();
    refreshUpdateStatus();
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
      const res = await switchCmd(ENTITY.autoMode, action, ENTITY.autoMode);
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
    initUpdateUi();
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
        await apiFetch(BUTTON_URL.stop, { method: "POST", body: "" });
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

    // Data Sources controls (browser-local preferences + phone weather)
    const saveManualLocation = async () => {
      const res = sources.setLocation($("dsLat").value, $("dsLon").value, "manual");
      if (!res.ok) {
        showToast(res.error || "Invalid coordinates", "err");
        renderDataSourcesSettings();
        return;
      }
      syncDataSourcesInputs();
      renderTelemetry();
      renderDataSourcesSettings();
      showToast("Location saved", "ok");
      if (res.changed || !sources.getStatus().isFresh) {
        await refreshWeatherNow(true);
      }
    };
    $("dsLocSaveBtn").addEventListener("click", saveManualLocation);
    $("dsLat").addEventListener("keydown", (e) => {
      if (e.key === "Enter") { e.preventDefault(); saveManualLocation(); }
    });
    $("dsLon").addEventListener("keydown", (e) => {
      if (e.key === "Enter") { e.preventDefault(); saveManualLocation(); }
    });
    $("dsGeoBtn").addEventListener("click", () => requestWeatherLocation());
    $("dsRefreshBtn").addEventListener("click", () => refreshWeatherNow(true));
    $("dsClearBtn").addEventListener("click", () => {
      const res = sources.clearLocation();
      syncDataSourcesInputs();
      renderTelemetry();
      renderDataSourcesSettings();
      showToast(res.ok ? "Location cleared" : (res.error || "Couldn't clear location"), res.ok ? "ok" : "err");
    });

    // Connectivity -> Wi-Fi controls (never store password in localStorage or state)
    $("connToggle").addEventListener("click", () => {
      const open = $("wifiPanel").classList.toggle("open");
      $("connToggle").setAttribute("aria-expanded", String(open));
      $("connArrow").textContent = open ? "−" : "+";
      if (open) {
        renderWifiSettings();
        wifiMgr.refreshStatus();
      }
    });
    $("wifiScanBtn").addEventListener("click", () => wifiMgr.startScan());
    $("wifiRefreshBtn").addEventListener("click", () => wifiMgr.refreshStatus());
    $("wifiCancelBtn").addEventListener("click", () => wifiMgr.cancel());
    $("wifiPwToggle").addEventListener("click", () => {
      const inp = $("wifiPassInput");
      const show = inp.type === "password";
      inp.type = show ? "text" : "password";
      $("wifiPwToggle").textContent = show ? "Hide" : "Show";
    });
    $("wifiSsidInput").addEventListener("input", () => {
      wifiSelectedLock = false;
    });
    $("wifiConnectBtn").addEventListener("click", async () => {
      const ssid = $("wifiSsidInput").value;
      const password = $("wifiPassInput").value;
      const hidden = $("wifiHiddenChk").checked;
      // Clear password field immediately after reading so credentials do not linger in the DOM.
      $("wifiPassInput").value = "";
      $("wifiPassInput").type = "password";
      $("wifiPwToggle").textContent = "Show";
      const res = await wifiMgr.connect({ ssid, password, hidden, lock: wifiSelectedLock });
      if (res && res.ok) {
        showToast("Wi-Fi connected & saved", "ok");
      } else if (res && res.error && !res.recoveryHint) {
        showToast(res.message || "Wi-Fi connection failed", "err");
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

