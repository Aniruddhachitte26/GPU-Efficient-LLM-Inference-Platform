#!/usr/bin/env bash
# Create the local kind cluster with <repo>/models mounted into the node at /models.
set -euo pipefail

CLUSTER="${1:-llm}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEMPLATE="$ROOT/kind/kind-config.yaml"
CONFIG="$ROOT/kind/kind-config.generated.yaml"   # gitignored: contains your local absolute path

if [ ! -d "$ROOT/models" ] || [ -z "$(ls "$ROOT"/models/*.gguf 2>/dev/null)" ]; then
  echo "No .gguf model found in $ROOT/models — run the model download first." >&2
  exit 1
fi

if grep -qx "$CLUSTER" <<<"$(kind get clusters 2>/dev/null)"; then
  echo "Cluster '$CLUSTER' already exists. Delete it with: kind delete cluster --name $CLUSTER" >&2
  exit 1
fi

sed "s|__MODELS_DIR__|$ROOT/models|" "$TEMPLATE" > "$CONFIG"
kind create cluster --name "$CLUSTER" --config "$CONFIG"
kubectl cluster-info --context "kind-$CLUSTER"
