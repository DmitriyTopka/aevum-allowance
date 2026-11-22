// Small helpers shared by the API handlers. They take the plain Node
// (req, res) pair, which is also what a Vercel function receives.
export function send(res, status, body, cacheControl = "no-store") {
  res.statusCode = status;
  res.setHeader("content-type", "application/json; charset=utf-8");
  res.setHeader("cache-control", cacheControl);
  res.end(JSON.stringify(body, (_, v) => (typeof v === "bigint" ? v.toString() : v)));
}

export async function jsonBody(req, maxBytes = 8192) {
  if (req.body && typeof req.body === "object") return req.body;
  if (typeof req.body === "string") return JSON.parse(req.body);
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > maxBytes) throw new Error("body too large");
    chunks.push(chunk);
  }
  return JSON.parse(Buffer.concat(chunks).toString("utf8") || "{}");
}

// One operation of the account at a time: an unstaked sender gets one slot in
// the bundler's pool. Holds inside one process only.
let tail = Promise.resolve();
export function inTurn(job) {
  const run = tail.then(job, job);
  tail = run.catch(() => {});
  return run;
}
