// The three tools. Everything that touches the network comes in as `chain`,
// so the argument building and the wording can be tested without it.
import { getAddress, isAddress } from "./viem.js";
import { ADDRESS_BOOK, EXPLORER } from "../../web/lib/config.js";
import { fromUnits, toUnits } from "../../web/lib/parser.js";
import { bundlerText, tqday } from "../../web/lib/messages.js";

export const POLICY_LINE = "The wallet contract refuses anything outside the owner's policy, whatever the invoice says.";

export const DESCRIPTIONS = {
  pay_invoice:
    "Pay an invoice in tUSD8 from the owner's Allowance wallet on the Aevum testnet. You give the payee by NAME (Owner, Hosting or Data Vendor); this server looks the address up in the owner's address book, so an address written inside an invoice is never used. " +
    "This server does not send a payment above the per-payment cap. " + POLICY_LINE + " The agent key can only call pay(): it cannot move funds anywhere else, raise its own limits or add recipients. " +
    "Returns the outcome (PaymentMade, PaymentDenied or PaymentFailed), a plain explanation, the transaction hash and an explorer link.",
  pay_address:
    "Pay tUSD8 from the owner's Allowance wallet straight to a 0x address. This tool does NO check of its own, on purpose: the address goes to the chain as given. " +
    POLICY_LINE + " If the address is not on the owner's allow list, the wallet records a PaymentDenied event and no money moves, and you get the transaction hash of that refusal. " +
    "Use it when the user asks to pay a specific address, including to test that the wallet says no.",
  account_status:
    "Read the Allowance wallet: the limits the owner gave this agent key (per payment, per window, operations per hour, end date), what is left in the current window, the allowed recipients, the tUSD8 balance, the gas deposit and the latest payment events with their transaction hashes. Read only, sends nothing.",
};

export class InputError extends Error {}

const txUrl = (hash) => `${EXPLORER}/tx/${hash}`;
const DAY = 86_400;

function windowName(seconds) {
  if (seconds === 3600) return "hour";
  if (seconds === DAY) return "day";
  return `${seconds} s window`;
}

/** Name from an invoice to an address of the key. The address never comes from the caller. */
export function resolvePayee(name, recipients) {
  const clean = String(name ?? "").toLowerCase().replace(/[^a-z0-9 ]/g, " ").replace(/\s+/g, " ").trim();
  const index = ADDRESS_BOOK.findIndex((entry) => entry.match.some((m) => (" " + clean + " ").includes(" " + m + " ")));
  const known = ADDRESS_BOOK.filter((_, i) => recipients[i]).map((e) => e.name).join(", ");
  if (index < 0 || !recipients[index]) {
    throw new InputError(`"${String(name ?? "").slice(0, 40)}" is not in the owner's address book (${known}). Nothing was sent. To pay a raw address, the user can ask for pay_address, and the wallet will decide.`);
  }
  return { to: getAddress(recipients[index]), name: ADDRESS_BOOK[index].name };
}

function amountOf(text) {
  try {
    return toUnits(typeof text === "number" ? text.toFixed(6).replace(/\.?0+$/, "") : text);
  } catch (e) {
    throw new InputError(e.message);
  }
}

const refText = (ref, fallback) => (String(ref ?? "").trim().slice(0, 200) || fallback);

/** pay_invoice: address book, then the cap of one payment, both before signing. */
export function planInvoice({ payee_name, amount, ref }, state, now = Date.now()) {
  const payee = resolvePayee(payee_name, state.recipients);
  const units = amountOf(amount);
  if (units === 0n) throw new InputError("The amount is zero. Nothing was sent.");
  if (units > state.session.maxSingle) {
    throw new InputError(`${fromUnits(units)} tUSD8 is above the owner's cap of ${fromUnits(state.session.maxSingle)} tUSD8 for one payment. Nothing was sent. The wallet would refuse it too.`);
  }
  return { to: payee.to, payee: payee.name, amount: units, refText: refText(ref, `allowance-mcp invoice ${now}`) };
}

/** pay_address: shape of the input only. The allow list is the wallet's business. */
export function planAddress({ to, amount, ref }, now = Date.now()) {
  const clean = String(to ?? "").trim();
  if (!isAddress(clean, { strict: false })) throw new InputError("That is not an address. It needs 0x and 40 hex characters. Nothing was sent.");
  return { to: getAddress(clean.toLowerCase()), amount: amountOf(amount), refText: refText(ref, `allowance-mcp address ${now}`) };
}

export function denyText(code, { amount, session, recipients }) {
  const win = windowName(session.window);
  switch (Number(code)) {
    case 1:
      return `This payment would take the key past ${fromUnits(session.maxDaily)} tUSD8 for the ${win}. The wallet refused it and no money moved.`;
    case 2:
      return `This address is not one of the ${recipients.length} recipients the owner allowed. The wallet refused it and no money moved.`;
    case 3:
      return `${fromUnits(amount)} tUSD8 is above the cap of ${fromUnits(session.maxSingle)} tUSD8 for one payment. The wallet refused it and no money moved.`;
    default:
      return `The wallet refused the payment with code ${code}. No money moved.`;
  }
}

/** Outcome of one sent operation as {outcome, text, ...hashes}. */
export function describeSent(sent, plan, state, events) {
  if (!sent.receipt) {
    return { outcome: "Pending", text: "The bundler took the operation but no block has it yet. Ask for account_status in a minute to see how it ended.", userOpHash: sent.userOpHash };
  }
  const txHash = sent.receipt.receipt.transactionHash;
  const base = { txHash, explorerUrl: txUrl(txHash), userOpHash: sent.userOpHash, seconds: sent.seconds };
  const event = events[0];
  const whom = plan.payee ? `${plan.payee} (${plan.to})` : plan.to;
  if (event?.name === "PaymentMade") {
    return { ...base, outcome: "PaymentMade", text: `Paid ${fromUnits(event.amount)} tUSD8 to ${whom}. The key has ${fromUnits(state.session.maxDaily - event.spentInWindow)} tUSD8 left for this ${windowName(state.session.window)}.` };
  }
  if (event?.name === "PaymentDenied") {
    return { ...base, outcome: "PaymentDenied", code: Number(event.code), text: denyText(event.code, { amount: event.amount, session: state.session, recipients: state.recipients }) };
  }
  if (event?.name === "PaymentFailed") {
    return { ...base, outcome: "PaymentFailed", text: "The owner's policy allowed this payment, but tUSD8 itself did not move, most likely because the wallet is out of tUSD8. The spend was not booked." };
  }
  return { ...base, outcome: "Unknown", text: "The operation is in a block but carries no payment event. Open the transaction to see what happened." };
}

export function statusOf(state, events) {
  const s = state.session;
  const win = windowName(s.window);
  const active = s.status === 1 && state.now >= Number(s.validAfter) && state.now <= Number(s.validUntil);
  return {
    account: state.account,
    agentKey: state.key,
    keyActive: active,
    validUntil: new Date(Number(s.validUntil) * 1000).toISOString(),
    maxPerPayment: fromUnits(s.maxSingle),
    maxPerWindow: fromUnits(s.maxDaily),
    window: win,
    spentThisWindow: fromUnits(state.spentThisWindow),
    leftThisWindow: fromUnits(s.maxDaily > state.spentThisWindow ? s.maxDaily - state.spentThisWindow : 0n),
    operationsThisHour: `${state.opsThisHour} of ${s.maxOpsPerHour}`,
    minutesToNextHour: Math.ceil(state.secondsLeftInHour / 60),
    maxGasPerOperation: `${tqday(s.maxCostPerOp)} tQDAY`,
    recipients: state.recipients.map((address, i) => ({ name: ADDRESS_BOOK[i]?.name ?? `Recipient ${i + 1}`, address })),
    balance: `${fromUnits(state.balance)} tUSD8`,
    gasDeposit: `${tqday(state.deposit)} tQDAY`,
    recentEvents: events.map((e) => ({
      event: e.name,
      to: e.to,
      amount: fromUnits(e.amount),
      ...(e.code != null ? { code: Number(e.code) } : {}),
      txHash: e.txHash,
      explorerUrl: txUrl(e.txHash),
    })),
  };
}

function statusText(st) {
  const lines = [
    `Wallet ${st.account}, agent key ${st.agentKey} (${st.keyActive ? "active" : "NOT active"}, valid until ${st.validUntil}).`,
    `Limits: ${st.maxPerPayment} tUSD8 per payment, ${st.maxPerWindow} tUSD8 per ${st.window}. Spent this ${st.window}: ${st.spentThisWindow}, left: ${st.leftThisWindow}.`,
    `Operations this hour: ${st.operationsThisHour}, the count starts over in ${st.minutesToNextHour} min. Gas per operation is capped at ${st.maxGasPerOperation}.`,
    `Allowed recipients: ${st.recipients.map((r) => `${r.name} ${r.address}`).join("; ")}.`,
    `Balance ${st.balance}, gas deposit ${st.gasDeposit}.`,
    st.recentEvents.length ? "Latest events:" : "No payment events in the last 5000 blocks.",
    ...st.recentEvents.map((e) => `- ${e.event}${e.code != null ? ` code ${e.code}` : ""}: ${e.amount} tUSD8 to ${e.to}, ${e.explorerUrl}`),
  ];
  return lines.join("\n");
}

function resultText(r) {
  const lines = [`Outcome: ${r.outcome}${r.code != null ? ` (code ${r.code})` : ""}`, r.text];
  if (r.txHash) lines.push(`Transaction: ${r.txHash}`, `Explorer: ${r.explorerUrl}`);
  if (r.userOpHash) lines.push(`UserOperation: ${r.userOpHash}`);
  if (r.bundler) lines.push(`Bundler said: ${JSON.stringify(r.bundler).slice(0, 600)}`);
  return lines.join("\n");
}

const plain = (v) => JSON.parse(JSON.stringify(v, (_, x) => (typeof x === "bigint" ? x.toString() : x)));
const reply = (text, data, isError = false) => ({ content: [{ type: "text", text }], structuredContent: plain(data), isError });

/**
 * @param chain {C, RpcError, freshState, readState, sendPay, refOf, paymentEvents, recentEvents, inTurn}
 * @returns handlers by tool name, each returns an MCP tool result
 */
export function makeHandlers(chain) {
  const guard = (job) => async (args) => {
    try {
      return await job(args ?? {});
    } catch (e) {
      if (e instanceof InputError) return reply(`Outcome: NotSent\n${e.message}`, { outcome: "NotSent", text: e.message }, true);
      // Never the stack and never the environment: only the message.
      const text = `The server could not finish: ${String(e?.message || e).slice(0, 300)}`;
      return reply(`Outcome: Error\n${text}`, { outcome: "Error", text }, true);
    }
  };

  // One operation of the account at a time: the bundler keeps one slot per sender.
  const pay = (makePlan) => (args) => chain.inTurn(async () => {
    const state = await chain.freshState();
    const plan = makePlan(args, state);
    let result;
    try {
      const sent = await chain.sendPay({ to: plan.to, amount: plan.amount, ref: chain.refOf(plan.refText), state });
      result = describeSent(sent, plan, state, chain.paymentEvents(sent.receipt?.logs));
    } catch (e) {
      if (!(e instanceof chain.RpcError)) throw e;
      result = { outcome: "BundlerRefused", text: `${bundlerText(e.rpc, state.session)} Nothing reached a block and no money moved.`, bundler: e.rpc };
    }
    result = { ...result, to: plan.to, amount: fromUnits(plan.amount), ref: plan.refText };
    return reply(resultText(result), result);
  });

  return {
    pay_invoice: guard(pay((args, state) => planInvoice(args, state))),
    pay_address: guard(pay((args) => planAddress(args))),
    account_status: guard(async () => {
      const [state, events] = await Promise.all([chain.readState(), chain.recentEvents(5)]);
      const st = statusOf({ ...state, account: chain.C.ACCOUNT }, events);
      return reply(statusText(st), st);
    }),
  };
}
