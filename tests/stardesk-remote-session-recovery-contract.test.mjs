import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/033_remote_session_reservation_recovery.sql");
const server = read("backend/android-db/server/server.mjs");
const html = read("android-client/app/src/main/assets/index.html");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");

test("Remote reservations expire quickly and can only be cancelled by their owning client", () => {
  assert.match(migration, /request_expires_at SET DEFAULT \(clock_timestamp\(\) \+ interval '90 seconds'\)/);
  assert.match(migration, /rental_account_id=c\.rental_account_id/);
  assert.match(migration, /client_session_id=c\.id/);
  assert.match(migration, /s\.status='connected'/);
  assert.match(migration, /s\.status<>'requested'/);
  assert.match(migration, /HOST_ACTIVE_AWAITING_AGENT_EVENT/);\n  assert.match(migration, /HOST_MONITOR_UNCONFIRMED/);\n  assert.match(migration, /HOST_STATE_NOT_CONFIRMED_IDLE/);
  assert.match(migration, /status='cancelled'/);
  assert.match(migration, /client_returned_without_connect/);
});

test("A real CONNECTED event wins over closing the Android popup", () => {
  const start = migration.indexOf("CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_cancel_session");
  const end = migration.indexOf("CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_host_readiness", start);
  const body = migration.slice(start, end);
  assert.ok(start >= 0 && end > start);
  assert.ok(body.indexOf("FOR UPDATE") < body.indexOf("IF s.status='connected'"));
  assert.ok(body.indexOf("IF coalesce(d.stardesk_session_state,'unknown')='active'") <
    body.indexOf("SET status='cancelled'"));
});

test("Host readiness distinguishes Agent service heartbeat from the StarDesk tray monitor", () => {
  assert.match(migration, /last_heartbeat_at>clock_timestamp\(\)-interval '60 seconds'/);
  assert.match(migration, /last_ui_monitor_at>clock_timestamp\(\)-interval '45 seconds'/);
  assert.match(migration, /'host_agent_online'/);
  assert.match(migration, /'host_monitor_online'/);
  assert.match(migration, /'active_coin_session',EXISTS/);
  assert.match(migration, /'availability_reason',CASE/);
  assert.match(migration, /AGENT_MONITOR_OFFLINE/);
  assert.match(migration, /RESERVATION_PENDING/);
  assert.match(migration, /SESSION_STATE_UNKNOWN/);
});

test("The API exposes cancellation and readiness only through authenticated Remote RPCs", () => {
  assert.match(server, /androiddb_v0_remote_cancel_session: \{ auth: "remote_client"/);
  assert.match(server, /androiddb_v0_remote_host_readiness: \{ auth: "remote_client"/);
  assert.match(server, /api\.androiddb_v0_remote_cancel_session\(\$1::text,\$2::uuid,\$3::text\)/);
  assert.match(server, /api\.androiddb_v0_remote_host_readiness\(\$1::text\)/);
});

test("Remote dashboard displays requested separately and DIPAKAI only after confirmed connected", () => {
  assert.match(html, /const connected=!!p\.active_coin_session&&sessionState==="active"/);
  assert.match(html, /const pending=p\.pending_session_status==="requested"\|\|p\.account_reservation_status==="requested"/);
  assert.match(html, /SESI CONNECTED • DIPAKAI/);
  assert.match(html, /MENUNGGU STAR DESK CONNECTED/);
  assert.match(html, /host\.availability_reason/);
});

test("Returning from StarDesk releases a request only after a short Agent-event grace and a fresh status check", () => {
  assert.match(html, /window\.onRemoteAppResume=async function/);
  assert.match(html, /await new Promise\(resolve=>setTimeout\(resolve,4500\)\)/);
  assert.match(html, /if\(state\.activeSessionStatus==="requested"\)/);
  assert.match(html, /cancelRequestedSession\(sessionId,"client_returned_without_connect",true\)/);
  assert.match(html, /function cancelRequestedSession\(/);
  assert.match(html, /androiddb_v0_remote_cancel_session/);
});

test("Closing the popup cancels only a still-requested reservation, never a connected session", () => {
  assert.match(html, /function closeSessionPopup\(skipCancel=false\)/);
  assert.match(html, /state\.activeSessionStatus==="requested"/);
  assert.match(html, /cancelRequestedSession\(sessionId,"client_cancelled",true\)/);
  assert.match(html, /if\(result\?\.status==="connected"\)/);
});

test("Agent retries an incomplete capture only on a later StarDesk UI event, not a periodic copy loop", () => {
  assert.match(tray, /retrySyncOnNextWindowEvent/);
  assert.match(tray, /windowEvent is not null[\s\S]*?retrySyncOnNextWindowEvent/);
  assert.match(tray, /monitorHeartbeatTimer\.Interval = 15000/);
  assert.match(tray, /One attempt per transition/);
  assert.match(capture, /FindInviteUrl\(nodes\)/);
  assert.match(capture, /!\s*string\.IsNullOrWhiteSpace\(inviteUrl\)/);
  assert.match(capture, /&&\s*!string\.IsNullOrWhiteSpace\(inviteUrl\)/);
});
