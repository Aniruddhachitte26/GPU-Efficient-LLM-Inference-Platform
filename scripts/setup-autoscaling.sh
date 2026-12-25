#!/usr/bin/env bash
# Phase 3: install metrics-server (for the CPU-based HPA) and KEDA (for queue-depth scaling).
# Chart versions are pinned so the autoscalers never change between experiments.
set -euo pipefail

METRICS_SERVER_VERSION=3.14.0
KEDA_VERSION=2.21.2

echo "==> Adding Helm repos"
helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/ >/dev/null 2>&1 || true
helm repo add kedacore https://kedacore.github.io/charts >/dev/null 2>&1 || true
helm repo update metrics-server kedacore >/dev/null

# kind's kubelets use self-signed certificates, which metrics-server rejects by default.
echo "==> Installing metrics-server $METRICS_SERVER_VERSION"
helm upgrade --install metrics-server metrics-server/metrics-server \
  --version "$METRICS_SERVER_VERSION" \
  --namespace kube-system \
  --set 'args={--kubelet-insecure-tls}'

echo "==> Installing KEDA $KEDA_VERSION"
helm upgrade --install keda kedacore/keda \
  --version "$KEDA_VERSION" \
  --namespace keda --create-namespace

echo "==> Waiting for metrics-server and KEDA to be ready"
kubectl -n kube-system rollout status deploy/metrics-server --timeout=300s
kubectl -n keda rollout status deploy --timeout=300s

# The HPA can't act until metrics-server has collected its first CPU samples.
echo "==> Waiting for pod CPU metrics (kubectl top)"
for i in $(seq 1 30); do
  if kubectl -n llm top pod >/dev/null 2>&1; then break; fi
  sleep 5
done
kubectl -n llm top pod

echo
echo "Done. Run an experiment with: make exp-fixed | make exp-hpa | make exp-keda  (or make phase3 for all)"
