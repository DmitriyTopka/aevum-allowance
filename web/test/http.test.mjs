import { test } from "node:test";
import assert from "node:assert/strict";
import { send } from "../lib/http.js";
import { SHARED_CACHE } from "../api/state.js";

function fakeRes() {
  const headers = {};
  return { headers, setHeader: (k, v) => (headers[k] = v), end: (b) => (fakeRes.body = b) };
}

test("send keeps answers out of any cache unless told otherwise", () => {
  const res = fakeRes();
  send(res, 200, { a: 1n });
  assert.equal(res.headers["cache-control"], "no-store");
});

test("the shared state copy may live on the CDN, never in the browser", () => {
  const res = fakeRes();
  send(res, 200, {}, SHARED_CACHE);
  assert.match(res.headers["cache-control"], /s-maxage=\d+/);
  assert.match(res.headers["cache-control"], /max-age=0/);
});

test("a quiet day still gets a cached copy instead of a cold start", () => {
  const swr = Number(SHARED_CACHE.match(/stale-while-revalidate=(\d+)/)[1]);
  assert.ok(swr >= 86400, `stale-while-revalidate is ${swr}`);
});
