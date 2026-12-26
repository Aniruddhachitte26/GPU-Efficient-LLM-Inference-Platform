#!/usr/bin/env bash
# Phase 6 on EKS: switch the GPU to one sharing mode, start the model pods and load-test them.
# The Kubernetes version of scripts/run-kaggle-sharing.sh. Needs the cluster from terraform/eks
# with gpu_enabled=true. Results go to results/phase6/eks/<mode>/<timestamp>/.
# Usage: scripts/run-eks-sharing.sh exclusive|timeslicing|mps    env: LEVELS="4 16 64" DURATION=60s
set -euo pipefail

MODE="${1:?usage: $0 exclusive|timeslicing|mps}"
LEVELS="${LEVELS:-4 16 64}"
DURATION="${DURATION:-60s}"
PLUGIN_VERSION=0.20.2
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NS=llm
GPU_NODE="nvidia.com/gpu.present=true"

case "$MODE" in
  exclusive)       PODS=1; GPUS=1 ;;
  timeslicing|mps) PODS=4; GPUS=4 ;;
  *) echo "Unknown mode '$MODE' (use exclusive, timeslicing or mps)" >&2; exit 1 ;;
esac
SLOTS=$((64 / PODS))

echo "==> Cluster: $(kubectl config current-context)"
if [ -z "$(kubectl get nodes -l "$GPU_NODE" -o name)" ]; then
  echo "No GPU node in this cluster. Start one with: make eks-gpu-on" >&2; exit 1
fi

echo "==> Switching the GPU to: $MODE"
kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n "$NS" delete deploy llama-gpu --ignore-not-found --wait >/dev/null
kubectl -n "$NS" wait --for=delete pod -l app=llama-gpu --timeout=120s >/dev/null 2>&1 || true
# The chart starts the MPS daemon only on nodes with this label.
if [ "$MODE" = mps ]; then
  kubectl label nodes -l "$GPU_NODE" nvidia.com/mps.capable=true --overwrite
else
  kubectl label nodes -l "$GPU_NODE" nvidia.com/mps.capable-
fi
helm repo add nvdp https://nvidia.github.io/k8s-device-plugin >/dev/null 2>&1 || true
helm repo update nvdp >/dev/null
# Reinstall instead of upgrade, so no mode inherits anything from the previous one.
helm uninstall nvidia-device-plugin -n nvidia --ignore-not-found --wait
helm install nvidia-device-plugin nvdp/nvidia-device-plugin --version "$PLUGIN_VERSION" \
  --namespace nvidia --create-namespace -f "$ROOT/k8s/gpu/device-plugin-$MODE.yaml"

# Mode is active once the node offers the right resource count and says how it is shared.
gpus=""
for i in $(seq 1 60); do
  gpus="$(kubectl get nodes -l "$GPU_NODE" -o jsonpath='{.items[0].status.allocatable.nvidia\.com/gpu}')"
  [ "$gpus" = "$GPUS" ] && break
  sleep 5
done
[ "$gpus" = "$GPUS" ] || { echo "Node offers '${gpus:-0}' GPUs, expected $GPUS" >&2; exit 1; }

echo "==> Starting $PODS pod(s) with $SLOTS slots each"
sed -e "s|__REPLICAS__|$PODS|" -e "s|__SLOTS__|$SLOTS|" -e "s|__CONTEXT__|$((SLOTS * 512))|" \
  "$ROOT/k8s/gpu/llama-gpu.yaml" | kubectl apply -f -
kubectl -n "$NS" rollout status deploy/llama-gpu --timeout=900s

# Prove the mode from inside every pod: the plugin sets this variable only for MPS.
for pod in $(kubectl -n "$NS" get pods -l app=llama-gpu -o name); do
  pipe="$(kubectl -n "$NS" exec "$pod" -c llama-server -- printenv CUDA_MPS_PIPE_DIRECTORY || true)"
  if { [ "$MODE" = mps ] && [ -z "$pipe" ]; } || { [ "$MODE" != mps ] && [ -n "$pipe" ]; }; then
    echo "$pod: MPS setting does not match mode $MODE" >&2; exit 1
  fi
done

kubectl -n "$NS" create configmap k6-scripts \
  --from-file=steady.js="$ROOT/load-tests/steady.js" \
  --from-file=spike.js="$ROOT/load-tests/spike.js" \
  --from-file=chat.js="$ROOT/load-tests/lib/chat.js" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null

run_k6() {  # run_k6 <users> <duration> <output file>
  kubectl -n "$NS" delete job k6-loadtest --ignore-not-found --wait >/dev/null
  sed "s|__SCRIPT__|steady.js|" "$ROOT/k8s/loadtest/k6-job.yaml" \
    | kubectl set env --local -f - -o yaml \
        BASE_URL=http://llama-gpu.llm.svc.cluster.local VUS="$1" DURATION="$2" \
    | kubectl apply -f - >/dev/null
  local state=""
  for i in $(seq 1 180); do
    state="$(kubectl -n "$NS" get job k6-loadtest -o jsonpath='{.status.succeeded}/{.status.failed}')"
    [ "$state" != "/" ] && break
    sleep 5
  done
  kubectl -n "$NS" logs job/k6-loadtest > "$3"
  [ "$state" = "1/" ] || { echo "k6 did not succeed, see $3" >&2; exit 1; }
}

OUT="$ROOT/results/phase6/eks/$MODE/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
echo "==> Warm-up (not recorded)"
run_k6 "$PODS" 10s /dev/null
for users in $LEVELS; do
  echo "==> $users users for $DURATION"
  run_k6 "$users" "$DURATION" "$OUT/steady-${users}vu-s0.txt"
done
kubectl -n "$NS" delete job k6-loadtest --ignore-not-found >/dev/null

python3 - "$OUT/run-info.json" "$MODE" "$PODS" "$SLOTS" "$DURATION" "$LEVELS" <<'PY'
import json, sys
path, mode, pods, slots, duration, levels = sys.argv[1:]
with open(path, "w") as f:
    json.dump({"mode": mode, "servers": int(pods), "server": "llamacpp", "quant": "q4", "duration": duration,
               "levels": [int(n) for n in levels.split()], "slots_per_server": int(slots)}, f, indent=2)
    f.write("\n")
PY
python3 "$ROOT/scripts/summarize-phase6.py" "$OUT" | tee "$OUT/summary.md"
echo
echo "Results saved in: $OUT"
echo "Stop paying for the GPU when finished: make eks-gpu-off, or make eks-down to delete everything"
