#!/usr/bin/env bash
# Phase 4: run benchmarks/gpu-bench.py on a free Kaggle T4 GPU and download the results to
# results/phase4/<server>-<quant>/<timestamp>/. The Kaggle notebook is private.
# Needs the Kaggle CLI (uv tool install kaggle) and a token in ~/.kaggle/access_token.
# Usage: scripts/run-kaggle.sh llamacpp|vllm fp16|q8|q4    env: LEVELS="1 4" DURATION=60s
set -euo pipefail

SERVER="${1:?usage: $0 llamacpp|vllm fp16|q8|q4}"
QUANT="${2:?usage: $0 llamacpp|vllm fp16|q8|q4}"
LEVELS="${LEVELS:-1 4}"
DURATION="${DURATION:-60s}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$HOME/.local/bin:$PATH"   # where uv installs the Kaggle CLI

case "$SERVER" in
  llamacpp|vllm) ;;
  *) echo "Unknown server '$SERVER' (use llamacpp or vllm)" >&2; exit 1 ;;
esac
case "$QUANT" in
  fp16|q8|q4) ;;
  *) echo "Unknown quant '$QUANT' (use fp16, q8 or q4)" >&2; exit 1 ;;
esac
KAGGLE_USER="$(kaggle config view | awk '/username:/ {print $3}')"
[ -n "$KAGGLE_USER" ] || { echo "Kaggle login failed: check ~/.kaggle/access_token" >&2; exit 1; }
SLUG="llm-bench-$SERVER-$QUANT"
KERNEL="$KAGGLE_USER/$SLUG"
OUT="$ROOT/results/phase4/$SERVER-$QUANT/$(date +%Y%m%d-%H%M%S)"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

# Kaggle takes a single script file, so put the settings and k6 scripts inside it.
python3 - "$ROOT" "$BUILD" "$KERNEL" "$SLUG" "$SERVER" "$QUANT" "$LEVELS" "$DURATION" <<'PY'
import json, sys
from pathlib import Path
root, build, kernel, slug, server, quant, levels, duration = sys.argv[1:]
root, build = Path(root), Path(build)
embedded = {
    "config": {"server": server, "quant": quant, "duration": duration,
               "levels": [int(n) for n in levels.split()]},
    "load_tests": {name: (root / "load-tests" / name).read_text() for name in ("steady.js", "lib/chat.js")},
    "vllm_requirements": (root / "benchmarks/vllm-requirements.txt").read_text(),
}
source = (root / "benchmarks/gpu-bench.py").read_text()
marker = "EMBEDDED = None  # replaced by run-kaggle.sh"
assert source.count(marker) == 1, "EMBEDDED marker missing in gpu-bench.py"
(build / "gpu-bench.py").write_text(source.replace(marker, f"EMBEDDED = {embedded!r}"))
(build / "kernel-metadata.json").write_text(json.dumps({
    "id": kernel, "title": slug, "code_file": "gpu-bench.py", "language": "python",
    "kernel_type": "script", "is_private": True, "enable_gpu": True, "enable_internet": True,
    "dataset_sources": [], "competition_sources": [], "kernel_sources": [], "model_sources": [],
}))
PY

echo "==> Sending to Kaggle: $SERVER $QUANT, users: $LEVELS, $DURATION each"
# --timeout stops a stuck run from using up the weekly GPU hours.
kaggle kernels push -p "$BUILD" --accelerator NvidiaTeslaT4 --timeout "${TIMEOUT:-3600}"

echo "==> Waiting for the run to finish"
while true; do
  sleep 20
  status="$(kaggle kernels status "$KERNEL" 2>&1 || true)"
  echo "$(date +%T) $status"
  case "$status" in
    *COMPLETE*) break ;;
    *ERROR*|*CANCEL*)
      kaggle kernels logs "$KERNEL" | tail -40 >&2
      echo "Kaggle run failed (log above)" >&2; exit 1 ;;
  esac
done

mkdir -p "$OUT"
kaggle kernels output "$KERNEL" -p "$OUT"
python3 "$ROOT/scripts/summarize-phase4.py" "$OUT" | tee "$OUT/summary.md"
echo
echo "Results saved in: $OUT"
