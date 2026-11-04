# GPU-Efficient LLM Inference Platform — common commands.
# Run `make help` to list targets.

CLUSTER    ?= llm
NAMESPACE  ?= llm
MODEL_REPO ?= Qwen/Qwen2.5-1.5B-Instruct-GGUF
MODEL_FILE ?= qwen2.5-1.5b-instruct-q4_k_m.gguf

.PHONY: help model run-local cluster-up cluster-down deploy undeploy status port-forward test logs

help: ## List available targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-14s %s\n", $$1, $$2}'

model: ## Download the GGUF model into models/
	hf download $(MODEL_REPO) $(MODEL_FILE) --local-dir models

run-local: ## Run llama.cpp in plain Docker (no Kubernetes)
	./scripts/run-local.sh

cluster-up: ## Create the kind cluster with models/ mounted
	./scripts/create-cluster.sh $(CLUSTER)

cluster-down: ## Delete the kind cluster
	kind delete cluster --name $(CLUSTER)

deploy: ## Apply manifests and wait until the model server is ready
	kubectl apply -f k8s/base/
	kubectl -n $(NAMESPACE) rollout status deploy/llama-server --timeout=300s

undeploy: ## Remove everything in the project namespace
	kubectl delete -f k8s/base/ --ignore-not-found

status: ## Show pods, service, and endpoints
	kubectl -n $(NAMESPACE) get pods,svc,endpointslices -o wide

port-forward: ## Forward localhost:8080 to the Service
	kubectl -n $(NAMESPACE) port-forward svc/llama-server 8080:80

test: ## Smoke test against localhost:8080 (run port-forward first)
	./scripts/smoke-test.sh

logs: ## Follow model server logs
	kubectl -n $(NAMESPACE) logs -f deploy/llama-server
