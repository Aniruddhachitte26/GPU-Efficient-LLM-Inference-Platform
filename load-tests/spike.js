// Spike: quiet traffic, sudden jump to 8x users, hold, then drop back.
// This is the scenario Phase 3 autoscaling must handle — run the same file against HPA and KEDA.
// Usage: k6 run load-tests/spike.js
import { chat, SUMMARY_STATS } from './lib/chat.js';

const LOW = parseInt(__ENV.LOW_VUS || '2', 10);
const HIGH = parseInt(__ENV.HIGH_VUS || '16', 10);

export const options = {
  scenarios: {
    spike: {
      executor: 'ramping-vus',
      startVUs: LOW,
      stages: [
        { duration: '30s', target: LOW },  // baseline traffic
        { duration: '10s', target: HIGH }, // sudden spike
        { duration: '2m', target: HIGH },  // hold the spike
        { duration: '10s', target: LOW },  // drop back
        { duration: '30s', target: LOW },  // recovery
      ],
      gracefulRampDown: '120s',
    },
  },
  summaryTrendStats: SUMMARY_STATS,
  // New connection per request: the Service picks a pod per connection, so with keep-alive
  // every user would stay on its first pod and new replicas would get no traffic.
  noConnectionReuse: true,
};

export default function () {
  chat();
}
