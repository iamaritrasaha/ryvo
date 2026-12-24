import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const src = fs.readFileSync(path.join(repoRoot, "firmware", "web", "src", "ryvo_memory.js"), "utf8");

const sandbox = { globalThis: null, Date };
sandbox.globalThis = sandbox;
vm.runInNewContext(src, sandbox);
const M = sandbox.RyvoMemory;
assert.ok(M && M.create, "module must attach to globalThis");

// Browser-like attach (window only, no globalThis indirection needed by the module)
const browserCtx = { window: {} };
browserCtx.globalThis = browserCtx;
vm.runInNewContext(src, browserCtx);
assert.ok(browserCtx.RyvoMemory, "browser global attach failed");

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}

function memStorage(behavior) {
  const m = new Map();
  const st = {
    getItem: (k) => (m.has(k) ? m.get(k) : null),
    setItem: (k, v) => {
      if (behavior && behavior.onSet) return behavior.onSet(k, String(v));
      m.set(k, String(v));
    },
    removeItem: (k) => {
      if (behavior && behavior.onRemove) return behavior.onRemove(k);
      m.delete(k);
    },
    _map: m,
  };
  return st;
}

test("exports and size", () => {
  assert.equal(M.MAX_MEMORIES, 50);
  assert.equal(M.MAX_CHARS, 300);
  assert.equal(typeof M.isSecretText, "function");
  const gz = zlib.gzipSync(Buffer.from(src, "utf8"), { level: 9 }).length;
  assert.ok(src.length < 8000, `Unexpected size: ${src.length}`);
  console.log(`      ryvo_memory.js raw=${src.length} B, gzip=${gz} B`);
});

test("add and load roundtrip, persists across instances", () => {
  const st = memStorage();
  const m1 = M.create({ storage: st });
  const r = m1.add("the fan is above my desk");
  assert.ok(r.ok, JSON.stringify(r));
  assert.equal(r.text, "the fan is above my desk");
  const list = m1.load();
  assert.equal(list.length, 1);
  assert.equal(list[0].text, "the fan is above my desk");
  assert.ok(Number.isFinite(list[0].at));
  // A fresh instance over the same storage sees the same memories
  // (Array.from because sandbox-realm arrays fail deepEqual against local literals)
  const m2 = M.create({ storage: st });
  assert.deepEqual(Array.from(m2.load(), (x) => x.text), ["the fan is above my desk"]);
});

test("cleanText strips control chars, collapses whitespace, truncates", () => {
  const m = M.create({ storage: memStorage() });
  const r = m.add("  fan\u0000\u0007above\n\nthe\t desk  ");
  assert.ok(r.ok);
  assert.equal(r.text, "fan above the desk");
  const long = "x".repeat(400);
  const r2 = m.add(long);
  assert.ok(r2.ok);
  assert.equal(r2.text.length, M.MAX_CHARS);
  assert.equal(m.add("   ").reason, "empty");
  assert.equal(m.add("").reason, "empty");
});

test("secret filter: credentials are refused (en)", () => {
  const m = M.create({ storage: memStorage() });
  const cases = [
    "my wifi password is hunter2",
    "pass word for the router: admin123",
    "the api key is sk-abcdefghijklmnop",
    "github token ghp_abcdefghijklmnopqrst",
    "-----BEGIN PRIVATE KEY-----",
    "my ATM pin code is 1234",
    "bearer eyJhbGciOiJIUzI1NiJ9",
    "ssh key id_rsa lives in .ssh",
  ];
  for (const c of cases) {
    assert.equal(m.add(c).reason, "secret", `must refuse: ${c}`);
  }
  assert.equal(m.load().length, 0, "nothing secret may be persisted");
  // module-level helper agrees
  assert.ok(M.isSecretText("password: 1234"));
});

test("secret filter: household wording stays allowed", () => {
  const m = M.create({ storage: memStorage() });
  const cases = [
    "my spare keys are in the drawer",
    "the light switch is behind the sofa",
    "guest wifi network name is HomeNet",
  ];
  for (const c of cases) {
    const r = m.add(c);
    assert.ok(r.ok, `must allow: ${c} -> ${JSON.stringify(r)}`);
  }
  assert.equal(m.load().length, cases.length);
});

test("secret filter: bare 'pass' wording (B13)", () => {
  const m = M.create({ storage: memStorage() });
  const allowed = [
    "remember to pass the salt",
    "my boarding pass is on the table",
    "the mountain pass is scenic",
  ];
  for (const c of allowed) {
    const r = m.add(c);
    assert.ok(r.ok, `must allow: ${c} -> ${JSON.stringify(r)}`);
  }
  const refused = [
    "my pass is 1234",
    "pass code for the safe is 9876",
    "the pass was leaked: 4321",
  ];
  for (const c of refused) {
    assert.equal(m.add(c).reason, "secret", `must refuse: ${c}`);
  }
  assert.equal(m.load().length, allowed.length);
});

test("secret filter: Hindi and Bengali credential words", () => {
  const m = M.create({ storage: memStorage() });
  // Hindi: "mera password hai hunter2"
  const hiSecret = "\u092e\u0947\u0930\u093e \u092a\u093e\u0938\u0935\u0930\u094d\u0921 \u0939\u0948 hunter2";
  assert.equal(m.add(hiSecret).reason, "secret");
  // Bengali: "amar password holo abc123"
  const bnSecret = "\u0986\u092e\u09be\u09b0 \u09aa\u09be\u09b8\u0993\u09df\u09be\u09b0\u09cd\u09a1 \u09b9\u09b2\u09cb abc123";
  assert.equal(m.add(bnSecret).reason, "secret");
  // Bengali: "pin code holo 1234"
  const bnPin = "\u09aa\u09bf\u09a8 \u0995\u09cb\u09a1 \u09b9\u09b2\u09cb 1234";
  assert.equal(m.add(bnPin).reason, "secret");
  // Hindi household memory stays allowed: "pankha meri mez ke paas hai"
  const hiOk = "\u092a\u0902\u0916\u093e \u092e\u0947\u0930\u0940 \u092e\u0947\u091c \u0915\u0947 \u092a\u093e\u0938 \u0939\u0948";
  const r = m.add(hiOk);
  assert.ok(r.ok, JSON.stringify(r));
  // Bengali household memory stays allowed: "light bam dikey achhe"
  const bnOk = "\u09b2\u09be\u0987\u099f \u09ac\u09be\u09ae \u09a6\u09bf\u0995\u09c7 \u0986\u099b\u09c7";
  assert.ok(m.add(bnOk).ok);
  assert.equal(m.load().length, 2);
});

test("capacity: 50 memories, 51st refused, oldest not evicted", () => {
  const m = M.create({ storage: memStorage() });
  for (let i = 1; i <= M.MAX_MEMORIES; i++) {
    const r = m.add(`memory number ${i}`);
    assert.ok(r.ok, `add ${i} failed`);
  }
  assert.equal(m.load().length, M.MAX_MEMORIES);
  const over = m.add("one too many");
  assert.equal(over.ok, false);
  assert.equal(over.reason, "full");
  const list = m.load();
  assert.equal(list.length, M.MAX_MEMORIES);
  assert.equal(list[0].text, "memory number 1", "cap must not silently drop the oldest");
});

test("removeAt / removeLast / clear", () => {
  const m = M.create({ storage: memStorage() });
  m.add("one");
  m.add("two");
  m.add("three");
  const r = m.removeAt(0);
  assert.ok(r.ok);
  assert.equal(r.text, "one");
  const rl = m.removeLast();
  assert.ok(rl.ok);
  assert.equal(rl.text, "three");
  assert.deepEqual(Array.from(m.load(), (x) => x.text), ["two"]);
  assert.equal(m.removeAt(5).reason, "missing");
  assert.equal(m.removeAt(-1).reason, "missing");
  const empty = M.create({ storage: memStorage() });
  assert.equal(empty.removeLast().reason, "missing");
  assert.equal(m.clear(), true);
  assert.equal(m.load().length, 0);
});

test("editAt updates text, refuses secrets and bad indexes", () => {
  const m = M.create({ storage: memStorage() });
  m.add("fan is near the window");
  const r = m.editAt(0, "fan is above my desk");
  assert.ok(r.ok, JSON.stringify(r));
  assert.equal(m.load()[0].text, "fan is above my desk");
  assert.equal(m.editAt(0, "my password is 1234").reason, "secret");
  assert.equal(m.load()[0].text, "fan is above my desk", "refused edit must not change stored text");
  assert.equal(m.editAt(0, "   ").reason, "empty");
  assert.equal(m.editAt(9, "valid text").reason, "missing");
});

test("corrupt or unexpected storage content is ignored safely", () => {
  const st = memStorage();
  const KEY = "ryvo_june_memories";
  const m = M.create({ storage: st });
  st._map.set(KEY, "{not valid json");
  assert.equal(m.load().length, 0);
  st._map.set(KEY, JSON.stringify({ a: 1 }));
  assert.equal(m.load().length, 0);
  st._map.set(KEY, JSON.stringify(["plain string", null, { text: 42 }, { text: "ok" }]));
  const list = m.load();
  assert.equal(list.length, 1, "only the well-formed entry survives");
  assert.equal(list[0].text, "ok");
  // oversized stored arrays are trimmed to the cap (keeps newest)
  const many = [];
  for (let i = 0; i < 60; i++) many.push({ text: `item ${i}`, at: i });
  st._map.set(KEY, JSON.stringify(many));
  const trimmed = m.load();
  assert.equal(trimmed.length, M.MAX_MEMORIES);
  assert.equal(trimmed[0].text, "item 10", "trim keeps the newest entries");
});

test("quota and unavailable storage report clear errors", () => {
  const quota = M.create({
    storage: memStorage({ onSet: () => { const e = new Error("full"); e.name = "QuotaExceededError"; throw e; } }),
  });
  const r = quota.add("fan is above my desk");
  assert.equal(r.ok, false);
  assert.equal(r.reason, "error");
  assert.equal(r.error, "Browser storage is full.");
  const blocked = M.create({
    storage: memStorage({ onSet: () => { throw new Error("blocked"); } }),
  });
  assert.equal(blocked.add("fan is above my desk").error, "Browser blocked saving the memory.");
  // setItem "succeeds" but the value does not stick
  const lying = memStorage({ onSet: () => true });
  const silent = M.create({ storage: lying });
  assert.equal(silent.add("fan is above my desk").error, "Browser did not keep the memory.");
  // no storage at all
  const none = M.create({ storage: null });
  assert.equal(none.add("fan is above my desk").reason, "error");
  assert.equal(none.lastError, "Browser storage is unavailable.");
  assert.equal(none.load().length, 0);
});

test("storage getItem throwing is treated as empty", () => {
  const st = memStorage();
  st.getItem = () => { throw new Error("unreadable"); };
  const m = M.create({ storage: st });
  assert.equal(m.load().length, 0);
});

console.log(`PASS: ${passed} tests passed (0 failed). ryvo_memory.js = ${Buffer.byteLength(src)} bytes raw.`);
