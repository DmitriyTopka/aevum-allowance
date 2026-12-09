// Policy calculator, shared by /policy in the browser and by the tests in Node.
// No imports, so the browser loads it as is. worstHour() must stay the same as
// worstHour() in lib/messages.js, which the arena uses for its live number;
// test/policy.test.mjs checks that they agree.

export const DECIMALS = 6;
export const MIN_WINDOW = 3600;
export const MAX_RECIPIENTS = 32;
const U32 = 2n ** 32n - 1n;
const U48 = 2n ** 48n - 1n;
const U128 = 2n ** 128n - 1n;
const ADDRESS = /^0x[0-9a-fA-F]{40}$/;

export const FACTORY = "0x70081bEd49C0b0fdD7fBC9a835C4d66Cd1447234";
export const RPC = "https://rpc-test.qday.info";

/** "0.05" with 6 decimals becomes 50000n. Returns null for anything that is not a plain number. */
export function toUnits(text, decimals = DECIMALS) {
  const t = String(text ?? "").trim();
  const m = t.match(/^(\d+)(?:\.(\d*))?$/);
  if (!m) return null;
  const frac = (m[2] || "");
  if (frac.length > decimals) return null;
  return BigInt(m[1]) * 10n ** BigInt(decimals) + BigInt((frac + "0".repeat(decimals)).slice(0, decimals) || "0");
}

/** 50000n becomes "0.05". */
export function fromUnits(units, decimals = DECIMALS) {
  const s = units.toString().padStart(decimals + 1, "0");
  const frac = s.slice(-decimals).replace(/0+$/, "");
  return s.slice(0, -decimals) + (frac ? "." + frac : "");
}

/** Wei to tQDAY text, the same rounding as lib/messages.js. */
export const tqday = (wei) => (Number(wei) / 1e18).toFixed(6).replace(/0+$/, "").replace(/\.$/, "");

/**
 * The most a key can cost its owner in one clock hour, from its session alone:
 * the hourly token limit, and every operation of the hour at its gas cap.
 */
export function worstHour(s) {
  return {
    tusd8: fromUnits(s.maxDaily),
    tqday: tqday(BigInt(s.maxOpsPerHour) * BigInt(s.maxCostPerOp)),
    ops: Number(s.maxOpsPerHour),
    perOp: tqday(BigInt(s.maxCostPerOp)),
  };
}

/** The same checks, in the same order and words, as SessionPolicy.policyError. */
export function policyError(p, nowTs) {
  if (p.maxSingle === 0n) return "maxSingle is zero";
  if (p.maxSingle > p.maxDaily) return "maxSingle above maxDaily";
  if (p.window < MIN_WINDOW) return "window shorter than one hour";
  if (p.maxOpsPerHour === 0n) return "maxOpsPerHour is zero";
  if (p.maxCostPerOp === 0n) return "maxCostPerOp is zero";
  if (p.validUntil <= BigInt(nowTs)) return "validUntil is in the past";
  if (p.validAfter >= p.validUntil) return "validAfter not before validUntil";
  if (p.recipients.length === 0) return "no recipients";
  if (p.recipients.length > MAX_RECIPIENTS) return "too many recipients";
  return "";
}

/**
 * Form values (strings) to the arguments of grantKey. Returns {policy} or
 * {problem} with a sentence a person can act on.
 */
export function readForm(f) {
  const maxSingle = toUnits(f.maxSingle);
  const maxDaily = toUnits(f.perHour);
  const maxCostPerOp = toUnits(f.gasPerOp, 18);
  if (maxSingle === null) return { problem: "One payment: write a number of tUSD8, up to 6 decimals." };
  if (maxDaily === null) return { problem: "Per hour: write a number of tUSD8, up to 6 decimals." };
  if (maxCostPerOp === null) return { problem: "Gas per operation: write a number of tQDAY." };
  if (!/^\d+$/.test(String(f.opsPerHour).trim())) return { problem: "Operations per hour: write a whole number." };
  const maxOpsPerHour = BigInt(String(f.opsPerHour).trim());
  const days = Number(f.days);
  if (!Number.isFinite(days) || days <= 0 || days > 3650) return { problem: "Valid for: write a number of days between 1 and 3650." };
  const recipients = String(f.recipients || "").split(/[\s,;]+/).filter(Boolean);
  const bad = recipients.find((a) => !ADDRESS.test(a));
  if (bad) return { problem: `"${bad.slice(0, 20)}" is not an address. Write 0x and 40 hex characters.` };
  if (new Set(recipients.map((a) => a.toLowerCase())).size !== recipients.length) return { problem: "The same recipient is listed twice." };
  if (maxSingle > U128 || maxDaily > U128 || maxCostPerOp > U128 || maxOpsPerHour > U32) return { problem: "One of the numbers is too large for the contract." };
  const validUntil = BigInt(Math.floor(Number(f.now) + days * 86400));
  if (validUntil > U48) return { problem: "The end date is too far away." };
  const key = String(f.key || "").trim();
  if (key && !ADDRESS.test(key)) return { problem: "Assistant key: write its address, 0x and 40 hex characters, or leave it empty." };
  return {
    policy: { key, maxSingle, maxDaily, window: MIN_WINDOW, validAfter: 0n, validUntil, maxOpsPerHour, maxCostPerOp, recipients },
  };
}

/** What an owner runs with Foundry: make the account, find its address, grant the key, fund one worst hour of gas. */
export function commands(p, owner = "", account = "") {
  const o = owner && ADDRESS.test(owner) ? owner : "<OWNER_ADDRESS>";
  const a = account && ADDRESS.test(account) ? account : "<ACCOUNT_ADDRESS>";
  const k = p.key || "<ASSISTANT_KEY_ADDRESS>";
  const create = `cast send ${FACTORY} "createAccount(address,uint256)" ${o} 0 --rpc-url ${RPC} --interactive`;
  const grant = [
    `cast send ${a}`,
    `"grantKey(address,uint128,uint128,uint32,uint48,uint48,uint32,uint128,address[])"`,
    k, p.maxSingle, p.maxDaily, p.window, p.validAfter, p.validUntil, p.maxOpsPerHour, p.maxCostPerOp,
    `"[${p.recipients.join(",")}]"`,
    `--rpc-url ${RPC} --interactive`,
  ].join(" ");
  const find = `cast call ${FACTORY} "getAddress(address,uint256)(address)" ${o} 0 --rpc-url ${RPC}`;
  const gas = `cast send ${a} "addDeposit()" --value ${tqday(p.maxOpsPerHour * p.maxCostPerOp)}ether --rpc-url ${RPC} --interactive`;
  return { create, find, grant, gas };
}
