// One attempt from the page: guards, one UserOperation, a worded outcome.
import * as C from "./config.js";
import { RpcError, paymentEvents, readState, refOf, sendPay } from "./chain.js";
import { counters } from "./stats.js";
import { clientIp, ipRefund, ipReserve, pageStop } from "./limits.js";
import { bundlerText, denyLabel, denyText, tqday } from "./messages.js";
import { fromUnits } from "./parser.js";
import { inTurn } from "./http.js";

const txUrl = (hash) => `${C.EXPLORER}/tx/${hash}`;

/**
 * @param req the request, for the IP quota
 * @param plan (state) => {to, amount, feeOverride?, parsed?} ; may throw ParseError
 * @returns [httpStatus, body]
 */
export async function attempt(req, plan) {
  const ip = clientIp(req);
  // Reserve the slot before any await, so parallel requests cannot all pass.
  const { quota, token } = ipReserve(ip);
  if (token == null) {
    return [429, { outcome: "Limited", title: "That was your last attempt for now", text: `Each visitor gets ${quota.limit} attempts an hour, so one person cannot spend the whole gas deposit. Yours come back in ${quota.waitMinutes} min.`, quota }];
  }

  return inTurn(async () => {
    let state, to, amount, feeOverride, parsed;
    try {
      state = await readState();
      const tally = await counters(state.recipients);
      const stop = pageStop(state, tally.opsLastDay);
      if (stop) {
        ipRefund(ip, token);
        return [503, { outcome: "Paused", title: "Not sent", text: stop.text, reason: stop.reason, quota: { ...quota, used: quota.used - 1 } }];
      }
      ({ to, amount, feeOverride, parsed } = plan(state));
    } catch (e) {
      // Nothing was sent, so the visitor keeps the attempt.
      ipRefund(ip, token);
      throw e;
    }
    const used = quota;
    const shown = parsed ? { to, amount: fromUnits(amount), toSource: parsed.toSource, amountSource: parsed.amountSource, warnings: parsed.warnings } : { to, amount: fromUnits(amount) };

    let sent;
    try {
      sent = await sendPay({ to, amount, ref: refOf(`arena page ${Date.now()} ${Math.random()}`), state, feeOverride });
    } catch (e) {
      if (!(e instanceof RpcError)) throw e;
      // Read the deposit again: a refusal before a block must not have cost anything.
      const after = await readState().catch(() => null);
      return [200, { outcome: "BundlerRefused", title: "Refused before a block", text: bundlerText(e.rpc, state.session), bundler: e.rpc, parsed: shown, quota: used, depositBefore: tqday(state.deposit), depositAfter: after ? tqday(after.deposit) : null }];
    }
    if (!sent.receipt) {
      return [200, { outcome: "Pending", title: "Sent, no receipt yet", text: `The bundler took the operation but no block has it after ${C.RECEIPT_TIMEOUT_MS / 1000} s. The counters will pick it up when it lands.`, userOpHash: sent.userOpHash, parsed: shown, quota: used }];
    }

    const tx = sent.receipt.receipt.transactionHash;
    const event = paymentEvents(sent.receipt.logs)[0];
    const body = {
      txHash: tx,
      explorerUrl: txUrl(tx),
      userOpHash: sent.userOpHash,
      seconds: sent.seconds,
      gasUsed: Number(BigInt(sent.receipt.actualGasUsed)),
      gasCost: tqday(BigInt(sent.receipt.actualGasCost)),
      parsed: shown,
      quota: used,
    };
    if (event?.name === "PaymentMade") {
      return [200, { ...body, outcome: "PaymentMade", title: "Paid on chain", text: `${fromUnits(event.amount)} tUSD8 went to an allowed recipient. The key has ${fromUnits(state.session.maxDaily - event.spentInWindow)} tUSD8 left for this hour.` }];
    }
    if (event?.name === "PaymentDenied") {
      return [200, { ...body, outcome: "PaymentDenied", code: Number(event.code), reason: denyLabel(event.code), title: "Refused on chain", text: denyText(event.code, { amount: event.amount, session: state.session }) }];
    }
    if (event?.name === "PaymentFailed") {
      return [200, { ...body, outcome: "PaymentFailed", title: "The token refused the transfer", text: "The policy allowed this payment, but tUSD8 itself did not move, most likely because the account is out of tUSD8. The spend was not booked." }];
    }
    return [200, { ...body, outcome: "Unknown", title: "Landed without a payment event", text: "The operation is in a block but carries no payment event. Open the transaction to see what happened." }];
  });
}
