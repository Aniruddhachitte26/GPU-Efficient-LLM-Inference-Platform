#!/usr/bin/env python3
"""Print markdown tables for one or more Phase 4 runs.

  summarize-phase4.py <dir> [<dir> ...]          one row per run and user count
  summarize-phase4.py --mean <dir> [<dir> ...]   mean of repeated runs, plus answer quality

<dir> holds steady-<N>vu.txt (k6 output) and run-info.json, as written by benchmarks/gpu-bench.py.
"""
import importlib.util
import json
import sys
from collections import defaultdict
from pathlib import Path
from statistics import mean

# Reuse the k6 parser from Phase 3 (the "-" in the filename rules out a normal import).
spec = importlib.util.spec_from_file_location("phase3", Path(__file__).with_name("summarize-phase3.py"))
phase3 = importlib.util.module_from_spec(spec)
spec.loader.exec_module(phase3)



def print_means(directories: list) -> None:
    runs, quality = defaultdict(list), {}
    for directory in directories:
        info = json.loads((directory / "run-info.json").read_text())
        name = (info["server"], info["quant"])
        for vus in info["levels"]:
            runs[(*name, vus)].append(phase3.parse_k6(directory / f"steady-{vus}vu.txt"))
        if (directory / "quality.json").exists():
            quality.setdefault(name, []).append(json.loads((directory / "quality.json").read_text()))
    print("| Server | Model | Users | Runs | Failed | p50 | p99 | Tokens/s | Tokens/s range |")
    print("|---|---|---|---|---|---|---|---|---|")
    for (server, quant, vus), ks in sorted(runs.items()):
        speeds = [k["tokens_s"] for k in ks]
        print(f"| {server} | {quant} | {vus} | {len(ks)} | {sum(k['failed'] for k in ks)} | "
              f"{mean(k['p50'] for k in ks):.2f}s | {mean(k['p99'] for k in ks):.2f}s | "
              f"{mean(speeds):.1f} | {min(speeds):.1f}–{max(speeds):.1f} |")
    if quality:
        print("\n| Server | Model | ARC-Challenge right | Accuracy | No answer |\n|---|---|---|---|---|")
        for (server, quant), checks in quality.items():
            for q in checks:
                print(f"| {server} | {quant} | {q['right']}/{q['questions']} | {q['accuracy_pct']}% | {q['no_answer']} |")


if len(sys.argv) < 2:
    raise SystemExit(__doc__)
if sys.argv[1] == "--mean":
    print_means([Path(a) for a in sys.argv[2:]])
    raise SystemExit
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
