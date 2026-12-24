import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const src = fs.readFileSync(path.join(repoRoot, "firmware", "web", "src", "ryvo_gemini.js"), "utf8");
const nluSrc = fs.readFileSync(path.join(repoRoot, "firmware", "web", "src", "june_nlu.js"), "utf8");

const sandbox = { globalThis: null, AbortController, setTimeout, clearTimeout, console };
sandbox.globalThis = sandbox;
vm.runInNewContext(nluSrc, sandbox);
vm.runInNewContext(src, sandbox);

const G = sandbox.RyvoGemini;
const NLU = sandbox.RyvoNLU;

let passed = 0;
async function test(name, fn) {
  await fn();
  passed++;
  console.log(`PASS  ${name}`);
}

function memStorage() {
  const m = new Map();
  return {
    getItem: (k) => (m.has(k) ? m.get(k) : null),
    setItem: (k, v) => m.set(k, String(v)),
    removeItem: (k) => m.delete(k),
    _map: m,
  };
}

await test("exports and compact size", () => {
  assert.deepEqual(Array.from(G.ALLOWED_TOOLS), ["set_switch", "all_off", "get_status", "set_timer", "cancel_timer"]);
  assert.equal(G.DEFAULT_MODEL, "gemini-3.1-flash-lite");
  const gz = zlib.gzipSync(Buffer.from(src, "utf8"), { level: 9 }).length;
  assert.ok(src.length < 24000, `Unexpected size: ${src.length}`);
  console.log(`      ryvo_gemini.js raw=${src.length} B, gzip=${gz} B`);
});

await test("validateToolCall enforces strict allowlist, types, ranges, and extra keys", () => {
  assert.equal(G.validateToolCall({ name: "set_switch", args: { channel: 1, state: "on" } }).ok, true);
  assert.equal(G.validateToolCall({ name: "set_switch", args: { channel: 8, state: "off" } }).ok, true);
  assert.equal(G.validateToolCall({ name: "set_switch", args: { channel: 0, state: "on" } }).ok, false);
  assert.equal(G.validateToolCall({ name: "set_switch", args: { channel: 9, state: "on" } }).ok, false);
  assert.equal(G.validateToolCall({ name: "set_switch", args: { channel: 1.5, state: "on" } }).ok, false);
  assert.equal(G.validateToolCall({ name: "set_switch", args: { channel: "1", state: "on" } }).ok, false);
  assert.equal(G.validateToolCall({ name: "set_switch", args: { channel: 1, state: "toggle" } }).ok, false);
  assert.equal(G.validateToolCall({ name: "set_switch", args: { channel: 1, state: "on", extra: 1 } }).ok, false);

  assert.equal(G.validateToolCall({ name: "all_off", args: {} }).ok, true);
  assert.equal(G.validateToolCall({ name: "all_off", args: { force: true } }).ok, false);
  assert.equal(G.validateToolCall({ name: "get_status", args: {} }).ok, true);

  assert.equal(G.validateToolCall({ name: "set_timer", args: { target: 2, state: "off", seconds: 600 } }).ok, true);
  assert.equal(G.validateToolCall({ name: "set_timer", args: { target: 9, state: "off", seconds: 300 } }).ok, true);
  const tAllOn = G.validateToolCall({ name: "set_timer", args: { target: 9, state: "on", seconds: 300 } });
  assert.equal(tAllOn.ok, false);
  assert.equal(tAllOn.needsConfirmation.type, "timer_all_on");
  assert.equal(tAllOn.needsConfirmation.seconds, 300);
  assert.equal(G.validateToolCall({ name: "set_timer", args: { target: 1, state: "on", seconds: 0 } }).ok, false);
  assert.equal(G.validateToolCall({ name: "set_timer", args: { target: 1, state: "on", seconds: 86401 } }).ok, false);

  assert.equal(G.validateToolCall({ name: "cancel_timer", args: { target: 9 } }).ok, true);
  assert.equal(G.validateToolCall({ name: "cancel_timer", args: { target: 10 } }).ok, false);

  // Forbidden / non-existent tools
  for (const bad of ["all_on", "confirm", "set_settings", "set_api_key", "rename_switch", "ota_update", "set_auto_mode"]) {
    assert.equal(G.validateToolCall({ name: bad, args: {} }).ok, false, bad);
  }
});

await test("validateToolBatch blocks turning all 8 ON via individual calls or timers", () => {
  const all8 = Array.from({ length: 8 }, (_, i) => ({ name: "set_switch", args: { channel: i + 1, state: "on" } }));
  const b1 = G.validateToolBatch(all8);
  assert.equal(b1.ok, false);
  assert.equal(b1.needsConfirmation.type, "all_on");
  assert.equal(b1.validCalls.length, 0);

  const all8Tm = Array.from({ length: 8 }, (_, i) => ({ name: "set_timer", args: { target: i + 1, state: "on", seconds: 120 } }));
  const b2 = G.validateToolBatch(all8Tm);
  assert.equal(b2.ok, false);
  assert.equal(b2.needsConfirmation.type, "timer_all_on");
  assert.equal(b2.needsConfirmation.seconds, 120);

  // Max batch size cap
  const nine = Array.from({ length: 9 }, () => ({ name: "get_status", args: {} }));
  assert.equal(G.validateToolBatch(nine).ok, false);
});

await test("API key stored only in storage, removed cleanly with history, sent in header not URL", async () => {
  const st = memStorage();
  const seen = [];
  const fakeFetch = async (url, init) => {
    seen.push({ url, init });
    return {
      ok: true,
      status: 200,
      text: async () => JSON.stringify({ candidates: [{ content: { role: "model", parts: [{ text: "Blue skies are from Rayleigh scattering." }] } }] }),
    };
  };
  const client = G.create({ storage: st, fetchFn: fakeFetch });
  assert.equal(client.hasKey(), false);
  const noKey = await client.chat("why is the sky blue?", {}, async () => ({ ok: true }));
  assert.equal(noKey.ok, false);

  client.setKey("FAKE-TEST-KEY-12345");
  assert.equal(client.hasKey(), true);
  assert.equal(client.getAiStatus(), "saved");
  assert.equal(st._map.get("ryvo_gemini_key"), "FAKE-TEST-KEY-12345");

  const r = await client.chat("why is the sky blue?", { names: ["Light"] }, async () => ({ ok: true }));
  assert.equal(r.ok, true);
  assert.ok(!seen[0].url.includes("FAKE-TEST-KEY-12345"), "API key must NEVER appear in URL");
  assert.ok(seen[0].url.startsWith("https://generativelanguage.googleapis.com/v1beta/models/gemini-3.1-flash-lite:generateContent"));
  assert.equal(seen[0].init.headers["x-goog-api-key"], "FAKE-TEST-KEY-12345");
  assert.equal(client.getHistory().length, 2);

  // Storage write failure MUST NOT silently report success
  const throwingStorage = {
    getItem: () => null,
    setItem: () => { throw new Error("QuotaExceeded"); },
    removeItem: () => { throw new Error("Blocked"); },
  };
  const bad = G.create({ storage: throwingStorage, fetchFn: fakeFetch });
  assert.equal(bad.setKey("FAKE-KEY"), false);
  assert.match(bad.getLastStorageError(), /QuotaExceeded/i);
  assert.equal(bad.getAiStatus(), "off");

  // Status transitions: off -> saved -> connected
  assert.equal(client.getAiStatus(), "connected");
  client.setHistory([{ role: "user", text: "hi" }, { role: "model", text: "hello" }]);
  assert.equal(client.getHistory().length, 2);

  client.removeKey();
  assert.equal(client.hasKey(), false);
  assert.equal(client.getAiStatus(), "off");
  assert.equal(st._map.has("ryvo_gemini_key"), false);
  assert.equal(client.getHistory().length, 0);
});

await test("preserves Gemini 3.x thoughtSignature verbatim on functionCall -> functionResponse roundtrip", async () => {
  const st = memStorage();
  let callNum = 0;
  let secondBody = null;
  const fakeFetch = async (_url, init) => {
    callNum++;
    if (callNum === 1) {
      return {
        ok: true,
        status: 200,
        text: async () => JSON.stringify({
          candidates: [{
            content: {
              role: "model",
              parts: [{
                functionCall: { name: "set_switch", args: { channel: 2, state: "on" } },
                thoughtSignature: "SIG_OPAQUE_ABC_123",
              }],
            },
          }],
        }),
      };
    }
    secondBody = JSON.parse(init.body);
    return {
      ok: true,
      status: 200,
      text: async () => JSON.stringify({
        candidates: [{ content: { role: "model", parts: [{ text: "I turned on the fan for you." }] } }],
      }),
    };
  };
  const executed = [];
  const client = G.create({ storage: st, fetchFn: fakeFetch });
  client.setKey("FAKE-KEY");
  const r = await client.chat("feeling warm at my desk", { names: ["Light", "Fan"] }, async (c) => {
    executed.push(c);
    return { ok: true, state: "on" };
  });
  assert.equal(r.ok, true);
  assert.equal(r.reply, "I turned on the fan for you.");
  assert.equal(executed.length, 1);
  assert.equal(executed[0].name, "set_switch");
  assert.equal(executed[0].args.channel, 2);
  // Check thoughtSignature was echoed verbatim in model content!
  assert.equal(secondBody.contents[1].parts[0].thoughtSignature, "SIG_OPAQUE_ABC_123");
  assert.equal(secondBody.contents[2].role, "user");
  assert.equal(secondBody.contents[2].parts[0].functionResponse.name, "set_switch");
});

await test("AI attempting all-8 ON is blocked with ZERO executions and triggers on-screen confirmation", async () => {
  const st = memStorage();
  const fakeFetch = async () => ({
    ok: true,
    status: 200,
    text: async () => JSON.stringify({
      candidates: [{
        content: {
          role: "model",
          parts: Array.from({ length: 8 }, (_, i) => ({
            functionCall: { name: "set_switch", args: { channel: i + 1, state: "on" } },
          })),
        },
      }],
    }),
  });
  let ran = 0;
  const client = G.create({ storage: st, fetchFn: fakeFetch });
  client.setKey("FAKE-KEY");
  const r = await client.chat("brighten everything", {}, async () => { ran++; return { ok: true }; });
  assert.equal(ran, 0, "AI must NOT execute any switch when batch hits all-8 ON");
  assert.equal(r.needsConfirmation.type, "all_on");
  assert.match(r.reply, /confirmation/i);
});

await test("short history window capped at 6 messages (3 turns)", async () => {
  const st = memStorage();
  let lastLen = 0;
  const fakeFetch = async (_url, init) => {
    lastLen = JSON.parse(init.body).contents.length;
    return {
      ok: true,
      status: 200,
      text: async () => JSON.stringify({ candidates: [{ content: { role: "model", parts: [{ text: "Sure." }] } }] }),
    };
  };
  const client = G.create({ storage: st, fetchFn: fakeFetch });
  client.setKey("FAKE-KEY");
  for (let i = 0; i < 6; i++) {
    await client.chat(`msg ${i}`, {}, async () => ({ ok: true }));
  }
  assert.equal(client.getHistory().length, 6);
  assert.equal(lastLen, 7); // 6 history + 1 current message
});

await test("clear error messages for bad key, rate limit, model 404, offline, timeout (never leaking key)", async () => {
  const st = memStorage();
  const make = (fn) => {
    const c = G.create({ storage: st, fetchFn: fn });
    c.setKey("SECRET_SHOULD_NOT_APPEAR");
    return c;
  };
  const cases = [
    [async () => ({ ok: false, status: 400, text: async () => "API_KEY_INVALID" }), /API key was rejected/i],
    [async () => ({ ok: false, status: 403, text: async () => "Forbidden" }), /API key was rejected/i],
    [async () => ({ ok: false, status: 429, text: async () => "Quota exceeded" }), /rate limit/i],
    [async () => ({ ok: false, status: 404, text: async () => "Not found" }), /model ID was not found/i],
    [async () => { throw new TypeError("Failed to fetch"); }, /internet connection/i],
    [async () => { const e = new Error("Aborted"); e.name = "AbortError"; throw e; }, /too long/i],
  ];
  for (const [fn, re] of cases) {
    const r = await make(fn).chat("hello world question", {}, async () => ({ ok: true }));
    assert.equal(r.ok, false);
    assert.match(r.reply, re);
    assert.ok(!r.reply.includes("SECRET_SHOULD_NOT_APPEAR"), "Key leaked in error!");
  }
});

await test("concurrent chats serialize: no interleaved history, per-caller results (R4)", async () => {
  const st = memStorage();
  st.setItem("ryvo_gemini_key", "FAKE-TEST-KEY-12345");
  const calls = [];
  let n = 0;
  const fakeFetch = async () => {
    // Simulate variable network latency; record active windows.
    const id = ++n;
    calls.push(`start-${id}`);
    await new Promise((r) => setTimeout(r, id === 1 ? 30 : 5));
    calls.push(`end-${id}`);
    const letter = String.fromCharCode(96 + id + 1); // b, c
    return {
      ok: true,
      status: 200,
      text: async () => JSON.stringify({ candidates: [{ content: { role: "model", parts: [{ text: `reply ${letter}` }] } }] }),
    };
  };
  const client = G.create({ storage: st, fetchFn: fakeFetch });
  const [r1, r2] = await Promise.all([
    client.chat("message one", {}, async () => ({ ok: true })),
    client.chat("message two", {}, async () => ({ ok: true })),
  ]);
  // Each caller gets its own reply.
  assert.equal(r1.ok, true);
  assert.equal(r2.ok, true);
  assert.equal(r1.reply, "reply b");
  assert.equal(r2.reply, "reply c");
  // The second request must not start before the first finished.
  assert.equal(calls.indexOf("start-2") > calls.indexOf("end-1"), true, JSON.stringify(calls));
  // History ends in order: user one, reply b, user two, reply c.
  const hist = client.getHistory().map((h) => h.text).join("|");
  assert.equal(hist, "message one|reply b|message two|reply c", hist);
});

await test("hybrid routing: RyvoNLU sets handled=true for local commands, handled=false for general chat", () => {
  const ctx = {
    names: ["Light", "Fan", "Spare 3", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"],
    relays: Array(8).fill(false), autoMode: false, bmeConnected: false, mcpConnected: false,
    temp: null, hum: null, press: null, mq2: null, motion: false, rssi: -35,
    timers: [], memory: NLU.createMemory(), now: new Date("2026-12-24T14:15:00+05:30"),
  };
  assert.equal(NLU.process("turn on the light", ctx).handled, true);
  assert.equal(NLU.process("fan off in 10 minutes", ctx).handled, true);
  assert.equal(NLU.process("what time is it", ctx).handled, true);
  assert.equal(NLU.process("status", ctx).handled, true);
  assert.equal(NLU.process("don't turn on the light", ctx).handled, true);
  assert.equal(NLU.process("tell me a short joke about robots", ctx).handled, false);
  assert.equal(NLU.process("why is the sky blue", ctx).handled, false);
});

await test("system instruction carries creator, memories, routines, and language rules", async () => {
  let body = null;
  const fakeFetch = async (_url, init) => {
    body = JSON.parse(init.body);
    return {
      ok: true,
      status: 200,
      text: async () => JSON.stringify({ candidates: [{ content: { role: "model", parts: [{ text: "Sure." }] } }] }),
    };
  };
  const client = G.create({ storage: memStorage(), fetchFn: fakeFetch });
  client.setKey("FAKE-KEY");
  const ctx = {
    names: ["Light", "Fan", "Spare 3", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"],
    relays: Array(8).fill(false), timers: [], now: new Date("2026-12-24T14:15:00+05:30"),
    memories: ["the fan is above my desk", "guests come on Sunday"],
    routines: [
      { name: "good night", time: "23:00", days: 31 },
      { name: "warm-up", time: null, days: null },
      null, null, null, null,
    ],
  };
  await client.chat("hello", ctx, async () => ({ ok: true }));
  const sys = body.systemInstruction && body.systemInstruction.parts[0].text;
  assert.ok(sys, "system instruction missing from request body");
  // Creator identity: Aritra Saha, goes by Hrik
  assert.match(sys, /made by Aritra Saha, who goes by Hrik/i);
  // Memories are listed and attributed to the browser
  assert.match(sys, /the fan is above my desk/);
  assert.match(sys, /saved in their browser/i);
  // Routines are summarized with schedule vs manual
  assert.match(sys, /good night \(runs 23:00\)/);
  assert.match(sys, /warm-up \(manual\)/);
  assert.match(sys, /You cannot change or run routines/i);
  // Reply-language rules for Hindi and Bengali, native and Latin script
  assert.match(sys, /same language the user used/i);
  assert.match(sys, /Hinglish or Banglish/i);
  assert.match(sys, /Devanagari or Bengali/i);
  // All-8-on confirmation must not be bypassed
  assert.match(sys, /do not try to bypass confirmation/i);
  // No memory or secret leakage beyond the intended fields
  assert.ok(!sys.includes("FAKE-KEY"));
});

console.log(`\n${passed}/${passed} Gemini tests passed.`);
