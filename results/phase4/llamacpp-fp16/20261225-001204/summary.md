| Server | Model | Users | Requests | Failed | p50 | p95 | p99 | Tokens/s | GPU memory |
|---|---|---|---|---|---|---|---|---|---|
| llamacpp | fp16 | 1 | 29 | 0 | 2.08s | 2.17s | 2.18s | 61.2 | 4041 MiB |
| llamacpp | fp16 | 2 | 34 | 0 | 3.63s | 3.89s | 3.91s | 71.3 | 4043 MiB |
| llamacpp | fp16 | 4 | 96 | 0 | 2.44s | 2.46s | 4.40s | 202.7 | 4045 MiB |
| llamacpp | fp16 | 8 | 168 | 0 | 2.72s | 5.08s | 5.11s | 347.4 | 4049 MiB |
| llamacpp | fp16 | 16 | 272 | 0 | 3.49s | 6.47s | 6.48s | 558.8 | 4061 MiB |
| llamacpp | fp16 | 32 | 352 | 0 | 5.45s | 5.48s | 5.49s | 750.5 | 4065 MiB |
| llamacpp | fp16 | 64 | 448 | 0 | 8.61s | 14.34s | 14.96s | 869.3 | 4075 MiB |
