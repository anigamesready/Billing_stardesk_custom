import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8").replace(/\r\n/g, "\n");
const panel = read("win-agent/Agent.Tray/FloatingCoinPanelForm.cs");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const pipe = read("win-agent/Agent.Tray/AgentCapturePipeClient.cs");

function body(source, start, end) {
  const a = source.indexOf(start);
  const b = source.indexOf(end, a);
  assert.ok(a >= 0 && b > a, "method boundaries missing: " + start);
  return source.slice(a, b);
}

test("renter popup has one desired state and is idempotent across refresh cycles", () => {
  assert.ok(panel.includes("private bool sessionDisplayRequested;"));
  assert.ok(panel.includes("private bool standbyCountdownActive;"));
  const show = body(panel, "public void ShowForSession()", "public void UpdateStandbyCountdown");
  assert.ok(show.includes("sessionDisplayRequested = true;"));
  assert.ok(show.includes("EnsureDesiredDisplayVisible();"));
  assert.ok(!show.includes("BringToFront"));
  const guard = body(panel, "public void GuardFullscreen()", "public void ClearSessionData");
  assert.ok(guard.includes("if (hiddenByFullscreen"));
  assert.ok(guard.includes("EnsureDesiredDisplayVisible();"));
  assert.ok(panel.includes("FullscreenExitSamplesRequired = 2;"));
  assert.ok(panel.includes("fullscreenExitSamples = Math.Min("));
  const update = body(panel, "public void UpdateSession(", "private static void SetTextIfChanged");
  assert.ok(!update.includes("hiddenByFullscreen = false"), "5-second panel refresh must not bypass fullscreen restore debounce");
  const ensure = body(panel, "private void EnsureDesiredDisplayVisible()", "public void HideForFullscreen()");
  assert.ok(ensure.includes("if (!Visible)"));
  assert.ok(ensure.includes("if (wasHidden)"));
});

test("fullscreen only hides the popup temporarily and restores renter STOP after fullscreen ends", () => {
  const hide = body(panel, "public void HideForFullscreen()", "public void GuardFullscreen()");
  assert.ok(hide.includes("hiddenByFullscreen = true;"));
  assert.ok(!hide.includes("sessionDisplayRequested = false"));
  const guard = body(panel, "public void GuardFullscreen()", "public void ClearSessionData");
  assert.ok(guard.includes("EnsureDesiredDisplayVisible();"));
  assert.ok(guard.includes("FullscreenWindowDetector.IsForegroundWindowFullscreen()"));
  assert.ok(panel.includes("stopButton.Enabled = !isBusy && sessionDisplayRequested;"));
});

test("standby popup contains a 10-minute display but never exposes renter actions", () => {
  assert.ok(panel.includes("public void UpdateStandbyCountdown(int? secondsRemaining)"));
  assert.ok(panel.includes("AUTO SLEEP DALAM"));
  assert.ok(panel.includes("FormatStandbyCountdown(remainingStandbySeconds)"));
  assert.ok(panel.includes("Tidak ada sesi rental aktif"));
  assert.ok(panel.includes("normalActionLayout.Visible = !compact && !shutdownCountdown && !standbyCountdownActive;"));
  assert.ok(panel.includes("restoreButton.Visible = compact && !shutdownCountdown && !standbyCountdownActive;"));
  const compact = body(panel, "private void LayoutCompactForBounds", "private void ApplyStandbyPresentationTextOnly");
  const standby = compact.slice(compact.indexOf("if (standbyCountdownActive"));
  assert.ok(standby.includes("restoreButton.Visible = false;"));
  assert.ok(standby.includes("compactCancelButton.Visible = false;"));
});

test("Service owns a fixed 10-minute timer and Tray only receives the remaining seconds by local pipe", () => {
  assert.ok(worker.includes("private const int StandbySleepCountdownMinutes = 10;"));
  assert.ok(worker.includes("TimeSpan.FromSeconds(1)"));
  assert.ok(worker.includes("idle_sleep_countdown_active"));
  assert.ok(worker.includes("idle_sleep_countdown_seconds_remaining"));
  assert.ok(pipe.includes("AgentMonitorHeartbeat"));
  assert.ok(pipe.includes("StandbyCountdownSecondsRemaining"));
  const trayHeartbeat = body(tray, "private async Task SendMonitorHeartbeatAsync()", "private async Task ExecutePendingStopAsync");
  assert.ok(trayHeartbeat.includes("monitorState.StandbyCountdownActive"));
  assert.ok(trayHeartbeat.includes("coinPanel.UpdateStandbyCountdown"));
  assert.ok(trayHeartbeat.includes("monitorState.PendingStop"));
  const countdown = body(worker, "private void TryExecuteIdlePowerCountdown", "[DllImport(\"kernel32.dll\", SetLastError = true)]");
  assert.ok(countdown.includes("TimeSpan.FromMinutes(StandbySleepCountdownMinutes)"));
  assert.ok(!countdown.includes("androiddb_v0_agent_ack"));
  assert.ok(countdown.includes("WindowsCommandExecutor.RequestIdleSleep()"));
});

test("automatic ENDED clears all local session presentation only after DB db_clean confirmation", () => {
  const event = body(tray, "private async Task SendSessionEventOnceCoreAsync", "private static string LastAutoMinimizedSessionPath");
  const dbCleanCheck = event.indexOf('cleanValue.ValueKind == System.Text.Json.JsonValueKind.True');
  const cleanup = event.indexOf("ClearLocalSessionPresentation(");
  assert.ok(dbCleanCheck >= 0 && cleanup > dbCleanCheck);
  assert.ok(event.indexOf("throw new InvalidOperationException(\"SESSION_END_NOT_CONFIRMED_") < cleanup);
  assert.ok(event.indexOf("await RestoreStartSessionAfterCleanEndAsync();", cleanup) > cleanup);
  const clear = body(tray, "private void ClearLocalSessionPresentation", "private async Task<bool> TryDisconnectStarDeskHostAsync");
  for (const token of ["previousSessionActive = false","activeAuthorizedSessionId = \"\"","remoteSessionActive = false","panelSessionId = \"\"","panelCoinBalance = null","coinPanel.ClearSessionData","coinPanel.HideForSession","SetPowerSessionObservation(\"IDLE\")"]) {
    assert.ok(clear.includes(token), "shared local cleanup missing: " + token);
  }
  assert.ok(clear.includes("disconnectRecoveryTimer.Stop()"));
});

test("STOP proof remains strict; UNKNOWN is not a session end", () => {
  const disconnect = body(tray, "private async Task<bool> TryDisconnectStarDeskHostAsync", "private async Task RestoreStarDeskStartSessionAsync");
  assert.ok(disconnect.includes("TryDisconnectRemoteSession"));
  assert.ok(disconnect.includes("TimeSpan.FromMilliseconds(1200)"));
  assert.ok(disconnect.includes("IsUiaIdle(first)"));
  assert.ok(disconnect.includes("IsUiaIdle(second)"));
  const idleEvidence = body(tray, "private bool IsIdleSessionConfirmed", "private void ResetIdleSessionConfirmation");
  assert.ok(idleEvidence.includes('"uia" => 2'));
  assert.ok(idleEvidence.includes('"ocr" => 3'));
  assert.ok(idleEvidence.includes("if (!observed.RemoteSessionStateKnown || observed.RemoteSessionActive)"));
});
