# GPU-Efficient LLM Inference Platform

A Kubernetes platform for serving large language models, built to answer two practical questions with
measurements: **what should an LLM service scale on, and how do you get the most out of one GPU?**

It serves Qwen2.5-1.5B-Instruct with llama.cpp on Kubernetes, monitors it with Prometheus and Grafana,
autoscales it with KEDA, and benchmarks llama.cpp against vLLM on an NVIDIA T4.

## Key results

| Question | Result |
|---|---|
| Queue depth or CPU as the scaling signal? | Under an 8× traffic spike, KEDA on queue depth reached full capacity in **27s, against 62s** for a CPU-based HPA |
| What does autoscaling gain over one fixed replica? | With KEDA: **+50% throughput and 68% lower median latency**, but worse p99 latency (61.9s vs. 46.9s) |
| vLLM or llama.cpp on a GPU? | About equal for one user; at 64 users vLLM delivers **2.2× the throughput** at half the median latency |
| Is quantization worth it? | Q4 is about **2× faster** for one user. Q8 accuracy stays within 0.4 points of FP16 |

### vLLM vs. llama.cpp on one T4 (FP16, mean of 3 runs)

| Concurrent users | llama.cpp tokens/s | vLLM tokens/s | llama.cpp p99 | vLLM p99 |
|---|---|---|---|---|
| 1 | 61 | 57 | 2.2s | 2.7s |
| 8 | 356 | 455 | 5.8s | 2.3s |
| 16 | 560 | 822 | 7.3s | 2.5s |
| 32 | 761 | 1,235 | 5.4s | 3.4s |
| 64 | 892 | **1,964** | 13.8s | **4.2s** |

### Quantization on the same GPU

| Precision | llama.cpp tokens/s, 64 users | vLLM tokens/s, 64 users | llama.cpp accuracy | vLLM accuracy |
|---|---|---|---|---|
| FP16 | 892 | 1,964 | 75.3% | 75.2% |
| Q8 | 984 | 2,150 | 75.3% | 74.8% |
| Q4 | 1,035 | **2,588** | 74.8% | 73.1% |

Accuracy is measured on the 1,172 ARC-Challenge test questions. Q8 and Q4 speeds are single runs.
The [Phase 4 summary](results/phase4/SUMMARY.md) covers the method and limitations.

## Architecture

```mermaid
flowchart LR
    k6[k6 load test] --> svc[Service]
    subgraph kind[Local Kubernetes cluster - kind]
        svc --> pods[llama.cpp pods, 1 to 3]
        pods -- queue depth and speed --> prom[Prometheus]
        prom --> graf[Grafana dashboard]
        prom --> keda[KEDA]
        keda -- sets replica count --> pods
    end
    subgraph kaggle[Kaggle T4 GPU]
        bench[gpu-bench.py + k6] --> engines[vLLM or llama.cpp]
    end
```

- **Serving:** each llama.cpp pod has 2 CPUs, 2 GiB of memory and two request slots. Extra requests wait
  in the pod's queue, which is exported as a metric.
- **Autoscaling:** KEDA reads the number of waiting requests from Prometheus. A CPU-based HPA with the
  same limits and scaling behavior serves as the comparison.
- **GPU benchmarks:** a script starts one server on a T4, runs the same k6 load test at 1–64 users,
  then checks answer accuracy.

## Project status

| Phase | Scope | Status |
|---|---|---|
| 1 | llama.cpp serving on Kubernetes (kind) | ✅ Done |
| 2 | Prometheus/Grafana monitoring and k6 load tests | ✅ [Baseline](results/phase2/20261224-210650/SUMMARY.md) |
| 3 | KEDA queue-depth autoscaling vs. CPU-based HPA | ✅ [Results](results/phase3/SUMMARY.md) |
| 4 | vLLM vs. llama.cpp and quantization on a GPU | ✅ [Results](results/phase4/SUMMARY.md) |
| 5 | Terraform for AWS EKS | Planned |
| 6 | GPU time-slicing vs. NVIDIA MPS on EKS | Planned |
| 7 | Findings and write-up | Planned |

## Getting started

**Requirements:** Docker, [kind](https://kind.sigs.k8s.io), kubectl, Helm, [k6](https://k6.io), Python 3
and the Hugging Face CLI (`hf`). The autoscaling experiments run up to three 2-CPU pods next to the
monitoring stack; they were run on a 10-CPU node.

### Serve the model

```bash
make model          # download the model (Q4 GGUF) into models/
make cluster-up     # create the kind cluster
make deploy         # deploy llama.cpp and wait until it is ready
make port-forward   # expose it on localhost:8080 (leave running)
make test           # in a second terminal: health check and one chat request
```

### Monitor and load-test

```bash
make monitoring-up  # install Prometheus, Grafana and the dashboard
make grafana        # open on localhost:3000 (prints the password)
make baseline       # 1, 4 and 16 users, then a traffic spike
```

### Compare autoscalers

```bash
make autoscaling-up # install KEDA and metrics-server
make phase3         # fixed vs. HPA vs. KEDA, 3 runs each (about 1 hour)
make phase3-report  # print the comparison table
```

### Run the GPU benchmarks

These run on a free Kaggle T4. They need the Kaggle CLI (`uv tool install kaggle`), an API token saved in
`~/.kaggle/access_token`, and a Kaggle account with GPU access.

```bash
LEVELS="1 2 4 8 16 32 64" bash scripts/run-kaggle.sh vllm fp16   # llamacpp|vllm, fp16|q8|q4
```

`make help` lists every target.

## Benchmark method

- **Identical requests:** same prompt, temperature 0, exactly 128 generated tokens, prompt caching off.
- **Pinned versions:** container images, Helm charts, GPU packages and model files are fixed by version,
  digest or checksum.
- **One variable at a time:** HPA and KEDA differ only in the metric they scale on. The FP16 server
  comparison uses the same model, GPU and request limits.
- **Raw data included:** k6 output for every reported run is committed under [`results/`](results/).

## Repository layout

| Path | Contents |
|---|---|
| [`k8s/`](k8s/) | Deployment, Service, autoscalers and the in-cluster load-test job |
| [`monitoring/`](monitoring/) | Prometheus and Grafana configuration, dashboard |
| [`load-tests/`](load-tests/) | k6 scenarios: steady load and traffic spike |
| [`benchmarks/`](benchmarks/) | GPU benchmark script and locked vLLM packages |
| [`scripts/`](scripts/) | Setup, experiment runners and result summaries |
| [`results/`](results/) | Raw output and a written summary for each phase |

## Limitations

- The model is small (1.5B parameters) and every request uses one short prompt, so absolute numbers will
  differ for larger models and mixed traffic.
- Autoscaling was measured on a local CPU cluster. GPU results come from a single T4 outside Kubernetes.
- Autoscaling did not improve p99 latency: requests already queued in a pod do not move to new pods.
  Fixing that needs queue-aware routing.

## License

[MIT](LICENSE)
