import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const srcDir = path.join(repoRoot, "firmware", "web", "src");
const outJs = path.join(repoRoot, "firmware", "web", "ryvo.js");
const cssPath = path.join(repoRoot, "firmware", "web", "ryvo.css");

const parts = ["june_nlu.js", "june_lang.js", "ryvo_memory.js", "ryvo_voice.js", "ryvo_gemini.js", "ryvo_app.js"];
const bundled = parts
  .map((name) => `/* --- ${name} --- */\n` + fs.readFileSync(path.join(srcDir, name), "utf8").trim())
  .join("\n\n") + "\n";

fs.writeFileSync(outJs, bundled, "utf8");

for (const [label, file] of [["ryvo.css", cssPath], ["ryvo.js", outJs]]) {
  const raw = fs.readFileSync(file);
  const gz = zlib.gzipSync(raw, { level: 9 });
  console.log(`${label}: raw=${raw.length} B, gzip=${gz.length} B`);
}
