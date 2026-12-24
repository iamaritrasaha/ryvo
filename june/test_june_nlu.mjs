import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const nluPath = path.resolve(__dirname, "../firmware/web/src/june_nlu.js");
const src = fs.readFileSync(nluPath, "utf8");
const gz = zlib.gzipSync(Buffer.from(src, "utf8"));

// Load into Node globalThis
vm.runInThisContext(src, { filename: nluPath });
const NLU = globalThis.RyvoNLU;
assert.ok(NLU && typeof NLU.process === "function", "globalThis.RyvoNLU.process missing");
assert.equal(typeof NLU.createMemory, "function");
assert.equal(typeof NLU.parseDuration, "function");
assert.equal(typeof NLU.formatDuration, "function");

// Also verify pure browser-like environment (window only, no Node globals)
const browserCtx = { window: {} };
browserCtx.globalThis = browserCtx;
vm.runInNewContext(src, browserCtx, { filename: "june_nlu.js" });
assert.ok(browserCtx.RyvoNLU && typeof browserCtx.RyvoNLU.process === "function", "Browser global attach failed");

const DEFAULT_NAMES = ["Light", "Fan", "Spare 3", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"];
const BASE_NOW = new Date(2026, 11, 24, 14, 15, 0); // Thursday, Dec 24, 2026 2:15 PM

function baseCtx(overrides = {}) {
  return {
    names: [...DEFAULT_NAMES],
    relays: [false, false, false, false, false, false, false, false],
    autoMode: false,
    bmeConnected: true,
    mcpConnected: true,
    temp: 25.4,
    hum: 58,
    press: 1012.3,
    mq2: 0.42,
    motion: false,
    rssi: -62,
    timers: [],
    memory: NLU.createMemory(),
    now: new Date(BASE_NOW.getTime()),
    ...overrides,
  };
}

const EMOJI_RX = /[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]/u;
const BAD_SYM_RX = /[*_`#°%]|->|\bV\b|\bdBm\b|\bhPa\b|\b\d{1,2}\/\d{1,2}\/\d{2,4}\b/;

function assertCleanReply(reply, label) {
  assert.equal(typeof reply, "string", `${label}: reply must be string`);
  assert.ok(reply.trim().length > 0, `${label}: reply must not be empty`);
  assert.ok(!EMOJI_RX.test(reply), `${label}: emoji found in "${reply}"`);
  assert.ok(!BAD_SYM_RX.test(reply), `${label}: forbidden symbol found in "${reply}"`);
}

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}

function run(text, overrides = {}) {
  const ctx = baseCtx(overrides);
  const memBefore = JSON.stringify(ctx.memory);
  const out = NLU.process(text, ctx);
  // Ensure ctx.memory was not mutated
  assert.equal(JSON.stringify(ctx.memory), memBefore, `memory mutated on "${text}"`);
  assertCleanReply(out.reply, text);
  assert.ok(Array.isArray(out.actions), `actions must be array on "${text}"`);
  assert.equal(typeof out.needsConfirmation, "boolean", `needsConfirmation must be boolean on "${text}"`);
  assert.equal(typeof out.confirmLabel, "string", `confirmLabel must be string on "${text}"`);
  assert.ok(out.memory && typeof out.memory === "object", `memory missing on "${text}"`);
  return out;
}

// ---------------------------------------------------------------------------
// 1. parseDuration & formatDuration
// ---------------------------------------------------------------------------
test("parseDuration: units and aliases", () => {
  assert.equal(NLU.parseDuration("30 seconds"), 30);
  assert.equal(NLU.parseDuration("30 sec"), 30);
  assert.equal(NLU.parseDuration("30 secs"), 30);
  assert.equal(NLU.parseDuration("30s"), 30);
  assert.equal(NLU.parseDuration("10 minutes"), 600);
  assert.equal(NLU.parseDuration("10 min"), 600);
  assert.equal(NLU.parseDuration("10 mins"), 600);
  assert.equal(NLU.parseDuration("10m"), 600);
  assert.equal(NLU.parseDuration("2 hours"), 7200);
  assert.equal(NLU.parseDuration("2 hr"), 7200);
  assert.equal(NLU.parseDuration("2 hrs"), 7200);
  assert.equal(NLU.parseDuration("2h"), 7200);
});

test("parseDuration: natural phrases and compounds", () => {
  assert.equal(NLU.parseDuration("half an hour"), 1800);
  assert.equal(NLU.parseDuration("half hour"), 1800);
  assert.equal(NLU.parseDuration("quarter of an hour"), 900);
  assert.equal(NLU.parseDuration("an hour"), 3600);
  assert.equal(NLU.parseDuration("a minute"), 60);
  assert.equal(NLU.parseDuration("an hour and a half"), 5400);
  assert.equal(NLU.parseDuration("1 minute and 30 seconds"), 90);
  assert.equal(NLU.parseDuration("1h 15m"), 4500);
  assert.equal(NLU.parseDuration("1h15m"), 4500);
  assert.equal(NLU.parseDuration("1.5 hours"), 5400);
  assert.equal(NLU.parseDuration("five minutes"), 300);
});

test("parseDuration: clamping and non-durations", () => {
  assert.equal(NLU.parseDuration("0 seconds"), 1);
  assert.equal(NLU.parseDuration("48 hours"), 86400);
  assert.equal(NLU.parseDuration("turn on relay 2"), null);
  assert.equal(NLU.parseDuration("hello june"), null);
  assert.equal(NLU.parseDuration(""), null);
});

test("formatDuration: natural spoken strings", () => {
  assert.equal(NLU.formatDuration(0), "0 seconds");
  assert.equal(NLU.formatDuration(1), "1 second");
  assert.equal(NLU.formatDuration(45), "45 seconds");
  assert.equal(NLU.formatDuration(60), "1 minute");
  assert.equal(NLU.formatDuration(90), "1 minute and 30 seconds");
  assert.equal(NLU.formatDuration(3600), "1 hour");
  assert.equal(NLU.formatDuration(4500), "1 hour and 15 minutes");
  assert.equal(NLU.formatDuration(3661), "1 hour, 1 minute and 1 second");
});

// ---------------------------------------------------------------------------
// 2. Natural phrasing
// ---------------------------------------------------------------------------
test("natural: can you switch the fan off", () => {
  const r = run("can you switch the fan off");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 1, action: "turn_off" }]);
});
test("natural: could you kill the light", () => {
  const r = run("could you kill the light");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 0, action: "turn_off" }]);
});
test("natural: please flip the fan", () => {
  const r = run("please flip the fan", { relays: [false, true, false, false, false, false, false, false] });
  assert.deepEqual(r.actions, [{ type: "switch", idx: 1, action: "toggle" }]);
  assert.match(r.reply, /off/i);
});
test("natural: I want relay 3 on", () => {
  const r = run("I want relay 3 on");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 2, action: "turn_on" }]);
});
test("natural: let's turn the light on", () => {
  const r = run("let's turn the light on");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 0, action: "turn_on" }]);
});
test("natural: switch off my light", () => {
  const r = run("switch off my light");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 0, action: "turn_off" }]);
});
test("natural: put the fan on", () => {
  const r = run("put the fan on");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 1, action: "turn_on" }]);
});
test("natural: hey june, turn on the light", () => {
  const r = run("hey june, turn on the light");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 0, action: "turn_on" }]);
});
test("natural: turn on first relay", () => {
  const r = run("turn on the first relay");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 0, action: "turn_on" }]);
});
test("natural: toggle r5", () => {
  const r = run("toggle r5");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 4, action: "toggle" }]);
});
test("natural: switch socket six on", () => {
  const r = run("switch socket six on");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 5, action: "turn_on" }]);
});
test("natural: channel 7 off", () => {
  const r = run("channel 7 off");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 6, action: "turn_off" }]);
});
test("natural: turn on switch 3", () => {
  const r = run("turn on switch 3");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 2, action: "turn_on" }]);
});
test("natural: voice typo relay to -> 2", () => {
  const r = run("turn on relay to");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 1, action: "turn_on" }]);
});
test("natural: voice typo relay for -> 4", () => {
  const r = run("turn off relay for");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 3, action: "turn_off" }]);
});
test("natural: voice typo relay won -> 1", () => {
  const r = run("turn on relay won");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 0, action: "turn_on" }]);
});
test("natural: voice typo relay ate -> 8", () => {
  const r = run("turn on relay ate");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 7, action: "turn_on" }]);
});
test("natural: relay 9 out of range", () => {
  const r = run("turn on relay 9");
  assert.deepEqual(r.actions, []);
  assert.match(r.reply, /1 through 8/i);
});

// ---------------------------------------------------------------------------
// 3. Situational phrases
// ---------------------------------------------------------------------------
test("situational: it's dark in here -> light on", () => {
  assert.deepEqual(run("it's dark in here").actions, [{ type: "switch", idx: 0, action: "turn_on" }]);
});
test("situational: too dark -> light on", () => {
  assert.deepEqual(run("too dark").actions, [{ type: "switch", idx: 0, action: "turn_on" }]);
});
test("situational: I can't see -> light on", () => {
  assert.deepEqual(run("I can't see").actions, [{ type: "switch", idx: 0, action: "turn_on" }]);
});
test("situational: it's too bright -> light off", () => {
  assert.deepEqual(run("it's too bright").actions, [{ type: "switch", idx: 0, action: "turn_off" }]);
});
test("situational: it's hot in here -> fan on", () => {
  assert.deepEqual(run("it's hot in here").actions, [{ type: "switch", idx: 1, action: "turn_on" }]);
});
test("situational: it's warm -> fan on", () => {
  assert.deepEqual(run("it's warm").actions, [{ type: "switch", idx: 1, action: "turn_on" }]);
});
test("situational: feeling stuffy -> fan on", () => {
  assert.deepEqual(run("feeling stuffy").actions, [{ type: "switch", idx: 1, action: "turn_on" }]);
});
test("situational: it's cold in here -> fan off", () => {
  assert.deepEqual(run("it's cold in here").actions, [{ type: "switch", idx: 1, action: "turn_off" }]);
});
test("situational: feeling chilly -> fan off", () => {
  assert.deepEqual(run("feeling chilly").actions, [{ type: "switch", idx: 1, action: "turn_off" }]);
});
test("situational: too cold -> fan off", () => {
  assert.deepEqual(run("too cold").actions, [{ type: "switch", idx: 1, action: "turn_off" }]);
});
test("situational: good night -> all off", () => {
  const r = run("good night");
  assert.deepEqual(r.actions, [{ type: "all_switches", action: "turn_off" }]);
  assert.match(r.reply, /good night|sleep/i);
});
test("situational: going to sleep -> all off", () => {
  assert.deepEqual(run("going to sleep").actions, [{ type: "all_switches", action: "turn_off" }]);
});
test("situational: bedtime -> all off", () => {
  assert.deepEqual(run("bedtime").actions, [{ type: "all_switches", action: "turn_off" }]);
});
test("situational: leaving the room -> all off", () => {
  assert.deepEqual(run("leaving the room").actions, [{ type: "all_switches", action: "turn_off" }]);
});

// ---------------------------------------------------------------------------
// 4. Custom names & masking collision safety
// ---------------------------------------------------------------------------
test("custom name: Desk Lamp does NOT also trigger Light", () => {
  const names = ["Light", "Fan", "Desk Lamp", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"];
  const r = run("turn on desk lamp", { names });
  assert.deepEqual(r.actions, [{ type: "switch", idx: 2, action: "turn_on" }]);
  assert.match(r.reply, /Desk Lamp/);
});
test("custom name: Reading Light does NOT trigger Light", () => {
  const names = ["Light", "Fan", "Reading Light", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"];
  const r = run("turn on reading light", { names });
  assert.deepEqual(r.actions, [{ type: "switch", idx: 2, action: "turn_on" }]);
  assert.match(r.reply, /Reading Light/);
});
test("custom name: light AND reading light hits both", () => {
  const names = ["Light", "Fan", "Reading Light", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"];
  const r = run("turn on the light and reading light", { names });
  const idxs = r.actions.map((a) => a.idx).sort();
  assert.deepEqual(idxs, [0, 2]);
});
test("custom name: duplicate custom name asks which relay", () => {
  const names = ["Light", "Fan", "Lamp", "Lamp", "Spare 5", "Spare 6", "Spare 7", "Spare 8"];
  const r = run("turn on lamp", { names });
  assert.deepEqual(r.actions, []);
  assert.match(r.reply, /which relay/i);
});

// ---------------------------------------------------------------------------
// 5. Multiple actions & except
// ---------------------------------------------------------------------------
test("multi: turn off the light and fan (shared list)", () => {
  const r = run("turn off the light and fan");
  assert.deepEqual(r.actions, [
    { type: "switch", idx: 0, action: "turn_off" },
    { type: "switch", idx: 1, action: "turn_off" },
  ]);
});
test("multi: turn off relays 1, 2 and 3 (shared list)", () => {
  const r = run("turn off relays 1, 2 and 3");
  assert.deepEqual(r.actions, [
    { type: "switch", idx: 0, action: "turn_off" },
    { type: "switch", idx: 1, action: "turn_off" },
    { type: "switch", idx: 2, action: "turn_off" },
  ]);
});
test("multi: turn on relays 1 to 4", () => {
  const r = run("turn on relays 1 to 4");
  assert.deepEqual(r.actions.map((a) => a.idx), [0, 1, 2, 3]);
});
test("multi: turn on the light and turn off the fan", () => {
  const r = run("turn on the light and turn off the fan");
  assert.deepEqual(r.actions, [
    { type: "switch", idx: 0, action: "turn_on" },
    { type: "switch", idx: 1, action: "turn_off" },
  ]);
});
test("multi: light on, fan off", () => {
  const r = run("light on, fan off");
  assert.deepEqual(r.actions, [
    { type: "switch", idx: 0, action: "turn_on" },
    { type: "switch", idx: 1, action: "turn_off" },
  ]);
});
test("multi: light on; fan off", () => {
  const r = run("light on; fan off");
  assert.deepEqual(r.actions, [
    { type: "switch", idx: 0, action: "turn_on" },
    { type: "switch", idx: 1, action: "turn_off" },
  ]);
});
test("multi: switch the fan off and check temperature", () => {
  const r = run("switch the fan off and check temperature");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 1, action: "turn_off" }]);
  assert.match(r.reply, /Fan/i);
  assert.match(r.reply, /25\.4 degrees/i);
});
test("multi: turn on relay 3 and set fan off in 10 minutes", () => {
  const r = run("turn on relay 3 and set fan off in 10 minutes");
  assert.deepEqual(r.actions, [
    { type: "switch", idx: 2, action: "turn_on" },
    { type: "timer_set", target: 2, action: 0, seconds: 600 },
  ]);
});
test("multi: turn on light then check motion", () => {
  const r = run("turn on light then check motion", { motion: true });
  assert.deepEqual(r.actions, [{ type: "switch", idx: 0, action: "turn_on" }]);
  assert.match(r.reply, /motion/i);
});
test("multi: turn on light plus fan merges cleanly", () => {
  const r = run("turn on light plus fan");
  assert.deepEqual(r.actions, [
    { type: "switch", idx: 0, action: "turn_on" },
    { type: "switch", idx: 1, action: "turn_on" },
  ]);
});
test("except: turn off everything except the fan", () => {
  const r = run("turn off everything except the fan");
  assert.deepEqual(
    r.actions,
    [0, 2, 3, 4, 5, 6, 7].map((idx) => ({ type: "switch", idx, action: "turn_off" }))
  );
  assert.match(r.reply, /except Fan/i);
});
test("except: turn on everything except the fan (7 relays, no confirm)", () => {
  const r = run("turn on everything except the fan");
  assert.equal(r.needsConfirmation, false);
  assert.equal(r.actions.length, 7);
  assert.ok(!r.actions.some((a) => a.idx === 1));
  assert.match(r.reply, /except Fan/i);
});
test("except: unrecognized excluded target fails safely", () => {
  const r = run("turn on everything except unicorn");
  assert.deepEqual(r.actions, []);
  assert.equal(r.needsConfirmation, false);
});

// ---------------------------------------------------------------------------
// 6. Context memory (multi-turn)
// ---------------------------------------------------------------------------
test("memory: turn on light -> turn it off -> turn it back on -> toggle it", () => {
  let r = run("turn on the light");
  assert.deepEqual(r.memory.lastRelays, [0]);
  r = run("turn it off", { memory: r.memory });
  assert.deepEqual(r.actions, [{ type: "switch", idx: 0, action: "turn_off" }]);
  r = run("turn it back on", { memory: r.memory });
  assert.deepEqual(r.actions, [{ type: "switch", idx: 0, action: "turn_on" }]);
  r = run("toggle it", { memory: r.memory });
  assert.deepEqual(r.actions, [{ type: "switch", idx: 0, action: "toggle" }]);
});
test("memory: switch it on & turn that off", () => {
  const r1 = run("turn off relay 4");
  const r2 = run("switch it on", { memory: r1.memory });
  assert.deepEqual(r2.actions, [{ type: "switch", idx: 3, action: "turn_on" }]);
  const r3 = run("turn that off", { memory: r2.memory });
  assert.deepEqual(r3.actions, [{ type: "switch", idx: 3, action: "turn_off" }]);
});
test("memory: flip them off after multi-relay command", () => {
  const r1 = run("turn on the light and fan");
  const r2 = run("flip them off", { memory: r1.memory });
  assert.deepEqual(r2.actions, [
    { type: "switch", idx: 0, action: "turn_off" },
    { type: "switch", idx: 1, action: "turn_off" },
  ]);
});
test("memory: is the light on? -> turn it off", () => {
  const r1 = run("is the light on?", { relays: [true, false, false, false, false, false, false, false] });
  assert.match(r1.reply, /Light is on/i);
  assert.deepEqual(r1.memory.lastRelays, [0]);
  const r2 = run("turn it off", { memory: r1.memory });
  assert.deepEqual(r2.actions, [{ type: "switch", idx: 0, action: "turn_off" }]);
});
test("memory: do that again (normal action)", () => {
  const r1 = run("turn off the fan");
  const r2 = run("do that again", { memory: r1.memory });
  assert.deepEqual(r2.actions, [{ type: "switch", idx: 1, action: "turn_off" }]);
});
test("memory: do that again after all_on MUST ask confirmation", () => {
  const r1 = run("turn on everything");
  const r2 = run("yes", { memory: r1.memory });
  assert.equal(r2.memory.lastAction, "all_on");
  const r3 = run("do that again", { memory: r2.memory });
  assert.deepEqual(r3.actions, []);
  assert.equal(r3.needsConfirmation, true);
});
test("memory: fan timer -> cancel it & stop that timer", () => {
  const r1 = run("fan off in 10 minutes");
  assert.deepEqual(r1.memory.lastTimerRelays, [2]);
  const r2 = run("cancel it", { memory: r1.memory });
  assert.deepEqual(r2.actions, [{ type: "timer_cancel", target: 2 }]);
  const r3 = run("stop that timer", { memory: r1.memory });
  assert.deepEqual(r3.actions, [{ type: "timer_cancel", target: 2 }]);
});

// ---------------------------------------------------------------------------
// 7. Ask when unsure instead of guessing
// ---------------------------------------------------------------------------
test("unsure: turn it off with empty lastRelays", () => {
  const r = run("turn it off");
  assert.deepEqual(r.actions, []);
  assert.match(r.reply, /which switch/i);
});
test("unsure: bare 'light' asks on or off", () => {
  const r = run("light");
  assert.deepEqual(r.actions, []);
  assert.match(r.reply, /on or off/i);
});
test("unsure: bare 'fan' asks on or off", () => {
  const r = run("fan");
  assert.deepEqual(r.actions, []);
  assert.match(r.reply, /on or off/i);
});
test("unsure: bare 'relay 3' asks on or off", () => {
  const r = run("relay 3");
  assert.deepEqual(r.actions, []);
  assert.match(r.reply, /on or off/i);
});
test("unsure: ambiguous 'spare' asks which spare channel", () => {
  const r = run("turn on spare");
  assert.deepEqual(r.actions, []);
  assert.match(r.reply, /which spare/i);
});
test("unsure: vague 'do something' and 'fix it'", () => {
  assert.deepEqual(run("do something").actions, []);
  assert.deepEqual(run("fix it").actions, []);
});
test("unsure: empty input", () => {
  assert.deepEqual(run("   ").actions, []);
});

// ---------------------------------------------------------------------------
// 8. Negations (safety critical)
// ---------------------------------------------------------------------------
const negCases = [
  "don't turn on the light",
  "do not switch off the fan",
  "never turn on everything",
  "don't touch relay 3",
  "leave the light off",
  "keep the fan on",
  "please don't turn the fan on",
  "no wait don't turn on the light",
  "no, wait, don't turn on the light",
  "don't turn on the light and the fan",
  "don't turn on the light and turn on the fan",
  "don't turn on the fan in 10 minutes",
  "don't turn on auto mode",
  "it's hot in here, don't turn on the fan",
];
for (const phrase of negCases) {
  test(`negation safety: "${phrase}" emits ZERO actions`, () => {
    const r = run(phrase, { relays: [true, false, false, false, false, false, false, false] });
    assert.deepEqual(r.actions, [], `Expected zero actions for "${phrase}"`);
    assert.equal(r.needsConfirmation, false, `Expected no confirm for "${phrase}"`);
  });
}
test("negation mixed: don't turn on the light, just turn on the fan", () => {
  const r = run("don't turn on the light, just turn on the fan");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 1, action: "turn_on" }]);
});
test("negation mixed: turn on the fan and don't touch the light", () => {
  const r = run("turn on the fan and don't touch the light");
  assert.deepEqual(r.actions, [{ type: "switch", idx: 1, action: "turn_on" }]);
});

// ---------------------------------------------------------------------------
// 9. Greetings, help, time/date, status, sensors, auto mode
// ---------------------------------------------------------------------------
for (const g of ["hi", "hello", "hey june", "good morning", "good afternoon", "good evening", "how are you"]) {
  test(`greeting: "${g}"`, () => {
    const r = run(g);
    assert.deepEqual(r.actions, []);
  });
}
test("help explains key capabilities", () => {
  const r = run("what can you do");
  assert.deepEqual(r.actions, []);
  assert.match(r.reply, /timer/i);
  assert.match(r.reply, /negation|do not/i);
  assert.match(r.reply, /ask|eight/i);
});
test("time uses natural 12-hour phrasing", () => {
  const r = run("what time is it");
  assert.match(r.reply, /2:15 PM/);
});
test("date uses natural spoken phrasing with no slashes", () => {
  const r = run("today's date");
  assert.match(r.reply, /Thursday, December 24/);
});
test("status: reports ON switches, temp, auto mode, timers", () => {
  const r = run("status", {
    relays: [true, false, true, false, false, false, false, false],
    autoMode: true,
    timers: [{ ch: 2, act: 0, rem: 595 }],
  });
  assert.match(r.reply, /Light and Spare 3/);
  assert.match(r.reply, /auto mode is on/i);
  assert.match(r.reply, /25\.4 degrees/i);
  assert.match(r.reply, /1 timer/i);
});
test("status: all relays null does not claim all off", () => {
  const r = run("status", { relays: Array(8).fill(null) });
  assert.match(r.reply, /unavailable/i);
});
test("status: which switches are on / off", () => {
  const relays = [true, false, false, false, false, false, false, false];
  assert.match(run("which switches are on", { relays }).reply, /Light/);
  assert.match(run("which switches are off", { relays }).reply, /Fan/);
});
test("sensors: temperature, humidity, pressure, motion", () => {
  assert.match(run("temperature").reply, /25\.4 degrees/i);
  assert.match(run("humidity").reply, /58 percent/i);
  assert.match(run("pressure").reply, /1012 hectopascals/i);
  assert.match(run("motion", { motion: true }).reply, /detected/i);
});
test("sensors: MQ-2 always states indicator only, not safety alarm, controls nothing", () => {
  const r = run("mq2");
  assert.match(r.reply, /0\.42 volts/i);
  assert.match(r.reply, /indicator only/i);
  assert.match(r.reply, /not a safety alarm/i);
  assert.match(r.reply, /controls nothing/i);
  const r2 = run("gas", { mq2: null });
  assert.match(r2.reply, /indicator only/i);
  assert.match(r2.reply, /not a safety alarm/i);
  assert.match(r2.reply, /controls nothing/i);
});
test("sensors: disconnected BME280/MCP23017 say not connected and never fake numbers", () => {
  const r1 = run("temperature", { bmeConnected: false, temp: 99.9 });
  assert.match(r1.reply, /not connected/i);
  assert.ok(!r1.reply.includes("99.9"));
  const r2 = run("humidity", { bmeConnected: false, hum: 77 });
  assert.match(r2.reply, /not connected/i);
  assert.ok(!r2.reply.includes("77"));
  const r3 = run("diagnostics", { bmeConnected: false, mcpConnected: false, rssi: -71 });
  assert.match(r3.reply, /BME280 is not connected/i);
  assert.match(r3.reply, /MCP23017 is not connected/i);
  assert.match(r3.reply, /minus 71 decibels/i);
});
test("auto mode: on, off, manual, toggle, status, bare", () => {
  assert.deepEqual(run("auto mode on").actions, [{ type: "auto_mode", action: "turn_on" }]);
  assert.deepEqual(run("auto mode off").actions, [{ type: "auto_mode", action: "turn_off" }]);
  assert.deepEqual(run("manual mode").actions, [{ type: "auto_mode", action: "turn_off" }]);
  assert.deepEqual(run("toggle auto mode").actions, [{ type: "auto_mode", action: "toggle" }]);
  assert.match(run("is auto mode on?", { autoMode: true }).reply, /on/i);
  assert.deepEqual(run("auto mode").actions, []);
});

// ---------------------------------------------------------------------------
// 10. Timers (set, cancel, query, timed all-on confirmation)
// ---------------------------------------------------------------------------
test("timer set: fan off in 10 minutes", () => {
  const r = run("fan off in 10 minutes");
  assert.deepEqual(r.actions, [{ type: "timer_set", target: 2, action: 0, seconds: 600 }]);
});
test("timer set: turn on light in 30 seconds", () => {
  const r = run("turn on light in 30 seconds");
  assert.deepEqual(r.actions, [{ type: "timer_set", target: 1, action: 1, seconds: 30 }]);
});
test("timer set: light off after 2 hours", () => {
  const r = run("light off after 2 hours");
  assert.deepEqual(r.actions, [{ type: "timer_set", target: 1, action: 0, seconds: 7200 }]);
});
test("timer set: turn on relay 3 in 1 min 30 sec", () => {
  const r = run("turn on relay 3 in 1 min 30 sec");
  assert.deepEqual(r.actions, [{ type: "timer_set", target: 3, action: 1, seconds: 90 }]);
});
test("timer set: turn on relay 3 in an hour and a half", () => {
  const r = run("turn on relay 3 in an hour and a half");
  assert.deepEqual(r.actions, [{ type: "timer_set", target: 3, action: 1, seconds: 5400 }]);
});
test("timer set: all off in 15 minutes", () => {
  const r = run("all off in 15 minutes");
  assert.deepEqual(r.actions, [{ type: "timer_set", target: 9, action: 0, seconds: 900 }]);
});
test("timer set: turn off everything in 5 minutes", () => {
  const r = run("turn off everything in 5 minutes");
  assert.deepEqual(r.actions, [{ type: "timer_set", target: 9, action: 0, seconds: 300 }]);
});
test("timer set: set a 5 minute timer to turn off the light", () => {
  const r = run("set a 5 minute timer to turn off the light");
  assert.deepEqual(r.actions, [{ type: "timer_set", target: 1, action: 0, seconds: 300 }]);
});
test("timer set: turn on light in 1 minute and 30 seconds (no split)", () => {
  const r = run("turn on light in 1 minute and 30 seconds");
  assert.deepEqual(r.actions, [{ type: "timer_set", target: 1, action: 1, seconds: 90 }]);
});
test("timer set: relay for 10 minutes does not misread 'for' as relay 4", () => {
  const r = run("turn on relay 2 for 10 minutes");
  assert.ok(!r.actions.some((a) => a.idx === 3 || a.target === 4));
  const r2 = run("set a timer for relay 2 off in 10 minutes");
  assert.deepEqual(r2.actions, [{ type: "timer_set", target: 2, action: 0, seconds: 600 }]);
  const r3 = run("turn on relay for 10 minutes");
  assert.ok(!r3.actions.some((a) => a.idx === 3 || a.target === 4));
});
test("timer set: timed all-on with compound duration confirmed by 'go ahead'", () => {
  const r1 = run("turn on everything in 1 minute and 30 seconds");
  assert.equal(r1.needsConfirmation, true);
  assert.deepEqual(r1.actions, []);
  const r2 = run("go ahead", { memory: r1.memory, now: new Date(BASE_NOW.getTime() + 1000) });
  assert.deepEqual(r2.actions, [{ type: "timer_set", target: 9, action: 1, seconds: 90 }]);
});
test("timer set: timed all-on requires confirmation then emits timer_set target 9", () => {
  const r1 = run("turn everything on in 5 minutes");
  assert.equal(r1.needsConfirmation, true);
  assert.deepEqual(r1.actions, []);
  assert.equal(r1.memory.pendingConfirm.type, "timer_all_on");
  assert.equal(r1.memory.pendingConfirm.seconds, 300);

  const r2 = run("confirm", { memory: r1.memory, now: new Date(BASE_NOW.getTime() + 10000) });
  assert.equal(r2.needsConfirmation, false);
  assert.deepEqual(r2.actions, [{ type: "timer_set", target: 9, action: 1, seconds: 300 }]);
  assert.equal(r2.memory.pendingConfirm, null);
});
test("timer set: all on in 10 minutes cancelled by no", () => {
  const r1 = run("all on in 10 minutes");
  assert.equal(r1.needsConfirmation, true);
  const r2 = run("no", { memory: r1.memory });
  assert.deepEqual(r2.actions, []);
  assert.equal(r2.memory.pendingConfirm, null);
});
test("timer cancel: named and generic rules", () => {
  assert.deepEqual(run("cancel fan timer").actions, [{ type: "timer_cancel", target: 2 }]);
  assert.deepEqual(run("stop the light timer").actions, [{ type: "timer_cancel", target: 1 }]);
  assert.deepEqual(run("cancel timer for relay 2").actions, [{ type: "timer_cancel", target: 2 }]);
  assert.deepEqual(run("cancel all timers").actions, [{ type: "timer_cancel_all" }]);
  assert.deepEqual(run("clear timers").actions, [{ type: "timer_cancel_all" }]);

  // Generic "cancel timer" with 0 active returns no actions
  assert.deepEqual(run("cancel timer", { timers: [] }).actions, []);
  // Generic "cancel timer" with 1 active cancels it
  assert.deepEqual(
    run("cancel timer", { timers: [{ ch: 3, act: 0, rem: 120 }] }).actions,
    [{ type: "timer_cancel", target: 3 }]
  );
  // Generic "cancel timer" with multiple active asks which
  const multi = run("cancel timer", {
    timers: [
      { ch: 1, act: 0, rem: 120 },
      { ch: 2, act: 0, rem: 600 },
    ],
  });
  assert.deepEqual(multi.actions, []);
  assert.match(multi.reply, /which one/i);
});
test("timer query: list and target remaining", () => {
  assert.match(run("any timers running?").reply, /no timers|nothing is scheduled|no active timers/i);
  const timers = [{ ch: 2, act: 0, rem: 595 }];
  const r = run("how long left on the fan?", { timers });
  assert.match(r.reply, /Fan turns off in 9 minutes and 55 seconds/i);
  const r2 = run("timers", { timers });
  assert.match(r2.reply, /Fan turns off in 9 minutes and 55 seconds/i);
});
test("timer unsure: missing action asks on or off", () => {
  const r = run("set a timer for the fan in 10 minutes");
  assert.deepEqual(r.actions, []);
  assert.match(r.reply, /on or off/i);
});

// ---------------------------------------------------------------------------
// 11. Confirmation safety (immediate all-on, expiry, stale clear, all 8 listed)
// ---------------------------------------------------------------------------
test("confirm: turn on everything -> yes", () => {
  const r1 = run("turn on everything");
  assert.equal(r1.needsConfirmation, true);
  assert.deepEqual(r1.actions, []);
  assert.equal(r1.memory.pendingConfirm.type, "all_on");

  const r2 = run("yeah", { memory: r1.memory, now: new Date(BASE_NOW.getTime() + 5000) });
  assert.equal(r2.needsConfirmation, false);
  assert.deepEqual(r2.actions, [{ type: "all_switches", action: "turn_on" }]);
  assert.equal(r2.memory.pendingConfirm, null);
});
test("confirm: listing all 8 relays ON requires confirmation", () => {
  const r = run("turn on relays 1, 2, 3, 4, 5, 6, 7 and 8");
  assert.equal(r.needsConfirmation, true);
  assert.deepEqual(r.actions, []);
});
test("confirm: separate clauses totaling all 8 ON require confirmation", () => {
  const r = run("r1 on, r2 on, r3 on, r4 on, r5 on, r6 on, r7 on, r8 on");
  assert.equal(r.needsConfirmation, true);
  assert.deepEqual(r.actions, []);
});
test("confirm: expired confirmation (>60s) does NOT execute", () => {
  const r1 = run("all on");
  const r2 = run("yes", { memory: r1.memory, now: new Date(BASE_NOW.getTime() + 61000) });
  assert.deepEqual(r2.actions, []);
  assert.equal(r2.memory.pendingConfirm, null);
  assert.match(r2.reply, /timed out|expired/i);
});
test("confirm: unrelated command clears stale pendingConfirm", () => {
  const r1 = run("turn on everything");
  const r2 = run("turn on the light", { memory: r1.memory });
  assert.deepEqual(r2.actions, [{ type: "switch", idx: 0, action: "turn_on" }]);
  assert.equal(r2.memory.pendingConfirm, null);
});
test("confirm: sure also confirms all_on", () => {
  const r1 = run("all on");
  const r2 = run("sure", { memory: r1.memory, now: new Date(BASE_NOW.getTime() + 1000) });
  assert.deepEqual(r2.actions, [{ type: "all_switches", action: "turn_on" }]);
});
test("confirm: cancel replies abort safely", () => {
  for (const c of ["no", "nope", "cancel", "stop", "never mind", "don't"]) {
    const r1 = run("turn on all 8 switches");
    const r2 = run(c, { memory: r1.memory });
    assert.deepEqual(r2.actions, [], `Expected cancel on "${c}"`);
    assert.equal(r2.memory.pendingConfirm, null);
  }
});

// ---------------------------------------------------------------------------
// 12. Reply variety rotation
// ---------------------------------------------------------------------------
test("variety: no consecutive identical replies on repeated commands", () => {
  let mem = NLU.createMemory();
  const seen = [];
  for (let i = 0; i < 3; i++) {
    const r = run("hello", { memory: mem });
    if (seen.length) assert.notEqual(r.reply, seen[seen.length - 1]);
    seen.push(r.reply);
    mem = r.memory;
  }
  const onSeen = [];
  for (let i = 0; i < 3; i++) {
    const r = run("turn on the light", { memory: mem });
    if (onSeen.length) assert.notEqual(r.reply, onSeen[onSeen.length - 1]);
    onSeen.push(r.reply);
    mem = r.memory;
  }
});

// ---------------------------------------------------------------------------
// ---------------------------------------------------------------------------
// 13. Creator fact (Aritra Saha, who goes by Hrik)
// ---------------------------------------------------------------------------
test("creator: name and nickname answered offline", () => {
  for (const q of ["who made you", "who created you", "who built you", "who is your maker", "who programmed you", "june who developed you"]) {
    const r = run(q);
    assert.ok(/aritra saha/i.test(r.reply), `${q}: ${r.reply}`);
    assert.ok(/hrik/i.test(r.reply), `${q}: ${r.reply}`);
    assert.equal(r.actions.length, 0, q);
  }
});

// ---------------------------------------------------------------------------
// 14. Memory commands (only stores when asked)
// ---------------------------------------------------------------------------
test("memory: remember stores the fact", () => {
  const r = run("remember that the fan is above my desk");
  assert.equal(r.actions.length, 1);
  assert.equal(r.actions[0].type, "memory_add");
  assert.equal(r.actions[0].text, "the fan is above my desk");
  assert.ok(/fan is above my desk/i.test(r.reply));
});

test("memory: list memories and empty state", () => {
  const r1 = run("what do you remember", { memories: ["the fan is above my desk", "wifi is airtel"] });
  assert.ok(/2 things/.test(r1.reply), r1.reply);
  assert.ok(/fan is above my desk/.test(r1.reply));
  assert.equal(r1.actions.length, 0);
  const r2 = run("what do you remember");
  assert.ok(/don't have any memories/i.test(r2.reply), r2.reply);
});

test("memory: recall answers from stored memories", () => {
  const r = run("where is the fan", { memories: ["the fan is above my desk"] });
  assert.ok(/fan is above my desk/.test(r.reply), r.reply);
  assert.equal(r.actions.length, 0);
});

test("memory: recall miss falls through to switch state question", () => {
  const r = run("where is the fan", { memories: [] });
  assert.ok(/on or off/i.test(r.reply), r.reply);
  assert.equal(r.actions.length, 0);
});

test("memory: forget last and forget by topic", () => {
  const r1 = run("forget that", { memories: ["the fan is above my desk"] });
  assert.equal(r1.actions.length, 1);
  assert.equal(r1.actions[0].type, "memory_del_last");
  const r2 = run("forget the fan memory", { memories: ["the fan is above my desk", "wifi is airtel"] });
  assert.equal(r2.actions.length, 1);
  assert.equal(r2.actions[0].type, "memory_del");
  assert.equal(r2.actions[0].idx, 0);
});

test("memory: ambiguous forget asks instead of deleting", () => {
  const r = run("forget the wifi", { memories: ["wifi is airtel at home", "wifi is jio at college"] });
  assert.equal(r.actions.length, 0);
  assert.ok(/2 like that/i.test(r.reply), r.reply);
});

test("memory: forget with no match", () => {
  const r = run("forget the homework", { memories: ["the fan is above my desk"] });
  assert.equal(r.actions.length, 0);
  assert.ok(/don't have a memory/i.test(r.reply), r.reply);
});

// ---------------------------------------------------------------------------
// 15. Routine codec (wire format shared with the ESP32 engine)
// ---------------------------------------------------------------------------
test("codec: encode and decode roundtrip", () => {
  const enc = NLU.encodeRoutine({ name: "good night", steps: [{ ch: 1, act: 0 }, { ch: 2, act: 1 }, { wait: 3600 }, { ch: 2, act: 0 }], time: "22:30", days: 127 });
  assert.equal(enc, "good night|2230;1111111|1:0,2:1,w3600,2:0");
  const dec = NLU.decodeRoutine(enc);
  assert.equal(dec.name, "good night");
  assert.equal(dec.time, "22:30");
  assert.equal(dec.days, 127);
  assert.deepEqual(dec.steps, [{ ch: 1, act: 0 }, { ch: 2, act: 1 }, { wait: 3600 }, { ch: 2, act: 0 }]);
});

test("codec: manual routine, all-off step, sanitizes name", () => {
  const enc = NLU.encodeRoutine({ name: 'co"ol|\\x', steps: [{ ch: 0, act: 0 }], time: null, days: null });
  assert.equal(enc, "co ol x|-|0:0");
  const dec = NLU.decodeRoutine(enc);
  assert.deepEqual(dec.steps, [{ ch: 0, act: 0 }]);
  assert.equal(dec.time, null);
});

test("codec: rejects invalid routines", () => {
  assert.equal(NLU.encodeRoutine({ name: "", steps: [{ ch: 1, act: 0 }] }), null);
  assert.equal(NLU.encodeRoutine({ name: "x", steps: [] }), null);
  assert.equal(NLU.encodeRoutine({ name: "x", steps: [{ ch: 9, act: 0 }] }), null);
  assert.equal(NLU.encodeRoutine({ name: "x", steps: [{ ch: 0, act: 1 }] }), null, "all-on must be unencodable");
  assert.equal(NLU.encodeRoutine({ name: "x", steps: [{ wait: 0 }] }), null);
  assert.equal(NLU.encodeRoutine({ name: "x", steps: [{ wait: 86401 }] }), null);
  assert.equal(NLU.decodeRoutine("x|-|1:9"), null);
  assert.equal(NLU.decodeRoutine("x|-|w99999"), null);
  assert.equal(NLU.decodeRoutine("x|9999;1111111|1:0"), null, "invalid hour");
  assert.equal(NLU.decodeRoutine("x|-|"), null);
  assert.equal(NLU.decodeRoutine(""), null);
  assert.equal(NLU.decodeRoutine(null), null);
});

test("codec: 255-byte cap counts UTF-8 bytes and slices long names", () => {
  const longName = "\u09ac\u09be\u0982\u09b2\u09be".repeat(6); // 30 Bengali chars
  const many = Array.from({ length: 16 }, () => ({ wait: 86400 }));
  const enc = NLU.encodeRoutine({ name: longName, steps: many, time: "22:30", days: 127 });
  assert.ok(enc, "must encode with a capped name");
  assert.equal(NLU.byteLen(enc) <= 255, true, `byteLen=${NLU.byteLen(enc)}`);
  assert.equal([...NLU.decodeRoutine(enc).name].length, 24, "name sliced to 24 chars");
  assert.equal(enc.split("|")[0].length, 24, "Bengali name sliced to 24 UTF-16 units");
});

// ---------------------------------------------------------------------------
// 16. Routine chat commands
// ---------------------------------------------------------------------------
test("routine: create from the example phrasing", () => {
  const r = run("create a routine called good night: light off, fan on, fan off after 1 hour");
  assert.equal(r.actions.length, 1, r.reply);
  const a = r.actions[0];
  assert.equal(a.type, "routine_save");
  assert.equal(a.slot, 0);
  assert.equal(a.name, "good night");
  assert.deepEqual(a.steps, [{ ch: 1, act: 0 }, { ch: 2, act: 1 }, { wait: 3600 }, { ch: 2, act: 0 }]);
  assert.equal(a.encoded, "good night|-|1:0,2:1,w3600,2:0");
  assert.equal(a.time, null);
  assert.ok(/Saved routine good night/i.test(r.reply), r.reply);
  assert.equal(r.actions.filter((x) => x.type === "switch").length, 0, "must not switch anything while saving");
});

test("routine: create with daily schedule and day words", () => {
  const r1 = run("create a routine called good night: light off, fan on, fan off after 1 hour, every day at 10:30 pm");
  assert.equal(r1.actions[0].time, "22:30");
  assert.equal(r1.actions[0].days, 127);
  assert.ok(/every day at 10:30 PM/.test(r1.reply), r1.reply);
  const r2 = run("make a routine called morning: light on, weekdays at 6:30 am");
  assert.equal(r2.actions[0].time, "06:30");
  assert.equal(r2.actions[0].days, 31);
  const r3 = run("create a routine called weekend clean: spare 3 on, weekends at 9 am");
  assert.equal(r3.actions[0].days, 96);
  assert.equal(r3.actions[0].steps[0].ch, 3);
  const r4 = run("create a routine called monday tea: spare 4 on, monday at 7am");
  assert.equal(r4.actions[0].days, 1);
  assert.equal(r4.actions[0].time, "07:00");
});

test("routine: create never allows all-on steps", () => {
  const r = run("create a routine called blast: turn everything on");
  assert.equal(r.actions.length, 0);
  assert.ok(/can't turn everything on/i.test(r.reply), r.reply);
});

test("routine: create asks when it can't follow a step", () => {
  const r = run("create a routine called weird: do a dance");
  assert.equal(r.actions.length, 0);
  assert.ok(/couldn't follow/i.test(r.reply), r.reply);
  const r2 = run("create a routine: light off");
  assert.equal(r2.actions.length, 0);
  assert.ok(/call this routine|name for this routine/i.test(r2.reply), r2.reply);
});

test("routine: multi-target and merged steps", () => {
  const r = run("new routine called cool: light and fan off");
  assert.deepEqual(r.actions[0].steps, [{ ch: 1, act: 0 }, { ch: 2, act: 0 }]);
});

test("routine: run, list, delete, stop", () => {
  const gn = { name: "good night", steps: [{ ch: 1, act: 0 }], time: "22:30", days: 127 };
  const rts = [gn, null, null, null, null, null];
  const r1 = run("run good night", { routines: rts });
  assert.equal(r1.actions.length, 1);
  assert.equal(r1.actions[0].type, "routine_run");
  assert.equal(r1.actions[0].slot, 0);
  const r2 = run("run the good night routine", { routines: rts });
  assert.equal(r2.actions[0].slot, 0);
  const r3 = run("what routines do i have", { routines: rts });
  assert.ok(/1 routine/.test(r3.reply) && /good night/.test(r3.reply), r3.reply);
  assert.equal(r3.actions.length, 0);
  const r4 = run("delete routine good night", { routines: rts });
  assert.equal(r4.actions[0].type, "routine_delete");
  assert.equal(r4.actions[0].slot, 0);
  const r5 = run("cancel the routine", { routines: rts, runningRoutine: { slot: 0, name: "good night", step: 1, of: 4, wait: 3500 } });
  assert.equal(r5.actions[0].type, "routine_stop");
  const r6 = run("stop the routine", { routines: rts });
  assert.equal(r6.actions.length, 0);
  assert.ok(/No routine is running/.test(r6.reply), r6.reply);
});

test("routine: unknown routine name asks, empty state declines", () => {
  const gn = { name: "good night", steps: [{ ch: 1, act: 0 }], time: null, days: null };
  const rts = [gn, null, null, null, null, null];
  const r1 = run("run movie mode", { routines: rts });
  assert.equal(r1.actions.length, 0);
  assert.ok(/No routine called movie mode/i.test(r1.reply), r1.reply);
  const r2 = run("run movie mode");
  assert.equal(r2.actions.length, 0);
});

test("routine: regression - bare good night stays all-off sleep", () => {
  const r = run("good night");
  assert.equal(r.actions.length, 1);
  assert.equal(r.actions[0].type, "all_switches");
  assert.equal(r.actions[0].action, "turn_off");
});

test("routine: step count cap", () => {
  const long = Array.from({ length: 17 }, (_, i) => ({ ch: (i % 8) + 1, act: 0 }));
  let body = long.map((s, i) => `${s.ch === 1 && i % 3 === 0 ? "light" : "fan"} off`).join(", ");
  const r = run(`create a routine called long: ${body}`);
  assert.equal(r.actions.length, 0);
  assert.ok(/16 steps/i.test(r.reply), r.reply);
});

// ---------------------------------------------------------------------------
// Unicode switch names: JS \b is ASCII-only, so non-ASCII names need
// Unicode word boundaries. A switch renamed to "পাখি" must match by name.
// ---------------------------------------------------------------------------
test("unicode names: bengali-named switch matches by name", () => {
  const names = ["Light", "পাখি", "Spare 3", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"];
  const r = run("turn on পাখি", { names });
  assert.deepEqual(r.actions, [{ type: "switch", idx: 1, action: "turn_on" }], r.reply);
});

test("unicode names: hindi-named switch matches by name", () => {
  const names = ["Light", "चंदा", "Spare 3", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"];
  const r = run("चंदा off", { names });
  assert.deepEqual(r.actions, [{ type: "switch", idx: 1, action: "turn_off" }], r.reply);
});

test("unicode names: multi-word bengali name matches as a phrase", () => {
  const names = ["Light", "Fan", "বিছানার পাখা", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"];
  const r = run("turn on বিছানার পাখা please", { names });
  assert.deepEqual(r.actions, [{ type: "switch", idx: 2, action: "turn_on" }], r.reply);
});

test("unicode names: name embedded inside a longer word does not match", () => {
  const names = ["Light", "পাখি", "Spare 3", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"];
  const r = run("turn on পাখিটা", { names }); // পাখি + টা suffix is a different word
  assert.equal(r.actions.length, 0, r.reply);
});

test("unicode names: ascii names still match with punctuation around them", () => {
  const r = run('turn on "guest room light" now', { names: ["Light", "Fan", "Guest Room Light", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"] });
  assert.deepEqual(r.actions, [{ type: "switch", idx: 2, action: "turn_on" }], r.reply);
});

test("chained commands: bare targets merge with a trailing action clause (R2)", () => {
  const r = run("light and fan on");
  assert.deepEqual(r.actions.map((a) => [a.idx, a.action]), [[0, "turn_on"], [1, "turn_on"]], r.reply);

  const r2 = run("light");
  assert.equal(r2.actions.length, 0, "a lone bare target still asks, never switches");
  assert.ok(/on or off\?/i.test(r2.reply), r2.reply);

  const r3 = run("fan and light");
  assert.equal(r3.actions.length, 0, "bare targets with no action still ask");
  assert.ok(/on or off\?/i.test(r3.reply) && /Fan/.test(r3.reply) && /Light/.test(r3.reply), r3.reply);
});

test("encodeRoutine rejects a schedule with zero days (R3)", () => {
  const base = { name: "wake", steps: [{ ch: 1, act: 1 }] };
  assert.equal(NLU.encodeRoutine({ ...base, time: "06:30", days: 0 }), null, "zero day bits would never fire");
  assert.equal(NLU.encodeRoutine({ ...base, time: "06:30", days: 127 }).includes("1111111"), true);
  const chat = run("create a routine called wake: light on, weekdays at 6:30 am");
  assert.equal(chat.actions[0].days, 31, "chat path keeps a non-empty day mask");
});

test("encodeRoutine strips control and invisible characters from names (R5)", () => {
  const bad = "ev\u0000il\u202ew\u0007name\u200b";
  const enc = NLU.encodeRoutine({ name: bad, steps: [{ ch: 1, act: 0 }] });
  assert.ok(enc, "must encode");
  assert.ok(!/[\u0000-\u001f\u007f\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]/.test(enc), JSON.stringify(enc));
  const dec = NLU.decodeRoutine(enc);
  assert.equal(dec.name, "ev il w name");
  assert.equal(NLU.encodeRoutine({ name: "\u0000", steps: [{ ch: 1, act: 0 }] }), null, "name that sanitizes empty is rejected");
  assert.equal(NLU.encodeRoutine({ name: "a\u0000", steps: [{ ch: 1, act: 0 }] }), "a|-|1:0", "trailing control char trims away");
});

test("switch names byte limit: 200-byte NVS cap is measurable (B5)", () => {
  assert.equal(NLU.byteLen("a"), 1);
  assert.equal(NLU.byteLen("আ"), 3, "Bengali chars are 3 bytes in UTF-8");
  const defaults = ["Light", "Fan", "Spare 3", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"].join("|");
  assert.ok(NLU.byteLen(defaults) <= 200, `defaults must fit: ${NLU.byteLen(defaults)}`);
  // Eight long Bengali names (22 chars each, cleaned by cleanSwitchName)
  // exceed the limit and must be caught before the HTTP POST.
  const bnLong = Array.from({ length: 8 }, () => "পাখিচালুকরোবন্ধআমার").join("|");
  assert.ok(NLU.byteLen(bnLong) > 200, `over-limit must be detectable: ${NLU.byteLen(bnLong)}`);
});

test("routine editor helpers keep exact seconds through edits (B9)", () => {
  const wire = [{ ch: 1, act: 0 }, { wait: 30 }, { ch: 2, act: 1 }, { wait: 86400 }];
  const draft = NLU.routineToDraftSteps(wire);
  assert.deepEqual(draft, [
    { kind: "switch", ch: 1, act: 0 },
    { kind: "wait", sec: 30 },
    { kind: "switch", ch: 2, act: 1 },
    { kind: "wait", sec: 86400 },
  ]);
  assert.deepEqual(NLU.draftStepsToWire(draft), wire, "roundtrip must not change the waits");
  assert.equal(NLU.draftStepsToWire([{ kind: "wait", sec: 0 }]), null);
  assert.equal(NLU.draftStepsToWire([{ kind: "wait", sec: 86401 }]), null);
  assert.equal(NLU.draftStepsToWire([{ kind: "bogus" }]), null);
  assert.equal(NLU.draftStepsToWire(Array.from({ length: 17 }, () => ({ kind: "alloff" }))), null, "more than 16 steps rejected");
  assert.deepEqual(NLU.routineToDraftSteps(null), [{ kind: "switch", ch: 1, act: 0 }], "new routine default draft");
});

test("applyNodeClock maps the ESP32 clock onto a Date (B12)", () => {
  const d = new Date(2026, 11, 24, 1, 2, 3, 500);
  const out = NLU.applyNodeClock(d, "22:31:05");
  assert.equal(out.getHours(), 22);
  assert.equal(out.getMinutes(), 31);
  assert.equal(out.getSeconds(), 5);
  assert.equal(out.getFullYear(), 2026, "date part is preserved");
  // HH:MM without seconds zeroes the seconds
  const d2 = NLU.applyNodeClock(new Date(2026, 11, 24, 1, 2, 3, 500), "09:05");
  assert.equal(d2.getHours(), 9);
  assert.equal(d2.getMinutes(), 5);
  assert.equal(d2.getSeconds(), 0);
  // Invalid clock strings leave the date untouched
  const d3 = new Date(2026, 11, 24, 1, 2, 3, 500);
  assert.equal(NLU.applyNodeClock(d3, "25:99"), d3);
  assert.equal(NLU.applyNodeClock(d3, ""), d3);
  assert.equal(NLU.applyNodeClock(d3, null), d3);
});

// Size report
// ---------------------------------------------------------------------------
const rawBytes = Buffer.byteLength(src, "utf8");
const gzBytes = gz.length;
const gz9Bytes = zlib.gzipSync(Buffer.from(src, "utf8"), { level: 9 }).length;
assert.ok(rawBytes <= 48000, `File too large: ${rawBytes} bytes`);
console.log(`PASS: ${passed} tests passed (0 failed). june_nlu.js = ${rawBytes} bytes raw, ${gzBytes} bytes gzip (default), ${gz9Bytes} bytes gzip (-9).`);
