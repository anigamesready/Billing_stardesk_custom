import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");
const closeGuard = read("win-agent/Agent.Tray/StarDeskCloseButtonGuard.cs");
const panel = read("win-agent/Agent.Tray/FloatingCoinPanelForm.cs");
const pipeClient = read("win-agent/Agent.Tray/AgentCapturePipeClient.cs");
const serviceProject = read("win-agent/Agent.Service/Agent.Service.csproj");
const trayProject = read("win-agent/Agent.Tray/Agent.Tray.csproj");
const installer = read("win-agent/installer/AniGamesReady-StarDesk-Agent.iss");
const workflow = read(".github/workflows/build-windows-agent-desktop.yml");

function body(source, start, end) {
  const a = source.indexOf(start);
  const b = source.indexOf(end, a);
  assert.ok(a >= 0 && b > a, "method boundaries missing: " + start);
  return source.slice(a, b);
}

test("0.3.11 shows the renter panel only after positive DB authorization", () => {
  const probe = body(tray, "private async Task ProbeStarDeskAsync(", "private async Task SendSessionEventOnceAsync");
  assert.ok(probe.includes("TryProbeSessionGuardAsync"));
  assert.ok(probe.includes('authorizedValue.ValueKind == System.Text.Json.JsonValueKind.True'));
  assert.ok(probe.includes("Guid.TryParse(sessionIdText"));
  assert.ok(probe.includes("ApplyVerifiedSessionUiAsync"));

  const apply = body(tray, "private async Task ApplyVerifiedSessionUiAsync(", "private async Task<bool> EnsureIdleSessionContextAsync");
  assert.ok(apply.includes("coinPanel.ShowForSession()"));
  assert.ok(apply.includes("lastAutoMinimizedSessionId"));
  assert.ok(apply.includes("SaveLastAutoMinimizedSessionId"));
  assert.ok(apply.includes("MinimizeForRemoteSession"));
  assert.ok(apply.includes("HideWindow()"));
  assert.ok(apply.includes("alreadyMinimizedForThisSession"));
  assert.ok(!apply.includes("while ("));
});

test("Taskbar-minimized StarDesk is respected; tray-hidden StarDesk can be restored without ending its session", () => {
  const probe = body(tray, "private async Task ProbeStarDeskAsync(", "private async Task SendSessionEventOnceAsync");
  const activeStart = probe.indexOf("if (observed.RemoteSessionActive)");
  const idleStart = probe.indexOf("// StarDesk now reports a validated IDLE state.", activeStart);
  assert.ok(activeStart >= 0 && idleStart > activeStart);
  const active = probe.slice(activeStart, idleStart);
  assert.ok(active.includes("observed.WindowHiddenOrMinimized"));
  assert.ok(active.includes("!observed.WindowMinimized"));
  assert.ok(active.includes("RestoreWindowForStandby"));
  assert.ok(active.includes("remoteSessionActive = true"));
  assert.ok(!active.includes('SendSessionEventOnceAsync("ended"'));
});

test("Startup and session-end navigation verify the exact Remote Support > Start Session page", () => {
  assert.ok(capture.includes("TryNavigateStartSession"));
  assert.ok(capture.includes("IsStartSessionPage"));
  assert.ok(capture.includes("Partner's Device ID"));
  assert.ok(capture.includes("StartSessionPageVerified"));
  const restoreWindow = body(capture, "public static bool RestoreWindowForStandby(", "public static bool MinimizeForRemoteSession(");
  assert.ok(restoreWindow.includes("SetWindowPos(hwnd, HwndTop"));
  assert.ok(capture.includes("HwndTop = new(-1)"),
    "StarDesk must be restored as HWND_TOPMOST before the targeted Disconnect action");
  const restore = body(tray, "private async Task RestoreStarDeskStartSessionAsync()", "private bool ScheduleWindowsShutdown");
  assert.ok(restore.includes("ensureRemoteSupportPage: true"));
  assert.ok(restore.includes("snapshot.StartSessionPageVerified"));
});

test("StarDesk close guard only intercepts a UIA-identified X click on the foreground StarDesk process", () => {
  assert.ok(capture.includes("TryGetCloseButtonBounds"));
  assert.ok(capture.includes('"close", "closewindow", "closeapplication", "tutup"'));
  assert.ok(closeGuard.includes("SetWindowsHookEx(WhMouseLl"));
  assert.ok(closeGuard.includes("bounds.Contains(point)"));
  assert.ok(closeGuard.includes("IsStarDeskForeground(target)"));
  assert.ok(closeGuard.includes("IsPointStillInWindowCloseArea(target, point)"));
  assert.ok(closeGuard.includes("ShowWindowAsync(target, SwMinimize)"));
  assert.ok(closeGuard.includes("CallNextHookEx"));
  const pairedRelease = body(closeGuard, "if (messageId == WmLButtonUp", "if (messageId == WmLButtonDown)");
  assert.ok(pairedRelease.includes("upBounds.Contains(upPoint)"));
  assert.ok(pairedRelease.includes("IsWindow(upTarget)"));
  assert.ok(!pairedRelease.includes("IsStarDeskForeground(upTarget)"),
    "the paired release must still be swallowed after StarDesk is minimized");
});

test("Coin meter display is cached from the existing 15-second DB pulse and bound to the same session id", () => {
  const pulse = body(worker, "private async Task HeartbeatAndRunCommandsAsync(", "private async Task ExecuteCommandAsync");
  assert.ok(pulse.includes('api.RpcAsync("androiddb_v0_agent_pulse"'));
  assert.ok(pulse.includes('result.TryGetProperty("session_meter"'));
  assert.ok(pulse.includes("UpdateCoinMeterCache(pulseMeter, sessionContext)"));

  const meter = body(worker, "private void UpdateCoinMeterCache(", "private TimeSpan GetNextHeartbeatDelay");
  assert.ok(meter.includes('ReadString(sessionContext, "active_coin_session_id")'));
  assert.ok(meter.includes('ReadString(meter, "session_id")'));
  assert.ok(meter.includes('ReadString(meter, "balance")') === false);
  assert.ok(meter.includes("activeGuid != meterGuid"));
  assert.ok(meter.includes('TryGetProperty("balance"'));
  assert.ok(meter.includes("cachedCoinBalance = Math.Max(0m, balance)"));

  const localPipe = body(worker, 'else if (action == "session_context_probe")', 'else if (action == "session_guard_probe")');
  assert.ok(localPipe.includes("coin_balance = coinBalance"));
  assert.ok(localPipe.includes("coin_meter_session_id = coinMeterSessionId"));
  assert.ok(localPipe.includes("user_id = (string?)null"));
  assert.ok(pipeClient.includes("ProbeSessionContextAsync"));
});

test("Panel STOP requires positive host IDLE evidence and DB cleanup confirmation", () => {
  const stop = body(tray, "private async Task<bool> StopSessionFromPanelAsync", "private async Task<bool> TryDisconnectStarDeskHostAsync");
  assert.ok(stop.includes("cache_fresh"));
  assert.ok(stop.includes("TryDisconnectStarDeskHostAsync"));
  assert.ok(stop.includes('SendSessionEventResultAsync("ended")'));
  assert.ok(stop.includes("db_clean"));
  assert.ok(stop.includes("STOP belum dikonfirmasi"));
  assert.ok(stop.indexOf("db_clean") < stop.indexOf("ScheduleWindowsShutdown"));

  const disconnect = body(tray, "private async Task<bool> TryDisconnectStarDeskHostAsync", "private async Task RestoreStarDeskStartSessionAsync");
  assert.ok(disconnect.includes("TryDisconnectRemoteSession"));
  assert.ok(disconnect.includes("allowOcr: false"));
  assert.ok(disconnect.includes("TimeSpan.FromMilliseconds(1200)"));
  assert.ok(disconnect.includes("StarDeskHostSupervisor.IsRunning()"));

  // The alternate durable STOP path shares the same targeted UIA routine.
  // Its main StarDesk window must become HWND_TOPMOST even when already visible.
  const disconnectUi = body(capture, "public static bool TryDisconnectRemoteSession(", "public static bool RestoreWindowForSessionEnd(");
  assert.ok(disconnectUi.includes("window.IsMainWindow || window.WasMinimized || !window.WasVisible"));
  assert.ok(disconnectUi.includes("RestoreWindowForSessionEnd(window.Handle)"));
  const topmost = body(capture, "public static bool EnsureStandbyTopmostNoActivate(", "public static bool RestoreWindowForSessionEnd(");
  assert.ok(topmost.includes("HwndTop"));
  assert.ok(topmost.includes("SwpNoActivate"));
});

test("Durable STOP confirmation refreshes the DB context and clears local meter only when DB is clean", () => {
  const confirm = body(worker, 'else if (action == "confirm_stop")', "STAR_DESK_PIPE_ACTION_NOT_ALLOWED");
  assert.ok(confirm.includes("androiddb_v0_agent_confirm_stop"));
  assert.ok(confirm.includes("androiddb_v0_agent_session_context"));
  assert.ok(confirm.includes("var dbClean ="));
  assert.ok(confirm.includes("cachedActiveCoinSessionId = null"));
  assert.ok(confirm.includes("db_clean = dbClean"));
});

test("Shutdown starts only after clean STOP and can be cancelled during its 10-second countdown", () => {
  const stop = body(tray, "private async Task<bool> StopSessionFromPanelAsync", "private async Task<bool> TryDisconnectStarDeskHostAsync");
  assert.ok(stop.includes("if (!ScheduleWindowsShutdown())"));
  assert.ok(stop.includes("BeginShutdownCountdown(10)"));

  const command = body(tray, "private static bool RunShutdownCommand(", "private bool ScheduleWindowsShutdown()");
  assert.ok(command.includes("WaitForExit(4000)"));
  assert.ok(command.includes("process.ExitCode == 0"));

  const schedule = body(tray, "private bool ScheduleWindowsShutdown()", "private void CancelScheduledShutdown()");
  assert.ok(schedule.includes('const string arguments = "/s /t 10'));
  assert.ok(schedule.includes("RunShutdownCommand(arguments)"));

  const cancel = body(tray, "private void CancelScheduledShutdown()", "private async Task ApplyVerifiedSessionUiAsync");
  assert.ok(cancel.includes('RunShutdownCommand("/a")'));
  assert.ok(cancel.includes("Pembatalan belum dikonfirmasi Windows"));
  assert.ok(!cancel.includes('CancelShutdownCountdownDisplay("Tidak dapat membatalkan'));

  assert.ok(panel.includes("BATALKAN SHUTDOWN"));
  assert.ok(panel.includes("remainingShutdownSeconds = Math.Clamp(seconds, 1, 60)"));
  assert.ok(panel.includes("countdownTimer.Start()"));
  assert.ok(panel.includes("PC akan mati dalam"));
  assert.ok(panel.includes('ToString("#,##0.##", CultureInfo.GetCultureInfo("id-ID"))'),
    "the Coin meter displays a short two-decimal estimate; DB remains authoritative");
});

test("Floating panel remains inside working area, persists layout and supports compact/restore drag", () => {
  assert.ok(panel.includes("Screen.FromRectangle(Bounds)"));
  assert.ok(panel.includes("ClampToWorkArea()"));
  assert.ok(panel.includes("Screen.AllScreens"));
  assert.ok(panel.includes("PanelLayout"));
  assert.ok(panel.includes("SetCompact(true)"));
  assert.ok(panel.includes("SetCompact(false)"));
  assert.ok(panel.includes("compactCoinLabel.MouseDown += BeginDrag"));
  assert.ok(panel.includes("MinimumSize = Size.Empty"));
  assert.ok(panel.includes("availableWidth < FullWidth"));
  assert.ok(panel.includes("availableHeight < FullHeight"));
  assert.ok(panel.includes("LayoutCompactForBounds(Width, Height)"));
  assert.ok(panel.includes("restoreButton.Visible = compact && !shutdownCountdown"));
  assert.ok(panel.includes("cancelActionLayout.Visible = !compact && shutdownCountdown"));
  assert.ok(panel.includes("compactCancelButton.Visible = compact && shutdownCountdown"));

  const clamp = body(panel, "private void ClampToWorkArea()", "private void LoadLayout()");
  assert.ok(clamp.includes("compact = true;"));
  assert.ok(clamp.includes("ApplyModeSize();"),
    "resizing into compact mode must also hide full-mode controls and switch labels");
  assert.ok(clamp.indexOf("compact = true;") < clamp.indexOf("ApplyModeSize();"));
});

test("Service and Tray versions match the 0.3.11 installer and build workflow", () => {
  assert.ok(worker.includes('private const string Version = "0.3.11";'));
  assert.ok(serviceProject.includes("<Version>0.3.11</Version>"));
  assert.ok(trayProject.includes("<Version>0.3.11</Version>"));
  assert.ok(installer.includes('#define AppVersion "0.3.11"'));
  assert.ok(workflow.includes("Agent Desktop 0.3.11"));
  assert.ok(workflow.includes("Ani-Games-Ready-StarDesk-Agent-Setup-0.3.11-win-x64.exe"));
  assert.ok(workflow.includes("tests/agent-floating-session-panel-062-contract.test.mjs"));
});

test("The 0.3.11 Windows Agent keeps Coin settlement DB-owned and does not write rental tables directly", () => {
  assert.ok(worker.includes('"androiddb_v0_agent_pulse"'));
  assert.ok(worker.includes('"androiddb_v0_agent_session_context"'));
  assert.ok(!worker.includes("UPDATE androiddb_v0."));
  assert.ok(!worker.includes("DELETE FROM androiddb_v0."));
});
