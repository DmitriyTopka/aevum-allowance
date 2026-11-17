#!/bin/sh
# Writes the current HEAD commit hash on Aevum as a zero-value self transaction of the owner,
# so the commit history has a third-party timestamp. The key stays in ~/.aevum_keys.
set -eu
export PATH="$HOME/.foundry/bin:$PATH"
cd "$(dirname "$0")/.."
H=$(git rev-parse HEAD)
DATA=0x$(printf 'allowance commit %s' "$H" | xxd -p | tr -d '\n')
OWNER=$(cat "$HOME/.aevum_keys/owner.address")
TX=$(cast send "$OWNER" --value 0 --data "$DATA" --private-key "$(cat "$HOME/.aevum_keys/owner.key")" \
  --rpc-url https://rpc-test.qday.info --json | python3 -c "import sys,json;print(json.load(sys.stdin)['transactionHash'])")
printf '%s %s %s\n' "$(date -u +%Y-%m-%dT%H:%MZ)" "$H" "$TX" >> anchors.log
echo "$H -> $TX"
