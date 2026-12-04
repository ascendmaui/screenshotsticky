#!/bin/bash
# WS2 attribution test: failed-auth runs are logged as "unauthenticated", and `sst sync` only picks
# ledger records signed with the uploading key. Needs SST_API_KEY (a real per-agent key) and the
# broker reachable for verification. Uses --dry-run only, so nothing is written to the central store.
# Never prints the key.
set -u
SST="${SST:-$(dirname "$0")/../.build/release/sst}"
: "${SST_API_KEY:?set SST_API_KEY to a per-agent key}"
REALKEY="$SST_API_KEY"; unset SST_API_KEY SST_REQUIRE_AUTH SST_OFFLINE
T=$(mktemp -d); export SST_HOME="$T"; pass=0; fail=0
ok() { if [ "$1" = "$2" ]; then pass=$((pass+1)); echo "PASS $3"; else fail=$((fail+1)); echo "FAIL $3 (got '$1', want '$2')"; fi; }
last() { tail -1 "$T/usage.jsonl" | python3 -c "import sys,json; r=json.load(sys.stdin); print(r.get('$1'))"; }

# 1) bad key: refused (exit 6) and logged as unauthenticated, claimed agent kept for audit, no fingerprint
SST_AGENT=grok-bot SST_API_KEY="sst_grokbot_definitely-not-a-real-key-000000000000" "$SST" version --json >/dev/null 2>&1; ok $? 6 "bad key exits 6"
ok "$(last agent)" unauthenticated "bad-key run agent"; ok "$(last claimed_agent)" grok-bot "bad-key claimed_agent"; ok "$(last key_fp)" None "bad-key key_fp"
# 2) auth required, no key
SST_AGENT=chatgpt SST_REQUIRE_AUTH=1 "$SST" version --json >/dev/null 2>&1; ok $? 6 "missing key exits 6"
ok "$(last agent)" unauthenticated "missing-key run agent"; ok "$(last auth_mode)" failed "missing-key auth_mode"
# 3) a verified run with the real key is signed with its fingerprint
SST_AGENT=grok-bot SST_API_KEY="$REALKEY" "$SST" version --json >/dev/null 2>&1; ok $? 0 "verified run exits 0"
FP="sha256:$(printf %s "$REALKEY" | shasum -a 256 | cut -c1-12)"
ok "$(last key_fp)" "$FP" "verified run key_fp"
# 4) synthetic foreign/keyless records claiming the same agent must not be eligible
python3 - "$T/usage.jsonl" <<'PY'
import json, sys
with open(sys.argv[1], "a") as f:
    for r in [{"agent":"grok-bot","command":"capture","key_fp":"sha256:000000000000","exit_code":0},
              {"agent":"grok-bot","command":"capture","key_fp":None,"auth_mode":"none","exit_code":0},
              {"agent":"grok-bot","command":"sync","key_fp":None,"exit_code":0}]:
        f.write(json.dumps(r) + "\n")
PY
OUT=$(SST_AGENT=grok-bot SST_API_KEY="$REALKEY" "$SST" sync --dry-run --json 2>/dev/null)
ok "$(echo "$OUT" | python3 -c 'import sys,json; print(json.load(sys.stdin)["would_upload"])')" 1 "sync eligible = only the run signed with this key"
ok "$(echo "$OUT" | python3 -c 'import sys,json; print(json.load(sys.stdin)["skipped_not_this_key"])')" 5 "sync skips unauthenticated/foreign/keyless/sync"
ok "$(grep -c "$REALKEY" "$T/usage.jsonl")" 0 "raw key never in ledger"
rm -rf "$T"; echo "attribution: $pass passed, $fail failed"; [ $fail -eq 0 ]
