#!/usr/bin/env python3
# /// script
# requires-python = ">=3.12"
# dependencies = ["matplotlib==3.10.8"]
# ///
"""Draw the README charts from the raw files in results/ into docs/charts/.

Run with `make charts`. uv installs the pinned matplotlib into a temporary environment.
"""
import importlib.util
import json
from pathlib import Path
from statistics import mean

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs/charts"
BLUE, ORANGE, AQUA = "#257de0", "#f47230", "#00b894"  # distinguishable with color blindness
INK, MUTED, GRID = "#191919", "#666666", "#e6e6e6"

# Reuse the k6 parser from Phase 3 (the "-" in the filename rules out a normal import).
spec = importlib.util.spec_from_file_location("phase3", ROOT / "scripts/summarize-phase3.py")
phase3 = importlib.util.module_from_spec(spec)
spec.loader.exec_module(phase3)

plt.rcParams.update({
    "font.family": "sans-serif", "font.sans-serif": ["Helvetica", "Arial", "DejaVu Sans"], "font.size": 11,
    "text.color": INK, "axes.labelcolor": MUTED, "xtick.color": MUTED, "ytick.color": MUTED,
    "axes.edgecolor": GRID, "axes.grid": True, "axes.grid.axis": "y", "grid.color": GRID, "axes.axisbelow": True,
    "axes.spines.top": False, "axes.spines.right": False, "axes.spines.left": False,
    "xtick.major.size": 0, "ytick.major.size": 0, "lines.linewidth": 2, "lines.solid_capstyle": "round",
    "svg.hashsalt": "charts",  # same data gives the same file, so git shows no false changes
})


def figure(title: str, subtitle: str, xlabel: str, ylabel: str):
    fig, ax = plt.subplots(figsize=(8, 4.2), layout="constrained")
    ax.set_title(f"{title}\n", loc="left", fontsize=14, fontweight="bold")
    ax.text(0, 1.03, subtitle, transform=ax.transAxes, color=MUTED)
    ax.set_xlabel(xlabel)
    ax.set_ylabel(ylabel)
    return fig, ax


def save(fig, name: str) -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    fig.savefig(OUT / f"{name}.svg", metadata={"Date": None})
    plt.close(fig)
    print(f"docs/charts/{name}.svg")


def autoscaling() -> None:
    fig, ax = figure("KEDA reaches full capacity sooner than the CPU-based HPA", "Ready pods during an 8× traffic spike, mean of 3 runs",
                     "Seconds after the spike starts", "Ready pods")
    seconds = range(-30, 111)
    for mode, name, color in (("keda", "KEDA, queue depth", BLUE), ("hpa", "HPA, CPU", ORANGE)):
        runs = []
        for log in sorted(ROOT.glob(f"results/phase3/{mode}/*/replicas-*.log")):
            rows = [line.split() for line in log.read_text().splitlines()]
            runs.append([(int(r[0]) - phase3.SPIKE_START_S, int(r[2]) if len(r) > 2 else 0) for r in rows])
        ready = [mean([n for t, n in run if t <= second][-1] for run in runs) for second in seconds]
        ax.step(seconds, ready, where="post", color=color, label=name)
    ax.axvline(0, color=MUTED, linewidth=1.5, linestyle=(0, (4, 2.7)))
    ax.text(-2, 3.05, "Spike starts", color=MUTED, ha="right")
    ax.set_ylim(0, 3.3)
    ax.set_yticks([0, 1, 2, 3])
    ax.set_xlim(-30, 110)
    ax.legend(frameon=True, edgecolor="none", framealpha=1, loc="lower right")
    save(fig, "autoscaling")


def servers() -> None:
    fig, ax = figure("vLLM pulls ahead as users increase", "Qwen2.5-1.5B FP16 on one T4, mean of 3 runs",
                     "Concurrent users", "Tokens per second")
    levels = [1, 2, 4, 8, 16, 32, 64]
    for server, name, color in (("vllm", "vLLM", BLUE), ("llamacpp", "llama.cpp", ORANGE)):
        # The first trial runs cover only two levels and are not part of the results.
        runs = [d for d in ROOT.glob(f"results/phase4/{server}-fp16/*/") if (d / "steady-64vu.txt").exists()]
        speed = [mean(phase3.parse_k6(d / f"steady-{n}vu.txt")["tokens_s"] for d in runs) for n in levels]
        ax.plot(levels, speed, color=color, marker="o", markersize=8, markeredgecolor="white", markeredgewidth=1.5)
        ax.annotate(f"{name}  {speed[-1]:,.0f}", (levels[-1], speed[-1]), (10, 0), textcoords="offset points", va="center")
    ax.set_xscale("log", base=2)
    ax.set_xticks(levels, [str(n) for n in levels])
    ax.set_xlim(0.9, 150)
    ax.set_ylim(0, 2200)
    ax.yaxis.set_major_formatter("{x:,.0f}")
    save(fig, "vllm-vs-llamacpp")


def sharing() -> None:
    fig, ax = figure("One server beats four sharing the GPU, until load is high",
                     "llama.cpp Q4 on one T4, all servers added together, 1 run each",
                     "Concurrent users in total", "Tokens per second")
    modes = (("exclusive", "1 server", BLUE), ("timeslicing", "4 servers, time-slicing", ORANGE),
             ("mps", "4 servers, MPS", AQUA))
    for i, (mode, name, color) in enumerate(modes):
        run = sorted(ROOT.glob(f"results/phase6/kaggle/{mode}/*/"))[-1]
        levels = json.loads((run / "run-info.json").read_text())["levels"]
        speed = [sum(phase3.parse_k6(f)["tokens_s"] for f in run.glob(f"steady-{n}vu-s*.txt")) for n in levels]
        bars = ax.bar([x + (i - 1) * 0.24 for x in range(len(levels))], speed, 0.22, color=color, label=name)
        ax.bar_label(bars, fmt="{:,.0f}", padding=3)
        ax.set_xticks(range(len(levels)), [str(n) for n in levels])
    ax.set_ylim(0, 1300)
    ax.yaxis.set_major_formatter("{x:,.0f}")
    ax.legend(frameon=True, edgecolor="none", framealpha=1, loc="upper left")
    save(fig, "gpu-sharing")


autoscaling()
servers()
sharing()
