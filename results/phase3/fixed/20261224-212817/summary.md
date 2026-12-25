## fixed — 20261224-212817

| Run | Requests | Failed | p50 | p95 | p99 | Tokens/s | Max ready pods | Replica-min | 1st scale-up* | 2nd pod ready* |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 77 | 0 | 44.2s | 45.4s | 45.7s | 46.6 | 1 | 3.8 | — | — |
| 2 | 76 | 0 | 44.2s | 49.4s | 49.8s | 45.1 | 1 | 3.8 | — | — |
| 3 | 76 | 0 | 44.6s | 45.2s | 45.2s | 46.1 | 1 | 3.7 | — | — |
| **mean** | 76 | 0 | 44.3s | 46.7s | 46.9s | 45.9 | 1 | 3.7 | — | — |

\* seconds after the spike starts (negative = scaled up before the spike).

