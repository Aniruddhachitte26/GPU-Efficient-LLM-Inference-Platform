# Phase 3: KEDA queue-depth autoscaling vs. CPU-based HPA (2026-12-24)

**Setup.** kind, one 10-CPU node. llama-server pods have 2 CPU / 2Gi each, `--parallel 2`, Qwen2.5-1.5B Q4_K_M.

**Load.** `spike.js` runs 2 users for 30s, then 16 users for 2 min, then back to 2. Every request
generates 128 tokens. k6 runs **inside the cluster** and opens a new connection per request, so the
Service spreads traffic across all ready pods.

**Runs.** 3 runs per mode, each starting from 1 ready pod.

| Mode | What sets the replica count |
|---|---|
| fixed | nothing: 1 pod (control) |
| hpa | CPU > 70% of the request, 1–3 pods (`k8s/autoscaling/hpa-cpu.yaml`) |
| keda | `sum(llamacpp:requests_deferred)` / 2, 1–3 pods (`k8s/autoscaling/keda-scaledobject.yaml`) |

HPA and KEDA use the same min/max and the same scale-up/scale-down `behavior`; only the metric differs.

## Results (mean of 3 runs, 0 failed requests in all 9 runs)

| Mode | Requests done | Tokens/s | p50 | p95 | p99 | Time to 3 ready pods* | Replica-min |
|---|---|---|---|---|---|---|---|
| fixed | 76 | 45.9 | 44.3s | 46.7s | 46.9s | — | 3.7 |
| hpa | 99 | 62.3 | 17.0s | 60.1s | 65.3s | 62s (51, 67, 67) | 8.5 |
| **keda** | **109** | **68.9** | **14.1s** | **55.2s** | **61.9s** | **27s (25, 21, 36)** | 9.0 |

\* seconds after the spike starts. Per-run tables are in `report-tables.md`. Raw k6 output and replica
logs (every 5s) are in `<mode>/<timestamp>/`.

## Findings

1. **KEDA reaches full capacity 2.3× faster than the HPA (27s vs. 62s).** It sees 14 waiting requests
   and asks for 3 pods in one step (14 / 2 = 7, capped at 3). CPU only says "busy" (about 98% at any
   load), so the HPA adds 1 pod, waits for new CPU data, then adds another.
2. **Getting capacity sooner means more work done.** Compared with the HPA, KEDA served 10% more requests and
   gave 11% higher throughput and 17% lower p50 latency. Compared with one fixed pod, KEDA gave
   +50% throughput and **68% lower p50** (44.3s → 14.1s).
3. **The worst-case latency (p99) got worse with autoscaling, under both HPA and KEDA.** In the first seconds
   of the spike, about 14 requests queue **inside pod 1**. llama.cpp's queue is per pod, so those
   requests never move to the new pods and wait out pod 1's whole backlog. The Service also picks pods at
   random, not by queue length. KEDA's p99 is 5% lower than the HPA's, which is within run-to-run noise
   (HPA 64–68s, KEDA 56–69s). Fixing the tail needs queue-aware routing, not faster scaling.
4. **This test shows no cost difference.** Both modes hold 3 pods for the whole spike and scale
   down only after the run ends (60s stabilization). The cost question, whether the HPA over-provisions at
   low traffic because CPU maxes out with even 1–2 requests, needs a steady low-traffic test.

## Resume line (measured)

> Implemented KEDA queue-depth autoscaling for an LLM service on Kubernetes; under an 8× traffic spike
> it reached full capacity 2.3× faster than CPU-based HPA (27s vs. 62s), cutting median latency 68%
> and raising throughput 50% over a fixed replica.
