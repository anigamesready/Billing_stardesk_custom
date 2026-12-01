export function createFixedWindowRateLimiter({
  limit,
  windowMs,
  maxBuckets = 4096
}) {
  if (!Number.isInteger(limit) || limit < 1) throw new RangeError("RATE_LIMIT_LIMIT_INVALID");
  if (!Number.isInteger(windowMs) || windowMs < 1) throw new RangeError("RATE_LIMIT_WINDOW_INVALID");
  if (!Number.isInteger(maxBuckets) || maxBuckets < 1) throw new RangeError("RATE_LIMIT_CAPACITY_INVALID");

  const buckets = new Map();

  return function consume(key, now = Date.now()) {
    const normalizedKey = String(key || "");
    if (!normalizedKey) throw new TypeError("RATE_LIMIT_KEY_REQUIRED");
    if (!Number.isFinite(now)) throw new TypeError("RATE_LIMIT_TIME_INVALID");

    let bucket = buckets.get(normalizedKey);
    if (!bucket || now < bucket.startedAt || now - bucket.startedAt >= windowMs) {
      bucket = { startedAt: now, count: 0 };
      buckets.delete(normalizedKey);
      buckets.set(normalizedKey, bucket);
    }

    if (bucket.count >= limit) {
      const retryAfterSeconds = Math.max(
        1,
        Math.ceil((bucket.startedAt + windowMs - now) / 1000)
      );
      return { allowed: false, retryAfterSeconds, remaining: 0 };
    }

    bucket.count += 1;

    if (buckets.size > maxBuckets) {
      const cutoff = now - windowMs;
      for (const [entryKey, entry] of buckets) {
        if (now < entry.startedAt || entry.startedAt <= cutoff) buckets.delete(entryKey);
        if (buckets.size <= maxBuckets) break;
      }
      while (buckets.size > maxBuckets) {
        const oldestKey = buckets.keys().next().value;
        if (oldestKey === undefined) break;
        buckets.delete(oldestKey);
      }
    }

    return { allowed: true, retryAfterSeconds: 0, remaining: Math.max(0, limit - bucket.count) };
  };
}
