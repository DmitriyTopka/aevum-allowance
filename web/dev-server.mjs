// Local server: static files from public/ and the handlers from api/, the
// same layout a Vercel project has. Binds to localhost only.
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { existsSync, readFileSync } from "node:fs";
import { extname, join, normalize } from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL(".", import.meta.url));

// .env.local, KEY=value per line. Real environment variables win.
const envFile = join(root, ".env.local");
if (existsSync(envFile)) {
  for (const line of readFileSync(envFile, "utf8").split("\n")) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/);
    if (m && !line.trim().startsWith("#") && process.env[m[1]] === undefined) process.env[m[1]] = m[2];
  }
}

const types = { ".html": "text/html; charset=utf-8", ".js": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".png": "image/png", ".ico": "image/x-icon" };
const routes = {};
for (const name of ["pay", "state", "gas"]) routes[`/api/${name}`] = (await import(`./api/${name}.js`)).default;

const port = Number(process.env.PORT || 3017);
createServer(async (req, res) => {
  const path = new URL(req.url, "http://localhost").pathname;
  try {
    if (routes[path]) return await routes[path](req, res);
    const file = normalize(join(root, "public", path.endsWith("/") ? path + "index.html" : path));
    if (!file.startsWith(join(root, "public"))) throw new Error("outside public");
    const data = await readFile(file);
    res.writeHead(200, { "content-type": types[extname(file)] || "application/octet-stream" });
    res.end(data);
  } catch {
    res.writeHead(404, { "content-type": "text/plain" });
    res.end("Not found");
  }
}).listen(port, "127.0.0.1", () => console.log(`arena page on http://localhost:${port}`));
