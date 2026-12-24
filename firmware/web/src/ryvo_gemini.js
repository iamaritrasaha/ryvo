((G) => {
  "use strict";

  const KEY_STORE = "ryvo_gemini_key";
  const MODEL_STORE = "ryvo_gemini_model";
  const DEFAULT_MODEL = "gemini-3.1-flash-lite";
  const BASE_URL = "https://generativelanguage.googleapis.com/v1beta/models";
  const TIMEOUT_MS = 12000;
  const MAX_HISTORY = 6; // 3 user/assistant turns
  const MAX_HIST_CHARS = 360;
  const MAX_TOOL_CALLS = 8;
  const MAX_TOOL_ROUNDS = 2;

  const ALLOWED_TOOLS = Object.freeze([
    "set_switch",
    "all_off",
    "get_status",
    "set_timer",
    "cancel_timer",
  ]);

  const TOOL_DECLARATIONS = Object.freeze([
    {
      name: "set_switch",
      description:
        "Turn a single room switch (channel 1 to 8) on or off. Never use this to turn all 8 switches on at once without user confirmation.",
      parameters: {
        type: "OBJECT",
        properties: {
          channel: {
            type: "INTEGER",
            description: "Switch channel number from 1 to 8.",
          },
          state: {
            type: "STRING",
            enum: ["on", "off"],
            description: "Target switch state: 'on' or 'off'.",
          },
        },
        required: ["channel", "state"],
      },
    },
    {
      name: "all_off",
      description: "Turn off all 8 room switches immediately.",
      parameters: {
        type: "OBJECT",
        properties: {},
      },
    },
    {
      name: "get_status",
      description:
        "Read current room switch states, sensor availability, auto mode, and active ESP32 timers.",
      parameters: {
        type: "OBJECT",
        properties: {},
      },
    },
    {
      name: "set_timer",
      description:
        "Schedule an ESP32 countdown timer (1 to 86400 seconds) to turn a switch or all switches on or off. Target 9 means all 8 switches.",
      parameters: {
        type: "OBJECT",
        properties: {
          target: {
            type: "INTEGER",
            description: "1 to 8 for a single switch, or 9 for all 8 switches.",
          },
          state: {
            type: "STRING",
            enum: ["on", "off"],
            description: "State to apply when the countdown ends: 'on' or 'off'.",
          },
          seconds: {
            type: "INTEGER",
            description: "Countdown duration in whole seconds (1 to 86400).",
          },
        },
        required: ["target", "state", "seconds"],
      },
    },
    {
      name: "cancel_timer",
      description: "Cancel a single switch timer (1 to 8) or all active timers (9).",
      parameters: {
        type: "OBJECT",
        properties: {
          target: {
            type: "INTEGER",
            description: "1 to 8 for a single switch timer, or 9 to cancel all timers.",
          },
        },
        required: ["target"],
      },
    },
  ]);

  function isPlainObj(v) {
    return !!(v && typeof v === "object" && !Array.isArray(v));
  }

  function isIntInRange(v, lo, hi) {
    return typeof v === "number" && Number.isInteger(v) && v >= lo && v <= hi;
  }

  function hasOnlyKeys(obj, allowed) {
    return Object.keys(obj).every((k) => allowed.includes(k));
  }

  function validateToolCall(call) {
    if (!isPlainObj(call) || typeof call.name !== "string") {
      return { ok: false, error: "Malformed tool call." };
    }
    const name = call.name;
    if (!ALLOWED_TOOLS.includes(name)) {
      return { ok: false, error: `Tool '${name}' is not permitted.` };
    }
    const args = call.args === undefined ? {} : call.args;
    if (!isPlainObj(args)) {
      return { ok: false, error: "Tool arguments must be an object." };
    }

    if (name === "set_switch") {
      if (!hasOnlyKeys(args, ["channel", "state"])) {
        return { ok: false, error: "Unexpected arguments for set_switch." };
      }
      if (!isIntInRange(args.channel, 1, 8)) {
        return { ok: false, error: "channel must be an integer from 1 to 8." };
      }
      if (args.state !== "on" && args.state !== "off") {
        return { ok: false, error: "state must be 'on' or 'off'." };
      }
      return {
        ok: true,
        call: { name, args: { channel: args.channel, state: args.state } },
      };
    }

    if (name === "all_off") {
      if (!hasOnlyKeys(args, [])) {
        return { ok: false, error: "all_off takes no arguments." };
      }
      return { ok: true, call: { name, args: {} } };
    }

    if (name === "get_status") {
      if (!hasOnlyKeys(args, [])) {
        return { ok: false, error: "get_status takes no arguments." };
      }
      return { ok: true, call: { name, args: {} } };
    }

    if (name === "set_timer") {
      if (!hasOnlyKeys(args, ["target", "state", "seconds"])) {
        return { ok: false, error: "Unexpected arguments for set_timer." };
      }
      if (!isIntInRange(args.target, 1, 9)) {
        return { ok: false, error: "target must be an integer from 1 to 9." };
      }
      if (args.state !== "on" && args.state !== "off") {
        return { ok: false, error: "state must be 'on' or 'off'." };
      }
      if (!isIntInRange(args.seconds, 1, 86400)) {
        return { ok: false, error: "seconds must be an integer from 1 to 86400." };
      }
      if (args.target === 9 && args.state === "on") {
        return {
          ok: false,
          needsConfirmation: { type: "timer_all_on", seconds: args.seconds },
          error: "Turning all 8 switches on requires on-screen user confirmation.",
        };
      }
      return {
        ok: true,
        call: {
          name,
          args: { target: args.target, state: args.state, seconds: args.seconds },
        },
      };
    }

    if (name === "cancel_timer") {
      if (!hasOnlyKeys(args, ["target"])) {
        return { ok: false, error: "Unexpected arguments for cancel_timer." };
      }
      if (!isIntInRange(args.target, 1, 9)) {
        return { ok: false, error: "target must be an integer from 1 to 9." };
      }
      return { ok: true, call: { name, args: { target: args.target } } };
    }

    return { ok: false, error: "Tool not permitted." };
  }

  function validateToolBatch(rawCalls) {
    if (!Array.isArray(rawCalls)) {
      return { ok: false, validCalls: [], rejected: [], needsConfirmation: null };
    }
    if (rawCalls.length > MAX_TOOL_CALLS) {
      return {
        ok: false,
        validCalls: [],
        rejected: [{ name: "batch", error: `Too many tool calls (max ${MAX_TOOL_CALLS}).` }],
        needsConfirmation: null,
      };
    }

    const validCalls = [];
    const rejected = [];
    let needsConfirmation = null;

    for (const c of rawCalls) {
      const res = validateToolCall(c);
      if (res.ok) {
        validCalls.push(res.call);
      } else {
        rejected.push({ name: c && c.name ? String(c.name) : "unknown", error: res.error });
        if (res.needsConfirmation && !needsConfirmation) {
          needsConfirmation = res.needsConfirmation;
        }
      }
    }

    // Batch-level safety gate: block turning all 8 switches ON via 8 individual calls
    const onSet = new Set();
    for (const vc of validCalls) {
      if (vc.name === "set_switch" && vc.args.state === "on") {
        onSet.add(vc.args.channel);
      }
    }
    if (onSet.size === 8) {
      needsConfirmation = { type: "all_on" };
      const kept = validCalls.filter((vc) => !(vc.name === "set_switch" && vc.args.state === "on"));
      return {
        ok: false,
        validCalls: kept,
        rejected: [
          ...rejected,
          { name: "all_on_gate", error: "Turning all 8 switches on requires on-screen user confirmation." },
        ],
        needsConfirmation,
      };
    }

    // Batch-level safety gate: block scheduling all 8 switches ON via 8 timer calls
    const tmOn = validCalls.filter((vc) => vc.name === "set_timer" && vc.args.state === "on");
    const tmSet = new Set();
    for (const vc of tmOn) {
      if (vc.args.target === 9) {
        for (let ch = 1; ch <= 8; ch++) tmSet.add(ch);
      } else {
        tmSet.add(vc.args.target);
      }
    }
    if (tmSet.size === 8) {
      needsConfirmation = { type: "timer_all_on", seconds: tmOn[0].args.seconds };
      const kept = validCalls.filter((vc) => !(vc.name === "set_timer" && vc.args.state === "on"));
      return {
        ok: false,
        validCalls: kept,
        rejected: [
          ...rejected,
          { name: "timer_all_on_gate", error: "Scheduling all 8 switches on requires on-screen user confirmation." },
        ],
        needsConfirmation,
      };
    }

    return { ok: rejected.length === 0 && !needsConfirmation, validCalls, rejected, needsConfirmation };
  }

  function sanitizeModelId(raw) {
    const s = String(raw || "").trim();
    return /^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$/.test(s) ? s : DEFAULT_MODEL;
  }

  function safeStorageCall(fn) {
    try {
      return fn();
    } catch {
      return undefined;
    }
  }

  function buildSystemInstruction(ctx) {
    const names = Array.isArray(ctx && ctx.names) ? ctx.names : [];
    const mapping = names.map((n, i) => `Channel ${i + 1}: ${String(n || "").slice(0, 22)}`).join(", ");
    const nowStr = ctx && ctx.now instanceof Date ? ctx.now.toString() : "";
    const memories = Array.isArray(ctx && ctx.memories) ? ctx.memories.filter((x) => typeof x === "string" && x.trim()) : [];
    const routines = Array.isArray(ctx && ctx.routines) ? ctx.routines.filter((r) => r && r.name) : [];
    const memText = memories.length
      ? `Things the user asked you to remember (saved in their browser): ${memories.slice(0, 8).map((m) => String(m).slice(0, 120)).join(" | ")}.`
      : "";
    const rtText = routines.length
      ? `Routines the user set up on the device: ${routines.slice(0, 6).map((r) => `${String(r.name).slice(0, 24)}${r.time ? ` (runs ${r.time})` : " (manual)"}`).join(", ")}. You cannot change or run routines; only the user can, from the app.`
      : "";
    return [
      "You are June, a warm, brief, natural room assistant made by Aritra Saha, who goes by Hrik.",
      "Reply in 1 to 3 short plain sentences. Never use emojis, markdown, asterisks, or bullet lists because your replies are read aloud.",
      "You can chat naturally about anything.",
      "Always reply in the same language the user used. If they wrote Hindi or Bengali in native script, reply in that script. If they wrote Hinglish or Banglish (Latin-script Hindi or Bengali), reply in that language using its native script (Devanagari or Bengali).",
      "For room control, you only have the declared functions: set_switch (1-8), all_off, get_status, set_timer, cancel_timer.",
      "Never claim to have changed a switch or timer unless a function call returned ok true.",
      "You cannot change app settings, names, voice settings, API keys, auto mode thresholds, Wi-Fi, or OTA.",
      "You cannot save, change, or delete the user's memories or routines; those are handled locally on their device. Just refer to them naturally when relevant.",
      "If the user asks to turn all 8 switches on (now or with a timer), do not try to bypass confirmation by calling set_switch 8 times. Tell them to tap the on-screen confirmation button.",
      "The MQ-2 gas voltage sensor is an uncalibrated indicator only, not a safety alarm, and controls nothing. Missing sensors must be described as not connected.",
      mapping ? `Current switch labels: ${mapping}.` : "",
      nowStr ? `Local phone time: ${nowStr}.` : "",
      memText,
      rtText,
    ]
      .filter(Boolean)
      .join(" ");
  }

  function mapHttpError(status, bodyText) {
    const lower = String(bodyText || "").toLowerCase();
    if (status === 401 || status === 403 || (status === 400 && (lower.includes("api_key_invalid") || lower.includes("api key")))) {
      return "Your Gemini API key was rejected. Check or replace it in AI settings.";
    }
    if (status === 429) {
      return "Gemini free-tier rate limit reached. Wait a moment and try again. Local switch commands still work.";
    }
    if (status === 404) {
      return "That Gemini model ID was not found. Check the model setting in AI settings.";
    }
    if (status >= 500) {
      return "Gemini is temporarily unavailable. Try again shortly. Local switch commands still work.";
    }
    return `Gemini returned an error (${status}). Local switch commands still work.`;
  }

  function create(opts) {
    const o = opts || {};
    const storage = "storage" in o ? o.storage : (typeof localStorage !== "undefined" ? localStorage : null);
    const fetchFn = "fetchFn" in o ? o.fetchFn : (typeof fetch === "function" ? fetch.bind(G) : null);
    let history = [];
    let aiState = "off"; // off | saved | connected | error
    let lastStorageError = "";
    // Serialized chat turns: two in-flight requests share this closure's
    // history, so concurrent chats must not interleave (R4). Each caller
    // still gets its own result. Local NLU commands never call chat() and
    // are never blocked by this queue.
    let chatQueue = Promise.resolve();

    function getKey() {
      if (!storage) return "";
      return String(safeStorageCall(() => storage.getItem(KEY_STORE)) || "").trim();
    }

    function setKey(raw) {
      const k = String(raw || "").trim();
      lastStorageError = "";
      if (!storage) {
        lastStorageError = "Browser storage is unavailable.";
        return false;
      }
      if (!k) {
        removeKey();
        return true;
      }
      try {
        storage.setItem(KEY_STORE, k);
        if (storage.getItem(KEY_STORE) !== k) {
          lastStorageError = "Browser did not keep the API key.";
          return false;
        }
        aiState = "saved";
        return true;
      } catch (err) {
        lastStorageError = err && err.message ? err.message : "Browser blocked saving the API key.";
        return false;
      }
    }

    function removeKey() {
      history = [];
      aiState = "off";
      lastStorageError = "";
      if (!storage) return true;
      try {
        storage.removeItem(KEY_STORE);
        return storage.getItem(KEY_STORE) === null;
      } catch (err) {
        lastStorageError = err && err.message ? err.message : "Could not remove saved key.";
        return false;
      }
    }

    function getModel() {
      if (!storage) return DEFAULT_MODEL;
      return sanitizeModelId(safeStorageCall(() => storage.getItem(MODEL_STORE)) || DEFAULT_MODEL);
    }

    function setModel(raw) {
      const m = sanitizeModelId(raw);
      lastStorageError = "";
      if (storage) {
        try {
          storage.setItem(MODEL_STORE, m);
          if (storage.getItem(MODEL_STORE) !== m) {
            lastStorageError = "Browser did not keep the model choice.";
          }
        } catch (err) {
          lastStorageError = err && err.message ? err.message : "Browser blocked saving the model choice.";
        }
      }
      return m;
    }

    function getAiStatus() {
      if (!hasKey()) return "off";
      return aiState === "off" ? "saved" : aiState;
    }

    function getLastStorageError() {
      return lastStorageError;
    }

    function hasKey() {
      return getKey().length > 0;
    }

    function clearHistory() {
      history = [];
    }

    function getHistory() {
      return history.map((h) => ({ role: h.role, text: h.text }));
    }

    function setHistory(entries) {
      if (!Array.isArray(entries)) {
        history = [];
        return;
      }
      history = entries
        .filter((h) => h && (h.role === "user" || h.role === "model") && typeof h.text === "string" && h.text.trim())
        .map((h) => ({ role: h.role, text: h.text.trim().slice(0, MAX_HIST_CHARS) }))
        .slice(-MAX_HISTORY);
    }

    function pushHistory(role, text) {
      const clean = String(text || "").trim().slice(0, MAX_HIST_CHARS);
      if (!clean) return;
      history.push({ role, text: clean });
      if (history.length > MAX_HISTORY) {
        history = history.slice(history.length - MAX_HISTORY);
      }
    }

    async function callApi(key, model, contents, systemText) {
      if (!fetchFn) {
        throw new Error("Network requests are not available in this browser.");
      }
      const ctrl = typeof AbortController === "function" ? new AbortController() : null;
      const timer = ctrl ? setTimeout(() => ctrl.abort(), TIMEOUT_MS) : null;
      try {
        const res = await fetchFn(`${BASE_URL}/${encodeURIComponent(model)}:generateContent`, {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "x-goog-api-key": key,
          },
          body: JSON.stringify({
            systemInstruction: { parts: [{ text: systemText }] },
            contents,
            tools: [{ functionDeclarations: TOOL_DECLARATIONS }],
            generationConfig: {
              temperature: 0.6,
              maxOutputTokens: 220,
            },
          }),
          signal: ctrl ? ctrl.signal : undefined,
        });
        const text = await res.text();
        if (!res.ok) {
          throw new Error(mapHttpError(res.status, text));
        }
        let data;
        try {
          data = JSON.parse(text);
        } catch {
          throw new Error("Received an unreadable response from Gemini.");
        }
        return data;
      } catch (err) {
        if (err && err.name === "AbortError") {
          throw new Error("Gemini took too long to respond. Local switch commands still work.");
        }
        if (err && err.message && /^(Your Gemini API key|Gemini free-tier|That Gemini model|Gemini is temporarily|Gemini returned|Received an unreadable|Network requests)/.test(err.message)) {
          throw err;
        }
        throw new Error("Could not reach Gemini. Check your internet connection. Local switch commands still work.");
      } finally {
        if (timer) clearTimeout(timer);
      }
    }

    function chat(userText, ctx, runTool) {
      const p = chatQueue.then(() => doChat(userText, ctx, runTool));
      chatQueue = p.catch(() => {});
      return p;
    }

    async function doChat(userText, ctx, runTool) {
      const msg = String(userText || "").trim().slice(0, 400);
      if (!msg) return { ok: false, error: "Say or type a message first.", reply: "", needsConfirmation: null };
      const key = getKey();
      if (!key) {
        return {
          ok: false,
          error: "No Gemini API key saved.",
          reply: "Add your free Gemini API key in AI settings to chat about anything.",
          needsConfirmation: null,
        };
      }
      const model = getModel();
      const systemText = buildSystemInstruction(ctx);

      const contents = history.map((h) => ({
        role: h.role,
        parts: [{ text: h.text }],
      }));
      contents.push({ role: "user", parts: [{ text: msg }] });

      let pendingConfirm = null;
      let finalReply = "";
      let toolErrors = [];

      try {
        for (let round = 0; round <= MAX_TOOL_ROUNDS; round++) {
          const data = await callApi(key, model, contents, systemText);
          const cand = data && Array.isArray(data.candidates) ? data.candidates[0] : null;
          const modelContent = cand && cand.content && Array.isArray(cand.content.parts) ? cand.content : null;
          if (!modelContent) {
            finalReply = "I did not get a clear reply back. Could you try asking that differently?";
            break;
          }

          const fnCalls = modelContent.parts
            .filter((p) => p && isPlainObj(p.functionCall))
            .map((p) => p.functionCall);
          const textParts = modelContent.parts
            .filter((p) => p && typeof p.text === "string")
            .map((p) => p.text.trim())
            .filter(Boolean);

          if (fnCalls.length === 0) {
            finalReply = textParts.join(" ").trim() || "Done.";
            break;
          }

          // Preserve full candidate content verbatim (keeps Gemini 3.x thoughtSignature intact!)
          contents.push(modelContent);

          const batch = validateToolBatch(fnCalls);
          if (batch.needsConfirmation && !pendingConfirm) {
            pendingConfirm = batch.needsConfirmation;
          }

          // If batch triggered all-ON confirmation, execute ZERO tool calls from that batch
          const fnResponses = [];
          if (batch.needsConfirmation) {
            for (const fc of fnCalls) {
              fnResponses.push({
                functionResponse: {
                  name: typeof fc.name === "string" ? fc.name : "unknown",
                  response: {
                    ok: false,
                    needs_user_confirmation: true,
                    message: "Do not execute. Ask the user to tap the on-screen confirmation button to turn all 8 switches on.",
                  },
                },
              });
            }
            contents.push({ role: "user", parts: fnResponses });
            const dText = G.RyvoNLU && G.RyvoNLU.formatDuration
              ? G.RyvoNLU.formatDuration(batch.needsConfirmation.seconds)
              : `${batch.needsConfirmation.seconds} seconds`;
            finalReply = batch.needsConfirmation.type === "timer_all_on"
              ? `Turning all 8 switches on in ${dText} needs your confirmation. Tap the button below.`
              : "Turning all 8 switches on needs your confirmation. Tap the button below.";
            break;
          }

          for (let i = 0; i < fnCalls.length; i++) {
            const raw = fnCalls[i];
            const check = validateToolCall(raw);
            if (!check.ok) {
              fnResponses.push({
                functionResponse: {
                  name: typeof raw.name === "string" ? raw.name : "unknown",
                  response: { ok: false, error: check.error },
                },
              });
              toolErrors.push(check.error);
              continue;
            }
            let execRes;
            try {
              execRes = await runTool(check.call);
            } catch (err) {
              execRes = { ok: false, error: err && err.message ? err.message : "Action failed." };
            }
            if (!execRes || execRes.ok === false) {
              toolErrors.push((execRes && execRes.error) || "Action failed.");
            }
            fnResponses.push({
              functionResponse: {
                name: check.call.name,
                response: execRes || { ok: false, error: "No result." },
              },
            });
          }

          if (round === MAX_TOOL_ROUNDS) {
            finalReply = toolErrors.length
              ? `Something went wrong. ${toolErrors[0]}`
              : (textParts.join(" ").trim() || "All set.");
            break;
          }

          // Use role "user" for functionResponse parts per Gemini REST v1beta spec
          contents.push({ role: "user", parts: fnResponses });
        }
      } catch (err) {
        aiState = "error";
        const emsg = err && err.message ? err.message : "Could not reach Gemini.";
        return { ok: false, error: emsg, reply: emsg, needsConfirmation: pendingConfirm };
      }

      aiState = "connected";
      pushHistory("user", msg);
      pushHistory("model", finalReply);
      return {
        ok: true,
        reply: finalReply,
        needsConfirmation: pendingConfirm,
        error: null,
      };
    }

    return {
      getKey,
      setKey,
      removeKey,
      hasKey,
      getModel,
      setModel,
      clearHistory,
      getHistory,
      setHistory,
      getAiStatus,
      getLastStorageError,
      chat,
    };
  }

  G.RyvoGemini = {
    create,
    validateToolCall,
    validateToolBatch,
    TOOL_DECLARATIONS,
    ALLOWED_TOOLS,
    DEFAULT_MODEL,
  };
})(typeof globalThis !== "undefined" ? globalThis : window);
