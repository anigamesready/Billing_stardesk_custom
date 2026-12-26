import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync("backend/android-db/migrations/061_coin_lot_continuity_fifo_projection.sql", "utf8");
const chargeBase = readFileSync("backend/android-db/migrations/031_stardesk_invite_coin_sessions.sql", "utf8");
const api = readFileSync("backend/android-db/server/server.mjs", "utf8");
const web = readFileSync("web-remote/index.html", "utf8");
const netlify = readFileSync("netlify/functions/remote-api.mjs", "utf8");
const smoke = readFileSync("tests/coin-lot-continuity-061-postgres-smoke.sql", "utf8");

test("DB061 is pinned to the currently deployed DB048 + WOL_MULTI_PC_056 native-Coin baseline", () => {
  assert.match(migration, /androiddb_v0_048_agent_pulse_request_batch/);
  assert.match(migration, /WOL_MULTI_PC_056/);
  assert.match(migration, /v_scale IS DISTINCT FROM 1 OR v_price IS DISTINCT FROM 10/);
  assert.match(migration, /COIN_LOT_061_EXISTING_FIFO_DEBIT_CONTRACT_MISMATCH/);
});

test("DB061 updates only the projected-end helper and preserves live debit FIFO", () => {
  assert.match(migration, /CREATE OR REPLACE FUNCTION private\.androiddb_v0_coin_projected_end_at/);
  assert.doesNotMatch(migration, /CREATE OR REPLACE FUNCTION private\.androiddb_v0_coin_rental_charge/);
  assert.match(migration, /v_cursor:=v_cursor\+/);
  assert.match(migration, /STAR_DESK_COIN_LOT_CONTINUITY_061/);
  assert.match(chargeBase, /ORDER BY expires_at,created_at,id/);
  assert.match(chargeBase, /v_left:=v_charge;/);
  assert.match(chargeBase, /v_left:=v_left-v_taken;/);
});

test("one FIFO billing event must cross a lot boundary without terminating the rental", () => {
  for (const token of [
    "coin_lot_061_fixture_reset",
    "v_first_remaining<>0",
    "abs(v_second_remaining-1800)>0.10",
    "v_session_status<>'connected'",
    "v_active_pointer IS DISTINCT FROM v_session_id",
    "v_pending_stop_count<>0",
    "v_ledger_count<>2",
    "COIN_LOT_061_IDEMPOTENT_REPLAY_FAILED"
  ]) assert.ok(smoke.includes(token), `missing behavioral assertion: ${token}`);
});

test("merged API keeps Admin archive and Partner public registration routes", () => {
  assert.match(api, /androiddb_v0_admin_delete_rental:/);
  assert.match(api, /androiddb_v0_partner_public_register_client:/);
  assert.match(api, /consumePartnerPublicRegistrationGlobalRate/);
});

test("Remote Web proxy exposes only its intended Partner registration RPC", () => {
  assert.match(netlify, /androiddb_v0_partner_public_register_client/);
  assert.match(netlify, /const ALLOWED = new Set\(ALLOWED_REMOTE_RPCS\)/);
  assert.match(web, /androiddb_v0_partner_public_register_client|partner_public_register_client/);
  assert.doesNotMatch(api, /androiddb_v0_remote_policy_acknowledge:/);
});
