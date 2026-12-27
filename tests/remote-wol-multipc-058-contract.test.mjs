import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const root=new URL("../",import.meta.url);
const read=(path)=>readFile(new URL(path,root),"utf8");
const [migration,updater,remote,gradle,smoke,integration]=await Promise.all([
  read("backend/android-db/migrations/058_remote_wol_multi_pc.sql"),
  read("backend/android-db/termux/upgrade-stardesk-db-unified-058-061.sh"),
  read("android-client/app/src/main/assets/index.html"),
  read("android-client/app/build.gradle"),
  read("tests/remote-wol-multipc-058-postgres-smoke.sql"),
  read("tests/db-unified-059-061-integration.sql")
]);

function functionBlock(source,name){
  const start=source.indexOf("CREATE OR REPLACE FUNCTION "+name);
  assert.notEqual(start,-1,"function missing: "+name);
  const end=source.indexOf("$function$;",start);
  assert.notEqual(end,-1,"function terminator missing: "+name);
  return source.slice(start,end+11);
}

test("DB058 removes only the cross-PC account-wide lock and preserves the per-PC guard",()=>{
  const powerOn=functionBlock(migration,"api.androiddb_v0_remote_wol_power_on(");
  assert.match(migration,/REMOTE_WOL_MULTI_PC_058_REQUIRES_DB056/);
  assert.match(migration,/REMOTE_WOL_QUEUE_057/);
  assert.match(powerOn,/REMOTE_WOL_MULTI_PC_058/);
  assert.doesNotMatch(powerOn,/ANDROIDDB_V0_REMOTE_WOL_ACCOUNT_POWER_ON_PENDING/);
  assert.doesNotMatch(powerOn,/rental_pc_id<>pc\.id/);
  assert.match(powerOn,/WHERE rental_pc_id=pc\.id/);
  assert.match(migration,/androiddb_v0_remote_wol_one_active_pc_idx/);
  assert.doesNotMatch(migration,/DROP INDEX|DROP TABLE|ALTER TABLE/i);
  assert.match(migration,/WOL_MULTI_PC_056/);
});

test("Coin and session eligibility, per-PC Relay binding, FIFO limit and no-debit behavior remain",()=>{
  const powerOn=functionBlock(migration,"api.androiddb_v0_remote_wol_power_on(");
  assert.match(powerOn,/ANDROIDDB_V0_REMOTE_WOL_SESSION_BUSY/);
  assert.match(powerOn,/coin_rental_sessions/);
  assert.match(powerOn,/balance<1000\*coalesce\(v_coin_scale,1\)/);
  assert.match(powerOn,/'coin_debited',0/);
  assert.match(powerOn,/id=pc\.wol_relay_id/);
  assert.match(powerOn,/last_seen_at>clock_timestamp\(\)-interval '90 seconds'/);
  assert.match(powerOn,/v_queue_limit constant integer:=32/);
  assert.match(powerOn,/interval '30 minutes'/);
  assert.match(powerOn,/v_account_request_limit constant integer:=32/);
  assert.match(powerOn,/\)>=v_account_request_limit THEN/);
  assert.match(powerOn,/REMOTE_WOL_RATE_LIMITED/);
  assert.match(powerOn,/ANDROIDDB_V0_REMOTE_WOL_RELAY_QUEUE_FULL/);
});

test("Remote APK stores independent idempotency records and poll tasks per PC",()=>{
  assert.match(remote,/function remoteWakeStorageKey\(pcId\)/);
  assert.match(remote,/function readRemoteWakeRecord\(pcId\)/);
  assert.match(remote,/function clearRemoteWakeRecord\(pcId\)/);
  assert.match(remote,/remoteWakePollTasks=new Map\(\)/);
  assert.match(remote,/remoteWakePollTasks\.has\(pcId\)/);
  assert.match(remote,/function readRemoteWakeRecords\(\)/);
  assert.match(remote,/remote_wol_pending_/);
  assert.match(remote,/remoteWakeLegacyStorageKey/);
  assert.match(remote,/pre-058 account-wide record may still exist after upgrading the APK/);
  assert.match(remote,/state\.wolPowerRequests\[key\]/);
  assert.doesNotMatch(remote,/Akun ini masih memiliki permintaan POWER ON untuk PC lain/);
  assert.match(remote,/const REMOTE_WOL_STATUS_POLL_MS=10000/);
  assert.match(remote,/const REMOTE_WOL_MAX_FOREGROUND_POLLS=48/);
  assert.match(remote,/PC lain tetap bisa menerima permintaan independen/);
});

test("DB058 regression exercises two PCs for the exact same client/account and same Relay",()=>{
  assert.match(smoke,/f\.client_token,f\.pc_id,'remote-wol-058-same-account-pc1'/);
  assert.match(smoke,/f\.client_token,v_pc_two,'remote-wol-058-same-account-pc2'/);
  assert.match(smoke,/REMOTE_WOL_MULTI_PC_058_PC2_BLOCKED_OR_WRONG_QUEUE/);
  assert.match(smoke,/REMOTE_WOL_MULTI_PC_058_PC1_FIFO_DELIVERY_FAILED/);
  assert.match(smoke,/REMOTE_WOL_MULTI_PC_058_PC2_FIFO_DELIVERY_FAILED/);
  assert.match(smoke,/REMOTE_WOL_MULTI_PC_058_PC1_READY_CONFIRMATION_FAILED/);
  assert.match(smoke,/REMOTE_WOL_MULTI_PC_058_PC2_READY_CONFIRMATION_FAILED/);
  assert.match(smoke,/REMOTE_WOL_MULTI_PC_058_COIN_BALANCE_CHANGED/);
  assert.match(integration,/056_androiddb_v0_wol_multi_pc\.sql/);
  assert.match(integration,/057_agent_stop_session_reconciliation\.sql/);
  assert.match(integration,/057_remote_wol_queue_recovery\.sql/);
  assert.match(integration,/remote-wol-queue-recovery-057-postgres-smoke\.sql/);
  assert.match(integration,/058_remote_wol_multi_pc\.sql/);
  assert.ok(integration.indexOf("057_remote_wol_queue_recovery.sql")<
            integration.indexOf("058_remote_wol_multi_pc.sql"));
  assert.ok(integration.indexOf("058_remote_wol_multi_pc.sql")<
            integration.indexOf("058_admin_rental_archive_safe_delete.sql"));
  assert.match(integration,/remote-wol-multipc-058-postgres-smoke\.sql/);
});

test("Termux DB058 updater is read-only in audit mode and backs up before apply",()=>{
  assert.match(updater,/--audit\|--apply\|--activate-api/);
  assert.match(updater,/APPLY-DB-UNIFIED-058-061/);
  assert.match(updater,/pg_dump/);
  assert.match(updater,/pg_restore --list/);
  assert.match(migration,/v_account_request_limit constant integer:=32/);
  assert.match(updater,/REMOTE_WOL_MULTI_PC_058/);
  assert.match(migration,/REMOTE_WOL_MULTI_PC_058/);
  assert.match(updater,/WOL_MULTI_PC_056/);
  assert.match(migration,/WOL_MULTI_PC_056/);
  assert.match(updater,/backups\/db-unified-058-061/);
  assert.match(updater,/DB060 = one valid Agent per Owner-enabled PC/);
  assert.match(updater,/legacy API on port 8788/);
});

test("Remote SAFE-TEST build advances version without changing application id",()=>{
  assert.match(gradle,/applicationId "com\.anigamesready\.stardeskclient\.coinrp10"/);
  assert.match(gradle,/versionCode 42/);
  assert.match(gradle,/1\.0\.5-pc-inventory-cleanup/);
  assert.match(gradle,/applicationIdSuffix "\.optimization"/);
});
