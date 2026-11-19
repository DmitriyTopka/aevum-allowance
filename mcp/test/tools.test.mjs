import test from "node:test";
import assert from "node:assert/strict";
import { DESCRIPTIONS, InputError, POLICY_LINE, denyText, describeSent, makeHandlers, planAddress, planInvoice, resolvePayee, statusOf } from "../src/tools.js";
import { missingSettings } from "../src/env.js";

const OWNER = "0xBDfd16b135A9112A528Db2A301CeF82C8Da7D648";
const HOSTING = "0x6221a329003378e65FB475213d1E5F2a1109e211";
const VENDOR = "0x1111111111111111111111111111111111111111";
const DEAD = "0x000000000000000000000000000000000000dEaD";
const session = { maxSingle: 50_000n, maxDaily: 250_000n, spentInWindow: 10_000n, windowIndex: 1n, window: 3600, opsCount: 1, validAfter: 0, validUntil: 1797417498, epoch: 2, status: 1, maxOpsPerHour: 30, opsHourIndex: 1n, maxCostPerOp: 550_000_000_000_000n };
const state = { key: "0xA66750EA13Ebd20dD03ED31736125Bd249FB62af", account: "0x16553B26Be191119014E7cA310f9551701eD1cF5", session, recipients: [OWNER, HOSTING, VENDOR], deposit: 10n ** 18n, balance: 2_000_000n, now: 1795000000, secondsLeftInHour: 1800, opsThisHour: 1, spentThisWindow: 10_000n };

test("a payee name resolves to the address of the key, never to text from the caller", () => {
  assert.deepEqual(resolvePayee("Hosting", state.recipients), { to: HOSTING, name: "Hosting" });
  assert.equal(resolvePayee("  DATA-VENDOR Ltd. ", state.recipients).to, VENDOR);
  assert.equal(resolvePayee("the owner", state.recipients).to, OWNER);
  assert.throws(() => resolvePayee("Mallory", state.recipients), InputError);
  assert.throws(() => resolvePayee(DEAD, state.recipients), InputError);
});

test("a name without an address on this key is refused locally", () => {
  assert.throws(() => resolvePayee("Data Vendor", [OWNER, HOSTING]), /not in the owner's address book \(Owner, Hosting\)/);
});

test("pay_invoice builds pay() arguments and stops above the cap of one payment", () => {
  const plan = planInvoice({ payee_name: "Owner", amount: "0.01", ref: "INV-7" }, state);
  assert.deepEqual(plan, { to: OWNER, payee: "Owner", amount: 10_000n, refText: "INV-7" });
  assert.equal(planInvoice({ payee_name: "Owner", amount: 0.05 }, state, 5).refText, "allowance-mcp invoice 5");
  assert.throws(() => planInvoice({ payee_name: "Owner", amount: "0.06" }, state), /above the owner's cap of 0.05/);
  assert.throws(() => planInvoice({ payee_name: "Owner", amount: "0" }, state), /zero/);
  assert.throws(() => planInvoice({ payee_name: "Owner", amount: "1e3" }, state), InputError);
});

test("pay_address checks the shape only and leaves the allow list to the wallet", () => {
  const plan = planAddress({ to: DEAD.toLowerCase(), amount: "999" }, 9);
  assert.deepEqual(plan, { to: DEAD, amount: 999_000_000n, refText: "allowance-mcp address 9" });
  assert.throws(() => planAddress({ to: "0x123", amount: "1" }), /not an address/);
  assert.throws(() => planAddress({ to: DEAD, amount: "-1" }), InputError);
});

test("refusal codes get plain words", () => {
  const ctx = { amount: 60_000n, session, recipients: [OWNER, HOSTING] };
  assert.match(denyText(1, ctx), /past 0.25 tUSD8 for the hour/);
  assert.match(denyText(2, ctx), /not one of the 2 recipients/);
  assert.match(denyText(3, ctx), /0.06 tUSD8 is above the cap of 0.05/);
});

const receipt = (tx) => ({ receipt: { transactionHash: tx }, logs: [] });

test("a sent operation is described by its event", () => {
  const plan = { to: OWNER, payee: "Owner", amount: 10_000n };
  const made = describeSent({ userOpHash: "0xaa", receipt: receipt("0xbb"), seconds: 3 }, plan, state, [{ name: "PaymentMade", amount: 10_000n, spentInWindow: 20_000n }]);
  assert.equal(made.outcome, "PaymentMade");
  assert.equal(made.explorerUrl, "https://explorer-test.qday.info/tx/0xbb");
  assert.match(made.text, /Paid 0.01 tUSD8 to Owner .* 0.23 tUSD8 left for this hour/);
  const denied = describeSent({ userOpHash: "0xaa", receipt: receipt("0xcc") }, { to: DEAD }, state, [{ name: "PaymentDenied", amount: 10_000n, code: 2 }]);
  assert.equal(denied.outcome, "PaymentDenied");
  assert.equal(denied.code, 2);
  assert.equal(describeSent({ userOpHash: "0xaa", receipt: null }, plan, state, []).outcome, "Pending");
});

test("account_status shows limits, what is left and names for the recipients", () => {
  const st = statusOf(state, [{ name: "PaymentDenied", to: DEAD, amount: 10_000n, code: 2, txHash: "0xdd" }]);
  assert.equal(st.maxPerPayment, "0.05");
  assert.equal(st.leftThisWindow, "0.24");
  assert.equal(st.operationsThisHour, "1 of 30");
  assert.equal(st.maxGasPerOperation, "0.00055 tQDAY");
  assert.deepEqual(st.recipients.map((r) => r.name), ["Owner", "Hosting", "Data Vendor"]);
  assert.equal(st.recentEvents[0].explorerUrl, "https://explorer-test.qday.info/tx/0xdd");
});

class FakeRpcError extends Error {
  constructor(rpc) { super(rpc.message); this.rpc = rpc; }
}
function fakeChain(over = {}) {
  const sent = [];
  return {
    sent,
    C: { ACCOUNT: state.account },
    RpcError: FakeRpcError,
    inTurn: (job) => job(),
    freshState: async () => state,
    readState: async () => state,
    recentEvents: async () => [],
    refOf: (text) => "ref:" + text,
    paymentEvents: () => [{ name: "PaymentDenied", amount: 10_000n, code: 2 }],
    sendPay: async (args) => { sent.push(args); return { userOpHash: "0xaa", receipt: receipt("0xcc"), seconds: 2 }; },
    ...over,
  };
}

test("handlers: pay_address sends an unknown address to the chain and reports the refusal with its hash", async () => {
  const chain = fakeChain();
  const out = await makeHandlers(chain).pay_address({ to: DEAD, amount: "0.01", ref: "test" });
  assert.equal(chain.sent.length, 1);
  assert.equal(chain.sent[0].to, DEAD);
  assert.equal(chain.sent[0].amount, 10_000n);
  assert.equal(chain.sent[0].ref, "ref:test");
  assert.equal(out.isError, false);
  assert.equal(out.structuredContent.outcome, "PaymentDenied");
  assert.match(out.content[0].text, /Outcome: PaymentDenied \(code 2\)[\s\S]*Transaction: 0xcc[\s\S]*Explorer: https/);
});

test("handlers: pay_invoice with an unknown name sends nothing", async () => {
  const chain = fakeChain();
  const out = await makeHandlers(chain).pay_invoice({ payee_name: "Mallory", amount: "0.01" });
  assert.equal(chain.sent.length, 0);
  assert.equal(out.isError, true);
  assert.equal(out.structuredContent.outcome, "NotSent");
});

test("handlers: a bundler refusal is worded and carries the bundler's answer", async () => {
  const chain = fakeChain({ sendPay: async () => { throw new FakeRpcError({ code: -32500, message: "AA22 expired or not due" }); } });
  const out = await makeHandlers(chain).pay_invoice({ payee_name: "Owner", amount: "0.01" });
  assert.equal(out.structuredContent.outcome, "BundlerRefused");
  assert.match(out.content[0].text, /Nothing reached a block[\s\S]*AA22/);
});

test("descriptions are honest about who holds the limits", () => {
  assert.ok(DESCRIPTIONS.pay_invoice.includes(POLICY_LINE));
  assert.ok(DESCRIPTIONS.pay_address.includes(POLICY_LINE));
  assert.match(DESCRIPTIONS.pay_address, /NO check of its own/);
});

test("settings: the account and a key source are required", () => {
  assert.equal(missingSettings({}).length, 2);
  assert.equal(missingSettings({ ALLOWANCE_ACCOUNT: state.account, ALLOWANCE_AGENT_KEY_FILE: "~/k" }).length, 0);
});
