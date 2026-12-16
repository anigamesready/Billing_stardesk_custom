import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/055_session_safety_restore.sql");
const updater = read("backend/android-db/termux/repair-stardesk-session-safety-055.sh");
const authorizationMigration = read("backend/android-db/migrations/054_agent_authorization_revocation_stop.sql");
const authorizationUpdater = read("backend/android-db/termux/upgrade-stardesk-agent-authorization-stop-054.sh");
const smoke = read("tests/stardesk-session-safety-055-postgres-smoke.sql");
const pulse = read("backend/android-db/migrations/048_agent_pulse_request_batch.sql");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");

test("DB055 restores exact-zero billing and durable Coin-exhausted STOP", () => {
  assert.match(migration, /v_exhausted:=v_due>=v_available;/);
  assert.match(migration, /SESSION055_EXACT_ZERO_REPAIR_MARKER_MISSING/);
  assert.match(migration, /androiddb_v0_coin_session_stop_required/);
  assert.match(migration, /androiddb_v0_enqueue_agent_stop/);
  assert.match(migration, /recover_missed_coin_stops/);
  assert.match(smoke, /SESSION055_EXACT_ZERO_STOP_NOT_QUEUED/);
  assert.match(smoke, /SESSION055_EXACT_ZERO_STOP_NOT_CONFIRMED/);
});

test("DB055 keeps billing active over UNKNOWN and stale monitor until Agent confirmation", () => {
  assert.match(migration, /continue_until_agent_disconnect_confirmation/);
  assert.match(migration, /IF FALSE THEN/);
  assert.match(migration, /SESSION055_COIN_METER_REPAIR_MARKER_MISSING/);
  assert.match(smoke, /SESSION055_UNKNOWN_MONITOR_STOPPED_METER/);
  assert.match(smoke, /SESSION055_MONITOR_LOST_STOP_NOT_CONFIRMED/);
});

test("DB055 verifies the DB048 pulse and old event wrapper still forwards into V2", () => {
  assert.match(migration, /androiddb_v0_agent_stardesk_session_event_v2/);
  assert.match(migration, /SESSION055_LEGACY_EVENT_WRAPPER_NOT_BOUND_TO_V2/);
  assert.match(migration, /SESSION055_AGENT_PULSE_METER_OR_MONITOR_EVENT_MISSING/);
  assert.match(pulse, /androiddb_v0_agent_stardesk_session_tick/);
  assert.match(pulse, /androiddb_v0_agent_stardesk_session_event/);
  assert.match(worker, /"androiddb_v0_agent_pulse"/);
  assert.match(worker, /SESSION_METER_TICK_FAILED/);
});

test("DB055 recreates the STOP trigger and preserves DB048 metadata", () => {
  assert.match(migration, /CREATE OR REPLACE FUNCTION private\.androiddb_v0_coin_session_stop_trigger/);
  assert.match(migration, /DROP TRIGGER IF EXISTS androiddb_v0_coin_session_stop_required/);
  assert.match(migration, /SESSION055_DURABLE_STOP_TRIGGER_NOT_ACTIVE/);
  assert.doesNotMatch(migration, /SET schema_version\s*=/);
  assert.match(migration, /SESSION055_INSTALL_METADATA_CHANGED/);
  assert.match(migration, /WOL_MULTI_PC_056/);
  assert.match(smoke, /source_ref='WOL_MULTI_PC_056'/);
});

test("Termux updater is pinned, audit-first, backup-verified and DB/API isolated", () => {
  assert.match(updater, /RUN_MODE="--audit"/);
  assert.match(updater, /EXPECTED_MIGRATION_BLOB/);
  assert.match(updater, /pg_dump/);
  assert.match(updater, /pg_restore --list/);
  assert.match(updater, /stardesk_custom_v0/);
  assert.match(updater, /API_PORT="8789"/);
  assert.match(updater, /stardesk-custom-v0-api/);
  assert.match(updater, /node --check/);
  assert.doesNotMatch(updater, /sv (restart|down|up) /);
  assert.doesNotMatch(updater, /ani-games-ready-api|:8788/);
  assert.ok(updater.includes('PG_HOST="127.0.0.1"'));
  assert.match(updater, /u0_a149/);
  assert.match(migration, /DROP TRIGGER IF EXISTS trg_coin_session_stop_after_end/);
  assert.ok(updater.includes('SOURCE_REF="6414a4fa139b1e319ec114e2db9171ba30743665"'));
  assert.ok(updater.includes('EXPECTED_MIGRATION_BLOB="b38903e8e1943a2277c91add987542c4b9be2245"'));
});

test("DB054 queues STOP on account disable and client-session revocation without early settlement", () => {
  assert.match(authorizationMigration, /androiddb_v0_request_authorization_stop/);
  assert.match(authorizationMigration, /androiddb_v0_rental_disable_session_stop/);
  assert.match(authorizationMigration, /androiddb_v0_client_session_revoke_session_stop/);
  assert.match(authorizationMigration, /authorization_revoked_backfill/);
  assert.match(authorizationMigration, /SET termination_status='pending'/);
  assert.match(authorizationMigration, /AGENT_AUTH_STOP_054_PENDING_COMMAND_SESSION_CONFLICT/);
  assert.ok(authorizationUpdater.includes('RUN_MODE="--audit"'));
  assert.ok(authorizationUpdater.includes('PG_HOST="127.0.0.1"'));
  assert.ok(authorizationUpdater.includes("u0_a149"));
  assert.ok(authorizationUpdater.includes("api.github.com/repos/anigamesready/Billing_stardesk_custom/contents/"));
  assert.ok(!authorizationUpdater.includes("raw.githubusercontent.com"));
  assert.ok(authorizationUpdater.includes("APPLY-STAR-DESK-AUTH-054"));
  assert.ok(authorizationUpdater.includes("PENDING_CONFLICTS"));
  assert.doesNotMatch(authorizationMigration, /SET status='ended'/);
  assert.ok(authorizationUpdater.includes('PG_HOST="127.0.0.1"'));
  assert.match(authorizationUpdater, /u0_a149/);
  assert.match(authorizationUpdater, /pg_restore --list/);
  assert.doesNotMatch(authorizationUpdater, /sv (restart|down|up) /);
});

test("Windows Agent still polls durable STOP and confirms only after actual disconnect evidence", () => {
  assert.match(worker, /"androiddb_v0_agent_confirm_stop"/);
  assert.match(worker, /GetPendingStopCache/);
  assert.match(worker, /GetNextHeartbeatDelay/);
  assert.match(worker, /nextCoinStopAtUtc/);
  assert.match(worker, /projected_end_at/);
  assert.match(worker, /session_context/);
  assert.match(worker, /UpdatePendingStopCache/);
  assert.match(worker, /GetPendingStopCache/);
  assert.match(worker, /pendingStop is not null/);
  assert.doesNotMatch(worker, /RpcAsync\("androiddb_v0_agent_pending_stop"/);
  assert.match(tray, /monitorHeartbeatTimer\.Interval = 1000/);
  assert.match(tray, /ExecutePendingStopAsync/);
  assert.match(tray, /TryDisconnectRemoteSession/);
  assert.match(tray, /confirmedValue\.ValueKind == System\.Text\.Json\.JsonValueKind\.True/);
  assert.match(capture, /disconnect-control-not-found/);
});
