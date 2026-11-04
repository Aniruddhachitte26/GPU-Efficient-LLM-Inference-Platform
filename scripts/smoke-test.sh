#!/usr/bin/env bash
# Smoke test: check the server is healthy and can answer a chat request.
# Usage: ./scripts/smoke-test.sh [base-url]   (default: http://localhost:8080)
set -euo pipefail

URL="${1:-http://localhost:8080}"

echo "== Health =="
curl -sf "$URL/health"; echo

echo "== Chat completion =="
curl -sf "$URL/v1/chat/completions" -H "Content-Type: application/json" \
  -d '{"messages":[{"role":"user","content":"Say hello in 5 words."}],"max_tokens":30}' \
  | python3 -c 'import sys,json; r=json.load(sys.stdin); print("Answer:", r["choices"][0]["message"]["content"]); print("Tokens:", r["usage"])'

echo "== Queue metrics =="
curl -sf "$URL/metrics" | grep -E "^llamacpp:requests_(processing|deferred)" || echo "(metrics not available)"

echo "OK"
