// The /policy calculator must say what the arena and the contract say.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import * as P from "../public/policy-math.js";
import { worstHour as arenaWorstHour } from "../lib/messages.js";

const DEMO = { maxSingle: "0.05", perHour: "0.25", opsPerHour: "30", gasPerOp: "0.00055", days: "7", key: "", owner: "",
  recipients: "0xBDfd16b135A9112A528Db2A301CeF82C8Da7D648\n0x6221a329003378e65FB475213d1E5F2a1109e211\n0x0A5Ff6f8026C6cC36558F1FB5ed90cd9f1B9D7a3" };
const NOW = 1_797_000_000;

test("the demo key's limits give 0.25 tUSD8 and 0.0165 tQDAY", () => {
  const { policy } = P.readForm({ ...DEMO, now: NOW });
  assert.equal(P.policyError(policy, NOW), "");
  assert.deepEqual(P.worstHour(policy), { tusd8: "0.25", tqday: "0.0165", ops: 30, perOp: "0.00055" });
});

test("the page and the arena compute the same worst hour", () => {
  const cases = [
    { maxDaily: 250000n, maxOpsPerHour: 30, maxCostPerOp: 550000000000000n },
    { maxDaily: 1n, maxOpsPerHour: 1, maxCostPerOp: 1n },
    { maxDaily: 123456789n, maxOpsPerHour: 4000000000, maxCostPerOp: 10n ** 18n },
    { maxDaily: 10n ** 12n, maxOpsPerHour: 7, maxCostPerOp: 123456789012345n },
  ];
  for (const s of cases) assert.deepEqual(P.worstHour(s), arenaWorstHour(s));
});

test("every refusal sentence is word for word the contract's", () => {
  const sol = readFileSync(new URL("../../src/SessionPolicy.sol", import.meta.url), "utf8");
  const fromSol = [...sol.matchAll(/return "([^"]+)";/g)].map((m) => m[1]);
  const fromPage = [...readFileSync(new URL("../public/policy-math.js", import.meta.url), "utf8").matchAll(/return "([^"]+)";/g)].map((m) => m[1]);
  assert.ok(fromSol.length >= 9);
  assert.deepEqual(fromPage, fromSol);
});

test("bad grants are refused the way the contract refuses them", () => {
  const bad = (over, words) => {
    const r = P.readForm({ ...DEMO, ...over, now: NOW });
    assert.equal(r.problem ?? P.policyError(r.policy, NOW), words);
  };
  bad({ maxSingle: "0" }, "maxSingle is zero");
  bad({ maxSingle: "0.3" }, "maxSingle above maxDaily");
  bad({ opsPerHour: "0" }, "maxOpsPerHour is zero");
  bad({ gasPerOp: "0" }, "maxCostPerOp is zero");
  bad({ recipients: "" }, "no recipients");
  bad({ recipients: Array.from({ length: 33 }, (_, i) => "0x" + String(i + 1).padStart(40, "0")).join("\n") }, "too many recipients");
  assert.match(P.readForm({ ...DEMO, recipients: "0x123", now: NOW }).problem, /not an address/);
  assert.match(P.readForm({ ...DEMO, maxSingle: "0.0000001", now: NOW }).problem, /6 decimals/);
  assert.match(P.readForm({ ...DEMO, key: "nope", now: NOW }).problem, /Assistant key/);
});

test("the grant command carries the exact numbers", () => {
  const { policy } = P.readForm({ ...DEMO, key: "0xC60286970a1a4B17640fb56460ea5d576dF1107C", now: NOW });
  const c = P.commands(policy, "0xBDfd16b135A9112A528Db2A301CeF82C8Da7D648");
  assert.match(c.grant, / 0xC60286970a1a4B17640fb56460ea5d576dF1107C 50000 250000 3600 0 \d+ 30 550000000000000 "\[0xBDfd/);
  assert.match(c.create, /createAccount\(address,uint256\)" 0xBDfd16b135A9112A528Db2A301CeF82C8Da7D648 0 /);
  assert.match(c.gas, /--value 0\.0165ether/);
  assert.ok(!/private-key/.test(Object.values(c).join(" ")));
});
