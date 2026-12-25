#!/usr/bin/env bash
# Phase 3: run the spike test RUNS times under one scaling mode, from inside the cluster.
#   fixed - 1 replica, no autoscaler (control)
#   hpa   - CPU-based HPA            (k8s/autoscaling/hpa-cpu.yaml)
#   keda  - KEDA on queue depth      (k8s/autoscaling/keda-scaledobject.yaml)
# Every run starts from exactly 1 ready replica. Results go to results/phase3/<mode>/<timestamp>/.
# Usage: scripts/run-autoscale.sh fixed|hpa|keda [runs]
set -euo pipefail

MODE="${1:?usage: $0 fixed|hpa|keda [runs]}"
RUNS="${2:-3}"
SCRIPT="${SCRIPT:-spike.js}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NS=llm
HPA="$ROOT/k8s/autoscaling/hpa-cpu.yaml"
KEDA="$ROOT/k8s/autoscaling/keda-scaledobject.yaml"
OUT="$ROOT/results/phase3/$MODE/$(date +%Y%m%d-%H%M%S)"

case "$MODE" in
  fixed|hpa|keda) ;;
  *) echo "Unknown mode '$MODE' (use fixed, hpa or keda)" >&2; exit 1 ;;
esac
if [ "$MODE" = hpa ] && ! kubectl get apiservice v1beta1.metrics.k8s.io >/dev/null 2>&1; then
  echo "metrics-server is not installed — run: make autoscaling-up" >&2; exit 1
fi
if [ "$MODE" = keda ] && ! kubectl get crd scaledobjects.keda.sh >/dev/null 2>&1; then
  echo "KEDA is not installed — run: make autoscaling-up" >&2; exit 1
fi
mkdir -p "$OUT"

LOGGER_PID=""
cleanup() { [ -n "$LOGGER_PID" ] && kill "$LOGGER_PID" 2>/dev/null || true; }
trap cleanup EXIT

# Only one thing may control replica count at a time: remove both autoscalers first.
# (The KEDA delete fails harmlessly if KEDA's CRD isn't installed.)
echo "==> Mode: $MODE — resetting to 1 replica with no autoscaler"
kubectl delete -f "$HPA" --ignore-not-found >/dev/null
kubectl delete -f "$KEDA" --ignore-not-found >/dev/null 2>&1 || true
kubectl -n "$NS" scale deploy/llama-server --replicas=1 >/dev/null
kubectl -n "$NS" rollout status deploy/llama-server --timeout=300s >/dev/null

case "$MODE" in
  hpa)  kubectl apply -f "$HPA" ;;
  keda) kubectl apply -f "$KEDA" ;;
esac

# Ship the k6 scripts into the cluster.
kubectl -n "$NS" create configmap k6-scripts \
  --from-file=steady.js="$ROOT/load-tests/steady.js" \
  --from-file=spike.js="$ROOT/load-tests/spike.js" \
  --from-file=chat.js="$ROOT/load-tests/lib/chat.js" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null

# Wait until the autoscaler has brought the deployment back to exactly 1 ready replica.
wait_for_one_replica() {
  for i in $(seq 1 120); do
    read -r desired ready <<<"$(kubectl -n "$NS" get deploy llama-server \
      -o jsonpath='{.spec.replicas} {.status.readyReplicas}')"
    if [ "$desired" = 1 ] && [ "${ready:-0}" = 1 ]; then return 0; fi
    sleep 5
  done
  echo "Deployment did not return to 1 replica within 10 minutes" >&2
  exit 1
}

for run in $(seq 1 "$RUNS"); do
  echo "==> Run $run/$RUNS: waiting for 1 ready replica"
  wait_for_one_replica
  sleep 30   # let queue metrics and CPU averages settle to idle

  # Record desired and ready replicas every 5s: "<seconds since start> <desired> <ready>".
  START=$(date +%s)
  (
    while true; do
      echo "$(( $(date +%s) - START )) $(kubectl -n "$NS" get deploy llama-server \
        -o jsonpath='{.spec.replicas} {.status.readyReplicas}')"
      sleep 5
    done
  ) > "$OUT/replicas-$run.log" &
  LOGGER_PID=$!

  echo "==> Run $run/$RUNS: starting $SCRIPT inside the cluster"
  kubectl -n "$NS" delete job k6-loadtest --ignore-not-found --wait >/dev/null
  sed "s|__SCRIPT__|$SCRIPT|" "$ROOT/k8s/loadtest/k6-job.yaml" | kubectl apply -f - >/dev/null
  for i in $(seq 1 180); do
    done_state="$(kubectl -n "$NS" get job k6-loadtest -o jsonpath='{.status.succeeded}{.status.failed}')"
    [ -n "$done_state" ] && break
    sleep 5
  done
  kubectl -n "$NS" logs job/k6-loadtest > "$OUT/run-$run.txt"

  kill "$LOGGER_PID" 2>/dev/null || true
  LOGGER_PID=""
  python3 "$ROOT/scripts/summarize-phase3.py" --run "$OUT/run-$run.txt" "$OUT/replicas-$run.log"
done

kubectl -n "$NS" delete job k6-loadtest --ignore-not-found >/dev/null
python3 "$ROOT/scripts/summarize-phase3.py" "$OUT" | tee "$OUT/summary.md"
echo
echo "Results saved in: $OUT"
echo "The $MODE autoscaler is still active. Remove it with: make autoscaling-off"
