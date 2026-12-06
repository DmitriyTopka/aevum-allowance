import { test } from "node:test";
import assert from "node:assert/strict";
import { denyLabel, feedLabel } from "../lib/messages.js";

test("each policy code has its own words", () => {
  assert.equal(denyLabel(1), "over the hourly limit");
  assert.equal(denyLabel(2), "payee not on the list");
  assert.equal(denyLabel(3), "over the per-payment limit");
});

test("a code from the chain comes as a string or a bigint and still reads", () => {
  assert.equal(denyLabel("2"), "payee not on the list");
  assert.equal(denyLabel(3n), "over the per-payment limit");
});

test("an unknown code gets a plain fallback, not a blank", () => {
  assert.equal(denyLabel(9), "refused by the policy");
  assert.equal(denyLabel(null), "refused by the policy");
});

test("feed lines: paid, refused with the reason, token refusal", () => {
  assert.equal(feedLabel("PaymentMade", null), "paid");
  assert.equal(feedLabel("PaymentDenied", 2), "refused: payee not on the list");
  assert.equal(feedLabel("PaymentFailed", null), "token refused the transfer");
});

test("the bundler's time-range refusal gets plain words, not the raw answer", async () => {
  const { bundlerText } = await import("../lib/messages.js");
  const text = bundlerText({ code: -32500, message: "validation simulation failed: User Operation expired or has an invalid time range. validUntil: 2026-12-06 08:59:59 UTC, validAfter: 2026-12-06 08:00:00 UTC" });
  assert.match(text, /end of the hour/);
  assert.doesNotMatch(text, /word for word/);
});
