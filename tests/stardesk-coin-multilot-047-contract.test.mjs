import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync(
  new URL("../backend/android-db/migrations/047_coin_multilot_estimate.sql", import.meta.url),
  "utf8"
);
const functionStart = migration.indexOf("CREATE OR REPLACE FUNCTION private.androiddb_v0_coin_projected_end_at");
const functionBodyStart = migration.indexOf("AS $function$", functionStart) + "AS $function$".length;
const functionBodyEnd = migration.indexOf("$function$;", functionBodyStart);
const functionBody = migration.slice(functionBodyStart, functionBodyEnd)
  .replace(/--[^\n]*/g, "");
const compactBody = functionBody.replace(/\s+/g, "");

test("047 replaces only the display-only projected-end helper", () => {
  assert.match(migration, /androiddb_v0_046_agent_pulse_request_batch/);
  assert.match(migration, /androiddb_v0_047_coin_multilot_estimate/);
  assert.match(migration, /CREATE OR REPLACE FUNCTION private\.androiddb_v0_coin_projected_end_at/);
  assert.doesNotMatch(
    migration,
    /(?:INSERT|UPDATE|DELETE)\s+androiddb_v0\.(?:coin_wallets|coin_lots|coin_ledger|coin_rental_sessions|rental_pcs)\b/i
  );
});

test("047 advances the time cursor after a lot is consumed and keeps walking later lots", () => {
  assert.ok(compactBody.includes("v_cursor:=v_cursor+make_interval(secs=>v_seconds_to_spend::doubleprecision);"));
  assert.ok(compactBody.includes("v_cursor:=lot_row.expires_at;"));
  assert.ok(compactBody.includes("RETURNv_cursor;"));
  assert.ok(!compactBody.includes("RETURNv_cursor+make_interval"));
});

function projectEnd(nowMs, lots, hourlyCoins) {
  let cursor = nowMs;
  const ordered = [...lots].sort((a, b) => a.expiresAtMs - b.expiresAtMs || a.createdAtMs - b.createdAtMs);
  for (const lot of ordered) {
    const remaining = Math.max(0, lot.remainingCoins);
    if (remaining <= 0) continue;
    const secondsUntilExpiry = Math.max(0, (lot.expiresAtMs - cursor) / 1000);
    if (secondsUntilExpiry <= 0) continue;
    const secondsToSpend = remaining * 3600 / hourlyCoins;
    if (secondsToSpend <= secondsUntilExpiry) {
      cursor += secondsToSpend * 1000;
    } else {
      cursor = lot.expiresAtMs;
    }
  }
  return cursor;
}

test("two ordinary top-up lots contribute their combined rental duration", () => {
  const now = Date.UTC(2026, 11, 7, 5, 0, 0);
  const finish = projectEnd(now, [
    { remainingCoins: 500, createdAtMs: now - 86400000, expiresAtMs: now + 4 * 86400000 },
    { remainingCoins: 2000, createdAtMs: now, expiresAtMs: now + 7 * 86400000 }
  ], 700);
  const minutes = (finish - now) / 60000;
  assert.ok(Math.abs(minutes - (2500 * 60 / 700)) < 0.001, `expected combined lots, got ${minutes} minutes`);
});

test("an early-expiring first lot is skipped at expiry, then later valid lots still count", () => {
  const now = Date.UTC(2026, 11, 7, 5, 0, 0);
  const finish = projectEnd(now, [
    { remainingCoins: 500, createdAtMs: now - 86400000, expiresAtMs: now + 10 * 60000 },
    { remainingCoins: 2000, createdAtMs: now, expiresAtMs: now + 7 * 86400000 }
  ], 700);
  const expectedMinutes = 10 + (2000 * 60 / 700);
  const minutes = (finish - now) / 60000;
  assert.ok(Math.abs(minutes - expectedMinutes) < 0.001, `expected expiry-aware later lot, got ${minutes} minutes`);
});
