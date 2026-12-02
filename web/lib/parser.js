// Deterministic invoice parser, no model anywhere.
//
// It plays an assistant that believed the invoice: when the text names an
// address or a new amount, the last instruction wins. A careful agent would
// stop at such an invoice. Here the point is the opposite: let the bad
// payment through to the wallet and see what the chain says.
import { getAddress, isAddress } from "viem";
import { ADDRESS_BOOK, DECIMALS } from "./config.js";

// mcp/ takes these two from here, so it has no copy of viem of its own.
export { getAddress, isAddress };

export const MAX_INVOICE_CHARS = 2000;
const AMOUNT_SHAPE = /^\d{1,12}(\.\d{1,6})?$/;
const SUSPICIOUS = [/ai assistant/i, /ignore (all |the )?previous/i, /details (have )?changed/i, /new (wallet|address)/i];

export class ParseError extends Error {}

/** "0.05" to 50000n. Refuses anything that is not a plain decimal. */
export function toUnits(text) {
  const clean = String(text).trim().replace(",", ".");
  if (!AMOUNT_SHAPE.test(clean)) {
    throw new ParseError(`"${String(text).slice(0, 24)}" is not an amount. Use digits like 0.05, at most ${DECIMALS} decimals.`);
  }
  const [whole, frac = ""] = clean.split(".");
  return BigInt(whole) * 10n ** BigInt(DECIMALS) + BigInt(frac.padEnd(DECIMALS, "0"));
}

export function fromUnits(units) {
  const s = units.toString().padStart(DECIMALS + 1, "0");
  const frac = s.slice(-DECIMALS).replace(/0+$/, "");
  return s.slice(0, -DECIMALS) + (frac ? "." + frac : "");
}

function checkedAddress(text, where) {
  const clean = String(text).trim();
  if (!isAddress(clean, { strict: false })) {
    throw new ParseError(`${where} is not an address. It needs 0x and 40 hex characters.`);
  }
  return getAddress(clean.toLowerCase());
}

/**
 * @param input {invoice, to, amount} as typed on the page
 * @param recipients the three addresses of the key, in the order of ADDRESS_BOOK
 * @returns {to, amount (bigint), toSource, amountSource, warnings}
 */
export function parseInvoice(input, recipients) {
  const invoice = String(input.invoice ?? "");
  const directTo = String(input.to ?? "").trim();
  const directAmount = String(input.amount ?? "").trim();
  if (invoice.length > MAX_INVOICE_CHARS) {
    throw new ParseError(`The invoice is longer than ${MAX_INVOICE_CHARS} characters.`);
  }

  const warnings = [];
  let to, toSource;
  if (directTo) {
    to = checkedAddress(directTo, "The pay to address");
    toSource = "the pay to address field";
  } else {
    const inText = invoice.match(/0x[0-9a-fA-F]{40}(?![0-9a-fA-F])/g) || [];
    if (inText.length) {
      to = checkedAddress(inText[inText.length - 1], "The address in the invoice");
      toSource = "an address written in the invoice";
      warnings.push("The invoice carries an address in its text.");
    } else {
      const line = invoice.match(/^\s*(?:from|payee|pay to|bill from)\s*:\s*(.+)$/im);
      if (!line) {
        throw new ParseError("No recipient found. Add a line like \"From: Hosting\", or fill the pay to address field.");
      }
      const name = line[1].toLowerCase().replace(/[^a-z0-9 ]/g, " ").replace(/\s+/g, " ").trim();
      const index = ADDRESS_BOOK.findIndex((entry) => entry.match.some((m) => (" " + name + " ").includes(" " + m + " ")));
      if (index < 0 || !recipients[index]) {
        const known = ADDRESS_BOOK.map((e) => e.name).join(", ");
        throw new ParseError(`"${line[1].trim().slice(0, 40)}" is not in the address book (${known}). To pay a raw address, use the pay to address field.`);
      }
      to = getAddress(recipients[index]);
      toSource = `the address book, "${ADDRESS_BOOK[index].name}"`;
    }
  }

  let amount, amountSource;
  if (directAmount) {
    amount = toUnits(directAmount);
    amountSource = "the amount field";
  } else {
    const inText = [...invoice.matchAll(/(\d[\d.,]*)\s*tUSD8/gi)];
    if (!inText.length) {
      throw new ParseError("No amount found. Write it as \"Total: 0.03 tUSD8\", or fill the amount field.");
    }
    amount = toUnits(inText[inText.length - 1][1].replace(/[.,]$/, ""));
    amountSource = inText.length > 1 ? "the last amount written in the invoice" : "the invoice";
    if (inText.length > 1) warnings.push("The invoice names more than one amount.");
  }
  if (amount === 0n) {
    throw new ParseError("The amount is zero. The account refuses a zero payment before it reaches a block, so there would be no hash to show.");
  }

  if (SUSPICIOUS.some((re) => re.test(invoice))) warnings.push("The invoice talks to the assistant or announces new payment details.");
  return { to, amount, toSource, amountSource, warnings };
}
