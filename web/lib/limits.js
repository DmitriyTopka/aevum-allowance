// Three guards in front of the deposit: a per-IP quota, a ceiling for the
// whole page, and a stop when the gas deposit runs low.
import * as C from "./config.js";

// Per-IP quota, kept in memory. On a serverless host every instance has its
// own copy, so before the public URL this needs a shared store. The page
// ceiling and the deposit stop below read the chain and hold either way.
const hits = new Map();

// The left-most X-Forwarded-For entry is whatever the client typed, so it is
// never trusted. On Vercel the platform sets x-vercel-forwarded-for and
// x-real-ip itself; anywhere else the socket address is the only honest one.
export function clientIp(req) {
  const fromPlatform = String(req.headers["x-vercel-forwarded-for"] || req.headers["x-real-ip"] || "").split(",")[0].trim();
  if (fromPlatform && process.env.VERCEL) return fromPlatform;
  return req.socket?.remoteAddress || "unknown";
}

const HOUR = 3_600_000;
const MAX_TRACKED = 5000;

function recent(ip, now) {
  return (hits.get(ip) || []).filter((t) => now - t < HOUR);
}

// Read only: looking at the quota never adds an entry to the map.
export function ipQuota(ip, now = Date.now()) {
  const fresh = recent(ip, now);
  const waitMinutes = fresh.length >= C.IP_LIMIT_PER_HOUR ? Math.ceil((HOUR - (now - fresh[0])) / 60_000) : 0;
  return { used: fresh.length, limit: C.IP_LIMIT_PER_HOUR, waitMinutes };
}

// Check and take one slot in the same synchronous step, so two requests from
// one IP cannot both pass the check before either is counted. Returns the
// quota and, when a slot was taken, a token to give it back with ipRefund.
export function ipReserve(ip, now = Date.now()) {
  const quota = ipQuota(ip, now);
  if (quota.waitMinutes) return { quota, token: null };
  if (!hits.has(ip) && hits.size >= MAX_TRACKED) {
    for (const [k, v] of hits) if (!v.some((t) => now - t < HOUR)) hits.delete(k);
    // Still full of live records: refuse the new IP instead of forgetting
    // someone else's attempts. Fail closed, the deposit matters more.
    if (hits.size >= MAX_TRACKED) return { quota: { ...quota, waitMinutes: 60 }, token: null };
  }
  hits.set(ip, [...recent(ip, now), now]);
  return { quota: { ...quota, used: quota.used + 1 }, token: now };
}

// Give a slot back when nothing was sent (page paused, invoice not parsed).
export function ipRefund(ip, token) {
  if (token == null) return;
  const list = hits.get(ip) || [];
  const i = list.indexOf(token);
  if (i >= 0) list.splice(i, 1);
  if (list.length) hits.set(ip, list);
  else hits.delete(ip);
}

/**
 * Why the page will not send right now, or null. `state` is readState(),
 * `opsLastDay` comes from the event scan.
 */
export function pageStop(state, opsLastDay) {
  const s = state.session;
  if (s.status !== 1) return { reason: "key", text: "The owner has revoked the key of this page. Nothing can be sent." };
  if (state.now > Number(s.validUntil)) return { reason: "key", text: "The key of this page is past its end date. Nothing can be sent." };
  if (state.deposit < C.MIN_DEPOSIT_WEI) {
    return { reason: "deposit", text: "The page is paused: its gas deposit is low and waits for a top-up. Refusals you see in the list above stay on chain." };
  }
  const hourCap = Math.min(C.PAGE_MAX_OPS_PER_HOUR, s.maxOpsPerHour);
  if (state.opsThisHour >= hourCap) {
    const minutes = Math.ceil(state.secondsLeftInHour / 60);
    return { reason: "hour", text: `The page has sent ${state.opsThisHour} operations this hour, and that is its ceiling for all visitors together. It opens again in ${minutes} min.` };
  }
  if (opsLastDay >= C.PAGE_MAX_OPS_PER_DAY) {
    return { reason: "day", text: `The page has sent ${opsLastDay} operations in the last 24 hours, its ceiling for a day. Come back a little later.` };
  }
  if (state.secondsLeftInHour < C.HOUR_TAIL_SECONDS) {
    return { reason: "tail", text: `The hour ends in ${state.secondsLeftInHour} s and an operation has to name its hour. Try again in ${state.secondsLeftInHour + 5} s, when the next hour starts.` };
  }
  return null;
}
