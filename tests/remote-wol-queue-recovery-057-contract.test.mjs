import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const root=new URL("../",import.meta.url);
const read=(path)=>readFile(new URL(path,root),"utf8");
const [migration,server,remote,gradle]=await Promise.all([
  read("backend/android-db/migrations/057_remote_wol_queue_recovery.sql"),
  read("backend/android-db/server/server.mjs"),
  read("android-client/app/src/main/assets/index.html"),
  read("android-client/app/build.gradle")
]);

const functionBlock=(name)=>{
  const start=migration.indexOf("CREATE OR REPLACE FUNCTION "+name);
  assert.notEqual(start,-1,"function missing: "+name);
  const end=migration.indexOf("$function$;",start);
  assert.notEqual(end,-1,"function terminator missing: "+name);
  return migration.slice(start,end+11);
};

test("DB057 is additive over DB056 and preserves the one-active-request-per-PC guard",()=>{
  assert.match(migration,/REMOTE_WOL_QUEUE_057_REQUIRES_DB056/);
  assert.match(migration,/v_source IS DISTINCT FROM 'WOL_MULTI_PC_056'/);
  assert.match(migration,/androiddb_v0_remote_wol_one_active_pc_idx/);
  assert.doesNotMatch(migration,/DROP INDEX[^;]*androiddb_v0_remote_wol_one_active_pc_idx/i);
  assert.match(migration,/REMOTE_WOL_QUEUE_057_METADATA_CHANGED/);
});

test("new key and new client session reuse the existing active PC request",()=>{
  const powerOn=functionBlock("api.androiddb_v0_remote_wol_power_on(");
  assert.match(powerOn,/WHERE rental_pc_id=pc\.id/);
  assert.match(powerOn,/status IN \('queued','delivered','packet_sent','waiting_for_pc'\)/);
  assert.match(powerOn,/existing\.rental_account_id<>r\.id/);
  assert.match(powerOn,/reused_pending/);
  assert.match(powerOn,/WHERE rental_account_id=r\.id[\s\S]*idempotency_key=p_idempotency_key/);
  assert.doesNotMatch(powerOn,/created_at>clock_timestamp\(\)-interval '120 seconds'/);
  const status=functionBlock("api.androiddb_v0_remote_wol_power_status(");
  assert.match(status,/rental_account_id=c\.rental_account_id/);
  assert.doesNotMatch(status,/client_session_id=c\.id AND rental_account_id/);
  assert.doesNotMatch(migration,/api\.androiddb_v0_remote_wol_power_pending/);
});

test("shared Relay uses a bounded 30-minute FIFO queue and idempotent ACK",()=>{
  const powerOn=functionBlock("api.androiddb_v0_remote_wol_power_on(");
  assert.match(powerOn,/interval '30 minutes'/);
  assert.match(powerOn,/v_queue_limit constant integer:=32/);
  assert.match(powerOn,/ANDROIDDB_V0_REMOTE_WOL_RELAY_QUEUE_FULL/);
  assert.match(powerOn,/estimated_wait_seconds/);
  const poll=functionBlock("api.androiddb_v0_wol_relay_poll(");
  assert.match(poll,/ORDER BY created_at ASC,id ASC/);
  assert.match(poll,/FOR UPDATE SKIP LOCKED/);
  const remoteEnqueue=powerOn.slice(powerOn.indexOf("INSERT INTO androiddb_v0.wol_relay_commands"));
  assert.match(remoteEnqueue,/created_by,created_at/);
  assert.match(remoteEnqueue,/,clock_timestamp\(\)\s*\)\s*RETURNING id INTO command_id/);
  const admin=functionBlock("api.androiddb_v0_admin_wol_enqueue(");
  const adminEnqueue=admin.slice(admin.indexOf("INSERT INTO androiddb_v0.wol_relay_commands"));
  assert.match(adminEnqueue,/created_by,created_at/);
  assert.match(adminEnqueue,/,clock_timestamp\(\)\s*\)\s*RETURNING id INTO v_command/);
  const ack=functionBlock("api.androiddb_v0_wol_relay_ack(");
  assert.match(ack,/v_current_status=p_status/);
  assert.match(ack,/idempotent',true/);
  assert.match(ack,/v_current_status<>'delivered'/);
  assert.ok(ack.indexOf("FROM androiddb_v0.wol_relays") < ack.indexOf("FROM androiddb_v0.wol_relay_commands"));
  assert.match(ack,/FROM androiddb_v0\.wol_relays[\s\S]*FOR UPDATE/);
});

test("Coin no-debit, 1000-Coin gate, and StarDesk readiness proof are retained",()=>{
  const powerOn=functionBlock("api.androiddb_v0_remote_wol_power_on(");
  assert.match(powerOn,/balance<1000\*coalesce\(v_coin_scale,1\)/);
  assert.match(powerOn,/'coin_debited',0/);
  assert.match(powerOn,/private\.androiddb_v0_expire_wallet/);
  assert.doesNotMatch(powerOn,/UPDATE androiddb_v0\.(coin_wallets|coin_lots)/);
  const sync=functionBlock("private.androiddb_v0_remote_wol_sync_request(");
  assert.match(sync,/last_heartbeat_at>coalesce\(cmd\.packet_sent_at,q\.requested_at\)/);
  assert.match(sync,/last_ui_monitor_at>clock_timestamp\(\)-interval '45 seconds'/);
  assert.match(sync,/status='captured'/);
  assert.match(sync,/stardesk_session_state='idle'/);
  assert.match(sync,/sent_not_confirmed/);
});

test("Remote API keeps its existing Power On and status RPC surface; no API restart is required",()=>{
  assert.match(server,/androiddb_v0_remote_wol_power_on:\s*\{\s*auth:\s*"remote_client"/);
  assert.match(server,/androiddb_v0_remote_wol_power_status:\s*\{\s*auth:\s*"remote_client"/);
  assert.doesNotMatch(server,/androiddb_v0_remote_wol_power_pending/);
});

test("Remote APK restores pending requests, keeps an uncertain PC locked, and polls beyond the old 90-second expiry",()=>{
  assert.match(remote,/REMOTE_WOL_MAX_FOREGROUND_POLLS=48/);
  assert.match(remote,/remote_wol_pending_/);
  assert.match(remote,/writeRemoteWakeRecord/);
  assert.match(remote,/readRemoteWakeRecord/);
  assert.match(remote,/remoteWakePollTask/);
  assert.doesNotMatch(remote,/androiddb_v0_remote_wol_power_pending/);
  assert.match(remote,/wolPowerRequests/);
  assert.match(remote,/refreshPendingRemoteWakeRequests\(\)/);
  assert.match(remote,/PC ini tetap dikunci/);
  assert.match(remote,/reused_pending/);
  assert.match(remote,/remoteWakeIsTerminal/);
  assert.doesNotMatch(remote,/attempt<9/);
});

test("Remote preview version is newer than the previous DB056 preview",()=>{
  assert.match(gradle,/versionCode 41/);
  assert.match(gradle,/1\.0\.3-remote-wol-multipc-058-preview/);
});
