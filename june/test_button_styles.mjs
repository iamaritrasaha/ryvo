// Settings-area button styling contract.
//
// The s-btn-primary / s-btn-secondary classes are COLOUR-only; the shape
// (height, radius, padding, font) came from the ".s-btn-row button"
// rule, so any of these buttons created outside a .s-btn-row rendered as
// a browser-default button. This test pins the fix: a standalone ".s-btn"
// base class exists, matches the .s-field input height, carries
// pressed/focus/disabled states, and every colour-only construction in
// the render functions is gone.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const read = (p) => fs.readFileSync(path.resolve(__dirname, "..", p), "utf8");

const css = read("firmware/web/ryvo.css");
const appSrc = read("firmware/web/src/ryvo_app.js");
const bundle = read("firmware/web/ryvo.js");

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}

test("standalone .s-btn base matches the .s-field input height", () => {
  const field = /\.s-field \{[\s\S]*?height: (\d+)px;/.exec(css);
  assert.ok(field, ".s-field height missing");
  const btn = /\.s-btn \{[\s\S]*?height: (\d+)px;/.exec(css);
  assert.ok(btn, ".s-btn base class missing from ryvo.css");
  assert.equal(btn[1], field[1], "button height must equal the input height");
  const block = /\.s-btn \{[\s\S]*?\}/.exec(css)[0];
  assert.match(block, /border-radius: 10px;/, "rounded corners");
  assert.match(block, /padding: 0 14px;/, "horizontal padding");
  assert.match(block, /font: inherit;/, "font must not fall back to the UA default");
});

test("pressed, focus and disabled states cover the whole s-btn family", () => {
  for (const state of [":active", ":focus-visible", ":disabled"]) {
    const re = new RegExp(`\\.s-btn${state}[\\s\\S]*?\\{[^}]*\\}`);
    assert.ok(re.test(css), `.s-btn${state} missing`);
  }
  const act = /\.s-btn:active,([\s\S]*?)\{/.exec(css)[1];
  for (const sel of [".s-btn-row button", ".s-btn-danger", ".msg-confirm-row button"]) {
    assert.ok(act.includes(sel), `:active must include ${sel}`);
  }
  const dis = /\.s-btn:disabled,([\s\S]*?)\{/.exec(css)[1];
  assert.ok(dis.includes(".msg-confirm-row button"), "chat confirm buttons get disabled programmatically");
  assert.ok(/\.s-btn:disabled,[\s\S]*?\{[\s\S]*?cursor: not-allowed;/.test(css), "disabled cursor");
});

test("the previously unstyled buttons now carry the base class", () => {
  // Remember (memory add row), Add step (routine editor),
  // Run + Edit (routine list), Edit + Save + Cancel (memory list).
  assert.ok(appSrc.includes('el("button", "s-btn s-btn-primary", "Remember")'), "Remember button");
  assert.ok(appSrc.includes('el("button", "s-btn s-btn-secondary", "Add step")'), "Add step button");
  assert.ok(appSrc.includes('el("button", "s-btn s-btn-secondary", "Run")'), "Run button");
});

test("render functions create no colour-only buttons", () => {
  // renderRoutines and renderMemoryList rebuild DOM per render; every
  // s-btn-* button they create must include the standalone base.
  for (const fn of ["renderRoutines", "renderMemoryList"]) {
    const m = new RegExp(`function ${fn}\\(\\) \\{([\\s\\S]*?)\\n  \\}`).exec(appSrc);
    assert.ok(m, `${fn} not found`);
    assert.ok(
      !m[1].includes('el("button", "s-btn-primary"') && !m[1].includes('el("button", "s-btn-secondary"'),
      `${fn} still creates a button without the .s-btn base class`
    );
  }
});

test("committed bundle is in sync with the js source", () => {
  // ryvo.js bundles only the JavaScript (ryvo.css is embedded separately).
  assert.ok(bundle.includes('"s-btn s-btn-primary", "Remember"'), "bundle missing the Remember fix - run node june/build_web.mjs");
});

console.log(`PASS: ${passed} button-style tests passed (0 failed).`);
