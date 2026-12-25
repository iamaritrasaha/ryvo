// Data Sources unit & integration contract tests.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";
import { appSrc } from "./app_src.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const read = (p) => fs.readFileSync(path.resolve(__dirname, "..", p), "utf8");

const srcCode = read("firmware/web/src/ryvo_sources.js");
const ctx = { globalThis: {} };
ctx.globalThis = ctx;
vm.runInNewContext(srcCode, ctx, { filename: "ryvo_sources.js" });
const DS = ctx.RyvoSources;

function makeStorage(opts = {}) {
  const map = new Map();
  return {
    map,
    getItem(k) {
      if (opts.throwOnGet) throw new Error("blocked");
      return map.has(k) ? map.get(k) : null;
    },
    setItem(k, v) {
      if (opts.throwOnSet) {
        const err = new Error("quota");
        err.name = opts.throwName || "QuotaExceededError";
        throw err;
      }
      if (opts.silentDrop) return;
      map.set(String(k), String(v));
    },
    removeItem(k) {
      map.delete(String(k));
    },
  };
}

function samplePayload(nowSec, overrides = {}) {
  return {
    current_units: {
      time: "unixtime",
      temperature_2m: "°C",
      relative_humidity_2m: "%",
      surface_pressure: "hPa",
      wind_speed_10m: "km/h",
      wind_direction_10m: "°",
      uv_index: "",
      precipitation_probability: "%",
      ...(overrides.units || {}),
    },
    current: {
      time: nowSec,
      temperature_2m: 29.2,
      relative_humidity_2m: 68,
      surface_pressure: 1009.4,
      wind_speed_10m: 12.6,
      wind_direction_10m: 225,
      uv_index: 5.4,
      precipitation_probability: 40,
      ...(overrides.current || {}),
    },
  };
}

function okResponse(payload) {
  return { ok: true, status: 200, async json() { return payload; } };
}

let passed = 0;
async function test(name, fn) {
  await fn();
  console.log(`PASS  ${name}`);
  passed++;
}

await test("exports and compact module size (< 36 KB raw, < 8 KB gzip)", async () => {
  const zlib = await import("node:zlib");
  const gz = zlib.gzipSync(Buffer.from(srcCode, "utf8"), { level: 9 }).length;
  console.log(`      ryvo_sources.js raw=${Buffer.byteLength(srcCode, "utf8")} B, gzip=${gz} B`);
  assert.ok(DS && typeof DS.create === "function");
  assert.equal(DS.PARAMS.length, 7);
  assert.ok(Buffer.byteLength(srcCode, "utf8") < 36 * 1024, "module should stay compact for ESP32 flash");
  assert.ok(gz < 8 * 1024, "gzipped module should stay under 8 KB in PROGMEM");
});

await test("default source preferences and weather-only option constraints", () => {
  const s = DS.create({ storage: makeStorage() });
  const p = s.getPrefs();
  assert.equal(p.modes.temperature, "bme280");
  assert.equal(p.modes.humidity, "bme280");
  assert.equal(p.modes.pressure, "bme280");
  assert.equal(p.modes.wind_speed, "phone_weather");
  assert.equal(p.modes.wind_direction, "phone_weather");
  assert.equal(p.modes.uv_index, "phone_weather");
  assert.equal(p.modes.rain_probability, "phone_weather");
  assert.equal(p.location, null);
  assert.equal(s.shouldAutoRefresh(), false);

  for (const key of ["wind_speed", "wind_direction", "uv_index", "rain_probability"]) {
    const def = DS.PARAM_BY_KEY[key];
    assert.equal(def.hasPhysical, false);
    assert.ok(!def.allowedModes.includes("bme280"));
    assert.ok(!def.allowedModes.includes("auto"));
    assert.ok(!def.allowedModes.includes("prefer_bme280"));
    assert.ok(!def.allowedModes.includes("prefer_phone"));
  }
});

await test("preference persistence and verified storage error reporting", () => {
  const storage = makeStorage();
  const s1 = DS.create({ storage });
  assert.equal(s1.setMode("temperature", "phone_weather").ok, true);
  assert.equal(s1.setMode("humidity", "auto").ok, true);
  assert.equal(s1.setLocation(22.5726, 88.3639, "manual").ok, true);

  const s2 = DS.create({ storage });
  const p = s2.getPrefs();
  assert.equal(p.modes.temperature, "phone_weather");
  assert.equal(p.modes.humidity, "auto");
  assert.equal(p.modes.pressure, "bme280");
  assert.equal(p.location.lat, 22.5726);
  assert.equal(p.location.lon, 88.3639);

  const sDrop = DS.create({ storage: makeStorage({ silentDrop: true }) });
  assert.equal(sDrop.setMode("temperature", "auto").ok, false);
  const sQuota = DS.create({ storage: makeStorage({ throwOnSet: true }) });
  assert.equal(sQuota.setMode("temperature", "auto").ok, false);
});

await test("invalid source configuration and corrupt stored prefs recovery", () => {
  const storage = makeStorage();
  storage.setItem(DS.PREFS_KEY, JSON.stringify({
    modes: {
      temperature: "fake_mode",
      humidity: "prefer_phone",
      wind_speed: "bme280",
      uv_index: 123,
    },
    location: { lat: 999, lon: -12 },
  }));
  const s = DS.create({ storage });
  const p = s.getPrefs();
  assert.equal(p.modes.temperature, "bme280");
  assert.equal(p.modes.humidity, "prefer_phone");
  assert.equal(p.modes.wind_speed, "phone_weather");
  assert.equal(p.modes.uv_index, "phone_weather");
  assert.equal(p.location, null);

  assert.equal(s.setMode("wind_speed", "bme280").ok, false);
  assert.equal(s.setMode("temperature", "unknown").ok, false);
  assert.equal(s.setMode("not_a_param", "auto").ok, false);

  const badJsonStorage = makeStorage();
  badJsonStorage.setItem(DS.PREFS_KEY, "{not-json");
  assert.equal(DS.create({ storage: badJsonStorage }).getPrefs().modes.temperature, "bme280");
});

await test("coordinate validation rejects blanks/out-of-range and accepts (0, 0)", () => {
  const s = DS.create({ storage: makeStorage() });
  assert.equal(s.setLocation("", "", "manual").ok, false);
  assert.equal(s.setLocation("   ", "88", "manual").ok, false);
  assert.equal(s.setLocation(91, 0, "manual").ok, false);
  assert.equal(s.setLocation(0, -181, "manual").ok, false);
  assert.equal(s.setLocation(NaN, 10, "manual").ok, false);
  assert.equal(s.setLocation(Infinity, 10, "manual").ok, false);
  const okZero = s.setLocation(0, 0, "manual");
  assert.equal(okZero.ok, true);
  assert.equal(okZero.location.lat, 0);
  assert.equal(okZero.location.lon, 0);
});

await test("physical data stays independent of phone data and switching needs no reload", async () => {
  let now = 1_798_117_200_000;
  const s = DS.create({
    storage: makeStorage(),
    nowFn: () => now,
    isOnlineFn: () => true,
    fetchFn: async () => okResponse(samplePayload(Math.floor(now / 1000))),
  });
  s.setLocation(22.5726, 88.3639, "manual");
  const fetched = await s.fetchWeather({ manual: true });
  assert.equal(fetched.ok, true);

  const physical = {
    bmeConnected: true,
    temperature: 26.4,
    humidity: 55,
    pressure: 1012.2,
    timestamps: { temperature: now - 5000, humidity: now - 5000, pressure: now - 5000 },
  };
  const snapBefore = JSON.stringify(physical);

  // Switch to phone weather: physical snapshot untouched, reading clearly outdoor.
  s.setMode("temperature", "phone_weather");
  const wxTemp = s.resolveReading("temperature", physical, now);
  assert.equal(wxTemp.available, true);
  assert.equal(wxTemp.value, 29.2);
  assert.equal(wxTemp.source, "phone_weather");
  assert.equal(wxTemp.environment, "outdoor");
  assert.equal(wxTemp.isEstimated, true);
  assert.equal(wxTemp.isCached, false);
  assert.equal(DS.describeSource(wxTemp), "Phone · Weather API · Outdoor");
  assert.equal(JSON.stringify(physical), snapBefore);

  // Switch back without reload: immediately serves physical BME280 indoor reading.
  s.setMode("temperature", "bme280");
  const physTemp = s.resolveReading("temperature", physical, now);
  assert.equal(physTemp.available, true);
  assert.equal(physTemp.value, 26.4);
  assert.equal(physTemp.source, "bme280");
  assert.equal(physTemp.environment, "indoor");
  assert.equal(physTemp.isEstimated, false);
  assert.equal(DS.describeSource(physTemp), "BME280 · Indoor");

  // Off mode for weather-only param.
  s.setMode("uv_index", "off");
  const uvOff = s.resolveReading("uv_index", physical, now);
  assert.equal(uvOff.available, false);
  assert.equal(uvOff.reason, "disabled");
  assert.equal(DS.describeSource(uvOff), "Off");
});

await test("manual strictness, automatic priority, and preferred fallback policies", async () => {
  const now = 1_798_117_200_000;
  const s = DS.create({
    storage: makeStorage(),
    nowFn: () => now,
    isOnlineFn: () => true,
    fetchFn: async () => okResponse(samplePayload(Math.floor(now / 1000))),
  });
  s.setLocation(22.5726, 88.3639, "manual");
  await s.fetchWeather({ manual: true });

  const physOk = {
    bmeConnected: true,
    temperature: 25.0,
    timestamps: { temperature: now - 2000 },
  };
  const physOff = {
    bmeConnected: false,
    temperature: 25.0,
    timestamps: { temperature: now - 2000 },
  };

  // Manual BME280 must NOT silently switch to weather when disconnected.
  s.setMode("temperature", "bme280");
  const m1 = s.resolveReading("temperature", physOff, now);
  assert.equal(m1.available, false);
  assert.equal(m1.source, "none");
  assert.equal(m1.reason, "disconnected");

  // Automatic chooses fresh BME280 first, then falls back to fresh weather.
  s.setMode("temperature", "auto");
  const a1 = s.resolveReading("temperature", physOk, now);
  assert.equal(a1.source, "bme280");
  assert.equal(a1.isFallback, false);
  const a2 = s.resolveReading("temperature", physOff, now);
  assert.equal(a2.available, true);
  assert.equal(a2.source, "phone_weather");
  assert.equal(a2.isFallback, true);

  // Prefer BME280 with fallback.
  s.setMode("temperature", "prefer_bme280");
  assert.equal(s.resolveReading("temperature", physOk, now).source, "bme280");
  assert.equal(s.resolveReading("temperature", physOff, now).source, "phone_weather");

  // Prefer Weather with fallback to physical when weather is unavailable (location cleared).
  s.setMode("temperature", "prefer_phone");
  assert.equal(s.resolveReading("temperature", physOk, now).source, "phone_weather");
  s.clearLocation();
  const pFallback = s.resolveReading("temperature", physOk, now);
  assert.equal(pFallback.available, true);
  assert.equal(pFallback.source, "bme280");
  assert.equal(pFallback.isFallback, true);

  // Manual phone_weather must NOT silently switch to physical BME280 when unavailable.
  s.setMode("temperature", "phone_weather");
  const m2 = s.resolveReading("temperature", physOk, now);
  assert.equal(m2.available, false);
  assert.equal(m2.reason, "no_location");
});

await test("geolocation handles insecure context, unsupported, denied, unavailable, timeout, and success", async () => {
  const sInsecure = DS.create({
    storage: makeStorage(),
    isSecureFn: () => false,
    geolocation: { getCurrentPosition() { throw new Error("should not call"); } },
  });
  assert.equal((await sInsecure.requestLocation()).reason, "insecure_context");

  const sUnsupported = DS.create({
    storage: makeStorage(),
    isSecureFn: () => true,
    geolocation: null,
  });
  assert.equal((await sUnsupported.requestLocation()).reason, "unsupported");

  for (const [code, expected] of [[1, "denied"], [2, "unavailable"], [3, "timeout"]]) {
    const sErr = DS.create({
      storage: makeStorage(),
      isSecureFn: () => true,
      geolocation: { getCurrentPosition(_ok, fail) { fail({ code }); } },
    });
    assert.equal((await sErr.requestLocation()).reason, expected);
  }

  const sOk = DS.create({
    storage: makeStorage(),
    isSecureFn: () => true,
    geolocation: { getCurrentPosition(ok) { ok({ coords: { latitude: 22.572645, longitude: 88.363891 } }); } },
  });
  const ok = await sOk.requestLocation();
  assert.equal(ok.ok, true);
  assert.equal(ok.location.lat, 22.5726);
  assert.equal(ok.location.lon, 88.3639);
  assert.equal(sOk.getPrefs().locationSource, "geolocation");
});

await test("API errors, malformed JSON, missing/invalid values, zero preservation, unit check, and overlap guard", async () => {
  const now = 1_798_117_200_000;
  let calledUrl = "";
  const urlCheck = DS.buildOpenMeteoUrl({ lat: 22.57, lon: 88.36 });
  assert.ok(urlCheck.startsWith("https://api.open-meteo.com/v1/forecast?"));
  assert.ok(!/apikey|api_key|key=/i.test(urlCheck));

  // Missing/invalid fields become null (never 0), valid 0 values are preserved, wrong unit rejected.
  const parsed = DS.parseOpenMeteoResponse(samplePayload(Math.floor(now / 1000), {
    units: { wind_speed_10m: "mph" },
    current: {
      temperature_2m: 0,
      relative_humidity_2m: null,
      surface_pressure: 2500, // out of range
      wind_speed_10m: 10,     // unit mismatch ("mph")
      wind_direction_10m: 0,
      uv_index: 0,
      precipitation_probability: "40", // wrong type
    },
  }), now);
  assert.equal(parsed.ok, true);
  assert.equal(parsed.readings.temperature.value, 0);
  assert.equal(parsed.readings.wind_direction.value, 0);
  assert.equal(parsed.readings.uv_index.value, 0);
  assert.equal(parsed.readings.humidity, null);
  assert.equal(parsed.readings.pressure, null);
  assert.equal(parsed.readings.wind_speed, null);
  assert.equal(parsed.readings.rain_probability, null);

  // HTTP 500 error.
  const sHttp = DS.create({
    storage: makeStorage(),
    nowFn: () => now,
    fetchFn: async () => ({ ok: false, status: 500 }),
  });
  sHttp.setLocation(22.57, 88.36, "manual");
  assert.equal((await sHttp.fetchWeather({ manual: true })).reason, "http_error");

  // Malformed JSON.
  const sBadJson = DS.create({
    storage: makeStorage(),
    nowFn: () => now,
    fetchFn: async () => ({ ok: true, status: 200, async json() { throw new SyntaxError("bad"); } }),
  });
  sBadJson.setLocation(22.57, 88.36, "manual");
  assert.equal((await sBadJson.fetchWeather({ manual: true })).reason, "parse_error");

  // API error payload.
  const sApiErr = DS.create({
    storage: makeStorage(),
    nowFn: () => now,
    fetchFn: async () => okResponse({ error: true, reason: "Invalid coordinate" }),
  });
  sApiErr.setLocation(22.57, 88.36, "manual");
  assert.equal((await sApiErr.fetchWeather({ manual: true })).reason, "invalid_response");

  // Network failure.
  const sNet = DS.create({
    storage: makeStorage(),
    nowFn: () => now,
    fetchFn: async () => { throw new TypeError("Failed to fetch"); },
  });
  sNet.setLocation(22.57, 88.36, "manual");
  assert.equal((await sNet.fetchWeather({ manual: true })).reason, "network_error");

  // Overlapping requests prevented.
  let releaseFetch;
  const sOverlap = DS.create({
    storage: makeStorage(),
    nowFn: () => now,
    fetchFn: async (url) => {
      calledUrl = url;
      await new Promise((r) => { releaseFetch = r; });
      return okResponse(samplePayload(Math.floor(now / 1000)));
    },
  });
  sOverlap.setLocation(22.57, 88.36, "manual");
  const p1 = sOverlap.fetchWeather({ manual: true });
  const p2 = await sOverlap.fetchWeather({ manual: true });
  assert.equal(p2.skipped, true);
  assert.equal(p2.reason, "in_flight");
  releaseFetch();
  const r1 = await p1;
  assert.equal(r1.ok, true);
  assert.ok(calledUrl.startsWith("https://api.open-meteo.com/v1/forecast?"));
});

await test("stale weather data, cached reload, stale physical reading, and offline operation", async () => {
  const storage = makeStorage();
  let now = 1_798_117_200_000;
  let fetchCalls = 0;

  const s1 = DS.create({
    storage,
    nowFn: () => now,
    isOnlineFn: () => true,
    fetchFn: async () => {
      fetchCalls++;
      return okResponse(samplePayload(Math.floor(now / 1000)));
    },
  });
  s1.setMode("temperature", "phone_weather");
  s1.setLocation(22.5726, 88.3639, "manual");
  assert.equal((await s1.fetchWeather({ manual: true })).ok, true);
  assert.equal(fetchCalls, 1);

  // Offline reload 10 minutes later: valid cached data served WITH Cached label, zero network call.
  now += 10 * 60 * 1000;
  const s2 = DS.create({
    storage,
    nowFn: () => now,
    isOnlineFn: () => false,
    fetchFn: async () => { throw new Error("must not fetch offline"); },
  });
  const offRes = await s2.fetchWeather({ manual: true });
  assert.equal(offRes.reason, "offline");
  const cachedTemp = s2.resolveReading("temperature", {}, now);
  assert.equal(cachedTemp.available, true);
  assert.equal(cachedTemp.isCached, true);
  assert.equal(cachedTemp.isStale, false);
  assert.equal(DS.describeSource(cachedTemp), "Phone · Weather API · Outdoor · Cached");

  // Physical telemetry still works normally while offline.
  s2.setMode("humidity", "bme280");
  const physHum = s2.resolveReading("humidity", {
    bmeConnected: true,
    humidity: 60,
    timestamps: { humidity: now - 3000 },
  }, now);
  assert.equal(physHum.available, true);
  assert.equal(physHum.value, 60);

  // Stale physical reading (> 90 s) rejected as fresh, kept in lastKnown.
  const stalePhys = s2.resolveReading("humidity", {
    bmeConnected: true,
    humidity: 60,
    timestamps: { humidity: now - 95_000 },
  }, now);
  assert.equal(stalePhys.available, false);
  assert.equal(stalePhys.isStale, true);
  assert.equal(stalePhys.lastKnown.value, 60);

  // Advance past 30 min freshness: cached weather becomes stale (never shown as fresh!).
  now += 25 * 60 * 1000;
  const staleWx = s2.resolveReading("temperature", {}, now);
  assert.equal(staleWx.available, false);
  assert.equal(staleWx.isStale, true);
  assert.equal(staleWx.isCached, true);
  assert.equal(staleWx.reason, "stale");
  assert.equal(staleWx.lastKnown.value, 29.2);
  assert.equal(DS.describeSource(staleWx), "Cached · Stale");

  // Changing location discards previous location's cache immediately.
  assert.equal(s2.setLocation(12.9716, 77.5946, "manual").changed, true);
  const afterLocChange = s2.resolveReading("temperature", {}, now);
  assert.equal(afterLocChange.available, false);
  assert.equal(afterLocChange.lastKnown, null);
});

await test("app integration, firmware boundary, build order, and bundle sync", () => {
  const buildScript = read("june/build_web.mjs");
  const autoYaml = read("firmware/modules/auto_mode.yaml");
  const sensorsYaml = read("firmware/modules/sensors.yaml");
  const bundle = read("firmware/web/ryvo.js");

  assert.ok(buildScript.includes('"ryvo_sources.js"'), "build_web.mjs must include ryvo_sources.js");
  assert.ok(appSrc.includes('"Data Sources"'), "Data Sources section must be mounted inside Settings");
  assert.ok(appSrc.includes("sources.resolveAll(getPhysicalSnapshot())"), "telemetry must render from resolved readings");
  assert.ok(!appSrc.includes("navigator.bluetooth"), "must not ship fake/unverified Web Bluetooth on plain HTTP");
  assert.ok(appSrc.includes("temp: state.temp"), "June NLU keeps reading physical state.temp");
  assert.ok(appSrc.includes("temperature_c: state.bmeConnected === true && isValidNum(state.temp)"), "Gemini status tool keeps reading physical BME280 temp");
  assert.ok(autoYaml.includes("id(room_temperature).state"), "ESP32 Auto Mode must keep using physical BME280 temperature");
  assert.ok(sensorsYaml.includes("id(temp_fresh_ms) = millis()"), "ESP32 BME280 freshness tracking must remain intact");
  assert.ok(bundle.includes("G.RyvoSources"), "rebuilt ryvo.js must include RyvoSources");
});

console.log(`\nPASS: ${passed}/${passed} data-source tests passed (0 failed).`);
