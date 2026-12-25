// Live state: the SSE stream + zombie-connection recovery (R1). The only place network data mutates state.
  function applyEntityState(msg) {
    state.gotAnyState = true;
    state.lastSeen = Date.now();
    const id = msg.name_id || msg.id || "";
    const val = msg.value;
    const rawState = msg.state;
    const num = typeof val === "number" ? val : parseFloat(rawState);

    if (id.startsWith("switch/Relay ")) {
      const idx = parseInt(id.slice("switch/Relay ".length), 10) - 1;
      if (idx >= 0 && idx < SWITCH_COUNT) {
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
      state.sensorAt.temperature = Number.isFinite(num) ? Date.now() : 0;
    } else if (id === "sensor/Room Humidity") {
      state.hum = Number.isFinite(num) ? num : null;
      state.sensorAt.humidity = Number.isFinite(num) ? Date.now() : 0;
    } else if (id === "sensor/Room Pressure") {
      state.press = Number.isFinite(num) ? num : null;
      state.sensorAt.pressure = Number.isFinite(num) ? Date.now() : 0;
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
    if (Date.now() - lastKickAt < KICK_THROTTLE_MS) return;
    lastKickAt = Date.now();
    if (eventSrc) {
      try { eventSrc.close(); } catch {}
      eventSrc = null;
    }
    startSSE();
  }

  function reviveIfStale() {
    const staleMs = state.lastSeen ? Date.now() - state.lastSeen : 0;
    if (state.gotAnyState && staleMs > SSE_STALE_MS) kickConnection();
    if (!state.gotAnyState || staleMs > REFRESH_STALE_MS) sequentialFallbackRefresh();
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
      ["text", ENTITY.switchNames],
      ["number", ENTITY.hiddenSwitches],
      ...RELAY_NAMES.map((n) => ["switch", n]),
      ["switch", ENTITY.autoMode],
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
      ["number", ENTITY.fanThreshold],
      ["number", ENTITY.motionTimeout],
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
