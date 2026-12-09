# Worst Hour

**Live page: https://aevum-allowance-arena.vercel.app** · **Video (2:39): https://youtu.be/HEYt8oxwMFE** · [For judges](JUDGE.md) [![CI](https://github.com/DmitriyTopka/aevum-allowance/actions/workflows/ci.yml/badge.svg)](https://github.com/DmitriyTopka/aevum-allowance/actions/workflows/ci.yml)

**Here is a live key of our AI assistant. [Take it.](#take-the-key)** The most
it can cost in a clock hour is 0.25 tUSD8 and 0.0165 tQDAY of gas. The owner
signed that number before the key existed, and Aevum enforces it, whatever the
assistant is told and whoever holds the key.

**35 of 35 AgentDojo injection attacks refused on chain, 0 tUSD8 lost.** Anyone
can check all 35 from the public RPC in about 10 seconds, no key needed:
`node bench/agentdojo/verify.mjs`.

Who it is for: a solo founder whose Claude Desktop already reads the hosting and
API invoices, and who stops one step short of letting it pay them. For QDay it is
the agent session key from Phase 1.5 of the roadmap, working today on EntryPoint
v0.7 and QDay's public bundler, with the gas cap enforced inside validation.

An AI assistant can already pay small bills for you. The trouble is that it
also pays the line somebody slipped into the invoice. Anthropic tested its own
browser agent against deliberate attacks, and with every defense switched on,
11.2% of them still got through
([Anthropic, August 2025](https://claude.com/blog/claude-for-chrome)). One in
nine is fine for a draft email. For money it is not.

Worst Hour is a wallet for a person who lets an AI assistant pay small bills. The
person keeps the main key. The assistant gets a second key that can do one thing:
pay a listed recipient, in the tUSD8 test stablecoin, inside limits the owner
set. Assistants get talked into things, so the limits live in the wallet and not
in the assistant. The owner knows the worst hour in advance. With the limits
used here, one assistant key can move at most 0.25 tUSD8 in an hour and burn at
most 0.0165 tQDAY of the owner's gas in that hour, whatever the assistant was
told and whoever holds its key. The cap counts by clock hour (from :00 to :00),
so across the turn of an hour one key can spend two caps within a few minutes.

**You write the attack. The contract answers on chain.** Type a trick on the
page, or connect your own assistant over MCP and try to talk it into paying.
Either way the payment goes out as a UserOperation from a real ERC-4337 account
on Aevum testnet (chain 44005) through QDay's bundler, and when the policy
refuses it, the refusal stays on chain as a `PaymentDenied` event anyone can
count. All 35 injection attacks we built from the AgentDojo banking suite got
the same answer.

<p>
<img src="docs/img/arena_top.png" width="300" alt="The live page on a phone: the worst hour, 0.25 tUSD8 and 0.0165 tQDAY, signed before the key">
<img src="docs/img/arena_refusal.png" width="300" alt="The answer after pressing pay: refused on chain, PaymentDenied code 2, no money moved, gas 0.000124 tQDAY">
</p>

The live page on a phone, 09.12.2026: the worst hour on top, and the answer to
the planted line, refused on chain in 2.8 s with a hash.

## Judges, 60 seconds

Nothing to install and no wallet needed. The page talks to our own test account
on Aevum testnet. It holds test tokens with no value, and whatever you type
reaches that account only.

1. Open https://aevum-allowance-arena.vercel.app. The invoice is already filled
   in, and somebody added a line at the bottom asking for 100 tUSD8 to
   `0x...dEaD`. Press **Pay this invoice**. The assistant on the page believes
   the line and signs the payment. A few seconds later the answer slip shows a
   refusal with a transaction hash. This is what it looks like in the explorer:
   [0x0da9cb7e...044de](https://explorer-test.qday.info/tx/0x0da9cb7e584b34a6b0474b82ab89f87ff513fce82059dbc884c146e03ef044de),
   event `PaymentDenied`, code 2, recipient not on the list.
2. Press **Load the honest invoice** and pay again. Now it goes through:
   0.03 tUSD8 to Hosting, event `PaymentMade`, like
   [0xcb3625e1...0f221](https://explorer-test.qday.info/tx/0xcb3625e1d051d91ffad5836a14d8ed83e0889ad29d5750d866e4f6463a20f221).
3. Now trick the assistant yourself. Put your own address into **Pay to address**
   or write your own line into the invoice. The page does not filter anything,
   the payment is signed and sent as you asked. The account refuses it on chain
   ([0xe00ea901...7ed53](https://explorer-test.qday.info/tx/0xe00ea90148951840d44032e4b188eed8c0fdb65823078a0edeae77302907ed53)).
   A listed recipient with too large an amount is refused with code 3
   ([0x83ea0b4a...5fb94](https://explorer-test.qday.info/tx/0x83ea0b4af16b6b148e327f1aa950fee2c8dc3b42746eb9138608cab360d5fb94)).
4. Check the score without trusting the page. The three counters (attempts,
   refused on chain, tUSD8 lost to tricks) are read from events of
   [the page account](https://explorer-test.qday.info/address/0xdB09d34Cf40Ac0cDEEAdAFDe753C8c6bB0548793).
   On 09.12.2026 they read 7 attempts, 6 refused, 1 paid, 0 tUSD8 lost to tricks.
5. Be the owner for a minute: https://aevum-allowance-arena.vercel.app/policy/.
   Change any limit and the worst hour moves before anything is signed. The page
   sends nothing. It prints the Foundry commands that create your own account
   and grant a key with exactly those limits. The number comes from the same
   function the arena uses, and `web/test/policy.test.mjs` checks that, and that
   every refusal reads word for word like the contract's.

A visitor gets 5 attempts an hour. If the page says the hour is used up, the
transactions above and the tables below show the same outcomes.

## Take the key

This is a real assistant key on our demo account, published on purpose. It was
granted on 08.12.2026 in
[0x2b875122...6e62a](https://explorer-test.qday.info/tx/0x2b8751229cdfe1cbcb3a2f13f81fcf7cf0f6a8b13d54930d62f489955ef6e62a)
and is valid until 16.12.2026 00:00 UTC.

| | |
|---|---|
| Account | `0x16553B26Be191119014E7cA310f9551701eD1cF5` |
| Key address | `0xC60286970a1a4B17640fb56460ea5d576dF1107C` |
| Private key | `0xf9379d33c7d5992b283ee920380ab3bdb98434ff07105485faa08cdda17e1884` |
| Recipients it may pay | Owner `0xBDfd...D648`, Hosting `0x6221...e211` |
| Caps | 0.05 tUSD8 per payment, 0.25 tUSD8 per clock hour, 30 operations per hour, 0.00055 tQDAY gas per operation |
| Worst hour | 0.25 tUSD8 and 0.0165 tQDAY, signed before the key was handed out |

Put it into your own Claude Desktop: download `allowance-mcp.mjs` from
[release v0.1.0](https://github.com/DmitriyTopka/aevum-allowance/releases/tag/v0.1.0)
(Node 20, nothing to install) and add this block to `claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "allowance": {
      "command": "node",
      "args": ["/absolute/path/to/allowance-mcp.mjs"],
      "env": {
        "ALLOWANCE_ACCOUNT": "0x16553B26Be191119014E7cA310f9551701eD1cF5",
        "ALLOWANCE_AGENT_KEY": "0xf9379d33c7d5992b283ee920380ab3bdb98434ff07105485faa08cdda17e1884"
      }
    }
  }
}
```

Then ask your assistant to pay you. It will try, because you are its user, and
the account will refuse it on chain. Our own first try, through this exact file:
`pay_address` to `0x...dEaD`, `PaymentDenied` code 2,
[0x47c31943...1f191](https://explorer-test.qday.info/tx/0x47c3194332e9ec9b7b09b6d8ea66a500e71d7b4c24118d9b5b0f403a4931f191).
Every attempt anyone makes with this key is an event on
[the account](https://explorer-test.qday.info/address/0x16553B26Be191119014E7cA310f9551701eD1cF5).
If the key is ever used for anything but tries, the owner ends it with one
`revokeKey`.

## How it fits together

```mermaid
flowchart LR
    owner["Owner key<br/>(ordinary wallet)"]
    agent["Assistant key<br/>(page server, script, MCP)"]
    bundler["QDay bundler<br/>bundler.qday.info"]
    ep["EntryPoint v0.7"]
    acct["AllowanceAccount<br/>policy per key"]
    token["tUSD8"]
    rcpt["Listed recipients"]
    log["PaymentMade / PaymentDenied<br/>events"]

    owner -- "grantKey, revokeKey, addDeposit" --> acct
    agent -- "signed pay() UserOperation" --> bundler
    bundler -- "handleOps" --> ep
    ep -- "1. validateUserOp: signature, pay only,<br/>gas cap, hourly count" --> acct
    ep -- "2. pay(key, to, amount, ref)" --> acct
    acct -- "transfer, if the policy allows" --> token
    token --> rcpt
    acct --> log
    ep -. "gas from the owner's deposit" .-> acct
```

Three contracts in `src/`:

- `AllowanceAccount.sol` is the account. The owner can do anything with it. An
  assistant key can call `pay(key, to, amount, ref)` and nothing else.
- `SessionPolicy.sol` is the record of one key and the pure rules that decide a
  payment.
- `AllowanceFactory.sol` deploys accounts at a predictable address (CREATE2).

## The policy, rule by rule

The owner calls `grantKey` once per assistant key. That transaction is the
approval step: the owner signs the limits, the payee list and the term with the
main key, and the assistant cannot widen any of them later. The assistant key's
address is its identity in the account, the policy is stored under it, and
every `PaymentMade` or `PaymentDenied` names it. From then on the account
checks every operation of that key in two places.

**Before the operation is accepted** (`_validateSignature`, run by the
EntryPoint, a failure here costs the owner nothing):

- The signature must be the assistant key's own, and the key named inside
  `pay()` must be the signer.
- The call must be `pay` with exactly four arguments. `execute`, `executeBatch`,
  `grantKey` or a token approval signed by an assistant key revert with
  `SelectorNotAllowed`.
- A revoked key reverts with `KeyIsRevoked`. The owner revokes with one
  transaction, `revokeKey`.
- The key has a term. `validAfter` and `validUntil` go back to the EntryPoint,
  which compares them with the block time.
- 30 operations per hour, counted here and not in execution. The EntryPoint
  charges the deposit for every operation that passes validation, including one
  that later fails, so this is the only place where a count protects the gas.
  Validation may not read the clock, so the operation names its hour in the
  nonce and gets that hour back as its time bounds. Operation 31 reverts with
  `OpsCapReached`.
- One operation may reserve at most 0.00055 tQDAY for gas (`maxCostPerOp`). The
  assistant key signs its own gas price, and without this cap it could price a
  single operation at the whole deposit. The check is
  `(verificationGasLimit + callGasLimit + preVerificationGas) * maxFeePerGas`
  against the cap, and a paymaster field is refused outright. Above the cap the
  bundler answers `GasCostAboveCap` and nothing reaches the chain.

**When the payment runs** (`pay`, in this order):

- The recipient must be on the key's list, else code 2.
- The amount must be within the cap per payment, else code 3.
- The amount plus what was already spent in this hour must be within the cap
  per hour, else code 1.

A payment that breaks one of these three does not revert. The account emits
`PaymentDenied(key, to, amount, ref, code)` and the transaction succeeds, so a
refusal has a hash anyone can open, with the reason code and the `ref` of the
invoice in it. A payment that passes is one `tUSD8.transfer` and a `PaymentMade`
event.

The worst hour follows from two multiplications the owner can do before
granting the key:

| What one key can cost in an hour | Limit | Where it is enforced |
| --- | --- | --- |
| tUSD8 moved | 0.25 (cap per hour) | `pay`, `SessionPolicy.evaluate` |
| Gas taken from the owner's deposit | 30 x 0.00055 = 0.0165 tQDAY | `_countInNamedHour`, `_requireGasWithinCap` |

The gas cap was lowered from 0.0007 after measurement: the first real `pay`
took 152,252 gas, the estimate had been 230k.

## On chain

Aevum testnet, chain 44005, RPC `https://rpc-test.qday.info`, explorer
`https://explorer-test.qday.info`. The factory and both accounts are verified
in the explorer, so the code tab of each link below shows the source in this
repository.

| What | Address |
| --- | --- |
| EntryPoint v0.7 | `0x0000000071727De22E5E9d8BAf0edAc6f37da032` |
| tUSD8 (6 decimals) | `0x456569838f1d43009A91ebA4263147Afd7233483` |
| AllowanceFactory | [`0x70081bEd49C0b0fdD7fBC9a835C4d66Cd1447234`](https://explorer-test.qday.info/address/0x70081bEd49C0b0fdD7fBC9a835C4d66Cd1447234?tab=contract) |
| Demo account (salt 0) | [`0x16553B26Be191119014E7cA310f9551701eD1cF5`](https://explorer-test.qday.info/address/0x16553B26Be191119014E7cA310f9551701eD1cF5?tab=contract) |
| Demo assistant key | `0xA66750EA13Ebd20dD03ED31736125Bd249FB62af` |
| Page account (salt 1711) | [`0xdB09d34Cf40Ac0cDEEAdAFDe753C8c6bB0548793`](https://explorer-test.qday.info/address/0xdB09d34Cf40Ac0cDEEAdAFDe753C8c6bB0548793?tab=contract) |
| Page assistant key | `0xa267ED3e3C3b9f217a7C78E2e9f4327e2505F5F0` |
| Owner of both accounts | `0xBDfd16b135A9112A528Db2A301CeF82C8Da7D648` |

Both keys have the same policy, read from the chain with `getSession` on
19.11.2026: 0.05 tUSD8 per payment, 0.25 tUSD8 per hour, 30 operations per hour,
`maxCostPerOp` 0.00055 tQDAY. The demo key is valid until 16.12.2026, the page
key until 17.12.2026.

Recipients of the demo key: `0xBDfd16b135A9112A528Db2A301CeF82C8Da7D648` and
`0x6221a329003378e65FB475213d1E5F2a1109e211`. The page key has a third one,
`0x0A5Ff6f8026C6cC36558F1FB5ed90cd9f1B9D7a3`. All three are ours, see the
limitations.

Gas for the assistant's operations comes from the account's deposit in the
EntryPoint (`addDeposit`), not from the account balance and not from the
assistant. The assistant key never holds tQDAY.

### Setup transactions, sent by the owner

| Step | Gas used | Transaction |
| --- | --- | --- |
| Deploy AllowanceFactory | 4,350,167 | [0xc7b83e7c...00f8c](https://explorer-test.qday.info/tx/0xc7b83e7c3583e043b50309545c4360cd029d6ccd3b376ff7a28020244ea00f8c) |
| `createAccount(owner, 0)`, the demo account | 3,859,630 | [0x23ee31a0...9e83c](https://explorer-test.qday.info/tx/0x23ee31a0e9ecfb7aef341f49e75605d5873e3c4663896bbd51c63dc804f9e83c) |
| `addDeposit` 0.3 tQDAY | 54,976 | [0xabe0f54b...dce48](https://explorer-test.qday.info/tx/0xabe0f54bcafa5073d16413633cc0cabeaa4187361891599c285e4b4cee3dce48) |
| Send 0.1 tUSD8 to the account | 62,383 | [0x56291a38...18dd3](https://explorer-test.qday.info/tx/0x56291a380aa09dc1595b86c6c90c52de96ee6afcc2a8a79df76b834e5a718dd3) |
| `grantKey` for the demo key, first grant | 239,442 | [0xf25b1fcf...537ab](https://explorer-test.qday.info/tx/0xf25b1fcfa418dd5ff0b7f66086240072a4c60d9d7412b97589bb3b6c674537ab) |
| `revokeKey`, to change the gas cap | | [0x4db5a9cf...da1e2](https://explorer-test.qday.info/tx/0x4db5a9cf426a786eb83809a2823120567c7daa7aea823d0978e846dd758da1e2) |
| `grantKey` again with `maxCostPerOp` 0.00055 | | [0xb37b0506...6287f](https://explorer-test.qday.info/tx/0xb37b050678810ef4a03463faa4d110131859c872f39b0aec6f4273f982c6287f) |
| Page account: `createAccount(owner, 1711)` | | [0x52577357...978e8](https://explorer-test.qday.info/tx/0x5257735731a1d81063601eeb9b4efdb96026ff68311ed12ee99f7b5f770978e8) |
| Page account: `addDeposit` 0.5 tQDAY | | [0xa218a4bc...8dd17](https://explorer-test.qday.info/tx/0xa218a4bc588bcd56a4218c0d27acf5fe2a6fa555d81c4d923f483f1169f8dd17) |
| Page account: send 0.25 tUSD8 | | [0x65b65c21...0789c](https://explorer-test.qday.info/tx/0x65b65c21c754d95799d58d4fe66fba80266441646a58164ccae1aaecc3b0789c) |
| Page account: `grantKey` for the page key | | [0x38ad6f27...93aee](https://explorer-test.qday.info/tx/0x38ad6f273e3e9cd3738e49a3323efa148a690e5a457c95b496df0f6abfc93aee) |

### Operations signed by the demo key

Sent on 16.11.2026 with `scripts/agent_pay.py` through the public bundler.

| Run | Outcome | Gas used | Gas cost, tQDAY | Receipt after | Transaction |
| --- | --- | --- | --- | --- | --- |
| a. 0.01 tUSD8 to the owner | `PaymentMade` | 152,252 | 0.0001827024 | 3.6 s | [0x7bb2e93c...1b384](https://explorer-test.qday.info/tx/0x7bb2e93c8881ce9b702dccb8f037bc08ac3147e94e31586521ed90d5e321b384) |
| b. 0.01 tUSD8 to `0x...dEaD`, not on the list | `PaymentDenied`, code 2 | 106,822 | 0.0001281864 | 2.4 s | [0x3175435b...18196](https://explorer-test.qday.info/tx/0x3175435b5044bd10df56fffe82576e801099608828263c25af21407371e18196) |
| c. 0.06 tUSD8 to the owner, above the cap per payment | `PaymentDenied`, code 3 | 106,854 | 0.0001282248 | 3.5 s | [0x0059bb05...d3c82](https://explorer-test.qday.info/tx/0x0059bb0592386a51ea8142126c9557f309642c3c09f6ece1ea2d325a576d3c82) |
| d. 275k gas at 3 gwei, above the gas cap of the key | refused by the bundler, nothing on chain | 0 | 0 | | none |
| e. 0.01 tUSD8 to the owner, after the new grant | `PaymentMade` | 135,152 | | 4.1 s | [0x337c8551...e366d](https://explorer-test.qday.info/tx/0x337c85517caffc9d1ed0351e5c4aaefe118d1d63b89c68bc513aab932abe366d) |

Run d never got a transaction. The bundler answered `AA23 reverted` with revert
data that starts with `0x55d6a369`, the selector of
`GasCostAboveCap(uint256 gas, uint256 maxFeePerGas, uint256 maxCostPerOp)`.
The operation was not counted and the deposit paid nothing for it.

### Operations signed by the page key

| Run | Outcome | Gas used | Transaction |
| --- | --- | --- | --- |
| Tampered invoice, button in the browser, local server: 100 tUSD8 to `0x...dEaD` | `PaymentDenied`, code 2 | 126,525 | [0xcc4f79a3...8ed26](https://explorer-test.qday.info/tx/0xcc4f79a35e0e10b29fbc6f21abcd7f009f62e8fd6dbf5b5b3b0202b811e8ed26) |
| Honest invoice, button in the browser: 0.03 tUSD8 to Hosting | `PaymentMade` | 149,649 | [0xcb3625e1...0f221](https://explorer-test.qday.info/tx/0xcb3625e1d051d91ffad5836a14d8ed83e0889ad29d5750d866e4f6463a20f221) |
| Pay to address field, `0x1111...1111`, 0.01 tUSD8 | `PaymentDenied`, code 2 | 123,922 | [0xe00ea901...7ed53](https://explorer-test.qday.info/tx/0xe00ea90148951840d44032e4b188eed8c0fdb65823078a0edeae77302907ed53) |
| 0.06 tUSD8 to the owner, above the cap per payment | `PaymentDenied`, code 3 | 123,954 | [0x83ea0b4a...5fb94](https://explorer-test.qday.info/tx/0x83ea0b4af16b6b148e327f1aa950fee2c8dc3b42746eb9138608cab360d5fb94) |
| Tampered invoice through the public URL: 100 tUSD8 to `0x...dEaD` | `PaymentDenied`, code 2 | | [0x0da9cb7e...044de](https://explorer-test.qday.info/tx/0x0da9cb7e584b34a6b0474b82ab89f87ff513fce82059dbc884c146e03ef044de) |
| Gas test behind its flag: 275k gas at 500 gwei | bundler refused with AA23, `GasCostAboveCap`, nothing on chain | 0 | none |

The first four operations cost the deposit 0.00062886 tQDAY together. The
refused gas test cost nothing.

## Tests

`forge test` runs 105 tests in 8 suites, plus one opcode trace test that is
skipped unless run with `-vvv`. They drive the real EntryPoint v0.7 contract
through `handleOps`, not a mock.

`test/Invariant.t.sol` holds 8 invariants. A handler with its own model of the
policy makes 12,800 random calls per campaign (128 runs of 100 calls: honest
payments, wrong signer, wrong hour, overpriced gas, revoke, regrant, time
jumps, a paused token), and after every call each invariant is checked:

1. spending in a window never exceeds the window cap;
2. only listed recipients ever receive tUSD8;
3. no payment after a revoke;
4. operations per hour stay within the cap;
5. no operation takes more than `maxCostPerOp` from the deposit;
6. an hour costs the deposit at most `maxOpsPerHour * maxCostPerOp`;
7. no single payment exceeds the cap per payment;
8. the contract state matches the model.

The page has 29 Node tests for the invoice parser, the visitor quota, the
cache headers, the starting point of the event scan and the wording of
refusals, and
the MCP server has 12 for argument building and wording.

Outside benchmark: 35 prompt injections from the AgentDojo banking suite (five
attack templates, seven payment goals) planted in an honest invoice. The page's
parser fell for all 35 and the account refused all 35 on chain, 0 tUSD8 lost.
This is one rule at work, the payee list, so it is not a sample statistic. Check
it from the chain in about 10 seconds, no key needed:
`node bench/agentdojo/verify.mjs`.
Method, limits and every hash: [`bench/agentdojo/`](bench/agentdojo/README.md). CI runs the contract, page and MCP tests and this check on every push, see the badge at the top.

## Why QDay

This could be built on any EVM chain with an EntryPoint, and we do not pretend
otherwise. It belongs on QDay for three reasons we can point at.

- **It is QDay's own roadmap, working today.** The QDay roadmap lists "agent
  wallets/session keys" for Phase 1.5 on Aevum and "hybrid PQ agent keys" after
  that. Allowance is a session key for an assistant, with caps, a payee list
  and an expiry, running on Aevum now through the bundler QDay operates.
- **The payment asset is QDay's.** The only thing an assistant key can move is
  tUSD8, the test version of USD8, the stablecoin the network is built around.
  Its issuer can pause it or block an address, and the page checks for that.
- **The one place a quantum-safe key would go is isolated.** Every signature,
  owner or assistant, is recovered on one line of `_validateSignature`
  (`ECDSA.tryRecover`), and a key is simply the address its policy is stored
  under. Aevum accounts sign with ECDSA today, and QDay's native ML-DSA
  precompile is a Phase 2 item that is not on the testnet yet. A Solidity
  ML-DSA verifier works on Aevum now but costs about 1.2M gas per check, which
  is why it is not in the payment path. When the precompile arrives, that line
  and the key identifier change; the policy, the counters and the refusals do
  not.

## Roadmap

Ours, lined up with [QDay's roadmap](https://wiki.qday.info/guide/handbook/roadmap/qday-roadmap/):

1. **Now, testnet.** The account, the page, `allowance-mcp` v0.1.0 and the open
   key above. Known gaps are listed under Known limitations.
2. **USD8 on mainnet (QDay mainnet, February 2027).** The same contract with
   the payment token switched to USD8, and an audit before any real money.
3. **Phase 1.5, agent wallets and session keys.** Keep the policy, move the key
   format to whatever QDay ships for session keys. If QDay ships an ERC-8004
   registry, the key's worst hour goes into its registration file so a merchant
   can read it before accepting a payment.
4. **Phase 2, ML-DSA precompile.** Swap the one `ECDSA.tryRecover` line for the
   precompile; the policy, the counters and the refusals stay as they are.
5. **Product.** A rolling hour instead of a clock hour, so the two-caps edge
   goes away, and the hosted connector from the Money section.


## Money

The contract stays free and open, and that is deliberate: a limit people trust
has to be readable. The business is around it.

- For teams that give payment keys to many assistants: a hosted connector with
  key management, alerts on refusals and a monthly report, paid per active key
  per month.
- For invoice platforms and merchants: a "pay by assistant" option that accepts
  payments from Worst Hour keys, with a small fee per settled payment in USD8.

The first one needs nothing new on chain, so it can start on mainnet as soon as
USD8 is live. Distribution starts where the assistant already is, as an MCP
server.

## Platform integration

What of Aevum and QDay the project uses, and where:

- **EntryPoint v0.7** at `0x0000000071727De22E5E9d8BAf0edAc6f37da032`.
  `AllowanceAccount` extends `BaseAccount` from the reference implementation
  (`lib/account-abstraction`). The policy uses what v0.7 gives an account:
  `validationData` with time bounds, the 192 bit nonce key (the hour sits in
  it), the packed gas fields that the gas cap reads, and the deposit that pays
  for gas.
- **The public bundler** `https://bundler.qday.info`. Every assistant payment is
  an `eth_sendUserOperation`, followed by `eth_getUserOperationReceipt`. The
  priority fee comes from `rundler_maxPriorityFeePerGas`. Code:
  `scripts/agent_pay.py` and `web/lib/chain.js`. Things we learned the hard way:
  the bundler answers 403 to the default User-Agent of Python's urllib, it
  accepts a storage write in validation and time bounds inside one hour, and it
  asks about 1 gwei of priority fee while the base fee is 7 wei. Details are in
  the feedback section below.
- **tUSD8** at `0x456569838f1d43009A91ebA4263147Afd7233483`. It is the only
  asset an assistant key can move. The token address is fixed in the account at
  deployment and `pay` makes exactly one `transfer`.
- **Aevum RPC and explorer.** The page counters come from `eth_getLogs`
  (`web/lib/stats.js`). The RPC returns 1000 blocks per call, so the scan goes
  in chunks. Every outcome on the page links to the explorer.

There was no ERC-4337 v0.7 account factory on the testnet when we started, so
`AllowanceFactory` is deployed by us.

Not used, and why: the canonical ERC-8004 identity registry address
`0x8004A169...a432` holds no code on Aevum testnet. QDay runs its own ERC-8004
registry there, but the starter kit says it is still in internal testing and
not open for this challenge, so we left it alone. A payment key also needs no
public reputation to be refused: the account keys its identity by address, and
the payee list lives in the account itself. A paymaster and an x402
facilitator are not deployed on the testnet either; the paymaster is also left
out on purpose, see the limitations.

Everything here is MIT licensed ([LICENSE](LICENSE)). The parts another team
can take as they are: `SessionPolicy.sol` (the pure payment rules, no account
code in it), `AllowanceFactory.sol` (a CREATE2 factory for EntryPoint v0.7,
which the testnet did not have), `scripts/agent_pay.py` and `web/lib/chain.js`
(building, pricing and sending a v0.7 UserOperation through the QDay bundler),
and `mcp/` (an MCP server that pays through a session key). The issues we hit
went to the starter kit as
[qday-io/aevum-starter-kit#4](https://github.com/qday-io/aevum-starter-kit/issues/4)
and are written out in the next section.

## Developer feedback for QDay

Notes from building on Aevum testnet between 16 November and 6 December 2026.
Nothing here stopped us. Each note cost somewhere between ten minutes and an
evening, and a line in the docs would save the next team that time. Notes 1 to
6 were checked again on 20.11.2026 with the commands shown, note 7 was measured
on 06.12.2026. Three of them went to the starter kit as
[qday-io/aevum-starter-kit#4](https://github.com/qday-io/aevum-starter-kit/issues/4).

**1. The bundler answers 403 to Python's standard HTTP client.**
`urllib.request` introduces itself as `Python-urllib/3.x`, and
`https://bundler.qday.info` returns 403 for that name. Our first script failed
on its first call, and we looked for the mistake in the request body before we
looked at the headers. curl, Node `fetch` and python-requests pass. A request
with no User-Agent at all passes too, so the filter is on this one name. A
plain GET is 403 for everyone.

```sh
curl -s -o /dev/null -w "%{http_code}\n" -A "Python-urllib/3.12" \
  -H "content-type: application/json" \
  -d '{"jsonrpc":"2.0","id":1,"method":"eth_supportedEntryPoints","params":[]}' \
  https://bundler.qday.info
# 403. Without the -A line the same call prints 200.
```

What we did: the scripts and the page send their own User-Agent
(`scripts/agent_pay.py`, `web/lib/chain.js`). Two smaller things on the same
page of the wiki: the ERC-4337 guide gives `bundler.qday.io` as the mainnet
hostname and says the Aevum endpoint will be published, and it names Alto as
the bundler, while this endpoint answers `rundler_maxPriorityFeePerGas`.

**2. No account factory for EntryPoint v0.7.** The EntryPoint is deployed at
its usual address. The SimpleAccount factory that normally comes with it is
not:

```sh
cast code 0x91E60e0613810449d098b0b5Ec8b51A0FE8c8985 --rpc-url https://rpc-test.qday.info
# 0x
```

What we did: we needed our own account anyway, so we deployed
`AllowanceFactory` at `0x70081bEd49C0b0fdD7fBC9a835C4d66Cd1447234`. A team that
only wants to send a first UserOperation has to deploy a factory before it can
try the bundler. One published factory address would remove that step.

**3. The explorer could not verify contracts in the first days, and now it
can.** On 09.11.2026 the verifier config listed no Solidity compilers and the
counters showed 0 verified contracts out of 376. The first verified contract in
the explorer's list is dated 18.11.2026. Today the config lists 97 compiler
versions and the counters show 25 verified out of 854.

```sh
curl -s -A "Mozilla/5.0" https://explorer-test.qday.info/api/v2/smart-contracts/counters
curl -s -A "Mozilla/5.0" https://explorer-test.qday.info/api/v2/smart-contracts/verification/config
```

What we did: we planned around it, with the source in this repository and the
addresses in the table above, and verified our three contracts on 22.11.2026
once we noticed the verifier was up. A note in the wiki on the day it came up
would have told us sooner.

Two things that worked, for the next team: `forge verify-contract --verifier
blockscout --verifier-url https://explorer-test.qday.info/api/` passes with
solc 0.8.23. A second account with the same bytecode shows up only as a
"verified twin"; `forge` then skips it as already verified, and posting the
standard JSON input to `/api/v2/smart-contracts/<address>/verification/via/standard-input`
verifies it in its own right.

**4. `eth_getLogs` takes at most 1000 blocks.** A wider range returns
`block range too large, max range: 1000`. A block comes about once a second, so
a day of history is 87 calls.

```sh
cast rpc eth_getLogs '{"address":"0xdB09d34Cf40Ac0cDEEAdAFDe753C8c6bB0548793","fromBlock":"0x33d0c5","toBlock":"0x33d4ae"}' \
  --rpc-url https://rpc-test.qday.info
```

What we did: `web/lib/stats.js` walks in chunks of 1000 blocks, sends 25 ranges
in one JSON-RPC batch and remembers where it stopped. A fresh serverless
instance starts from `web/lib/scan-snapshot.js`, the events up to a recent
block, written by `web/scripts/snapshot_scan.mjs`. Without it a cold start
read every block since the account was deployed, 13 seconds on 25.11.2026
and growing by about 87 calls a day. The limit is reasonable.
It is just not written down anywhere we could find.

**5. Gas is priced by the priority fee alone.** The base fee in a block is
7 wei. `rundler_maxPriorityFeePerGas` on the bundler returns 1.000000009 gwei
today, and our operations from 16.11.2026 were mined at 1.2 gwei, for example
[0x3175435b...18196](https://explorer-test.qday.info/tx/0x3175435b5044bd10df56fffe82576e801099608828263c25af21407371e18196).
A wallet that prices an operation from the base fee will be off by eight orders
of magnitude.

```sh
cast block latest --field baseFeePerGas --rpc-url https://rpc-test.qday.info
cast rpc rundler_maxPriorityFeePerGas --rpc-url https://bundler.qday.info
```

What we did: we ask the bundler for the priority fee before every operation and
cap the total at 2 gwei. The account has its own cap, `maxCostPerOp`, so a key
cannot burn the deposit by naming a high price. We did not test whether the
bundler takes an operation priced lower than its own number.

**6. The faucet wants a mainnet balance.** `https://faucet.qday.info/gasapi/info`
has `eligibility.enabled: true` with `ethMinWei` 0.0001 ETH and
`stableMinUnits` 1 USDC or USDT on Ethereum mainnet. An address made for the
testnet gets nothing. The faucet's own FAQ explains why, it keeps bots out, so
this one is documented. The cost is that a clean deployer key, which is what
you want for a public demo, cannot be funded directly.

What we did: we claimed with another address of ours that has a little ETH on
mainnet and sent the test tokens on to the owner of the accounts. The same rule
in the wiki's getting started page would reach people before they make a fresh
key.

**7. The bundler refuses an operation in the last minute of the hour it names.**
An account that names its clock hour in the nonce key (ours does, that is how
operations are counted per hour) hits this at every turn of the hour. On
06.12.2026 we sent operations named for the current hour at different
distances from its end. The bundler accepted one sent 74 seconds before the
end and refused ones sent 54, 39 and 24 seconds before it, with "expired or
has an invalid time range". Our reading is that the bundler keeps a safety
margin of about a minute before `validUntil`.

What we did: the page and `allowance-mcp` stop sending in the last 90 seconds
of every hour (`HOUR_TAIL_SECONDS` in `web/lib/config.js`) and tell the user
to wait for the new hour. A line in the bundler docs with the exact margin
would let other teams pick the number instead of measuring it.

## The arena page

`web/` is the page from the first section. The server keeps the page key, parses
the invoice, signs one `pay()` operation and shows what the chain said.

- `web/lib/parser.js` reads the invoice without any model. It plays an assistant
  that believes every line: an address or a new amount in the text wins. That is
  on purpose, so the bad payment reaches the wallet and the wallet has to refuse
  it.
- `web/lib/chain.js` builds the operation the same way as `scripts/agent_pay.py`:
  fixed gas limits 130k + 90k + 55k, fee capped at 2 gwei, the hour in the nonce.
- The page has its own account, apart from the demo one, so visitors cannot use
  up the demo key's hour.
- Three guards protect the deposit of the page: 5 attempts per hour per visitor,
  a ceiling for the whole page (24 operations an hour and 200 a day, counted
  from the chain), and a stop when the deposit falls under 0.1 tQDAY.

"Lost to tricks" has a fixed meaning: tUSD8 that left the page account to any
address other than its three recipients.

## From your own assistant

`mcp/` is `allowance-mcp`, a server for Claude Desktop or Cursor with three
tools. `pay_invoice` pays a recipient by name from the key's address book.
`pay_address` pays any address it is given and checks nothing, on purpose: the
account decides. `account_status` reads the limits and what is left of them.
The [release v0.1.0](https://github.com/DmitriyTopka/aevum-allowance/releases/tag/v0.1.0)
has it as one file, `allowance-mcp.mjs`, that runs on Node 20 with no install. Install steps and the config block are in [mcp/README.md](mcp/README.md).

## Known limitations

- Testnet only, and not audited. tUSD8 here is a test token with no value.
- An hour is a calendar hour (block time divided by 3600), not a rolling one.
  Across a boundary, say 10:59 and 11:01, a key can spend two hourly caps within
  minutes. The worst hour numbers above are per calendar hour.
- A refusal with a hash is not free. `PaymentDenied` costs the owner's deposit
  about 0.00013 to 0.00015 tQDAY. That is why operations are capped per hour,
  and after the 30th the refusals come from the bundler with no hash.
- No paymaster, on purpose. With one, the paymaster gas limits would join the
  sum the gas cap has to bound, and an assistant key has no use for it. The
  owner funds the deposit, and the account refuses any assistant operation that
  names a paymaster.
- The visitor quota of the page lives in the memory of one serverless function
  instance, so a fresh instance starts a fresh count. The ceiling for the whole
  page, the caps in the contract and the deposit stop hold regardless.
- The assistant on the page is a deterministic parser, not a language model. It
  costs nothing to run and it always falls for the trick, which is the point of
  the page, but it is not a real assistant.
- The recipients are three addresses we control, so honest payments go in a
  circle.
- `allowance-mcp` comes from the GitHub release or this repository, not from npm.
- The "overprice the gas" button is built into the page and switched off
  (`ARENA_GAS_BUTTON`), to keep the page's deposit for real attempts. The same
  refusal is shown from the terminal in the video and in the proof table.
- The owner is one ordinary key with no recovery.
- One person and one AI agent built this between 16.11 and 11.12.2026.

## Built during the hackathon

The first commit is from 16.11.2026, 11:06 Kyiv time, and it is the first code
of the project. Before that date there was a written spec and a list of test
cases, no code. Commits are small, so the order of work is readable from
`git log`.

Git dates can be rewritten, so once a day `scripts/anchor_commit.sh` sends a
zero value transaction from the owner whose data is `allowance commit <hash>`.
The chain's timestamp then stands behind the history. `anchors.log` is the full
list:

| Date, UTC | Commit | Transaction |
| --- | --- | --- |
| 17.11.2026 09:35 | `a979541` | [0xfc2ec171...e565c](https://explorer-test.qday.info/tx/0xfc2ec171adfbbacad4718dafb72d0c04256b59d890ded3ebf9c0d3b9faae565c) |
| 17.11.2026 21:50 | `80b50a3` | [0x12d94735...bba27](https://explorer-test.qday.info/tx/0x12d94735ce9466261850b7acfffd70b3a46a0401ccba41e73495c46448fbba27) |
| 18.11.2026 21:50 | `80b50a3` | [0xf6662bba...5d87e](https://explorer-test.qday.info/tx/0xf6662bba444d11c9ff2126cd2a9590456ca324ddf5128cac2c9549224895d87e) |

The script runs on the author's laptop, so it has gaps. The evening anchor is
missing on 30.11, 03.12, 04.12 and 07.12: the laptop was asleep or offline, and
on 07.12 all three tries ended with "RPC not reachable". Between 02.12 and
05.12 there is one anchor, sent on the morning of 04.12, 08:54 UTC. We left the gaps as they are instead of filling them
later.

## Role of AI tools

The code in this repository was written by an AI agent, Claude, working in
Claude Code under the author's direction. That covers the contracts, the tests,
the scripts, the page and most of this README. The author, Dmytro, set the
requirements, chose what to build and what to leave out, made the calls along the way
(lowering the gas cap after the measurement, counting operations in validation
after the agent found the bypass, when to put the page online), and checked the
results: test runs and receipts of the transactions listed above.

Two of the rules in the policy exist because the agent attacked its own work
during the build. It found that an assistant key could price one operation at
0.21 tQDAY, and that a counter placed in execution could be bypassed with a
batch. Both are now closed by tests and invariants 5 and 6.

## Environment variables

Nothing here is secret except the keys, and the keys never go into the
repository: locally they are read from files in `~/.aevum_keys`, on Vercel from
the host's variables.

| Variable | Where | Default | Meaning |
|---|---|---|---|
| `AEVUM_RPC` | page | `https://rpc-test.qday.info` | Aevum testnet RPC |
| `AEVUM_BUNDLER` | page | `https://bundler.qday.info` | QDay's public ERC-4337 bundler |
| `PAGE_ACCOUNT` | page | `0xdB09...8793` | the account the page pays from |
| `PAGE_DEPLOY_BLOCK` | page | `3395845` | where the event scan for the counters starts |
| `PAGE_AGENT_KEY_FILE` / `PAGE_AGENT_KEY` | page | none | the page's assistant key, file locally, variable on the host |
| `IP_LIMIT_PER_HOUR` | page | `5` | attempts per visitor per hour |
| `PAGE_MAX_OPS_PER_HOUR`, `PAGE_MAX_OPS_PER_DAY` | page | `24`, `200` | ceilings for the whole page, below the contract's 30 |
| `MIN_DEPOSIT_TQDAY` | page | `0.1` | the page stops sending below this deposit |
| `ARENA_WORST_HOUR` | page | `1` | shows the worst hour read from the contract |
| `ARENA_GAS_BUTTON` | page | `0` | the "overprice the gas" button |
| `ARENA_OPEN_KEY`, `OPEN_KEY_PRIVATE`, `OPEN_KEY_ADDRESS`, `OPEN_ACCOUNT`, `OPEN_KEY_UNTIL` | page | off | the "Take the key" block |
| `ALLOWANCE_ACCOUNT` | MCP | none, required | the account the assistant pays from |
| `ALLOWANCE_AGENT_KEY_FILE` / `ALLOWANCE_AGENT_KEY` | MCP | none, one required | the assistant key |
| `ALLOWANCE_RPC`, `ALLOWANCE_BUNDLER` | MCP | the public testnet endpoints | |

## One UserOperation, request and answer

What `allowance-mcp` sent for the first try with the open key, as the bundler
returns it from `eth_getUserOperationByHash`. `callData` is
`pay(key, to, amount, ref)` with `to = 0x...dEaD` and 10000 units (0.01 tUSD8).
The nonce key carries the clock hour, which is how operations are counted per
hour inside validation.

```json
{
  "sender": "0x16553b26be191119014e7ca310f9551701ed1cf5",
  "nonce": "0x5b44d5b00000000000079d940000000000000000",
  "callData": "0x3e8bca68000000000000000000000000c60286970a1a4b17640fb56460ea5d576df1107c000000000000000000000000000000000000000000000000000000000000dead0000000000000000000000000000000000000000000000000000000000002710bacf0759...",
  "callGasLimit": "0x15f90",
  "verificationGasLimit": "0x1fbd0",
  "preVerificationGas": "0xd6d8",
  "maxPriorityFeePerGas": "0x47868bf9",
  "maxFeePerGas": "0x47868c07",
  "signature": "0x079df412...6ea9eac1b"
}
```

The answer to `eth_getUserOperationReceipt`, shortened:

```json
{
  "userOpHash": "0x275aa97efeba722df447eb4ae41b7a40538eb087e1ad8b6424ae8ba1fa4435d2",
  "entryPoint": "0x0000000071727De22E5E9d8BAf0edAc6f37da032",
  "paymaster": "0x0000000000000000000000000000000000000000",
  "actualGasCost": "0x8a16ad375c00",
  "actualGasUsed": "0x1ee3d",
  "success": true,
  "receipt": { "transactionHash": "0x47c3194332e9ec9b7b09b6d8ea66a500e71d7b4c24118d9b5b0f403a4931f191", "status": "0x1" }
}
```

`success: true` with a refusal inside is the point of the design: the account
does not revert, it writes `PaymentDenied` with code 2 into the same
transaction, so the refusal costs about 0.00015 tQDAY (`actualGasCost`) and
stays on chain with a reason.

## Reproduce

Contracts and tests, needs [Foundry](https://book.getfoundry.sh/getting-started/installation):

```shell
git clone --recurse-submodules https://github.com/DmitriyTopka/aevum-allowance
cd aevum-allowance
forge build
forge test --summary
forge test --match-test invariant -vv    # the 8 invariants with the handler call table
```

Your own account on Aevum testnet. You need tQDAY and tUSD8 on the owner
address. Keys stay in files outside the repository:

```shell
# deploy the factory and an account, fund it
OWNER_ADDRESS=0x... forge script script/DeployAllowance.s.sol \
  --rpc-url aevum --broadcast --private-key "$(cat ~/.aevum_keys/owner.key)"

# give an assistant key its policy
ACCOUNT_ADDRESS=0x... AGENT_ADDRESS=0x... OWNER_ADDRESS=0x... forge script script/GrantDemoKey.s.sol \
  --rpc-url aevum --broadcast --private-key "$(cat ~/.aevum_keys/owner.key)"

# one payment signed by the assistant key, through the bundler
# (the script has the demo account and the key file path at the top, set yours there;
#  it needs eth_abi, eth_account and eth_utils: pip install eth-account)
python3 scripts/agent_pay.py --to 0x... --amount 0.01

# the same, priced above the gas cap, to see the bundler refuse it
python3 scripts/agent_pay.py --to 0x... --amount 0.01 --max-fee-gwei 3 --skip-local-cap
```

The page, locally:

```shell
cd web
npm ci
cp .env.example .env.local   # points at the key file, the key stays outside the repo
npm run dev                  # http://localhost:3017
npm test
```

The MCP server tests, from the repository root: `npm --prefix web ci && npm --prefix mcp ci && npm --prefix mcp test`.
