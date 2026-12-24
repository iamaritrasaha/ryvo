// Firmware Update UI: check for GitHub releases, install them, and
// manually upload a .bin as the zero-internet fallback. All requests go
// through apiFetch (Basic Auth) except the manual upload, which uses
// XHR for upload progress events.
  const UPD = {
    UNKNOWN: "UNKNOWN",
    NO_UPDATE: "NO UPDATE",
    AVAILABLE: "UPDATE AVAILABLE",
    INSTALLING: "INSTALLING",
  };

  // Poll cadence and limits: a check fetches the manifest over the
  // internet, so give it room; an install polls local sensors.
  const UPD_CHECK_POLL_MS = 2000;
  const UPD_CHECK_TIMEOUT_MS = 30000;
  const UPD_INSTALL_POLL_MS = 1000;
  const UPD_INSTALL_TIMEOUT_MS = 600000;

  let updTimer = null;
  let updBusy = false;

  function updClearTimer() {
    if (updTimer !== null) {
      clearInterval(updTimer);
      updTimer = null;
    }
  }

  function updSetBadge(kind, text) {
    const badge = $("updBadge");
    if (!badge) return;
    badge.className = "s-badge" + (kind ? " " + kind : "");
    badge.textContent = text;
  }

  function updRenderStatus(j) {
    if (!j) return;
    const cur = $("updCurrentVersion");
    const latest = $("updLatest");
    const installBtn = $("updInstallBtn");
    if (cur) cur.textContent = j.current_version || "?";
    if (latest) latest.textContent = j.value || "";
    if (!installBtn) return;
    switch (j.state) {
      case UPD.AVAILABLE:
        updSetBadge("ok", "Update available");
        installBtn.classList.remove("hidden-el");
        break;
      case UPD.NO_UPDATE:
        updSetBadge("ok", "Up to date");
        installBtn.classList.add("hidden-el");
        break;
      case UPD.INSTALLING:
        updSetBadge("", "Installing");
        installBtn.classList.add("hidden-el");
        break;
      default:
        updSetBadge("", "Not checked");
        installBtn.classList.add("hidden-el");
    }
  }

  async function refreshUpdateStatus() {
    try {
      const res = await apiFetch(UPDATE_URL.status);
      updRenderStatus(await res.json());
    } catch {
      // Not fatal: the section just shows "Not checked".
      updRenderStatus({ state: UPD.UNKNOWN });
    }
  }

  async function updFetchStatusJson() {
    const res = await apiFetch(UPDATE_URL.status);
    return res.json();
  }

  async function updReadAux() {
    // Progress % and the status text (errors included) for live feedback.
    const out = { pct: null, text: "" };
    await Promise.allSettled([
      apiFetch(UPDATE_URL.progress)
        .then((r) => r.json())
        .then((j) => {
          if (j && typeof j.value !== "undefined" && j.value !== "") out.pct = Number(j.value);
        }),
      apiFetch(UPDATE_URL.statusText)
        .then((r) => r.json())
        .then((j) => {
          if (j && typeof j.value !== "undefined") out.text = String(j.value);
        }),
    ]);
    return out;
  }

  function updSetBar(pct, text) {
    const bar = $("updBar");
    const fill = $("updBarFill");
    const label = $("updBarLabel");
    if (bar && fill) {
      bar.classList.add("show");
      const p = Math.max(0, Math.min(100, pct));
      fill.style.width = p.toFixed(0) + "%";
    }
    if (label) label.textContent = text;
  }

  async function checkForUpdates() {
    if (updBusy) return;
    updBusy = true;
    const btn = $("updCheckBtn");
    if (btn) btn.disabled = true;
    updSetBadge("", "Checking…");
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
            updSetBadge("", "Check failed");
            showToast("Could not check for updates - is the internet reachable?", "err");
            resolve();
            return;
          }
          try {
            const j = await updFetchStatusJson();
            if (j.state === UPD.AVAILABLE || j.state === UPD.NO_UPDATE) {
              updClearTimer();
              updRenderStatus(j);
              if (j.state === UPD.AVAILABLE) showToast("A new version is available", "ok");
              resolve();
            }
          } catch {
            /* transient - keep polling */
          }
        }, UPD_CHECK_POLL_MS);
      });
    } catch (err) {
      updSetBadge("", "Check failed");
      showToast(`Could not check for updates: ${err.message}`, "err");
    } finally {
      updClearTimer();
      updBusy = false;
      if (btn) btn.disabled = false;
    }
  }

  async function installUpdate() {
    if (updBusy) return;
    updBusy = true;
    const confirmRow = $("updConfirmRow");
    if (confirmRow) confirmRow.classList.remove("show");
    updSetBadge("", "Installing");
    updSetBar(0, "Starting download…");
    const t0 = Date.now();
    try {
      await apiFetch(UPDATE_URL.install, { method: "POST", body: "" });
      // The board downloads and then RESTARTS: the connection drops are
      // expected. Poll the local progress sensor until it goes quiet.
      await new Promise((resolve) => {
        let quiet = 0;
        updTimer = setInterval(async () => {
          if (Date.now() - t0 > UPD_INSTALL_TIMEOUT_MS) {
            updClearTimer();
            resolve();
            return;
          }
          try {
            const aux = await updReadAux();
            if (aux.pct !== null) {
              quiet = 0;
              updSetBar(aux.pct, aux.text || `Downloading ${Math.round(aux.pct)}%`);
            } else if (aux.text) {
              updSetBar(100, aux.text);
            } else {
              // No progress and no status: either between stages or the
              // board has rebooted into the new firmware.
              quiet++;
              if (quiet > 5) {
                updClearTimer();
                updSetBar(100, "Restarting - this page reconnects on its own");
                resolve();
              }
            }
          } catch {
            // Connection dropped: the board is rebooting into the new
            // image - the app's connection machinery takes it from here.
            quiet++;
            if (quiet > 5) {
              updClearTimer();
              updSetBar(100, "Restarting - this page reconnects on its own");
              resolve();
            }
          }
        }, UPD_INSTALL_POLL_MS);
      });
    } catch (err) {
      updSetBadge("", "Install failed");
      updSetBar(0, `Install failed: ${err.message}`);
      showToast(`Could not install: ${err.message}`, "err");
    } finally {
      updClearTimer();
      updBusy = false;
    }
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
    const btn = $("updUploadBtn");
    if (btn) btn.disabled = true;
    updSetBadge("", "Uploading");
    updSetBar(0, `Uploading ${file.name}…`);
    const xhr = new XMLHttpRequest();
    xhr.open("POST", UPDATE_URL.upload);
    xhr.timeout = 0;
    xhr.upload.onprogress = (e) => {
      if (e.lengthComputable) updSetBar((e.loaded / e.total) * 100, `Uploading ${Math.round((e.loaded / e.total) * 100)}%`);
    };
    xhr.onload = () => {
      updSetBar(100, xhr.status === 200 ? "Uploaded - restarting - this page reconnects on its own" : `Upload rejected (HTTP ${xhr.status})`);
      if (xhr.status !== 200) showToast("Ryvo rejected the upload", "err");
      updBusy = false;
      if (btn) btn.disabled = false;
    };
    xhr.onerror = () => {
      updSetBar(0, "Upload failed - is the phone still on Ryvo's Wi-Fi?");
      showToast("Upload failed", "err");
      updBusy = false;
      if (btn) btn.disabled = false;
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
    $("updUploadBtn").addEventListener("click", uploadFirmware);
  }

  // DOM for the Settings sheet, built once by 20_ui_build.js.
  function buildUpdateSection() {
    const updSec = el("div", "s-sec");
    const updHead = el("div", "s-head");
    updHead.appendChild(el("span", "s-title", "Firmware"));
    updHead.appendChild(el("span", "s-badge ok", "Ryvo"));
    const updSub = el("div", "s-sub", "Check GitHub for a newer version, or upload a .bin by hand when the board has no internet.");
    const verRow = el("div", "upd-ver-row");
    const mkVer = (label, id) => {
      const box = el("div");
      box.appendChild(el("span", "upd-ver-label", label));
      box.appendChild(el("strong", "", "—"));
      const v = box.lastChild;
      v.id = id;
      return box;
    };
    verRow.append(mkVer("Installed", "updCurrentVersion"), mkVer("Latest", "updLatest"));
    const updBadge = el("span", "s-badge", "Not checked");
    updBadge.id = "updBadge";
    const btnRow = el("div", "s-btn-row");
    const checkBtn = el("button", "s-btn s-btn-secondary", "Check for updates");
    checkBtn.id = "updCheckBtn";
    checkBtn.type = "button";
    const installBtn = el("button", "s-btn-primary", "Install update");
    installBtn.id = "updInstallBtn";
    installBtn.type = "button";
    installBtn.classList.add("hidden-el");
    btnRow.append(checkBtn, installBtn);
    const confirmRow = el("div", "s-btn-row upd-confirm");
    confirmRow.id = "updConfirmRow";
    confirmRow.appendChild(el("span", "s-sub", "Ryvo downloads the new firmware and restarts. Continue?"));
    const confirmYes = el("button", "s-btn-primary", "Install");
    confirmYes.id = "updConfirmYes";
    confirmYes.type = "button";
    const confirmNo = el("button", "s-btn-secondary", "Not now");
    confirmNo.id = "updConfirmNo";
    confirmNo.type = "button";
    confirmRow.append(confirmYes, confirmNo);
    const bar = el("div", "upd-bar");
    bar.id = "updBar";
    const barFill = el("div", "upd-bar-fill");
    barFill.id = "updBarFill";
    bar.appendChild(barFill);
    const barLabel = el("div", "s-sub", "");
    barLabel.id = "updBarLabel";
    const fileRow = el("div", "s-rt-addrow");
    const fileInput = document.createElement("input");
    fileInput.type = "file";
    fileInput.id = "updFileInput";
    fileInput.className = "s-field";
    fileInput.accept = ".bin";
    fileInput.setAttribute("aria-label", "Firmware file");
    const uploadBtn = el("button", "s-btn s-btn-secondary", "Upload");
    uploadBtn.id = "updUploadBtn";
    uploadBtn.type = "button";
    fileRow.append(fileInput, uploadBtn);
    updSec.append(updHead, updSub, verRow, updBadge, btnRow, confirmRow, bar, barLabel, fileRow);
    return updSec;
  }
