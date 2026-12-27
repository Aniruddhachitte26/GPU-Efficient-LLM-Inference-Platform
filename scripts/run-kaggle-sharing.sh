#!/usr/bin/env bash
# Phase 6: run benchmarks/gpu-sharing.py on a free Kaggle T4 and download the results to
# results/phase6/kaggle/<mode>/<timestamp>/. The Kaggle notebook is private.
# Needs the same Kaggle setup as scripts/run-kaggle.sh.
# Usage: scripts/run-kaggle-sharing.sh exclusive|timeslicing|mps
# env: SERVERS=4 LEVELS="4 16 64" (users in total) DURATION=60s QUANT=q4
set -euo pipefail

MODE="${1:?usage: $0 exclusive|timeslicing|mps}"
SERVERS="${SERVERS:-4}"
LEVELS="${LEVELS:-4 16 64}"
DURATION="${DURATION:-60s}"
QUANT="${QUANT:-q4}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$HOME/.local/bin:$PATH"   # where uv installs the Kaggle CLI

case "$MODE" in
  exclusive|timeslicing|mps) ;;
  *) echo "Unknown mode '$MODE' (use exclusive, timeslicing or mps)" >&2; exit 1 ;;
esac

BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT
if [ -n "${BUILD_ONLY:-}" ]; then   # only write the upload to this folder, to check it
  BUILD="$BUILD_ONLY"; trap - EXIT; mkdir -p "$BUILD"
  KAGGLE_USER="test"
else
  KAGGLE_USER="$(kaggle config view | awk '/username:/ {print $3}')"
  [ -n "$KAGGLE_USER" ] || { echo "Kaggle login failed: check ~/.kaggle/access_token" >&2; exit 1; }
fi
SLUG="llm-gpu-sharing-$MODE"
KERNEL="$KAGGLE_USER/$SLUG"

# Kaggle takes a single script file, so put the settings and the files it needs inside it.
python3 - "$ROOT" "$BUILD" "$KERNEL" "$SLUG" "$MODE" "$SERVERS" "$QUANT" "$LEVELS" "$DURATION" <<'PY'
import json, sys
from pathlib import Path
root, build, kernel, slug, mode, servers, quant, levels, duration = sys.argv[1:]
root, build = Path(root), Path(build)
embedded = {
    "config": {"mode": mode, "servers": int(servers), "quant": quant, "duration": duration,
               "levels": [int(n) for n in levels.split()]},
    "files": {"gpu-bench.py": (root / "benchmarks/gpu-bench.py").read_text(),
              **{f"load-tests/{name}": (root / "load-tests" / name).read_text()
                 for name in ("steady.js", "lib/chat.js")}},
}
source = (root / "benchmarks/gpu-sharing.py").read_text()
marker = "EMBEDDED = None  # replaced by run-kaggle-sharing.sh"
assert source.count(marker) == 1, "EMBEDDED marker missing in gpu-sharing.py"
(build / "gpu-sharing.py").write_text(source.replace(marker, f"EMBEDDED = {embedded!r}"))
(build / "kernel-metadata.json").write_text(json.dumps({
    "id": kernel, "title": slug, "code_file": "gpu-sharing.py", "language": "python",
    "kernel_type": "script", "is_private": True, "enable_gpu": True, "enable_internet": True,
    "dataset_sources": [], "competition_sources": [], "kernel_sources": [], "model_sources": [],
}))
PY
[ -z "${BUILD_ONLY:-}" ] || { echo "Upload written to $BUILD (nothing sent)"; exit 0; }

echo "==> Sending to Kaggle: $MODE, users: $LEVELS, $DURATION each"
# --timeout stops a stuck run from using up the weekly GPU hours.
kaggle kernels push -p "$BUILD" --accelerator NvidiaTeslaT4 --timeout "${TIMEOUT:-1800}"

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

OUT="$ROOT/results/phase6/kaggle/$MODE/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
kaggle kernels output "$KERNEL" -p "$OUT"
python3 "$ROOT/scripts/summarize-phase6.py" "$OUT" | tee "$OUT/summary.md"
echo
echo "Results saved in: $OUT"
