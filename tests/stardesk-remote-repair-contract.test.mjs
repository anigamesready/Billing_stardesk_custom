import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const read=p=>readFileSync(new URL("../"+p,import.meta.url),"utf8");
const migration=read("backend/android-db/migrations/033_remote_session_reservation_recovery.sql");
const api=read("backend/android-db/server/server.mjs");
const remote=read("android-client/app/src/main/assets/index.html");
const agent=read("win-agent/Agent.Tray/AgentTrayForm.cs");
const worker=read("win-agent/Agent.Service/AgentWorker.cs");
test("API exposes authenticated readiness/cancel; migration separates status heartbeat from billable events",()=>{
 assert.match(api,/androiddb_v0_remote_host_readiness:\s*\{\s*auth:\s*"remote_client"/);
 assert.match(api,/androiddb_v0_remote_cancel_session:\s*\{\s*auth:\s*"remote_client"/);
 assert.match(migration,/SESSION_STATE_STALE/);assert.match(migration,/host_state_fresh/);
 assert.match(migration,/androiddb_v0_agent_stardesk_session_event_v032/);
 assert.match(migration,/androiddb_v0_remote_request_session_v032/);
 assert.match(migration,/androiddb_v0_agent_stardesk_session_tick_v032/);
 assert.match(migration,/state heartbeat must never reset coin_rental_sessions\.last_billed_at/);
});
test("Remote renders exact blocker and reconciles an abandoned request on app return",()=>{
 assert.match(remote,/androiddb_v0_remote_host_readiness/);assert.match(remote,/availability_reason==="READY"/);
 assert.match(remote,/SESSION_STATE_STALE/);assert.match(remote,/DIAGNOSTICS_UNAVAILABLE/);
 assert.match(remote,/androiddb_v0_remote_cancel_session/);assert.match(remote,/closeSessionPopup/);
 assert.doesNotMatch(remote,/Belum ada PC dengan izin, tarif, mapping StarDesk, dan Host Agent siap\./);
});
test("Agent heartbeat remains independent from passive UI Automation",()=>{
 assert.match(agent,/ReadPassiveStarDeskAsync/);assert.match(agent,/WaitAsync\(TimeSpan\.FromSeconds\(8\)/);
 assert.match(agent,/SendHostStateLeaseHeartbeatAsync/);assert.match(agent,/state_active/);
 assert.match(agent,/SendSessionEventOnceAsync\("connected", cancellationToken\)/);
 assert.match(worker,/eventType != "state_active"/);assert.match(worker,/eventType != "state_idle"/);
 assert.doesNotMatch(agent,/Process\.GetProcessesByName\("StarDesk"\)\.Length == 0/);
});
