(() => {
"use strict";

const KEY = "ryvo_voice_prefs";
const PREVIEW_TEXT = "Hi, I'm June. Ready whenever you need me.";
const wr = (p) => new RegExp(`(?:^|[^a-z0-9])(${p})(?:$|[^a-z0-9])`, "i");
const NAT_RE = wr("natural|neural|online|enhanced|wavenet|premium|siri|studio|journey|chirp");
const NET_RE = wr("network");
const CMP_RE = wr("compact");
const IN_RE = wr("neerja|prabhat|rishi|veena|heera|lekha|swara|kavya|isha|ananya");
const NOV_RE = wr("zarvox|albert|bubbles|bad news|bahh|bells|boing|cellos|deranged|good news|hysterical|jester|organ|princess|ralph|superstar|trinoids|whisper|wobble|junior|kathy|fred|grandma|grandpa|eddy|flo|reed|rocko|sandy|shelley|eloquence");
const INV_RE = /[\u200B-\u200F\u202A-\u202E\u2060-\u206F\u20E3\uFE00-\uFE0F\uFEFF]/g;
const SYM_RE = /[\p{Extended_Pictographic}\u{1F000}-\u{1FAFF}\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\u{E0020}-\u{E007F}\u2190-\u21FF\u2500-\u27BF\u2B00-\u2BFF©®™•·‣⁃◦§¶†‡]/gu;
const ACRO = [
  [/\bMQ-?2\b/gi, "M Q 2"], [/\bBME-?280\b/gi, "B M E 280"], [/\bMCP-?23017\b/gi, "M C P 2 3 0 1 7"],
  [/\bESP-?32\b/gi, "E S P 32"], [/\bOTA\b/gi, "O T A"], [/\bJUNE\b/g, "June"],
];
const REG = { gb: 10, au: 8, us: 6 };

const isFn = (v) => typeof v === "function";
const isObj = (v) => !!(v && typeof v === "object");
const str = (v) => (typeof v === "string" ? v : "");
const lc = (a, b) => a.localeCompare(b);
const safe = (f) => { try { return f(); } catch { return undefined; } };
const snum = (n) => (n[0] === "-" ? `minus ${n.slice(1)}` : n);
const clamp = (v, lo, hi, fb) => {
  if (v == null || v === "" || typeof v === "boolean") return fb;
  const n = Number(v);
  return Number.isFinite(n) ? (n < lo ? lo : n > hi ? hi : n) : fb;
};

function applyPrefs(dst, src) {
  if (!isObj(src)) return;
  if ("voiceURI" in src) dst.voiceURI = str(src.voiceURI);
  if ("rate" in src) dst.rate = clamp(src.rate, 0.6, 1.6, dst.rate);
  if ("pitch" in src) dst.pitch = clamp(src.pitch, 0.7, 1.4, dst.pitch);
  if ("muted" in src) dst.muted = Boolean(src.muted);
}

function rankVoices(voices) {
  if (!Array.isArray(voices) || !voices.length) return [];
  const seen = new Map();
  for (const v of voices) {
    if (!isObj(v)) continue;
    const voiceURI = str(v.voiceURI);
    const name = str(v.name).trim();
    const lang = str(v.lang).trim();
    const localService = !!v.localService;
    const nl = lang.replace(/_/g, "-").toLowerCase();
    const isEnIn = nl === "en-in" || nl.startsWith("en-in-");
    const isEn = isEnIn || nl === "en" || nl.startsWith("en-");
    const meta = `${name} ${voiceURI}`;
    const isNatural = NAT_RE.test(meta), novel = NOV_RE.test(name), rem = localService ? 0 : 1;
    const net = NET_RE.test(meta) ? 1 : 0, cmp = CMP_RE.test(meta) ? -10 : 0;
    const score = isEnIn
      ? (novel ? 80 : 300 + (isNatural ? 100 : 0) + (IN_RE.test(name) ? 40 : 0) + rem * 20 + net * 10 + cmp)
      : isEn
        ? (novel ? 50 : 120 + (isNatural ? 80 : 0) + (REG[nl.slice(3, 5)] || 2) + rem * 12 + net * 6 + cmp)
        : (isNatural ? 5 : 0) + rem * 2;
    const key = voiceURI.trim() || `${name.toLowerCase()}\0${nl}`;
    const entry = { voiceURI, name, lang, localService, isEnIn, isNatural, score, raw: v };
    const prev = seen.get(key);
    if (!prev || score > prev.score) seen.set(key, entry);
  }
  return [...seen.values()].sort((a, b) =>
    b.score - a.score || lc(a.name, b.name) || lc(a.lang, b.lang) || lc(a.voiceURI, b.voiceURI)
  );
}

function sanitizeForSpeech(text) {
  if (text == null) return "";
  let s = String(text);
  if (!s.trim()) return "";
  s = s.replace(INV_RE, "")
    .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
    .replace(SYM_RE, " ")
    .replace(/<[-=]+>?|[-=]+>/g, " ")
    .replace(/(\d)\s*[–—]\s*(\d)/g, "$1 to $2")
    .replace(/\s*[–—]\s*/g, ", ")
    .replace(/…/g, ".")
    .replace(/[*_`#~]+/g, " ")
    .replace(/(-?\d+(?:\.\d+)?)\s*°\s*[fF](?![a-zA-Z])/g, (_, n) => `${snum(n)} degrees Fahrenheit`)
    .replace(/(-?\d+(?:\.\d+)?)\s*°\s*(?:[cC](?![a-zA-Z]))?/g, (_, n) => `${snum(n)} degrees`)
    .replace(/(-?\d+(?:\.\d+)?)\s*%/g, (_, n) => `${snum(n)} percent`)
    .replace(/(\d+(?:\.\d+)?)\s*[vV](?![a-zA-Z0-9])/g, (_, n) => `${n} ${+n === 1 ? "volt" : "volts"}`)
    .replace(/(?:^|(?<=[\s(,;:/]))(-?\d+(?:\.\d+)?)\s*dBm(?![a-zA-Z0-9])/gi, (_, n) => `${snum(n)} decibels`)
    .replace(/(\d+(?:\.\d+)?)\s*hPa(?![a-zA-Z0-9])/gi, "$1 hectopascals")
    .replace(/(?:^|(?<=[\s(,;:/]))(\d+(?:\.\d+)?)\s*s(?![a-zA-Z0-9'-])/g, (m, n) =>
      !/\s/.test(m) && /^(?:1[89]\d0|20\d0)s$/.test(m) ? m : `${n} ${+n === 1 ? "second" : "seconds"}`);
  for (const [re, rep] of ACRO) s = s.replace(re, rep);
  return s.replace(/[°%()[\]{}|\\/<>^+=@]/g, " ")
    .replace(/\s+-\s+/g, ", ")
    .replace(/\s+:\s+/g, " ")
    .replace(/\s+([.,!?;:])/g, "$1")
    .replace(/([,;:])(?:\s*[,;:])+/g, "$1")
    .replace(/\s+/g, " ")
    .replace(/^[\s,;:\-.!?]+|[\s,;:\-]+$/g, "");
}

function create(opts) {
  const o = isObj(opts) ? opts : {};
  const store = "storage" in o ? o.storage : safe(() => globalThis.localStorage);
  const syn = "synth" in o ? o.synth : safe(() => globalThis.speechSynthesis);
  const prefs = {
    voiceURI: "",
    rate: clamp(o.defaultRate, 0.6, 1.6, 0.98),
    pitch: clamp(o.defaultPitch, 0.7, 1.4, 1.02),
    muted: false,
  };
  if (store && isFn(store.getItem)) applyPrefs(prefs, safe(() => JSON.parse(store.getItem(KEY) || "null")));

  const save = () => store && isFn(store.setItem) && safe(() => store.setItem(KEY, JSON.stringify(prefs)));
  const isSupported = () => !!(syn && isFn(syn.speak) && isFn(syn.cancel) && isFn(syn.getVoices) && isFn(safe(() => globalThis.SpeechSynthesisUtterance)));
  const getVoices = () => (syn && isFn(syn.getVoices) ? safe(() => rankVoices(syn.getVoices())) || [] : []);
  const getSelectedVoice = () => {
    const l = getVoices();
    return l.length ? (prefs.voiceURI && l.find((v) => v.voiceURI === prefs.voiceURI)) || l[0] : null;
  };
  const stop = () => { if (syn && isFn(syn.cancel)) safe(() => syn.cancel()); };
  const getPrefs = () => ({ ...prefs });

  const langOf = (v) => str(v && v.lang).replace(/_/g, "-").toLowerCase();
  const voiceForLang = (tag) => {
    const want = str(tag).replace(/_/g, "-").toLowerCase();
    if (!want) return null;
    const base = want.split("-")[0];
    const list = getVoices();
    const match = (p) => list.filter((v) => langOf(v).startsWith(p));
    return match(want)[0] || (base !== want ? match(base)[0] : null) || null;
  };
  const hasVoiceFor = (tag) => !!voiceForLang(tag);

  function onVoicesChange(cb) {
    if (!isFn(cb)) return () => {};
    const call = (l) => safe(() => cb(l));
    const init = getVoices();
    if (init.length) call(init);
    if (!syn) return () => {};
    const fn = () => call(getVoices());
    if (isFn(syn.addEventListener)) {
      try { syn.addEventListener("voiceschanged", fn); } catch { return () => {}; }
      return () => safe(() => isFn(syn.removeEventListener) && syn.removeEventListener("voiceschanged", fn));
    }
    if ("onvoiceschanged" in syn) {
      const prev = syn.onvoiceschanged;
      let on = true;
      const wrap = function (e) { if (isFn(prev)) safe(() => prev.call(this, e)); if (on) fn(); };
      try { syn.onvoiceschanged = wrap; } catch { return () => {}; }
      return () => { on = false; safe(() => { if (syn.onvoiceschanged === wrap) syn.onvoiceschanged = prev || null; }); };
    }
    return () => {};
  }

  function setPrefs(partial) {
    const wasMuted = prefs.muted;
    applyPrefs(prefs, partial);
    save();
    if (!wasMuted && prefs.muted) stop();
    return getPrefs();
  }

  function speak(text, force = false, langTag = null) {
    if ((!force && prefs.muted) || !isSupported()) return false;
    const clean = sanitizeForSpeech(text);
    if (!clean) return false;
    stop();
    try {
      const utt = new globalThis.SpeechSynthesisUtterance(clean);
      let sel = null;
      if (langTag) {
        sel = voiceForLang(langTag);
        if (!sel) return false;
      } else {
        sel = getSelectedVoice();
      }
      if (sel && sel.raw) utt.voice = sel.raw;
      utt.lang = sel && sel.lang ? sel.lang.replace(/_/g, "-") : (langTag || "en-IN");
      utt.rate = prefs.rate;
      utt.pitch = prefs.pitch;
      syn.speak(utt);
      return true;
    } catch {
      return false;
    }
  }

  return { isSupported, getVoices, getSelectedVoice, onVoicesChange, getPrefs, setPrefs, speak, preview: () => speak(PREVIEW_TEXT, true), stop, hasVoiceFor, voiceForLang };
}

globalThis.RyvoVoice = { create, rankVoices, sanitizeForSpeech, PREVIEW_TEXT };
})();
