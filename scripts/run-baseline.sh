#!/usr/bin/env bash
# Phase 2 baseline: one replica under steady load at 1, 4, 16 users, then a spike.
# Also checks /health during load (would the liveness probe kill a busy pod?).
# Results are saved under results/phase2/<timestamp>/.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PORT="${PORT:-8080}"
DURATION="${DURATION:-2m}"
LEVELS="${LEVELS:-1 4 16}"
OUT="$ROOT/results/phase2/$(date +%Y%m%d-%H%M%S)"
URL="http://localhost:$PORT"
mkdir -p "$OUT"

PF_PID=""
HEALTH_PID=""
cleanup() {
  [ -n "$HEALTH_PID" ] && kill "$HEALTH_PID" 2>/dev/null || true
  [ -n "$PF_PID" ] && kill "$PF_PID" 2>/dev/null || true
}
trap cleanup EXIT

# Start a port-forward only if the server isn't already reachable.
if ! curl -sf "$URL/health" >/dev/null 2>&1; then
  echo "==> Starting port-forward to svc/llama-server on :$PORT"
  kubectl -n llm port-forward svc/llama-server "$PORT:80" >/dev/null 2>&1 &
  PF_PID=$!
  for i in $(seq 1 20); do curl -sf "$URL/health" >/dev/null 2>&1 && break; sleep 1; done
fi
curl -sf "$URL/health" >/dev/null || { echo "Server not reachable at $URL" >&2; exit 1; }

# Health probe log: same 3s timeout the livenessProbe uses.
echo "==> Recording /health every 2s to health-during-load.log"
(
  while true; do
    r="$(curl -s -o /dev/null -w '%{http_code} %{time_total}' --max-time 3 "$URL/health" || true)"
    echo "$(date +%T) $r"
    sleep 2
  done
) > "$OUT/health-during-load.log" &
HEALTH_PID=$!

echo "==> Warm-up request"
k6 run -q -e VUS=1 -e DURATION=10s "$ROOT/load-tests/steady.js" >/dev/null

for vus in $LEVELS; do
  echo "==> Steady load: $vus users for $DURATION"
  k6 run -e VUS="$vus" -e DURATION="$DURATION" "$ROOT/load-tests/steady.js" | tee "$OUT/steady-${vus}vu.txt"
  echo "==> Cooldown 20s (let the queue drain, separates runs in Grafana)"
  sleep 20
done

echo "==> Spike test"
k6 run "$ROOT/load-tests/spike.js" | tee "$OUT/spike.txt"

echo
echo "==> /health during load"
awk '{ total++; if ($2 != "200") bad++; if ($3 > 1) slow++ }
     END { printf "checks: %d, non-200: %d, slower than 1s: %d\n", total, bad+0, slow+0 }' \
     "$OUT/health-during-load.log" | tee "$OUT/health-summary.txt"

echo
echo "Results saved in: $OUT"
