// Renderers: pure state-in, DOM-out after every SSE update or user action. No renderer talks to the network.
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

  function getPhysicalSnapshot() {
    return {
      bmeConnected: state.bmeConnected,
      temperature: state.temp,
      humidity: state.hum,
      pressure: state.press,
      timestamps: state.sensorAt,
    };
  }

  function renderResolvedMetric(reading, valId, srcId, subId) {
    const valEl = $(valId);
    const srcEl = $(srcId);
    const subEl = $(subId);
    if (!valEl) return;
    if (reading && reading.available) {
      valEl.textContent = sources.formatValue(reading);
      valEl.className = "metric-val";
      if (srcEl) {
        srcEl.textContent = reading.source === "phone_weather" ? "Weather" : "BME280";
      }
      if (subEl) {
        subEl.textContent = sources.describeSource(reading);
      }
    } else {
      const rsn = reading ? reading.reason : "unavailable";
      valEl.textContent = rsn === "connecting" ? "connecting…" : (rsn === "disconnected" ? "not connected" : "Unavailable");
      valEl.className = "metric-val missing";
      if (srcEl) {
        const mode = sources.getPrefs().modes[reading && reading.parameter];
        srcEl.textContent = mode === "phone_weather" ? "Weather" : (mode === "bme280" ? "BME280" : "Auto");
      }
      if (subEl) {
        if (rsn === "stale" && reading.lastKnown) {
          const age = sources.formatAge(reading.lastKnown.timestamp);
          subEl.textContent = `${reading.isCached ? "Cached · " : ""}Stale${age ? " · " + age : ""}`;
        } else if (rsn === "no_location") {
          subEl.textContent = "Set location in Settings";
        } else if (rsn === "disconnected") {
          subEl.textContent = "BME280 · Indoor";
        } else {
          subEl.textContent = rsn === "connecting" ? "Indoor" : "Unavailable";
        }
      }
    }
  }

  function renderResolvedDetail(reading, valId, subId, wrapId, showWhenWx) {
    const wrap = wrapId ? $(wrapId) : null;
    if (wrap) wrap.classList.toggle("hidden", !showWhenWx);
    const valEl = $(valId);
    const subEl = $(subId);
    if (!valEl) return;
    if (reading && reading.available) {
      valEl.textContent = sources.formatValue(reading);
      valEl.className = "";
      if (subEl) subEl.textContent = sources.describeSource(reading);
    } else {
      const rsn = reading ? reading.reason : "unavailable";
      valEl.textContent = rsn === "connecting" ? "—" : (rsn === "disconnected" ? "not connected" : "Unavailable");
      valEl.className = rsn === "connecting" ? "" : "missing";
      if (subEl) {
        if (rsn === "stale" && reading.lastKnown) {
          const age = sources.formatAge(reading.lastKnown.timestamp);
          subEl.textContent = `${reading.isCached ? "Cached · " : ""}Stale${age ? " · " + age : ""}`;
        } else if (rsn === "no_location") {
          subEl.textContent = "Set location in Settings";
        } else if (rsn === "disconnected") {
          subEl.textContent = "BME280 · Indoor";
        } else if (rsn === "disabled") {
          subEl.textContent = "Off";
        } else {
          subEl.textContent = rsn === "connecting" ? "" : "Unavailable";
        }
      }
    }
  }

  function renderTelemetry() {
    const resolved = sources.resolveAll(getPhysicalSnapshot());
    const dsStatus = sources.getStatus();
    const wxActive = dsStatus.hasLocation || dsStatus.fetchedAt > 0;
    const modes = sources.getPrefs().modes;

    renderResolvedMetric(resolved.temperature, "mTemp", "mTempSrc", "mTempSub");
    renderResolvedMetric(resolved.humidity, "mHum", "mHumSrc", "mHumSub");
    renderResolvedDetail(resolved.pressure, "dPress", "dPressSub", null, true);

    renderResolvedDetail(resolved.wind_speed, "dWxWindSpeed", "dWxWindSpeedSub", "dWxWindSpeedWrap", wxActive && modes.wind_speed !== "off");
    renderResolvedDetail(resolved.wind_direction, "dWxWindDir", "dWxWindDirSub", "dWxWindDirWrap", wxActive && modes.wind_direction !== "off");
    renderResolvedDetail(resolved.uv_index, "dWxUv", "dWxUvSub", "dWxUvWrap", wxActive && modes.uv_index !== "off");
    renderResolvedDetail(resolved.rain_probability, "dWxRain", "dWxRainSub", "dWxRainWrap", wxActive && modes.rain_probability !== "off");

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
    for (let i = 0; i < SWITCH_COUNT; i++) {
      if (!state.editing && state.hidden[i]) continue;
      visibleCount++;
      if (state.relays[i] === true) onCount++;
    }
    $("activeCount").textContent = `${onCount} / ${visibleCount} ON`;
    $("editHint").classList.toggle("show", state.editing);
    $("editNamesBtn").classList.toggle("active", state.editing);
    $("editNamesBtn").textContent = state.editing ? "Done" : "Rename";

    for (let i = 0; i < SWITCH_COUNT; i++) {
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
    for (let i = 0; i < SWITCH_COUNT; i++) {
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

  function syncDataSourcesInputs() {
    const p = sources.getPrefs();
    const latEl = $("dsLat");
    const lonEl = $("dsLon");
    if (latEl) latEl.value = p.location ? String(p.location.lat) : "";
    if (lonEl) lonEl.value = p.location ? String(p.location.lon) : "";
  }

  function renderDataSourcesSettings() {
    const list = $("dsParamList");
    if (!list) return;
    const st = sources.getStatus();
    const prefs = sources.getPrefs();
    const resolved = sources.resolveAll(getPhysicalSnapshot());

    const badge = $("dsBadge");
    if (badge) {
      if (st.inFlight) {
        badge.textContent = "Updating…";
        badge.className = "s-badge warn";
      } else if (!st.needsWeather) {
        badge.textContent = "BME280";
        badge.className = "s-badge ok";
      } else if (!st.hasLocation) {
        badge.textContent = "No location";
        badge.className = "s-badge";
      } else if (!st.online) {
        badge.textContent = st.isFresh ? "Offline · Cached" : "Offline";
        badge.className = "s-badge warn";
      } else if (st.lastError && !st.isFresh) {
        badge.textContent = "Weather error";
        badge.className = "s-badge err";
      } else if (st.isFresh) {
        badge.textContent = st.isCached ? "Cached" : "Weather OK";
        badge.className = st.isCached ? "s-badge warn" : "s-badge ok";
      } else if (st.isStale) {
        badge.textContent = "Stale";
        badge.className = "s-badge warn";
      } else {
        badge.textContent = "Ready";
        badge.className = "s-badge";
      }
    }

    const statusEl = $("dsStatus");
    if (statusEl) {
      const parts = [];
      if (st.location) {
        const locLabel = st.locationSource === "geolocation" ? "Phone location" : "Manual location";
        parts.push(`${locLabel} (${st.location.lat}, ${st.location.lon})`);
      } else {
        parts.push("No weather location set.");
      }
      if (st.fetchedAt) {
        const age = sources.formatAge(st.fetchedAt);
        parts.push(`${st.isCached ? "Cached" : "Updated"}${age ? " " + age : ""}`);
      }
      if (st.lastError) parts.push(st.lastError);
      statusEl.textContent = parts.join(" · ");
    }

    const refreshBtn = $("dsRefreshBtn");
    if (refreshBtn) refreshBtn.disabled = st.inFlight || !st.hasLocation;
    const clearBtn = $("dsClearBtn");
    if (clearBtn) clearBtn.disabled = !st.hasLocation;

    list.textContent = "";
    for (const def of sources.PARAMS) {
      const r = resolved[def.key];
      const row = el("div", "s-ds-row");
      const meta = el("div", "s-ds-meta");
      const top = el("div", "s-ds-top");
      top.appendChild(el("span", "s-ds-name", def.label));
      const valText = r && r.available ? sources.formatValue(r) : (r && r.reason === "disabled" ? "Off" : "Unavailable");
      top.appendChild(el("span", "s-ds-val" + (r && r.available ? "" : " missing"), valText));
      const subParts = [sources.describeSource(r)];
      if (r && r.available && r.isFallback) subParts.push("Fallback");
      if (r && !r.available && r.reason === "stale" && r.lastKnown) {
        const age = sources.formatAge(r.lastKnown.timestamp);
        subParts.push(`Last: ${sources.formatValue({ ...r.lastKnown, available: true })}${age ? " (" + age + ")" : ""}`);
      }
      meta.append(top, el("div", "s-sub", subParts.join(" · ")));

      const sel = document.createElement("select");
      sel.className = "s-field s-ds-sel";
      sel.setAttribute("aria-label", `${def.label} data source`);
      for (const m of def.allowedModes) {
        const opt = document.createElement("option");
        opt.value = m;
        opt.textContent = sources.MODE_LABELS[m] || m;
        if (prefs.modes[def.key] === m) opt.selected = true;
        sel.appendChild(opt);
      }
      sel.addEventListener("change", () => {
        const res = sources.setMode(def.key, sel.value);
        if (!res.ok) {
          showToast(res.error || "Couldn't save source", "err");
        } else {
          showToast("Saved in this browser", "ok");
        }
        renderTelemetry();
        renderDataSourcesSettings();
        maybeRefreshWeather();
      });
      row.append(meta, sel);
      list.appendChild(row);
    }
  }

  let wifiSelectedLock = false;

  function renderWifiSettings() {
    const panel = $("wifiPanel");
    if (!panel) return;
    const snap = wifiMgr.getSnapshot();
    const st = snap.status;

    const badge = $("wifiBadge");
    if (badge) {
      if (snap.connecting || (st && (st.state === "connecting" || st.state === "restoring"))) {
        badge.textContent = st && st.state === "restoring" ? "Restoring…" : "Connecting…";
        badge.className = "s-badge warn";
      } else if (snap.scanning) {
        badge.textContent = "Scanning…";
        badge.className = "s-badge warn";
      } else if (st && st.connected) {
        badge.textContent = st.ssid || "Connected";
        badge.className = "s-badge ok";
      } else if (st && !st.connected) {
        badge.textContent = st.apActive ? "Fallback AP" : "Disconnected";
        badge.className = "s-badge err";
      } else {
        badge.textContent = "Wi-Fi";
        badge.className = "s-badge";
      }
    }

    if ($("wfState")) {
      $("wfState").textContent = st
        ? (st.state === "restoring" ? "Restoring…" : (snap.connecting || st.state === "connecting" ? "Connecting…" : (st.connected ? "Connected" : "Disconnected")))
        : "—";
      $("wfState").className = st && !st.connected ? "missing" : "";
    }
    if ($("wfSsid")) $("wfSsid").textContent = st && st.ssid ? st.ssid : "—";
    if ($("wfRssi")) {
      if (st && st.rssi !== null) {
        const q = Wifi.signalQuality(st.rssi);
        $("wfRssi").textContent = `${st.rssi} dBm (${q.label})`;
      } else {
        $("wfRssi").textContent = "—";
      }
    }
    if ($("wfIp")) $("wfIp").textContent = st && st.ip ? st.ip : "—";
    if ($("wfMdns")) $("wfMdns").textContent = st && st.mdns ? st.mdns : "—";
    if ($("wfCred")) {
      const c = st ? st.credSource : "none";
      $("wfCred").textContent = c === "saved" ? "Saved on Ryvo" : (c === "default" ? "Factory default" : "Not set");
    }

    const busy = snap.connecting || snap.scanning;
    if ($("wifiScanBtn")) $("wifiScanBtn").disabled = busy;
    if ($("wifiRefreshBtn")) $("wifiRefreshBtn").disabled = snap.connecting;
    if ($("wifiConnectBtn")) $("wifiConnectBtn").disabled = snap.connecting;
    if ($("wifiCancelBtn")) $("wifiCancelBtn").classList.toggle("hidden", !snap.connecting);

    const list = $("wifiNetList");
    if (list) {
      list.textContent = "";
      if (snap.networks.length) {
        for (const n of snap.networks) {
          const item = el("button", "s-wifi-net");
          item.type = "button";
          const current = $("wifiSsidInput") && $("wifiSsidInput").value.trim() === n.ssid;
          if (current) item.classList.add("selected");
          const left = el("span", "s-wifi-ssid", n.ssid);
          const right = el("span", "s-wifi-meta", `${n.rssi !== null ? n.rssi + " dBm · " : ""}${n.lock ? "Secured" : "Open"}`);
          item.append(left, right);
          item.addEventListener("click", () => {
            if ($("wifiSsidInput")) $("wifiSsidInput").value = n.ssid;
            if ($("wifiHiddenChk")) $("wifiHiddenChk").checked = false;
            wifiSelectedLock = n.lock;
            if ($("wifiPassInput")) {
              $("wifiPassInput").placeholder = n.lock ? "Enter Wi-Fi password" : "Open network (no password)";
              $("wifiPassInput").focus();
            }
            renderWifiSettings();
          });
          list.appendChild(item);
        }
        if (snap.hiddenCount > 0) {
          list.appendChild(el("div", "s-sub", `${snap.hiddenCount} hidden network${snap.hiddenCount === 1 ? "" : "s"} detected — tick Hidden network to enter manually.`));
        }
      }
    }

    const msgEl = $("wifiMsg");
    if (msgEl) {
      msgEl.textContent = snap.message || (st && st.apSsid ? `Fallback hotspot: ${st.apSsid} (192.168.4.1)` : "");
      msgEl.className = "s-sub" + (snap.messageKind === "err" ? " s-wifi-err" : (snap.messageKind === "ok" ? " s-wifi-ok" : ""));
    }

    const rec = $("wifiRecovery");
    if (rec) {
      const showRec = Boolean(snap.recoveryHint || (st && st.apActive));
      rec.classList.toggle("show", showRec);
      const mdnsUrl = snap.recovery.mdnsUrl;
      if ($("wifiRecText")) {
        $("wifiRecText").textContent = snap.recoveryHint
          ? `If Ryvo moved to another router or IP, try ${mdnsUrl || "your router's DHCP client list"}. If connection failed, reconnect to "${snap.recovery.apSsid}".`
          : `Fallback AP "${snap.recovery.apSsid}" is active for recovery.`;
      }
      if ($("wifiMdnsLink")) {
        $("wifiMdnsLink").style.display = mdnsUrl ? "inline" : "none";
        if (mdnsUrl) {
          $("wifiMdnsLink").href = mdnsUrl;
          $("wifiMdnsLink").textContent = mdnsUrl;
        }
      }
    }
  }

