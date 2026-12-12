import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/040_remote_coin_session_safety.sql");
const server = read("backend/android-db/server/server.mjs");
const updater = read("backend/android-db/termux/upgrade-stardesk-coin-session-safety-040.sh");
const smoke = read("tests/stardesk-coin-session-safety-040-postgres-smoke.sql");

test("Exact-zero native Coin billing ends the session on the same billing tick", () => {
  assert.match(migration, /v_exhausted:=v_due>=v_available;/);
  assert.match(migration, /ANDROIDDB_V0_EXACT_ZERO_REWRITE_MARKER_MISSING/);
  assert.match(migration, /coin_exhausted/);
  assert.match(migration, /androiddb_v0_coin_session_stop_required/);
  assert.match(smoke, /COIN040_EXACT_ZERO_NOT_CLOSED/);
});

test("A reservation revalidates the rental account and expires wallet lots at CONNECTED", () => {
  assert.match(migration, /RESERVATION_REVALIDATION_FAILED/);
  assert.match(migration, /androiddb_v0_expire_wallet\(v_wallet_id\)/);
  assert.match(migration, /coin_exhausted_before_connect/);
  assert.match(migration, /rental_disabled_before_connect/);
  assert.match(smoke, /COIN040_ZERO_AT_CONNECT_ALLOWED_FREE_SESSION/);
});

test("Stop requests are durable and only confirmed after an Agent stop acknowledgement", () => {
  assert.match(migration, /CREATE TABLE IF NOT EXISTS androiddb_v0\.agent_stop_commands/);
  assert.match(migration, /androiddb_v0_one_pending_agent_stop/);
  assert.match(migration, /api\.androiddb_v0_agent_pending_stop/);
  assert.match(migration, /api\.androiddb_v0_agent_confirm_stop/);
  assert.match(migration, /termination_status='pending'/);
  assert.match(migration, /termination_status='confirmed'/);
  assert.match(migration, /HOST_IDLE_NOT_CONFIRMED/);
  assert.match(migration, /ACTIVE_SESSION_REMAINS/);
  assert.match(smoke, /COIN040_PENDING_STOP_ACK_FAILED/);
});

test("Agent session events are bound to a session ID and monotonic per-Agent sequence", () => {
  assert.match(migration, /last_session_event_seq bigint NOT NULL DEFAULT 0/);
  assert.match(migration, /last_agent_event_seq bigint NOT NULL DEFAULT 0/);
  assert.match(migration, /api\.androiddb_v0_agent_stardesk_session_event_v2/);
  assert.match(migration, /STALE_EVENT_SEQUENCE/);
  assert.match(migration, /STALE_SESSION_EVENT/);
  assert.match(migration, /UNIQUE\(agent_device_id,event_seq\)/);
  assert.match(migration, /UNIQUE\(agent_device_id,event_id\)/);
  assert.match(smoke, /COIN040_STALE_SESSION_EVENT_CHANGED_CURRENT_SESSION/);
});

test("Coin end-time projection follows FIFO order and each lot expiration", () => {
  assert.match(migration, /androiddb_v0_coin_projected_end_at/);
  assert.match(migration, /ORDER BY l\.expires_at,l\.created_at,l\.id/);
  assert.match(migration, /l\.expires_at>v_now/);
  assert.match(migration, /remaining_after_unbilled/);
  assert.match(smoke, /COIN040_FIFO_EXPIRY_PROJECTION_EXPECTS_40S/);
});

test("Remote DB functions expose server expiry and global live PC session projection", () => {
  assert.match(migration, /request_expires_at/);
  assert.match(migration, /active_coin_session/);
  assert.match(migration, /active_session_started_at/);
  assert.match(migration, /active_session_duration_seconds/);
  assert.match(migration, /active_session_projected_end_at/);
  assert.match(migration, /availability_reason/);
  assert.match(smoke, /COIN040_GLOBAL_PC_SESSION_PROJECTION_INVALID/);
});

test("Agent tick and event paths use device-before-session locking to avoid stop-trigger deadlocks", () => {
  assert.match(migration, /Agent device first, then rental session/);
  assert.match(migration, /ANDROIDDB_V0_AGENT_TICK_LOCK_ORDER_MARKER_MISSING/);
  assert.match(migration, /FOR UPDATE;\$new\$/);
});

test("Migration 040 defines each function exactly once so legacy definitions cannot override safety fixes", () => {
  const definitions = [...migration.matchAll(/CREATE OR REPLACE FUNCTION\\s+([a-zA-Z0-9_.]+)/g)]
    .map(match => match[1]);
  assert.equal(new Set(definitions).size, definitions.length,
    "duplicate CREATE OR REPLACE FUNCTION definitions found: " + definitions.join(", "));
});

test("New Agent RPCs are present in the protected API allowlist", () => {
  for (const rpc of [
    "androiddb_v0_agent_session_context",
    "androiddb_v0_agent_pending_stop",
    "androiddb_v0_agent_confirm_stop",
    "androiddb_v0_agent_stardesk_session_event_v2"
  ]) assert.ok(server.includes(rpc), "missing Agent RPC: " + rpc);
  assert.match(server, /AGENT_SESSION_CONTROL_RATE_LIMITED/);
  assert.match(server, /consumeAgentSessionEventRate\(key\)/);
});

test("Termux updater is pinned and isolated to StarDesk Custom DB/API", () => {
  assert.match(updater, /DB_NAME="stardesk_custom_v0"/);
  assert.match(updater, /API_PORT="8789"/);
  assert.match(updater, /SERVICE_NAME="stardesk-custom-v0-api"/);
  assert.match(updater, /pg_dump/);
  assert.match(updater, /pg_restore --list/);
  assert.match(updater, /SOURCE_REF/);
  assert.match(updater, /androiddb_v0_039_agent_pairing_recovery/);
  assert.doesNotMatch(updater, /sv (restart|down|up) (ani-games-ready-api|postgres)/);
});
