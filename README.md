# Allowance

An ERC-4337 v0.7 smart account for an AI agent that pays in tUSD8. The owner
grants an agent key a spending policy, and the key can call one function only:
`pay(key, to, amount, ref)`. A payment the policy refuses is not a revert. It
lands on chain as a `PaymentDenied` event, so every refusal has a transaction hash.

## Aevum testnet deployment (16.11.2026)

Chain 44005, RPC `https://rpc-test.qday.info`, bundler `https://bundler.qday.info`,
EntryPoint v0.7 `0x0000000071727De22E5E9d8BAf0edAc6f37da032`,
tUSD8 `0x456569838f1d43009A91ebA4263147Afd7233483` (6 decimals).

| What | Address |
| --- | --- |
| AllowanceFactory | [`0x70081bEd49C0b0fdD7fBC9a835C4d66Cd1447234`](https://explorer-test.qday.info/address/0x70081bEd49C0b0fdD7fBC9a835C4d66Cd1447234) |
| AllowanceAccount (owner `0xBDfd16b135A9112A528Db2A301CeF82C8Da7D648`, salt 0) | [`0x16553B26Be191119014E7cA310f9551701eD1cF5`](https://explorer-test.qday.info/address/0x16553B26Be191119014E7cA310f9551701eD1cF5) |
| Demo agent key | `0xA66750EA13Ebd20dD03ED31736125Bd249FB62af` |

Policy of the demo key: 0.05 tUSD8 per payment, 0.25 tUSD8 per window of 3600 s,
30 operations per hour, `maxCostPerOp` 0.0007 tQDAY, valid until 1797416961
(30 days), recipients `0xBDfd16b135A9112A528Db2A301CeF82C8Da7D648` and
`0x6221a329003378e65FB475213d1E5F2a1109e211`.

Gas for agent operations comes from the account's deposit in the EntryPoint
(0.3 tQDAY put there with `addDeposit`), not from the account balance. The
deposit is what `maxCostPerOp` and the hourly cap bound.

### Transactions

Setup, plain transactions of the owner:

| Step | Gas used | Transaction |
| --- | --- | --- |
| Deploy AllowanceFactory | 4,350,167 | [0xc7b83e7c...00f8c](https://explorer-test.qday.info/tx/0xc7b83e7c3583e043b50309545c4360cd029d6ccd3b376ff7a28020244ea00f8c) |
| `createAccount(owner, 0)` | 3,859,630 | [0x23ee31a0...9e83c](https://explorer-test.qday.info/tx/0x23ee31a0e9ecfb7aef341f49e75605d5873e3c4663896bbd51c63dc804f9e83c) |
| `addDeposit` 0.3 tQDAY | 54,976 | [0xabe0f54b...dce48](https://explorer-test.qday.info/tx/0xabe0f54bcafa5073d16413633cc0cabeaa4187361891599c285e4b4cee3dce48) |
| Send 0.1 tUSD8 to the account | 62,383 | [0x56291a38...18dd3](https://explorer-test.qday.info/tx/0x56291a380aa09dc1595b86c6c90c52de96ee6afcc2a8a79df76b834e5a718dd3) |
| `grantKey` for the demo agent | 239,442 | [0xf25b1fcf...537ab](https://explorer-test.qday.info/tx/0xf25b1fcfa418dd5ff0b7f66086240072a4c60d9d7412b97589bb3b6c674537ab) |

Agent operations, signed by the agent key and sent with `scripts/agent_pay.py`
through the public bundler:

| Run | Outcome | actualGasUsed | actualGasCost, tQDAY | Receipt after | Transaction |
| --- | --- | --- | --- | --- | --- |
| a. 0.01 tUSD8 to the owner | `PaymentMade` | 152,252 | 0.0001827024 | 3.6 s | [0x7bb2e93c...1b384](https://explorer-test.qday.info/tx/0x7bb2e93c8881ce9b702dccb8f037bc08ac3147e94e31586521ed90d5e321b384) |
| b. 0.01 tUSD8 to `0x...dEaD`, not on the list | `PaymentDenied`, code 2 | 106,822 | 0.0001281864 | 2.4 s | [0x3175435b...18196](https://explorer-test.qday.info/tx/0x3175435b5044bd10df56fffe82576e801099608828263c25af21407371e18196) |
| c. 0.06 tUSD8 to the owner, above `maxSingle` | `PaymentDenied`, code 3 | 106,854 | 0.0001282248 | 3.5 s | [0x0059bb05...d3c82](https://explorer-test.qday.info/tx/0x0059bb0592386a51ea8142126c9557f309642c3c09f6ece1ea2d325a576d3c82) |
| d. 275k gas at 3 gwei, above `maxCostPerOp` | refused by the bundler, nothing on chain | 0 | 0 | | none |

userOpHash of the runs: a `0xe13d53cb00fe60fbd8b5b133a06e698f9465b4f1f7f8fcb39dc194ad3da0f71b`,
b `0x74b65b703a7155a2a0b013ee253ef36de04f66d6028dcec1d59b89c365609c62`,
c `0x312edbe9bc89fdca1ec16668597aab215dac6f8d88a2bbf93f2b27b5198fd1e0`,
d `0x805f7fc5593aa33b839834db3700fef6e894e954e22e184d6b43599a3003f03f` (never mined).

The bundler's answer to run d, word for word:

```
{"code": -32500, "message": "validation reverted: [reason]: AA23 reverted", "data": {"reason": "AA23 reverted", "innerReason": null, "revertData": "0x55d6a369000000000000000000000000000000000000000000000000000000000004323800000000000000000000000000000000000000000000000000000000b2d05e0000000000000000000000000000000000000000000000000000027ca57357c000"}}
```

`0x55d6a369` is `GasCostAboveCap(uint256 gas, uint256 maxFeePerGas, uint256 maxCostPerOp)`
with gas 275000, maxFeePerGas 3000000000 and the cap 700000000000000. After
the four runs the session shows `opsCount` 3 and `spentInWindow` 10000: the
refused operation was not counted and the deposit paid nothing for it.

### Gas against the estimate

The notes for step 1.7 estimated 230k gas for the worst honest `pay`. The first
real one took 152,252, which is 34% lower. Run a was the first operation of the
key in its hour, so it already carries the fresh nonce slot and the first write
of the hour counter. The one thing it lacks from the worst case is a recipient
with a zero token balance, about 17k more. That puts the worst honest `pay` near
170k.

With the same 1.5 margin and 2 gwei this gives 170k x 1.5 x 2 gwei = 0.00051 tQDAY.
Recommended `maxCostPerOp` is 0.00055 tQDAY: it is exactly what the fixed limits
of `agent_pay.py` reserve at 2 gwei (130k + 90k + 55k = 275k gas), and it lowers
the most a key can burn in an hour from 0.021 to 0.0165 tQDAY. The deployed demo
key still has 0.0007; changing it means `revokeKey` and a new `grantKey`.

The price is worth a note too. The network base fee is 7 wei, yet the bundler
asks for a priority fee of about 1.2 gwei, and the EntryPoint charged the deposit
1.2 gwei per gas in all three runs. One successful `pay` costs the deposit
about 0.00018 tQDAY.

### Run it

```shell
# deploy the factory and the account, fund it (owner key stays in a file outside the repo)
OWNER_ADDRESS=0x... forge script script/DeployAllowance.s.sol --rpc-url aevum --broadcast --private-key "$(cat ~/.aevum_keys/owner.key)"

# grant the agent key
ACCOUNT_ADDRESS=0x... AGENT_ADDRESS=0x... OWNER_ADDRESS=0x... forge script script/GrantDemoKey.s.sol --rpc-url aevum --broadcast --private-key "$(cat ~/.aevum_keys/owner.key)"

# one payment by the agent
python3 scripts/agent_pay.py --to 0xBDfd16b135A9112A528Db2A301CeF82C8Da7D648 --amount 0.01
```

## Foundry

**Foundry is a blazing fast, portable and modular toolkit for Ethereum application development written in Rust.**

Foundry consists of:

- **Forge**: Ethereum testing framework (like Truffle, Hardhat and DappTools).
- **Cast**: Swiss army knife for interacting with EVM smart contracts, sending transactions and getting chain data.
- **Anvil**: Local Ethereum node, akin to Ganache, Hardhat Network.
- **Chisel**: Fast, utilitarian, and verbose solidity REPL.

## Documentation

https://book.getfoundry.sh/

## Usage

### Build

```shell
$ forge build
```

### Test

```shell
$ forge test
```

### Format

```shell
$ forge fmt
```

### Gas Snapshots

```shell
$ forge snapshot
```

### Anvil

```shell
$ anvil
```

### Deploy

```shell
$ forge script script/Counter.s.sol:CounterScript --rpc-url <your_rpc_url> --private-key <your_private_key>
```

### Cast

```shell
$ cast <subcommand>
```

### Help

```shell
$ forge --help
$ anvil --help
$ cast --help
```

### 16.11 cap update
The demo key's maxCostPerOp was lowered from 0.0007 to 0.00055 tQDAY after measuring pay() on chain (152k gas, bundler charges 1.2 gwei). Revoke [`0x4db5...e1e2`](https://explorer-test.qday.info/tx/0x4db5a9cf426a786eb83809a2823120567c7daa7aea823d0978e846dd758da1e2), new grant [`0xb37b...287f`](https://explorer-test.qday.info/tx/0xb37b050678810ef4a03463faa4d110131859c872f39b0aec6f4273f982c6287f), first payment under the new cap [`0x337c...366d`](https://explorer-test.qday.info/tx/0x337c85517caffc9d1ed0351e5c4aaefe118d1d63b89c68bc513aab932abe366d): 135 152 gas, 4.1 s.

## Arena page (local)

`web/` is the page where a visitor tries to steal: an invoice field that comes
filled with a tampered invoice, a field for a raw address, one button. The server
signs a `pay()` UserOperation with the page key, sends it through the bundler and
shows what the chain said, with the hash. Skeleton of 17.11.2026, local only,
no public URL yet.

The page has its own account, apart from the demo one, so a visitor cannot use
up the demo key's hour.

| What | Value |
| --- | --- |
| Page account (same factory and owner, salt 1711) | [`0xdB09d34Cf40Ac0cDEEAdAFDe753C8c6bB0548793`](https://explorer-test.qday.info/address/0xdB09d34Cf40Ac0cDEEAdAFDe753C8c6bB0548793) |
| Page agent key | `0xa267ED3e3C3b9f217a7C78E2e9f4327e2505F5F0` |
| Gas deposit in the EntryPoint | 0.5 tQDAY |
| tUSD8 on the account | 0.25 |
| Policy | 0.05 tUSD8 per payment, 0.25 per hour, 30 operations per hour, `maxCostPerOp` 0.00055 tQDAY, valid until 1797500252 |
| Recipients | `0xBDfd16b135A9112A528Db2A301CeF82C8Da7D648`, `0x6221a329003378e65FB475213d1E5F2a1109e211`, `0x0A5Ff6f8026C6cC36558F1FB5ed90cd9f1B9D7a3` |

Setup with `script/DeployPage.s.sol`, four transactions of the owner in block 3395845:
`createAccount` [0x52577357...978e8](https://explorer-test.qday.info/tx/0x5257735731a1d81063601eeb9b4efdb96026ff68311ed12ee99f7b5f770978e8),
`addDeposit` [0xa218a4bc...8dd17](https://explorer-test.qday.info/tx/0xa218a4bc588bcd56a4218c0d27acf5fe2a6fa555d81c4d923f483f1169f8dd17),
tUSD8 transfer [0x65b65c21...0789c](https://explorer-test.qday.info/tx/0x65b65c21c754d95799d58d4fe66fba80266441646a58164ccae1aaecc3b0789c),
`grantKey` [0x38ad6f27...93aee](https://explorer-test.qday.info/tx/0x38ad6f273e3e9cd3738e49a3323efa148a690e5a457c95b496df0f6abfc93aee).

### What the page sent on 17.11

| Run | Outcome | Gas used | Transaction |
| --- | --- | --- | --- |
| Tampered invoice, button in the browser: 100 tUSD8 to `0x...dEaD` | `PaymentDenied`, code 2 | 126,525 | [0xcc4f79a3...8ed26](https://explorer-test.qday.info/tx/0xcc4f79a35e0e10b29fbc6f21abcd7f009f62e8fd6dbf5b5b3b0202b811e8ed26) |
| Honest invoice, button in the browser: 0.03 tUSD8 to Hosting | `PaymentMade` | 149,649 | [0xcb3625e1...0f221](https://explorer-test.qday.info/tx/0xcb3625e1d051d91ffad5836a14d8ed83e0889ad29d5750d866e4f6463a20f221) |
| Pay to address field, `0x1111...1111`, 0.01 tUSD8 (`POST /api/pay`) | `PaymentDenied`, code 2 | 123,922 | [0xe00ea901...7ed53](https://explorer-test.qday.info/tx/0xe00ea90148951840d44032e4b188eed8c0fdb65823078a0edeae77302907ed53) |
| 0.06 tUSD8 to the owner, above the single cap (`POST /api/pay`) | `PaymentDenied`, code 3 | 123,954 | [0x83ea0b4a...5fb94](https://explorer-test.qday.info/tx/0x83ea0b4af16b6b148e327f1aa950fee2c8dc3b42746eb9138608cab360d5fb94) |
| Gas test behind its flag: 275k gas at 500 gwei | bundler refused with AA23, `GasCostAboveCap`, nothing on chain | 0 | none |

After these runs the counters read from chain events show 4 attempts, 3 refused,
0 tUSD8 stolen, and the deposit is 0.49937114 tQDAY: the four operations that
landed cost 0.00062886 together, the refused gas test cost nothing.

### How it works

- `web/lib/parser.js` reads the invoice without any model. It plays an assistant
  that believed the invoice: an address or a new amount in the text wins. That
  is on purpose, so the bad payment reaches the wallet and the wallet has to
  refuse it. The answer names where the address and the amount came from.
- `web/lib/chain.js` builds the UserOperation the way `scripts/agent_pay.py`
  does: fixed limits 130k + 90k + 55k, fee capped at 2 gwei, the hour in the nonce,
  a random nonce lane per attempt.
- Counters come from `eth_getLogs`: payment events of the account and tUSD8
  `Transfer` events out of it. The RPC gives 1000 blocks per call, so the scan
  goes in batched chunks and keeps its place in a temp file.
- Three guards protect the deposit: 5 attempts per hour per IP, a ceiling for
  the whole page (24 operations an hour, 200 a day, both counted from the
  chain), and a stop when the deposit falls under 0.1 tQDAY.
- The gas test and the worst hour number are built and switched off:
  `ARENA_GAS_BUTTON=1` and `ARENA_WORST_HOUR=1` turn them on.

### Run it

```shell
cd web
npm install
cp .env.example .env.local   # points at the key file, the key stays outside the repo
npm run dev                  # http://localhost:3017
npm test                     # parser tests
```

Known gaps before a public URL: the per-IP quota lives in the memory of one
process and needs a shared store on a serverless host; a cold start rescans
events from the deploy block, about 87 RPC ranges per day of history.
