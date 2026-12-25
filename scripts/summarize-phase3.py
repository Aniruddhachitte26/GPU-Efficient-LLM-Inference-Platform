#!/usr/bin/env python3
"""Summarize Phase 3 autoscaling runs.

  summarize-phase3.py <dir> [<dir> ...]       one markdown table row per run, plus the mean
  summarize-phase3.py --run <k6.txt> <replicas.log>   one-line summary of a single run

<dir> holds run-N.txt (k6 output) and replicas-N.log ("<seconds> <desired> <ready>" every 5s),
as written by scripts/run-autoscale.sh.
"""
import re
import statistics
import sys
from pathlib import Path

SAMPLE_SECONDS = 5
SPIKE_START_S = 30  # spike.js: 30s at LOW users, then ramps to HIGH


def to_seconds(value: str) -> float:
    """Convert a k6 duration such as '1m4.5s', '44.87s', '950ms' or '12µs' to seconds."""
    total = 0.0
    for number, unit in re.findall(r"([\d.]+)(ms|µs|us|ns|h|m|s)", value):
        total += float(number) * {"h": 3600, "m": 60, "s": 1, "ms": 1e-3,
                                  "µs": 1e-6, "us": 1e-6, "ns": 1e-9}[unit]
    return total


def parse_k6(path: Path) -> dict:
    text = path.read_text()
    duration = re.search(r"http_req_duration\.*: (.*)", text)
    if not duration:
        raise SystemExit(f"{path}: no k6 summary found (did the run finish?)")
    stats = dict(re.findall(r"(\w+|p\(\d+\))=(\S+)", duration.group(1)))
    failed = re.search(r"http_req_failed\.*: [\d.]+%\s+(\d+) out of (\d+)", text)
    tokens = re.search(r"tokens_generated\.*: \d+\s+([\d.]+)/s", text)
    return {
        "requests": int(failed.group(2)),
        "failed": int(failed.group(1)),
        "p50": to_seconds(stats["med"]),
        "p95": to_seconds(stats["p(95)"]),
        "p99": to_seconds(stats["p(99)"]),
        "tokens_s": float(tokens.group(1)) if tokens else 0.0,
    }


def parse_replicas(path: Path) -> dict:
    rows = []
    for line in path.read_text().splitlines():
        parts = line.split()
        if len(parts) >= 2:
            rows.append((int(parts[0]), int(parts[1]), int(parts[2]) if len(parts) > 2 else 0))
    first_up = next((t for t, desired, _ in rows if desired > 1), None)
    first_ready = next((t for t, _, ready in rows if ready > 1), None)
    return {
        "max_ready": max((r for _, _, r in rows), default=0),
        # Cost: pods that existed (desired), counted per 5s sample.
        "replica_min": sum(d for _, d, _ in rows) * SAMPLE_SECONDS / 60,
        "scale_up_s": None if first_up is None else first_up - SPIKE_START_S,
        "ready_s": None if first_ready is None else first_ready - SPIKE_START_S,
    }


def fmt_s(value) -> str:
    return "—" if value is None else f"{value:.0f}s"


def row(label: str, k: dict, r: dict) -> str:
    return (f"| {label} | {k['requests']} | {k['failed']} | {k['p50']:.1f}s | {k['p95']:.1f}s | "
            f"{k['p99']:.1f}s | {k['tokens_s']:.1f} | {r['max_ready']} | {r['replica_min']:.1f} | "
            f"{fmt_s(r['scale_up_s'])} | {fmt_s(r['ready_s'])} |")


def summarize_dir(directory: Path) -> None:
    mode = directory.parent.name
    print(f"## {mode} — {directory.name}\n")
    print("| Run | Requests | Failed | p50 | p95 | p99 | Tokens/s | Max ready pods "
          "| Replica-min | 1st scale-up* | 2nd pod ready* |")
    print("|---|---|---|---|---|---|---|---|---|---|---|")
    ks, rs = [], []
    for k6_file in sorted(directory.glob("run-*.txt"), key=lambda p: int(p.stem.split("-")[1])):
        n = k6_file.stem.split("-")[1]
        k, r = parse_k6(k6_file), parse_replicas(directory / f"replicas-{n}.log")
        ks.append(k)
        rs.append(r)
        print(row(n, k, r))
    if len(ks) > 1:
        mean_k = {key: statistics.mean(k[key] for k in ks) for key in ks[0]}
        mean_r = {}
        for key in rs[0]:
            values = [r[key] for r in rs if r[key] is not None]
            mean_r[key] = statistics.mean(values) if values else None
        mean_k["requests"], mean_k["failed"] = round(mean_k["requests"]), round(mean_k["failed"])
        mean_r["max_ready"] = round(mean_r["max_ready"])
        print(row("**mean**", mean_k, mean_r))
    print("\n\\* seconds after the spike starts (negative = scaled up before the spike).\n")


def main() -> None:
    args = sys.argv[1:]
    if len(args) == 3 and args[0] == "--run":
        k, r = parse_k6(Path(args[1])), parse_replicas(Path(args[2]))
        print(f"    p99={k['p99']:.1f}s p50={k['p50']:.1f}s failed={k['failed']}/{k['requests']} "
              f"tokens/s={k['tokens_s']:.1f} max_pods={r['max_ready']} "
              f"replica_min={r['replica_min']:.1f} scale_up={fmt_s(r['scale_up_s'])}")
        return
    if not args:
        raise SystemExit(__doc__)
    for directory in args:
        summarize_dir(Path(directory))


if __name__ == "__main__":
    main()
