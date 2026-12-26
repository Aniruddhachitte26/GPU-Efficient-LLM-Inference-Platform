#!/usr/bin/env bash
# Install / upgrade the monitoring stack (Prometheus + Grafana) and wire it to llama-server.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NS=monitoring
RELEASE=kps
CHART=prometheus-community/kube-prometheus-stack
PIN_FILE="$ROOT/monitoring/CHART_VERSION"

echo "==> Adding Helm repo"
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update prometheus-community >/dev/null

# Pin the chart version on first run so the stack never changes between experiments.
if [ -s "$PIN_FILE" ]; then
  VERSION="$(tr -d '[:space:]' < "$PIN_FILE")"
  echo "==> Using pinned chart version $VERSION"
else
  VERSION="$(helm search repo "$CHART" -o json | python3 -c 'import sys,json; print(json.load(sys.stdin)[0]["version"])')"
  echo "$VERSION" > "$PIN_FILE"
  echo "==> Pinned chart version $VERSION (saved to monitoring/CHART_VERSION)"
fi

echo "==> Installing $CHART $VERSION as release '$RELEASE' in namespace '$NS'"
helm upgrade --install "$RELEASE" "$CHART" \
  --version "$VERSION" \
  --namespace "$NS" --create-namespace \
  -f "$ROOT/monitoring/kube-prometheus-stack-values.yaml"

echo "==> Waiting for the Prometheus pod to be created by the operator"
for i in $(seq 1 60); do
  if kubectl -n "$NS" get pods -l app.kubernetes.io/name=prometheus 2>/dev/null | grep -q prometheus; then break; fi
  sleep 5
done

echo "==> Waiting for all monitoring pods to be Ready (first run downloads images)"
kubectl -n "$NS" wait --for=condition=Ready pods --all --timeout=600s

echo "==> Applying ServiceMonitor (scrape llama-server) and Grafana dashboard"
kubectl apply -f "$ROOT/monitoring/servicemonitor-llama.yaml"
kubectl apply -f "$ROOT/monitoring/dashboard-llm-inference.yaml"

echo
kubectl -n "$NS" get pods
echo
echo "Done. Grafana login: admin / $(kubectl get secret -n "$NS" kps-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
echo "Open Grafana:    make grafana     -> http://localhost:3000  (dashboard: 'LLM Inference — llama-server')"
echo "Open Prometheus: make prometheus  -> http://localhost:9090  (Status -> Targets: llama-server should be UP)"
