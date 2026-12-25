((G) => {
  "use strict";

  const STATUS_URL = "/ryvo/wifi/status";
  const SCAN_URL = "/ryvo/wifi/scan";
  const CONNECT_URL = "/ryvo/wifi/connect";
  const CANCEL_URL = "/ryvo/wifi/cancel";
  const REQUEST_TIMEOUT_MS = 6000;
  const SCAN_POLL_MS = 1200;
  const SCAN_MAX_WAIT_MS = 20000;
  const CONNECT_POLL_MS = 1500;
  const CONNECT_MAX_WAIT_MS = 55000;
  const UNREACHABLE_HINT_AFTER = 3;

  const ERROR_MESSAGES = Object.freeze({
    wrong_password: "Password rejected by the network. Previous Wi-Fi credentials were kept.",
    network_not_found: "Network not found. It may be out of range or hidden. Previous Wi-Fi credentials were kept.",
    timeout: "Timed out waiting for a connection and IP address. Previous Wi-Fi credentials were kept.",
    connect_failed: "Could not connect to the selected network. Previous Wi-Fi credentials were kept.",
    cancelled: "Connection attempt cancelled. Restoring previous network.",
    scan_failed: "Could not start Wi-Fi scan on Ryvo.",
    scan_timeout: "Wi-Fi scan timed out. Try again.",
    scan_busy: "A Wi-Fi scan is already running.",
    busy: "Ryvo is already switching Wi-Fi networks.",
    unavailable: "Wi-Fi provisioning is unavailable on this firmware.",
    invalid_ssid: "Enter a valid network name (1 to 32 bytes, no control characters).",
    invalid_password_length: "Password must be 8 to 64 characters, or empty for an open network.",
    password_required: "This network is secured. Enter its password.",
    unauthorized: "Login required. Refresh the page and sign in again.",
    not_found: "Wi-Fi management endpoint not found. Update ESP32 firmware first.",
    network_unreachable: "Ryvo stopped responding at this address.",
    invalid_response: "Received an unreadable response from Ryvo.",
  });

  function utf8Len(str) {
    const s = String(str || "");
    if (typeof TextEncoder === "function") {
      return new TextEncoder().encode(s).length;
    }
    try {
      return unescape(encodeURIComponent(s)).length;
    } catch {
      return s.length;
    }
  }

  function hasControlChars(str) {
    return /[\u0000-\u001f\u007f]/.test(String(str || ""));
  }

  function signalQuality(rssi) {
    if (typeof rssi !== "number" || !Number.isFinite(rssi) || rssi <= -127) {
      return { label: "—", bars: 0 };
    }
    if (rssi >= -55) return { label: "Strong", bars: 4 };
    if (rssi >= -67) return { label: "Good", bars: 3 };
    if (rssi >= -78) return { label: "Fair", bars: 2 };
    return { label: "Weak", bars: 1 };
  }

  function mapWifiError(code) {
    const key = String(code || "").trim();
    return ERROR_MESSAGES[key] || (key ? `Wi-Fi error: ${key.replace(/[^a-z0-9_ -]/gi, "").slice(0, 60)}` : "Wi-Fi operation failed.");
  }

  function validateCredentials(input) {
    const o = input && typeof input === "object" ? input : {};
    const ssid = String(o.ssid || "").trim();
    const password = typeof o.password === "string" ? o.password : "";
    const hidden = Boolean(o.hidden);
    const lock = o.lock === true;

    if (!ssid || utf8Len(ssid) > 32 || hasControlChars(ssid)) {
      return { ok: false, error: "invalid_ssid", message: mapWifiError("invalid_ssid") };
    }
    if (hasControlChars(password) || utf8Len(password) > 64 || (password.length > 0 && password.length < 8)) {
      return { ok: false, error: "invalid_password_length", message: mapWifiError("invalid_password_length") };
    }
    if (lock && !hidden && password.length === 0) {
      return { ok: false, error: "password_required", message: mapWifiError("password_required") };
    }
    return { ok: true, ssid, password, hidden };
  }

  function buildFormBody(creds) {
    const params = new URLSearchParams();
    params.set("ssid", String(creds.ssid || ""));
    params.set("password", String(creds.password || ""));
    params.set("hidden", creds.hidden ? "1" : "0");
    return params.toString();
  }

  function cleanText(v, maxLen) {
    if (typeof v !== "string") return "";
    return v.replace(/[\u0000-\u001f\u007f]/g, "").slice(0, maxLen);
  }

  // Never keep any password field even if a modified endpoint returned one.
  function parseStatusResponse(data) {
    if (!data || typeof data !== "object" || Array.isArray(data)) {
      return { ok: false, error: "invalid_response" };
    }
    const rssi = typeof data.rssi === "number" && Number.isFinite(data.rssi) && data.rssi > -127 && data.rssi <= 0
      ? Math.round(data.rssi)
      : null;
    const allowedStates = ["idle", "scanning", "connecting", "connected", "restoring", "failed"];
    const state = allowedStates.includes(data.state) ? data.state : "idle";
    const allowedCreds = ["saved", "default", "none"];
    const credSource = allowedCreds.includes(data.cred_source) ? data.cred_source : "none";
    const ip = cleanText(data.ip, 45);
    const mdns = cleanText(data.mdns, 64);
    const apSsid = cleanText(data.ap_ssid, 32);
    return {
      ok: true,
      status: {
        connected: data.connected === true,
        ssid: cleanText(data.ssid, 32),
        rssi,
        ip,
        mdns,
        apActive: data.ap_active === true,
        apSsid,
        credSource,
        savedSsid: cleanText(data.saved_ssid, 32),
        hasSaved: data.has_saved === true,
        state,
        scanning: data.scanning === true,
        scanCount: typeof data.scan_count === "number" && Number.isFinite(data.scan_count) ? Math.max(0, Math.round(data.scan_count)) : 0,
        targetSsid: cleanText(data.target_ssid, 32),
        error: cleanText(data.error, 40),
        lastResult: cleanText(data.last_result, 24),
        elapsedMs: typeof data.elapsed_ms === "number" && Number.isFinite(data.elapsed_ms) ? Math.max(0, Math.round(data.elapsed_ms)) : 0,
      },
    };
  }

  function parseScanResponse(data) {
    if (!data || typeof data !== "object" || Array.isArray(data)) {
      return { ok: false, error: "invalid_response", networks: [], scanning: false, hiddenCount: 0 };
    }
    const rawList = Array.isArray(data.networks) ? data.networks : [];
    const bySsid = new Map();
    for (const item of rawList) {
      if (!item || typeof item !== "object") continue;
      const ssid = cleanText(item.ssid, 32).trim();
      if (!ssid) continue;
      const rssi = typeof item.rssi === "number" && Number.isFinite(item.rssi) && item.rssi > -127 && item.rssi <= 0
        ? Math.round(item.rssi)
        : null;
      const lock = item.lock === true || item.lock === 1;
      const channel = typeof item.channel === "number" && Number.isFinite(item.channel) && item.channel >= 0 && item.channel <= 196
        ? Math.round(item.channel)
        : 0;
      const prev = bySsid.get(ssid);
      if (!prev || ((rssi ?? -999) > (prev.rssi ?? -999))) {
        bySsid.set(ssid, { ssid, rssi, lock, channel, quality: signalQuality(rssi) });
      }
    }
    const networks = [...bySsid.values()].sort((a, b) => {
      const ra = a.rssi ?? -999;
      const rb = b.rssi ?? -999;
      if (ra !== rb) return rb - ra;
      return a.ssid.localeCompare(b.ssid);
    });
    return {
      ok: true,
      scanning: data.scanning === true,
      error: cleanText(data.error, 40),
      hiddenCount: typeof data.hidden_count === "number" && Number.isFinite(data.hidden_count) ? Math.max(0, Math.round(data.hidden_count)) : 0,
      networks,
    };
  }

  function buildRecoveryUrls(info) {
    const o = info && typeof info === "object" ? info : {};
    const mdnsHost = cleanText(o.mdns, 64).replace(/[^a-zA-Z0-9.-]/g, "");
    return {
      mdnsUrl: mdnsHost ? `http://${mdnsHost}/` : "",
      apUrl: "http://192.168.4.1/",
      apSsid: cleanText(o.apSsid, 32) || "ryvo-room1-fallback",
    };
  }

  function create(opts) {
    const o = opts && typeof opts === "object" ? opts : {};
    const fetchFn = "fetchFn" in o ? o.fetchFn : (typeof G.fetch === "function" ? G.fetch.bind(G) : null);
    const nowFn = typeof o.nowFn === "function" ? o.nowFn : () => Date.now();
    const sleepFn = typeof o.sleepFn === "function" ? o.sleepFn : (ms) => new Promise((r) => setTimeout(r, ms));
    const onUpdate = typeof o.onUpdate === "function" ? o.onUpdate : () => {};
    const scanPollMs = typeof o.scanPollMs === "number" ? o.scanPollMs : SCAN_POLL_MS;
    const connectPollMs = typeof o.connectPollMs === "number" ? o.connectPollMs : CONNECT_POLL_MS;

    // Transient UI state only — NEVER stored in localStorage, NEVER holds passwords.
    let status = null;
    let networks = [];
    let hiddenCount = 0;
    let scanning = false;
    let connecting = false;
    let unreachableCount = 0;
    let message = "";
    let messageKind = ""; // "" | "ok" | "warn" | "err"
    let recoveryHint = false;
    let scanToken = 0;
    let connectToken = 0;
    let lastKnownMdns = "";
    let lastKnownApSsid = "";

    function emit() {
      onUpdate(getSnapshot());
    }

    function getSnapshot() {
      const recovery = buildRecoveryUrls({
        mdns: (status && status.mdns) || lastKnownMdns,
        apSsid: (status && status.apSsid) || lastKnownApSsid,
      });
      return {
        status: status ? { ...status } : null,
        networks: networks.map((n) => ({ ...n, quality: { ...n.quality } })),
        hiddenCount,
        scanning,
        connecting,
        unreachableCount,
        recoveryHint,
        recovery,
        message,
        messageKind,
      };
    }

    async function requestJson(url, options) {
      if (!fetchFn) {
        return { ok: false, error: "unavailable", message: mapWifiError("unavailable") };
      }
      const ctrl = typeof AbortController === "function" ? new AbortController() : null;
      const timer = ctrl ? setTimeout(() => ctrl.abort(), REQUEST_TIMEOUT_MS) : null;
      try {
        const res = await fetchFn(url, {
          ...(options || {}),
          credentials: "same-origin",
          signal: ctrl ? ctrl.signal : undefined,
        });
        if (!res) {
          return { ok: false, error: "network_unreachable", message: mapWifiError("network_unreachable") };
        }
        if (res.status === 401) {
          return { ok: false, status: 401, error: "unauthorized", message: mapWifiError("unauthorized") };
        }
        if (res.status === 404) {
          return { ok: false, status: 404, error: "not_found", message: mapWifiError("not_found") };
        }
        let data = null;
        try {
          data = await res.json();
        } catch {
          return { ok: false, status: res.status, error: "invalid_response", message: mapWifiError("invalid_response") };
        }
        if (!res.ok) {
          const code = data && typeof data.error === "string" ? data.error : "connect_failed";
          return { ok: false, status: res.status, error: code, message: mapWifiError(code), data };
        }
        return { ok: true, status: res.status, data };
      } catch {
        return { ok: false, error: "network_unreachable", message: mapWifiError("network_unreachable") };
      } finally {
        if (timer) clearTimeout(timer);
      }
    }

    async function refreshStatus() {
      const r = await requestJson(STATUS_URL, { method: "GET" });
      if (!r.ok) {
        if (r.error === "not_found" || r.error === "unauthorized") {
          message = r.message;
          messageKind = "err";
        }
        emit();
        return r;
      }
      const parsed = parseStatusResponse(r.data);
      if (!parsed.ok) {
        message = mapWifiError(parsed.error);
        messageKind = "err";
        emit();
        return { ok: false, error: parsed.error, message };
      }
      status = parsed.status;
      if (status.mdns) lastKnownMdns = status.mdns;
      if (status.apSsid) lastKnownApSsid = status.apSsid;
      unreachableCount = 0;
      emit();
      return { ok: true, status: { ...status } };
    }

    async function startScan() {
      if (connecting) {
        return { ok: false, error: "busy", message: mapWifiError("busy") };
      }
      const tok = ++scanToken;
      scanning = true;
      message = "Scanning nearby networks…";
      messageKind = "warn";
      emit();

      const startRes = await requestJson(SCAN_URL, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: "",
      });
      if (tok !== scanToken) return { ok: false, skipped: true };
      if (!startRes.ok) {
        scanning = false;
        message = startRes.message || mapWifiError(startRes.error);
        messageKind = "err";
        emit();
        return startRes;
      }

      const deadline = nowFn() + SCAN_MAX_WAIT_MS;
      while (nowFn() < deadline && tok === scanToken) {
        await sleepFn(scanPollMs);
        if (tok !== scanToken) return { ok: false, skipped: true };
        const pollRes = await requestJson(SCAN_URL, { method: "GET" });
        if (!pollRes.ok) {
          scanning = false;
          message = pollRes.message || mapWifiError(pollRes.error);
          messageKind = "err";
          emit();
          return pollRes;
        }
        const parsed = parseScanResponse(pollRes.data);
        if (!parsed.ok) {
          scanning = false;
          message = mapWifiError(parsed.error);
          messageKind = "err";
          emit();
          return { ok: false, error: parsed.error, message };
        }
        networks = parsed.networks;
        hiddenCount = parsed.hiddenCount;
        if (!parsed.scanning) {
          scanning = false;
          if (parsed.error) {
            message = mapWifiError(parsed.error);
            messageKind = "err";
          } else {
            message = networks.length
              ? `Found ${networks.length} network${networks.length === 1 ? "" : "s"}.`
              : "No visible networks found.";
            messageKind = networks.length ? "ok" : "warn";
          }
          emit();
          return { ok: !parsed.error, networks: [...networks], hiddenCount, error: parsed.error || "" };
        }
        emit();
      }
      if (tok === scanToken) {
        scanning = false;
        message = mapWifiError("scan_timeout");
        messageKind = "err";
        emit();
      }
      return { ok: false, error: "scan_timeout", message: mapWifiError("scan_timeout") };
    }

    async function connect(input) {
      const check = validateCredentials(input);
      if (!check.ok) {
        message = check.message;
        messageKind = "err";
        emit();
        return check;
      }
      if (connecting) {
        return { ok: false, error: "busy", message: mapWifiError("busy") };
      }

      const tok = ++connectToken;
      connecting = true;
      unreachableCount = 0;
      recoveryHint = false;
      message = `Connecting Ryvo to "${check.ssid}"…`;
      messageKind = "warn";
      emit();

      // Send credentials once in transient form body; never store them.
      const body = buildFormBody(check);
      const startRes = await requestJson(CONNECT_URL, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body,
      });
      if (tok !== connectToken) return { ok: false, skipped: true };
      if (!startRes.ok) {
        connecting = false;
        message = startRes.message || mapWifiError(startRes.error);
        messageKind = "err";
        emit();
        return startRes;
      }

      const targetSsid = check.ssid;
      const deadline = nowFn() + CONNECT_MAX_WAIT_MS;
      while (nowFn() < deadline && tok === connectToken) {
        await sleepFn(connectPollMs);
        if (tok !== connectToken) return { ok: false, skipped: true };
        const pollRes = await requestJson(STATUS_URL, { method: "GET" });
        if (!pollRes.ok) {
          if (pollRes.error === "unauthorized" || pollRes.error === "not_found") {
            connecting = false;
            message = pollRes.message;
            messageKind = "err";
            emit();
            return pollRes;
          }
          unreachableCount++;
          if (unreachableCount >= UNREACHABLE_HINT_AFTER) {
            recoveryHint = true;
            message = `Ryvo disconnected from this address while joining "${targetSsid}". It may now be at a new IP address.`;
            messageKind = "warn";
          }
          emit();
          continue;
        }

        const parsed = parseStatusResponse(pollRes.data);
        if (!parsed.ok) continue;
        status = parsed.status;
        if (status.mdns) lastKnownMdns = status.mdns;
        if (status.apSsid) lastKnownApSsid = status.apSsid;
        unreachableCount = 0;
        recoveryHint = false;

        if (status.state === "connecting") {
          message = `Connecting Ryvo to "${targetSsid}"…`;
          messageKind = "warn";
          emit();
          continue;
        }
        if (status.state === "restoring") {
          message = status.error
            ? `${mapWifiError(status.error)} Reconnecting to previous network…`
            : "Restoring previous Wi-Fi network…";
          messageKind = "warn";
          emit();
          continue;
        }
        if (status.lastResult === "connected" && status.connected && status.ssid === targetSsid && status.ip) {
          connecting = false;
          message = `Connected to "${status.ssid}" (${status.ip}). Saved on Ryvo.`;
          messageKind = "ok";
          emit();
          return { ok: true, status: { ...status } };
        }
        if (status.lastResult === "failed") {
          connecting = false;
          const errCode = status.error || "connect_failed";
          message = mapWifiError(errCode);
          messageKind = "err";
          emit();
          return { ok: false, error: errCode, message, status: { ...status } };
        }
        emit();
      }

      if (tok === connectToken) {
        connecting = false;
        recoveryHint = true;
        message = `Stopped waiting for "${targetSsid}" at this address. Check the new address below or retry.`;
        messageKind = "warn";
        emit();
      }
      return { ok: false, error: "timeout", message, recoveryHint: true };
    }

    async function cancel() {
      const res = await requestJson(CANCEL_URL, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: "",
      });
      if (res.ok) {
        message = "Cancelling connection attempt. Restoring previous network…";
        messageKind = "warn";
        emit();
      }
      return res;
    }

    return {
      getSnapshot,
      refreshStatus,
      startScan,
      connect,
      cancel,
    };
  }

  G.RyvoWifi = {
    create,
    STATUS_URL,
    SCAN_URL,
    CONNECT_URL,
    CANCEL_URL,
    validateCredentials,
    buildFormBody,
    parseStatusResponse,
    parseScanResponse,
    signalQuality,
    mapWifiError,
    buildRecoveryUrls,
  };
})(typeof globalThis !== "undefined" ? globalThis : window);
