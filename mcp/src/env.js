// Maps the variables of this server onto the ones web/lib/config.js reads.
// Must be imported before anything from web/lib: config.js takes the account
// address at import time. The key itself is only passed along, never printed.
const map = {
  ALLOWANCE_ACCOUNT: "PAGE_ACCOUNT",
  ALLOWANCE_AGENT_KEY: "PAGE_AGENT_KEY",
  ALLOWANCE_AGENT_KEY_FILE: "PAGE_AGENT_KEY_FILE",
  ALLOWANCE_RPC: "AEVUM_RPC",
  ALLOWANCE_BUNDLER: "AEVUM_BUNDLER",
};
for (const [ours, theirs] of Object.entries(map)) {
  if (process.env[ours]) process.env[theirs] = process.env[ours];
  else delete process.env[theirs];
}

/** What is missing to start, as a list of sentences. Empty when all is set. */
export function missingSettings(env = process.env) {
  const out = [];
  if (!/^0x[0-9a-fA-F]{40}$/.test(env.ALLOWANCE_ACCOUNT || "")) out.push("ALLOWANCE_ACCOUNT must be the address of the Allowance wallet (0x and 40 hex characters).");
  if (!env.ALLOWANCE_AGENT_KEY && !env.ALLOWANCE_AGENT_KEY_FILE) out.push("Set ALLOWANCE_AGENT_KEY_FILE to a file with the agent key, or ALLOWANCE_AGENT_KEY to the key itself.");
  return out;
}
