import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const pipeClient = read("win-agent/Agent.Tray/AgentCapturePipeClient.cs");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");
const pulse = read("backend/android-db/migrations/048_agent_pulse_request_batch.sql");
const migration = read("backend/android-db/migrations/055_session_safety_restore.sql");

function body(source, start, end) {
  const a = source.indexOf(start);
  const b = source.indexOf(end, a);
  assert.ok(a >= 0 && b > a, "method boundaries missing: " + start);
  return source.slice(a, b);
}

test("Current 0.3.6 Agent uses DB-authoritative pulse and does not replace the meter with UIA/OCR", () => {
  const start = worker.indexOf("private async Task HeartbeatAndRunCommandsAsync(");
  const end = worker.indexOf("private async Task ExecuteCommandAsync(", start);
  assert.ok(start >= 0 && end > start);
  const heartbeat = worker.slice(start, end);
  assert.ok(heartbeat.includes('"androiddb_v0_agent_pulse"'));
  assert.ok(heartbeat.includes("session_meter"));
  assert.ok(heartbeat.includes("coin_exhausted"));
  assert.ok(heartbeat.includes("SESSION_METER_TICK_FAILED"));
  assert.ok(pulse.includes("androiddb_v0_agent_stardesk_session_tick"));
});

test("Durable STOP reaches the Tray and is confirmed only after positive host disconnect evidence", () => {
  assert.ok(worker.includes('"androiddb_v0_agent_confirm_stop"'));
  assert.ok(worker.includes("GetPendingStopCache"));
  assert.ok(worker.includes("GetNextHeartbeatDelay"));
  assert.ok(worker.includes("nextCoinStopAtUtc"));
  assert.ok(worker.includes("projected_end_at"));
  assert.ok(worker.includes("server_time"));
  assert.ok(worker.includes("parsedProjectedEnd - parsedServerTime"));
  assert.ok(worker.includes("pendingStop is not null"));
  assert.ok(worker.includes('"androiddb_v0_agent_session_context"'));
  assert.ok(worker.includes("UpdatePendingStopCache"));
  assert.ok(worker.includes("GetPendingStopCache"));
  assert.ok(worker.includes("session_guard_probe"));
  assert.ok(pipeClient.includes("ProbeSessionGuardAsync"));
  assert.ok(tray.includes("ExternalControlPresent"));
  assert.ok(tray.includes("monitorHeartbeatTimer.Interval = 1000"));
  assert.ok(tray.includes("ExecutePendingStopAsync"));
  assert.ok(tray.includes("TryDisconnectRemoteSession"));
  assert.ok(tray.includes("ConfirmStopAsync"));
  assert.match(tray, /confirmedValue\.ValueKind == System\.Text\.Json\.JsonValueKind\.True/);
  assert.ok(tray.includes("STOP PENDING"));
  assert.ok(tray.includes("STOP CONFIRMED"));
});

test("Disconnect selector uses only exact row-level Disconnect labels and fails closed on ambiguity", () => {
  const start = capture.indexOf("var disconnectNames = new HashSet<string>");
  const end = capture.indexOf("};", start);
  assert.ok(start >= 0 && end > start);
  const allowed = capture.slice(start, end);
  assert.match(allowed, /"disconnect"/);
  assert.doesNotMatch(allowed, /disconnectallsessions/);
  const stopAttempt = body(
    capture,
    "public static bool TryDisconnectRemoteSession(",
    "public static bool RestoreWindowForSessionEnd(");
  assert.ok(stopAttempt.includes("RestoreWindowForSessionEnd(targetWindow.Handle)"));
  assert.ok(stopAttempt.indexOf("RestoreWindowForSessionEnd(targetWindow.Handle)") <
    stopAttempt.indexOf("var candidates = new List<AutomationElement>()"));
  assert.ok(stopAttempt.includes("windows = FindStarDeskWindows(out _)"));
  assert.ok(!stopAttempt.includes("window.WasMinimized || !window.WasVisible"));

  assert.ok(capture.includes("disconnect-control-ambiguous"));
  assert.ok(capture.includes("candidates.Count != 1"));
  assert.ok(capture.includes("disconnect-button-invoked"));
  assert.ok(capture.includes("HasExternalControlButton"));
  assert.ok(capture.includes("ExternalControlPresent"));
});

test("DB055 retains the Coin meter across UNKNOWN and only confirms termination after Agent STOP", () => {
  assert.ok(migration.includes("continue_until_agent_disconnect_confirmation"));
  assert.ok(migration.includes("recover_missed_coin_stops"));
  assert.ok(migration.includes("androiddb_v0_coin_session_stop_required"));
  assert.ok(migration.includes("DROP TRIGGER IF EXISTS trg_coin_session_stop_after_end"));
  assert.ok(migration.includes("v_exhausted:=v_due>=v_available;"));
});
