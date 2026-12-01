import test from "node:test";
import assert from "node:assert/strict";
import { createFixedWindowRateLimiter } from "../backend/android-db/server/agent-event-rate-limit.mjs";

test("Agent session limiter allows up to its dedicated event budget", () => {
  const consume = createFixedWindowRateLimiter({ limit: 20, windowMs: 60_000 });
  for (let i = 0; i < 20; i++) {
    const result = consume("agent-a", 1_000);
    assert.equal(result.allowed, true);
  }
  assert.deepEqual(consume("agent-a", 1_000), {
    allowed: false,
    retryAfterSeconds: 60,
    remaining: 0
  });
});

test("Agent session limiter resets after the fixed window", () => {
  const consume = createFixedWindowRateLimiter({ limit: 2, windowMs: 10_000 });
  assert.equal(consume("agent-a", 1_000).allowed, true);
  assert.equal(consume("agent-a", 1_001).allowed, true);
  assert.equal(consume("agent-a", 1_002).allowed, false);
  assert.equal(consume("agent-a", 11_000).allowed, true);
});

test("Agent tokens have isolated event budgets", () => {
  const consume = createFixedWindowRateLimiter({ limit: 1, windowMs: 60_000 });
  assert.equal(consume("agent-a", 1_000).allowed, true);
  assert.equal(consume("agent-a", 1_001).allowed, false);
  assert.equal(consume("agent-b", 1_001).allowed, true);
});

test("Rate limiter validates input and bounds retained buckets", () => {
  const consume = createFixedWindowRateLimiter({ limit: 1, windowMs: 10_000, maxBuckets: 2 });
  assert.throws(() => consume(""), /RATE_LIMIT_KEY_REQUIRED/);
  assert.equal(consume("a", 1_000).allowed, true);
  assert.equal(consume("b", 1_000).allowed, true);
  assert.equal(consume("c", 1_000).allowed, true);
  assert.equal(consume("c", 1_001).allowed, false);
});
