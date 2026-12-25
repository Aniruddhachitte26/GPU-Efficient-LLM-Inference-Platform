## hpa — 20261224-214052

| Run | Requests | Failed | p50 | p95 | p99 | Tokens/s | Max ready pods | Replica-min | 1st scale-up* | 2nd pod ready* |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 101 | 0 | 18.4s | 62.0s | 68.0s | 64.1 | 3 | 8.8 | 0s | 5s |
| 2 | 98 | 0 | 18.4s | 56.3s | 64.0s | 62.2 | 3 | 8.2 | 16s | 21s |
| 3 | 98 | 0 | 14.1s | 62.0s | 64.0s | 60.5 | 3 | 8.6 | 15s | 26s |
| **mean** | 99 | 0 | 17.0s | 60.1s | 65.3s | 62.3 | 3 | 8.5 | 10s | 17s |

\* seconds after the spike starts (negative = scaled up before the spike).

