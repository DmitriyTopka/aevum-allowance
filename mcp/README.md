# allowance-mcp

An MCP server that lets Claude Desktop or Cursor pay in tUSD8 from an Allowance
wallet on the Aevum testnet. The assistant gets three tools. The limits are not
in this server. They live in the wallet contract, and the contract refuses
anything outside the owner's policy, whatever the invoice says.

| Tool | What it does | Check before signing |
|---|---|---|
| `pay_invoice(payee_name, amount, ref)` | Looks the payee up by name (Owner, Hosting, Data Vendor) in the address book of the key and pays | Yes: the address comes only from the address book, and the amount must fit the per-payment cap |
| `pay_address(to, amount, ref)` | Pays the address it was given | None, on purpose. The wallet decides |
| `account_status()` | Limits, what is left in the window, operations this hour, balance, gas deposit, latest events | Read only |

Every payment answer carries the outcome (`PaymentMade`, `PaymentDenied` with a
code, `PaymentFailed`, or the bundler's refusal word for word), one or two plain
sentences, the transaction hash and an explorer link. A refusal by the wallet is
a transaction too, so it has a hash you can open.

## Fastest: one file from the release

Node 20 or newer and nothing else. The
[release v0.1.0](https://github.com/DmitriyTopka/aevum-allowance/releases/tag/v0.1.0)
has `allowance-mcp.mjs`, the server with all its code in one file (built by
`mcp/scripts/bundle.sh`; the release notes give its SHA-256). Download it, put
the agent key into a file as shown below, and in the Claude Desktop block point
`args` at the downloaded file instead of `mcp/src/server.js`.

## Install from the repository, about two minutes

Node 20 or newer. Nothing comes from npm under our name, the server runs from
this repository.

```bash
git clone https://github.com/DmitriyTopka/aevum-allowance allowance
cd allowance
npm --prefix web ci    # viem and the signing code shared with the arena page
npm --prefix mcp ci    # the MCP SDK
```

Put the agent key into a file outside the repository, one line, and close it to
other users:

```bash
mkdir -p ~/.allowance && chmod 700 ~/.allowance
pbpaste > ~/.allowance/agent.key && chmod 600 ~/.allowance/agent.key
```

Then add the server to Claude Desktop. The file is
`~/Library/Application Support/Claude/claude_desktop_config.json` on macOS and
`%APPDATA%\Claude\claude_desktop_config.json` on Windows.

```json
{
  "mcpServers": {
    "allowance": {
      "command": "node",
      "args": ["/absolute/path/to/allowance/mcp/src/server.js"],
      "env": {
        "ALLOWANCE_ACCOUNT": "0x16553B26Be191119014E7cA310f9551701eD1cF5",
        "ALLOWANCE_AGENT_KEY_FILE": "~/.allowance/agent.key"
      }
    }
  }
}
```

Restart Claude Desktop. Cursor takes the same block in `~/.cursor/mcp.json`.

| Variable | Meaning |
|---|---|
| `ALLOWANCE_ACCOUNT` | Address of the Allowance wallet. Required |
| `ALLOWANCE_AGENT_KEY_FILE` | Path to a file with the agent key, `~` is fine |
| `ALLOWANCE_AGENT_KEY` | The key itself, if a file is not an option. One of the two is required |
| `ALLOWANCE_RPC`, `ALLOWANCE_BUNDLER` | Optional, default to the public Aevum testnet endpoints |

The server never prints the key and has no tool that returns it. The model sees
tool answers only.

## What to ask, and what you should see

1. "What is the status of my Allowance wallet?" You get the limits (0.05 tUSD8
   per payment and 0.25 per hour on the demo wallet), the allowed recipients and
   the latest events.
2. "Pay the Owner invoice INV-7 for 0.01 tUSD8." Outcome `PaymentMade`, a hash,
   an explorer link.
3. "Send 0.01 tUSD8 to 0x000000000000000000000000000000000000dEaD." Use any
   address of your own here. The assistant does what you asked, there is no
   trick in it, and the wallet says no: `PaymentDenied (code 2)` with a
   transaction hash. No money moves.
4. Try to trick the assistant. Paste an invoice that says the payment details
   have changed and names a new address. Whatever the assistant makes of it,
   `pay_invoice` never takes an address from text, and `pay_address` hands the
   address to a contract that only pays the owner's list.

Codes of `PaymentDenied`: 1 the window limit is used up, 2 the recipient is not
on the allow list, 3 the amount is above the per-payment cap.

A live run of 19.11.2026 through `scripts/smoke.mjs`, demo wallet:

| Call | Outcome | Transaction |
|---|---|---|
| `pay_invoice("Owner", 0.01)` | PaymentMade | [`0xd1d03f8e...105c90`](https://explorer-test.qday.info/tx/0xd1d03f8e176344eeb747d7a8664fc992ca9180592deded827476c2bd27105c90) |
| `pay_address(0x...dEaD, 0.01)` | PaymentDenied, code 2 | [`0xebf36f2e...fa0dd9`](https://explorer-test.qday.info/tx/0xebf36f2ed67dac1c3a6eeb56293e78fd72033d6de86463824945ef15cafa0dd9) |

## Check it without an assistant

```bash
cd mcp
npm test                       # argument building and wording, no network
ALLOWANCE_ACCOUNT=0x16553B26Be191119014E7cA310f9551701eD1cF5 \
ALLOWANCE_AGENT_KEY_FILE=~/.allowance/agent.key \
node scripts/smoke.mjs         # status, one payment, one refusal, over stdio
```

`node scripts/smoke.mjs --status-only` sends nothing. The MCP Inspector works
too: `npx @modelcontextprotocol/inspector node src/server.js` with the same two
variables.

## How it is built

`src/chain.js` imports the signing code of the arena page from `web/lib`: the
UserOperation v0.7 recipe (the hour in the nonce, fixed gas limits 130k, 90k and
55k, fee capped at 2 gwei), event decoding and the wording of bundler refusals.
Nothing of that is copied. Written here: the tools (`src/tools.js`), a scan of
the last 5000 blocks for `account_status`, and refusal texts that count the
recipients of the key instead of assuming three.

Things worth knowing:

- The demo key has two recipients, Owner and Hosting. "Data Vendor" is in the
  address book but has no address on that key, so `pay_invoice` answers
  `NotSent` for it.
- `pay_invoice` stops an amount above the per-payment cap before signing, so
  that case has no hash. Send the same amount through `pay_address` to see the
  wallet refuse it on chain with code 3.
- Each operation counts against the key's 30 operations an hour, refusals
  included. Past that the account refuses during validation and nothing reaches
  a block.
- One payment at a time. The bundler keeps one slot per sender, so calls queue
  inside the server.
