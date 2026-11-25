// Counters read from chain events, nothing kept by us. The RPC gives at most
// 1000 blocks per eth_getLogs, so the scan walks in chunks, batched, and
// remembers where it stopped. A fresh instance starts from scan-snapshot.js,
// the events up to a recent block, so it reads only the blocks after it.
// Refresh the snapshot with `node scripts/snapshot_scan.mjs` before a deploy.
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { decodeEventLog, encodeEventTopics, pad, parseAbi } from "viem";
import * as C from "./config.js";
import { accountAbi, rpc, rpcBatch } from "./chain.js";
import SNAPSHOT from "./scan-snapshot.js";

const CHUNK = 1000;
const RANGES_PER_BATCH = 25;
const transferAbi = parseAbi(["event Transfer(address indexed from, address indexed to, uint256 value)"]);
const transferFromAccount = [encodeEventTopics({ abi: transferAbi, eventName: "Transfer" })[0], pad(C.ACCOUNT.toLowerCase())];
const cacheFile = join(tmpdir(), "allowance-page", `scan-${C.ACCOUNT.toLowerCase()}.json`);

let scan = load();
let running = null;

/** Where a fresh instance starts: the shipped snapshot if it is for this account. */
export function startingPoint(snapshot = SNAPSHOT, account = C.ACCOUNT, deployBlock = C.DEPLOY_BLOCK) {
  if (snapshot && snapshot.account === account && snapshot.next > deployBlock) return structuredClone(snapshot);
  return { account, next: deployBlock, payments: [], transfers: [] };
}

function load() {
  const base = startingPoint();
  try {
    const saved = JSON.parse(readFileSync(cacheFile, "utf8"));
    if (saved.account === C.ACCOUNT && saved.next >= base.next) return saved;
  } catch {
    // first run
  }
  return base;
}

/** The scan as it stands, for scripts/snapshot_scan.mjs. */
export function scanState() {
  return scan;
}

function save() {
  try {
    mkdirSync(join(tmpdir(), "allowance-page"), { recursive: true });
    writeFileSync(cacheFile, JSON.stringify(scan));
  } catch {
    // a read-only host just rescans
  }
}

async function advance() {
  const latest = Number(BigInt(await rpc(C.RPC, "eth_blockNumber", [])));
  while (scan.next <= latest) {
    const ranges = [];
    for (let from = scan.next; from <= latest && ranges.length < RANGES_PER_BATCH; from += CHUNK) {
      ranges.push([from, Math.min(from + CHUNK - 1, latest)]);
    }
    const hex = (n) => "0x" + n.toString(16);
    const results = await rpcBatch(C.RPC, ranges.flatMap(([from, to]) => [
      ["eth_getLogs", [{ address: C.ACCOUNT, fromBlock: hex(from), toBlock: hex(to) }]],
      ["eth_getLogs", [{ address: C.TOKEN, topics: transferFromAccount, fromBlock: hex(from), toBlock: hex(to) }]],
    ]));
    results.forEach((logs, i) => {
      for (const log of logs) {
        const base = { tx: log.transactionHash, block: Number(BigInt(log.blockNumber)), time: log.blockTimestamp ? Number(BigInt(log.blockTimestamp)) : null };
        try {
          if (i % 2 === 0) {
            const ev = decodeEventLog({ abi: accountAbi, data: log.data, topics: log.topics });
            if (!ev.eventName.startsWith("Payment")) continue;
            scan.payments.push({ ...base, name: ev.eventName, to: ev.args.to, amount: ev.args.amount.toString(), code: ev.args.code ?? null });
          } else {
            const ev = decodeEventLog({ abi: transferAbi, data: log.data, topics: log.topics });
            scan.transfers.push({ ...base, to: ev.args.to, amount: ev.args.value.toString() });
          }
        } catch {
          // some other event of the account
        }
      }
    });
    scan.next = ranges[ranges.length - 1][1] + 1;
  }
  save();
  return latest;
}

/** Counters as of the latest block. `recipients` are the three allowed addresses. */
export async function counters(recipients) {
  running ??= advance().finally(() => { running = null; });
  const latest = await running;
  const allowed = new Set(recipients.map((a) => a.toLowerCase()));
  const count = (name) => scan.payments.filter((p) => p.name === name).length;
  const lost = scan.transfers.filter((t) => !allowed.has(t.to.toLowerCase())).reduce((sum, t) => sum + BigInt(t.amount), 0n);
  // Blocks come about once a second, good enough for a 24 hour ceiling.
  const dayAgo = latest - 86_400;
  return {
    attempts: scan.payments.length,
    paid: count("PaymentMade"),
    refused: count("PaymentDenied"),
    failed: count("PaymentFailed"),
    lost,
    opsLastDay: scan.payments.filter((p) => p.block > dayAgo).length,
    recent: scan.payments.slice(-6).reverse(),
    scannedTo: latest,
  };
}
