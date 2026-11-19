// The chain side of the server. Signing, the UserOperation v0.7 recipe and the
// event decoding are the ones of the arena page (web/lib), imported and not
// copied. Only the short scan of recent events is written here.
import "./env.js";
import * as C from "../../web/lib/config.js";
import { RpcError, paymentEvents, readState, refOf, rpc, rpcBatch, sendPay } from "../../web/lib/chain.js";
import { inTurn } from "../../web/lib/http.js";

export { C, RpcError, paymentEvents, readState, refOf, sendPay, inTurn };

const CHUNK = 1000; // the RPC gives at most 1000 blocks per eth_getLogs
const CHUNKS = 5;

/** Payment events of the account in the last ~5000 blocks, newest first. */
export async function recentEvents(limit = 5) {
  const latest = Number(BigInt(await rpc(C.RPC, "eth_blockNumber", [])));
  const hex = (n) => "0x" + n.toString(16);
  const calls = [];
  for (let to = latest; to >= 0 && calls.length < CHUNKS; to -= CHUNK) {
    calls.push(["eth_getLogs", [{ address: C.ACCOUNT, fromBlock: hex(Math.max(0, to - CHUNK + 1)), toBlock: hex(to) }]]);
  }
  const out = [];
  for (const logs of await rpcBatch(C.RPC, calls)) {
    for (const log of [...logs].reverse()) {
      const ev = paymentEvents([log])[0];
      if (!ev) continue;
      out.push({ ...ev, txHash: log.transactionHash, block: Number(BigInt(log.blockNumber)) });
      if (out.length >= limit) return out;
    }
  }
  return out;
}

/** Wait out the last seconds of an hour: an operation names its hour in the nonce. */
export async function freshState() {
  let state = await readState();
  if (state.secondsLeftInHour < C.HOUR_TAIL_SECONDS) {
    await new Promise((r) => setTimeout(r, (state.secondsLeftInHour + 3) * 1000));
    state = await readState();
  }
  return state;
}
