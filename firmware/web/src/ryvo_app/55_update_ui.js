// Firmware Update UI: check for GitHub releases, install them, and
// manually upload a .bin as the zero-internet fallback.
//
// Contract notes (ESPHome 2026.6.5, verified against source):
//   - /update/Firmware%20Update?detail=all returns: state, value (latest),
//     current_version, title, summary (<=256 B), release_url.
//   - ota_github publishes Update Download Progress (0-100) and
//     Update Status ("Downloading", "Installing - restarting", "Aborted",
//     "Error <code>"). No separate MD5/signature sub-steps are reported.
//   - POST /update returns HTTP 200 even on failure, with body text
//     "Update Successful!" or "Update Failed!" (no error code over HTTP).
//   - Success is shown ONLY after reconnecting and confirming the new
//     current_version reported by the device.
  const UPD = {
    UNKNOWN: "UNKNOWN",
    NO_UPDATE: "NO UPDATE",
    AVAILABLE: "UPDATE AVAILABLE",
    INSTALLING: "INSTALLING",
  };

  // Exact numeric error codes from ESPHome ota_http_request.h / ota_backend.h.
  const UPD_ERROR_HINTS = {
    16: "Invalid or missing MD5 checksum.",
    17: "Invalid firmware download URL.",
    18: "Connection error while downloading firmware.",
    128: "Invalid firmware image header.",
    129: "Could not prepare flash partition for update.",
    130: "OTA authentication rejected.",
    131: "Failed writing firmware data to flash.",
    132: "Failed finalizing the update on device.",
    133: "Invalid bootstrapping state.",
    134: "Current flash configuration mismatch.",
    135: "New firmware flash configuration mismatch.",
    136: "Not enough flash space.",
    137: "Not enough flash space on ESP32.",
    138: "No OTA update partition found.",
    139: "MD5 checksum mismatch.",
    140: "Not enough flash space.",
    141: "Invalid firmware signature.",
    142: "Unsupported OTA image type.",
    143: "Partition table verification failed.",
    144: "Partition table update failed.",
    145: "Bootloader verification failed.",
    146: "Bootloader update failed.",
    255: "Unknown OTA error.",
  };

  // Poll cadence and limits: a check fetches the manifest over the
  // internet, so give it room; an install polls local sensors.
  const UPD_CHECK_POLL_MS = 2000;
  const UPD_CHECK_TIMEOUT_MS = 30000;
  const UPD_INSTALL_POLL_MS = 1000;
  const UPD_INSTALL_TIMEOUT_MS = 600000;
  const UPD_START_TIMEOUT_MS = 15000;
  const UPD_RECONNECT_POLL_MS = 2000;
  const UPD_RECONNECT_TIMEOUT_MS = 120000;
  const UPD_REBOOT_WAIT_MS = 4000;

  const UPD_ICONS = {
    idle: '<circle cx="12" cy="12" r="9"/><path d="M12 8v4m0 4h.01"/>',
    checking: '<path d="M21 12a9 9 0 1 1-3-6.7"/><path d="M21 4v5h-5"/>',
    ok: '<circle cx="12" cy="12" r="9"/><path d="m8.5 12.5 2.5 2.5 4.5-5"/>',
    available: '<circle cx="12" cy="12" r="9"/><path d="M12 8v7m0 0-3-3m3 3 3-3"/>',
    installing: '<path d="M12 3v12m0 0-4-4m4 4 4-4"/><path d="M4 17v2a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-2"/>',
    err: '<circle cx="12" cy="12" r="9"/><path d="m9.5 9.5 5 5m0-5-5 5"/>',
    warn: '<path d="M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0Z"/><path d="M12 9v4m0 4h.01"/>',
  };

  let updTimer = null;
  let updBusy = false;
  let updPhase = "idle"; // idle | checking | up_to_date | available | installing | updated | unconfirmed | failed
  let updLastInfo = null;
  let updConfirmedVer = "";
  let updPrevVer = "";
  let updActiveMode = ""; // "" | "ota" | "upload"

  function updClearTimer() {
    if (updTimer !== null) {
      clearInterval(updTimer);
      updTimer = null;
    }
  }

  function updSafeUrl(raw) {
    if (typeof raw !== "string") return "";
    const trimmed = raw.trim();
    return /^https?:\/\//i.test(trimmed) ? trimmed : "";
  }

  function updFormatBytes(n) {
    if (!Number.isFinite(n) || n < 0) return "";
    if (n < 1024) return `${Math.round(n)} B`;
    if (n < 1024 * 1024) return `${Math.round(n / 1024)} KB`;
    return `${(n / (1024 * 1024)).toFixed(2)} MB`;
  }

  function updParseDeviceError(raw) {
    const text = typeof raw === "string" ? raw.trim() : "";
    if (!text) return null;
    if (text === "Aborted") {
      return { raw: text, hint: "The device reported that the update was aborted." };
    }
    const m = /^Error\s+(\d+)$/.exec(text);
    if (m) {
      const code = Number(m[1]);
      return { raw: text, hint: UPD_ERROR_HINTS[code] || "" };
    }
    return null;
  }

  function updSetBadge(kind, text) {
    const badge = $("updBadge");
    if (!badge) return;
    badge.className = "s-badge" + (kind ? " " + kind : "");
    badge.textContent = text;
  }

  function updSetCardTone(tone) {
    const card = $("updCard");
    if (!card) return;
    card.className = "upd-card" + (tone ? " " + tone : "");
  }

  function updSetHero(iconKey, title, desc) {
    const icon = $("updIcon");
    if (icon) {
      icon.className = "upd-icon" + (iconKey ? " " + iconKey : "");
      icon.textContent = "";
      icon.appendChild(svgEl(UPD_ICONS[iconKey] || UPD_ICONS.idle));
    }
    const head = $("updHeadline");
    if (head) head.textContent = title || "";
    const sub = $("updStatusMsg");
    if (sub) {
      sub.textContent = desc || "";
      sub.classList.toggle("hidden-el", !desc);
    }
  }

  function updSetVersions(installedLabel, installedVal, latestLabel, latestVal, latestCls) {
    const cLabel = $("updCurrentLabel");
    const cVal = $("updCurrentVersion");
    const lLabel = $("updLatestLabel");
    const lVal = $("updLatest");
    if (cLabel) cLabel.textContent = installedLabel;
    if (cVal) cVal.textContent = installedVal || "—";
    if (lLabel) lLabel.textContent = latestLabel;
    if (lVal) {
      lVal.textContent = latestVal || "—";
      lVal.className = "upd-ver-val" + (latestCls ? " " + latestCls : "");
    }
  }

  function updShowError(raw, hint) {
    const box = $("updErrBox");
    const rawEl = $("updErrRaw");
    const hintEl = $("updErrHint");
    if (!box) return;
    if (!raw && !hint) {
      box.classList.add("hidden-el");
      return;
    }
    if (rawEl) {
      rawEl.textContent = raw || "";
      rawEl.classList.toggle("hidden-el", !raw);
    }
    if (hintEl) {
      hintEl.textContent = hint || "";
      hintEl.classList.toggle("hidden-el", !hint);
    }
    box.classList.remove("hidden-el");
  }

  function updHideMeta() {
    const notes = $("updNotesBox");
    const warn = $("updWarnBox");
    const confirm = $("updConfirmRow");
    if (notes) notes.classList.add("hidden-el");
    if (warn) warn.classList.add("hidden-el");
    if (confirm) confirm.classList.remove("show");
  }

  function updRenderNotes(info) {
    const box = $("updNotesBox");
    const body = $("updNotesText");
    const link = $("updReleaseLink");
    if (!box || !body || !link) return;
    const summary = info && typeof info.summary === "string" ? info.summary.trim() : "";
    body.textContent = summary || "No release notes provided in the manifest.";
    body.classList.toggle("is-empty", !summary);
    const url = updSafeUrl(info && info.release_url);
    if (url) {
      link.href = url;
      link.classList.remove("hidden-el");
    } else {
      link.removeAttribute("href");
      link.classList.add("hidden-el");
    }
    box.classList.remove("hidden-el");
  }

  // Only render steps the device / transfer actually observes.
  // items: [{ label, state: "pending"|"active"|"done"|"warn"|"fail", detail }]
  function updSetSteps(items) {
    const list = $("updSteps");
    if (!list) return;
    list.textContent = "";
    if (!items || !items.length) {
      list.classList.add("hidden-el");
      return;
    }
    for (const step of items) {
      const row = el("li", "upd-step is-" + (step.state || "pending"));
      row.appendChild(el("span", "upd-step-dot"));
      row.appendChild(el("span", "upd-step-label", step.label));
      row.appendChild(el("span", "upd-step-detail", step.detail || ""));
      list.appendChild(row);
    }
    list.classList.remove("hidden-el");
  }

  function updSetBar(pct, text, opts = {}) {
    const wrap = $("updProgWrap");
    const bar = $("updBar");
    const fill = $("updBarFill");
    const label = $("updBarLabel");
    const pctEl = $("updBarPct");
    if (wrap) wrap.classList.remove("hidden-el");
    if (bar && fill) {
      bar.classList.add("show");
      bar.classList.toggle("is-indet", Boolean(opts.indeterminate));
      bar.classList.toggle("is-ok", opts.tone === "ok");
      bar.classList.toggle("is-err", opts.tone === "err");
      bar.classList.toggle("is-warn", opts.tone === "warn");
      if (opts.indeterminate) {
        fill.style.width = "";
      } else {
        const p = Math.max(0, Math.min(100, Number(pct) || 0));
        fill.style.width = p.toFixed(0) + "%";
      }
    }
    if (label) label.textContent = text || "";
    if (pctEl) {
      if (opts.hidePct || opts.indeterminate || pct === null || !Number.isFinite(Number(pct))) {
        pctEl.textContent = "";
      } else {
        pctEl.textContent = `${Math.round(Math.max(0, Math.min(100, Number(pct))))}%`;
      }
    }
  }

  function updHideProgress() {
    const wrap = $("updProgWrap");
    const bar = $("updBar");
    if (wrap) wrap.classList.add("hidden-el");
    if (bar) bar.classList.remove("show", "is-indet", "is-ok", "is-err", "is-warn");
    updSetSteps([]);
  }

  function updSetActions(opts = {}) {
    const checkBtn = $("updCheckBtn");
    const installBtn = $("updInstallBtn");
    const uploadBtn = $("updUploadBtn");
    const fileInput = $("updFileInput");
    if (checkBtn) checkBtn.disabled = Boolean(opts.checkDisabled);
    if (installBtn) {
      installBtn.classList.toggle("hidden-el", !opts.showInstall);
      installBtn.disabled = Boolean(opts.installDisabled);
      installBtn.textContent = opts.installLabel || "Install update";
    }
    if (uploadBtn) {
      const hasFile = Boolean(fileInput && fileInput.files && fileInput.files[0]);
      uploadBtn.disabled = Boolean(opts.uploadDisabled) || !hasFile;
    }
    if (fileInput) fileInput.disabled = Boolean(opts.uploadDisabled);
  }

  function updOtaSteps(dlState, dlDetail, rstState, rstDetail, verState, verDetail) {
    return [
      { label: "Download", state: dlState, detail: dlDetail },
      { label: "Restart", state: rstState, detail: rstDetail },
      { label: "Confirm version", state: verState, detail: verDetail },
    ];
  }

  function updUploadSteps(upState, upDetail, repState, repDetail, verState, verDetail) {
    return [
      { label: "Upload", state: upState, detail: upDetail },
      { label: "Device reply", state: repState, detail: repDetail },
      { label: "Confirm version", state: verState, detail: verDetail },
    ];
  }

  function updSyncConfirmCopy(info) {
    const copy = $("updConfirmText");
    if (!copy) return;
    const ver = info && info.value ? info.value : "this update";
    copy.textContent = `Install ${ver} and restart Ryvo? All switches turn off during restart and stay off afterward.`;
  }

  function updRenderStatus(j, lastStatusText) {
    if (!j) return;
    updLastInfo = j;
    const curVer = j.current_version || "";
    const latestVer = j.value || "";

    updHideProgress();
    updHideMeta();
    updShowError("", "");

    const devErr = lastStatusText ? updParseDeviceError(lastStatusText) : null;

    switch (j.state) {
      case UPD.AVAILABLE:
        updPhase = "available";
        updSetBadge("warn", "Update available");
        updSetCardTone("is-avail");
        updSetHero(
          "available",
          "Update available",
          latestVer
            ? `${j.title ? j.title + " · " : ""}Version ${latestVer} is ready to install.`
            : "A newer firmware version is ready to install."
        );
        updSetVersions("Installed", curVer || "—", "Available", latestVer || "—", "is-accent");
        updRenderNotes(j);
        if ($("updWarnBox")) $("updWarnBox").classList.remove("hidden-el");
        updSyncConfirmCopy(j);
        if (devErr) {
          updShowError(`Last reported status: ${devErr.raw}`, devErr.hint);
        }
        updSetActions({ showInstall: true, installLabel: "Install update" });
        break;
      case UPD.NO_UPDATE:
        updPhase = "up_to_date";
        updSetBadge("ok", "Up to date");
        updSetCardTone("is-ok");
        updSetHero("ok", "Up to date", "Ryvo is running the latest version from the last check.");
        updSetVersions("Installed", curVer || "—", "Latest", latestVer || curVer || "—", "is-ok");
        updSetActions({ showInstall: false });
        break;
      case UPD.INSTALLING:
        updPhase = "installing";
        updSetBadge("warn", "Installing");
        updSetCardTone("is-active");
        updSetHero("installing", "Update in progress", "Ryvo reported that an update is currently installing.");
        updSetVersions("Installed", curVer || "—", "Target", latestVer || "—", "is-accent");
        updSetBar(null, "Waiting for device progress…", { indeterminate: true });
        updSetSteps(updOtaSteps("active", "In progress", "pending", "Waiting", "pending", "Waiting"));
        updSetActions({ checkDisabled: true, showInstall: false, uploadDisabled: true });
        break;
      default:
        updPhase = "idle";
        updSetBadge("", "Not checked");
        updSetCardTone("");
        updSetHero("idle", "Check for updates", "Manual check only. Ryvo never checks in the background.");
        updSetVersions("Installed", curVer || "—", "Latest", latestVer || "—", "");
        if (devErr) {
          updShowError(`Last reported status: ${devErr.raw}`, devErr.hint);
        }
        updSetActions({ showInstall: false });
    }
  }

  async function updFetchStatusJson() {
    const res = await apiFetch(UPDATE_URL.status);
    return res.json();
  }

  async function updReadAux() {
    // Progress % and status text (including "Error <code>" / "Aborted").
    // Treat null/empty/NaN as absent rather than coercing to 0%.
    const out = { pct: null, text: "" };
    await Promise.allSettled([
      apiFetch(UPDATE_URL.progress)
        .then((r) => r.json())
        .then((j) => {
          if (j && j.value !== null && typeof j.value !== "undefined" && j.value !== "") {
            const n = Number(j.value);
            if (Number.isFinite(n)) out.pct = n;
          }
        }),
      apiFetch(UPDATE_URL.statusText)
        .then((r) => r.json())
        .then((j) => {
          if (j && j.value !== null && typeof j.value !== "undefined") {
            out.text = String(j.value);
          }
        }),
    ]);
    return out;
  }

  async function refreshUpdateStatus() {
    if (updBusy) return;
    if (updPhase === "updated" && updConfirmedVer) return;
    try {
      const [j, aux] = await Promise.all([updFetchStatusJson(), updReadAux()]);
      updRenderStatus(j, aux.text);
      if (j && j.state === UPD.INSTALLING) {
        updResumeInstallMonitor(j, aux);
      }
    } catch {
      // Not fatal: show unknown state honestly without inventing errors.
      updRenderStatus({ state: UPD.UNKNOWN }, "");
    }
  }

  function updFail(opts) {
    updPhase = "failed";
    updSetBadge("err", opts.badge || "Failed");
    updSetCardTone("is-err");
    updSetHero("err", opts.title || "Update failed", opts.desc || "");
    if (opts.steps) {
      updSetSteps(opts.steps);
      if (opts.barPct !== undefined) {
        updSetBar(opts.barPct, opts.barLabel || "Stopped", { tone: "err", hidePct: opts.hidePct });
      }
    } else {
      updHideProgress();
    }
    updHideMeta();
    updShowError(opts.raw || "", opts.hint || "");
    const canRetryOta = Boolean(opts.canRetryOta && updLastInfo && updLastInfo.state === UPD.AVAILABLE);
    if (canRetryOta) updSyncConfirmCopy(updLastInfo);
    updSetActions({
      checkDisabled: false,
      showInstall: canRetryOta,
      installLabel: "Try again",
      uploadDisabled: false,
    });
  }

  function updSucceed(mode, newVer, prevVer, doneDetail) {
    updPhase = "updated";
    updConfirmedVer = newVer;
    updPrevVer = prevVer || "";
    updSetBadge("ok", "Updated");
    updSetCardTone("is-ok");
    updSetHero(
      "ok",
      "Firmware updated",
      prevVer && prevVer !== newVer
        ? `Confirmed ${newVer} after reconnecting (was ${prevVer}). All switches stayed off after restart.`
        : `Confirmed ${newVer} after reconnecting. All switches stayed off after restart.`
    );
    updSetVersions("Installed", newVer, prevVer ? "Previous" : "Status", prevVer || "Confirmed", "is-ok");
    updHideMeta();
    updShowError("", "");
    updSetBar(100, `Confirmed ${newVer}`, { tone: "ok" });
    updSetSteps(
      mode === "upload"
        ? updUploadSteps("done", doneDetail || "Sent", "done", "Update Successful!", "done", newVer)
        : updOtaSteps("done", "100%", "done", "Reconnected", "done", newVer)
    );
    updSetActions({ checkDisabled: false, showInstall: false, uploadDisabled: false });
    showToast(`Updated to ${newVer}`, "ok");
  }

  function updUnconfirmed(ver, uploadDetail, prevVer) {
    updPhase = "unconfirmed";
    updSetBadge("warn", "Unconfirmed");
    updSetCardTone("is-avail");
    const hasPrev = Boolean(prevVer);
    updSetHero(
      "warn",
      hasPrev ? "Reconnected — version unchanged" : "Reconnected — version unconfirmed",
      hasPrev
        ? `Ryvo restarted and still reports ${ver || "the same version"}. Manual uploads do not carry a target version, so confirm your build manually.`
        : `Ryvo restarted and reports ${ver || "an unknown version"}. The previous version was unknown, so a change could not be confirmed.`
    );
    updSetVersions("Installed", ver || "—", hasPrev ? "Previous" : "Target", hasPrev ? prevVer : "Unknown", "");
    updHideMeta();
    updShowError(
      `Reported version after reconnect: ${ver || "unknown"}`,
      hasPrev
        ? "A rebuild with the same version string cannot be distinguished from a rollback."
        : "Check for updates or inspect your build version manually."
    );
    updSetBar(100, hasPrev ? "Version unchanged" : "Change unconfirmed", { tone: "warn", hidePct: true });
    updSetSteps(
      updUploadSteps(
        "done",
        uploadDetail || "Sent",
        "done",
        "Update Successful!",
        "warn",
        hasPrev ? (ver ? `Still ${ver}` : "Unchanged") : (ver || "Unknown")
      )
    );
    updSetActions({ checkDisabled: false, showInstall: false, uploadDisabled: false });
  }

  // Reconnect loop shared by GitHub OTA and manual upload. Confirms the
  // running version from ?detail=all only after a real reboot/version change.
  async function updWaitForReconnectAndConfirm(cfg) {
    const mode = cfg.mode; // "ota" | "upload"
    const targetVer = cfg.targetVer || "";
    const prevVer = cfg.prevVer || "";
    const preUptime = cfg.preUptime;
    const preStatusText = cfg.preStatusText || "";
    const uploadDetail = cfg.uploadDetail || "Sent";
    const restartDetail = cfg.deviceText || (cfg.sawDisconnect ? "Reconnecting…" : "Restarting…");
    const t0 = Date.now();
    let sawDisconnect = Boolean(cfg.sawDisconnect);

    updSetBadge("warn", "Reconnecting…");
    updSetHero(
      "installing",
      sawDisconnect ? "Waiting for Ryvo…" : "Restarting Ryvo…",
      "All switches turn off during restart. This page waits to confirm the running version."
    );
    updSetBar(100, cfg.deviceText || (sawDisconnect ? "Waiting for Ryvo to reconnect…" : "Waiting for restart…"), {
      indeterminate: true,
      hidePct: true,
    });
    updSetSteps(
      mode === "upload"
        ? updUploadSteps("done", uploadDetail, "done", "Update Successful!", "pending", "Waiting")
        : updOtaSteps("done", "100%", "active", restartDetail, "pending", "Waiting")
    );

    while (Date.now() - t0 < UPD_RECONNECT_TIMEOUT_MS) {
      await sleep(UPD_RECONNECT_POLL_MS);
      let j = null;
      try {
        j = await updFetchStatusJson();
      } catch {
        sawDisconnect = true;
        updSetHero(
          "installing",
          "Waiting for Ryvo…",
          "Connection dropped while restarting. Waiting for Ryvo to come back online."
        );
        updSetBar(100, "Waiting for Ryvo to reconnect…", { indeterminate: true, hidePct: true });
        updSetSteps(
          mode === "upload"
            ? updUploadSteps("done", uploadDetail, "done", "Update Successful!", "active", "Reconnecting…")
            : updOtaSteps("done", "100%", "active", "Reconnecting…", "pending", "Waiting")
        );
        continue;
      }

      const reportedVer = j && typeof j.current_version === "string" ? j.current_version : "";
      const uptimeReset = isValidNum(preUptime) && isValidNum(state.uptime) && state.uptime < preUptime;

      // If the device is back and still reports INSTALLING, keep waiting.
      if (j && j.state === UPD.INSTALLING) continue;

      // For GitHub OTA, surface a fresh device error if it stayed online.
      if (mode === "ota" && !sawDisconnect && !uptimeReset) {
        const aux = await updReadAux();
        const errInfo = updParseDeviceError(aux.text);
        if (errInfo && aux.text !== preStatusText) {
          updFail({
            title: "Update failed",
            desc: "Ryvo stopped the update and stayed on the current version.",
            raw: `Device reported: ${errInfo.raw}`,
            hint: errInfo.hint,
            barPct: 0,
            barLabel: errInfo.raw,
            hidePct: true,
            steps: updOtaSteps("fail", errInfo.raw, "pending", "Not started", "pending", "Not reached"),
            canRetryOta: true,
          });
          return;
        }
      }

      // Immediate indisputable confirmation: version actually changed to target (or changed after upload).
      if (mode === "ota" && targetVer && reportedVer === targetVer && targetVer !== prevVer) {
        updLastInfo = j;
        updSucceed("ota", reportedVer, prevVer);
        return;
      }
      if (mode === "upload" && reportedVer && prevVer && reportedVer !== prevVer) {
        updLastInfo = j;
        updSucceed("upload", reportedVer, prevVer, uploadDetail);
        return;
      }

      // Wait until we observed a reboot (disconnect or uptime reset) plus the
      // minimum reboot window before evaluating an unchanged version string.
      if ((sawDisconnect || uptimeReset) && Date.now() - t0 >= UPD_REBOOT_WAIT_MS) {
        updLastInfo = j;
        if (mode === "ota") {
          if (targetVer && reportedVer === targetVer) {
            updSucceed("ota", reportedVer, prevVer);
          } else {
            updFail({
              title: "New version not confirmed",
              desc: "Ryvo reconnected, but it is not running the expected firmware version.",
              raw: `Reported: ${reportedVer || "unknown"} · Expected: ${targetVer || "unknown"}`,
              hint: "The update did not apply or the board rolled back to the previous image.",
              barPct: 100,
              barLabel: "Version mismatch",
              hidePct: true,
              steps: updOtaSteps("done", "100%", "done", "Reconnected", "fail", reportedVer || "Mismatch"),
              canRetryOta: true,
            });
          }
          return;
        }
        // Manual upload with unchanged or unknown previous version: do NOT claim success.
        updUnconfirmed(reportedVer, uploadDetail, prevVer);
        return;
      }
    }

    updFail({
      badge: "Timed out",
      title: "Could not confirm update",
      desc: "Ryvo did not reconnect with a confirmed new version within 2 minutes.",
      raw: "Reconnect confirmation timed out",
      hint: "If Ryvo changed IP or is still booting, refresh the page and check the installed version.",
      barPct: 100,
      barLabel: "Confirmation timed out",
      hidePct: true,
      steps:
        mode === "upload"
          ? updUploadSteps("done", uploadDetail, "done", "Update Successful!", "fail", "Timed out")
          : updOtaSteps("done", "100%", "fail", "Timed out", "pending", "Not reached"),
      canRetryOta: false,
    });
  }

  async function checkForUpdates() {
    if (updBusy) return;
    updBusy = true;
    updConfirmedVer = "";
    updPhase = "checking";
    updHideMeta();
    updShowError("", "");
    updSetBadge("warn", "Checking…");
    updSetCardTone("is-active");
    updSetHero("checking", "Checking for updates…", "Waiting for Ryvo to read the release manifest.");
    updSetBar(null, "Requesting manifest…", { indeterminate: true });
    updSetSteps([]);
    updSetActions({ checkDisabled: true, showInstall: false, uploadDisabled: true });
    updClearTimer();
    const t0 = Date.now();
    try {
      await apiFetch(UPDATE_URL.check, { method: "POST", body: "" });
      // The board fetches the manifest on its own schedule; poll until
      // the update entity reports a definite state.
      await new Promise((resolve) => {
        updTimer = setInterval(async () => {
          if (Date.now() - t0 > UPD_CHECK_TIMEOUT_MS) {
            updClearTimer();
            updFail({
              badge: "Check failed",
              title: "Could not check for updates",
              desc: "Ryvo did not return an updated status within 30 seconds.",
              raw: "Check timed out",
              hint: "Ryvo does not report manifest-fetch error details over this API. Check internet access and try again.",
              canRetryOta: false,
            });
            showToast("Could not check for updates", "err");
            resolve();
            return;
          }
          try {
            const j = await updFetchStatusJson();
            if (j.state === UPD.AVAILABLE || j.state === UPD.NO_UPDATE) {
              updClearTimer();
              const aux = await updReadAux();
              updRenderStatus(j, aux.text);
              if (j.state === UPD.AVAILABLE) showToast("A new version is available", "ok");
              else showToast("Ryvo is up to date", "ok");
              resolve();
            }
          } catch {
            /* transient - keep polling */
          }
        }, UPD_CHECK_POLL_MS);
      });
    } catch (err) {
      updFail({
        badge: "Check failed",
        title: "Could not check for updates",
        desc: "The update check request could not be sent.",
        raw: err && err.message ? err.message : "Network error",
        hint: "",
        canRetryOta: false,
      });
      showToast(`Could not check for updates: ${err.message}`, "err");
    } finally {
      updClearTimer();
      updBusy = false;
      if (updPhase !== "available") {
        updSetActions({ checkDisabled: false, showInstall: false, uploadDisabled: false });
      }
    }
  }

  function updResumeInstallMonitor(info, preAux) {
    if (updBusy) return;
    updBusy = true;
    updActiveMode = "ota";
    updConfirmedVer = "";
    const targetVer = (info && info.value) || "";
    const prevVer = (info && info.current_version) || "";
    const preUptime = state.uptime;
    const preStatusText = (preAux && preAux.text) || "";
    const prePct = preAux && preAux.pct !== null ? preAux.pct : null;
    updMonitorOtaLoop({ targetVer, prevVer, preUptime, preStatusText, prePct, alreadyStarted: true })
      .finally(() => {
        updClearTimer();
        updBusy = false;
        updActiveMode = "";
      });
  }

  async function updMonitorOtaLoop(ctx) {
    const targetVer = ctx.targetVer || "";
    const prevVer = ctx.prevVer || "";
    const preUptime = ctx.preUptime;
    const preStatusText = ctx.preStatusText || "";
    const prePct = ctx.prePct !== undefined ? ctx.prePct : null;
    const t0 = Date.now();
    let sawActivity = Boolean(ctx.alreadyStarted);
    let lastPct = null;
    let quiet = 0;

    // Single poll loop for GitHub OTA download -> triggers reconnect confirmation.
    const outcome = await new Promise((resolve) => {
      updTimer = setInterval(async () => {
        if (Date.now() - t0 > UPD_INSTALL_TIMEOUT_MS) {
          updClearTimer();
          resolve({ kind: "timeout" });
          return;
        }
        try {
          const aux = await updReadAux();
          const isStalePreErr = !sawActivity && preStatusText && aux.text === preStatusText && Boolean(updParseDeviceError(aux.text));
          const isStalePrePct = isStalePreErr && aux.pct !== null && aux.pct === prePct;
          const hasPct = aux.pct !== null && !isStalePrePct;
          const errInfo = !isStalePreErr ? updParseDeviceError(aux.text) : null;

          if (errInfo) {
            updClearTimer();
            resolve({ kind: "error", errInfo, pct: lastPct });
            return;
          }

          if (aux.text === "Installing - restarting") {
            updClearTimer();
            resolve({ kind: "restarting", sawDisconnect: false, deviceText: aux.text });
            return;
          }

          if (aux.text === "Downloading" || hasPct) {
            quiet = 0;
            sawActivity = true;
            if (hasPct) lastPct = aux.pct;
            const pctText = hasPct ? `${Math.round(aux.pct)}%` : "Downloading…";
            updSetHero("installing", "Installing update", "Keep Ryvo powered while the firmware downloads.");
            updSetBar(hasPct ? aux.pct : null, aux.text || `Downloading ${pctText}`, {
              indeterminate: !hasPct,
            });
            updSetSteps(updOtaSteps("active", pctText, "pending", "Waiting", "pending", "Waiting"));
            return;
          }

          // No status change yet — check the update entity itself.
          const st = await updFetchStatusJson();
          if (st && targetVer && st.current_version === targetVer && targetVer !== prevVer) {
            updClearTimer();
            updLastInfo = st;
            resolve({ kind: "confirmed", version: st.current_version });
            return;
          }
          if (st && st.state === UPD.INSTALLING) {
            quiet = 0;
            sawActivity = true;
            updSetBar(lastPct, lastPct !== null ? "Downloading…" : "Waiting for device progress…", {
              indeterminate: lastPct === null,
            });
            updSetSteps(updOtaSteps("active", lastPct !== null ? `${Math.round(lastPct)}%` : "Starting…", "pending", "Waiting", "pending", "Waiting"));
            return;
          }

          if (!sawActivity && Date.now() - t0 > UPD_START_TIMEOUT_MS) {
            updClearTimer();
            resolve({ kind: "not_started", state: st ? st.state : UPD.UNKNOWN });
            return;
          }

          quiet++;
          if (sawActivity && quiet > 5) {
            updClearTimer();
            resolve({ kind: "restarting", sawDisconnect: false });
          }
        } catch {
          quiet++;
          if (sawActivity && quiet >= 2) {
            updClearTimer();
            resolve({ kind: "restarting", sawDisconnect: true });
          } else if (!sawActivity && Date.now() - t0 > UPD_START_TIMEOUT_MS) {
            updClearTimer();
            resolve({ kind: "restarting", sawDisconnect: true });
          }
        }
      }, UPD_INSTALL_POLL_MS);
    });

    if (outcome.kind === "confirmed") {
      updSucceed("ota", outcome.version, prevVer);
      return;
    }
    if (outcome.kind === "restarting") {
      await updWaitForReconnectAndConfirm({
        mode: "ota",
        targetVer,
        prevVer,
        preUptime,
        preStatusText,
        sawDisconnect: outcome.sawDisconnect,
        deviceText: outcome.deviceText || "",
      });
      return;
    }
    if (outcome.kind === "error") {
      updFail({
        title: "Update failed",
        desc: "Ryvo reported an error while installing the update.",
        raw: `Device reported: ${outcome.errInfo.raw}`,
        hint: outcome.errInfo.hint,
        barPct: outcome.pct !== null ? outcome.pct : 0,
        barLabel: outcome.errInfo.raw,
        hidePct: outcome.pct === null,
        steps: updOtaSteps("fail", outcome.errInfo.raw, "pending", "Not started", "pending", "Not reached"),
        canRetryOta: true,
      });
      showToast(`Update failed: ${outcome.errInfo.raw}`, "err");
      return;
    }
    if (outcome.kind === "not_started") {
      updFail({
        title: "Update did not start",
        desc: "Ryvo did not enter the installing state after the install request.",
        raw: `Reported state: ${outcome.state || UPD.UNKNOWN}`,
        hint: "Check for updates again and retry.",
        canRetryOta: true,
      });
      return;
    }
    updFail({
      badge: "Timed out",
      title: "Update timed out",
      desc: "Stopped waiting for progress updates after 10 minutes.",
      raw: "Install monitor timed out",
      hint: "Refresh the page to check which firmware version is currently running.",
      barPct: lastPct !== null ? lastPct : 0,
      barLabel: "Timed out",
      hidePct: lastPct === null,
      steps: updOtaSteps("fail", "Timed out", "pending", "Unknown", "pending", "Unknown"),
      canRetryOta: false,
    });
  }

  async function installUpdate() {
    if (updBusy) return;
    updBusy = true;
    updActiveMode = "ota";
    updConfirmedVer = "";
    updPhase = "installing";
    const targetVer = (updLastInfo && updLastInfo.value) || "";
    const prevVer = (updLastInfo && updLastInfo.current_version) || "";
    const preUptime = state.uptime;

    updHideMeta();
    updShowError("", "");
    updSetBadge("warn", "Installing");
    updSetCardTone("is-active");
    updSetHero("installing", "Installing update", "Keep Ryvo powered while the firmware downloads.");
    updSetVersions("Installed", prevVer || "—", "Target", targetVer || "—", "is-accent");
    updSetBar(0, "Starting download…", { indeterminate: true });
    updSetSteps(updOtaSteps("active", "Starting…", "pending", "Waiting", "pending", "Waiting"));
    updSetActions({ checkDisabled: true, showInstall: false, uploadDisabled: true });

    let preStatusText = "";
    let prePct = null;
    try {
      const preAux = await updReadAux();
      preStatusText = preAux.text || "";
      prePct = preAux.pct !== null ? preAux.pct : null;
    } catch {
      /* proceed even if pre-read fails */
    }

    try {
      await apiFetch(UPDATE_URL.install, { method: "POST", body: "" });
      await updMonitorOtaLoop({ targetVer, prevVer, preUptime, preStatusText, prePct, alreadyStarted: false });
    } catch (err) {
      updFail({
        title: "Could not start update",
        desc: "The install request did not succeed.",
        raw: err && err.message ? err.message : "Network error",
        hint: "",
        barPct: 0,
        barLabel: "Install request failed",
        hidePct: true,
        steps: updOtaSteps("fail", "Request failed", "pending", "Not started", "pending", "Not reached"),
        canRetryOta: true,
      });
      showToast(`Could not install: ${err.message}`, "err");
    } finally {
      updClearTimer();
      updBusy = false;
      updActiveMode = "";
    }
  }

  function updUpdateFileLabel() {
    const input = $("updFileInput");
    const nameEl = $("updFileName");
    const metaEl = $("updFileMeta");
    const file = input && input.files && input.files[0];
    if (nameEl) nameEl.textContent = file ? file.name : "Choose .bin firmware file";
    if (metaEl) metaEl.textContent = file ? updFormatBytes(file.size) : "";
    const uploadBtn = $("updUploadBtn");
    if (uploadBtn) uploadBtn.disabled = updBusy || !file;
  }

  function uploadFirmware() {
    const input = $("updFileInput");
    const file = input && input.files && input.files[0];
    if (!file) {
      showToast("Choose a .bin file first", "err");
      return;
    }
    if (updBusy) return;
    updBusy = true;
    updActiveMode = "upload";
    updConfirmedVer = "";
    updPhase = "installing";

    const prevVer = (updLastInfo && updLastInfo.current_version) || "";
    const preUptime = state.uptime;
    const sizeText = updFormatBytes(file.size);

    updHideMeta();
    updShowError("", "");
    updSetBadge("warn", "Uploading");
    updSetCardTone("is-active");
    updSetHero("installing", "Uploading firmware", `Sending ${file.name} over local Wi-Fi.`);
    updSetVersions("Installed", prevVer || "—", "Target", "From file", "is-accent");
    updSetBar(0, `Uploading ${file.name}…`);
    updSetSteps(updUploadSteps("active", "0%", "pending", "Waiting", "pending", "Waiting"));
    updSetActions({ checkDisabled: true, showInstall: false, uploadDisabled: true });

    const xhr = new XMLHttpRequest();
    xhr.open("POST", UPDATE_URL.upload);
    xhr.timeout = 0;
    xhr.upload.onprogress = (e) => {
      if (e.lengthComputable) {
        const pct = (e.loaded / e.total) * 100;
        const sent = `${updFormatBytes(e.loaded)} / ${updFormatBytes(e.total)}`;
        updSetBar(pct, `Uploading ${Math.round(pct)}%`);
        updSetSteps(updUploadSteps("active", sent, "pending", "Waiting", "pending", "Waiting"));
      }
    };
    xhr.onload = async () => {
      const body = String(xhr.responseText || "").trim();
      const succeeded = xhr.status === 200 && /Update Successful/i.test(body);
      const explicitFail = /Update Failed/i.test(body);
      if (succeeded) {
        const upDetail = sizeText || "100%";
        updSetBar(100, "Update Successful! — waiting for restart", { tone: "ok" });
        updSetSteps(updUploadSteps("done", upDetail, "done", "Update Successful!", "pending", "Waiting"));
        try {
          await updWaitForReconnectAndConfirm({
            mode: "upload",
            targetVer: "",
            prevVer,
            preUptime,
            uploadDetail: upDetail,
            sawDisconnect: false,
          });
        } finally {
          updBusy = false;
          updActiveMode = "";
          updUpdateFileLabel();
        }
        return;
      }

      // ESPHome web_server OTA returns HTTP 200 even with "Update Failed!".
      const rawMsg = explicitFail
        ? `Device reported: ${body}`
        : `HTTP ${xhr.status}${body ? ": " + body : ""}`;
      updFail({
        badge: "Upload failed",
        title: "Upload failed",
        desc: "Ryvo rejected the firmware file and did not restart.",
        raw: rawMsg,
        hint: explicitFail
          ? "No error code is returned over HTTP for manual uploads."
          : "",
        barPct: 100,
        barLabel: explicitFail ? "Update Failed!" : `Upload rejected (HTTP ${xhr.status})`,
        hidePct: true,
        steps: updUploadSteps("done", sizeText || "Sent", "fail", explicitFail ? "Update Failed!" : `HTTP ${xhr.status}`, "pending", "Not reached"),
        canRetryOta: false,
      });
      showToast("Ryvo rejected the upload", "err");
      updBusy = false;
      updActiveMode = "";
      updUpdateFileLabel();
    };
    xhr.onerror = () => {
      updFail({
        badge: "Upload failed",
        title: "Upload failed",
        desc: "The connection dropped before Ryvo replied.",
        raw: "Network error during upload",
        hint: "Check that your phone is still connected to Ryvo's Wi-Fi.",
        barPct: 0,
        barLabel: "Upload failed",
        hidePct: true,
        steps: updUploadSteps("fail", "Connection error", "pending", "No reply", "pending", "Not reached"),
        canRetryOta: false,
      });
      showToast("Upload failed", "err");
      updBusy = false;
      updActiveMode = "";
      updUpdateFileLabel();
    };
    const fd = new FormData();
    fd.append("file", file, file.name);
    xhr.send(fd);
  }

  function initUpdateUi() {
    $("updCheckBtn").addEventListener("click", checkForUpdates);
    $("updInstallBtn").addEventListener("click", () => {
      $("updConfirmRow").classList.add("show");
    });
    $("updConfirmYes").addEventListener("click", installUpdate);
    $("updConfirmNo").addEventListener("click", () => {
      $("updConfirmRow").classList.remove("show");
    });
    $("updFileInput").addEventListener("change", updUpdateFileLabel);
    $("updUploadBtn").addEventListener("click", uploadFirmware);
    updUpdateFileLabel();
  }

  // DOM for the Settings sheet, built once by 20_ui_build.js.
  function buildUpdateSection() {
    const updSec = el("div", "s-sec");
    const updHead = el("div", "s-head");
    updHead.appendChild(el("span", "s-title", "Firmware"));
    const updBadge = el("span", "s-badge", "Not checked");
    updBadge.id = "updBadge";
    updHead.appendChild(updBadge);

    const card = el("div", "upd-card");
    card.id = "updCard";

    const hero = el("div", "upd-hero");
    const icon = el("span", "upd-icon idle");
    icon.id = "updIcon";
    icon.setAttribute("aria-hidden", "true");
    icon.appendChild(svgEl(UPD_ICONS.idle));
    const heroText = el("div", "upd-hero-text");
    const headline = el("div", "upd-headline", "Check for updates");
    headline.id = "updHeadline";
    const statusMsg = el("div", "s-sub", "Manual check only. Ryvo never checks in the background.");
    statusMsg.id = "updStatusMsg";
    heroText.append(headline, statusMsg);
    hero.append(icon, heroText);

    const verRow = el("div", "upd-ver-row");
    const mkVer = (label, labelId, valId) => {
      const box = el("div", "upd-ver-cell");
      const lb = el("span", "upd-ver-label", label);
      lb.id = labelId;
      const v = el("strong", "upd-ver-val", "—");
      v.id = valId;
      box.append(lb, v);
      return box;
    };
    verRow.append(
      mkVer("Installed", "updCurrentLabel", "updCurrentVersion"),
      mkVer("Latest", "updLatestLabel", "updLatest")
    );

    // Release notes (only shown when update is available)
    const notesBox = el("div", "upd-notes hidden-el");
    notesBox.id = "updNotesBox";
    notesBox.appendChild(el("div", "upd-mini-title", "Release notes"));
    const notesText = el("div", "upd-notes-text", "");
    notesText.id = "updNotesText";
    const relLink = document.createElement("a");
    relLink.id = "updReleaseLink";
    relLink.className = "upd-rel-link hidden-el";
    relLink.target = "_blank";
    relLink.rel = "noopener noreferrer";
    relLink.textContent = "Full release details";
    notesBox.append(notesText, relLink);

    // Restart warning (always visible when update is available)
    const warnBox = el("div", "upd-warn hidden-el");
    warnBox.id = "updWarnBox";
    const warnIcon = el("span", "upd-warn-icon");
    warnIcon.setAttribute("aria-hidden", "true");
    warnIcon.appendChild(svgEl(UPD_ICONS.warn));
    const warnText = el("span", "", "Restart warning: Ryvo restarts during installation. All switches turn off and stay off afterward.");
    warnBox.append(warnIcon, warnText);

    // Error / unconfirmed detail box (only real device reports)
    const errBox = el("div", "upd-err-box hidden-el");
    errBox.id = "updErrBox";
    errBox.setAttribute("role", "alert");
    const errRaw = el("div", "upd-err-raw", "");
    errRaw.id = "updErrRaw";
    const errHint = el("div", "upd-err-hint", "");
    errHint.id = "updErrHint";
    errBox.append(errRaw, errHint);

    // Progress meter + live observable steps
    const progWrap = el("div", "upd-prog hidden-el");
    progWrap.id = "updProgWrap";
    const barMeta = el("div", "upd-bar-meta");
    const barLabel = el("span", "upd-bar-label", "");
    barLabel.id = "updBarLabel";
    const barPct = el("span", "upd-bar-pct", "");
    barPct.id = "updBarPct";
    barMeta.append(barLabel, barPct);
    const bar = el("div", "upd-bar");
    bar.id = "updBar";
    const barFill = el("div", "upd-bar-fill");
    barFill.id = "updBarFill";
    bar.appendChild(barFill);
    const steps = el("ol", "upd-steps hidden-el");
    steps.id = "updSteps";
    progWrap.append(barMeta, bar, steps);

    // Actions row
    const btnRow = el("div", "s-btn-row");
    const checkBtn = el("button", "s-btn-secondary", "Check for updates");
    checkBtn.id = "updCheckBtn";
    checkBtn.type = "button";
    const installBtn = el("button", "s-btn-primary hidden-el", "Install update");
    installBtn.id = "updInstallBtn";
    installBtn.type = "button";
    btnRow.append(checkBtn, installBtn);

    // Explicit human confirmation before installing
    const confirmRow = el("div", "upd-confirm");
    confirmRow.id = "updConfirmRow";
    const confirmText = el("div", "upd-confirm-copy", "Ryvo downloads the new firmware and restarts. Continue?");
    confirmText.id = "updConfirmText";
    const confirmBtns = el("div", "s-btn-row");
    const confirmNo = el("button", "s-btn-secondary", "Not now");
    confirmNo.id = "updConfirmNo";
    confirmNo.type = "button";
    const confirmYes = el("button", "s-btn-primary", "Install & restart");
    confirmYes.id = "updConfirmYes";
    confirmYes.type = "button";
    confirmBtns.append(confirmNo, confirmYes);
    confirmRow.append(confirmText, confirmBtns);

    card.append(hero, verRow, notesBox, warnBox, progWrap, errBox, btnRow, confirmRow);

    // Install from a file (offline local .bin upload)
    const fileCard = el("div", "upd-file-card");
    const fileHead = el("div", "s-head");
    fileHead.appendChild(el("span", "upd-file-title", "Install from a file"));
    fileHead.appendChild(el("span", "s-badge", "Offline"));
    const fileSub = el("div", "s-sub", "Upload a .bin file over local Wi-Fi. Ryvo restarts with all switches off.");
    const fileRow = el("div", "upd-file-row");
    const fileLabel = document.createElement("label");
    fileLabel.className = "upd-file-pick";
    fileLabel.setAttribute("for", "updFileInput");
    const fileInput = document.createElement("input");
    fileInput.type = "file";
    fileInput.id = "updFileInput";
    fileInput.className = "upd-file-input";
    fileInput.accept = ".bin";
    fileInput.setAttribute("aria-label", "Firmware file");
    const fileName = el("span", "upd-file-name", "Choose .bin firmware file");
    fileName.id = "updFileName";
    const fileMeta = el("span", "upd-file-meta", "");
    fileMeta.id = "updFileMeta";
    fileLabel.append(fileInput, fileName, fileMeta);
    const uploadBtn = el("button", "s-btn s-btn-secondary", "Upload");
    uploadBtn.id = "updUploadBtn";
    uploadBtn.type = "button";
    uploadBtn.disabled = true;
    fileRow.append(fileLabel, uploadBtn);
    fileCard.append(fileHead, fileSub, fileRow);

    updSec.append(updHead, card, fileCard);
    return updSec;
  }
