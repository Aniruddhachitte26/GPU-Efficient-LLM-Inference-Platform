| Mode | Servers | Users | Requests | Failed | Total tokens/s | Mean p50 | Worst p99 |
|---|---|---|---|---|---|---|---|
| exclusive | 1 | 4 | 140 | 0 | 293.8 | 1.74s | 1.80s |
| exclusive | 1 | 16 | 365 | 0 | 747.9 | 2.72s | 2.76s |
| exclusive | 1 | 64 | 512 | 0 | 1023.5 | 8.00s | 8.46s |

Percentiles are calculated per server: p50 is averaged over servers, p99 is the slowest server's.
