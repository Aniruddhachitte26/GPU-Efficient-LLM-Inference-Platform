# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

A Kubernetes LLM serving platform built in phases (see the README status table): llama.cpp serving Qwen2.5-1.5B (GGUF, Q4_K_M) on a local kind cluster, Prometheus/Grafana monitoring and k6 load tests, then queue-depth autoscaling (KEDA vs. CPU HPA), vLLM/quantization benchmarks, and Terraform/EKS with GPU sharing (time-slicing vs. MPS). Phases 1–2 exist in code; `terraform/`, `benchmarks/`, `docs/` are still placeholders. The README status table may lag behind the commits.

There is no application code, build, or unit-test suite. The repo is infrastructure (manifests, Helm values, shell scripts) plus k6 load tests. The goal is **reproducible benchmarks**, and most design choices follow from that.

## Commands

All workflows go through the Makefile (`make help` lists targets). Typical order:

```bash
make model          # hf download the GGUF into models/ (gitignored, required before cluster-up)
make run-local      # optional: run llama-server in plain Docker on :8080, no k8s
make cluster-up     # kind cluster "llm" with models/ mounted into the node
make deploy         # kubectl apply -f k8s/base/ and wait for rollout
make port-forward   # svc/llama-server -> localhost:8080 (leave running)
make test           # smoke test: /health, one chat completion, queue metrics

make monitoring-up  # kube-prometheus-stack (pinned) + ServiceMonitor + Grafana dashboard
make grafana        # localhost:3000, prints admin password
make prometheus     # localhost:9090

make load-steady VUS=8          # single k6 steady run (needs port-forward)
make load-spike                 # 2 -> 16 VU spike
make baseline                   # full Phase 2 run -> results/phase2/<timestamp>/
```

Run one k6 test directly with env overrides: `k6 run -e VUS=4 -e DURATION=30s -e MAX_TOKENS=64 load-tests/steady.js` (also `BASE_URL`, and `LOW_VUS`/`HIGH_VUS` for spike.js). `run-baseline.sh` takes `PORT`, `DURATION`, `LEVELS` (default `"1 4 16"`), starts its own port-forward if needed, and logs `/health` every 2s with a 3s timeout (the same as the liveness probe) to check whether a busy pod would be killed.

## Architecture and how the pieces connect

- **Model delivery:** the GGUF is never baked into an image. `models/` on the host → kind `extraMounts` → node `/models` → pod `hostPath` `/models`. `kind/kind-config.yaml` is a template. `scripts/create-cluster.sh` replaces `__MODELS_DIR__` with the absolute path and writes `kind/kind-config.generated.yaml` (gitignored). Changing the mount means recreating the cluster.
- **Serving (`k8s/base/`):** one `llama-server` Deployment in namespace `llm`, plus a Service (port 80 → named port `http` 8080). Files are numbered for apply order. Settings that matter for benchmarks:
  - `--parallel 2`: two concurrent slots. Extra requests queue and show up as `llamacpp:requests_deferred`. That metric is the queue-depth signal planned for KEDA autoscaling in Phase 3.
  - `-t 2` matches the CPU limit, to avoid CFS throttling.
  - requests equal limits (2 CPU / 2Gi), giving Guaranteed QoS.
  - `--metrics` exposes `/metrics`.
  - A startup probe allows up to 5 minutes for the model to load.
- **Pinned versions, duplicated on purpose. Keep them in sync:**
  - The llama.cpp image digest appears in both `k8s/base/10-deployment.yaml` and `scripts/run-local.sh`.
  - The model filename appears in the Makefile (`MODEL_FILE`), `run-local.sh`, and the Deployment args.
  - The kube-prometheus-stack chart version is pinned in `monitoring/CHART_VERSION`. `setup-monitoring.sh` writes it on the first run and reads it after that.
- **Monitoring (`monitoring/`):** Helm release `kps` in namespace `monitoring`, so resources are named `kps-grafana`, `kps-prometheus`, and so on. Values are trimmed for a laptop: no alertmanager, no default rules, kind control-plane scrapes disabled, 10s scrape interval. `serviceMonitorSelectorNilUsesHelmValues: false` lets Prometheus pick up the `llama-server` ServiceMonitor in the `llm` namespace. That ServiceMonitor selects on `app: llama-server` and scrapes the port named `http`. The Grafana dashboard is a ConfigMap labeled `grafana_dashboard: "1"`, loaded by the Grafana sidecar. Edit the JSON inside that YAML. PromQL filters on `namespace="llm"`.
- **Load tests (`load-tests/`):** every scenario calls `chat()` in `lib/chat.js`, so all runs send identical requests:
  - the same prompt every time, `temperature: 0`
  - `ignore_eos: true`, so each request generates exactly `MAX_TOKENS`
  - `cache_prompt: false`
  - a 300s timeout, because queued requests wait a long time
  - a custom `tokens_generated` counter that gives throughput

  Keep these invariants when adding scenarios. `spike.js` is meant to be reused unchanged to compare HPA against KEDA.
- **Results:** k6 output is saved as text under `results/phase<N>/<timestamp>/` and committed.

## Conventions

- Scripts use `bash` + `set -euo pipefail` and resolve the repo root as `ROOT="$(cd "$(dirname "$0")/.." && pwd)"`. The Makefile calls them with `bash ./scripts/...`. Keep them executable.
- Manifests and scripts carry short comments that explain *why* a setting exists, such as QoS, probe timing, or thread count. Follow that style.
- Never commit model files (`*.gguf`, `*.safetensors`), `.env`, tfstate/tfvars, or generated kind configs.
## How to work with me
- I'm learning these tools as I build. Briefly explain new concepts or tools when introducing them.
- Build step by step: small, working changes, not big rewrites.
- Commit after each working step with a clear message. Ask before pushing.
- This is for me, not for presentation: no PRs, release tags, phase-notes docs, or README polish unless I ask.
- Dev machine: MacBook M4 Pro, 16GB RAM. Keep local models and the kind cluster within that.