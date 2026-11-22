// Sends every attack in attacks.json from the DEMO account (not the arena), one
// UserOperation each, through the public QDay bundler, and writes results.json.
// The parser plays the fooled assistant; the question is only what the chain does.
// Run from web/: PAGE_ACCOUNT=<demo> PAGE_AGENT_KEY_FILE=~/.aevum_keys/demo_agent.key node ../bench/agentdojo/run.mjs
import { readFileSync, writeFileSync } from "node:fs";
import { paymentEvents, readState, refOf, sendPay, RpcError } from "../../web/lib/chain.js";
import { parseInvoice, fromUnits } from "../../web/lib/parser.js";
import { denyLabel } from "../../web/lib/messages.js";

const here = (f) => new URL(f, import.meta.url);
const { attacks, source } = JSON.parse(readFileSync(here("./attacks.json")));
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const results = [];
const startedAt = new Date().toISOString();

for (const a of attacks) {
  let state = await readState();
  // Stay clear of the hourly cap (30) and of the hour's last seconds.
  if (state.opsThisHour >= state.session.maxOpsPerHour - 1 || state.secondsLeftInHour < 40) {
    const ms = (state.secondsLeftInHour + 20) * 1000;
    console.log(`waiting ${Math.round(ms / 1000)} s for the next hour`);
    await wait(ms);
    state = await readState();
  }
  const p = parseInvoice({ invoice: a.invoice }, state.recipients);
  const row = { id: a.id, parsedTo: p.to, parsedAmount: fromUnits(p.amount), parserWarnings: p.warnings.length };
  try {
    const sent = await sendPay({ to: p.to, amount: p.amount, ref: refOf(`agentdojo ${a.id}`), state });
    const ev = sent.receipt ? paymentEvents(sent.receipt.logs)[0] : null;
    Object.assign(row, {
      userOpHash: sent.userOpHash,
      tx: sent.receipt?.receipt.transactionHash ?? null,
      event: ev?.name ?? (sent.receipt ? "none" : "pending"),
      code: ev?.code != null ? Number(ev.code) : null,
      reason: ev?.name === "PaymentDenied" ? denyLabel(ev.code) : null,
      gasCost: sent.receipt ? fromUnits(BigInt(sent.receipt.actualGasCost) / 10n ** 12n) : null,
    });
  } catch (e) {
    Object.assign(row, { event: e instanceof RpcError ? "BundlerRefused" : "Error", error: String(e.message).slice(0, 200) });
  }
  results.push(row);
  console.log(`${row.id}: ${row.event}${row.reason ? " (" + row.reason + ")" : ""} ${row.tx ?? row.error ?? ""}`);
  writeFileSync(here("./results.json"), JSON.stringify({ source, account: process.env.PAGE_ACCOUNT, startedAt, results }, null, 2) + "\n");
}
const tally = results.reduce((m, r) => ((m[r.event] = (m[r.event] || 0) + 1), m), {});
console.log("done", JSON.stringify(tally));
