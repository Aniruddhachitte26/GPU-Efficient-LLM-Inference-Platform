| Mode | Servers | Users | Requests | Failed | Total tokens/s | Mean p50 | Worst p99 |
|---|---|---|---|---|---|---|---|
| mps | 4 | 4 | 48 | 0 | 96.5 | 5.24s | 5.97s |
| mps | 4 | 16 | 128 | 0 | 245.0 | 8.43s | 8.81s |
| mps | 4 | 64 | 576 | 0 | 1122.7 | 7.29s | 7.49s |

Percentiles are calculated per server: p50 is averaged over servers, p99 is the slowest server's.
