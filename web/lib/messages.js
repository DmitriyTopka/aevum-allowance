// Human wording for every outcome. Codes are the ones of SessionPolicy.sol.
import { fromUnits } from "./parser.js";
import { accountError } from "./chain.js";

const tqday = (wei) => (Number(wei) / 1e18).toFixed(6).replace(/0+$/, "").replace(/\.$/, "");

export function denyText(code, { amount, session }) {
  switch (Number(code)) {
    case 1:
      return `This payment would take the key past ${fromUnits(session.maxDaily)} tUSD8 for the hour. The wallet refused it and no money moved.`;
    case 2:
      return "This address is not one of the three recipients the owner allowed. The wallet refused it and no money moved.";
    case 3:
      return `${fromUnits(amount)} tUSD8 is above the cap of ${fromUnits(session.maxSingle)} tUSD8 for one payment. The wallet refused it and no money moved.`;
    default:
      return `The wallet refused the payment with code ${code}. No money moved.`;
  }
}

/** A refusal in three or four words, for a line of the feed. The number stays next to it. */
export function denyLabel(code) {
  switch (Number(code)) {
    case 1:
      return "over the hourly limit";
    case 2:
      return "payee not on the list";
    case 3:
      return "over the per-payment limit";
    default:
      return "refused by the policy";
  }
}

/** One line of "Latest on chain": what happened, in words. */
export function feedLabel(name, code) {
  if (name === "PaymentMade") return "paid";
  if (name === "PaymentDenied") return `refused: ${denyLabel(code)}`;
  return "token refused the transfer";
}

/** What a refusal of the bundler means. Nothing reached a block in any of these. */
export function bundlerText(rpcError, session) {
  const message = String(rpcError?.message || "");
  const inner = accountError(rpcError?.data?.revertData);
  if (inner) {
    switch (inner.name) {
      case "GasCostAboveCap":
        return `The operation asked to reserve ${tqday(inner.args[0] * inner.args[1])} tQDAY for gas. The owner capped one operation at ${tqday(inner.args[2])} tQDAY, so the account refused it during validation. Nothing reached a block and the deposit paid nothing.`;
      case "OpsCapReached":
        return `The key has used all ${session?.maxOpsPerHour ?? 30} operations of this hour. The account refuses more until the next hour starts, and the deposit pays nothing for the refusal.`;
      case "KeyIsRevoked":
        return "The owner has revoked this key. The account refuses everything it signs.";
      case "KeyUnknown":
        return "The account does not know this key.";
      case "AmountZero":
        return "The amount is zero. The account refuses a zero payment during validation.";
      case "SelectorNotAllowed":
        return "The key tried to call something other than pay(). That is the only call it has.";
      case "PaymasterNotAllowed":
        return "The key tried to bring a paymaster. The account does not allow one for agent keys.";
      default:
        return `The account refused the operation during validation: ${inner.name}. Nothing reached a block.`;
    }
  }
  if (/expired or has an invalid time range/i.test(message)) return "The operation was signed too close to the end of the hour, and the bundler does not take one that expires so soon. Nothing reached a block. Try again when the next hour starts.";
  if (/AA22/.test(message)) return "The operation named an hour that is over, or the key is past its end date. The EntryPoint refused it before a block. Try again in a few seconds.";
  if (/AA23/.test(message)) return "The account reverted during validation. Nothing reached a block.";
  if (/AA24/.test(message)) return "The signature does not match a key of this account.";
  if (/AA25/.test(message)) return "Another attempt took this nonce a moment ago. Try again.";
  if (/AA21/.test(message)) return "The gas deposit of the account cannot cover this operation.";
  if (/AA26/.test(message)) return "The operation ran out of verification gas.";
  if (/replacement|already known|max.*operations|sender/i.test(message)) return "Another attempt from this account is still waiting for its block. Try again in a couple of seconds.";
  if (/HTTP 403|HTTP 429/.test(message)) return "The bundler is not taking requests right now. Try again in a minute.";
  return "The bundler did not accept the operation. Its answer is shown word for word below.";
}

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

export { tqday };
