# GPU-Efficient LLM Inference Platform — common commands.
# Run `make help` to list targets.

CLUSTER    ?= llm
NAMESPACE  ?= llm
MODEL_REPO ?= Qwen/Qwen2.5-1.5B-Instruct-GGUF
MODEL_FILE ?= qwen2.5-1.5b-instruct-q4_k_m.gguf
VUS        ?= 4
RUNS       ?= 3

.PHONY: help model run-local cluster-up cluster-down deploy undeploy status port-forward test logs \
        monitoring-up monitoring-down grafana grafana-password prometheus load-steady load-spike baseline \
        autoscaling-up autoscaling-off autoscaling-down exp-fixed exp-hpa exp-keda phase3 phase3-report

help: ## List available targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-17s %s\n", $$1, $$2}'

# ---------- Phase 1: model serving ----------

model: ## Download the GGUF model into models/
	hf download $(MODEL_REPO) $(MODEL_FILE) --local-dir models

run-local: ## Run llama.cpp in plain Docker (no Kubernetes)
	bash ./scripts/run-local.sh

cluster-up: ## Create the kind cluster with models/ mounted
	bash ./scripts/create-cluster.sh $(CLUSTER)

cluster-down: ## Delete the kind cluster
	kind delete cluster --name $(CLUSTER)

deploy: ## Apply manifests and wait until the model server is ready
	kubectl apply -f k8s/base/
	kubectl -n $(NAMESPACE) rollout status deploy/llama-server --timeout=300s

undeploy: ## Remove everything in the project namespace
	kubectl delete -f k8s/base/ --ignore-not-found

status: ## Show pods, service, and endpoints
	kubectl -n $(NAMESPACE) get pods,svc,endpointslices -o wide

port-forward: ## Forward localhost:8080 to the model Service
	kubectl -n $(NAMESPACE) port-forward svc/llama-server 8080:80

test: ## Smoke test against localhost:8080 (run port-forward first)
	bash ./scripts/smoke-test.sh

logs: ## Follow model server logs
	kubectl -n $(NAMESPACE) logs -f deploy/llama-server

# ---------- Phase 2: monitoring + load testing ----------

monitoring-up: ## Install Prometheus + Grafana, scrape llama-server, load dashboard
	bash ./scripts/setup-monitoring.sh

monitoring-down: ## Remove the monitoring stack
	helm uninstall kps -n monitoring --ignore-not-found
	kubectl delete -f monitoring/servicemonitor-llama.yaml --ignore-not-found
	kubectl delete namespace monitoring --ignore-not-found

grafana-password: ## Print the Grafana admin password
	@kubectl get secret -n monitoring kps-grafana -o jsonpath='{.data.admin-password}' | base64 -d; echo

grafana: ## Open Grafana on http://localhost:3000 (user: admin)
	@echo "Password: $$(kubectl get secret -n monitoring kps-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
	kubectl -n monitoring port-forward svc/kps-grafana 3000:80

prometheus: ## Open Prometheus on http://localhost:9090
	kubectl -n monitoring port-forward svc/kps-prometheus 9090:9090

load-steady: ## k6 steady load (VUS=4 by default; needs port-forward)
	k6 run -e VUS=$(VUS) load-tests/steady.js

load-spike: ## k6 spike test 2 -> 16 users (needs port-forward)
	k6 run load-tests/spike.js

baseline: ## Full Phase 2 baseline: 1/4/16 users + spike, saved to results/phase2/
	bash ./scripts/run-baseline.sh

# ---------- Phase 3: autoscaling (KEDA queue depth vs. CPU HPA) ----------

autoscaling-up: ## Install metrics-server (for HPA) and KEDA
	bash ./scripts/setup-autoscaling.sh

autoscaling-off: ## Remove HPA/KEDA objects and go back to 1 fixed replica
	kubectl delete -f k8s/autoscaling/hpa-cpu.yaml --ignore-not-found
	-kubectl delete -f k8s/autoscaling/keda-scaledobject.yaml --ignore-not-found
	kubectl -n $(NAMESPACE) scale deploy/llama-server --replicas=1

autoscaling-down: ## Uninstall KEDA and metrics-server
	$(MAKE) autoscaling-off
	helm uninstall keda -n keda --ignore-not-found
	helm uninstall metrics-server -n kube-system --ignore-not-found
	kubectl delete namespace keda --ignore-not-found

exp-fixed: ## Spike test x RUNS with 1 fixed replica (control), in-cluster k6
	bash ./scripts/run-autoscale.sh fixed $(RUNS)

exp-hpa: ## Spike test x RUNS with CPU-based HPA (1-3 replicas)
	bash ./scripts/run-autoscale.sh hpa $(RUNS)

exp-keda: ## Spike test x RUNS with KEDA queue-depth scaling (1-3 replicas)
	bash ./scripts/run-autoscale.sh keda $(RUNS)

phase3: ## Run all three Phase 3 experiments back to back (~1 hour)
	$(MAKE) exp-fixed exp-hpa exp-keda

phase3-report: ## Summarize the latest run of each Phase 3 mode
	@python3 scripts/summarize-phase3.py $$(for m in fixed hpa keda; do ls -d results/phase3/$$m/*/ 2>/dev/null | tail -1; done)
