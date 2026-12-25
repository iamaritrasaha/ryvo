import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const srcDir = path.join(repoRoot, "firmware", "web", "src");
const outJs = path.join(repoRoot, "firmware", "web", "ryvo.js");
const cssPath = path.join(repoRoot, "firmware", "web", "ryvo.css");

// Standalone parts (order matters: each may use the previous ones).
const parts = ["june_nlu.js", "june_lang.js", "ryvo_memory.js", "ryvo_voice.js", "ryvo_gemini.js", "ryvo_sources.js", "ryvo_wifi.js"];
// The app itself is split into src/ryvo_app/*.js and concatenated in
// filename order - it is emitted as ONE bundle section (header kept
// identical for cache-friendliness), so a pure move of app code leaves
// the bundle byte-identical.
const appDir = path.join(srcDir, "ryvo_app");
const appFiles = fs.readdirSync(appDir).filter((f) => f.endsWith(".js")).sort();
const appContent = appFiles.map((f) => fs.readFileSync(path.join(appDir, f), "utf8")).join("");

const bundled = [
  ...parts.map((name) => `/* --- ${name} --- */\n` + fs.readFileSync(path.join(srcDir, name), "utf8").trim()),
  `/* --- ryvo_app.js --- */\n` + appContent.trim(),
].join("\n\n") + "\n";

fs.writeFileSync(outJs, bundled, "utf8");

for (const [label, file] of [["ryvo.css", cssPath], ["ryvo.js", outJs]]) {
  const raw = fs.readFileSync(file);
  const gz = zlib.gzipSync(raw, { level: 9 });
  console.log(`${label}: raw=${raw.length} B, gzip=${gz.length} B`);
}
