import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/064_remote_coin_session_usage_history.sql");
const integration = read("tests/db-unified-059-061-integration.sql");
const historySmoke = read("tests/coin-session-usage-history-064-postgres-smoke.sql");

test("DB064 adds read-only completed-session totals to existing Remote coin history RPC", () => {
  for (const token of [
    "api.androiddb_v0_remote_coin_history",
    "'usage_sessions',v_usage_sessions",
    "rs.debited_coin_units",
    "rs.connected_at AS started_at",
    "rs.ended_at",
    "rs.termination_status='confirmed'",
    "rs.status IN ('ended','failed')",
    "v_scale IS DISTINCT FROM 1",
    "COIN_USAGE_HISTORY_064_REQUIRES_NATIVE_RP10_COIN_SCALE_1",
    "private.androiddb_v0_get_client(p_session_token)"
  ]) assert.ok(migration.includes(token), "DB064 contract missing: " + token);
  assert.doesNotMatch(migration, /(?:INSERT\s+INTO|UPDATE|DELETE\s+FROM)\s+androiddb_v0\.(?:coin_rental_sessions|coin_session_billing_events|coin_ledger|coin_lots)\b/i);
  assert.doesNotMatch(migration, /SUM\s*\([^)]*charged_coin_units/i);
  assert.doesNotMatch(migration, /FROM androiddb_v0\.coin_session_billing_events\s+WHERE/i);
  assert.ok(migration.includes("TO stardesk_v0_runtime,stardesk_v0_login"));
  assert.ok(migration.includes("COIN_USAGE_HISTORY_064_PRIVILEGE_POSTFLIGHT_FAILED"));
});

test("the DB064 PostgreSQL smoke uses multiple meter ticks and excludes unconfirmed STOP", () => {
  assert.match(historySmoke, /coin_session_billing_events/);
  assert.match(historySmoke, /'confirmed'/);
  assert.match(historySmoke, /'pending'/);
  assert.match(historySmoke, /used_coins/);
  assert.match(historySmoke, /17\.75/);
  assert.match(historySmoke, /item->>'session_id'=v_completed_session_id::text/);
  assert.match(historySmoke, /COIN_USAGE_HISTORY_064_COMPLETED_SESSION_MISSING/);
  assert.match(integration, /064_remote_coin_session_usage_history\.sql/);
  assert.match(integration, /coin-session-usage-history-064-postgres-smoke\.sql/);
});

test("Remote APK displays one session summary and hides individual session debit ticks", () => {
  const html=read("android-client/app/src/main/assets/index.html");
  const scriptMatch=html.match(/<script>([\s\S]*?)<\/script>/);
  assert.ok(scriptMatch, "Remote inline script must exist");
  const script=scriptMatch[1];
  assert.match(html, /id="usageHistoryList"/);
  assert.match(script, /state\.usageSessions=Array\.isArray\(history\.usage_sessions\)/);
  assert.match(script, /function renderUsageHistory\(\)/);
  assert.match(script, /used_coins/);
  assert.match(script, /started_at/);
  assert.match(script, /ended_at/);
  const historyRenderer=script.match(/function renderHistory\(\)\{[\s\S]*?\n\}/);
  assert.ok(historyRenderer, "transaction history renderer must exist");
  const hideTicks=historyRenderer[0].indexOf('.filter(l=>l.event_type!=="session_debit")');
  const renderLedger=historyRenderer[0].indexOf(".forEach(l=>entries.push(");
  assert.ok(hideTicks>=0 && hideTicks<renderLedger, "session debit ticks must be filtered before rendering transaction rows");
  assert.match(script, /renderUsageHistory\(\)/);
});
