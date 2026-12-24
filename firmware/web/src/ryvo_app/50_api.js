// REST layer: one helper per ESPHome entity type, all through apiFetch (Basic Auth, timeout, JSON errors).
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
      await setTextRaw(ENTITY.switchNames, namesStr);
      await setNumberRaw(ENTITY.hiddenSwitches, mask);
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
        await setTextRaw(ENTITY.timerCommand, `${target}|${action}|${seconds}`);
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
        await setTextRaw(ENTITY.timerCommand, `${target}|0|0`);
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
        await apiFetch(BUTTON_URL.timerCancelAll, { method: "POST", body: "" });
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

