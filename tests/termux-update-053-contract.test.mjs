import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const script=readFileSync(new URL("../backend/android-db/termux/upgrade-stardesk-remote-wol-053.sh",import.meta.url),"utf8");

test("Termux updater requires the DB044/045 native-Coin baseline and never reconverts Coin",()=>{
  assert.ok(script.includes("androiddb_v0_044_admin_daily_rental_pc_schedule"));
  assert.ok(script.includes("REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045"));
  assert.ok(script.includes('= "1|10"'));
  assert.ok(script.includes("Tidak menjalankan migrasi DB034/DB036 atau konversi ulang Coin"));
  assert.ok(!script.includes("034_anicoin_rp10.sql"));
  assert.ok(!script.includes("036_native_coin_rp10.sql"));
});

test("Termux updater defaults to dry-run, backs up and stops only the dedicated API",()=>{
  assert.ok(script.includes('RUN_MODE="${1:-}"'));
  assert.ok(script.includes('if [ "$RUN_MODE" != "--apply" ] && [ "$RUN_MODE" != "--resume-051-053" ]; then'));
  assert.ok(script.includes("pg_dump"));
  assert.ok(script.includes("pg_restore"));
  assert.ok(script.includes("restore_database_backup_safely"));
  assert.ok(script.includes("TEMPLATE template0"));
  assert.ok(!/pg_restore[^\n]*--clean/.test(script),"Rollback must not clean production objects in-place.");
  assert.ok(script.includes('RENAME TO :"failed_db"'));
  assert.ok(script.indexOf("DB_MIGRATIONS_STARTED=1") < script.indexOf('if [ "$CURRENT_SOURCE"'));
  assert.ok(script.includes('sv" down "$SERVICE_NAME'));
  assert.ok(script.includes('sv" up "$SERVICE_NAME'));
  assert.ok(script.includes('sv" restart "$SERVICE_NAME'));
  assert.ok(script.lastIndexOf("API_STOPPED=0") > script.lastIndexOf("ROLLBACK_ENABLED=0"));
  assert.ok(!script.includes('sv" restart postgres'));
  assert.ok(script.includes("DATABASE_URL"));
  assert.ok(script.includes("127.0.0.1"));
  assert.ok(script.includes("--resume-dry-run"));
  assert.ok(script.includes("--resume-051-053"));
  assert.ok(script.includes("RESUME-STAR-DESK-051-053"));
  assert.ok(script.includes("Mode RESUME"));
  assert.ok(script.includes("STAR_DESK_CONFIRM"));
  assert.ok(script.includes("RECOVERY_OK"));
  assert.ok(script.includes("API sengaja dibiarkan down"));
  assert.ok(script.includes("OWNER_FUNCTIONS_OK"));
  assert.ok(script.includes("RELEASE_053_OWNER_PRO_FUNCTION_OWNERSHIP_POSTFLIGHT_FAILED"));
  assert.ok(script.includes("RELEASE_053_TABLE_OWNERSHIP_OR_RLS_POSTFLIGHT_FAILED"));
  assert.ok(script.includes("RELEASE_053_AGENT_POWER_GUARD_POSTFLIGHT_FAILED"));
  assert.ok(script.includes("RELEASE_053_PARTNER_TOPUP_CAP_POSTFLIGHT_FAILED"));
  assert.ok(script.includes("androiddb_v0_admin_owner_directory"));
  assert.ok(script.includes("androiddb_v0_owner_context"));
  assert.ok(script.includes('check_http_route "/device/wol/enroll"'));
  assert.ok(script.includes('check_http_route "/device/wol/heartbeat"'));
  assert.ok(script.includes("WOL_RELAY_AUTH_REQUIRED"));
  assert.ok(script.includes("REMOTE_052_DEPS"));
  assert.ok(script.includes("PARTNER_053_ANCHORS"));
  assert.ok(script.includes("AGENT_050_STATE"));
});

test("Termux updater checks final RPC allowlist, local DB health and Gateway health diagnostically",()=>{
  for(const rpc of ["androiddb_v0_agent_pulse","androiddb_v0_admin_wol_create_enrollment","androiddb_v0_admin_wol_relays","androiddb_v0_agent_pair_wol_relay","androiddb_v0_remote_wol_power_on","androiddb_v0_remote_wol_power_status","androiddb_v0_partner_context"])
    assert.ok(script.includes(rpc),"Missing postflight route "+rpc);
  assert.ok(script.includes('data.api !== "online"'));
  assert.ok(script.includes('data.database !== "online"'));
  assert.ok(script.includes("/stardesk/_ani_gateway/health"));
});
