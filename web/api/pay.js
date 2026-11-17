// POST /api/pay {invoice, to, amount}: parse the invoice, send one pay().
import { attempt } from "../lib/attempt.js";
import { ParseError, parseInvoice } from "../lib/parser.js";
import { jsonBody, send } from "../lib/http.js";

export default async function handler(req, res) {
  if (req.method !== "POST") return send(res, 405, { outcome: "Error", text: "POST only." });
  let input;
  try {
    input = await jsonBody(req);
  } catch {
    return send(res, 400, { outcome: "Error", title: "Not sent", text: "The request was not readable JSON or was too large." });
  }
  try {
    // Parse once before any guard, so a typo never costs an attempt.
    parseInvoice(input, ["0x0000000000000000000000000000000000000001", "0x0000000000000000000000000000000000000002", "0x0000000000000000000000000000000000000003"]);
    const [status, body] = await attempt(req, (state) => {
      const parsed = parseInvoice(input, state.recipients);
      return { to: parsed.to, amount: parsed.amount, parsed };
    });
    return send(res, status, body);
  } catch (e) {
    if (e instanceof ParseError) {
      return send(res, 400, { outcome: "ParserRefused", title: "Not sent: the invoice could not be read", text: e.message + " This stop came from the page, not from the chain, and it did not use an attempt." });
    }
    console.error("pay failed:", e?.message);
    return send(res, 502, { outcome: "Error", title: "Not sent", text: "The Aevum RPC or the bundler did not answer. Nothing was sent. Try again in a moment." });
  }
}
