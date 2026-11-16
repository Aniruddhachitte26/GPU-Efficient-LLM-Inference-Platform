# GPU-Efficient LLM Inference Platform — common commands.
# Run `make help` to list targets.

CLUSTER    ?= llm
NAMESPACE  ?= llm
MODEL_REPO ?= Qwen/Qwen2.5-1.5B-Instruct-GGUF
MODEL_FILE ?= qwen2.5-1.5b-instruct-q4_k_m.gguf
VUS        ?= 4

.PHONY: help model run-local cluster-up cluster-down deploy undeploy status port-forward test logs \
        monitoring-up monitoring-down grafana grafana-password prometheus load-steady load-spike baseline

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
