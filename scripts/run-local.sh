#!/usr/bin/env bash
# Run llama.cpp server locally in Docker (no Kubernetes).
# Used to verify the model + server work before deploying to kind.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Pinned by digest so every run uses the exact same server build (reproducible benchmarks).
IMAGE="${IMAGE:-ghcr.io/ggml-org/llama.cpp@sha256:b32890309c1a33a534a01b0b461e953dc2c5a6bac20213abcf48e22847a19c85}"
MODEL="${MODEL:-qwen2.5-1.5b-instruct-q4_k_m.gguf}"

docker run --rm --name llama-local \
  -p 8080:8080 \
  -v "$ROOT/models:/models:ro" \
  "$IMAGE" \
  -m "/models/$MODEL" \
  --host 0.0.0.0 --port 8080 \
  -c 4096 --parallel 2 -t 2 --metrics
