import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const panel = read("win-agent/Agent.Tray/FloatingCoinPanelForm.cs");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");
const shared = read("win-agent/Agent.Shared/AgentContracts.cs");
const serviceProject = read("win-agent/Agent.Service/Agent.Service.csproj");
const trayProject = read("win-agent/Agent.Tray/Agent.Tray.csproj");
const installer = read("win-agent/installer/AniGamesReady-StarDesk-Agent.iss");
const workflow = read(".github/workflows/build-windows-agent-desktop.yml");
const migration = read("backend/android-db/migrations/057_agent_stop_session_reconciliation.sql");
const dbSmoke = read("tests/stardesk-session-safety-055-postgres-smoke.sql");

function body(source, start, end) {
  const a = source.indexOf(start);
  const b = source.indexOf(end, a);
  assert.ok(a >= 0 && b > a, "method boundaries missing: " + start);
  return source.slice(a, b);
}

test("Manual popup STOP and SHUTDOWN cannot pass unless the target rental is ended and DB context is clean", () => {
  const stop = body(
    tray,
    "private async Task<bool> StopSessionFromPanelAsync(bool scheduleShutdown)",
    "private async Task<bool> TryDisconnectStarDeskHostAsync()");
  assert.ok(stop.includes("TryDisconnectStarDeskHostAsync()"));
  assert.ok(stop.includes('SendSessionEventResultAsync("ended")'));
  assert.ok(stop.includes("endResult.TryGetProperty(\"db_clean\""));
  assert.ok(stop.includes('endResult.TryGetProperty("db_clean"'));
  assert.ok(stop.includes("pendingStopConfirmed"));
  assert.ok(!stop.includes("postEndContext"), "a confirmed db_clean result is authoritative; no duplicate probe");
  assert.ok(!stop.includes("postStopContext"), "a confirmed STOP ACK is authoritative; no duplicate probe");
  assert.ok(stop.indexOf('endResult.TryGetProperty("db_clean"') <
    stop.indexOf("ScheduleWindowsShutdown()"));
  assert.ok(stop.includes("BeginShutdownCountdown(10)"));

  const helper = body(
    tray,
    "private static bool IsCleanDatabaseSessionContext(",
    "private void ClearLocalSessionPresentation(");
  assert.ok(helper.includes("cache_fresh"));
  assert.ok(helper.includes("active_coin_session_id"));
  assert.ok(helper.includes("stop_session_required"));
  assert.ok(helper.includes('host_state"), "idle"'));
});

test("ENDED succeeds only when the live DB context is clean, including an already-ended duplicate", () => {
  assert.ok(worker.includes('string.Equals(sessionStatus, "ended", StringComparison.OrdinalIgnoreCase)'));
  assert.ok(worker.includes('string.Equals(terminationStatus, "confirmed", StringComparison.OrdinalIgnoreCase)'));
  const action = body(
    worker,
    'else if (action == "session_event")',
    'else if (action == "confirm_stop")');
  assert.ok(action.includes("var terminationConfirmed ="));
  assert.ok(action.includes('var dbClean = eventType == "ended" && cleanDatabaseContext;'));
  assert.ok(action.includes("active_coin_session_id"));
  assert.ok(action.includes("stop_session_required"));
  assert.ok(action.includes('StringComparison.OrdinalIgnoreCase'));
  assert.ok(!action.includes('|| AgentApiClient.ReadBoolean(result, "ignored")'));
});

test("App exit, Coin exhaustion and manual STOP converge without dropping concurrent triggers", () => {
  assert.ok(tray.includes("private readonly SemaphoreSlim sessionTerminationGate = new(1, 1);"));
  assert.ok(tray.includes("monitorHeartbeatTimer.Interval = 1_000"));
  assert.ok(tray.includes("does not add repeated Cloudflare requests"));

  const pendingWrapper = body(
    tray,
    "private async Task ExecutePendingStopAsync(AgentStopCommand command)",
    "private async Task<bool> ExecutePendingStopCoreAsync(AgentStopCommand command)");
  assert.ok(pendingWrapper.includes("await sessionTerminationGate.WaitAsync()"));
  assert.ok(pendingWrapper.includes("await ExecutePendingStopCoreAsync(command)"));
  assert.ok(!pendingWrapper.includes("if (pendingStopBusy"));

  const pendingCore = body(
    tray,
    "private async Task<bool> ExecutePendingStopCoreAsync(AgentStopCommand command)",
    "private void OnStarDeskWindowChanged");
  assert.ok(pendingCore.includes("STOP duplikat diabaikan"));
  assert.ok(pendingCore.includes("if (!contextFresh)"));
  assert.ok(pendingCore.includes("stop_command_id"));

  const manualStop = body(
    tray,
    "private async Task<bool> StopSessionFromPanelAsync(bool scheduleShutdown)",
    "private static bool IsCleanDatabaseSessionContext");
  assert.ok(manualStop.includes("await sessionTerminationGate.WaitAsync()"));
  assert.ok(manualStop.includes("ExecutePendingStopCoreAsync("));
  assert.ok(manualStop.includes("sessionTerminationGate.Release()"));
  assert.ok(manualStop.includes("alreadyCleanByOtherTrigger"));
  assert.ok(manualStop.includes("STOP idempoten"));
  assert.ok(!manualStop.includes("if (panelStopBusy)"));

  const autoEnd = body(
    tray,
    "private async Task SendSessionEventOnceAsync(string eventType, CancellationToken cancellationToken)",
    "private static string LastAutoMinimizedSessionPath");
  assert.ok(autoEnd.includes("await sessionTerminationGate.WaitAsync(cancellationToken)"));
  assert.ok(autoEnd.includes("if (now < nextSessionEventRetryUtc)"));

  const processExit = body(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task SendSessionEventOnceAsync(");
  assert.ok(processExit.includes("windowEvent?.MainWindowDestroyed == true"));
  assert.ok(processExit.includes("!hostProcessStillRunning"));
  assert.ok(processExit.includes('SendSessionEventOnceAsync("ended"'));

  const heartbeat = body(
    worker,
    "private async Task HeartbeatAndRunCommandsAsync(",
    "private async Task ExecuteCommandAsync(");
  assert.ok(heartbeat.includes("coin_exhausted"));
  assert.ok(heartbeat.includes("Coin habis. DB membuat STOP durable"));
  const monitor = body(
    tray,
    "private async Task SendMonitorHeartbeatAsync()",
    "private async Task ExecutePendingStopAsync(");
  assert.ok(monitor.includes("var pendingStop = monitorState.PendingStop;"));
  assert.ok(monitor.includes("ExecutePendingStopAsync(pendingStop)"));

  const confirmStart = worker.indexOf('else if (action == "confirm_stop")');
  assert.ok(confirmStart >= 0);
  const confirm = worker.slice(confirmStart, confirmStart + 5000);
  assert.ok(confirm.includes("androiddb_v0_agent_session_context"));
  assert.ok(confirm.includes("confirmed = stopConfirmed || dbClean"));
  assert.ok(confirm.includes("db_clean = dbClean"));
});

test("Confirmed STOP clears old Coin/user display and new rental starts with a clean panel", () => {
  const clear = body(panel, "public void ClearSessionData(", "public void UpdateSession(");
  for (const text of [
    "Menunggu data Coin",
    "Menunggu Coin",
    "User ID: belum tersedia dari data sesi Agent",
    "Menunggu pulse database."
  ]) assert.ok(clear.includes(text));

  const hide = body(panel, "public void HideForSession(", "public void UpdateSession(");
  assert.ok(hide.includes("ClearSessionData(statusMessage)"));

  const refresh = body(tray, "private async Task RefreshFloatingPanelAsync()", "private async Task<bool> StopSessionFromPanelAsync(");
  assert.ok(refresh.includes("coinPanel.ClearSessionData(\"Sesi rental baru terdeteksi"));
  assert.ok(refresh.includes("panelSessionId = sessionIdText"));
  assert.ok(refresh.includes("panelCoinBalance = null"));
  assert.ok(refresh.includes("panelCoinBalanceUpdatedUtc = null"));

  const clearState = body(tray, "private void ClearLocalSessionPresentation(", "private async Task<bool> TryDisconnectStarDeskHostAsync()");
  for (const token of [
    'activeAuthorizedSessionId = "";',
    'panelSessionId = "";',
    'panelCoinBalance = null;',
    'panelCoinBalanceUpdatedUtc = null;',
    "coinPanel.ClearSessionData(statusMessage)"
  ]) assert.ok(clearState.includes(token));
});

test("Durable STOP requires DB-clean acknowledgement before clearing popup or restoring standby", () => {
  const stop = body(
    tray,
    "private async Task ExecutePendingStopAsync(AgentStopCommand command)",
    "private void OnStarDeskWindowChanged");
  assert.ok(stop.includes('confirmedValue.ValueKind == System.Text.Json.JsonValueKind.True'));
  assert.ok(stop.includes('cleanValue.ValueKind == System.Text.Json.JsonValueKind.True'));
  assert.ok(stop.includes("if (!confirmed || !dbClean)"));
  assert.ok(stop.includes("ClearLocalSessionPresentation("));
  assert.ok(stop.includes("RestoreStartSessionAfterCleanEndAsync()"));
});

test("Idle Force Top Always is restored without stealing focus and is suspended during fullscreen/rental", () => {
  const idleGuard = body(
    tray,
    "private async Task EnforceIdleStarDeskTopmostAsync()",
    "private void ScheduleAutoSyncRetry()");
  assert.ok(idleGuard.includes("FullscreenWindowDetector.IsForegroundWindowFullscreen()"));
  assert.ok(idleGuard.includes("!remoteSessionStateKnown || remoteSessionActive || previousSessionActive == true"));
  assert.ok(idleGuard.includes("IsCleanDatabaseSessionContext(context)"));
  assert.ok(idleGuard.includes("StarDeskUiCapture.EnsureStandbyTopmostNoActivate(hwnd)"));
  assert.ok(idleGuard.includes("!StarDeskHostSupervisor.IsRunning()"));

  const topmost = body(
    capture,
    "public static bool EnsureStandbyTopmostNoActivate(",
    "public static bool MinimizeForRemoteSession(");
  assert.ok(topmost.includes("SwShowNoActivate"));
  assert.ok(topmost.includes("SwpNoActivate"));
  assert.ok(topmost.includes("SetWindowPos(hwnd, HwndTop"));
  assert.ok(!topmost.includes("SetForegroundWindow"));
  assert.ok(!topmost.includes("BringWindowToTop"));

  const watchdog = body(
    tray,
    "private async Task MaintainStarDeskWindowAsync()",
    "private void ScheduleAutoSyncRetry()");
  assert.ok(watchdog.includes("await EnforceIdleStarDeskTopmostAsync()"));
  assert.ok(watchdog.includes("nextSessionProbeUtc = now.AddSeconds(15)"));
});

test("Auto-minimize remains once per newly DB-authorized session GUID", () => {
  const minimize = body(
    tray,
    "private async Task ApplyVerifiedSessionUiAsync(",
    "private async Task<bool> EnsureIdleSessionContextAsync(");
  assert.ok(minimize.includes("lastAutoMinimizedSessionId"));
  assert.ok(minimize.includes("SaveLastAutoMinimizedSessionId(normalizedSessionId)"));
  assert.ok(minimize.includes("MinimizeForRemoteSession(starDeskWindow)"));
  assert.ok(minimize.includes("if (!alreadyMinimizedForThisSession)"));
  assert.ok(minimize.includes("StringComparison.OrdinalIgnoreCase"));
});

test("DB057 repairs NULL/stale Agent session pointers from the connected rental row", () => {
  const context = body(
    migration,
    "CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_session_context(",
    "-- STOP057_END_EVENT_RECOVERS_CONNECTED_RENTAL");
  assert.ok(migration.includes("STOP057_CONTEXT_RECOVER_CONNECTED_ROW"));
  assert.ok(context.includes("status='connected'"));
  assert.ok(context.includes("SET active_coin_session_id=s.id"));
  assert.ok(context.includes("active_coin_session_id=NULL"));
  assert.ok(context.includes("stardesk_session_state='idle'"));
  assert.ok(context.includes("v_active_session_id"));

  const event = body(
    migration,
    "CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_stardesk_session_event(",
    "REVOKE ALL ON FUNCTION api.androiddb_v0_agent_session_context");
  assert.ok(migration.includes("STOP057_END_EVENT_RECOVERS_CONNECTED_RENTAL"));
  assert.ok(event.includes("status='connected'"));
  assert.ok(event.includes("api.androiddb_v0_agent_stardesk_session_event_v2"));
  assert.ok(!migration.includes("UPDATE private.stardesk_custom_install_meta"));

  assert.ok(dbSmoke.includes("Apply DB057 stale connected-session pointer reconciliation"));
  assert.ok(dbSmoke.includes("SESSION057_NULL_POINTER_DID_NOT_RECOVER_CONNECTED_RENTAL"));
  assert.ok(dbSmoke.includes("SESSION057_ENDED_EVENT_DID_NOT_CLOSE_CONNECTED_RENTAL"));
});

test("Agent Desktop 0.3.18 version chain is consistent", () => {
  assert.ok(worker.includes('private const string Version = "0.3.18";'));
  assert.ok(shared.includes('AgentVersion { get; set; } = "0.3.18";'));
  assert.ok(serviceProject.includes("<Version>0.3.18</Version>"));
  assert.ok(trayProject.includes("<Version>0.3.18</Version>"));
  assert.ok(installer.includes('#define AppVersion "0.3.18"'));
  assert.ok(workflow.includes("Agent Desktop 0.3.18"));
  assert.ok(workflow.includes("Ani-Games-Ready-StarDesk-Agent-Setup-0.3.18-win-x64.exe"));
});
