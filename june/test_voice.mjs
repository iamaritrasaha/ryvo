import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const modulePath = path.resolve(__dirname, "../firmware/web/src/ryvo_voice.js");
const sourceCode = fs.readFileSync(modulePath, "utf8");

await import("../firmware/web/src/ryvo_voice.js");
const RyvoVoice = globalThis.RyvoVoice;

function createMockStorage(initial = {}, opts = {}) {
  const map = new Map(Object.entries(initial));
  return {
    getItem(k) {
      if (opts.throwGet) throw new Error("SecurityError: storage blocked");
      return map.has(k) ? map.get(k) : null;
    },
    setItem(k, v) {
      if (opts.throwSet) throw new Error("QuotaExceededError");
      map.set(k, String(v));
    },
    dump() {
      return Object.fromEntries(map.entries());
    },
  };
}

class MockUtterance {
  constructor(text) {
    this.text = text;
    this.voice = null;
    this.lang = "";
    this.rate = 1;
    this.pitch = 1;
  }
}

function createMockSynth(initialVoices = [], opts = {}) {
  let voices = initialVoices;
  const listeners = new Map();
  const events = [];
  const spoken = [];

  const synth = {
    getVoices() {
      if (opts.throwGetVoices) throw new Error("getVoices failed");
      return voices;
    },
    speak(utt) {
      if (opts.throwSpeak) throw new Error("speak failed");
      events.push("speak");
      spoken.push(utt);
    },
    cancel() {
      if (opts.throwCancel) throw new Error("cancel failed");
      events.push("cancel");
    },
    _setVoices(next) {
      voices = next;
    },
    _emitVoicesChanged() {
      if (opts.legacyEvents) {
        if (typeof synth.onvoiceschanged === "function") synth.onvoiceschanged({ type: "voiceschanged" });
        return;
      }
      const list = listeners.get("voiceschanged") || [];
      for (const fn of [...list]) fn({ type: "voiceschanged" });
    },
    _events: events,
    _spoken: spoken,
    _listenerCount(type = "voiceschanged") {
      return (listeners.get(type) || []).length;
    },
  };

  if (opts.legacyEvents) {
    synth.onvoiceschanged = opts.prevHandler || null;
  } else {
    synth.addEventListener = (type, fn) => {
      if (!listeners.has(type)) listeners.set(type, []);
      listeners.get(type).push(fn);
    };
    synth.removeEventListener = (type, fn) => {
      if (!listeners.has(type)) return;
      listeners.set(type, listeners.get(type).filter((x) => x !== fn));
    };
  }

  return synth;
}

const results = [];
function test(name, fn) {
  try {
    fn();
    results.push({ name, ok: true });
  } catch (err) {
    results.push({ name, ok: false, err });
  }
}

test("contract exports and compact file size (< 12 KB raw)", () => {
  assert.ok(RyvoVoice && typeof RyvoVoice === "object");
  assert.equal(typeof RyvoVoice.create, "function");
  assert.equal(typeof RyvoVoice.rankVoices, "function");
  assert.equal(typeof RyvoVoice.sanitizeForSpeech, "function");
  assert.equal(RyvoVoice.PREVIEW_TEXT, "Hi, I'm June. Ready whenever you need me.");
  assert.ok(Buffer.byteLength(sourceCode, "utf8") < 12288, `expected < 12288 bytes, got ${Buffer.byteLength(sourceCode, "utf8")}`);
});

test("rankVoices handles Android Chrome realistic list", () => {
  const input = [
    { voiceURI: "hi-in-x-hia-network", name: "Google हिन्दी", lang: "hi-IN", localService: false },
    { voiceURI: "Google US English", name: "Google US English", lang: "en-US", localService: false },
    { voiceURI: "Google UK English Female", name: "Google UK English Female", lang: "en-GB", localService: false },
    { voiceURI: "en-in-x-end-local", name: "English (India)", lang: "en-IN", localService: true },
    { voiceURI: "en-in-x-ene-network", name: "English (India)", lang: "en-IN", localService: false },
  ];
  const snapshot = JSON.stringify(input);
  const ranked = RyvoVoice.rankVoices(input);

  assert.equal(JSON.stringify(input), snapshot, "input must not be mutated");
  assert.deepEqual(
    ranked.map((v) => v.voiceURI),
    [
      "en-in-x-ene-network",
      "en-in-x-end-local",
      "Google UK English Female",
      "Google US English",
      "hi-in-x-hia-network",
    ]
  );
  assert.equal(ranked[0].isEnIn, true);
  assert.equal(ranked[4].isEnIn, false);
  assert.strictEqual(ranked[0].raw, input[4]);
});

test("rankVoices handles iOS Safari realistic list with novelty voices", () => {
  const input = [
    { voiceURI: "com.apple.ttsbundle.Amelie-compact", name: "Amélie", lang: "fr-FR", localService: true },
    { voiceURI: "com.apple.voice.compact.hi-IN.Lekha", name: "Lekha", lang: "hi-IN", localService: true },
    { voiceURI: "com.apple.speech.synthesis.voice.Zarvox", name: "Zarvox", lang: "en-US", localService: true },
    { voiceURI: "com.apple.speech.synthesis.voice.Albert", name: "Albert", lang: "en-US", localService: true },
    { voiceURI: "com.apple.speech.synthesis.voice.Bubbles", name: "Bubbles", lang: "en-US", localService: true },
    { voiceURI: "com.apple.voice.compact.en-US.Samantha", name: "Samantha", lang: "en-US", localService: true },
    { voiceURI: "com.apple.voice.compact.en-GB.Daniel", name: "Daniel", lang: "en-GB", localService: true },
    { voiceURI: "com.apple.voice.enhanced.en-US.Samantha", name: "Samantha (Enhanced)", lang: "en-US", localService: true },
    { voiceURI: "com.apple.voice.compact.en-IN.Rishi", name: "Rishi", lang: "en-IN", localService: true },
    { voiceURI: "com.apple.voice.enhanced.en-IN.Rishi", name: "Rishi (Enhanced)", lang: "en-IN", localService: true },
    { voiceURI: "com.apple.voice.premium.en-IN.Veena", name: "Veena (Premium)", lang: "en-IN", localService: true },
    { voiceURI: "com.apple.ttsbundle.siri_female_en-IN_compact", name: "Siri Voice 1", lang: "en-IN", localService: true },
  ];
  const ranked = RyvoVoice.rankVoices(input);
  const names = ranked.map((v) => v.name);

  assert.deepEqual(names.slice(0, 4), [
    "Rishi (Enhanced)",
    "Veena (Premium)",
    "Siri Voice 1",
    "Rishi",
  ]);
  assert.equal(ranked[0].isNatural, true);
  assert.equal(ranked[3].isNatural, false);
  assert.equal(names[4], "Samantha (Enhanced)");
  assert.equal(names[5], "Daniel");
  assert.equal(names[6], "Samantha");
  assert.deepEqual(names.slice(7, 10), ["Albert", "Bubbles", "Zarvox"]);
  assert.deepEqual(names.slice(10), ["Amélie", "Lekha"]);
});

test("rankVoices handles Windows/Edge realistic list", () => {
  const input = [
    { voiceURI: "de-DE-Hedda", name: "Microsoft Hedda - German (Germany)", lang: "de-DE", localService: true },
    { voiceURI: "en-US-David", name: "Microsoft David - English (United States)", lang: "en-US", localService: true },
    { voiceURI: "en-US-Zira", name: "Microsoft Zira - English (United States)", lang: "en-US", localService: true },
    { voiceURI: "en-US-AriaNeural", name: "Microsoft Aria Online (Natural) - English (United States)", lang: "en-US", localService: false },
    { voiceURI: "en-IN-Ravi", name: "Microsoft Ravi - English (India)", lang: "en-IN", localService: true },
    { voiceURI: "en-IN-Heera", name: "Microsoft Heera - English (India)", lang: "en-IN", localService: true },
    { voiceURI: "en-IN-PrabhatNeural", name: "Microsoft Prabhat Online (Natural) - English (India)", lang: "en-IN", localService: false },
    { voiceURI: "en-IN-NeerjaNeural", name: "Microsoft Neerja Online (Natural) - English (India)", lang: "en-IN", localService: false },
  ];
  const ranked = RyvoVoice.rankVoices(input);
  assert.deepEqual(
    ranked.map((v) => v.voiceURI),
    [
      "en-IN-NeerjaNeural",
      "en-IN-PrabhatNeural",
      "en-IN-Heera",
      "en-IN-Ravi",
      "en-US-AriaNeural",
      "en-US-David",
      "en-US-Zira",
      "de-DE-Hedda",
    ]
  );
  assert.equal(ranked[0].isNatural, true);
  assert.equal(ranked[2].isEnIn, true);
  assert.equal(ranked[2].isNatural, false);
  assert.equal(ranked[4].isNatural, true);
});

test("rankVoices handles en_IN underscore, all known names, WaveNet, novelty en-IN, and alphabetical non-English tiebreak", () => {
  const input = [
    { voiceURI: "z-voice", name: "Zoe", lang: "fr-FR", localService: true },
    { voiceURI: "a-voice", name: "Anna", lang: "de-DE", localService: true },
    { voiceURI: "en-in-novel", name: "Zarvox", lang: "en-IN", localService: true },
    { voiceURI: "en-us-std", name: "Alex", lang: "en-US", localService: true },
    { voiceURI: "en-in-wave", name: "Google Wavenet", lang: "en_IN", localService: false },
    { voiceURI: "en-in-swara", name: "Swara", lang: "en_IN", localService: true },
    { voiceURI: "en-in-kavya", name: "Kavya", lang: "en_IN", localService: true },
    { voiceURI: "en-in-isha", name: "Isha", lang: "en_IN", localService: true },
    { voiceURI: "en-in-ananya", name: "Ananya", lang: "en_IN", localService: true },
    { voiceURI: "en-in-lekha", name: "Lekha", lang: "en_IN", localService: true },
    { voiceURI: "en-in-prabhat", name: "Prabhat", lang: "en_IN", localService: true },
    { voiceURI: "en-in-neerja", name: "Neerja", lang: "en_IN", localService: true },
  ];
  const ranked = RyvoVoice.rankVoices(input);
  assert.equal(ranked[0].voiceURI, "en-in-wave");
  assert.equal(ranked[0].isEnIn, true);
  assert.equal(ranked[0].isNatural, true);
  assert.deepEqual(
    ranked.slice(1, 8).map((v) => v.name),
    ["Ananya", "Isha", "Kavya", "Lekha", "Neerja", "Prabhat", "Swara"]
  );
  assert.equal(ranked[8].voiceURI, "en-us-std");
  assert.equal(ranked[9].voiceURI, "en-in-novel");
  assert.deepEqual(ranked.slice(10).map((v) => v.name), ["Anna", "Zoe"]);
});

test("rankVoices deduplicates by voiceURI and name+lang fallback, keeping higher score", () => {
  const input = [
    { voiceURI: "dup-1", name: "Rishi", lang: "en-IN", localService: true },
    { voiceURI: "dup-1", name: "Rishi (Enhanced)", lang: "en-IN", localService: false },
    { name: "Neerja", lang: "en-IN", localService: true },
    { name: "Neerja", lang: "en_IN", localService: false },
    { voiceURI: "a", name: "English (India)", lang: "en-IN", localService: true },
    { voiceURI: "b", name: "English (India)", lang: "en-IN", localService: false },
    null,
    undefined,
    "bad",
  ];
  const ranked = RyvoVoice.rankVoices(input);
  assert.equal(ranked.length, 4);
  assert.deepEqual(
    ranked.map((v) => `${v.voiceURI}|${v.name}`),
    [
      "dup-1|Rishi (Enhanced)",
      "|Neerja",
      "b|English (India)",
      "a|English (India)",
    ]
  );
  assert.equal(ranked[1].localService, false);
  assert.deepEqual(RyvoVoice.rankVoices(null), []);
  assert.deepEqual(RyvoVoice.rankVoices([]), []);
});

test("rankVoices descriptor has exact required keys", () => {
  const [desc] = RyvoVoice.rankVoices([
    { voiceURI: "v1", name: "Neerja Online (Natural)", lang: "en-IN", localService: false },
  ]);
  assert.deepEqual(
    Object.keys(desc).sort(),
    ["isEnIn", "isNatural", "lang", "localService", "name", "raw", "score", "voiceURI"]
  );
  assert.equal(typeof desc.score, "number");
});

test("sanitizeForSpeech strips emojis, pictographs, dingbats, flags, ZWJ, variation selectors", () => {
  assert.equal(RyvoVoice.sanitizeForSpeech("Done! ✅🔥💡🎉"), "Done!");
  assert.equal(RyvoVoice.sanitizeForSpeech("Hello👋world"), "Hello world");
  assert.equal(RyvoVoice.sanitizeForSpeech("Family 👨‍👩‍👧‍👦 India 🇮🇳 OK 👍🏽"), "Family India OK");
  assert.equal(RyvoVoice.sanitizeForSpeech("Alert ⚠️\uFE0F\u200D🌡\uFE0E\u200B check"), "Alert check");
  assert.equal(RyvoVoice.sanitizeForSpeech("✓ Light ★ ON ✖ OFF ©®™"), "Light ON OFF");
  assert.equal(RyvoVoice.sanitizeForSpeech("😀🔥✅⚠️🇮🇳👨‍👩‍👧‍👦\uFE0F\uFE0E\u200D"), "");
  assert.equal(RyvoVoice.sanitizeForSpeech(null), "");
  assert.equal(RyvoVoice.sanitizeForSpeech(undefined), "");
  assert.equal(RyvoVoice.sanitizeForSpeech("   \t\n  "), "");
});

test("sanitizeForSpeech removes markdown, arrows, brackets, pipes, slashes, colons-between-spaces", () => {
  assert.equal(
    RyvoVoice.sanitizeForSpeech("**Light** → _ON_ | `relay_1` ~~old~~ #status"),
    "Light ON relay 1 old status"
  );
  assert.equal(RyvoVoice.sanitizeForSpeech("Light -> Fan => Off ← Back"), "Light Fan Off Back");
  assert.equal(RyvoVoice.sanitizeForSpeech("A --> B <-> C <=> D <- E"), "A B C D E");
  assert.equal(RyvoVoice.sanitizeForSpeech("Check [docs](https://example.com) now"), "Check docs now");
  assert.equal(RyvoVoice.sanitizeForSpeech("Temp : 27.4°C"), "Temp 27.4 degrees");
  assert.equal(RyvoVoice.sanitizeForSpeech("Hello [Room 1] (downstairs) {v2} / test \\ ok | done"), "Hello Room 1 downstairs v2 test ok done");
  assert.equal(RyvoVoice.sanitizeForSpeech("Range 20–30 min…"), "Range 20 to 30 min.");
});

test("sanitizeForSpeech converts units and acronyms naturally without corrupting normal words", () => {
  assert.equal(RyvoVoice.sanitizeForSpeech("27.4°C"), "27.4 degrees");
  assert.equal(RyvoVoice.sanitizeForSpeech("27.4 °C"), "27.4 degrees");
  assert.equal(RyvoVoice.sanitizeForSpeech("-5°C"), "minus 5 degrees");
  assert.equal(RyvoVoice.sanitizeForSpeech("98.6°F"), "98.6 degrees Fahrenheit");
  assert.equal(RyvoVoice.sanitizeForSpeech("27°"), "27 degrees");
  assert.equal(RyvoVoice.sanitizeForSpeech("54%"), "54 percent");
  assert.equal(RyvoVoice.sanitizeForSpeech("0.14 V"), "0.14 volts");
  assert.equal(RyvoVoice.sanitizeForSpeech("3.3V"), "3.3 volts");
  assert.equal(RyvoVoice.sanitizeForSpeech("1 V"), "1 volt");
  assert.equal(RyvoVoice.sanitizeForSpeech("1.0 V"), "1.0 volt");
  assert.equal(RyvoVoice.sanitizeForSpeech("-38 dBm"), "minus 38 decibels");
  assert.equal(RyvoVoice.sanitizeForSpeech("-38 dBm/-60 dBm"), "minus 38 decibels minus 60 decibels");
  assert.equal(RyvoVoice.sanitizeForSpeech("1012 hPa"), "1012 hectopascals");
  assert.equal(RyvoVoice.sanitizeForSpeech("60 s"), "60 seconds");
  assert.equal(RyvoVoice.sanitizeForSpeech("60s"), "60 seconds");
  assert.equal(RyvoVoice.sanitizeForSpeech("1s"), "1 second");
  assert.equal(RyvoVoice.sanitizeForSpeech("10s/20s"), "10 seconds 20 seconds");
  assert.equal(
    RyvoVoice.sanitizeForSpeech("The 1990s were great, buses pass every 30s and total quota stays fine."),
    "The 1990s were great, buses pass every 30 seconds and total quota stays fine."
  );
  assert.equal(RyvoVoice.sanitizeForSpeech("MQ-2"), "M Q 2");
  assert.equal(RyvoVoice.sanitizeForSpeech("mq2"), "M Q 2");
  assert.equal(RyvoVoice.sanitizeForSpeech("BME280"), "B M E 280");
  assert.equal(RyvoVoice.sanitizeForSpeech("MCP23017"), "M C P 2 3 0 1 7");
  assert.equal(RyvoVoice.sanitizeForSpeech("OTA"), "O T A");
  assert.equal(RyvoVoice.sanitizeForSpeech("Wi-Fi"), "Wi-Fi");
  assert.equal(RyvoVoice.sanitizeForSpeech("ESP32"), "E S P 32");
});

test("sanitizeForSpeech keeps realistic JUNE replies warm and clean", () => {
  assert.equal(
    RyvoVoice.sanitizeForSpeech("Hi, I'm June. Ready whenever you need me."),
    "Hi, I'm June. Ready whenever you need me."
  );
  assert.equal(
    RyvoVoice.sanitizeForSpeech("Hi, I'm JUNE — running directly in your browser from the ESP32. No PC needed."),
    "Hi, I'm June, running directly in your browser from the E S P 32. No PC needed."
  );
  assert.equal(
    RyvoVoice.sanitizeForSpeech("BME280: connected. MCP23017 wall switches: connected. Wi-Fi signal: -38 dBm."),
    "B M E 280: connected. M C P 2 3 0 1 7 wall switches: connected. Wi-Fi signal: minus 38 decibels."
  );
  assert.equal(
    RyvoVoice.sanitizeForSpeech("On: Light, Fan. Auto: ON. Temp: 27.4°C. Humidity: 54%. MQ-2: 0.14 V (not a safety alarm)."),
    "On: Light, Fan. Auto: ON. Temp: 27.4 degrees. Humidity: 54 percent. M Q 2: 0.14 volts not a safety alarm."
  );
  assert.equal(
    RyvoVoice.sanitizeForSpeech("Motion → Light · Temp → Fan · MQ-2 controls nothing"),
    "Motion Light Temp Fan M Q 2 controls nothing"
  );
  assert.equal(
    RyvoVoice.sanitizeForSpeech("MQ-2 voltage is 0.14 V. Indicator only — not a safety alarm and controls nothing."),
    "M Q 2 voltage is 0.14 volts. Indicator only, not a safety alarm and controls nothing."
  );
  assert.equal(RyvoVoice.sanitizeForSpeech("   ---   !!!   "), "");
});

test("persistence, clamping, corrupt JSON recovery, and missing voiceURI fallback", () => {
  const storage = createMockStorage();
  const v1 = { voiceURI: "en-IN-NeerjaNeural", name: "Microsoft Neerja Online (Natural)", lang: "en-IN", localService: false };
  const v2 = { voiceURI: "en-US-Aria", name: "Aria", lang: "en-US", localService: true };
  const synth = createMockSynth([v2, v1]);

  const voice = RyvoVoice.create({ storage, synth });
  assert.deepEqual(voice.getPrefs(), { voiceURI: "", rate: 0.98, pitch: 1.02, muted: false });
  assert.equal(voice.getSelectedVoice().voiceURI, "en-IN-NeerjaNeural");

  const updated = voice.setPrefs({ voiceURI: "en-US-Aria", rate: 9.9, pitch: 0.1, muted: 1 });
  assert.deepEqual(updated, { voiceURI: "en-US-Aria", rate: 1.6, pitch: 0.7, muted: true });
  updated.rate = 0.5;
  assert.equal(voice.getPrefs().rate, 1.6, "getPrefs must return a copy");

  const saved = JSON.parse(storage.getItem("ryvo_voice_prefs"));
  assert.deepEqual(saved, { voiceURI: "en-US-Aria", rate: 1.6, pitch: 0.7, muted: true });

  const reloaded = RyvoVoice.create({ storage, synth });
  assert.deepEqual(reloaded.getPrefs(), { voiceURI: "en-US-Aria", rate: 1.6, pitch: 0.7, muted: true });
  assert.equal(reloaded.getSelectedVoice().voiceURI, "en-US-Aria");

  // Clamping lower bound on rate and upper bound on pitch, ignoring invalid values
  reloaded.setPrefs({ rate: 0.1, pitch: 5.0 });
  assert.equal(reloaded.getPrefs().rate, 0.6);
  assert.equal(reloaded.getPrefs().pitch, 1.4);
  reloaded.setPrefs({ rate: "bad", pitch: NaN });
  assert.equal(reloaded.getPrefs().rate, 0.6);
  assert.equal(reloaded.getPrefs().pitch, 1.4);

  // Saved voice disappears -> fallback to top-ranked installed voice
  synth._setVoices([v1]);
  assert.equal(reloaded.getSelectedVoice().voiceURI, "en-IN-NeerjaNeural");

  // Reset voiceURI with null
  reloaded.setPrefs({ voiceURI: null });
  assert.equal(reloaded.getPrefs().voiceURI, "");

  // Corrupt JSON in storage recovers safely
  const badStorage = createMockStorage({ ryvo_voice_prefs: "{not-json" });
  const recovered = RyvoVoice.create({ storage: badStorage, synth, defaultRate: 1.1, defaultPitch: 0.95 });
  assert.deepEqual(recovered.getPrefs(), { voiceURI: "", rate: 1.1, pitch: 0.95, muted: false });

  // Out-of-range stored JSON is clamped on load
  const rangeStorage = createMockStorage({
    ryvo_voice_prefs: JSON.stringify({ voiceURI: 42, rate: -3, pitch: 99, muted: "yes" }),
  });
  const clamped = RyvoVoice.create({ storage: rangeStorage, synth });
  assert.deepEqual(clamped.getPrefs(), { voiceURI: "", rate: 0.6, pitch: 1.4, muted: true });
});

test("speak sanitizes, cancels before speaking, handles mute and preview force=true", () => {
  const prevUtt = globalThis.SpeechSynthesisUtterance;
  globalThis.SpeechSynthesisUtterance = MockUtterance;
  try {
    const storage = createMockStorage();
    const neerja = { voiceURI: "en-IN-Neerja", name: "Neerja Online (Natural)", lang: "en_IN", localService: false };
    const synth = createMockSynth([neerja]);
    const voice = RyvoVoice.create({ storage, synth });

    assert.equal(voice.isSupported(), true);
    assert.equal(voice.speak("Room is 27.4°C 🔥"), true);
    assert.deepEqual(synth._events, ["cancel", "speak"]);
    assert.equal(synth._spoken.length, 1);
    assert.equal(synth._spoken[0].text, "Room is 27.4 degrees");
    assert.strictEqual(synth._spoken[0].voice, neerja);
    assert.equal(synth._spoken[0].lang, "en-IN");
    assert.equal(synth._spoken[0].rate, 0.98);
    assert.equal(synth._spoken[0].pitch, 1.02);

    // Second message cancels first before speaking
    assert.equal(voice.speak("Humidity 54%"), true);
    assert.deepEqual(synth._events, ["cancel", "speak", "cancel", "speak"]);
    assert.equal(synth._spoken[1].text, "Humidity 54 percent");

    // Empty / emoji-only returns false and does not call synth
    assert.equal(voice.speak("🔥✅"), false);
    assert.equal(voice.speak("   "), false);
    assert.equal(synth._events.length, 4);

    // Muting immediately cancels active speech and suppresses speak()
    voice.setPrefs({ muted: true });
    assert.deepEqual(synth._events, ["cancel", "speak", "cancel", "speak", "cancel"]);
    assert.equal(voice.speak("Should be muted"), false);
    assert.equal(synth._spoken.length, 2);

    // Changing rate while already muted must NOT call cancel (avoids interrupting preview)
    voice.setPrefs({ rate: 1.15, pitch: 1.1 });
    assert.equal(synth._events.length, 5);

    // preview() still speaks with force=true even when muted
    assert.equal(voice.preview(), true);
    assert.deepEqual(synth._events, ["cancel", "speak", "cancel", "speak", "cancel", "cancel", "speak"]);
    assert.equal(synth._spoken[2].text, RyvoVoice.PREVIEW_TEXT);
    assert.equal(synth._spoken[2].rate, 1.15);
    assert.equal(synth._spoken[2].pitch, 1.1);

    // stop() calls cancel()
    voice.stop();
    assert.equal(synth._events.at(-1), "cancel");

    // Fallback lang en-IN when no voices are installed
    synth._setVoices([]);
    assert.equal(voice.getSelectedVoice(), null);
    assert.equal(voice.speak("Hi there", true), true);
    assert.equal(synth._spoken[3].lang, "en-IN");
    assert.equal(synth._spoken[3].voice, null);
  } finally {
    if (prevUtt === undefined) delete globalThis.SpeechSynthesisUtterance;
    else globalThis.SpeechSynthesisUtterance = prevUtt;
  }
});

test("onVoicesChange handles initial load, lazy voiceschanged, unsubscribe, and legacy fallback", () => {
  const v1 = { voiceURI: "v1", name: "Rishi", lang: "en-IN", localService: true };
  const v2 = { voiceURI: "v2", name: "Neerja Online (Natural)", lang: "en-IN", localService: false };

  // Chrome-style lazy load (initially empty -> fires on voiceschanged)
  const synth1 = createMockSynth([]);
  const voice1 = RyvoVoice.create({ storage: createMockStorage(), synth: synth1 });
  const calls1 = [];
  const unsub1 = voice1.onVoicesChange((list) => calls1.push(list.map((v) => v.voiceURI)));
  assert.equal(calls1.length, 0);
  assert.equal(synth1._listenerCount(), 1);
  synth1._setVoices([v1, v2]);
  synth1._emitVoicesChanged();
  assert.deepEqual(calls1, [["v2", "v1"]]);
  unsub1();
  assert.equal(synth1._listenerCount(), 0);
  synth1._emitVoicesChanged();
  assert.equal(calls1.length, 1);

  // Safari-style eager load (already populated)
  const synth2 = createMockSynth([v1]);
  const voice2 = RyvoVoice.create({ storage: createMockStorage(), synth: synth2 });
  const calls2 = [];
  const unsub2 = voice2.onVoicesChange((list) => calls2.push(list.map((v) => v.voiceURI)));
  assert.deepEqual(calls2, [["v1"]]);
  unsub2();

  // Legacy onvoiceschanged fallback preserves previous handler and restores on unsubscribe
  let prevCalls = 0;
  const prevHandler = () => { prevCalls++; };
  const synth3 = createMockSynth([], { legacyEvents: true, prevHandler });
  const voice3 = RyvoVoice.create({ storage: createMockStorage(), synth: synth3 });
  const calls3 = [];
  const unsub3 = voice3.onVoicesChange((list) => calls3.push(list.length));
  synth3._setVoices([v1]);
  synth3._emitVoicesChanged();
  assert.equal(prevCalls, 1);
  assert.deepEqual(calls3, [1]);
  unsub3();
  assert.strictEqual(synth3.onvoiceschanged, prevHandler);
});

test("graceful behavior when speechSynthesis, localStorage, or SpeechSynthesisUtterance are unavailable or throw", () => {
  const prevUtt = globalThis.SpeechSynthesisUtterance;
  delete globalThis.SpeechSynthesisUtterance;
  try {
    const vNull = RyvoVoice.create({ storage: null, synth: null });
    assert.equal(vNull.isSupported(), false);
    assert.deepEqual(vNull.getVoices(), []);
    assert.equal(vNull.getSelectedVoice(), null);
    assert.equal(vNull.speak("hello"), false);
    assert.equal(vNull.preview(), false);
    assert.doesNotThrow(() => vNull.stop());
    assert.equal(vNull.setPrefs({ rate: 1.25 }).rate, 1.25);
    const unsub = vNull.onVoicesChange(() => {});
    assert.doesNotThrow(() => unsub());

    // Synth present but SpeechSynthesisUtterance missing -> unsupported
    const synthNoUtt = createMockSynth([{ voiceURI: "v1", name: "Rishi", lang: "en-IN", localService: true }]);
    const vNoUtt = RyvoVoice.create({ storage: createMockStorage(), synth: synthNoUtt });
    assert.equal(vNoUtt.isSupported(), false);
    assert.equal(vNoUtt.speak("hello"), false);

    // Throwing storage & synth methods
    globalThis.SpeechSynthesisUtterance = MockUtterance;
    const badStorage = createMockStorage({}, { throwGet: true, throwSet: true });
    const badSynth = createMockSynth([], { throwGetVoices: true, throwSpeak: true, throwCancel: true });
    const vBad = RyvoVoice.create({ storage: badStorage, synth: badSynth });
    assert.deepEqual(vBad.getVoices(), []);
    assert.equal(vBad.getSelectedVoice(), null);
    assert.equal(vBad.speak("hello"), false);
    assert.doesNotThrow(() => vBad.stop());
    assert.doesNotThrow(() => vBad.setPrefs({ muted: true, rate: 1.2 }));

    // Sandboxed iframe where accessing globalThis.localStorage / speechSynthesis throws
    const sandbox = { console };
    Object.defineProperty(sandbox, "localStorage", {
      get() { throw new Error("SecurityError"); },
    });
    Object.defineProperty(sandbox, "speechSynthesis", {
      get() { throw new Error("SecurityError"); },
    });
    sandbox.globalThis = sandbox;
    vm.runInNewContext(sourceCode, sandbox);
    const vSandbox = sandbox.RyvoVoice.create();
    assert.equal(vSandbox.isSupported(), false);
    assert.deepEqual([...vSandbox.getVoices()], []);
    assert.equal(vSandbox.speak("test"), false);
  } finally {
    if (prevUtt === undefined) delete globalThis.SpeechSynthesisUtterance;
    else globalThis.SpeechSynthesisUtterance = prevUtt;
  }
});

test("voiceForLang and hasVoiceFor resolve exact tag, base language, and miss cleanly", () => {
  const bn = { voiceURI: "bn-IN-1", name: "Bangla Voice", lang: "bn-IN", localService: false };
  const hi = { voiceURI: "hi-IN-1", name: "Hindi Voice", lang: "hi-IN", localService: false };
  const en = { voiceURI: "en-IN-1", name: "Neerja Online (Natural)", lang: "en-IN", localService: false };
  const synth = createMockSynth([bn, hi, en]);
  const voice = RyvoVoice.create({ storage: createMockStorage(), synth });

  assert.strictEqual(voice.voiceForLang("bn-IN").raw, bn);
  assert.strictEqual(voice.voiceForLang("hi-IN").raw, hi);
  assert.strictEqual(voice.voiceForLang("hi_IN").raw, hi, "underscore tags must normalize");
  assert.strictEqual(voice.voiceForLang("bn").raw, bn, "base-language fallback");
  assert.equal(voice.hasVoiceFor("bn-IN"), true);
  assert.equal(voice.hasVoiceFor("hi"), true);
  assert.equal(voice.hasVoiceFor("ta-IN"), false);
  assert.equal(voice.hasVoiceFor(""), false);
  assert.strictEqual(voice.voiceForLang("ta-IN"), null);
  assert.strictEqual(voice.voiceForLang(null), null);
});

test("speak with langTag uses the matching native voice or refuses when absent", () => {
  const prevUtt = globalThis.SpeechSynthesisUtterance;
  globalThis.SpeechSynthesisUtterance = MockUtterance;
  try {
    const bn = { voiceURI: "bn-IN-1", name: "Bangla Voice", lang: "bn-IN", localService: false };
    const hi = { voiceURI: "hi-IN-1", name: "Hindi Voice", lang: "hi-IN", localService: false };
    const en = { voiceURI: "en-IN-1", name: "Neerja Online (Natural)", lang: "en-IN", localService: false };
    const synth = createMockSynth([bn, hi, en]);
    const voice = RyvoVoice.create({ storage: createMockStorage(), synth });

    // Bengali reply: bn-IN voice with bn-IN lang tag
    assert.equal(voice.speak("\u09b8\u09ac \u099a\u09be\u09b2\u09c1", true, "bn-IN"), true);
    assert.equal(synth._spoken.length, 1);
    assert.strictEqual(synth._spoken[0].voice, bn);
    assert.equal(synth._spoken[0].lang, "bn-IN");

    // Hindi reply: hi-IN voice with hi-IN lang tag
    assert.equal(voice.speak("\u0906\u0920\u094b\u0902 \u091a\u093e\u0932\u0942", true, "hi-IN"), true);
    assert.strictEqual(synth._spoken[1].voice, hi);
    assert.equal(synth._spoken[1].lang, "hi-IN");

    // No voice installed for the language: refuse rather than speak with the wrong voice
    assert.equal(voice.speak("vanakkam", true, "ta-IN"), false);
    assert.equal(synth._spoken.length, 2, "refused speech must not queue an utterance");

    // Without a langTag, the selected (top-ranked) voice is used as before
    assert.equal(voice.speak("All eight on", true), true);
    assert.strictEqual(synth._spoken[2].voice, en);
  } finally {
    if (prevUtt === undefined) delete globalThis.SpeechSynthesisUtterance;
    else globalThis.SpeechSynthesisUtterance = prevUtt;
  }
});

const failed = results.filter((r) => !r.ok);
for (const r of results) {
  console.log(`${r.ok ? "PASS" : "FAIL"}  ${r.name}`);
  if (!r.ok) console.error(r.err);
}
console.log(`\n${results.length - failed.length}/${results.length} tests passed.`);
if (failed.length > 0) process.exit(1);
