| Server | Model | Users | Requests | Failed | p50 | p95 | p99 | Tokens/s | GPU memory |
|---|---|---|---|---|---|---|---|---|---|
| llamacpp | fp16 | 1 | 29 | 0 | 2.08s | 2.15s | 2.15s | 61.4 | 4041 MiB |
| llamacpp | fp16 | 2 | 40 | 0 | 3.14s | 3.21s | 3.21s | 81.3 | 4043 MiB |
| llamacpp | fp16 | 4 | 100 | 0 | 2.37s | 2.40s | 4.41s | 208.6 | 4045 MiB |
| llamacpp | fp16 | 8 | 176 | 0 | 2.61s | 2.64s | 7.27s | 361.6 | 4049 MiB |
| llamacpp | fp16 | 16 | 270 | 0 | 3.38s | 9.09s | 9.11s | 547.8 | 4063 MiB |
| llamacpp | fp16 | 32 | 384 | 0 | 5.31s | 5.37s | 5.37s | 769.9 | 4067 MiB |
| llamacpp | fp16 | 64 | 448 | 0 | 8.45s | 11.30s | 11.87s | 923.9 | 4075 MiB |
