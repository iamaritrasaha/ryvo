// Switch actions. All Off cancels the routine queue explicitly (B10) and is idempotent per relay.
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
        await apiFetch(BUTTON_URL.queueCancel, { method: "POST", body: "" });
      } catch (e) {
        console.warn("Routine Queue Cancel press failed:", e);
      }
    }
    const action = turnOn ? "turn_on" : "turn_off";
    const succeeded = [];
    const failed = [];
    let abortMsg = "";
    try {
      for (let i = 0; i < SWITCH_COUNT; i++) {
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
            for (let j = i + 1; j < SWITCH_COUNT; j++) failed.push(state.names[j]);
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
    const base = isValidNum(current) ? current : (entityName === ENTITY.fanThreshold ? 28.0 : 60);
    const next = Math.min(maxV, Math.max(minV, Math.round((base + delta) * 10) / 10));
    try {
      await setNumberRaw(entityName, next);
      if (entityName === ENTITY.fanThreshold) state.fanThresh = next;
      if (entityName === ENTITY.motionTimeout) state.motionTimeout = next;
      clearError();
      renderTelemetry();
      showToast("Saved", "ok");
    } catch (err) {
      showError(`Could not update ${entityName}: ${err.message}`);
      showToast("Couldn't save", "err");
    }
  }

