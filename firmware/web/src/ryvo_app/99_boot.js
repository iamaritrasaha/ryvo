  function start() {
    buildUI();
    setTheme(state.theme, false);
    syncVoiceControls();
    syncAiControls();
    renderTelemetry();
    renderPlate();
    renderTimers();
    renderChatHistory();
    wireEvents();
    setupMic();
    startSSE();

    setTimeout(() => {
      if (!state.gotAnyState) sequentialFallbackRefresh();
    }, 4000);

    setInterval(() => {
      if (state.timers.length > 0) renderTimers();
    }, 1000);

    setInterval(() => {
      if (state.lastSeen && Date.now() - state.lastSeen > 30000) {
        setConn("offline", "Connection lost");
        // A zombie stream never fires onerror; recreate it while visible (R1).
        if (document.visibilityState === "visible") kickConnection();
      }
    }, 5000);

    // Phone unlock / tab return: the stream is often dead without any error.
    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState === "visible") reviveIfStale();
    });
    // Network came back (e.g. Wi-Fi re-associated after being away).
    window.addEventListener("online", () => {
      state.lastSeen = 0;
      kickConnection();
      sequentialFallbackRefresh();
    });
    // Page restored from the back/forward cache (typical lock-then-return).
    window.addEventListener("pageshow", (e) => {
      if (e.persisted) {
        state.lastSeen = 0;
        kickConnection();
        sequentialFallbackRefresh();
      }
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", start);
  } else {
    start();
  }
})();
