#!/bin/sh
# Writes the current HEAD commit hash on Aevum as a zero-value self transaction of the owner,
# so the commit history has a third-party timestamp. The key stays in ~/.aevum_keys.
set -eu
export PATH="$HOME/.foundry/bin:$PATH"
cd "$(dirname "$0")/.."
H=$(git rev-parse HEAD)
DATA=0x$(printf 'allowance commit %s' "$H" | xxd -p | tr -d '\n')
OWNER=$(cat "$HOME/.aevum_keys/owner.address")
RPC=https://rpc-test.qday.info
now() { date -u +%Y-%m-%dT%H:%MZ; }

# Up to 3 tries, 5 minutes apart: the Mac can be offline at 23:50 (30.11 was).
# The nonce is read before the first try, so a retry never sends a second
# transaction when the first one went out but its answer was lost.
START_NONCE=""
TRY=1
while [ "$TRY" -le 3 ]; do
  if [ -z "$START_NONCE" ]; then
    START_NONCE=$(cast nonce "$OWNER" --rpc-url "$RPC" 2>/dev/null || true)
  elif [ "$(cast nonce "$OWNER" --rpc-url "$RPC" 2>/dev/null || echo "$START_NONCE")" != "$START_NONCE" ]; then
    echo "$(now) try $TRY: the owner nonce moved since try 1, the anchor went out but its hash was lost; not sending again"
    exit 1
  fi
  if [ -n "$START_NONCE" ]; then
    TX=$(cast send "$OWNER" --value 0 --data "$DATA" --private-key "$(cat "$HOME/.aevum_keys/owner.key")" \
      --rpc-url "$RPC" --json 2>/dev/null \
      | python3 -c "import sys,json
try: print(json.load(sys.stdin).get('transactionHash',''))
except Exception: print('')" || true)
    if [ -n "$TX" ]; then
      printf '%s %s %s\n' "$(now)" "$H" "$TX" >> anchors.log
      echo "$H -> $TX"
      exit 0
    fi
    echo "$(now) try $TRY: no transaction hash from the RPC"
  else
    echo "$(now) try $TRY: RPC not reachable (offline?)"
  fi
  [ "$TRY" -lt 3 ] && sleep 300
  TRY=$((TRY + 1))
done
echo "$(now) anchor for $H not written after 3 tries"
exit 1
