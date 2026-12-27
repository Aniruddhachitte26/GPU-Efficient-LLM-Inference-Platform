# Phase 6: sharing one T4 GPU between model servers (2026-12-26)

**Question.** If four model servers share one GPU, how much speed is lost compared with one server,
and does NVIDIA MPS do better than time-slicing?

**Short answer.** At 4 and 16 users, one server is 2.6–3.1× faster than four sharing the GPU, with either
method. At 64 users the total speed is about equal: MPS was 9% ahead of time-slicing, in a single run.

## Setup

| | |
|---|---|
| GPU | One Tesla T4 on Kaggle, driver 580.178.04, outside Kubernetes |
| Model and server | Qwen2.5-1.5B-Instruct Q4_K_M, llama.cpp b12004 |
| Load | k6, users sending requests back to back, 60 s per level, 128 generated tokens per request |
| Runs | 1 per mode |

| Mode | Servers | Slots per server | How the GPU is shared |
|---|---|---|---|
| exclusive | 1 | 64 | not shared (control) |
| timeslicing | 4 | 16 | the servers take turns (CUDA default) |
| mps | 4 | 16 | the servers can run at the same time, each limited to 25% of compute and memory |

The number of users is the total over all servers. The MPS limits follow the defaults of NVIDIA's
Kubernetes device plugin.

## Results

No requests failed.

| Users | Mode | Total tokens/s | vs. exclusive | p50 | p99 |
|---|---|---|---|---|---|
| 4 | exclusive | **293.8** | — | 1.74s | 1.80s |
| 4 | timeslicing | 113.2 | −61% | 4.52s | 4.66s |
| 4 | mps | 96.5 | −67% | 5.24s | 5.97s |
| 16 | exclusive | **747.9** | — | 2.72s | 2.76s |
| 16 | timeslicing | 270.6 | −64% | 7.58s | 7.82s |
| 16 | mps | 245.0 | −67% | 8.43s | 8.81s |
| 64 | exclusive | 1,023.5 | — | 8.00s | 8.46s |
| 64 | timeslicing | 1,034.6 | +1% | 7.93s | 8.25s |
| 64 | mps | **1,122.7** | +10% | 7.29s | 7.49s |

With four servers, p50 is the mean of the servers' values and p99 is the slowest server's.

| Mode | GPU memory in use, 64 users | Time until all servers were ready |
|---|---|---|
| exclusive | 2,037 MiB | 92s |
| timeslicing | 5,435 MiB | 118s |
| mps | 5,199 MiB | 134s |

## Findings

1. **For one model, one server beats four at low and medium load.** A server processes its requests as
   one batch. Splitting the users over four servers makes four small batches. The numbers fit this: four
   time-sliced servers with 1 user each reached 113 tokens/s in total, close to one server with 1 user in
   Phase 4 (131.5).
2. **MPS was 9–15% slower than time-slicing at 4 and 16 users and 9% faster at 64.** The 25% compute
   limit may explain the low-load result, but this was not tested.
3. **Sharing was fair.** In both shared modes the four servers were within 1% of each other.
4. **Sharing costs memory.** Four servers used about 2.6× as much, because each loads its own model.

## Recommendation

Use one server per GPU for one model. Sharing makes sense when the servers must be separate, for example
different models or teams. This test did not cover that case.

## Limitations

- **Single runs.** The differences between MPS and time-slicing (9–15%) need repeats to be conclusive.
- **Not measured on Kubernetes.** The EKS version (`scripts/run-eks-sharing.sh`) has not been run.
- **Shared CPU.** The servers and k6 also shared the machine's CPU, which may slow the four-server modes.
- **One small model, one short prompt, one GPU type.**

## Reproduce

```bash
make sharing-kaggle MODE=exclusive     # or timeslicing, mps
python3 scripts/summarize-phase6.py results/phase6/kaggle/*/*/
```
