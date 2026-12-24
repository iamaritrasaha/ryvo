// Verified localStorage + the name/hidden-mask codec. Writes are read back because a silent storage failure would look like a saved setting that isn't there.
  // Verified localStorage helpers: never swallow write errors silently
  function probeStorage() {
    try {
      const k = "__ryvo_probe__";
      localStorage.setItem(k, "1");
      const ok = localStorage.getItem(k) === "1";
      localStorage.removeItem(k);
      return ok;
    } catch {
      return false;
    }
  }

  function safeGet(key, fallback) {
    try {
      const v = localStorage.getItem(key);
      return v === null ? fallback : v;
    } catch {
      return fallback;
    }
  }

  function saveLocalVerified(key, val) {
    try {
      localStorage.setItem(key, val);
      if (localStorage.getItem(key) !== val) {
        return { ok: false, error: "Browser did not keep this setting." };
      }
      return { ok: true };
    } catch (err) {
      return {
        ok: false,
        error: err && err.name === "QuotaExceededError"
          ? "Browser storage is full."
          : "Browser blocked saving settings.",
      };
    }
  }

  function cleanSwitchName(raw, idx) {
    return String(raw || "").replace(/\|/g, " ").trim().slice(0, 22) || DEFAULT_NAMES[idx];
  }

  function parseNamesStr(raw) {
    if (typeof raw !== "string" || !raw.trim()) return [...DEFAULT_NAMES];
    const parts = raw.split("|");
    return DEFAULT_NAMES.map((def, i) => cleanSwitchName(parts[i] || def, i));
  }

  function namesToStr(arr) {
    return arr.map((s, i) => cleanSwitchName(s, i)).join("|");
  }

  function maskToHidden(mask) {
    const m = Number.isFinite(mask) ? (Math.round(mask) & 255) : 0;
    return Array.from({ length: 8 }, (_, i) => Boolean(m & (1 << i)));
  }

  function hiddenToMask(arr) {
    let m = 0;
    for (let i = 0; i < SWITCH_COUNT; i++) {
      if (arr[i]) m |= (1 << i);
    }
    return m;
  }

  function loadChatHistory() {
    try {
      const raw = safeGet(CHAT_KEY, "");
      if (!raw) return [];
      const arr = JSON.parse(raw);
      if (!Array.isArray(arr)) return [];
      return arr
        .filter((m) => m && (m.role === "user" || m.role === "bot") && typeof m.text === "string" && m.text.trim())
        .map((m) => ({ role: m.role, text: m.text.slice(0, 600) }))
        .slice(-MAX_CHAT_HISTORY);
    } catch {
      return [];
    }
  }

  function ensureHeadTags() {
    document.title = "Ryvo · Room 1";
    if (!document.querySelector('meta[name="viewport"]')) {
      const vp = document.createElement("meta");
      vp.name = "viewport";
      vp.content = "width=device-width,initial-scale=1,viewport-fit=cover";
      document.head.appendChild(vp);
    }
    if (!document.querySelector('meta[name="theme-color"]')) {
      const tc = document.createElement("meta");
      tc.name = "theme-color";
      tc.id = "ryvo-theme-color";
      document.head.appendChild(tc);
    }
  }

