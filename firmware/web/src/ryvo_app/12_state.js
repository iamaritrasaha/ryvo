// The single mutable app state + the serialized timer-op queue. Everything renders FROM state; only SSE and explicit user actions mutate it.
  function sleep(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
  }

  const storageAvailable = probeStorage();
  const prefersDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
  const savedTheme = safeGet("ryvo_theme", "");
  const voice = Voice.create({ defaultRate: 0.98, defaultPitch: 1.02 });
  const gemini = Gemini.create();
  const memory = Memory.create({ storage: storageAvailable ? window.localStorage : null });
  const sources = Sources.create({ storage: storageAvailable ? window.localStorage : null });
  const wifiMgr = Wifi.create({
    onUpdate: () => {
      if (typeof renderWifiSettings === "function") renderWifiSettings();
    },
  });

  const state = {
    theme: savedTheme === "dark" || savedTheme === "light" ? savedTheme : (prefersDark ? "dark" : "light"),
    view: "room",
    editing: false,
    relays: Array(8).fill(null),
    busy: Array(8).fill(false),
    names: [...DEFAULT_NAMES],
    hidden: Array(8).fill(false),
    draftNames: [...DEFAULT_NAMES],
    draftHidden: Array(8).fill(false),
    chatHistory: loadChatHistory(),
    autoMode: null,
    bmeConnected: null,
    mcpConnected: null,
    temp: null,
    hum: null,
    press: null,
    sensorAt: { temperature: 0, humidity: 0, pressure: 0 },
    mq2: null,
    motion: null,
    rssi: null,
    fanThresh: null,
    motionTimeout: null,
    uptime: null,
    timers: [],
    timersSyncedAt: 0,
    timerSig: "",
    timersBusy: false,
    allBusy: false,
    juneMemory: NLU.createMemory(),
    conn: "connecting",
    lastSeen: 0,
    gotAnyState: false,
    memories: memory.load(),
    routineSlots: Array(6).fill(""),
    routines: Array(6).fill(null),
    routineRunning: null,
    routineQueued: 0,
    timeSynced: null,
    nodeClock: "",
    routineStateAt: 0,
    routineBusy: false,
    rtEditSlot: -1,
    rtDraft: null,
  };

  // Seed Gemini context from persisted chat history (last 6 plain-text messages)
  gemini.setHistory(
    state.chatHistory.slice(-6).map((m) => ({
      role: m.role === "bot" ? "model" : "user",
      text: m.text,
    }))
  );

  // Serialize timer register writes so concurrent taps/commands never interleave
  let timerQueue = Promise.resolve();
  function runTimerOp(fn) {
    const next = timerQueue.then(fn, fn);
    timerQueue = next.catch(() => {});
    return next;
  }

  function disableAllConfirmButtons() {
    document.querySelectorAll(".msg-confirm-row button").forEach((b) => {
      b.disabled = true;
    });
    document.querySelectorAll(".msg-confirm-row").forEach((row) => {
      row.style.opacity = "0.45";
    });
  }

