// Steady load: a fixed number of users (VUS) sending requests back-to-back for DURATION.
// Usage: k6 run -e VUS=4 -e DURATION=2m load-tests/steady.js
import { chat, SUMMARY_STATS } from './lib/chat.js';

const VUS = parseInt(__ENV.VUS || '4', 10);

export const options = {
  scenarios: {
    steady: {
      executor: 'constant-vus',
      vus: VUS,
      duration: __ENV.DURATION || '2m',
      gracefulStop: '120s', // let in-flight LLM requests finish instead of cutting them off
    },
  },
  summaryTrendStats: SUMMARY_STATS,
};

export default function () {
  chat();
}
