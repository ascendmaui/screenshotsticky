#!/bin/zsh
# sst smoke test: headless media pipeline + (if permitted) real capture/record + 5-agent concurrency through the broker.
# Usage: scripts/smoke.sh [outdir]   (uses an isolated SST_HOME so it never touches the real ledger)
set -u
cd "$(dirname "$0")/.."
swift build -c release >/dev/null || exit 1
S=$PWD/.build/release/sst
O=${1:-$HOME/sst-dev/smoke-$(date +%Y%m%d-%H%M%S)}; mkdir -p $O
export SST_HOME=$O/home SST_AGENT=grok-bot
pass=0; fail=0
check() { local name=$1; shift; if "$@" > $O/$name.json 2>>$O/stderr.log; then pass=$((pass+1)); echo "PASS $name"; else fail=$((fail+1)); echo "FAIL $name (exit $?)"; fi }
check version  $S version --json
check say      $S say "Smoke test narration." -o $O/n.m4a --json
check title    $S title --text "Smoke test" --duration 2 -o $O/t.mp4 --json
check stitch   $S stitch $O/t.mp4 $O/t.mp4 --audio $O/n.m4a -o $O/s.mp4 --json
check export   $S export $O/s.mp4 -o $O/e.mp4 --json
check doctor   $S doctor --json
if $S doctor --json | grep -q '"screen_recording":"granted"'; then
  $S daemon start --json > $O/daemon.json
  check capture  $S capture --region 0,0,400,300 -o $O/c.png --json
  check record   $S record --duration 2 -o $O/r.mp4 --json
  for a in claude-code chatgpt antigravity grok-bot supergrok; do
    (SST_AGENT=$a $S record --duration 2 --region 0,0,640,400 -o $O/conc-$a.mp4 --json > $O/conc-$a.json 2>&1; echo "$a $?" >> $O/conc.txt) &
  done; wait
  c=$(grep -c ' 0$' $O/conc.txt); echo "concurrent 5-agent recordings ok: $c/5"; [ "$c" = 5 ] && pass=$((pass+1)) || fail=$((fail+1))
  $S daemon stop --json > /dev/null
else
  echo "SKIP capture/record: Screen Recording not granted to this host app (human step)"
fi
echo "pass=$pass fail=$fail out=$O"
[ $fail -eq 0 ]
