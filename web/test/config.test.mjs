import { test } from "node:test";
import assert from "node:assert/strict";
import { openKeyConfig } from "../lib/config.js";
import { worstHour } from "../lib/messages.js";
import { usageNow } from "../lib/chain.js";

const KEY = "0x" + "11".repeat(32);
const ADDR = "0x" + "22".repeat(20);
const ACC = "0x" + "33".repeat(20);

test("Take the key is off unless the flag is 1", () => {
  assert.equal(openKeyConfig({}), null);
  assert.equal(openKeyConfig({ ARENA_OPEN_KEY: "0", OPEN_KEY_PRIVATE: KEY, OPEN_KEY_ADDRESS: ADDR, OPEN_ACCOUNT: ACC }), null);
});

test("with the flag on, a missing variable is named, not guessed", () => {
  assert.match(openKeyConfig({ ARENA_OPEN_KEY: "1" }).problem, /OPEN_KEY_PRIVATE/);
  assert.match(openKeyConfig({ ARENA_OPEN_KEY: "1", OPEN_KEY_PRIVATE: KEY }).problem, /OPEN_KEY_ADDRESS/);
  assert.match(openKeyConfig({ ARENA_OPEN_KEY: "1", OPEN_KEY_PRIVATE: KEY, OPEN_KEY_ADDRESS: ADDR }).problem, /OPEN_ACCOUNT/);
});

test("a full set gives the key, with 0x added when it was left out", () => {
  const { key } = openKeyConfig({ ARENA_OPEN_KEY: "1", OPEN_KEY_PRIVATE: KEY.slice(2), OPEN_KEY_ADDRESS: ADDR, OPEN_ACCOUNT: ACC, OPEN_KEY_UNTIL: " 31 Dec 2026 " });
  assert.deepEqual(key, { privateKey: KEY, address: ADDR, account: ACC, until: "31 Dec 2026" });
});

test("the worst hour of the page key: 0.25 tUSD8 and 30 x 0.00055 tQDAY", () => {
  const w = worstHour({ maxDaily: 250000n, maxOpsPerHour: 30, maxCostPerOp: 550000000000000n });
  assert.deepEqual(w, { tusd8: "0.25", tqday: "0.0165", ops: 30, perOp: "0.00055" });
});

test("usage of an old hour reads as zero, the current hour as it is", () => {
  const now = 3600 * 500000 + 120;
  const s = { opsHourIndex: 500000n, opsCount: 4, windowIndex: 500000n, window: 3600, spentInWindow: 30000n };
  assert.deepEqual(usageNow(s, now), { opsThisHour: 4, spentThisWindow: 30000n });
  assert.deepEqual(usageNow(s, now + 3600), { opsThisHour: 0, spentThisWindow: 0n });
});
