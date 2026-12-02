#!/bin/sh
# Builds dist/allowance-mcp.mjs: the server, the shared web/lib code, viem, the
# MCP SDK and zod in one file. It needs only Node 20 to run, no install, which
# is what goes into the GitHub release. Needs bun (https://bun.sh) to build.
set -eu
cd "$(dirname "$0")/.."
bun build src/server.js --target=node --format=esm --minify --outfile dist/allowance-mcp.mjs
shasum -a 256 dist/allowance-mcp.mjs
