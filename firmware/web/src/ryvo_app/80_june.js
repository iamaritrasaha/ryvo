// June engine: Gemini tools, NLU context, action dispatch, chat handling, mic.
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
        const r = await switchCmd(ENTITY.autoMode, a.action, ENTITY.autoMode);
        if (r.ok) {
          if (a.action === "toggle") {
            if (state.autoMode === null) {
              try {
                const fr = await apiFetch(`/switch/${encodeURIComponent(ENTITY.autoMode)}`);
                const fd = await fr.json();
                state.autoMode = Boolean(fd.value);
              } catch {}
            } else {
              state.autoMode = !state.autoMode;
            }
          } else {
            state.autoMode = a.action === "turn_on";
          }
          succeeded.push(ENTITY.autoMode);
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
          await apiFetch(BUTTON_URL.run(a.slot), { method: "POST", body: "" });
          clearError();
          succeeded.push("routine");
        } catch (err) {
          failed.push(`Could not start the routine: ${err.message}`);
        }
      } else if (a.type === "routine_stop") {
        try {
          await apiFetch(BUTTON_URL.stop, { method: "POST", body: "" });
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

