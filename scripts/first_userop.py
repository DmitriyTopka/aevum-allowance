"""Send one ERC-4337 v0.7 UserOperation on Aevum testnet through the public bundler.

The owner's SimpleAccount pays 0.01 tUSD8 back to the owner EOA.
Key is read from a file outside the repo and is never printed.

Usage: python3 scripts/first_userop.py [--dry]
"""
import json
import os
import sys
import time
import urllib.request

from eth_abi import encode
from eth_account import Account
from eth_account.messages import encode_defunct
from eth_utils import keccak, to_checksum_address

RPC = "https://rpc-test.qday.info"
BUNDLER = "https://bundler.qday.info"
ENTRY_POINT = "0x0000000071727De22E5E9d8BAf0edAc6f37da032"
TUSD8 = "0x456569838f1d43009A91ebA4263147Afd7233483"
ACCOUNT = "0x0A5Ff6f8026C6cC36558F1FB5ed90cd9f1B9D7a3"
KEY_FILE = os.path.expanduser("~/.aevum_keys/owner.key")
AMOUNT = 10_000  # 0.01 tUSD8, token has 6 decimals


def rpc(url, method, params):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    req = urllib.request.Request(url, body, {"content-type": "application/json", "user-agent": "allowance-script/0.1"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        out = json.loads(resp.read())
    if "error" in out:
        raise RuntimeError(f"{method}: {out['error']}")
    return out["result"]


def selector(sig):
    return keccak(text=sig)[:4]


def h(n):
    return hex(n)


def main():
    dry = "--dry" in sys.argv
    owner = Account.from_key(open(KEY_FILE).read().strip())

    transfer = selector("transfer(address,uint256)") + encode(["address", "uint256"], [owner.address, AMOUNT])
    call_data = selector("execute(address,uint256,bytes)") + encode(
        ["address", "uint256", "bytes"], [TUSD8, 0, transfer]
    )

    nonce = int(rpc(RPC, "eth_call", [{
        "to": ENTRY_POINT,
        "data": "0x" + (selector("getNonce(address,uint192)") + encode(["address", "uint192"], [ACCOUNT, 0])).hex(),
    }, "latest"]), 16)

    block = rpc(RPC, "eth_getBlockByNumber", ["latest", False])
    base_fee = int(block["baseFeePerGas"], 16)
    prio = int(rpc(BUNDLER, "rundler_maxPriorityFeePerGas", []), 16)
    max_fee = base_fee * 2 + prio

    # A well-formed but wrong signature for gas estimation. OpenZeppelin ECDSA
    # reverts on malformed bytes (AA23), so the dummy must be a real signature.
    dummy_sig = "0x" + Account.create().sign_message(encode_defunct(text="estimate")).signature.hex().removeprefix("0x")
    op = {
        "sender": ACCOUNT,
        "nonce": h(nonce),
        "callData": "0x" + call_data.hex(),
        "callGasLimit": h(0),
        "verificationGasLimit": h(0),
        "preVerificationGas": h(0),
        "maxFeePerGas": h(max_fee),
        "maxPriorityFeePerGas": h(prio),
        "signature": dummy_sig,
    }
    est = rpc(BUNDLER, "eth_estimateUserOperationGas", [op, ENTRY_POINT])
    op["callGasLimit"] = h(int(est["callGasLimit"], 16) * 12 // 10)
    op["verificationGasLimit"] = h(int(est["verificationGasLimit"], 16) * 12 // 10)
    op["preVerificationGas"] = h(int(est["preVerificationGas"], 16) * 11 // 10)

    # v0.7 packs gas limits and fees into bytes32 pairs; ask EntryPoint for the hash.
    account_gas = (int(op["verificationGasLimit"], 16) << 128) | int(op["callGasLimit"], 16)
    gas_fees = (prio << 128) | max_fee
    packed = (
        to_checksum_address(ACCOUNT), nonce, b"", call_data,
        account_gas.to_bytes(32, "big"), int(op["preVerificationGas"], 16),
        gas_fees.to_bytes(32, "big"), b"", b"",
    )
    data = selector(
        "getUserOpHash((address,uint256,bytes,bytes,bytes32,uint256,bytes32,bytes,bytes))"
    ) + encode(["(address,uint256,bytes,bytes,bytes32,uint256,bytes32,bytes,bytes)"], [packed])
    op_hash = bytes.fromhex(rpc(RPC, "eth_call", [{"to": ENTRY_POINT, "data": "0x" + data.hex()}, "latest"])[2:])
    op["signature"] = "0x" + owner.sign_message(encode_defunct(primitive=op_hash)).signature.hex().removeprefix("0x")

    print("userOpHash", "0x" + op_hash.hex())
    print("gas", {k: int(op[k], 16) for k in ("callGasLimit", "verificationGasLimit", "preVerificationGas")})
    if dry:
        print("dry run, not sent")
        return

    t0 = time.time()
    sent = rpc(BUNDLER, "eth_sendUserOperation", [op, ENTRY_POINT])
    print("bundler accepted", sent)
    receipt = None
    while time.time() - t0 < 120:
        receipt = rpc(BUNDLER, "eth_getUserOperationReceipt", [sent])
        if receipt:
            break
        time.sleep(1)
    if not receipt:
        print("no receipt after 120 s")
        sys.exit(1)
    print("seconds to receipt", round(time.time() - t0, 1))
    print("success", receipt.get("success"))
    print("txHash", receipt["receipt"]["transactionHash"])
    print("explorer", "https://explorer-test.qday.info/tx/" + receipt["receipt"]["transactionHash"])


if __name__ == "__main__":
    main()
