// Connection recovery wiring checks (R1).
//
// ryvo_app.js is DOM-heavy and cannot run under plain Node, so this suite
// pins the zombie-SSE recovery CONTRACT as a source check: every hook the
// fix depends on must stay wired. The actual revival behaviour must be
// verified on a phone (lock 2+ minutes, return, watch the pill go Live).
import assert from "node:assert/strict";
import { appSrc } from "./app_src.mjs";

const src = appSrc;

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}

test("stale stream is kicked, not just relabelled", () => {
  // The old bug: the staleness check only set the pill to "Connection lost"
  // and never recreated the EventSource, so a zombie stream after phone
  // lock never recovered. Timing values come from the app config (00_open).
  const stale = src.match(/setInterval\(\(\) => \{\s*if \(state\.lastSeen && Date\.now\(\) - state\.lastSeen > SSE_STALE_MS\) \{[\s\S]*?\}, STALE_POLL_MS\);/);
  assert.ok(stale, "staleness interval missing");
  assert.ok(stale[0].includes("kickConnection"), "staleness must recreate the stream");
});

test("unlock, online and bfcache-restore all revive the connection", () => {
  assert.match(src, /document\.addEventListener\("visibilitychange"/);
  assert.match(src, /window\.addEventListener\("online"/);
  assert.match(src, /window\.addEventListener\("pageshow"/);
  assert.match(src, /if \(e\.persisted\)/);
});

test("EventSource is closed and recreated, with a kick throttle", () => {
  assert.match(src, /eventSrc\.close\(\)/, "old stream must be closed");
  assert.match(src, /eventSrc = es;/, "new stream must be tracked");
  assert.match(src, /Date\.now\(\) - lastKickAt < KICK_THROTTLE_MS/, "kicks are throttled");
  assert.match(src, /if \(refreshRunning\) return;/, "poll loop must not run twice concurrently");
});

test("local command path stays independent of SSE state", () => {
  // Sending a chat command must not depend on the live stream: it uses
  // plain fetch, so a stale UI can still switch relays while reviving.
  const handleJune = src.indexOf("async function handleJune");
  assert.ok(handleJune > 0, "handleJune missing");
  const cmdBlock = src.slice(handleJune);
  assert.match(cmdBlock, /executeActions/, "commands go through the fetch-based action path");
  assert.match(src, /const url = `\/switch\/\$\{encodeURIComponent\(entityName\)\}\/\$\{action\}`/);
  assert.match(src, /await apiFetch\(url/);
});

console.log(`PASS: ${passed} connection recovery checks passed (0 failed).`);
