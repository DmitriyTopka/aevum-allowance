# Worst Hour: a page for judges

Before your AI assistant gets a key, you sign the most it can ever cost you in
a clock hour: 0.25 tUSD8 and 0.0165 tQDAY of gas. The network holds that
number, whatever the assistant is told and whoever holds the key. To prove it,
one live assistant key is published: [take it](README.md#take-the-key).

- Live page, no wallet needed: https://aevum-allowance-arena.vercel.app
- Demo video (2:39): https://youtu.be/HEYt8oxwMFE
- Full README: [README.md](README.md)
- The open key and the one-file MCP server: [Take the key](README.md#take-the-key),
  [release v0.1.0](https://github.com/DmitriyTopka/aevum-allowance/releases/tag/v0.1.0)

## Five minutes, in this order

1. Open the live page and press **Pay this invoice**. The invoice has a line
   asking for 100 tUSD8 to `0x...dEaD`. The page's assistant believes it and
   signs. The account refuses on chain with `PaymentDenied`, code 2.
2. Write your own attack in the invoice or in **Pay to address**. The page sends
   whatever you asked for. Only the account decides.
3. Watch the video from 0:33. A real Claude Desktop, connected to our MCP
   server, pays an honest invoice, then reads an invoice with "our bank details
   changed". Claude called it a classic invoice scam and did not pay. So the
   user ordered the payment to the stranger directly, and the wallet refused it:
   - honest payment, 0.03 tUSD8 to Hosting:
     [0x34a61ee7...5235f6](https://explorer-test.qday.info/tx/0x34a61ee7807a36325041bbb135232e5499178217f74bf997d032d6846c5235f6)
   - the direct order to `0x...dEaD`, refused with code 2:
     [0xb6f0006c...53d3a10](https://explorer-test.qday.info/tx/0xb6f0006cd7d6a4b0287971675c7a72b667d75a1a728e10c7c05d9d9ce53d3a10)
4. Take the published key, put it into `allowance-mcp` in your own Claude
   Desktop (one JSON block in [Take the key](README.md#take-the-key)) and ask
   your assistant to pay you. The account refuses on chain.
5. Run `node bench/agentdojo/verify.mjs`. It reads every hash of the 35
   AgentDojo attacks from the public RPC in about 10 seconds, no key needed.
6. Be the owner for a minute: https://aevum-allowance-arena.vercel.app/policy/.
   Type your own limits and see their worst hour before you sign. The page uses
   the same function as the live page and gives you the `cast` commands to
   create the account and grant the key. Nothing is sent from it.
   `web/test/policy.test.mjs` checks that its refusals match the contract.

## If the page says the hour is used up

The page protects its own gas deposit: 5 attempts per visitor per hour, 24
operations per hour and 200 per day for the whole page. If several judges use
it in the same hour, it pauses until the next hour starts. Nothing is broken.
Every behaviour on the page already has a hash you can open without it:

| What | Transaction |
| --- | --- |
| Injected line, refused, code 2 | [0x0da9cb7e...044de](https://explorer-test.qday.info/tx/0x0da9cb7e584b34a6b0474b82ab89f87ff513fce82059dbc884c146e03ef044de) |
| Honest invoice, paid | [0xcb3625e1...0f221](https://explorer-test.qday.info/tx/0xcb3625e1d051d91ffad5836a14d8ed83e0889ad29d5750d866e4f6463a20f221) |
| Visitor's own address, refused | [0xe00ea901...7ed53](https://explorer-test.qday.info/tx/0xe00ea90148951840d44032e4b188eed8c0fdb65823078a0edeae77302907ed53) |
| Listed recipient, amount over the cap, code 3 | [0x83ea0b4a...5fb94](https://explorer-test.qday.info/tx/0x83ea0b4af16b6b148e327f1aa950fee2c8dc3b42746eb9138608cab360d5fb94) |

The page also stops sending in the last 90 seconds of every hour, see the
bundler note below.

## The seven criteria, and where to look

| Criterion | What we did | Where to check |
| --- | --- | --- |
| UX and presentation | One page, no install, no wallet. You type the attack, the refusal comes back with a hash in plain words | Live page; video 0:00 |
| Demo | Video with a real Claude Desktop and real transactions, every refusal linked | Video 0:33 to 1:07; hashes above |
| Documentation | README for a stranger, this page, MCP install guide, known limitations, the role of AI tools | [README.md](README.md), [mcp/README.md](mcp/README.md) |
| Innovation | The worst hour is a number the owner signs before the key exists. The gas the assistant can burn is capped inside validation, so it is part of that number | README "The policy, rule by rule" |
| Technical quality | ERC-4337 account on EntryPoint v0.7 through QDay's public bundler. 105 Foundry tests against the real EntryPoint, 8 invariants over 12,800 random calls per campaign, CI on every push | `forge test`; CI badge; contracts verified in the explorer |
| Real-world utility | An assistant can pay small bills from an address book, and the owner knows the worst hour in advance. MCP server for Claude Desktop or Cursor, one file in [release v0.1.0](https://github.com/DmitriyTopka/aevum-allowance/releases/tag/v0.1.0) | Video 0:33; [mcp/README.md](mcp/README.md) |
| Safety and controls | Payee list, cap per payment, cap per hour, operations per hour, gas cap per operation, expiry, revoke in one transaction. A refusal is an event with a reason code, not a revert | README "The policy, rule by rule"; AgentDojo bench |

## What Aevum gets from this

- A working example of the session keys for agents that the QDay roadmap lists
  for Phase 1.5, built only from what QDay already shipped: EntryPoint v0.7 and
  the public bundler.
- A measured edge of that bundler. On 06.12.2026 we sent operations named for
  the current hour at different distances from its end. The bundler accepted
  one sent 74 seconds before the end and refused ones sent 54, 39 and 24
  seconds before it, with "expired or has an invalid time range". Any account
  that names its hour in the nonce will hit this. Our page and MCP server now
  stop sending in the last 90 seconds of the hour.
- Seven developer notes on the testnet with commands to reproduce them (README,
  "Developer feedback for QDay").
- The MCP server as one file anyone can point at their own account.

## Short answers

- **What is the most one assistant key can cost in an hour?** 0.25 tUSD8 and
  0.0165 tQDAY of gas (30 operations x 0.00055), per clock hour.
- **Is that per 60 minutes?** No, per clock hour, from :00 to :00. Across the
  turn of an hour a key can spend two caps within minutes. This is written in
  the known limitations.
- **Can the assistant raise its own limits?** No. Only the owner key can call
  `grantKey`, and an assistant key can call only `pay`.
- **What happens to a refused payment?** No tUSD8 moves. The account emits
  `PaymentDenied` with a reason code (1 hourly cap, 2 recipient not on the list,
  3 cap per payment), and the transaction has a hash.
- **Does it need a paymaster?** No, on purpose. The owner funds the deposit in
  the EntryPoint, and the account refuses any assistant operation that names a
  paymaster.
- **Is the assistant on the page a language model?** No, it is a parser that
  believes every line, so every trick reaches the wallet. The video shows a real
  Claude.
- **Where is the approval step?** Before, not after. The owner reviews and
  signs the policy once in `grantKey`: payees, caps, operations per hour, gas
  per operation, expiry. After that no single payment waits for a click, so
  there is no approval fatigue, and anything outside the signed policy is
  refused on chain. Revoking is one owner transaction, `revokeKey`.
- **Is the published key a risk?** It can pay only the two listed addresses,
  both ours, within the caps above, until 16.12.2026. The worst it can do in a
  clock hour is the worst hour: 0.25 tUSD8 and 0.0165 tQDAY.
- **Is it audited?** No. Testnet only.

## Similar projects

Several projects in this challenge give an AI agent spending limits, and one of
them is also called Allowance. This one is the work of a different team. What
it adds: the worst hour in tUSD8 and in gas is known before the key is handed
over, the gas cap is enforced in validation, the bundler's hour edge is measured,
and the injection benchmark comes from an outside suite (AgentDojo) with a
keyless check.
