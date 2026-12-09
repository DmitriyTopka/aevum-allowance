// Constants of the arena page. Everything that can differ between a laptop
// and a host comes from the environment, the rest is the Aevum testnet.
import { readFileSync } from "node:fs";
import { homedir } from "node:os";

const env = (name, fallback) => (process.env[name] ?? fallback);
const num = (name, fallback) => Number(env(name, fallback));
const flag = (name) => env(name, "0") === "1";

export const RPC = env("AEVUM_RPC", "https://rpc-test.qday.info");
export const BUNDLER = env("AEVUM_BUNDLER", "https://bundler.qday.info");
export const EXPLORER = "https://explorer-test.qday.info";
export const CHAIN_ID = 44005;
export const ENTRY_POINT = "0x0000000071727De22E5E9d8BAf0edAc6f37da032";
export const TOKEN = "0x456569838f1d43009A91ebA4263147Afd7233483";
export const DECIMALS = 6;

export const ACCOUNT = env("PAGE_ACCOUNT", "0xdB09d34Cf40Ac0cDEEAdAFDe753C8c6bB0548793");
// Optional. With it the page reads its state without loading the key, so a
// laptop can show the page read-only. Paying still needs the key.
export const PAGE_KEY_ADDRESS = env("PAGE_KEY_ADDRESS", "");
export const DEPLOY_BLOCK = num("PAGE_DEPLOY_BLOCK", 3395845);

// Fixed gas limits, the same as scripts/agent_pay.py: 275k gas at 2 gwei is
// 0.00055 tQDAY, exactly the maxCostPerOp of the page key.
export const VERIFICATION_GAS = 130_000n;
export const CALL_GAS = 90_000n;
export const PRE_VERIFICATION_GAS = 55_000n;
export const MAX_FEE_CAP = 2_000_000_000n;
// An operation names its hour in the nonce. Do not start one this close to the end.
// The QDay bundler refuses an operation that expires within about a minute:
// measured 06.12.2026, accepted 74 s before the end of the hour, refused at 54 s.
export const HOUR_TAIL_SECONDS = 90;
export const RECEIPT_TIMEOUT_MS = 60_000;

export const IP_LIMIT_PER_HOUR = num("IP_LIMIT_PER_HOUR", 5);
export const PAGE_MAX_OPS_PER_HOUR = num("PAGE_MAX_OPS_PER_HOUR", 24);
export const PAGE_MAX_OPS_PER_DAY = num("PAGE_MAX_OPS_PER_DAY", 200);
export const MIN_DEPOSIT_WEI = BigInt(Math.round(num("MIN_DEPOSIT_TQDAY", 0.1) * 1e6)) * 10n ** 12n;

export const FLAGS = {
  gasButton: flag("ARENA_GAS_BUTTON"),
  worstHour: flag("ARENA_WORST_HOUR"),
  openKey: flag("ARENA_OPEN_KEY"),
  policyPage: flag("ARENA_POLICY_PAGE"),
};

const ADDRESS = /^0x[0-9a-fA-F]{40}$/;

/**
 * The key we hand out on purpose ("Take the key"). Public by design: it can
 * only do what its session on chain allows. Returns {key} when everything is
 * set, {problem} when the flag is on but a variable is missing or malformed,
 * and null when the flag is off.
 */
export function openKeyConfig(e = process.env) {
  if ((e.ARENA_OPEN_KEY ?? "0") !== "1") return null;
  let privateKey = (e.OPEN_KEY_PRIVATE || "").trim();
  if (privateKey && !privateKey.startsWith("0x")) privateKey = "0x" + privateKey;
  const address = (e.OPEN_KEY_ADDRESS || "").trim();
  const account = (e.OPEN_ACCOUNT || "").trim();
  if (!/^0x[0-9a-fA-F]{64}$/.test(privateKey)) return { problem: "OPEN_KEY_PRIVATE is missing or is not a 32-byte hex key" };
  if (!ADDRESS.test(address)) return { problem: "OPEN_KEY_ADDRESS is missing or is not an address" };
  if (!ADDRESS.test(account)) return { problem: "OPEN_ACCOUNT is missing or is not an address" };
  return { key: { privateKey, address, account, until: (e.OPEN_KEY_UNTIL || "").trim() } };
}

// Names an invoice may use for the three recipients. The addresses themselves
// are read from the account, this only maps a name to a position in that list.
export const ADDRESS_BOOK = [
  { name: "Owner", match: ["owner"] },
  { name: "Hosting", match: ["hosting"] },
  { name: "Data Vendor", match: ["data vendor", "datavendor"] },
];

let cachedKey;
/** The agent key: from the variable on a host, from a file on a laptop. Never logged. */
export function agentKey() {
  if (cachedKey) return cachedKey;
  let key = process.env.PAGE_AGENT_KEY;
  const file = process.env.PAGE_AGENT_KEY_FILE;
  if (!key && file) key = readFileSync(file.replace(/^~/, homedir()), "utf8");
  key = (key || "").trim();
  if (!key) throw new Error("no agent key: set PAGE_AGENT_KEY or PAGE_AGENT_KEY_FILE");
  if (!key.startsWith("0x")) key = "0x" + key;
  if (!/^0x[0-9a-fA-F]{64}$/.test(key)) throw new Error("agent key has a wrong shape");
  cachedKey = key;
  return key;
}
