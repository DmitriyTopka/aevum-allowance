"""Send one pay() UserOperation (ERC-4337 v0.7) signed by an agent key.

The agent key can call only AllowanceAccount.pay(key, to, amount, ref). A payment
the policy refuses still lands on chain as a PaymentDenied event with a tx hash.
The key is read from a file outside the repo and is never printed.

Usage:
  python3 scripts/agent_pay.py --to 0x... --amount 0.01 [--ref text] [--dry]
  python3 scripts/agent_pay.py --to 0x... --amount 0.01 --max-fee-gwei 3 --skip-local-cap
"""
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request

from eth_abi import decode, encode
from eth_account import Account
from eth_account.messages import encode_defunct
from eth_utils import keccak, to_checksum_address

RPC = "https://rpc-test.qday.info"
BUNDLER = "https://bundler.qday.info"
ENTRY_POINT = "0x0000000071727De22E5E9d8BAf0edAc6f37da032"
ACCOUNT = "0x16553B26Be191119014E7cA310f9551701eD1cF5"
KEY_FILE = os.path.expanduser("~/.aevum_keys/demo_agent.key")
EXPLORER = "https://explorer-test.qday.info/tx/"
DECIMALS = 6

# Fixed limits, so the cost of an operation does not hang on the bundler's
# limits: 275k gas at 2 gwei is 0.00055 tQDAY, exactly the maxCostPerOp of the demo key.
VERIFICATION_GAS = 130_000
CALL_GAS = 90_000
PRE_VERIFICATION_GAS = 55_000
MAX_FEE_CAP_GWEI = 2.0
# Do not start an operation this close to the end of the hour: its nonce names
# the hour, and the EntryPoint refuses it once the hour is over.
HOUR_TAIL = 90

DENY_CODES = {1: "window limit", 2: "recipient not allowed", 3: "amount above maxSingle"}
PACKED_OP = "(address,uint256,bytes,bytes,bytes32,uint256,bytes32,bytes,bytes)"


class RpcError(Exception):
    """Carries the answer of the node or the bundler word for word."""


def rpc(url, method, params):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    # The bundler answers 403 to the default Python-urllib user-agent, so set our own.
    req = urllib.request.Request(url, body, {"content-type": "application/json", "user-agent": "allowance-script/0.1"})
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            out = json.loads(resp.read())
    except urllib.error.HTTPError as e:
        raise RpcError(f"HTTP {e.code}: {e.read().decode(errors='replace')}")
    if "error" in out:
        raise RpcError(json.dumps(out["error"]))
    return out["result"]


def selector(sig):
    return keccak(text=sig)[:4]


def topic(sig):
    return "0x" + keccak(text=sig).hex()


def call(to, sig, types, args):
    data = selector(sig) + encode(types, args)
    return bytes.fromhex(rpc(RPC, "eth_call", [{"to": to, "data": "0x" + data.hex()}, "latest"])[2:])


def as_ref(text):
    if text.startswith("0x") and len(text) == 66:
        return bytes.fromhex(text[2:])
    return keccak(text=text)


def describe(log):
    """One line for a payment event of the account."""
    data = bytes.fromhex(log["data"][2:])
    to = to_checksum_address("0x" + log["topics"][2][-40:])
    name = log["topics"][0]
    if name == topic("PaymentMade(address,address,uint256,bytes32,uint256,uint64)"):
        amount, spent, window = decode(["uint256", "uint256", "uint64"], data)
        return f"PaymentMade to {to} amount {amount} spentInWindow {spent} windowIndex {window}"
    if name == topic("PaymentDenied(address,address,uint256,bytes32,uint8)"):
        amount, code = decode(["uint256", "uint8"], data)
        return f"PaymentDenied to {to} amount {amount} code {code} ({DENY_CODES.get(code, 'unknown')})"
    if name == topic("PaymentFailed(address,address,uint256,bytes32,bytes)"):
        amount, reason = decode(["uint256", "bytes"], data)
        return f"PaymentFailed to {to} amount {amount} reason 0x{reason.hex()}"
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--to", required=True)
    ap.add_argument("--amount", required=True, help="tUSD8, for example 0.01")
    ap.add_argument("--ref", default=None, help="text (hashed) or a 0x bytes32; default is the time")
    ap.add_argument("--max-fee-gwei", type=float, default=MAX_FEE_CAP_GWEI)
    ap.add_argument("--skip-local-cap", action="store_true", help="send even above maxCostPerOp, to see the refusal")
    ap.add_argument("--dry", action="store_true")
    args = ap.parse_args()

    agent = Account.from_key(open(KEY_FILE).read().strip())
    to = to_checksum_address(args.to)
    amount = round(float(args.amount) * 10**DECIMALS)
    ref = as_ref(args.ref or f"agent_pay {time.time()}")

    # Nonce: lane | hour index | sequence. The hour is the one of the block the
    # operation lands in, so stay away from the last seconds of an hour.
    block = rpc(RPC, "eth_getBlockByNumber", ["latest", False])
    now = max(int(block["timestamp"], 16), int(time.time()))
    left = 3600 - now % 3600
    if left < HOUR_TAIL:
        print(f"{left} s to the end of the hour, waiting for the next one")
        time.sleep(left + 5)
        now = int(time.time())
    nonce_key = int.from_bytes(call(ACCOUNT, "nonceKeyAt(uint256,uint128)", ["uint256", "uint128"], [now, 0]), "big")
    nonce = int.from_bytes(call(ENTRY_POINT, "getNonce(address,uint192)", ["address", "uint192"], [ACCOUNT, nonce_key]), "big")

    session = decode(
        ["(uint128,uint128,uint128,uint64,uint32,uint32,uint48,uint48,uint32,uint8,uint32,uint64,uint128)"],
        call(ACCOUNT, "getSession(address)", ["address"], [agent.address]),
    )[0]
    max_cost_per_op = session[12]

    base_fee = int(block["baseFeePerGas"], 16)
    prio = int(rpc(BUNDLER, "rundler_maxPriorityFeePerGas", []), 16)
    cap_fee = int(args.max_fee_gwei * 10**9)
    max_fee = cap_fee if args.skip_local_cap else min(base_fee * 2 + prio, cap_fee)
    prio = min(prio, max_fee)

    call_data = selector("pay(address,address,uint256,bytes32)") + encode(
        ["address", "address", "uint256", "bytes32"], [agent.address, to, amount, ref]
    )
    gas = VERIFICATION_GAS + CALL_GAS + PRE_VERIFICATION_GAS
    reserved = gas * max_fee
    print("agent", agent.address)
    print("pay to", to, "amount", amount, "ref", "0x" + ref.hex())
    print("nonce", hex(nonce), "hour", nonce_key & (2**64 - 1), "seq", nonce & (2**64 - 1), "s left in hour", 3600 - now % 3600)
    print("gas limits", VERIFICATION_GAS, CALL_GAS, PRE_VERIFICATION_GAS, "maxFeePerGas", max_fee, "wei")
    print("reserved at most", reserved, "wei, maxCostPerOp", max_cost_per_op, "wei")
    if reserved > max_cost_per_op and not args.skip_local_cap:
        print("above maxCostPerOp, not sent (use --skip-local-cap to see the refusal of the account)")
        sys.exit(2)

    account_gas = (VERIFICATION_GAS << 128) | CALL_GAS
    gas_fees = (prio << 128) | max_fee
    packed = (
        to_checksum_address(ACCOUNT), nonce, b"", call_data,
        account_gas.to_bytes(32, "big"), PRE_VERIFICATION_GAS,
        gas_fees.to_bytes(32, "big"), b"", b"",
    )
    op_hash = call(ENTRY_POINT, f"getUserOpHash({PACKED_OP})", [PACKED_OP], [packed])
    signature = agent.sign_message(encode_defunct(primitive=op_hash)).signature.hex().removeprefix("0x")
    op = {
        "sender": ACCOUNT,
        "nonce": hex(nonce),
        "callData": "0x" + call_data.hex(),
        "callGasLimit": hex(CALL_GAS),
        "verificationGasLimit": hex(VERIFICATION_GAS),
        "preVerificationGas": hex(PRE_VERIFICATION_GAS),
        "maxFeePerGas": hex(max_fee),
        "maxPriorityFeePerGas": hex(prio),
        "signature": "0x" + signature,
    }
    print("userOpHash", "0x" + op_hash.hex())
    if args.dry:
        print("dry run, not sent")
        return

    t0 = time.time()
    try:
        sent = rpc(BUNDLER, "eth_sendUserOperation", [op, ENTRY_POINT])
    except RpcError as e:
        print("bundler refused:", e)
        sys.exit(1)
    print("bundler accepted", sent)
    receipt = None
    while time.time() - t0 < 180:
        receipt = rpc(BUNDLER, "eth_getUserOperationReceipt", [sent])
        if receipt:
            break
        time.sleep(1)
    if not receipt:
        print("no receipt after 180 s")
        sys.exit(1)

    tx = receipt["receipt"]["transactionHash"]
    print("seconds to receipt", round(time.time() - t0, 1))
    print("success", receipt.get("success"))
    print("txHash", tx)
    events = [d for d in (describe(log) for log in receipt.get("logs", []) if log["address"].lower() == ACCOUNT.lower()) if d]
    for line in events or ["no payment event in the receipt"]:
        print("event", line)
    print("actualGasUsed", int(receipt["actualGasUsed"], 16))
    print("actualGasCost", int(receipt["actualGasCost"], 16), "wei")
    print("explorer", EXPLORER + tx)


if __name__ == "__main__":
    main()
