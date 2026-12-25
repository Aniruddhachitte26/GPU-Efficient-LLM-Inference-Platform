# Phase 2 baseline — 2026-12-24

One llama-server replica on kind (2 CPU / 2Gi, Guaranteed QoS), `--parallel 2`, `-t 2`,
Qwen2.5-1.5B-Instruct Q4_K_M. Every request: same prompt, 128 generated tokens (`ignore_eos`),
`cache_prompt: false`. Steady runs are 2 minutes each; the spike goes 2 → 16 users.

| Scenario | Requests | Failed | Latency p50 | Latency p95 | Latency p99 | Tokens/s |
|---|---|---|---|---|---|---|
| Steady, 1 user   | 41 | 0 | 2.85s  | 3.62s  | 3.90s  | 43.5 |
| Steady, 4 users  | 46 | 0 | 11.16s | 12.00s | 12.00s | 46.2 |
| Steady, 16 users | 58 | 0 | 44.71s | 44.85s | 44.87s | 46.0 |
| Spike, 2 → 16    | 76 | 0 | 44.91s | 48.83s | 49.16s | 45.1 |

`/health` during load: 345 checks, all 200, none slower than 1s. The liveness probe would not
restart a busy pod.

## Findings

- **One pod's throughput is flat at about 45 tokens/s.** It is close to that already at 1 user,
  so the 2 CPU cores are the limit, not concurrency.
- **Latency grows in step with the number of users.** p99 goes from 3.9s (1 user) to 12s (4 users)
  to 44.9s (16 users), roughly 4× the users for 4× the latency. Extra requests just wait in the
  queue (`llamacpp:requests_deferred`).
- **Only more replicas can bring latency down.** That makes queue depth the right signal for
  scaling. Phase 3 compares KEDA scaling on `requests_deferred` against a CPU-based HPA. CPU sits
  at its limit as soon as any request is running, so CPU usage can't tell 2 waiting requests from
  14.
- **The spike is the number to beat in Phase 3:** p99 49.2s with a single replica.
