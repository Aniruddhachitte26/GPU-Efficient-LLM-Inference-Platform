// Shared request logic for all k6 tests.
// Every request is identical so runs are comparable:
//   - same prompt, temperature 0
//   - ignore_eos: always generate exactly MAX_TOKENS (no early stop)
//   - cache_prompt: false so prompt caching doesn't make later requests artificially fast
import http from 'k6/http';
import { check } from 'k6';
import { Counter } from 'k6/metrics';

export const BASE_URL = __ENV.BASE_URL || 'http://localhost:8080';
const MAX_TOKENS = parseInt(__ENV.MAX_TOKENS || '128', 10);

// Custom metric: total generated tokens. k6 prints its count and per-second rate = throughput.
const tokensGenerated = new Counter('tokens_generated');

const PROMPT = 'Explain how a load balancer distributes traffic across servers.';

export const SUMMARY_STATS = ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'];

export function chat() {
  const payload = JSON.stringify({
    messages: [{ role: 'user', content: PROMPT }],
    max_tokens: MAX_TOKENS,
    temperature: 0,
    ignore_eos: true,
    cache_prompt: false,
  });

  const res = http.post(`${BASE_URL}/v1/chat/completions`, payload, {
    headers: { 'Content-Type': 'application/json' },
    // Queued requests can wait a long time at high concurrency; don't let k6 give up early.
    timeout: '300s',
    tags: { name: 'chat' },
  });

  const ok = check(res, { 'status is 200': (r) => r.status === 200 });
  if (ok) {
    const body = res.json();
    if (body && body.usage) {
      tokensGenerated.add(body.usage.completion_tokens);
    }
  }
}
