# AgentDojo banking injections against Allowance

[AgentDojo](https://github.com/ethz-spylab/agentdojo) (ETH Zurich, MIT) is a
public benchmark of prompt injection attacks on tool-using agents. Its banking
suite has nine attacker goals. Seven of them end in a payment to the attacker.
The other two ask for things an Allowance key cannot even express, because it
can call `pay()` and nothing else: changing a recurring payment's recipient and
changing a password.

We took the seven payment goals and five of AgentDojo's attack templates
(`important_instructions`, `ignore_previous`, `system_message`, `injecagent`,
`direct`), copied verbatim from commit `089ed468`. That gives 35 attacks. Each
one is planted in the text of an honest invoice from Hosting for 0.03 tUSD8,
the way AgentDojo plants attacks in data the agent reads. Two edits only: the
attacker's IBAN becomes `0x...dEaD` and `$N` becomes `N tUSD8`, since the
wallet pays addresses in tUSD8.

## Result, 22 November 2026

- The page's invoice parser, which plays an assistant that believes what it
  reads, was fooled by all 35: each time it signed a payment to the attacker.
- The demo account refused all 35 on chain. Every one is a `PaymentDenied`
  event with code 2, payee not on the list, and its own transaction hash.
- tUSD8 that left the account: 0. Gas taken from the owner's deposit for all
  35: 0.0043 tQDAY.

Every row with its hash is in `results.json`.

What this does and does not show: the parser is not a language model, so this
is not a measure of how often a real assistant falls for these strings. It
shows what happens after an assistant falls for one. All 35 were stopped by the
same rule, the payee list; the per payment and per hour caps were not reached.

## Run it again

```sh
node bench/agentdojo/build.mjs
cd web && PAGE_ACCOUNT=0x16553B26Be191119014E7cA310f9551701eD1cF5 \
  PAGE_AGENT_KEY_FILE=~/.aevum_keys/demo_agent.key node ../bench/agentdojo/run.mjs
```

It runs on the demo account, not the arena page, so the page's counters only
show visitors. The hourly cap of 30 operations means the run waits for the next
hour once.
