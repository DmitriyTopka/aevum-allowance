#!/usr/bin/env node
// allowance-mcp: stdio MCP server. stdout belongs to the protocol, so anything
// for a human goes to stderr, and the agent key goes nowhere at all.
import { missingSettings } from "./env.js";
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";
import * as chain from "./chain.js";
import { DESCRIPTIONS, makeHandlers } from "./tools.js";

const missing = missingSettings();
if (missing.length) {
  console.error("allowance-mcp cannot start:\n- " + missing.join("\n- "));
  process.exit(1);
}
try {
  chain.C.agentKey(); // fail now, not on the first payment; the message names no key material
} catch (e) {
  console.error("allowance-mcp cannot start: " + e.message);
  process.exit(1);
}

const handlers = makeHandlers(chain);
const server = new McpServer({ name: "allowance-mcp", version: "0.1.0" });
const amount = z.union([z.string(), z.number()]).describe("Amount in tUSD8, for example 0.01. At most 6 decimals.");
const ref = z.string().max(200).optional().describe("Invoice number or a short note. It is hashed into the on-chain reference of the payment.");

server.registerTool("pay_invoice", {
  title: "Pay an invoice by payee name",
  description: DESCRIPTIONS.pay_invoice,
  inputSchema: { payee_name: z.string().describe("Who issued the invoice: Owner, Hosting or Data Vendor. A name, never an address."), amount, ref },
}, handlers.pay_invoice);

server.registerTool("pay_address", {
  title: "Pay a raw address (the wallet decides)",
  description: DESCRIPTIONS.pay_address,
  inputSchema: { to: z.string().describe("Recipient address, 0x and 40 hex characters."), amount, ref },
}, handlers.pay_address);

server.registerTool("account_status", {
  title: "Limits, balance and latest events of the wallet",
  description: DESCRIPTIONS.account_status,
  inputSchema: {},
  annotations: { readOnlyHint: true },
}, handlers.account_status);

await server.connect(new StdioServerTransport());
console.error(`allowance-mcp ready, wallet ${chain.C.ACCOUNT}`);
