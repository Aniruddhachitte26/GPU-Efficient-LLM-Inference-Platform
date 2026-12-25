#!/usr/bin/env python3
"""Print a markdown table for one or more Phase 4 runs: summarize-phase4.py <dir> [<dir> ...]

<dir> holds steady-<N>vu.txt (k6 output) and run-info.json, as written by benchmarks/gpu-bench.py.
"""
import importlib.util
import json
import sys
from pathlib import Path

# Reuse the k6 parser from Phase 3 (the "-" in the filename rules out a normal import).
spec = importlib.util.spec_from_file_location("phase3", Path(__file__).with_name("summarize-phase3.py"))
phase3 = importlib.util.module_from_spec(spec)
spec.loader.exec_module(phase3)

if len(sys.argv) < 2:
    raise SystemExit(__doc__)
print("| Server | Model | Users | Requests | Failed | p50 | p95 | p99 | Tokens/s | GPU memory |")
print("|---|---|---|---|---|---|---|---|---|---|")
for directory in map(Path, sys.argv[1:]):
    info = json.loads((directory / "run-info.json").read_text())
    for vus in info["levels"]:
        k = phase3.parse_k6(directory / f"steady-{vus}vu.txt")
        memory = info["gpu_memory_mib"].get(str(vus))
        print(f"| {info['server']} | {info['quant']} | {vus} | {k['requests']} | {k['failed']} | "
              f"{k['p50']:.2f}s | {k['p95']:.2f}s | {k['p99']:.2f}s | {k['tokens_s']:.1f} | "
              f"{'—' if memory is None else f'{memory} MiB'} |")
