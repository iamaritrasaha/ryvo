// Routine list + editor. Validation mirrors the firmware wire format; the ESP32 re-validates everything anyway.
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
      await apiFetch(BUTTON_URL.run(i), { method: "POST", body: "" });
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

