import { test } from "node:test";
import assert from "node:assert/strict";
import { clientIp, ipQuota, ipRefund, ipReserve } from "../lib/limits.js";
import { IP_LIMIT_PER_HOUR } from "../lib/config.js";

test("a typed X-Forwarded-For does not choose the IP", () => {
  const req = { headers: { "x-forwarded-for": "1.2.3.4" }, socket: { remoteAddress: "9.9.9.9" } };
  assert.equal(clientIp(req), "9.9.9.9");
});

test("reserve counts the slot at once, so a burst cannot pass the limit", () => {
  const ip = "10.0.0.1";
  const results = Array.from({ length: IP_LIMIT_PER_HOUR + 5 }, () => ipReserve(ip));
  assert.equal(results.filter((r) => r.token != null).length, IP_LIMIT_PER_HOUR);
});

test("looking at the quota does not add an entry", () => {
  const before = ipQuota("10.0.0.2");
  const again = ipQuota("10.0.0.2");
  assert.equal(before.used, 0);
  assert.equal(again.used, 0);
});

test("a refund gives the attempt back", () => {
  const ip = "10.0.0.3";
  const r = ipReserve(ip);
  assert.equal(ipQuota(ip).used, 1);
  ipRefund(ip, r.token);
  assert.equal(ipQuota(ip).used, 0);
});

test("a full table refuses new IPs and keeps everyone's attempts", async () => {
  const { ipReserve: reserve, ipQuota: look } = await import("../lib/limits.js");
  const now = Date.now();
  reserve("keep.me", now);
  for (let i = 0; i < 6000; i++) reserve(`fill.${i}`, now);
  assert.equal(look("keep.me", now).used, 1);
  assert.equal(reserve("late.comer", now).token, null);
});

// Measured 06.12.2026 on the QDay bundler: an operation was accepted 74 s
// before the end of its hour and refused 54, 39 and 24 s before it
// ("User Operation expired or has an invalid time range").
const open = (secondsLeftInHour) => ({
  session: { status: 1, validUntil: 4_000_000_000n, maxOpsPerHour: 30 },
  now: 1_765_000_000,
  deposit: 10n ** 18n,
  opsThisHour: 0,
  secondsLeftInHour,
});

test("the page does not send in the last minute of the hour, the bundler refuses it there", async () => {
  const { pageStop } = await import("../lib/limits.js");
  for (const left of [54, 39, 24, 5]) assert.equal(pageStop(open(left), 0)?.reason, "tail", `${left} s left`);
});

test("with time left the page sends, and the tail text names the wait in seconds", async () => {
  const { pageStop } = await import("../lib/limits.js");
  assert.equal(pageStop(open(120), 0), null);
  assert.match(pageStop(open(54), 0).text, /in 59 s/);
});
