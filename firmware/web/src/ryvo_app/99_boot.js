// Boot: build, wire, then keep the connection honest (staleness poll + revival hooks).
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
    }, FALLBACK_FIRST_WAIT_MS);

    maybeRefreshWeather();
    setInterval(maybeRefreshWeather, WEATHER_POLL_MS);

    setInterval(() => {
      if (state.timers.length > 0) renderTimers();
    }, TIMER_RENDER_MS);

    setInterval(() => {
      if (state.lastSeen && Date.now() - state.lastSeen > SSE_STALE_MS) {
        setConn("offline", "Connection lost");
        // A zombie stream never fires onerror; recreate it while visible (R1).
        if (document.visibilityState === "visible") kickConnection();
      }
    }, STALE_POLL_MS);

    // Phone unlock / tab return: the stream is often dead without any error.
    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState === "visible") reviveIfStale();
    });
    // Network came back (e.g. Wi-Fi re-associated after being away).
    window.addEventListener("online", () => {
      state.lastSeen = 0;
      kickConnection();
      sequentialFallbackRefresh();
      maybeRefreshWeather();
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
