#!/usr/bin/env python3
"""Print one markdown table for one or more Phase 6 GPU sharing runs.

  summarize-phase6.py <dir> [<dir> ...]

<dir> holds run-info.json and steady-<users>vu-s<N>.txt, one k6 output per server (on EKS a single
file, because k6 sends all requests through the Service).
"""
import importlib.util
import json
import sys
from pathlib import Path
from statistics import mean

# Reuse the k6 parser from Phase 3 (the "-" in the filename rules out a normal import).
spec = importlib.util.spec_from_file_location("phase3", Path(__file__).with_name("summarize-phase3.py"))
phase3 = importlib.util.module_from_spec(spec)
spec.loader.exec_module(phase3)

if len(sys.argv) < 2:
    raise SystemExit(__doc__)
print("| Mode | Servers | Users | Requests | Failed | Total tokens/s | Mean p50 | Worst p99 |")
print("|---|---|---|---|---|---|---|---|")
for directory in map(Path, sys.argv[1:]):
    info = json.loads((directory / "run-info.json").read_text())
    for users in info["levels"]:
        files = sorted(directory.glob(f"steady-{users}vu-s*.txt"))
        if not files:
            raise SystemExit(f"{directory}: no results for {users} users")
        ks = [phase3.parse_k6(f) for f in files]
        print(f"| {info['mode']} | {info['servers']} | {users} | {sum(k['requests'] for k in ks)} | "
              f"{sum(k['failed'] for k in ks)} | {sum(k['tokens_s'] for k in ks):.1f} | "
              f"{mean(k['p50'] for k in ks):.2f}s | {max(k['p99'] for k in ks):.2f}s |")
print("\nPercentiles are calculated per server: p50 is averaged over servers, p99 is the slowest server's.")
