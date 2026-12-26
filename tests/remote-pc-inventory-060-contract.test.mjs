import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/060_remote_pc_inventory_active_agent.sql");
const remote045 = read("backend/android-db/migrations/045_partner_remote_public_pc_session_estimate.sql");
const smoke = read("tests/partner-remote-045-postgres-smoke.sql");
const updater = read("backend/android-db/termux/upgrade-stardesk-remote-pc-inventory-060.sh");

test("DB060 is additive, scoped to the isolated StarDesk DB markers and native Coin", () => {
  assert.match(migration, /androiddb_v0_044_admin_daily_rental_pc_schedule/);
  assert.match(migration, /REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045/);
  assert.match(migration, /androiddb_v0_048_agent_pulse_request_batch/);
  assert.match(migration, /WOL_MULTI_PC_056/);
  assert.match(migration, /stardesk_v0_runtime/);
  assert.match(migration, /stardesk_v0_login/);
  assert.match(migration, /coin_scale=1 AND coin_price_rupiah=10/);
  assert.match(migration, /lock_timeout='5s'/);
  assert.match(migration, /statement_timeout='30s'/);
  assert.doesNotMatch(migration, /(?:INSERT|UPDATE|DELETE)\s+androiddb_v0\.(?:rental_pcs|agent_devices|coin_wallets|coin_lots|coin_ledger|coin_rental_sessions)\b/i);
  assert.doesNotMatch(migration, /DROP\s+(?:TABLE|INDEX|DATABASE)|TRUNCATE\s+TABLE/i);
  assert.doesNotMatch(migration, /SET\s+(?:schema_version|source_ref)\s*=/i);
});

test("DB060 makes the Remote Agent join require one valid Agent without hiding paired offline PCs", () => {
  const oldJoin = migration.slice(migration.indexOf("v_old:="), migration.indexOf("v_new:="));
  const newJoin = migration.slice(migration.indexOf("v_new:="), migration.indexOf("IF position(v_new"));
  assert.match(oldJoin, /LEFT JOIN LATERAL/);
  assert.match(newJoin, /JOIN LATERAL/);
  assert.match(newJoin, /ad\.revoked_at IS NULL/);
  assert.match(newJoin, /ad\.status IS DISTINCT FROM 'revoked'/);
  assert.match(newJoin, /ORDER BY ad\.last_heartbeat_at DESC NULLS LAST/);
  assert.match(newJoin, /LIMIT 1/);
  assert.match(migration, /public_session_estimate/);
  assert.match(remote045, /LEFT JOIN LATERAL/);
  assert.match(remote045, /ad\.revoked_at IS NULL AND ad\.status IS DISTINCT FROM 'revoked'/);
  assert.match(migration, /has_function_privilege\('stardesk_v0_runtime',v_oid,'EXECUTE'\)/);
});

test("Termux updater distinguishes LEFT JOIN from the fixed INNER JOIN in audit and postflight", () => {
  const detectorStart = updater.indexOf("OLD_JOIN=");
  const detectorEnd = updater.indexOf('if [ "$NEW_JOIN"');
  assert.ok(detectorStart >= 0 && detectorEnd > detectorStart);
  const detector = updater.slice(detectorStart, detectorEnd);
  const newJoinDetector = detector.slice(detector.indexOf("NEW_JOIN="));
  assert.ok(detector.includes("position('LEFT JOIN LATERAL ('"));
  assert.ok(newJoinDetector.includes("position('LEFT JOIN LATERAL ('"));
  assert.ok(newJoinDetector.includes(")=0"));
  assert.ok(newJoinDetector.includes("position('JOIN LATERAL ('"));
  const postflight = updater.slice(updater.indexOf('NEW_JOIN=', detectorEnd));
  assert.ok(postflight.includes("position('LEFT JOIN LATERAL ('"));
  assert.ok(postflight.includes(")=0"));
  assert.ok(postflight.includes("position('JOIN LATERAL ('"));
});
test("DB060 is idempotent and fails closed on a changed Remote 045 join", () => {
  assert.match(migration, /REMOTE_PC_INVENTORY_060_UNSUPPORTED_BASELINE/);
  assert.match(migration, /REMOTE_PC_INVENTORY_060_AGENT_JOIN_ANCHOR_MISMATCH/);
  assert.match(migration, /REMOTE_PC_INVENTORY_060_PARTIAL_PATCH_DETECTED/);
  assert.match(migration, /REMOTE_PC_INVENTORY_060_REWRITE_VALIDATION_FAILED/);
  assert.match(migration, /REMOTE_PC_INVENTORY_060_POSTFLIGHT_FAILED/);
  assert.match(migration, /already applied; no changes needed/);
});

test("Disposable PostgreSQL smoke covers duplicate restoration, offline valid pairing, revoked-only and unpaired PCs", () => {
  for (const marker of [
    "REMOTE_PC_INVENTORY_060_RESTORED_PC_CARD_COUNT_INVALID",
    "REMOTE_PC_INVENTORY_060_CURRENT_AGENT_NOT_SELECTED",
    "REMOTE_PC_INVENTORY_060_PAIRED_OFFLINE_PC_HIDDEN",
    "REMOTE_PC_INVENTORY_060_REVOKED_ONLY_PC_STILL_VISIBLE",
    "REMOTE_PC_INVENTORY_060_UNPAIRED_PC_STILL_VISIBLE"
  ]) assert.ok(smoke.includes(marker), "missing DB060 scenario: " + marker);
  assert.match(smoke, /REMOTE_PC_INVENTORY_060/);
  assert.match(smoke, /WOL_MULTI_PC_056/);
});
