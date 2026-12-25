| Server | Model | Users | Requests | Failed | p50 | p95 | p99 | Tokens/s | GPU memory |
|---|---|---|---|---|---|---|---|---|---|
| llamacpp | fp16 | 1 | 28 | 0 | 2.16s | 2.24s | 2.25s | 59.2 | 4041 MiB |
| llamacpp | fp16 | 2 | 36 | 0 | 3.39s | 3.52s | 3.52s | 75.0 | 4043 MiB |
| llamacpp | fp16 | 4 | 96 | 0 | 2.42s | 2.44s | 4.39s | 204.4 | 4043 MiB |
| llamacpp | fp16 | 8 | 176 | 0 | 2.64s | 4.71s | 5.00s | 359.8 | 4049 MiB |
| llamacpp | fp16 | 16 | 272 | 0 | 3.40s | 6.16s | 6.17s | 573.9 | 4061 MiB |
| llamacpp | fp16 | 32 | 384 | 0 | 5.36s | 5.39s | 5.39s | 763.4 | 4065 MiB |
| llamacpp | fp16 | 64 | 448 | 0 | 8.48s | 13.98s | 14.57s | 883.7 | 4075 MiB |
