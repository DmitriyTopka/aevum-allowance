// GET /api/state: the account, its policy and the counters, all read from chain.
import * as C from "../lib/config.js";
import { readKeySession, readState } from "../lib/chain.js";
import { counters } from "../lib/stats.js";
import { clientIp, ipQuota, pageStop } from "../lib/limits.js";
import { fromUnits } from "../lib/parser.js";
import { feedLabel, worstHour } from "../lib/messages.js";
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
    // The most this key can cost its owner in one clock hour, from the policy
    // alone, and how much of it the current hour has used.
    body.worstHour = { ...worstHour(s), spentThisHour: fromUnits(state.spentThisWindow), opsThisHour: state.opsThisHour };
  }
  const open = C.openKeyConfig();
  if (open?.problem) console.error("open key off:", open.problem);
  if (open?.key) body.openKey = await openKey(open.key);
  return body;
}

/** The key we hand out, with its limits and live usage read from its session. */
async function openKey(k) {
  const out = { privateKey: k.privateKey, address: k.address, account: k.account, until: k.until, live: null };
  try {
    const r = await readKeySession(k.account, k.address);
    const s = r.session;
    out.live = {
      recipients: r.recipients.length,
      maxSingle: fromUnits(s.maxSingle),
      worst: worstHour(s),
      validUntil: Number(s.validUntil),
      spentThisHour: fromUnits(r.spentThisWindow),
      opsThisHour: r.opsThisHour,
    };
  } catch (e) {
    // The key is still shown, only its live numbers are missing.
    console.error("open key read failed:", e?.message);
  }
  return out;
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
