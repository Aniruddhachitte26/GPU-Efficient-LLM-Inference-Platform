## fixed — 20261224-212817

| Run | Requests | Failed | p50 | p95 | p99 | Tokens/s | Max ready pods | Replica-min | 1st scale-up* | 2nd pod ready* |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 77 | 0 | 44.2s | 45.4s | 45.7s | 46.6 | 1 | 3.8 | — | — |
| 2 | 76 | 0 | 44.2s | 49.4s | 49.8s | 45.1 | 1 | 3.8 | — | — |
| 3 | 76 | 0 | 44.6s | 45.2s | 45.2s | 46.1 | 1 | 3.7 | — | — |
| **mean** | 76 | 0 | 44.3s | 46.7s | 46.9s | 45.9 | 1 | 3.7 | — | — |

\* seconds after the spike starts (negative = scaled up before the spike).

## hpa — 20261224-214052

| Run | Requests | Failed | p50 | p95 | p99 | Tokens/s | Max ready pods | Replica-min | 1st scale-up* | 2nd pod ready* |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 101 | 0 | 18.4s | 62.0s | 68.0s | 64.1 | 3 | 8.8 | 0s | 5s |
| 2 | 98 | 0 | 18.4s | 56.3s | 64.0s | 62.2 | 3 | 8.2 | 16s | 21s |
| 3 | 98 | 0 | 14.1s | 62.0s | 64.0s | 60.5 | 3 | 8.6 | 15s | 26s |
| **mean** | 99 | 0 | 17.0s | 60.1s | 65.3s | 62.3 | 3 | 8.5 | 10s | 17s |

\* seconds after the spike starts (negative = scaled up before the spike).

## keda — 20261224-215747

| Run | Requests | Failed | p50 | p95 | p99 | Tokens/s | Max ready pods | Replica-min | 1st scale-up* | 2nd pod ready* |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 109 | 0 | 19.2s | 56.3s | 69.0s | 68.5 | 3 | 9.0 | 15s | 25s |
| 2 | 109 | 0 | 7.9s | 54.1s | 55.6s | 68.1 | 3 | 9.2 | 16s | 21s |
| 3 | 110 | 0 | 15.1s | 55.2s | 61.0s | 70.2 | 3 | 8.8 | 16s | 21s |
| **mean** | 109 | 0 | 14.1s | 55.2s | 61.9s | 68.9 | 3 | 9.0 | 16s | 22s |

\* seconds after the spike starts (negative = scaled up before the spike).

