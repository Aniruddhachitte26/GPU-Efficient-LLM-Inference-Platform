## keda — 20261224-215747

| Run | Requests | Failed | p50 | p95 | p99 | Tokens/s | Max ready pods | Replica-min | 1st scale-up* | 2nd pod ready* |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 109 | 0 | 19.2s | 56.3s | 69.0s | 68.5 | 3 | 9.0 | 15s | 25s |
| 2 | 109 | 0 | 7.9s | 54.1s | 55.6s | 68.1 | 3 | 9.2 | 16s | 21s |
| 3 | 110 | 0 | 15.1s | 55.2s | 61.0s | 70.2 | 3 | 8.8 | 16s | 21s |
| **mean** | 109 | 0 | 14.1s | 55.2s | 61.9s | 68.9 | 3 | 9.0 | 16s | 22s |

\* seconds after the spike starts (negative = scaled up before the spike).

