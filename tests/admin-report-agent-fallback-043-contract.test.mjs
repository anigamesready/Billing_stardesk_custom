import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const api = read("backend/android-db/server/server.mjs");
const migration = read("backend/android-db/migrations/043_admin_reporting_agent_fallback.sql");
const ui = read("admin-androiddb-v0/app/src/main/assets/index.html");
const native = read("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java");
const updater = read("backend/android-db/termux/upgrade-stardesk-admin-report-agent-043.sh");

test("Admin UI RPCs for Coin, Partner, reports, Agent revoke and restore are allowlisted", () => {
  const start = api.indexOf("const RPC = {");
  const end = api.indexOf("\n};", start);
  assert.ok(start >= 0 && end > start);
  const map = api.slice(start, end);
  for (const name of [
    "androiddb_v0_admin_reporting_summary",
    "androiddb_v0_admin_reporting_rows",
    "androiddb_v0_admin_report_export_audit",
    "androiddb_v0_admin_partner_create",
    "androiddb_v0_admin_partner_account",
    "androiddb_v0_admin_partner_update",
    "androiddb_v0_admin_partner_profiles",
    "androiddb_v0_admin_partner_registrations",
    "androiddb_v0_admin_partner_registration_review",
    "androiddb_v0_admin_partner_claims",
    "androiddb_v0_admin_partner_claim_action",
    "androiddb_v0_admin_partner_reporting_summary",
    "androiddb_v0_admin_partner_reporting_rows",
    "androiddb_v0_admin_agent_revocation_list",
    "androiddb_v0_admin_agent_restore"
  ]) assert.ok(map.includes(name + ":"), "Missing API RPC " + name);
  assert.match(api, /androiddb_v0_agent_pending_stop/);
  assert.match(api, /androiddb_v0_agent_confirm_stop/);
  assert.match(api, /androiddb_v0_agent_stardesk_session_event_v2/);
});

test("Admin UI reports read Coin/Partner data and native Android bridge can save XLSX", () => {
  for (const token of [
    "loadCoinReporting()",
    "androiddb_v0_admin_reporting_summary",
    "androiddb_v0_admin_partner_reporting_summary",
    "exportCoinReportXlsx()",
    "AniAdminV0.exportXlsx",
    "androiddb_v0_admin_report_export_audit",
    "agentFallbackList",
    "androiddb_v0_admin_agent_revocation_list",
    "restoreAgentFallback",
    "coinPerformanceTable",
    "coinTransactionTable",
    "renderCoinReportTables",
    'p_sheet:"pcs"',
    'p_sheet:"sessions"',
    'p_sheet:"sales"'
  ]) assert.ok(ui.includes(token), "Admin UI missing " + token);
  assert.match(native, /writeXlsxToDownloads/);
  assert.ok(native.includes("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"));
  assert.ok(native.includes("MediaStore.Downloads.EXTERNAL_CONTENT_URI"));
  assert.doesNotMatch(ui, /androiddb_v0_admin_reseller_profiles/);
});

test("Migration 043 is additive, scoped to schema 042, and does not resurrect revoked credentials", () => {
  assert.match(migration, /STAR_DESK_043_REQUIRES_042_NATIVE_COIN/);
  assert.match(migration, /androiddb_v0_043_admin_reporting_agent_fallback/);
  assert.match(migration, /agent_revocation_fallbacks/);
  assert.match(migration, /Agent was already revoked before DB 043/);
  assert.match(migration, /ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION/);
  assert.match(migration, /ANDROIDDB_V0_AGENT_STOP_CONFIRMATION_PENDING/);
  assert.ok(migration.includes("CREATE UNIQUE INDEX IF NOT EXISTS androiddb_v0_agent_devices_active_pc_uidx") && migration.includes("ON androiddb_v0.agent_devices(rental_pc_id)") && migration.includes("WHERE revoked_at IS NULL"));
  assert.match(migration, /ANDROIDDB_V0_AGENT_OLD_IDENTITY_CANNOT_BE_RESTORED/);
  assert.match(migration, /status='revoked'/);
  assert.match(migration, /replacement_agent_device_id/);
  assert.match(migration, /legacy_reseller_reporting_available',false/);
  assert.ok(!migration.includes("DELETE FROM androiddb_v0.agent_devices"));
  assert.ok(!migration.includes("SET revoked_at=NULL"));
});

test("Termux updater is bound to local StarDesk DB 8789 and has fail-closed backups", () => {
  assert.match(updater, /DB_NAME="stardesk_custom_v0"/);
  assert.match(updater, /SOURCE_REF="75d99092d68e0be33287e236ddc0f796d462d9a6"/);
  assert.match(updater, /EXPECTED_SERVER_BLOB="35d8dd2fc9f7d3829b85c68051d4cb7d05d651e1"/);
  assert.match(updater, /EXPECTED_MIGRATION_BLOB="1a0530f99e7df942f3f08180ba0c54113d5df5e9"/);
  assert.match(updater, /75d99092d68e0be33287e236ddc0f796d462d9a6/);
  assert.match(updater, /RPC_COUNT/);
  assert.match(updater, /admin_context/);
  assert.match(updater, /wol_relay_enqueue/);
  assert.match(updater, /androiddb_v0_agent_confirm_stop/);
  assert.match(updater, /API_PORT="8789"/);
  assert.match(updater, /SERVICE_NAME="stardesk-custom-v0-api"/);
  assert.match(updater, /pg_dump/);
  assert.match(updater, /pg_restore --list/);
  assert.match(updater, /AUTH_REQUIRED/);
  assert.match(updater, /androiddb_v0_042_agent_stop_meter_continuity/);
  assert.doesNotMatch(updater, /ani-games-ready-api|PORT=8787|PORT=8788/);
});

test("PostgreSQL smoke exercises Agent revoke/fresh restore and report/export metadata", () => {
  const smoke = read("tests/admin-report-agent-fallback-043-postgres-smoke.sql");
  for (const marker of [
    "ADMIN043_REVOKE_DID_NOT_CREATE_FALLBACK",
    "ADMIN043_ACTIVE_COIN_SESSION_REVOKE_WAS_ALLOWED",
    "ADMIN043_REVOKED_OLD_TOKEN_WAS_ACCEPTED",
    "ADMIN043_NEW_IDENTITY_RESTORE_FAILED",
    "ADMIN043_COIN_REPORT_SUMMARY_INVALID",
    "ADMIN043_PARTNER_REPORTING_FAILED",
    "ADMIN043_EXPORT_AUDIT_INSERT_FAILED"
  ]) assert.ok(smoke.includes(marker), "missing smoke scenario: " + marker);
});

test("PostgreSQL 043 smoke fixture is complete, single-pass, and migrates Partner 041 before Agent 042", () => {
  const smoke = read("tests/admin-report-agent-fallback-043-postgres-smoke.sql");
  assert.equal(smoke.split("CREATE TABLE IF NOT EXISTS androiddb_v0.agent_enrollments").length - 1, 1);
  assert.equal(smoke.split("DO $admin043$").length - 1, 1);
  assert.ok(smoke.includes("agent_token_hash text NOT NULL CHECK(agent_token_hash ~ '^[0-9a-f]{64}$')"));
  assert.ok(smoke.includes("pair_code_hash text NOT NULL UNIQUE CHECK(pair_code_hash ~ '^[0-9a-f]{64}$')"));
  assert.ok(smoke.includes("CREATE TABLE IF NOT EXISTS androiddb_v0.agent_commands"));
  assert.ok(smoke.includes("CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_heartbeat("));
  assert.ok(smoke.includes("CREATE TABLE IF NOT EXISTS androiddb_v0.audit_events"));
  assert.ok(smoke.includes("ADD COLUMN IF NOT EXISTS created_at timestamptz NOT NULL DEFAULT now()"));
  assert.ok(smoke.includes("ALTER COLUMN last_heartbeat_at DROP NOT NULL"));
  assert.ok(smoke.includes("OLD-PAIR-CODE-043"));
  for (const column of ["computer_name","windows_version","gpu_name","agent_version","paired_at"]) {
    assert.ok(smoke.includes("ADD COLUMN IF NOT EXISTS " + column), "missing production 027 Agent fixture column " + column);
  }
  const partner = smoke.indexOf("migrations/041_partner_admin_reporting_recovery.sql");
  const continuity = smoke.indexOf("migrations/042_agent_stop_meter_continuity.sql");
  const reporting = smoke.indexOf("migrations/043_admin_reporting_agent_fallback.sql");
  assert.ok(partner > 0 && partner < continuity && continuity < reporting,
    "Expected the 041 -> 042 -> 043 migration order");
});
