import { test } from "node:test";
import assert from "node:assert/strict";
import SNAPSHOT from "../lib/scan-snapshot.js";
import { startingPoint } from "../lib/stats.js";
import { ACCOUNT, DEPLOY_BLOCK } from "../lib/config.js";

test("a cold start reads from the shipped snapshot, not from the deploy block", () => {
  assert.ok(SNAPSHOT, "lib/scan-snapshot.js is empty, run node scripts/snapshot_scan.mjs");
  const start = startingPoint();
  assert.equal(start.account, ACCOUNT);
  assert.ok(start.next > DEPLOY_BLOCK, `scan starts at ${start.next}`);
  assert.equal(start.payments.length, SNAPSHOT.payments.length);
});

test("a snapshot of another account is ignored", () => {
  const other = { ...SNAPSHOT, account: "0x0000000000000000000000000000000000000001" };
  assert.deepEqual(startingPoint(other), { account: ACCOUNT, next: DEPLOY_BLOCK, payments: [], transfers: [] });
});

test("the scan does not write into the shipped snapshot", () => {
  const start = startingPoint();
  start.payments.push({ tx: "0x" });
  assert.notEqual(start.payments.length, SNAPSHOT.payments.length);
});
