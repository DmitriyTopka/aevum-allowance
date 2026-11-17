// POST /api/gas {gwei}: try to burn the owner's gas deposit with an
// overpriced operation. Off until ARENA_GAS_BUTTON=1.
import * as C from "../lib/config.js";
import { attempt } from "../lib/attempt.js";
import { jsonBody, send } from "../lib/http.js";

export default async function handler(req, res) {
  if (!C.FLAGS.gasButton) return send(res, 404, { outcome: "Error", text: "Not found." });
  if (req.method !== "POST") return send(res, 405, { outcome: "Error", text: "POST only." });
  let gwei;
  try {
    gwei = Number((await jsonBody(req)).gwei);
  } catch {
    gwei = NaN;
  }
  if (!Number.isFinite(gwei) || gwei < 3 || gwei > 1_000_000) {
    return send(res, 400, { outcome: "ParserRefused", title: "Not sent", text: "Pick a gas price between 3 and 1000000 gwei. Up to 2 gwei is what an honest operation pays." });
  }
  try {
    const [status, body] = await attempt(req, (state) => ({
      // A payment the policy would allow: the only thing wrong is the price of gas.
      to: state.recipients[0],
      amount: 10_000n,
      feeOverride: BigInt(Math.round(gwei)) * 10n ** 9n,
    }));
    return send(res, status, body);
  } catch (e) {
    console.error("gas failed:", e?.message);
    return send(res, 502, { outcome: "Error", title: "Not sent", text: "The Aevum RPC or the bundler did not answer. Nothing was sent." });
  }
}
