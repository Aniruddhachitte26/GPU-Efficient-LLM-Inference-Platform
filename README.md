# GPU-Efficient LLM Inference Platform

[![checks](https://github.com/Aniruddhachitte26/GPU-Efficient-LLM-Inference-Platform/actions/workflows/checks.yml/badge.svg)](https://github.com/Aniruddhachitte26/GPU-Efficient-LLM-Inference-Platform/actions/workflows/checks.yml)

A Kubernetes platform for serving large language models, built to answer two practical questions with
measurements: **what should an LLM service scale on, and how do you get the most out of one GPU?**

It serves Qwen2.5-1.5B-Instruct with llama.cpp on Kubernetes, monitors it with Prometheus and Grafana,
autoscales it with KEDA, benchmarks llama.cpp against vLLM on an NVIDIA T4, and compares ways to share
that GPU. Terraform creates the local platform. Terraform code for AWS EKS is included and tested offline,
but has not been run on AWS.

![Grafana panels during a traffic spike: waiting requests climb to 14, ready pods go from 1 to 3, and tokens per second rise](docs/demo.gif)

*A real spike test on the local cluster, replayed in Grafana at about 15× speed. The dashed line marks the
start of the spike.*

## Key results

| Question | Result |
|---|---|
| Queue depth or CPU as the scaling signal? | Under an 8× traffic spike, KEDA on queue depth reached full capacity in **27s, against 62s** for a CPU-based HPA |
| What does autoscaling gain over one fixed replica? | With KEDA: **+50% throughput and 68% lower median latency**, but worse p99 latency (61.9s vs. 46.9s) |
| vLLM or llama.cpp on a GPU? | About equal for one user; at 64 users vLLM delivers **2.2× the throughput** at half the median latency |
| Is quantization worth it? | Q4 is about **2× faster** for one user. Q8 accuracy stays within 0.4 points of FP16 |
| Should several servers share one GPU? | Not for one model at low load: one server was **2.6–3.1× faster** than four at 4–16 users. At 64 users they were about equal |

### Autoscaling under a traffic spike

![Ready pods over time: KEDA reaches three pods about 27 seconds after the spike starts, the CPU-based HPA after about 62 seconds](docs/charts/autoscaling.svg)

The CPU signal only says "busy", so the HPA adds one pod at a time. Queue depth shows how much work is
waiting, so KEDA asks for all three pods at once. Details: [Phase 3 summary](results/phase3/SUMMARY.md).

### vLLM vs. llama.cpp on one T4 (FP16, mean of 3 runs)

![Tokens per second by number of users: vLLM and llama.cpp are equal at one user, vLLM reaches 1,964 and llama.cpp 892 at 64 users](docs/charts/vllm-vs-llamacpp.svg)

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

### Sharing one GPU: time-slicing vs. NVIDIA MPS

![Total tokens per second at 4, 16 and 64 users: one server is far ahead at 4 and 16 users, all three setups are close at 64](docs/charts/gpu-sharing.svg)

| Total users | 1 server, p50 | 4 servers, time-slicing, p50 | 4 servers, MPS, p50 |
|---|---|---|---|
| 4 | **1.74s** | 4.52s | 5.24s |
| 16 | **2.72s** | 7.58s | 8.43s |
| 64 | 8.00s | 7.93s | **7.29s** |

One server handles all its requests as one batch. Four servers split them into smaller batches and use
2.6× the GPU memory. MPS was 9% faster than time-slicing at 64 users and 9–15% slower below that. These
are single runs, so the MPS differences are not conclusive. Details:
[Phase 6 summary](results/phase6/SUMMARY.md).

## Recommendations

| Situation | Choice |
|---|---|
| Autoscaling an LLM service | Scale on queue depth, not CPU |
| Many concurrent users on a GPU | vLLM, with Q8 if accuracy matters most or Q4 for the highest speed |
| One user, or no GPU | llama.cpp Q4 |
| One model on one GPU | One server that uses the whole GPU |
| Lowest worst-case latency under spikes | Autoscaling alone is not enough: route requests by queue length |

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
        share[gpu-sharing.py + k6] --> four[1 or 4 llama.cpp servers]
    end
    tf[Terraform] -- creates --> kind
    tf -. code only, not deployed .-> eks[AWS EKS with a T4 node]
```

- **Serving:** each llama.cpp pod has 2 CPUs, 2 GiB of memory and two request slots. Extra requests wait
  in the pod's queue, which is exported as a metric.
- **Autoscaling:** KEDA reads the number of waiting requests from Prometheus. A CPU-based HPA with the
  same limits and scaling behavior serves as the comparison.
- **GPU benchmarks:** a script starts one server on a T4, runs the same k6 load test at 1–64 users,
  then checks answer accuracy.
- **GPU sharing:** four servers on one T4, with time-slicing or MPS, against one server with the same total
  number of request slots.
- **Terraform:** one configuration for the local platform and one for EKS, where the GPU node is off by
  default and a separate budget alert stays in place after the cluster is deleted.

## Project status

| Phase | Scope | Status |
|---|---|---|
| 1 | llama.cpp serving on Kubernetes (kind) | ✅ Done |
| 2 | Prometheus/Grafana monitoring and k6 load tests | ✅ [Baseline](results/phase2/20261224-210650/SUMMARY.md) |
| 3 | KEDA queue-depth autoscaling vs. CPU-based HPA | ✅ [Results](results/phase3/SUMMARY.md) |
| 4 | vLLM vs. llama.cpp and quantization on a GPU | ✅ [Results](results/phase4/SUMMARY.md) |
| 5 | Terraform | ✅ Local platform created and destroyed; EKS code tested offline, not deployed |
| 6 | GPU time-slicing vs. NVIDIA MPS | ✅ [Results](results/phase6/SUMMARY.md) on a Kaggle T4, not on EKS |
| 7 | Findings and write-up | ✅ This page |

## Getting started

**Requirements:** Docker, [kind](https://kind.sigs.k8s.io), kubectl, Helm, [k6](https://k6.io), Python 3
and the Hugging Face CLI (`hf`). Terraform 1.9+ is needed only for the Terraform targets, and
[uv](https://docs.astral.sh/uv/) only for `make charts`. The autoscaling experiments run up to three 2-CPU pods next to the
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

```bash
make sharing-kaggle MODE=mps    # exclusive | timeslicing | mps
```

### Use Terraform

```bash
make tf-local-up    # kind cluster "llm-tf" with monitoring and autoscaling tools
make tf-local-down  # delete all of it
make eks-check      # validate and test the EKS code with a simulated AWS (no account needed)
```

The `eks-*` targets that create resources cost money: about $0.19 per hour for the cluster and CPU node, plus
about $0.24 (spot) or $0.54 (on-demand) for the GPU node, estimated for us-east-1 in December 2026.
Create the budget alert first (`make budget-up`) and run `make eks-down` after every session.

`make help` lists every target, and `make charts` redraws the charts from the raw results.

## Benchmark method

- **Identical requests:** same prompt, temperature 0, exactly 128 generated tokens, prompt caching off.
- **Pinned versions:** container images, Helm charts, GPU packages and model files are fixed by version,
  digest or checksum.
- **One variable at a time:** HPA and KEDA differ only in the metric they scale on. The FP16 server
  comparison uses the same model, GPU and request limits.
- **Checked on every push:** GitHub Actions validates the Terraform code, Kubernetes manifests and scripts.
- **Raw data included:** k6 output for every reported run is committed under [`results/`](results/).

## Repository layout

| Path | Contents |
|---|---|
| [`k8s/`](k8s/) | Deployment, Service, autoscalers, load-test job and GPU sharing manifests |
| [`monitoring/`](monitoring/) | Prometheus and Grafana configuration, dashboard |
| [`load-tests/`](load-tests/) | k6 scenarios: steady load and traffic spike |
| [`benchmarks/`](benchmarks/) | GPU benchmark and GPU sharing scripts, locked vLLM packages |
| [`terraform/`](terraform/) | Local platform, EKS cluster and AWS budget alert |
| [`docs/charts/`](docs/charts/) | Charts on this page |
| [`scripts/`](scripts/) | Setup, experiment runners and result summaries |
| [`results/`](results/) | Raw output and a written summary for each phase |

## Limitations

- The model is small (1.5B parameters) and every request uses one short prompt, so absolute numbers will
  differ for larger models and mixed traffic.
- Autoscaling was measured on a local CPU cluster. GPU results come from a T4 outside Kubernetes.
- The EKS configuration and its GPU sharing script have never been run on AWS. Offline tests can't show
  that AWS accepts them.
- GPU sharing was measured once per mode, with four copies of the same model. Different models sharing a GPU
  were not tested.
- Autoscaling did not improve p99 latency: requests already queued in a pod do not move to new pods.
  Fixing that needs queue-aware routing.

## License

[MIT](LICENSE)
