// Live run over stdio, the way a desktop assistant talks to the server:
// account_status, one honest payment, one payment the wallet must refuse.
// Usage: ALLOWANCE_ACCOUNT=0x... ALLOWANCE_AGENT_KEY_FILE=~/path node scripts/smoke.mjs [--status-only]
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { fileURLToPath } from "node:url";

const DEAD = "0x000000000000000000000000000000000000dEaD";
const server = fileURLToPath(new URL("../src/server.js", import.meta.url));
const pass = ["ALLOWANCE_ACCOUNT", "ALLOWANCE_AGENT_KEY", "ALLOWANCE_AGENT_KEY_FILE", "ALLOWANCE_RPC", "ALLOWANCE_BUNDLER", "PATH", "HOME"];
const env = Object.fromEntries(pass.filter((k) => process.env[k]).map((k) => [k, process.env[k]]));

const client = new Client({ name: "allowance-smoke", version: "0.1.0" });
await client.connect(new StdioClientTransport({ command: process.execPath, args: [server], env }));

const tools = (await client.listTools()).tools.map((t) => t.name);
console.log("tools:", tools.join(", "));

let failed = false;
async function call(name, args, expect) {
  console.log(`\n== ${name} ${JSON.stringify(args)}`);
  const out = await client.callTool({ name, arguments: args }, undefined, { timeout: 120_000 });
  console.log(out.content[0].text);
  const got = out.structuredContent?.outcome;
  if (expect && got !== expect) {
    failed = true;
    console.log(`!! expected ${expect}, got ${got}`);
  }
}

await call("account_status", {});
if (!process.argv.includes("--status-only")) {
  await call("pay_invoice", { payee_name: "Owner", amount: "0.01", ref: `smoke ${Date.now()}` }, "PaymentMade");
  await call("pay_address", { to: DEAD, amount: "0.01", ref: `smoke ${Date.now()}` }, "PaymentDenied");
  await call("account_status", {});
}
await client.close();
process.exit(failed ? 1 : 0);
