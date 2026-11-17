// Three guards in front of the deposit: a per-IP quota, a ceiling for the
// whole page, and a stop when the gas deposit runs low.
import * as C from "./config.js";

// Per-IP quota, kept in memory. On a serverless host every instance has its
// own copy, so before the public URL this needs a shared store. The page
// ceiling and the deposit stop below read the chain and hold either way.
const hits = new Map();

export function clientIp(req) {
  const forwarded = String(req.headers["x-forwarded-for"] || "").split(",")[0].trim();
  return forwarded || req.socket?.remoteAddress || "unknown";
}

export function ipQuota(ip, now = Date.now()) {
  const fresh = (hits.get(ip) || []).filter((t) => now - t < 3_600_000);
  hits.set(ip, fresh);
  const waitMinutes = fresh.length >= C.IP_LIMIT_PER_HOUR ? Math.ceil((3_600_000 - (now - fresh[0])) / 60_000) : 0;
  return { used: fresh.length, limit: C.IP_LIMIT_PER_HOUR, waitMinutes };
}

export function ipSpend(ip, now = Date.now()) {
  if (hits.size > 5000) for (const [k, v] of hits) if (!v.some((t) => now - t < 3_600_000)) hits.delete(k);
  hits.set(ip, [...(hits.get(ip) || []), now]);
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
    return { reason: "tail", text: `The hour ends in ${state.secondsLeftInHour} s and an operation has to name its hour. Try again in half a minute.` };
  }
  return null;
}
