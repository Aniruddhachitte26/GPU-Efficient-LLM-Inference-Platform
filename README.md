# GPU-Efficient LLM Inference Platform

Kubernetes LLM serving platform with queue-depth autoscaling and GPU sharing benchmarks.

## Status

| Phase | Description | Status |
|---|---|---|
| 1 | llama.cpp + Qwen2.5-1.5B on Kubernetes (kind) | ✅ Done |
| 2 | Prometheus/Grafana monitoring + k6 load tests | ✅ Done — [baseline](results/phase2/20261224-210650/SUMMARY.md) |
| 3 | KEDA queue-depth autoscaling vs. CPU-based HPA | ✅ Done — [results](results/phase3/SUMMARY.md) |
| 4 | vLLM vs. llama.cpp + quantization benchmarks | ⏳ |
| 5 | Terraform for AWS EKS | ⏳ |
| 6 | GPU time-slicing vs. NVIDIA MPS on EKS | ⏳ |
| 7 | Findings and write-up | ⏳ |
