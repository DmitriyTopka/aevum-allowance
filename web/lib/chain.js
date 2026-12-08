// Reads from the Aevum RPC and one pay() UserOperation (ERC-4337 v0.7) through
// the QDay bundler. The same recipe as scripts/agent_pay.py.
import { decodeAbiParameters, decodeErrorResult, decodeEventLog, encodeFunctionData, decodeFunctionResult, keccak256, parseAbi, toHex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import * as C from "./config.js";

export const accountAbi = parseAbi([
  "struct Session { uint128 maxSingle; uint128 maxDaily; uint128 spentInWindow; uint64 windowIndex; uint32 window; uint32 opsCount; uint48 validAfter; uint48 validUntil; uint32 epoch; uint8 status; uint32 maxOpsPerHour; uint64 opsHourIndex; uint128 maxCostPerOp; }",
  "function pay(address key, address to, uint256 amount, bytes32 ref)",
  "function getSession(address key) view returns (Session)",
  "function recipientsOf(address key) view returns (address[])",
  "function getDeposit() view returns (uint256)",
  "function nonceKeyAt(uint256 timestamp, uint128 lane) pure returns (uint192)",
  "event PaymentMade(address indexed key, address indexed to, uint256 amount, bytes32 indexed ref, uint256 spentInWindow, uint64 windowIndex)",
  "event PaymentDenied(address indexed key, address indexed to, uint256 amount, bytes32 indexed ref, uint8 code)",
  "event PaymentFailed(address indexed key, address indexed to, uint256 amount, bytes32 indexed ref, bytes reason)",
  "error SelectorNotAllowed(bytes4 selector)",
  "error KeyUnknown(address key)",
  "error KeyIsRevoked(address key)",
  "error KeyMismatch(address inCallData, address signer)",
  "error AmountZero()",
  "error OpsCapReached(address key)",
  "error NonceHourOutOfRange(uint64 hour)",
  "error GasCostAboveCap(uint256 gas, uint256 maxFeePerGas, uint256 maxCostPerOp)",
  "error PaymasterNotAllowed()",
]);
const entryPointAbi = parseAbi([
  "struct PackedUserOperation { address sender; uint256 nonce; bytes initCode; bytes callData; bytes32 accountGasLimits; uint256 preVerificationGas; bytes32 gasFees; bytes paymasterAndData; bytes signature; }",
  "function getNonce(address sender, uint192 key) view returns (uint256)",
  "function getUserOpHash(PackedUserOperation userOp) view returns (bytes32)",
]);
const tokenAbi = parseAbi(["function balanceOf(address) view returns (uint256)"]);

/** Carries the answer of the node or the bundler as it came. */
export class RpcError extends Error {
  constructor(error, status) {
    super(typeof error === "string" ? error : error?.message || "rpc error");
    this.rpc = typeof error === "string" ? { message: error } : error;
    this.status = status;
  }
}

async function post(url, body) {
  // The bundler answers 403 to some default user-agents (Python urllib), so name ours.
  const res = await fetch(url, {
    method: "POST",
    headers: { "content-type": "application/json", "user-agent": "allowance-page/0.1" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(30_000),
  });
  if (!res.ok) throw new RpcError(`HTTP ${res.status}: ${(await res.text()).slice(0, 300)}`, res.status);
  return res.json();
}

export async function rpc(url, method, params) {
  const out = await post(url, { jsonrpc: "2.0", id: 1, method, params });
  if (out.error) throw new RpcError(out.error);
  return out.result;
}

/** Several calls in one HTTP request, results in the order asked. */
export async function rpcBatch(url, calls) {
  if (!calls.length) return [];
  const out = await post(url, calls.map(([method, params], id) => ({ jsonrpc: "2.0", id, method, params })));
  if (!Array.isArray(out)) throw new RpcError(out.error || "batch refused");
  const byId = new Map(out.map((o) => [o.id, o]));
  return calls.map((_, id) => {
    const o = byId.get(id);
    if (!o || o.error) throw new RpcError(o?.error || "missing answer in batch");
    return o.result;
  });
}

const call = (to, abi, functionName, args = []) => ["eth_call", [{ to, data: encodeFunctionData({ abi, functionName, args }) }, "latest"]];
const read = (abi, functionName, data) => decodeFunctionResult({ abi, functionName, data });

export function agent() {
  return privateKeyToAccount(C.agentKey());
}

/** What a session has used in the current window and in the current clock hour. */
export function usageNow(s, now) {
  const hour = BigInt(Math.floor(now / 3600));
  return {
    opsThisHour: s.opsHourIndex === hour ? s.opsCount : 0,
    spentThisWindow: s.windowIndex === BigInt(Math.floor(now / Number(s.window))) ? s.spentInWindow : 0n,
  };
}

const blockTime = (block) => Math.max(Number(BigInt(block.timestamp)), Math.floor(Date.now() / 1000));

/** Session, recipients and live usage of any key of any account. Read only. */
export async function readKeySession(account, key) {
  const [session, recipients, block] = await rpcBatch(C.RPC, [
    call(account, accountAbi, "getSession", [key]),
    call(account, accountAbi, "recipientsOf", [key]),
    ["eth_getBlockByNumber", ["latest", false]],
  ]);
  const s = read(accountAbi, "getSession", session);
  const now = blockTime(block);
  return { session: s, recipients: read(accountAbi, "recipientsOf", recipients), now, ...usageNow(s, now) };
}

/** Everything the page needs to know about the account, in one round trip. */
export async function readState() {
  const key = C.PAGE_KEY_ADDRESS || agent().address;
  const [session, recipients, deposit, balance, block] = await rpcBatch(C.RPC, [
    call(C.ACCOUNT, accountAbi, "getSession", [key]),
    call(C.ACCOUNT, accountAbi, "recipientsOf", [key]),
    call(C.ACCOUNT, accountAbi, "getDeposit"),
    call(C.TOKEN, tokenAbi, "balanceOf", [C.ACCOUNT]),
    ["eth_getBlockByNumber", ["latest", false]],
  ]);
  const s = read(accountAbi, "getSession", session);
  const now = blockTime(block);
  return {
    key,
    session: s,
    recipients: read(accountAbi, "recipientsOf", recipients),
    deposit: BigInt(deposit),
    balance: BigInt(balance),
    baseFee: BigInt(block.baseFeePerGas ?? 0),
    blockNumber: Number(BigInt(block.number)),
    now,
    secondsLeftInHour: 3600 - (now % 3600),
    ...usageNow(s, now),
  };
}

/** Payment events of the account inside a receipt, decoded. */
export function paymentEvents(logs) {
  const out = [];
  for (const log of logs || []) {
    if (log.address.toLowerCase() !== C.ACCOUNT.toLowerCase()) continue;
    try {
      const ev = decodeEventLog({ abi: accountAbi, data: log.data, topics: log.topics });
      if (ev.eventName.startsWith("Payment")) out.push({ name: ev.eventName, ...ev.args });
    } catch {
      // not one of ours
    }
  }
  return out;
}

/** The custom error of the account inside a bundler refusal, if there is one. */
export function accountError(revertData) {
  if (!revertData || revertData === "0x") return null;
  try {
    const e = decodeErrorResult({ abi: accountAbi, data: revertData });
    return { name: e.errorName, args: e.args || [] };
  } catch {
    return null;
  }
}

/**
 * Sign and send one pay(). maxFee is capped at 2 gwei unless feeOverride is
 * given (the gas test sends an overpriced operation on purpose).
 * Returns {userOpHash, receipt, seconds} or throws RpcError with the bundler's words.
 */
export async function sendPay({ to, amount, ref, state, feeOverride }) {
  const signer = agent();
  // A random lane of the 2D nonce: attempts never wait for each other's sequence.
  const lane = BigInt(1 + Math.floor(Math.random() * 0xfffffffe));
  const [nonceKeyHex, prioHex] = await Promise.all([
    rpc(C.RPC, ...call(C.ACCOUNT, accountAbi, "nonceKeyAt", [BigInt(state.now), lane])),
    rpc(C.BUNDLER, "rundler_maxPriorityFeePerGas", []),
  ]);
  const nonceKey = read(accountAbi, "nonceKeyAt", nonceKeyHex);
  const nonce = read(entryPointAbi, "getNonce", await rpc(C.RPC, ...call(C.ENTRY_POINT, entryPointAbi, "getNonce", [C.ACCOUNT, nonceKey])));

  let prio = BigInt(prioHex);
  const maxFee = feeOverride ?? (state.baseFee * 2n + prio < C.MAX_FEE_CAP ? state.baseFee * 2n + prio : C.MAX_FEE_CAP);
  if (prio > maxFee) prio = maxFee;

  const callData = encodeFunctionData({ abi: accountAbi, functionName: "pay", args: [signer.address, to, amount, ref] });
  const pad = (v) => toHex(v, { size: 32 });
  const packed = {
    sender: C.ACCOUNT,
    nonce,
    initCode: "0x",
    callData,
    accountGasLimits: pad((C.VERIFICATION_GAS << 128n) | C.CALL_GAS),
    preVerificationGas: C.PRE_VERIFICATION_GAS,
    gasFees: pad((prio << 128n) | maxFee),
    paymasterAndData: "0x",
    signature: "0x",
  };
  const userOpHash = read(entryPointAbi, "getUserOpHash", await rpc(C.RPC, ...call(C.ENTRY_POINT, entryPointAbi, "getUserOpHash", [packed])));
  const signature = await signer.signMessage({ message: { raw: userOpHash } });
  const op = {
    sender: C.ACCOUNT,
    nonce: toHex(nonce),
    callData,
    callGasLimit: toHex(C.CALL_GAS),
    verificationGasLimit: toHex(C.VERIFICATION_GAS),
    preVerificationGas: toHex(C.PRE_VERIFICATION_GAS),
    maxFeePerGas: toHex(maxFee),
    maxPriorityFeePerGas: toHex(prio),
    signature,
  };

  const t0 = Date.now();
  const sent = await rpc(C.BUNDLER, "eth_sendUserOperation", [op, C.ENTRY_POINT]);
  let receipt = null;
  while (Date.now() - t0 < C.RECEIPT_TIMEOUT_MS) {
    receipt = await rpc(C.BUNDLER, "eth_getUserOperationReceipt", [sent]).catch(() => null);
    if (receipt) break;
    await new Promise((r) => setTimeout(r, 800));
  }
  return { userOpHash: sent, receipt, seconds: Math.round((Date.now() - t0) / 100) / 10, reserved: (C.VERIFICATION_GAS + C.CALL_GAS + C.PRE_VERIFICATION_GAS) * maxFee };
}

export const refOf = (text) => keccak256(toHex(text));
export { decodeAbiParameters };
