| Mode | Servers | Users | Requests | Failed | Total tokens/s | Mean p50 | Worst p99 |
|---|---|---|---|---|---|---|---|
| timeslicing | 4 | 4 | 56 | 0 | 113.2 | 4.52s | 4.66s |
| timeslicing | 4 | 16 | 128 | 0 | 270.6 | 7.58s | 7.82s |
| timeslicing | 4 | 64 | 512 | 0 | 1034.6 | 7.93s | 8.25s |

Percentiles are calculated per server: p50 is averaged over servers, p99 is the slowest server's.
