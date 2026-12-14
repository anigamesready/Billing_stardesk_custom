import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/054_agent_authorization_revocation_stop.sql");
const smoke = read("tests/stardesk-agent-authorization-revocation-054-postgres-smoke.sql");
const accountDomain = read("backend/android-db/migrations/025_admin_androiddb_v0_coin_domain.sql");
const stopDomain = read("backend/android-db/migrations/040_remote_coin_session_safety.sql");
const termuxUpdater = read("backend/android-db/termux/upgrade-stardesk-agent-authorization-stop-054.sh");

test("DB054 reacts to both account disable and active client-session revocation", () => {
  assert.match(migration, /CREATE TRIGGER androiddb_v0_rental_disable_session_stop/);
  assert.match(migration, /OLD\.status='active' AND NEW\.status<>'active'/);
  assert.match(migration, /CREATE TRIGGER androiddb_v0_client_session_revoke_session_stop/);
  assert.match(migration, /OLD\.revoked_at IS NULL AND NEW\.revoked_at IS NOT NULL/);
});

test("Authorization loss queues the existing durable STOP without ending a live Coin session", () => {
  assert.match(migration, /private\.androiddb_v0_enqueue_agent_stop/);
  assert.match(migration, /termination_status='pending'/);
  assert.match(migration, /stop_command_id=coalesce\(stop_command_id,v_command_id\)/);
  assert.doesNotMatch(migration, /SET status='ended'|SET status = 'ended'/);
  assert.match(stopDomain, /CREATE OR REPLACE FUNCTION api\.androiddb_v0_agent_pending_stop/);
  assert.match(stopDomain, /CREATE OR REPLACE FUNCTION api\.androiddb_v0_agent_confirm_stop/);
});

test("The existing Owner disable API remains unchanged and is protected by the database trigger", () => {
  assert.match(accountDomain, /CREATE OR REPLACE FUNCTION api\.androiddb_v0_admin_set_rental_status/);
  assert.match(accountDomain, /UPDATE androiddb_v0\.client_sessions SET revoked_at/);
  assert.match(migration, /AFTER UPDATE OF status ON androiddb_v0\.rental_accounts/);
});

test("The PostgreSQL integration test exercises account disable and client-token revocation", () => {
  assert.match(smoke, /UPDATE androiddb_v0\.rental_accounts\s+SET status='disabled'/);
  assert.match(migration, /v_policy_reason:='client_session_revoked'/);
  assert.match(smoke, /AGENT054_RENTAL_DISABLE_DID_NOT_QUEUE_DURABLE_STOP/);
  assert.match(smoke, /AGENT054_CLIENT_SESSION_REVOKE_DID_NOT_QUEUE_DURABLE_STOP/);
  assert.match(smoke, /api\.androiddb_v0_agent_pending_stop/);
  assert.match(smoke, /api\.androiddb_v0_agent_confirm_stop/);
});


test("Termux DB054 updater is pinned, backup-first and isolated from service restarts", () => {
  assert.ok(termuxUpdater.includes('DB_NAME="stardesk_custom_v0"'));
  assert.ok(termuxUpdater.includes('API_PORT="8789"'));
  assert.ok(termuxUpdater.includes('EXPECTED_MIGRATION_BLOB="a4374fcdf19d4987874a3660960c8e846019743c"'));
  assert.ok(termuxUpdater.includes("pg_dump"));
  assert.ok(termuxUpdater.includes("pg_restore --list"));
  assert.ok(termuxUpdater.includes("ROLLBACK;") === false);
  assert.ok(!termuxUpdater.includes('sv" restart'));
  assert.ok(!termuxUpdater.includes("wrangler"));
});
