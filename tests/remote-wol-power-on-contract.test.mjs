import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
const sql=await readFile(new URL("../backend/android-db/migrations/052_remote_client_wol_power_on.sql",import.meta.url),"utf8");
test("Remote Power On is balance-gated in SQL and never debits Coin",()=>{
 assert.match(sql,/balance<1000\*coalesce\(coin_scale,1\)/);
 assert.match(sql,/private\.androiddb_v0_expire_wallet/);
 assert.match(sql,/coin_debited',0/);
 assert.doesNotMatch(sql,/UPDATE androiddb_v0\.(coin_wallets|coin_lots)/);
 assert.doesNotMatch(sql,/INSERT INTO androiddb_v0\.coin_rental_sessions/);
});
test("Remote Power On uses only the PC's bound relay and rejects stale relays",()=>{
 assert.match(sql,/pc\.wol_relay_id/);
 assert.match(sql,/relay_id=pc\.wol_relay_id/);
 assert.match(sql,/last_seen_at>clock_timestamp\(\)-interval '90 seconds'/);
 assert.match(sql,/INSERT INTO androiddb_v0\.wol_relay_commands/);
});
test("Relay ACK does not equal PC ready; Agent and StarDesk must report readiness",()=>{
 assert.match(sql,/cmd\.status='packet_sent'/);
 assert.match(sql,/d\.last_heartbeat_at>coalesce\(cmd\.packet_sent_at,q\.requested_at\)/);
 assert.match(sql,/d\.last_ui_monitor_at>clock_timestamp\(\)-interval '45 seconds'/);
 assert.match(sql,/next_status:='pc_ready'/);
});
test("request is scoped to caller, idempotent and rate limited",()=>{
 assert.match(sql,/client_session_id=c\.id AND idempotency_key=p_idempotency_key/);
 assert.match(sql,/client_session_id=c\.id AND rental_account_id=c\.rental_account_id/);
 assert.match(sql,/REMOTE_WOL_RATE_LIMITED/);
});
