import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8").replace(/\r\n/g, "\n");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const panel = read("win-agent/Agent.Tray/FloatingCoinPanelForm.cs");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const shared = read("win-agent/Agent.Shared/AgentContracts.cs");
const serviceProject = read("win-agent/Agent.Service/Agent.Service.csproj");
const trayProject = read("win-agent/Agent.Tray/Agent.Tray.csproj");
const installer = read("win-agent/installer/AniGamesReady-StarDesk-Agent.iss");
const workflow = read(".github/workflows/build-windows-agent-desktop.yml");

test("Agent Service owns the countdown and publishes a fresh local status snapshot for Tray", () => {
  assert.ok(worker.includes("private void PublishIdlePowerCountdownStatus"));
  assert.ok(worker.includes("PublishIdlePowerCountdownStatus(true, remainingSeconds, \"CONFIRMED_IDLE_COUNTDOWN\")"));
  assert.ok(worker.includes("TryExecuteIdlePowerCountdown(stoppingToken)"));
  assert.ok(worker.includes("TimeSpan.FromSeconds(1)"));
  assert.ok(shared.includes("AutoSleepCountdownActive"));
  assert.ok(shared.includes("AutoSleepCountdownSecondsRemaining"));
  assert.ok(shared.includes("AutoSleepCountdownUpdatedUtc"));
  assert.ok(tray.includes("AutoSleepCountdownUpdatedUtc"));
  assert.ok(tray.includes("TimeSpan.FromSeconds(4)"));
  assert.ok(tray.includes("coinPanel.ShowStandbyCountdown(snapshot.AutoSleepCountdownSecondsRemaining)"));
  assert.ok(!tray.includes("androiddb_v0_agent_power_context"));
});

test("Standby countdown only appears from the Service's fresh affirmative snapshot", () => {
  const methodStart = tray.indexOf("private void RefreshStandbyCountdownOverlay()");
  const methodEnd = tray.indexOf("private async Task RefreshFloatingPanelAsync()", methodStart);
  assert.ok(methodStart >= 0 && methodEnd > methodStart);
  const method = tray.slice(methodStart, methodEnd);
  assert.ok(method.includes("snapshot.AutoSleepCountdownActive"));
  assert.ok(method.includes("fresh"));
  assert.ok(method.includes("coinPanel.HideStandbyCountdown()"));
  assert.ok(panel.includes("public void ShowStandbyCountdown(int secondsRemaining)"));
  assert.ok(panel.includes("Aktivitas atau sesi baru akan membatalkan countdown."));
});

test("Rental popup remains requested until DB is clean and StarDesk IDLE is positively observed", () => {
  assert.ok(panel.includes("public bool IsSessionDisplayRequested => sessionDisplayRequested;"));
  assert.ok(panel.includes("sessionDisplayRequested = true;"));
  assert.ok(panel.includes("FullscreenHideDelayMilliseconds = 1200"));
  assert.ok(panel.includes("FullscreenRestoreDelayMilliseconds = 900"));
  assert.ok(panel.includes("ShowOverlayNow();"));
  assert.ok(tray.includes("A missing DB pointer alone is not permission to hide the renter's panel."));
  const refreshStart = tray.indexOf("private async Task RefreshFloatingPanelAsync()");
  const refreshEnd = tray.indexOf("private async Task<bool> StopSessionFromPanelAsync", refreshStart);
  const refresh = tray.slice(refreshStart, refreshEnd);
  assert.ok(refresh.includes("IsCleanDatabaseSessionContext(context)"));
  assert.ok(refresh.includes('string.Equals(latestPowerSessionState, "IDLE"'));
  assert.ok(refresh.includes("coinPanel.IsSessionDisplayRequested"));
});

test("Manual Sync does not send END from a single IDLE sample or from already-clean standby", () => {
  const start = tray.indexOf("private async Task SyncStarDeskAsync()");
  const end = tray.indexOf("private void ExitAgentDesktop()", start);
  assert.ok(start >= 0 && end > start);
  const method = tray.slice(start, end);
  const context = method.indexOf("ProbeSessionContextAsync()");
  const localActive = method.indexOf("var localSessionWasActive");
  const idleProof = method.indexOf("IsIdleSessionConfirmed(sessionProbe)");
  const endEvent = method.indexOf('SendSessionEventOnceAsync("ended"');
  assert.ok(context >= 0 && localActive > context);
  assert.ok(idleProof > localActive && endEvent > idleProof);
  assert.ok(method.includes("ExecutePendingStopAsync("));
  assert.ok(method.includes("IsCleanDatabaseSessionContext(sessionContext)"));
  assert.ok(method.includes("Do not send an END event"));
});

test("END cleanup is centralized only after DB confirms db_clean", () => {
  const start = tray.indexOf("private async Task SendSessionEventOnceCoreAsync");
  const end = tray.indexOf("private static string LastAutoMinimizedSessionPath", start);
  assert.ok(start >= 0 && end > start);
  const method = tray.slice(start, end);
  const dbClean = method.indexOf("if (!dbClean)");
  const cleanup = method.indexOf("ClearLocalSessionPresentation(", dbClean);
  assert.ok(dbClean >= 0 && cleanup > dbClean);
  assert.ok(method.includes("hidePanel: true"));
  assert.ok(method.includes("pendingSyncAfterIdle = true"));
});

test("Existing Agent features and all Windows package versions remain present at 0.3.18", () => {
  for (const symbol of [
    "StopSessionFromPanelAsync",
    "ExecutePendingStopCoreAsync",
    "SyncStarDeskAsync",
    "PairWolRelayAsync",
    "ResetRevokedIdentityAsync",
    "FloatingCoinPanelForm",
    "FullscreenWindowDetector",
    "SendSessionEventOnceAsync"
  ]) assert.ok(tray.includes(symbol), symbol);
  assert.ok(worker.includes('private const string Version = "0.3.18";'));
  assert.ok(shared.includes('AgentVersion { get; set; } = "0.3.18";'));
  assert.ok(serviceProject.includes("<Version>0.3.18</Version>"));
  assert.ok(trayProject.includes("<Version>0.3.18</Version>"));
  assert.ok(installer.includes('#define AppVersion "0.3.18"'));
  assert.ok(workflow.includes("Agent Desktop 0.3.18"));
});
