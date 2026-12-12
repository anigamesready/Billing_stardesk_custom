import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/042_agent_stop_meter_continuity.sql");
const smoke = read("tests/stardesk-agent-stop-meter-continuity-042-postgres-smoke.sql");
const updater = read("backend/android-db/termux/upgrade-stardesk-agent-stop-meter-042.sh");

test("Migration 042 preserves CONNECTED state on monitor_lost and queues a durable Stop", () => {
  const start = migration.indexOf("v_new := $new$");
  const end = migration.indexOf("$new$;", start);
  assert.ok(start >= 0 && end > start);
  const replacement = migration.slice(start, end);
  assert.match(replacement, /continue_until_agent_disconnect_confirmation/);
  assert.match(replacement, /termination_status='pending'/);
  assert.doesNotMatch(replacement, /SET status=CASE WHEN status='connected' THEN 'ended'/);
});

test("Migration 042 removes DB tick's UNKNOWN host-state and 45-second early-end gates", () => {
  assert.match(migration, /ANDROIDDB_V0_COIN_METER_CONTINUITY_MARKER_MISSING/);
  assert.match(migration, /IF coalesce\(d\.stardesk_session_state,'unknown'\)<>'active' THEN/);
  assert.match(migration, /IF clock_timestamp\(\)-s\.last_billed_at>interval '45 seconds' THEN/);
  assert.equal(migration.split("IF FALSE THEN").length - 1, 2);
});

test("PostgreSQL smoke test covers stale monitor, old last_billed_at, continuing debit, and confirmed settlement", () => {
  for (const marker of [
    "AGENT042_MONITOR_LOST_MUST_KEEP_SESSION_BILLABLE",
    "AGENT042_DURABLE_STOP_NOT_RETURNED",
    "AGENT042_UNKNOWN_OR_45S_TIMEOUT_STOPPED_METER",
    "AGENT042_CONFIRMED_STOP_DID_NOT_SETTLE_SESSION",
    "api.androiddb_v0_agent_stardesk_session_tick",
    "api.androiddb_v0_agent_confirm_stop"
  ]) assert.ok(smoke.includes(marker), "missing DB 042 scenario: " + marker);
});

test("Termux updater is DB/API isolated, backs up first, and verifies live Stop RPC routes", () => {
  assert.match(updater, /DB_NAME="stardesk_custom_v0"/);
  assert.match(updater, /API_PORT="8789"/);
  assert.match(updater, /SERVICE_NAME="stardesk-custom-v0-api"/);
  assert.match(updater, /pg_dump/);
  assert.match(updater, /pg_restore --list/);
  assert.match(updater, /EXPECTED_MIGRATION_BLOB/);
  assert.match(updater, /androiddb_v0_041_partner_admin_reporting_recovery/);
  assert.match(updater, /TICK_MARKERS/);
  assert.match(updater, /EVENT_MARKER/);
  assert.match(updater, /AUTH_REQUIRED/);
  assert.doesNotMatch(updater, /sv (restart|down|up) (ani-games-ready-api|postgres)/);
});
