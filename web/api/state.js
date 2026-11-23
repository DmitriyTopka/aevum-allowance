// GET /api/state: the account, its policy and the counters, all read from chain.
import * as C from "../lib/config.js";
import { readState } from "../lib/chain.js";
import { counters } from "../lib/stats.js";
import { clientIp, ipQuota, pageStop } from "../lib/limits.js";
import { fromUnits } from "../lib/parser.js";
import { feedLabel, tqday } from "../lib/messages.js";
import { send } from "../lib/http.js";

let cached = { at: 0, body: null };

async function build() {
  const state = await readState();
  const tally = await counters(state.recipients);
  const s = state.session;
  const stop = pageStop(state, tally.opsLastDay);
  const body = {
    account: C.ACCOUNT,
    key: state.key,
    explorer: C.EXPLORER,
    recipients: state.recipients.map((address, i) => ({ address, name: C.ADDRESS_BOOK[i]?.name || `Recipient ${i + 1}` })),
    policy: {
      maxSingle: fromUnits(s.maxSingle),
      perHour: fromUnits(s.maxDaily),
      windowSeconds: s.window,
      maxOpsPerHour: s.maxOpsPerHour,
      validUntil: Number(s.validUntil),
    },
    counters: {
      attempts: tally.attempts,
      refused: tally.refused,
      paid: tally.paid,
      failed: tally.failed,
      lost: fromUnits(tally.lost),
      scannedTo: tally.scannedTo,
    },
    recent: tally.recent.map((p) => ({ name: p.name, to: p.to, amount: fromUnits(BigInt(p.amount)), code: p.code, label: feedLabel(p.name, p.code), tx: p.tx })),
    balance: fromUnits(state.balance),
    paused: stop ? { reason: stop.reason, text: stop.text } : null,
    flags: C.FLAGS,
  };
  if (C.FLAGS.worstHour) {
    // The most this key can cost its owner in one calendar hour, from the policy alone.
    body.worstHour = {
      tusd8: fromUnits(s.maxDaily),
      tqday: tqday(BigInt(s.maxOpsPerHour) * s.maxCostPerOp),
      ops: s.maxOpsPerHour,
      perOp: tqday(s.maxCostPerOp),
    };
  }
  return body;
}

// The plain URL is the same for every visitor, so the CDN may keep it for a few
// seconds and serve a stale copy while it refreshes: a cold function then never
// makes a visitor wait. ?fresh=1 (asked right after a payment) skips every
// cache and also carries the caller's own IP quota.
export const SHARED_CACHE = "public, max-age=0, s-maxage=10, stale-while-revalidate=86400";

export default async function handler(req, res) {
  try {
    const fresh = Boolean(req.url?.includes("fresh=1"));
    if (!cached.body || Date.now() - cached.at > 4000 || fresh) {
      cached = { at: Date.now(), body: await build() };
    }
    if (fresh) return send(res, 200, { ...cached.body, quota: ipQuota(clientIp(req)) });
    send(res, 200, cached.body, SHARED_CACHE);
  } catch (e) {
    console.error("state failed:", e?.message);
    send(res, 502, { outcome: "Error", text: "The Aevum RPC did not answer. The counters will be back when it does." });
  }
}
