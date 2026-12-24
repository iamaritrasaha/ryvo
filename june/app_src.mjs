// Shared helper: the app source is split into firmware/web/src/ryvo_app/*.js.
// Contract tests read it as the concatenation in filename order - exactly
// what june/build_web.mjs bundles.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const dir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "firmware", "web", "src", "ryvo_app");

export const appSrc = fs
  .readdirSync(dir)
  .filter((f) => f.endsWith(".js"))
  .sort()
  .map((f) => fs.readFileSync(path.join(dir, f), "utf8"))
  .join("");

export const appFiles = fs
  .readdirSync(dir)
  .filter((f) => f.endsWith(".js"))
  .sort();
