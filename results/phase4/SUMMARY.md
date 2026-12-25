# Phase 4: vLLM vs. llama.cpp and quantization on one T4 GPU (2026-12-25)

**Question.** On the same GPU, which server handles concurrent users better, and what do smaller
(quantized) models gain in speed and lose in answer quality?

**Short answer.** With the same FP16 model, vLLM and llama.cpp are about equal for one user, but at
64 users vLLM delivers 2.2× the throughput with half the median latency. Quantizing to Q4 roughly
doubles single-user speed. Q8 costs almost no measurable accuracy.

## Setup

| | |
|---|---|
| GPU | One Tesla T4 (15,360 MiB), Kaggle, driver 580.178.04 |
| Model | Qwen2.5-1.5B-Instruct |
| llama.cpp | build b12004 (CUDA 12.8), the same build as Phases 1–3 |
| vLLM | 0.32.0 (CUDA 12.9) |
| Load | k6, 1–64 users sending requests back to back, 60 s per level, 128 generated tokens per request |
| Server limits | 64 concurrent requests, 512 tokens each, prompt caching off |
| Runs | FP16: 3 per server. Q8 and Q4: 1 per server |

| Precision | llama.cpp format | vLLM format |
|---|---|---|
| FP16 | GGUF FP16 | original weights |
| Q8 | GGUF Q8_0 | GPTQ-Int8 |
| Q4 | GGUF Q4_K_M | AWQ (4-bit) |

FP16 is the only like-for-like server comparison. At Q8 and Q4 the two servers use different
quantization methods, so those rows compare complete setups, not just servers.

## Results

No requests failed in any run.

### Server comparison (FP16, mean of 3 runs)

| Users | llama.cpp tokens/s | vLLM tokens/s | vLLM / llama.cpp | llama.cpp p50 / p99 | vLLM p50 / p99 |
|---|---|---|---|---|---|
| 1 | 60.6 | 57.3 | 0.9× | 2.11s / 2.19s | 2.27s / 2.74s |
| 2 | 75.9 | 125.2 | 1.6× | 3.39s / 3.55s | 2.00s / 2.91s |
| 4 | 205.2 | 243.9 | 1.2× | 2.41s / 4.40s | 2.09s / 2.14s |
| 8 | 356.3 | 454.8 | 1.3× | 2.66s / 5.79s | 2.25s / 2.27s |
| 16 | 560.2 | 821.7 | 1.5× | 3.42s / 7.25s | 2.49s / 2.53s |
| 32 | 761.3 | 1,234.8 | 1.6× | 5.37s / 5.42s | 3.32s / 3.36s |
| **64** | **892.3** | **1,963.7** | **2.2×** | **8.51s / 13.80s** | **4.13s / 4.21s** |

### Quantization: throughput (tokens/s)

| Setup | 1 user | 8 users | 64 users | 64 users vs. FP16 |
|---|---|---|---|---|
| llama.cpp FP16 | 60.6 | 356.3 | 892.3 | — |
| llama.cpp Q8 | 97.6 | 387.4 | 984.2 | +10% |
| llama.cpp Q4 | 131.5 | 387.5 | 1,035.2 | +16% |
| vLLM FP16 | 57.3 | 454.8 | 1,963.7 | — |
| vLLM Q8 | 102.4 | 708.3 | 2,149.5 | +9% |
| **vLLM Q4** | **130.2** | **936.6** | **2,587.9** | **+32%** |

### Quantization: accuracy and memory

Accuracy is the share of the 1,172 ARC-Challenge test questions (multiple-choice science) answered
correctly, at temperature 0.

| Setup | Correct | Accuracy | GPU memory |
|---|---|---|---|
| llama.cpp FP16 | 882 | 75.3% | 4,075 MiB in use at 64 users |
| llama.cpp Q8 | 882 | 75.3% | 2,665 MiB in use at 64 users |
| llama.cpp Q4 | 877 | 74.8% | 2,037 MiB in use at 64 users |
| vLLM FP16 | 881 | 75.2% | 2.98 GiB for the model |
| vLLM Q8 | 877 | 74.8% | 1.74 GiB for the model |
| vLLM Q4 | 857 | 73.1% | 1.10 GiB for the model |

The memory columns are not comparable between servers. vLLM reserves about 13.5 GiB at startup
whatever the model size, so its table entry is the model's own size from the server log.

## Findings

1. **The server matters once there is concurrency.** At one user the two are about equal. From 16
   users vLLM leads by 1.5× or more, and at 64 users by 2.2×. Its throughput was still rising at 64
   users, the configured limit, so its maximum was not reached.
2. **vLLM's latency is more predictable.** At 64 users its p99 is within 2% of its median (4.21s vs.
   4.13s). llama.cpp's p99 is 62% above its median (13.80s vs. 8.51s).
3. **Quantization helps most at low concurrency.** Q4 is about 2× faster than FP16 for one user on both
   servers. At 64 users the gain falls to 32% on vLLM and 16% on llama.cpp.
4. **Q8 kept accuracy; vLLM's Q4 probably lost a little.** Q8 is within 0.4 points of FP16 on both servers.
   vLLM Q4 (AWQ) scored 2.1 points lower: it lost 59 questions that FP16 got right and gained 35.
   llama.cpp Q4 lost 41 and gained 36, which is no clear difference.
5. **llama.cpp starts faster.** It was ready in 36–45s, against 150–159s for vLLM, which matters when
   autoscaling adds replicas.

## Recommendation

| Situation | Choice | Why |
|---|---|---|
| Many concurrent users | vLLM Q4 | highest throughput: 2.9× llama.cpp FP16 at 64 users |
| Many users, accuracy first | vLLM Q8 | accuracy close to FP16, and faster than FP16 at every level tested |
| One user, small or CPU-only machine | llama.cpp Q4 | matches vLLM Q4 for one user, starts faster, also runs without a GPU |

## Limitations

- **Q8 and Q4 speeds are single runs.** Repeated FP16 runs with 2 or more users stayed within about 7% of
  their mean, so gaps of that size, such as vLLM's +9% from Q8 at 64 users, are not conclusive.
- **One vLLM FP16 run was slow at one user** (43.3 tokens/s, against about 65 in the others), which pulls
  that mean down.
- **llama.cpp FP16 was slow at 2 users in all three runs**, with higher latency than at 4 users. The cause
  was not investigated.
- **One short prompt and a fixed output length.** Real traffic varies in both.
- **One accuracy test.** ARC-Challenge does not cover long answers, reasoning steps or code.
- **One GPU type.** The T4 is an older GPU without bfloat16, and vLLM reported that FlashAttention 2 is
  unavailable on it. Newer GPUs may give a different gap.

## Reproduce

Needs the Kaggle CLI, an API token in `~/.kaggle/access_token`, and an account with GPU access.

```bash
LEVELS="1 2 4 8 16 32 64" bash scripts/run-kaggle.sh vllm fp16    # llamacpp|vllm, fp16|q8|q4
python3 scripts/summarize-phase4.py --mean results/phase4/vllm-fp16/<timestamp>
```

All seven levels for every setup are in [report-tables.md](report-tables.md). Raw k6 output, the exact
server command and per-question answers are in `<server>-<precision>/<timestamp>/`. Folders with only
`steady-1vu.txt` and `steady-4vu.txt` are the first trial runs and are not used in the tables.
