// Read-only watch over the arena page. It holds no key and sends nothing: it
// reads the page and the chain, prints what it saw, and exits 1 when a judge
// would find the page broken, so the scheduled run fails and GitHub mails
// the owner. Run: node scripts/watch_arena.mjs
const PAGE = process.env.ARENA_URL || "https://aevum-allowance-arena.vercel.app";
const RPC = process.env.AEVUM_RPC || "https://rpc-test.qday.info";
const ENTRY_POINT = "0x0000000071727De22E5E9d8BAf0edAc6f37da032";
const TOKEN = "0x456569838f1d43009A91ebA4263147Afd7233483";
const ACCOUNT = process.env.PAGE_ACCOUNT || "0xdB09d34Cf40Ac0cDEEAdAFDe753C8c6bB0548793";
const MIN_DEPOSIT = 0.2; // tQDAY: about 180 operations at 0.00055 each before the page stops itself at 0.1
const MIN_TUSD8 = 0.1; // refusals cost no tUSD8, honest payments do
const KEY_DAYS_LEFT = 3;
// The page pauses itself for these reasons and opens again on its own.
const SELF_HEALING = new Set(["hour", "day", "tail"]);

const word = (addr) => addr.toLowerCase().replace("0x", "").padStart(64, "0");

async function call(to, data) {
  const r = await fetch(RPC, {
    method: "POST",
    headers: { "content-type": "application/json", "user-agent": "allowance-watch/0.1" },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "eth_call", params: [{ to, data }, "latest"] }),
    signal: AbortSignal.timeout(15_000),
  });
  const out = await r.json();
  if (out.error) throw new Error(out.error.message);
  return BigInt(out.result);
}

const problems = [];
const t0 = Date.now();
let state;
try {
  const r = await fetch(`${PAGE}/api/state`, { signal: AbortSignal.timeout(20_000) });
  if (r.status !== 200) problems.push(`page state answered ${r.status}`);
  else state = await r.json();
} catch (e) {
  problems.push(`page state did not answer: ${e.message}`);
}
const seconds = (Date.now() - t0) / 1000;
console.log(`page state in ${seconds.toFixed(1)} s`);
if (seconds > 10) problems.push(`page state took ${seconds.toFixed(1)} s`);

if (state) {
  console.log(`counters ${JSON.stringify(state.counters)}; tUSD8 ${state.balance}`);
  if (state.paused && !SELF_HEALING.has(state.paused.reason)) problems.push(`page paused (${state.paused.reason}): ${state.paused.text}`);
  if (Number(state.balance) < MIN_TUSD8) problems.push(`account holds ${state.balance} tUSD8`);
  const daysLeft = (state.policy.validUntil * 1000 - Date.now()) / 86_400_000;
  console.log(`key valid for ${daysLeft.toFixed(1)} more days`);
  if (daysLeft < KEY_DAYS_LEFT) problems.push(`page key ends in ${daysLeft.toFixed(1)} days`);
}

try {
  const deposit = Number(await call(ENTRY_POINT, "0x70a08231" + word(ACCOUNT))) / 1e18;
  console.log(`gas deposit ${deposit.toFixed(4)} tQDAY`);
  if (deposit < MIN_DEPOSIT) problems.push(`gas deposit is ${deposit.toFixed(4)} tQDAY`);
  if ((await call(TOKEN, "0x5c975abb")) !== 0n) problems.push("tUSD8 is paused by its issuer");
} catch (e) {
  problems.push(`Aevum RPC did not answer: ${e.message}`);
}

if (problems.length) {
  console.log("PROBLEMS:\n- " + problems.join("\n- "));
  process.exit(1);
}
console.log("arena ok");
