#!/usr/bin/env bash
# Check the code without a cluster, a GPU or AWS. GitHub runs the same script on every push
# (.github/workflows/checks.yml). Needs uv, Helm and kubeconform (brew install kubeconform).
# The Terraform checks are separate: make eks-check
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
RENDERED="$(mktemp -d)"
trap 'rm -rf "$RENDERED"' EXIT

echo "==> Shell scripts (shellcheck)"
uvx -q --from shellcheck-py==0.12.0.1 shellcheck scripts/*.sh

echo "==> Python scripts (ruff)"
uvx -q ruff@0.17.8 check .

echo "==> Kubernetes manifests (kubeconform)"
# Fill in the placeholders that run-autoscale.sh and run-eks-sharing.sh replace.
sed "s|__SCRIPT__|spike.js|" k8s/loadtest/k6-job.yaml > "$RENDERED/k6-job.yaml"
sed -e "s|__REPLICAS__|4|" -e "s|__SLOTS__|16|" -e "s|__CONTEXT__|8192|" k8s/gpu/llama-gpu.yaml \
  > "$RENDERED/llama-gpu.yaml"
# The device plugin files are Helm values, so check the manifests that Helm makes from them.
VERSION="$(sed -n 's/^PLUGIN_VERSION=//p' scripts/run-eks-sharing.sh)"
for mode in exclusive timeslicing mps; do
  helm template nvidia-device-plugin nvidia-device-plugin --version "$VERSION" \
    --repo https://nvidia.github.io/k8s-device-plugin --namespace nvidia \
    -f "k8s/gpu/device-plugin-$mode.yaml" > "$RENDERED/device-plugin-$mode.yaml"
done
# Schemas: Kubernetes itself, then KEDA and Prometheus Operator objects. Both are pinned to a commit and
# come from a CDN, because raw.githubusercontent.com sometimes refuses many downloads at once.
CDN=https://cdn.jsdelivr.net/gh
K8S_SCHEMAS="$CDN/yannh/kubernetes-json-schema@d1c4696e4196b30341bd6831f1eaead0585ce936"
CRD_SCHEMAS="$CDN/datreeio/CRDs-catalog@949aa8790a8382b195262b7b0655f7c91989fb62"
mkdir "$RENDERED/cache"
kubeconform -strict -summary -kubernetes-version 1.37.0 -cache "$RENDERED/cache" \
  -schema-location "$K8S_SCHEMAS/{{.NormalizedKubernetesVersion}}-standalone{{.StrictSuffix}}/{{.ResourceKind}}{{.KindSuffix}}.json" \
  -schema-location "$CRD_SCHEMAS/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" \
  k8s/base k8s/autoscaling monitoring/servicemonitor-llama.yaml monitoring/dashboard-llm-inference.yaml \
  "$RENDERED"/*.yaml

echo "All checks passed"
