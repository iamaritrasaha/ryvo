((G) => {
  "use strict";

  const PREFS_KEY = "ryvo_data_sources_prefs";
  const CACHE_KEY = "ryvo_weather_cache";
  const OPEN_METEO_URL = "https://api.open-meteo.com/v1/forecast";
  const REFRESH_INTERVAL_MS = 15 * 60 * 1000;
  const WEATHER_FRESH_MS = 30 * 60 * 1000;
  const PHYSICAL_FRESH_MS = 90 * 1000;
  const FETCH_TIMEOUT_MS = 10 * 1000;
  const MIN_MANUAL_GAP_MS = 10 * 1000;
  const MAX_FUTURE_SKEW_MS = 10 * 60 * 1000;

  const BME_MODES = Object.freeze([
    "bme280",
    "phone_weather",
    "auto",
    "prefer_bme280",
    "prefer_phone",
  ]);
  const WEATHER_ONLY_MODES = Object.freeze(["phone_weather", "off"]);

  const MODE_LABELS = Object.freeze({
    bme280: "BME280 (only)",
    phone_weather: "Phone · Weather API (only)",
    auto: "Automatic (BME280 first)",
    prefer_bme280: "Prefer BME280 (fallback)",
    prefer_phone: "Prefer Weather API (fallback)",
    off: "Off",
  });

  const PARAMS = Object.freeze([
    Object.freeze({
      key: "temperature",
      label: "Temperature",
      shortLabel: "Temp",
      unit: "°C",
      decimals: 1,
      min: -60,
      max: 65,
      hasPhysical: true,
      apiField: "temperature_2m",
      expectedUnits: Object.freeze(["°C", "C"]),
      defaultMode: "bme280",
      allowedModes: BME_MODES,
    }),
    Object.freeze({
      key: "humidity",
      label: "Humidity",
      shortLabel: "Humidity",
      unit: "%",
      decimals: 0,
      min: 0,
      max: 100,
      hasPhysical: true,
      apiField: "relative_humidity_2m",
      expectedUnits: Object.freeze(["%"]),
      defaultMode: "bme280",
      allowedModes: BME_MODES,
    }),
    Object.freeze({
      key: "pressure",
      label: "Pressure",
      shortLabel: "Pressure",
      unit: "hPa",
      decimals: 0,
      min: 300,
      max: 1150,
      hasPhysical: true,
      apiField: "surface_pressure",
      expectedUnits: Object.freeze(["hPa"]),
      defaultMode: "bme280",
      allowedModes: BME_MODES,
    }),
    Object.freeze({
      key: "wind_speed",
      label: "Wind Speed",
      shortLabel: "Wind Speed",
      unit: "km/h",
      decimals: 1,
      min: 0,
      max: 410,
      hasPhysical: false,
      apiField: "wind_speed_10m",
      expectedUnits: Object.freeze(["km/h"]),
      defaultMode: "phone_weather",
      allowedModes: WEATHER_ONLY_MODES,
    }),
    Object.freeze({
      key: "wind_direction",
      label: "Wind Direction",
      shortLabel: "Wind Dir",
      unit: "°",
      decimals: 0,
      min: 0,
      max: 360,
      hasPhysical: false,
      apiField: "wind_direction_10m",
      expectedUnits: Object.freeze(["°"]),
      defaultMode: "phone_weather",
      allowedModes: WEATHER_ONLY_MODES,
    }),
    Object.freeze({
      key: "uv_index",
      label: "UV Index",
      shortLabel: "UV Index",
      unit: "",
      decimals: 1,
      min: 0,
      max: 20,
      hasPhysical: false,
      apiField: "uv_index",
      expectedUnits: Object.freeze([""]),
      defaultMode: "phone_weather",
      allowedModes: WEATHER_ONLY_MODES,
    }),
    Object.freeze({
      key: "rain_probability",
      label: "Rain Probability",
      shortLabel: "Rain Prob",
      unit: "%",
      decimals: 0,
      min: 0,
      max: 100,
      hasPhysical: false,
      apiField: "precipitation_probability",
      expectedUnits: Object.freeze(["%"]),
      defaultMode: "phone_weather",
      allowedModes: WEATHER_ONLY_MODES,
    }),
  ]);

  const PARAM_BY_KEY = Object.freeze(
    PARAMS.reduce((acc, p) => {
      acc[p.key] = p;
      return acc;
    }, Object.create(null))
  );

  const COMPASS = Object.freeze(["N", "NE", "E", "SE", "S", "SW", "W", "NW"]);

  function isValidNum(v) {
    return typeof v === "number" && Number.isFinite(v);
  }

  function isValidReadingValue(paramKey, v) {
    const def = PARAM_BY_KEY[paramKey];
    if (!def || !isValidNum(v)) return false;
    return v >= def.min && v <= def.max;
  }

  function isValidTimestamp(ts, nowMs) {
    if (!isValidNum(ts) || ts <= 0) return false;
    const now = isValidNum(nowMs) ? nowMs : Date.now();
    return ts <= now + MAX_FUTURE_SKEW_MS;
  }

  function parseCoord(raw, lo, hi) {
    if (typeof raw === "number") {
      return Number.isFinite(raw) && raw >= lo && raw <= hi ? raw : null;
    }
    if (typeof raw !== "string") return null;
    const s = raw.trim();
    if (!s) return null;
    const n = Number(s);
    return Number.isFinite(n) && n >= lo && n <= hi ? n : null;
  }

  function normalizeCoords(latRaw, lonRaw) {
    const lat = parseCoord(latRaw, -90, 90);
    const lon = parseCoord(lonRaw, -180, 180);
    if (lat === null || lon === null) return null;
    return {
      lat: Math.round(lat * 10000) / 10000,
      lon: Math.round(lon * 10000) / 10000,
    };
  }

  function coordsMatch(a, b) {
    if (!a || !b) return false;
    return Math.abs(a.lat - b.lat) < 0.001 && Math.abs(a.lon - b.lon) < 0.001;
  }

  function defaultModes() {
    const modes = {};
    for (const p of PARAMS) modes[p.key] = p.defaultMode;
    return modes;
  }

  function sanitizeModes(rawModes) {
    const out = defaultModes();
    if (!rawModes || typeof rawModes !== "object" || Array.isArray(rawModes)) return out;
    for (const p of PARAMS) {
      const m = rawModes[p.key];
      if (typeof m === "string" && p.allowedModes.includes(m)) {
        out[p.key] = m;
      }
    }
    return out;
  }

  function buildOpenMeteoUrl(coords) {
    const fields = PARAMS.map((p) => p.apiField).join(",");
    const q = [
      `latitude=${encodeURIComponent(String(coords.lat))}`,
      `longitude=${encodeURIComponent(String(coords.lon))}`,
      `current=${encodeURIComponent(fields)}`,
      "temperature_unit=celsius",
      "wind_speed_unit=kmh",
      "timeformat=unixtime",
      "timezone=auto",
    ].join("&");
    return `${OPEN_METEO_URL}?${q}`;
  }

  function parseOpenMeteoResponse(data, nowMs) {
    const now = isValidNum(nowMs) ? nowMs : Date.now();
    if (!data || typeof data !== "object" || Array.isArray(data)) {
      return { ok: false, error: "Malformed weather response." };
    }
    if (data.error) {
      const reason = typeof data.reason === "string" && data.reason.trim()
        ? data.reason.trim().slice(0, 120)
        : "Weather provider returned an error.";
      return { ok: false, error: reason };
    }
    const cur = data.current;
    if (!cur || typeof cur !== "object" || Array.isArray(cur)) {
      return { ok: false, error: "Weather response missing current measurements." };
    }
    const units = data.current_units && typeof data.current_units === "object" ? data.current_units : null;

    let obsTs = now;
    if (isValidNum(cur.time) && cur.time > 0) {
      const candidateMs = cur.time * 1000;
      if (isValidTimestamp(candidateMs, now)) obsTs = candidateMs;
    }

    const readings = {};
    const rejected = [];
    for (const p of PARAMS) {
      if (units && Object.prototype.hasOwnProperty.call(units, p.apiField)) {
        const u = typeof units[p.apiField] === "string" ? units[p.apiField].trim() : "";
        if (u && !p.expectedUnits.includes(u)) {
          readings[p.key] = null;
          rejected.push(p.key);
          continue;
        }
      }
      const rawVal = cur[p.apiField];
      if (!isValidReadingValue(p.key, rawVal)) {
        readings[p.key] = null;
        if (rawVal !== undefined && rawVal !== null) rejected.push(p.key);
        continue;
      }
      readings[p.key] = {
        value: rawVal,
        unit: p.unit,
        timestamp: obsTs,
        fetchedAt: now,
      };
    }

    const validCount = PARAMS.reduce((n, p) => n + (readings[p.key] ? 1 : 0), 0);
    if (validCount === 0) {
      return { ok: false, error: "No valid weather readings in response.", readings, rejected };
    }
    return { ok: true, fetchedAt: now, timestamp: obsTs, readings, rejected, validCount };
  }

  function makeUnavailable(paramKey, reason, opts) {
    const def = PARAM_BY_KEY[paramKey];
    const o = opts || {};
    return {
      parameter: paramKey,
      value: null,
      unit: def ? def.unit : "",
      source: "none",
      sourceLabel: reason === "disabled" ? "Off" : "Unavailable",
      environment: "none",
      timestamp: 0,
      fetchedAt: 0,
      isEstimated: false,
      isStale: Boolean(o.isStale),
      isCached: Boolean(o.isCached),
      isFallback: Boolean(o.isFallback),
      available: false,
      reason: reason || "unavailable",
      lastKnown: o.lastKnown || null,
    };
  }

  function makeReading(paramKey, props) {
    const def = PARAM_BY_KEY[paramKey];
    return {
      parameter: paramKey,
      value: props.value,
      unit: def ? def.unit : (props.unit || ""),
      source: props.source,
      sourceLabel: props.sourceLabel,
      environment: props.environment,
      timestamp: props.timestamp || 0,
      fetchedAt: props.fetchedAt || 0,
      isEstimated: Boolean(props.isEstimated),
      isStale: Boolean(props.isStale),
      isCached: Boolean(props.isCached),
      isFallback: Boolean(props.isFallback),
      available: Boolean(props.available),
      reason: props.reason || "",
      lastKnown: props.lastKnown || null,
    };
  }

  function compassDir(deg) {
    if (!isValidNum(deg)) return "";
    const norm = ((deg % 360) + 360) % 360;
    return COMPASS[Math.round(norm / 45) % 8];
  }

  function formatValue(reading) {
    if (!reading || !reading.available || !isValidNum(reading.value)) return "—";
    const def = PARAM_BY_KEY[reading.parameter];
    if (!def) return String(reading.value);
    const num = def.decimals === 0 ? String(Math.round(reading.value)) : reading.value.toFixed(def.decimals);
    if (reading.parameter === "wind_direction") {
      return `${num}° ${compassDir(reading.value)}`.trim();
    }
    if (def.unit === "°C" || def.unit === "%") return `${num}${def.unit}`;
    return def.unit ? `${num} ${def.unit}` : num;
  }

  function formatAge(tsMs, nowMs) {
    if (!isValidNum(tsMs) || tsMs <= 0) return "";
    const now = isValidNum(nowMs) ? nowMs : Date.now();
    const sec = Math.max(0, Math.floor((now - tsMs) / 1000));
    if (sec < 60) return "just now";
    const min = Math.floor(sec / 60);
    if (min < 60) return `${min}m ago`;
    const hr = Math.floor(min / 60);
    return `${hr}h ${min % 60}m ago`;
  }

  function describeSource(reading) {
    if (!reading) return "Unavailable";
    if (!reading.available) {
      if (reading.reason === "disabled") return "Off";
      if (reading.reason === "stale" && reading.isCached) return "Cached · Stale";
      return "Unavailable";
    }
    const env = reading.environment === "indoor" ? "Indoor" : (reading.environment === "outdoor" ? "Outdoor" : "");
    const parts = [reading.sourceLabel];
    if (env) parts.push(env);
    if (reading.isCached) parts.push("Cached");
    return parts.join(" · ");
  }

  function create(opts) {
    const o = opts && typeof opts === "object" ? opts : {};
    const storage = "storage" in o ? o.storage : (typeof G.localStorage !== "undefined" ? G.localStorage : null);
    const fetchFn = "fetchFn" in o ? o.fetchFn : (typeof G.fetch === "function" ? G.fetch.bind(G) : null);
    const nowFn = typeof o.nowFn === "function" ? o.nowFn : () => Date.now();
    const isOnlineFn = typeof o.isOnlineFn === "function"
      ? o.isOnlineFn
      : () => (typeof G.navigator !== "undefined" && typeof G.navigator.onLine === "boolean" ? G.navigator.onLine : true);
    const isSecureFn = typeof o.isSecureFn === "function"
      ? o.isSecureFn
      : () => (typeof G.isSecureContext === "boolean" ? G.isSecureContext : false);
    const geoObj = "geolocation" in o
      ? o.geolocation
      : (typeof G.navigator !== "undefined" ? G.navigator.geolocation : null);

    let lastStorageError = "";
    let inFlight = false;
    let lastAttemptAt = 0;
    let lastError = "";
    let lastErrorKind = "";
    let liveWeather = null;   // { fetchedAt, coords, readings }
    let cachedWeather = null; // { fetchedAt, coords, readings }

    function safeRead(key) {
      if (!storage || typeof storage.getItem !== "function") return "";
      try {
        return String(storage.getItem(key) || "");
      } catch {
        return "";
      }
    }

    function safeWrite(key, val) {
      lastStorageError = "";
      if (!storage || typeof storage.setItem !== "function") {
        lastStorageError = "Browser storage is unavailable.";
        return { ok: false, error: lastStorageError };
      }
      try {
        storage.setItem(key, val);
        if (storage.getItem(key) !== val) {
          lastStorageError = "Browser did not keep this setting.";
          return { ok: false, error: lastStorageError };
        }
        return { ok: true };
      } catch (err) {
        lastStorageError = err && err.name === "QuotaExceededError"
          ? "Browser storage is full."
          : "Browser blocked saving settings.";
        return { ok: false, error: lastStorageError };
      }
    }

    function safeRemove(key) {
      if (!storage || typeof storage.removeItem !== "function") return;
      try { storage.removeItem(key); } catch {}
    }

    function loadPrefs() {
      const raw = safeRead(PREFS_KEY);
      if (!raw) {
        return { modes: defaultModes(), location: null, locationSource: "none" };
      }
      try {
        const parsed = JSON.parse(raw);
        if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
          return { modes: defaultModes(), location: null, locationSource: "none" };
        }
        const modes = sanitizeModes(parsed.modes);
        const loc = parsed.location && typeof parsed.location === "object"
          ? normalizeCoords(parsed.location.lat, parsed.location.lon)
          : null;
        const locSrc = loc && (parsed.locationSource === "geolocation" || parsed.locationSource === "manual")
          ? parsed.locationSource
          : (loc ? "manual" : "none");
        return { modes, location: loc, locationSource: locSrc };
      } catch {
        return { modes: defaultModes(), location: null, locationSource: "none" };
      }
    }

    function loadCache(activeLocation) {
      if (!activeLocation) return null;
      const raw = safeRead(CACHE_KEY);
      if (!raw) return null;
      try {
        const parsed = JSON.parse(raw);
        if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return null;
        const coords = parsed.coords ? normalizeCoords(parsed.coords.lat, parsed.coords.lon) : null;
        if (!coordsMatch(coords, activeLocation)) return null;
        if (!parsed.readings || typeof parsed.readings !== "object") return null;
        const now = nowFn();
        const fetchedAt = isValidTimestamp(parsed.fetchedAt, now) ? parsed.fetchedAt : 0;
        const readings = {};
        let count = 0;
        for (const p of PARAMS) {
          const item = parsed.readings[p.key];
          if (!item || typeof item !== "object") {
            readings[p.key] = null;
            continue;
          }
          if (!isValidReadingValue(p.key, item.value)) {
            readings[p.key] = null;
            continue;
          }
          const ts = isValidTimestamp(item.timestamp, now) ? item.timestamp : fetchedAt;
          const fa = isValidTimestamp(item.fetchedAt, now) ? item.fetchedAt : fetchedAt;
          if (!ts || !fa) {
            readings[p.key] = null;
            continue;
          }
          readings[p.key] = { value: item.value, unit: p.unit, timestamp: ts, fetchedAt: fa };
          count++;
        }
        return count > 0 ? { coords, fetchedAt, readings } : null;
      } catch {
        return null;
      }
    }

    const prefs = loadPrefs();
    cachedWeather = loadCache(prefs.location);

    function savePrefs() {
      return safeWrite(PREFS_KEY, JSON.stringify(prefs));
    }

    function saveCache(payload) {
      if (!payload) {
        safeRemove(CACHE_KEY);
        return;
      }
      safeWrite(CACHE_KEY, JSON.stringify(payload));
    }

    function getPrefs() {
      return {
        modes: { ...prefs.modes },
        location: prefs.location ? { ...prefs.location } : null,
        locationSource: prefs.locationSource,
      };
    }

    function setMode(paramKey, mode) {
      const def = PARAM_BY_KEY[paramKey];
      if (!def) return { ok: false, error: `Unknown parameter: ${paramKey}` };
      if (!def.allowedModes.includes(mode)) {
        return { ok: false, error: `Unsupported source "${mode}" for ${def.label}.` };
      }
      prefs.modes[paramKey] = mode;
      const res = savePrefs();
      return res.ok ? { ok: true, mode } : res;
    }

    function setLocation(latRaw, lonRaw, sourceLabel) {
      const coords = normalizeCoords(latRaw, lonRaw);
      if (!coords) {
        return { ok: false, error: "Enter valid latitude (-90 to 90) and longitude (-180 to 180)." };
      }
      const changed = !coordsMatch(prefs.location, coords);
      prefs.location = coords;
      prefs.locationSource = sourceLabel === "geolocation" ? "geolocation" : "manual";
      if (changed) {
        liveWeather = null;
        cachedWeather = null;
        lastError = "";
        lastErrorKind = "";
        lastAttemptAt = 0;
        saveCache(null);
      }
      const res = savePrefs();
      return res.ok ? { ok: true, location: { ...coords }, changed } : res;
    }

    function clearLocation() {
      prefs.location = null;
      prefs.locationSource = "none";
      liveWeather = null;
      cachedWeather = null;
      lastError = "";
      lastErrorKind = "";
      lastAttemptAt = 0;
      saveCache(null);
      return savePrefs();
    }

    function needsWeather() {
      return PARAMS.some((p) => {
        const m = prefs.modes[p.key];
        return m === "phone_weather" || m === "auto" || m === "prefer_bme280" || m === "prefer_phone";
      });
    }

    function shouldAutoRefresh() {
      if (!prefs.location || !needsWeather()) return false;
      if (inFlight || !isOnlineFn()) return false;
      const now = nowFn();
      const last = liveWeather ? liveWeather.fetchedAt : (cachedWeather ? cachedWeather.fetchedAt : 0);
      if (lastAttemptAt && now - lastAttemptAt < REFRESH_INTERVAL_MS) return false;
      if (last && now - last < REFRESH_INTERVAL_MS) return false;
      return true;
    }

    function getPhysicalCandidate(paramKey, physicalSnap, now) {
      const def = PARAM_BY_KEY[paramKey];
      if (!def || !def.hasPhysical) {
        return makeUnavailable(paramKey, "unsupported");
      }
      const snap = physicalSnap && typeof physicalSnap === "object" ? physicalSnap : {};
      const connected = snap.bmeConnected;
      if (connected === null || connected === undefined) {
        return makeUnavailable(paramKey, "connecting");
      }
      if (connected !== true) {
        return makeUnavailable(paramKey, "disconnected");
      }
      const rawVal = snap[paramKey];
      if (rawVal === null || rawVal === undefined) {
        return makeUnavailable(paramKey, "missing");
      }
      if (!isValidReadingValue(paramKey, rawVal)) {
        return makeUnavailable(paramKey, "invalid");
      }
      const ts = snap.timestamps && isValidNum(snap.timestamps[paramKey]) ? snap.timestamps[paramKey] : 0;
      if (!isValidTimestamp(ts, now)) {
        return makeUnavailable(paramKey, "missing");
      }
      const isStale = now - ts > PHYSICAL_FRESH_MS;
      if (isStale) {
        const staleObj = makeReading(paramKey, {
          value: rawVal,
          source: "bme280",
          sourceLabel: "BME280",
          environment: "indoor",
          timestamp: ts,
          fetchedAt: 0,
          isEstimated: false,
          isStale: true,
          isCached: false,
          available: false,
          reason: "stale",
        });
        return makeUnavailable(paramKey, "stale", { isStale: true, lastKnown: staleObj });
      }
      return makeReading(paramKey, {
        value: rawVal,
        source: "bme280",
        sourceLabel: "BME280",
        environment: "indoor",
        timestamp: ts,
        fetchedAt: 0,
        isEstimated: false,
        isStale: false,
        isCached: false,
        available: true,
        reason: "",
      });
    }

    function getWeatherCandidate(paramKey, now) {
      if (!prefs.location) {
        return makeUnavailable(paramKey, "no_location");
      }
      const liveItem = liveWeather && liveWeather.readings ? liveWeather.readings[paramKey] : null;
      const cacheItem = cachedWeather && cachedWeather.readings ? cachedWeather.readings[paramKey] : null;
      const chosen = liveItem
        ? { item: liveItem, isCached: false }
        : (cacheItem ? { item: cacheItem, isCached: true } : null);

      if (!chosen) {
        const reason = !isOnlineFn() ? "offline" : (lastError ? "error" : "missing");
        return makeUnavailable(paramKey, reason);
      }

      const { item, isCached } = chosen;
      if (!isValidReadingValue(paramKey, item.value)) {
        return makeUnavailable(paramKey, "invalid");
      }
      const ts = item.timestamp;
      const fa = item.fetchedAt;
      const fresh = isValidTimestamp(ts, now)
        && isValidTimestamp(fa, now)
        && (now - ts) <= WEATHER_FRESH_MS
        && (now - fa) <= WEATHER_FRESH_MS;

      if (!fresh) {
        const staleObj = makeReading(paramKey, {
          value: item.value,
          source: "phone_weather",
          sourceLabel: "Phone · Weather API",
          environment: "outdoor",
          timestamp: ts,
          fetchedAt: fa,
          isEstimated: true,
          isStale: true,
          isCached: true,
          available: false,
          reason: "stale",
        });
        return makeUnavailable(paramKey, "stale", { isStale: true, isCached: true, lastKnown: staleObj });
      }

      return makeReading(paramKey, {
        value: item.value,
        source: "phone_weather",
        sourceLabel: "Phone · Weather API",
        environment: "outdoor",
        timestamp: ts,
        fetchedAt: fa,
        isEstimated: true,
        isStale: false,
        isCached,
        available: true,
        reason: "",
      });
    }

    function resolveReading(paramKey, physicalSnap, nowMs) {
      const def = PARAM_BY_KEY[paramKey];
      if (!def) return makeUnavailable(paramKey, "unsupported");
      const now = isValidNum(nowMs) ? nowMs : nowFn();
      const mode = prefs.modes[paramKey] || def.defaultMode;

      if (mode === "off") {
        return makeUnavailable(paramKey, "disabled");
      }

      if (!def.hasPhysical) {
        return getWeatherCandidate(paramKey, now);
      }

      const phys = getPhysicalCandidate(paramKey, physicalSnap, now);
      const wx = getWeatherCandidate(paramKey, now);

      if (mode === "bme280") {
        return phys;
      }
      if (mode === "phone_weather") {
        return wx;
      }
      if (mode === "auto") {
        // Explicit Automatic policy: fresh physical indoor reading first;
        // otherwise fresh outdoor weather (live, then fresh cached); else unavailable.
        if (phys.available) return phys;
        if (wx.available) return { ...wx, isFallback: true };
        return makeUnavailable(paramKey, phys.reason || wx.reason, {
          isStale: Boolean(phys.isStale || wx.isStale),
          isCached: Boolean(wx.isCached),
          lastKnown: phys.lastKnown || wx.lastKnown || null,
        });
      }
      if (mode === "prefer_bme280") {
        if (phys.available) return phys;
        if (wx.available) return { ...wx, isFallback: true };
        return { ...phys, lastKnown: phys.lastKnown || wx.lastKnown || null };
      }
      if (mode === "prefer_phone") {
        if (wx.available) return wx;
        if (phys.available) return { ...phys, isFallback: true };
        return { ...wx, lastKnown: wx.lastKnown || phys.lastKnown || null };
      }
      return phys;
    }

    function resolveAll(physicalSnap, nowMs) {
      const now = isValidNum(nowMs) ? nowMs : nowFn();
      const out = {};
      for (const p of PARAMS) {
        out[p.key] = resolveReading(p.key, physicalSnap, now);
      }
      return out;
    }

    async function fetchWeather(options) {
      const manual = Boolean(options && options.manual);
      if (!prefs.location) {
        lastError = "Set location to load outdoor weather.";
        lastErrorKind = "no_location";
        return { ok: false, reason: "no_location", error: lastError };
      }
      if (inFlight) {
        return { ok: false, skipped: true, reason: "in_flight" };
      }
      const now = nowFn();
      if (!isOnlineFn()) {
        lastError = "Offline. Showing cached data if still fresh.";
        lastErrorKind = "offline";
        return { ok: false, reason: "offline", error: lastError };
      }
      if (manual && lastAttemptAt && now - lastAttemptAt < MIN_MANUAL_GAP_MS) {
        return { ok: false, skipped: true, reason: "cooldown" };
      }
      if (!fetchFn) {
        lastError = "Network requests are not available in this browser.";
        lastErrorKind = "unsupported";
        return { ok: false, reason: "unsupported", error: lastError };
      }

      const targetCoords = { ...prefs.location };
      inFlight = true;
      lastAttemptAt = now;
      const ctrl = typeof AbortController === "function" ? new AbortController() : null;
      const timer = ctrl ? setTimeout(() => ctrl.abort(), FETCH_TIMEOUT_MS) : null;
      try {
        const res = await fetchFn(buildOpenMeteoUrl(targetCoords), {
          method: "GET",
          signal: ctrl ? ctrl.signal : undefined,
        });
        if (!res || !res.ok) {
          const code = res && res.status ? res.status : 0;
          lastError = code ? `Weather API returned HTTP ${code}.` : "Weather API request failed.";
          lastErrorKind = "http_error";
          return { ok: false, reason: "http_error", error: lastError };
        }
        let json;
        try {
          json = await res.json();
        } catch {
          lastError = "Received an unreadable weather response.";
          lastErrorKind = "parse_error";
          return { ok: false, reason: "parse_error", error: lastError };
        }
        const parsed = parseOpenMeteoResponse(json, nowFn());
        if (!parsed.ok) {
          lastError = parsed.error || "Weather response was invalid.";
          lastErrorKind = "invalid_response";
          return { ok: false, reason: "invalid_response", error: lastError };
        }
        // Discard response if user changed or cleared location while in flight.
        if (!coordsMatch(prefs.location, targetCoords)) {
          return { ok: false, skipped: true, reason: "location_changed" };
        }

        // Keep previous valid reading per parameter as stale fallback rather than wiping.
        const merged = {};
        for (const p of PARAMS) {
          merged[p.key] = parsed.readings[p.key]
            || (liveWeather && liveWeather.readings && liveWeather.readings[p.key])
            || (cachedWeather && cachedWeather.readings && cachedWeather.readings[p.key])
            || null;
        }
        liveWeather = { coords: targetCoords, fetchedAt: parsed.fetchedAt, readings: parsed.readings };
        cachedWeather = { coords: targetCoords, fetchedAt: parsed.fetchedAt, readings: merged };
        saveCache(cachedWeather);
        lastError = "";
        lastErrorKind = "";
        return {
          ok: true,
          fetchedAt: parsed.fetchedAt,
          timestamp: parsed.timestamp,
          validCount: parsed.validCount,
          rejected: parsed.rejected,
        };
      } catch (err) {
        if (err && err.name === "AbortError") {
          lastError = "Weather request timed out.";
          lastErrorKind = "timeout";
          return { ok: false, reason: "timeout", error: lastError };
        }
        lastError = "Could not reach weather API.";
        lastErrorKind = "network_error";
        return { ok: false, reason: "network_error", error: lastError };
      } finally {
        if (timer) clearTimeout(timer);
        inFlight = false;
      }
    }

    function requestLocation() {
      return new Promise((resolve) => {
        if (!isSecureFn()) {
          const msg = "Browser location requires HTTPS. Enter latitude and longitude manually.";
          lastError = msg;
          lastErrorKind = "insecure_context";
          resolve({ ok: false, reason: "insecure_context", error: msg });
          return;
        }
        if (!geoObj || typeof geoObj.getCurrentPosition !== "function") {
          const msg = "Geolocation isn't supported in this browser. Enter coordinates manually.";
          lastError = msg;
          lastErrorKind = "unsupported";
          resolve({ ok: false, reason: "unsupported", error: msg });
          return;
        }
        try {
          geoObj.getCurrentPosition(
            (pos) => {
              const c = pos && pos.coords;
              const saved = setLocation(c && c.latitude, c && c.longitude, "geolocation");
              if (!saved.ok) {
                resolve({ ok: false, reason: "invalid_coords", error: saved.error });
                return;
              }
              resolve({ ok: true, location: saved.location });
            },
            (err) => {
              const code = err && err.code;
              if (code === 1) {
                resolve({ ok: false, reason: "denied", error: "Location permission denied. Enter coordinates manually." });
              } else if (code === 2) {
                resolve({ ok: false, reason: "unavailable", error: "Location unavailable. Enter coordinates manually." });
              } else if (code === 3) {
                resolve({ ok: false, reason: "timeout", error: "Location request timed out. Try again or enter coordinates." });
              } else {
                resolve({ ok: false, reason: "error", error: "Could not read location. Enter coordinates manually." });
              }
            },
            { enableHighAccuracy: false, timeout: 10000, maximumAge: 600000 }
          );
        } catch {
          resolve({ ok: false, reason: "error", error: "Could not request location. Enter coordinates manually." });
        }
      });
    }

    function getStatus() {
      const now = nowFn();
      const src = liveWeather || cachedWeather;
      const isCached = !liveWeather && Boolean(cachedWeather);
      const fetchedAt = src ? src.fetchedAt : 0;
      const isFresh = Boolean(fetchedAt && isValidTimestamp(fetchedAt, now) && (now - fetchedAt) <= WEATHER_FRESH_MS);
      return {
        hasLocation: Boolean(prefs.location),
        location: prefs.location ? { ...prefs.location } : null,
        locationSource: prefs.locationSource,
        needsWeather: needsWeather(),
        inFlight,
        online: Boolean(isOnlineFn()),
        fetchedAt,
        isCached,
        isFresh,
        isStale: Boolean(fetchedAt && !isFresh),
        lastError,
        lastErrorKind,
        lastStorageError,
      };
    }

    return {
      PARAMS,
      MODE_LABELS,
      getPrefs,
      setMode,
      setLocation,
      clearLocation,
      needsWeather,
      shouldAutoRefresh,
      resolveReading,
      resolveAll,
      fetchWeather,
      requestLocation,
      getStatus,
      formatValue,
      formatAge,
      describeSource,
    };
  }

  G.RyvoSources = {
    create,
    PARAMS,
    PARAM_BY_KEY,
    MODE_LABELS,
    PREFS_KEY,
    CACHE_KEY,
    OPEN_METEO_URL,
    REFRESH_INTERVAL_MS,
    WEATHER_FRESH_MS,
    PHYSICAL_FRESH_MS,
    isValidReadingValue,
    isValidTimestamp,
    normalizeCoords,
    buildOpenMeteoUrl,
    parseOpenMeteoResponse,
    compassDir,
    formatValue,
    formatAge,
    describeSource,
  };
})(typeof globalThis !== "undefined" ? globalThis : window);
