import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const nluSrc = fs.readFileSync(path.resolve(__dirname, "../firmware/web/src/june_nlu.js"), "utf8");
const langSrc = fs.readFileSync(path.resolve(__dirname, "../firmware/web/src/june_lang.js"), "utf8");

vm.runInThisContext(nluSrc);
vm.runInThisContext(langSrc);
const NLU = globalThis.RyvoNLU;
const Lang = globalThis.RyvoLang;

assert.ok(NLU && Lang, "modules must attach to globalThis");

// Also verify browser-like environment (window only)
const browserCtx = { window: {} };
browserCtx.globalThis = browserCtx;
vm.runInNewContext(nluSrc, browserCtx);
vm.runInNewContext(langSrc, browserCtx);
assert.ok(browserCtx.RyvoLang && browserCtx.RyvoNLU, "browser global attach failed");

const NAMES = ["Light", "Fan", "Spare 3", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"];
const ALL_OFF = { relays: [false, false, false, false, false, false, false, false] };
const ALL_ON = { relays: [true, true, true, true, true, true, true, true] };

function ctx(o = {}) {
  return {
    names: [...NAMES],
    ...ALL_OFF,
    autoMode: false, bmeConnected: true, mcpConnected: true, temp: 25.4, hum: 58,
    press: 1012.3, mq2: 0.42, motion: false, rssi: -62, timers: [],
    memory: NLU.createMemory(), now: new Date(2026, 11, 24, 14, 15, 0),
    memories: [], routines: [null, null, null, null, null, null], runningRoutine: null,
    ...o,
  };
}

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}

// Full pipeline: raw user text -> route -> engine -> localized reply
function pipeline(raw, o = {}, mem) {
  const c = ctx(o);
  if (mem) c.memory = mem;
  const r = Lang.route(raw, c);
  const out = r.text ? NLU.process(r.text, c) : null;
  const reply = out ? Lang.render(out, r.meta || {}, c, r.lang) : Lang.render({ handled: true, actions: [], memory: c.memory }, {}, c, r.lang);
  return { r, out, reply };
}

const isBn = (s) => /[\u0980-\u09FF]/.test(s);
const isHi = (s) => /[\u0900-\u097F]/.test(s);

// ---------------------------------------------------------------------------
// 1. Detection
// ---------------------------------------------------------------------------
test("detect: scripts and languages", () => {
  assert.equal(Lang.detect("turn on the light").lang, "en");
  assert.equal(Lang.detect("fan band karo").lang, "hi");
  assert.equal(Lang.detect("fan band karo").script, "latin");
  assert.equal(Lang.detect("pakha bondho koro").lang, "bn");
  assert.equal(Lang.detect("লাইট বন্ধ করো").lang, "bn");
  assert.equal(Lang.detect("লাইট বন্ধ করো").script, "native");
  assert.equal(Lang.detect("पंखा चालू करो").lang, "hi");
  assert.equal(Lang.detect("पंखा चालू करो").script, "native");
  assert.equal(Lang.detect("koto baje").lang, "bn");
  assert.equal(Lang.detect("kitne baje").lang, "hi");
  assert.equal(Lang.detect("light बন্ধ করো").lang, "bn", "mixed English+Bengali");
});

// ---------------------------------------------------------------------------
// 2. Bengali native script: switch commands + negations (offline)
// ---------------------------------------------------------------------------
test("bengali native: on, off, toggle-ish, all off, all on confirm", () => {
  const c1 = ctx();
  let p = pipeline("পাখা চালু করো", {}, NLU.createMemory());
  assert.deepEqual(p.out.actions, [{ type: "switch", idx: 1, action: "turn_on" }]);
  assert.ok(isBn(p.reply.text), `Bengali reply: ${p.reply.text}`);
  assert.ok(/চালু/.test(p.reply.text), p.reply.text);

  p = pipeline("লাইট বন্ধ করো");
  assert.deepEqual(p.out.actions, [{ type: "switch", idx: 0, action: "turn_off" }]);
  assert.ok(/বন্ধ/.test(p.reply.text), p.reply.text);

  p = pipeline("সব বন্ধ করো");
  assert.deepEqual(p.out.actions, [{ type: "all_switches", action: "turn_off" }]);
  assert.ok(/সব/.test(p.reply.text), p.reply.text);

  p = pipeline("সব চালু করো");
  assert.equal(p.out.actions.length, 0, "all-on must never execute directly");
  assert.equal(p.out.needsConfirmation, true);
  assert.ok(isBn(p.reply.text) && /চালু/.test(p.reply.text), p.reply.text);
  assert.ok(/৮/.test(p.reply.confirmLabel), `localized confirm label: ${p.reply.confirmLabel}`);
});

test("bengali native: negations never switch", () => {
  for (const t of ["লাইট বন্ধ কোরো না", "পাখা চালু কোরো না", "সব বন্ধ কোরো না"]) {
    const p = pipeline(t);
    assert.equal(p.out.actions.length, 0, t);
    assert.ok(isBn(p.reply.text), t);
    assert.ok(/ছুঁচি না|রাখলাম/.test(p.reply.text), `${t} -> ${p.reply.text}`);
  }
});

test("bengali native: timers with Bengali digits and duration words", () => {
  const p1 = pipeline("পাখা ১০ মিনিট পরে বন্ধ করো");
  assert.deepEqual(p1.out.actions, [{ type: "timer_set", target: 2, action: 0, seconds: 600 }]);
  assert.ok(/১০/.test(p1.reply.text), p1.reply.text);
  const p2 = pipeline("লাইট এক ঘণ্টা পরে চালু করো");
  assert.deepEqual(p2.out.actions, [{ type: "timer_set", target: 1, action: 1, seconds: 3600 }]);
});

test("bengali native: status, time, creator", () => {
  const p1 = pipeline("কী চালু আছে", ALL_ON);
  assert.ok(/চালু/.test(p1.reply.text) && /Light/.test(p1.reply.text), p1.reply.text);
  const p2 = pipeline("সব সুইচ বন্ধ আছে?", ALL_ON);
  const p3 = pipeline("কে তোমাকে বানিয়েছে");
  assert.ok(/অরিত্র সাহা/.test(p3.reply.text) && /হৃক/.test(p3.reply.text), p3.reply.text);
  const p4 = pipeline("কটা বাজে");
  assert.ok(isBn(p4.reply.text) && /সময়/.test(p4.reply.text), p4.reply.text);
});

test("bengali native: memory and recall", () => {
  const p1 = pipeline("মনে রেখো পাখা আমার ডেস্কের উপরে আছে");
  assert.deepEqual(p1.out.actions, [{ type: "memory_add", text: "fan আমার ডেস্কের উপরে is" }]);
  assert.ok(p1.r.meta.memTextRaw && /পাখা আমার ডেস্কের উপরে/.test(p1.r.meta.memTextRaw), "raw memory fidelity");
  assert.ok(/পাখা আমার ডেস্কের উপরে আছে/.test(p1.reply.text), p1.reply.text);

  const p2 = pipeline("পাখা কোথায়", { memories: ["পাখা আমার ডেস্কের উপরে আছে"] });
  assert.ok(/পাখা আমার ডেস্কের উপরে/.test(p2.reply.text), p2.reply.text);
  assert.equal(p2.out.actions.length, 0);
});

test("bengali native: routine creation with schedule", () => {
  const p = pipeline("রুটিন বানাও গুড নাইট: লাইট বন্ধ, পাখা চালু, এক ঘণ্টা পরে পাখা বন্ধ, রোজ রাত ১০:৩০ টায়");
  assert.equal(p.out.actions.length, 1, p.reply.text);
  const a = p.out.actions[0];
  assert.equal(a.type, "routine_save");
  assert.equal(a.slot, 0);
  assert.deepEqual(a.steps, [{ ch: 1, act: 0 }, { ch: 2, act: 1 }, { wait: 3600 }, { ch: 2, act: 0 }]);
  assert.equal(a.time, "22:30");
  assert.equal(a.days, 127);
  assert.ok(isBn(p.reply.text), p.reply.text);
});

// ---------------------------------------------------------------------------
// 3. Bengali Latin script (Banglish)
// ---------------------------------------------------------------------------
test("banglish: switch commands, negation, all-on confirm", () => {
  let p = pipeline("pakha bondho koro");
  assert.deepEqual(p.out.actions, [{ type: "switch", idx: 1, action: "turn_off" }]);
  assert.ok(isBn(p.reply.text), `reply in Bengali script: ${p.reply.text}`);

  p = pipeline("bati nivo");
  assert.deepEqual(p.out.actions, [{ type: "switch", idx: 0, action: "turn_off" }]);

  p = pipeline("light bondho koro na");
  assert.equal(p.out.actions.length, 0, "negation must not switch");
  assert.ok(isBn(p.reply.text), p.reply.text);

  p = pipeline("shob chalu koro");
  assert.equal(p.out.needsConfirmation, true);
  assert.equal(p.out.actions.length, 0);

  p = pipeline("shob bondho koro");
  assert.deepEqual(p.out.actions, [{ type: "all_switches", action: "turn_off" }]);
});

test("banglish: timer and memory", () => {
  const p1 = pipeline("pakha dosh minit pore bondho koro");
  assert.deepEqual(p1.out.actions, [{ type: "timer_set", target: 2, action: 0, seconds: 600 }]);
  const p2 = pipeline("mon rakho pakha amar desk er upore ache");
  assert.equal(p2.out.actions[0].type, "memory_add");
  assert.ok(p2.r.meta.memTextRaw && /pakha amar desk/.test(p2.r.meta.memTextRaw), p2.r.meta.memTextRaw);
});

// ---------------------------------------------------------------------------
// 4. Hindi native script
// ---------------------------------------------------------------------------
test("hindi native: switch commands and negations", () => {
  let p = pipeline("पंखा चालू करो");
  assert.deepEqual(p.out.actions, [{ type: "switch", idx: 1, action: "turn_on" }]);
  assert.ok(isHi(p.reply.text) && /चालू/.test(p.reply.text), p.reply.text);

  p = pipeline("लाइट बंद करो");
  assert.deepEqual(p.out.actions, [{ type: "switch", idx: 0, action: "turn_off" }]);

  p = pipeline("लाइट बंद मत करो");
  assert.equal(p.out.actions.length, 0);
  assert.ok(isHi(p.reply.text), p.reply.text);

  p = pipeline("सब बंद करो");
  assert.deepEqual(p.out.actions, [{ type: "all_switches", action: "turn_off" }]);
  assert.ok(isHi(p.reply.text), p.reply.text);

  p = pipeline("सब चालू करो");
  assert.equal(p.out.needsConfirmation, true);
  assert.equal(p.out.actions.length, 0);
});

test("hindi native: timers, status, creator, memory, routine", () => {
  const p1 = pipeline("पंखा दस मिनट बाद बंद करो");
  assert.deepEqual(p1.out.actions, [{ type: "timer_set", target: 2, action: 0, seconds: 600 }]);
  assert.ok(/१०|10/.test(p1.reply.text), p1.reply.text);

  const p2 = pipeline("क्या चालू है", ALL_ON);
  assert.ok(/चालू/.test(p2.reply.text) && /Light/.test(p2.reply.text), p2.reply.text);

  const p3 = pipeline("तुम्हें किसने बनाया");
  assert.ok(/अरित्र साहा/.test(p3.reply.text) && /हृक/.test(p3.reply.text), p3.reply.text);

  const p4 = pipeline("याद रखो कि पंखा मेरी मेज़ के ऊपर है");
  assert.equal(p4.out.actions[0].type, "memory_add");
  assert.ok(p4.r.meta.memTextRaw && /पंखा मेरी मेज़/.test(p4.r.meta.memTextRaw), p4.r.meta.memTextRaw);

  const p5 = pipeline("पंखा कहाँ है", { memories: ["पंखा मेरी मेज़ के ऊपर है"] });
  assert.ok(/पंखा मेरी मेज़/.test(p5.reply.text), p5.reply.text);

  const p6 = pipeline("रूटीन बनाओ गुड नाइट: लाइट बंद, पंखा चालू, एक घंटे बाद पंखा बंद");
  assert.equal(p6.out.actions[0].type, "routine_save");
  assert.equal(p6.out.actions[0].name, "गुड नाइट");
  assert.deepEqual(p6.out.actions[0].steps, [{ ch: 1, act: 0 }, { ch: 2, act: 1 }, { wait: 3600 }, { ch: 2, act: 0 }]);
});

// ---------------------------------------------------------------------------
// 5. Hinglish (Latin Hindi)
// ---------------------------------------------------------------------------
test("hinglish: commands, negation, confirm, timer", () => {
  let p = pipeline("fan band karo");
  assert.deepEqual(p.out.actions, [{ type: "switch", idx: 1, action: "turn_off" }]);
  assert.ok(isHi(p.reply.text), `Hindi script reply: ${p.reply.text}`);

  p = pipeline("batti jala do");
  assert.deepEqual(p.out.actions, [{ type: "switch", idx: 0, action: "turn_on" }]);

  p = pipeline("light band mat karo");
  assert.equal(p.out.actions.length, 0);
  assert.ok(isHi(p.reply.text), p.reply.text);

  p = pipeline("sab chalu karo");
  assert.equal(p.out.needsConfirmation, true);

  p = pipeline("pankha das minute baad band karo");
  assert.deepEqual(p.out.actions, [{ type: "timer_set", target: 2, action: 0, seconds: 600 }]);

  p = pipeline("yaad rakh ki fan meri desk ke upar hai");
  assert.equal(p.out.actions[0].type, "memory_add");
  assert.ok(/fan meri desk ke upar hai/.test(p.r.meta.memTextRaw), p.r.meta.memTextRaw);
});

// ---------------------------------------------------------------------------
// 6. Confirmation flow in Bengali and Hindi
// ---------------------------------------------------------------------------
test("confirm flow: bengali yes/no words map to confirm/cancel", () => {
  const c = ctx();
  const ask = pipeline("shob chalu koro", {}, NLU.createMemory());
  assert.ok(ask.out.memory.pendingConfirm, "pending confirm set");
  const mem = ask.out.memory;
  assert.equal(Lang.route("হ্যাঁ", { memory: mem }).text, "yes");
  assert.equal(Lang.route("না থাক", { memory: mem }).text, "cancel");
  assert.equal(Lang.route("hyan", { memory: mem }).text, "yes");
  assert.equal(Lang.route("na thak", { memory: mem }).text, "cancel");
  const yes = Lang.route("হ্যাঁ", { memory: mem });
  const out = NLU.process(yes.text, { ...c, memory: mem });
  assert.deepEqual(out.actions, [{ type: "all_switches", action: "turn_on" }]);
  const rep = Lang.render(out, yes.meta || {}, c, "bn");
  assert.ok(/আটটা চালু/.test(rep.text), rep.text);
});

test("confirm flow: hindi yes words", () => {
  const c = ctx();
  const ask = pipeline("sab chalu karo");
  assert.ok(ask.out.memory.pendingConfirm, "pending confirm set");
  const mem = ask.out.memory;
  const yes = Lang.route("हाँ कर दो", { memory: mem });
  assert.equal(yes.text, "yes");
  const out = NLU.process(yes.text, { ...c, memory: mem });
  assert.deepEqual(out.actions, [{ type: "all_switches", action: "turn_on" }]);
  const rep = Lang.render(out, yes.meta || {}, c, "hi");
  assert.ok(/आठों चालू/.test(rep.text), rep.text);
});

// ---------------------------------------------------------------------------
// 7. Mixed language + fallbacks
// ---------------------------------------------------------------------------
test("mixed: English switch name inside Bengali command", () => {
  const p = pipeline("light বন্ধ করো");
  assert.equal(p.r.lang, "bn");
  assert.deepEqual(p.out.actions, [{ type: "switch", idx: 0, action: "turn_off" }]);
});

test("untranslatable non-English falls to localized fallback, not a switch", () => {
  const p = pipeline("আজকে আকাশ খুব সুন্দর");
  assert.equal(p.out ? p.out.actions.length : 0, 0);
  assert.ok(isBn(p.reply.text), p.reply.text);
});

test("english passes through untouched", () => {
  const c = ctx();
  const r = Lang.route("turn on the light", c);
  assert.equal(r.lang, "en");
  assert.equal(r.text, "turn on the light");
  assert.equal(r.meta, null);
});

// ---------------------------------------------------------------------------
// 8. Formatters and notes
// ---------------------------------------------------------------------------
test("formatters: durations, days, clock in native digits", () => {
  assert.equal(Lang.formatDur(3600, "hi"), "१ घंटा");
  assert.equal(Lang.formatDur(5400, "bn"), "১ ঘণ্টা ৩০ মিনিট");
  assert.equal(Lang.formatDur(45, "hi"), "४५ सेकंड");
  assert.equal(Lang.daysDescL(31, "hi"), "हफ़्ते के दिन");
  assert.equal(Lang.daysDescL(127, "bn"), "রোজ");
  assert.equal(Lang.daysDescL(96, "bn"), "উইকেন্ড");
  assert.ok(/১০/.test(Lang.fmt12L("22:30", "bn")), Lang.fmt12L("22:30", "bn"));
});

test("voice notes exist for both languages", () => {
  assert.ok(isHi(Lang.voiceNote("hi")) && /आवाज़/.test(Lang.voiceNote("hi")));
  assert.ok(isBn(Lang.voiceNote("bn")) && /ভয়েস/.test(Lang.voiceNote("bn")));
  assert.ok(isHi(Lang.secretRefusal("hi")) && /पासवर्ड/.test(Lang.secretRefusal("hi")));
  assert.ok(isBn(Lang.secretRefusal("bn")) && /পাসওয়ার্ড/.test(Lang.secretRefusal("bn")));
  assert.ok(/passwords or keys/.test(Lang.secretRefusal("en")));
});

test("configured names survive translation: renamed switch works in bengali", () => {
  const bnNames = ["Light", "পাখি", "Spare 3", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"];
  // The dictionary maps পাখা->fan, but পাখি as a NAME must stay verbatim for the NLU.
  const p = pipeline("পাখি চালু করো", { names: bnNames });
  assert.deepEqual(p.out.actions, [{ type: "switch", idx: 1, action: "turn_on" }], JSON.stringify(p.out.actions));
  assert.ok(isBn(p.reply.text) && /পাখি/.test(p.reply.text), p.reply.text);

  // Multi-word bengali name must not be torn apart by token translation.
  const mw = ["Light", "Fan", "বিছানার পাখা", "Spare 4", "Spare 5", "Spare 6", "Spare 7", "Spare 8"];
  const p2 = pipeline("বিছানার পাখা চালু করো", { names: mw });
  assert.deepEqual(p2.out.actions, [{ type: "switch", idx: 2, action: "turn_on" }], JSON.stringify(p2.out.actions));
});

test("confirm flow: english words stay on the english path (B3)", () => {
  const ask = pipeline("turn on everything");
  assert.ok(ask.out.memory.pendingConfirm, "pending confirm set");
  const mem = ask.out.memory;
  // English confirm/cancel words must not be re-routed to Hindi/Bengali.
  const yes = Lang.route("yes", { memory: mem });
  assert.equal(yes.lang, "en");
  assert.equal(yes.text, "yes");
  assert.equal(yes.meta, null);
  const no = Lang.route("nope", { memory: mem });
  assert.equal(no.lang, "en");
  assert.equal(no.text, "nope");
  const out = NLU.process("yes", { ...ctx(), memory: mem });
  assert.deepEqual(out.actions, [{ type: "all_switches", action: "turn_on" }]);
  assert.ok(/eight/.test(out.reply), out.reply); // English reply, not Hindi/Bengali
  assert.equal(NLU.isConfirmWord("Yes."), true);
  assert.equal(NLU.isConfirmWord("nope"), false);
  assert.equal(NLU.isCancelWord("nope"), true);
  assert.equal(NLU.isCancelWord("yes"), false);
});

test("confirm flow: localized words still map", () => {
  const ask = pipeline("shob chalu koro");
  const mem = ask.out.memory;
  assert.equal(Lang.route("हाँ", { memory: mem }).lang, "hi");
  assert.equal(Lang.route("হ্যাঁ", { memory: mem }).text, "yes");
  assert.equal(Lang.route("na thak", { memory: mem }).text, "cancel");
});

test("na-as-or: on/off disjunction questions answer, never negate (B4)", () => {
  let p = pipeline("লাইট চালু আছে না বন্ধ আছে?", ALL_ON);
  assert.equal(p.r.meta.neg, false, "না between states must not be negation");
  assert.equal(p.out.actions.length, 0);
  assert.ok(isBn(p.reply.text) && /চালু/.test(p.reply.text), p.reply.text);
  assert.ok(/Light/.test(p.reply.text), p.reply.text);

  p = pipeline("पंखा चालू ना बंद है?", ALL_OFF);
  assert.equal(p.r.meta.neg, false);
  assert.equal(p.out.actions.length, 0);
  assert.ok(isHi(p.reply.text), p.reply.text);

  p = pipeline("fan chalu na band hai?", ALL_ON);
  assert.equal(p.r.meta.neg, false);
  assert.equal(p.out.actions.length, 0);

  // Trailing না after a verb is still negation and must never switch.
  p = pipeline("লাইট বন্ধ কোরো না");
  assert.equal(p.out.actions.length, 0);
  assert.ok(/ছুঁচি না|রাখলাম/.test(p.reply.text), p.reply.text);

  p = pipeline("पंखा चालू मत करो");
  assert.equal(p.out.actions.length, 0);
});

test("hindi/bengali 'and' splits chained commands (R2)", () => {
  let p = pipeline("लाइट ऑन और पंखा ऑफ");
  assert.deepEqual(p.out.actions.map((a) => [a.idx, a.action]), [[0, "turn_on"], [1, "turn_off"]], JSON.stringify(p.out.actions));

  p = pipeline("লাইট আর পাখা চালু করো");
  assert.deepEqual(p.out.actions.map((a) => [a.idx, a.action]), [[0, "turn_on"], [1, "turn_on"]], JSON.stringify(p.out.actions));

  p = pipeline("light ar fan chalu koro");
  assert.deepEqual(p.out.actions.map((a) => [a.idx, a.action]), [[0, "turn_on"], [1, "turn_on"]], JSON.stringify(p.out.actions));
});

test("चलाओ is recognised as 'on' (R2)", () => {
  const p = pipeline("पंखा चलाओ");
  assert.deepEqual(p.out.actions, [{ type: "switch", idx: 1, action: "turn_on" }], JSON.stringify(p.out.actions));
  assert.ok(isHi(p.reply.text), p.reply.text);
  // "routine chalao" must still mean "run routine", not "on".
  const p2 = pipeline("रूटीन चलाओ");
  assert.equal(p2.out ? p2.out.actions.length : 0, 0, JSON.stringify(p2.out && p2.out.actions));
});

test("pronoun follow-ups resolve context in bengali and hindi (B11)", () => {
  const mem1 = NLU.createMemory();
  mem1.lastRelays = [0];
  const p1 = pipeline("ওটা বন্ধ করো", {}, mem1);
  assert.deepEqual(p1.out.actions, [{ type: "switch", idx: 0, action: "turn_off" }], JSON.stringify(p1.out.actions));
  assert.ok(isBn(p1.reply.text), p1.reply.text);

  const mem2 = NLU.createMemory();
  mem2.lastRelays = [1];
  const p2 = pipeline("isko band karo", {}, mem2);
  assert.deepEqual(p2.out.actions, [{ type: "switch", idx: 1, action: "turn_off" }], JSON.stringify(p2.out.actions));
  assert.ok(isHi(p2.reply.text), p2.reply.text);

  // Without prior context, June must ask, never guess.
  const p3 = pipeline("ओटা बंद करो");
  assert.equal(p3.out.actions.length, 0);
});

test("input that translates to nothing yields a localized fallback (B8)", () => {
  for (const raw of ["করো", "karo"]) {
    const r = Lang.route(raw, { memory: NLU.createMemory() });
    assert.equal(r.text, null, raw);
    // handleJune calls render with handled:false when route returns no text.
    const rr = Lang.render({ handled: false, actions: [], memory: NLU.createMemory() }, {}, ctx(), r.lang);
    assert.ok(typeof rr.text === "string" && rr.text.trim().length > 0, `no empty bubble for ${raw}`);
    assert.ok(r.lang === "bn" ? isBn(rr.text) : isHi(rr.text), `${raw} -> ${rr.text}`);
  }
});

// Size report
const rawBytes = Buffer.byteLength(langSrc, "utf8");
assert.ok(rawBytes <= 42000, `File too large: ${rawBytes} bytes`);
console.log(`PASS: ${passed} tests passed (0 failed). june_lang.js = ${rawBytes} bytes raw.`);
