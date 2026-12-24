((G) => {
  "use strict";

  const KEY = "ryvo_june_memories";
  const MAX_MEMORIES = 50;
  const MAX_CHARS = 300;

  // Credential-like content June must never store (passwords, keys, tokens...).
  // Plain household words like "my keys are in the drawer" stay allowed.
  // B13: a bare "pass" is only refused when digits follow soon after
  // ("my pass is 1234"), so "pass the salt" and "boarding pass" stay allowed.
  const SECRET_RX = new RegExp(
    [
      "\\bpass\\s*words?\\b",
      "\\bpass\\s*codes?\\b",
      "\\bpass\\s*phrases?\\b",
      "\\bpasswd\\b",
      "\\bpwd\\b",
      "\\bpw\\b",
      "\\bpass\\b[^.!?]{0,30}\\d{3,}",
      "\\bpasscode\\b",
      "\\bpassphrase\\b",
      "\\bcredential\\w*\\b",
      "\\bapi[\\s-]?key\\b",
      "\\bsecret\\s+key\\b",
      "\\bprivate\\s+key\\b",
      "\\bssh[\\s-]?key\\b",
      "\\bpgp[\\s-]?key\\b",
      "\\baccess[\\s-]?key\\b",
      "\\bencryption[\\s-]?key\\b",
      "\\btoken\\b",
      "\\botp\\b",
      "\\bpin\\s*(?:code|number|no)?\\b",
      "\\bauth\\s*key\\b",
      "\\bbearer\\b",
      "-----begin",
      "\\bsk-[a-z0-9]{16,}\\b",
      "\\bghp_[a-z0-9]{20,}\\b",
      "\\baka[a-z0-9]{16,}\\b",
      // Bengali / Hindi
      "\u09aa\u09be\u09b8\u0993\u09df\u09be\u09b0\u09cd\u09a1",
      "\u09aa\u09be\u09b8\u0993\u09af\u09bc\u09be\u09b0\u09a1",
      "\u09aa\u09be\u09b8\u0993\u09af\u09bc\u09be\u09b0\u09cd\u09a1",
      "\u09aa\u09be\u0989\u09df\u09be\u09b0\u09a1",
      "\u09aa\u09be\u09b6\u0993\u09df\u09be\u09b0\u09a1",
      "\u092a\u093e\u0938\u0935\u0930\u094d\u0921",
      "\u092a\u093e\u0938\u0935\u0930\u094d\u0921",
      "\u0917\u0941\u092a\u094d\u0924\u0915\u0941\u0902\u091c\u0940",
      "\u0917\u0941\u092a\u094d\u0924\u0915\u0941\u0902\u091c\u0940",
      "\u0917\u0941\u092a\u094d\u0924\u0915\u0941\u0902\u091c\u093c\u0940",
      "\u0915\u0941\u0902\u091c\u0940\\s*(?:\u0939\u0948|\u0939\u0948\u0902)?\\s*(?:\u092a\u093e\u0938\u0935\u0930\u094d\u0921|\u0917\u0941\u092a\u094d\u0924)",
      "\u09aa\u09bf\u09a8\\s*(?:\u0995\u09cb\u09a1|\u09a8\u09ae\u09cd\u09ac\u09b0|\u09a8\u09ae\u09cd\u09ac\u09b0\u09c7\u09b0)",
      "\u09aa\u09bf\u09a8\\s*(?:\u0915\u094b\u0921|\u0928\u0902\u092c\u0930|\u0928\u0902\u092c\u0930)",
    ].join("|"),
    "iu"
  );

  function isSecretText(raw) {
    const s = String(raw || "");
    if (!s.trim()) return false;
    return SECRET_RX.test(s);
  }

  function cleanText(raw) {
    return String(raw || "")
      .replace(/[\u0000-\u001f\u007f]/g, " ")
      .replace(/\s+/g, " ")
      .trim()
      .slice(0, MAX_CHARS);
  }

  function create(opts) {
    const o = opts && typeof opts === "object" ? opts : {};
    const storage =
      "storage" in o ? o.storage : typeof G.localStorage !== "undefined" ? G.localStorage : null;
    let lastError = "";

    function load() {
      if (!storage || typeof storage.getItem !== "function") return [];
      let raw = "";
      try {
        raw = String(storage.getItem(KEY) || "");
      } catch {
        return [];
      }
      if (!raw) return [];
      try {
        const arr = JSON.parse(raw);
        if (!Array.isArray(arr)) return [];
        return arr
          .filter((x) => x && typeof x === "object" && typeof x.text === "string" && x.text.trim())
          .map((x) => ({ text: cleanText(x.text), at: Number.isFinite(x.at) ? x.at : 0 }))
          .slice(-MAX_MEMORIES);
      } catch {
        return [];
      }
    }

    function persist(list) {
      if (!storage || typeof storage.setItem !== "function") {
        lastError = "Browser storage is unavailable.";
        return false;
      }
      try {
        const val = JSON.stringify(list.slice(-MAX_MEMORIES));
        storage.setItem(KEY, val);
        if (storage.getItem(KEY) !== val) {
          lastError = "Browser did not keep the memory.";
          return false;
        }
        return true;
      } catch (err) {
        lastError =
          err && err.name === "QuotaExceededError"
            ? "Browser storage is full."
            : "Browser blocked saving the memory.";
        return false;
      }
    }

    function add(raw) {
      const text = cleanText(raw);
      if (!text) return { ok: false, reason: "empty" };
      if (isSecretText(text)) return { ok: false, reason: "secret" };
      const list = load();
      if (list.length >= MAX_MEMORIES) return { ok: false, reason: "full" };
      list.push({ text, at: Date.now() });
      if (!persist(list)) return { ok: false, reason: "error", error: lastError };
      return { ok: true, text, list };
    }

    function removeAt(idx) {
      const list = load();
      const i = Number.isInteger(idx) ? idx : parseInt(idx, 10);
      if (!Number.isInteger(i) || i < 0 || i >= list.length) return { ok: false, reason: "missing" };
      const removed = list.splice(i, 1)[0];
      if (!persist(list)) return { ok: false, reason: "error", error: lastError };
      return { ok: true, text: removed.text, list };
    }

    function removeLast() {
      const list = load();
      if (!list.length) return { ok: false, reason: "missing" };
      return removeAt(list.length - 1);
    }

    function editAt(idx, raw) {
      const text = cleanText(raw);
      if (!text) return { ok: false, reason: "empty" };
      if (isSecretText(text)) return { ok: false, reason: "secret" };
      const list = load();
      const i = Number.isInteger(idx) ? idx : parseInt(idx, 10);
      if (!Number.isInteger(i) || i < 0 || i >= list.length) return { ok: false, reason: "missing" };
      list[i] = { text, at: Date.now() };
      if (!persist(list)) return { ok: false, reason: "error", error: lastError };
      return { ok: true, text, list };
    }

    function clear() {
      if (!storage || typeof storage.removeItem !== "function") return true;
      try {
        storage.removeItem(KEY);
        return true;
      } catch {
        return false;
      }
    }

    return { load, add, removeAt, removeLast, editAt, clear, isSecretText, get lastError() { return lastError; } };
  }

  G.RyvoMemory = { create, isSecretText, MAX_MEMORIES, MAX_CHARS };
})(typeof globalThis !== "undefined" ? globalThis : window);
