import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/048_agent_pulse_request_batch.sql");
const server = read("backend/android-db/server/server.mjs");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const remote = read("android-client/app/src/main/assets/index.html");
const admin = read("admin-androiddb-v0/app/src/main/assets/index.html");
const partner = read("reseller-android/app/src/main/assets/index.html");
const relay = read("edge/cloudflare/ani-games-db-android-stage-ws-relay.mjs");

test("Agent pulse is authenticated, typed, and protected by the existing session-control limiter", () => {
  assert.match(server, /androiddb_v0_agent_pulse: \{ auth: "agent"/);
  assert.match(server, /"p_monitor_alive","p_monitor_lost_event_id","p_event_id"/);
  assert.ok(server.includes("api.androiddb_v0_agent_pulse($1::text,$2::text,$3::text,$4::text,$5::text,$6::boolean,$7::uuid,$8::uuid)"));
  const limiterStart = server.indexOf('if (spec.auth === "agent"');
  const limiterEnd = server.indexOf("].includes(name)", limiterStart);
  assert.ok(limiterStart >= 0 && limiterEnd > limiterStart);
  assert.ok(server.slice(limiterStart, limiterEnd).includes('"androiddb_v0_agent_pulse"'));
});

test("DB048 calls existing functions in the established order and grants only the runtime role", () => {
  const names = [
    "api.androiddb_v0_agent_heartbeat",
    "api.androiddb_v0_agent_ui_monitor_heartbeat",
    "api.androiddb_v0_agent_stardesk_session_event",
    "api.androiddb_v0_agent_stardesk_session_tick"
  ];
  const positions = names.map(name => migration.indexOf(name));
  assert.ok(positions.every(position => position >= 0));
  assert.ok(positions.every((position, index) => index === 0 || position > positions[index - 1]));
  assert.match(migration, /SECURITY DEFINER/);
  assert.match(migration, /SET search_path/);
  assert.match(migration, /REVOKE ALL ON FUNCTION api\.androiddb_v0_agent_pulse/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION api\.androiddb_v0_agent_pulse[^;]+TO stardesk_v0_runtime/);
  assert.match(migration, /androiddb_v0_044_admin_daily_rental_pc_schedule/);
  assert.match(migration, /REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045/);
  assert.match(migration, /source_ref IN \([\s\S]*REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045/);
  assert.match(migration, /ANDROIDDB_V0_048_SCHEMA_MARKER_UPDATE_FAILED/);
  assert.doesNotMatch(migration, /\b(?:DROP|TRUNCATE)\b/i);
  assert.doesNotMatch(migration, /DELETE FROM/i);
  assert.doesNotMatch(migration, /UPDATE androiddb_v0\.(?:coin_|rental_|agent_devices)/i);
});

test("Windows Agent uses 15s baseline and schedules one precise DB pulse near Coin zero", () => {
  const start = worker.indexOf("private async Task HeartbeatAndRunCommandsAsync(");
  const end = worker.indexOf("private async Task ExecuteCommandAsync(", start);
  const body = worker.slice(start, end);
  assert.match(body, /"androiddb_v0_agent_pulse"/);
  assert.match(body, /p_event_id = Guid.NewGuid\(\)/);
  assert.match(body, /p_monitor_alive = monitorFresh/);
  assert.match(body, /p_monitor_lost_event_id = monitorLostEventId/);
  assert.doesNotMatch(body, /RpcAsync\("androiddb_v0_agent_(?:heartbeat|ui_monitor_heartbeat|stardesk_session_tick)"/);
  // Durable STOP is loaded in the existing pulse's DB session_context
  // and then served from the Windows Service cache over the local Tray pipe.
  assert.match(worker, /"androiddb_v0_agent_session_context"/);
  assert.match(worker, /UpdatePendingStopCache/);
  assert.match(worker, /GetPendingStopCache/);
  assert.match(worker, /"androiddb_v0_agent_confirm_stop"/);
  assert.doesNotMatch(worker, /RpcAsync\("androiddb_v0_agent_pending_stop"/);
  assert.match(worker, /TimeSpan.FromSeconds\(15\)/);
  assert.match(worker, /GetNextHeartbeatDelay/);
  assert.match(worker, /projected_end_at/);
  assert.match(worker, /TimeSpan.FromMilliseconds\(250\)/);
});

test("Remote status and public estimate polling are reduced while local countdowns remain one-second", () => {
  assert.match(remote, /REMOTE_SESSION_STATUS_POLL_MS=10000/);
  assert.match(remote, /REMOTE_PUBLIC_ESTIMATE_REFRESH_MS=60000/);
  assert.match(remote, /setInterval\(updateActiveSessionClock,1000\)/);
  assert.match(remote, /publicPcEstimateClockTimer=setInterval\(\(\)=>/);
  assert.doesNotMatch(remote, /refreshActiveSessionStatus\(true\),6000/);
  assert.doesNotMatch(remote, /refreshPublicPcEstimates\(\),30000/);
});

test("Admin halves the remote PC schedule refresh but preserves local 1s countdown; Partner remains event-driven", () => {
  assert.match(admin, /ADMIN_PC_SCHEDULE_REFRESH_MS=60000/);
  assert.match(admin, /pcScheduleClockTimer=setInterval/);
  assert.match(admin, /pcScheduleRefreshTimer=setInterval/);
  assert.match(admin, /\},1000\)/);
  assert.match(admin, /\},ADMIN_PC_SCHEDULE_REFRESH_MS\)/);
  assert.doesNotMatch(partner, /setInterval\(/);
});

test("WebSocket ping/pong remains server AutoResponse; this patch does not alter relay heartbeat", () => {
  assert.match(relay, /setWebSocketAutoResponse\?\.\(\s*new WebSocketRequestResponsePair\(\s*"AGENT_PING"\s*,\s*"AGENT_PONG"\s*\)\s*\)/);
});
