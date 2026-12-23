import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const watcher = read("win-agent/Agent.Tray/StarDeskWindowEventWatcher.cs");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");
const supervisor = read("win-agent/Agent.Tray/StarDeskHostSupervisor.cs");
const panel = read("win-agent/Agent.Tray/FloatingCoinPanelForm.cs");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const shared = read("win-agent/Agent.Shared/AgentContracts.cs");

function body(source, start, end) {
  const a = source.indexOf(start);
  const b = source.indexOf(end, a);
  assert.ok(a >= 0 && b > a, "method boundaries missing: " + start);
  return source.slice(a, b);
}

test("WinEvent hooks are scoped to StarDesk.exe PIDs, never the whole desktop", () => {
  const refresh = body(watcher, "public void RefreshProcessHooks()", "private void AddHook(");
  assert.ok(refresh.includes('Process.GetProcessesByName("StarDesk")'));
  assert.ok(refresh.includes("hooksByProcess.ContainsKey(processId)"));
  assert.ok(refresh.includes("UnhookWinEvent(hook)"));
  assert.ok(!refresh.includes("Process.GetProcesses()"));

  const add = body(watcher, "private void AddHook(", "private void OnWinEvent(");
  assert.ok(add.includes("callback, processId, 0, WineventOutOfContext"));
  assert.ok(!add.includes("callback, 0, 0, WineventOutOfContext"));

  const callback = body(watcher, "private void OnWinEvent(", "private static int CountVisibleTopLevelWindows(");
  assert.ok(callback.includes("knownStarDeskProcesses.Contains(processId)"));
  assert.ok(!callback.includes("Process.GetProcessById("));
});

test("StarDesk discovery enumerates only the host process, not all game and launcher processes", () => {
  const discovery = body(capture, "private static List<WindowInfo> FindStarDeskWindows(", "private static bool IsStarDeskMainProcess(");
  assert.ok(discovery.includes('Process.GetProcessesByName("StarDesk")'));
  assert.ok(discovery.includes("EnumWindows("));
  assert.ok(!/Process\\.GetProcesses\\(\\)\\s*;/.test(discovery));
  assert.ok(supervisor.includes("lastRememberedExecutable"));
  const remember = body(supervisor, "public static void RememberRunningExecutable()", "public static bool TryLaunchIfMissing(");
  assert.ok(remember.includes("alreadyStored"));
  assert.ok(remember.includes("lastRememberedExecutable"));
  assert.ok(remember.includes("lastRememberedCheckUtc"));
  assert.ok(remember.includes("TimeSpan.FromMinutes(1)"));
  assert.ok(remember.includes("if (!alreadyStored)"));
});

test("A passive session probe performs one UIA tree walk and does not start OCR", () => {
  assert.ok(tray.includes("ReadPartial(allowCopy: false, allowOcr: false)"));
  const readPartial = body(capture, "public static StarDeskCaptureSnapshot ReadPartial(", "private static List<WindowInfo> FindStarDeskWindows(");
  assert.ok(readPartial.includes("var nodes = CollectAccessibleText(root)"));
  assert.ok(readPartial.includes("HasExternalControlButton(nodes)"));
  assert.ok(!readPartial.includes("HasExternalControlButton(root)"));
  const external = body(capture, "private static bool HasExternalControlButton(", "private static bool IsExternalDisconnectLabel(");
  assert.ok(external.includes("nodes.Any("));
  assert.ok(!external.includes("root.FindAll"));
  const add = body(capture, "private static void AddElementText(", "private static string FindInviteUrl(");
  assert.ok(add.includes("current = element.Current"));
  assert.ok(add.includes("var isButton = current.ControlType == ControlType.Button"));
});

test("Tray work is throttled locally while the existing server pulse remains authoritative", () => {
  assert.ok(tray.includes("refreshTimer.Interval = 5000"));
  assert.ok(tray.includes("monitorHeartbeatTimer.Interval = 1_000"));
  assert.ok(tray.includes("inviteRefreshTimer.Interval = 10_000"));
  assert.ok(tray.includes("standbyGuardTimer.Interval = 15_000"));
  assert.ok(tray.includes("panelRefreshTimer.Interval = 5000"));
  assert.ok(tray.includes("closeButtonGuardTimer.Interval = 15_000"));
  assert.ok(tray.includes("fullscreenGuardTimer.Interval = 500"));
  assert.ok(tray.includes("fullscreenGuardTimer.Tick += (_, _) => coinPanel.GuardFullscreen()"));
  assert.ok(tray.includes("nextSessionProbeUtc = now.AddSeconds(15)"));
  assert.ok(tray.includes("inviteRefreshTimer.Interval = 10_000"));
  assert.ok(tray.includes("InviteRefreshInterval = TimeSpan.FromMinutes(3)"));
  assert.ok(tray.includes("InviteRefreshRetryInterval = TimeSpan.FromMinutes(1)"));
  assert.ok(tray.includes("nextSessionProbeUtc = now.AddSeconds(15)"));
  assert.ok(tray.includes("nextEventDrivenProbeUtc = now.AddSeconds(3)"));
  assert.ok(tray.includes("e?.MainWindowDestroyed != true"));
  assert.ok(tray.includes("starDeskWatcher?.RefreshProcessHooks()"));
  assert.ok(tray.includes("FormClosed += (_, _) =>"));
  assert.ok(tray.includes("starDeskWatcher?.Dispose()"));

  const heartbeat = body(worker, "private async Task HeartbeatAndRunCommandsAsync(", "private async Task ExecuteCommandAsync(");
  assert.ok(heartbeat.includes('"androiddb_v0_agent_pulse"'));
  assert.ok(heartbeat.includes("UpdateCoinMeterCache(pulseMeter, sessionContext)"));
  assert.ok(worker.includes("GetNextHeartbeatDelay"));
  assert.ok(worker.includes("TimeSpan.FromSeconds(15)"));
  assert.ok(worker.includes("TimeSpan.FromMilliseconds(250)"),
    "the existing DB near-zero meter safety cadence must remain intact");
});

test("DB-backed Coin display is short, never counts down locally or settles Coin in Tray", () => {
  assert.ok(panel.includes('ToString("#,##0.##", CultureInfo.GetCultureInfo("id-ID"))'));
  assert.ok(!panel.includes('ToString("#,##0.########"'));
  assert.ok(panel.includes("The DB pulse is authoritative"));
  assert.ok(panel.includes("never settles or"));
  assert.ok(panel.includes("Estimasi • acuan saldo DB terbaru"));
  assert.ok(worker.includes("Authoritative Coin meter"));
  assert.ok(!tray.includes("panelCoinBalance -"));
  assert.ok(!tray.includes("panelCoinBalance -="));
});

test("Floating actions use separate mutually-exclusive layouts; compact shutdown has its own cancel button", () => {
  assert.ok(panel.includes("TableLayoutPanel normalActionLayout"));
  assert.ok(panel.includes("TableLayoutPanel cancelActionLayout"));
  assert.ok(panel.includes("normalActionLayout.Visible = !compact && !shutdownCountdown"));
  assert.ok(panel.includes("cancelActionLayout.Visible = !compact && shutdownCountdown"));
  assert.ok(panel.includes("compactCancelButton.Visible = compact && shutdownCountdown"));
  assert.ok(panel.includes("compactCancelButton.Click += (_, _) => CancelShutdownRequested"));
  assert.ok(panel.includes("normalActionLayout.Controls.Add(stopButton"));
  assert.ok(panel.includes("normalActionLayout.Controls.Add(shutdownButton"));
  assert.ok(panel.includes("cancelActionLayout.Controls.Add(cancelShutdownButton"));
  assert.ok(panel.includes("availableWidth < FullWidth"));
  assert.ok(panel.includes("availableHeight < FullHeight"));
  assert.ok(panel.includes("ApplyModeSize();"));
  const compact = body(panel, "private void LayoutCompactForBounds(", "private void UpdateShutdownCountdown()");
  assert.ok(compact.includes("compactCancelButton.SetBounds"));
  assert.ok(!compact.includes("new Font("), "compact layout must not allocate a new Font on every countdown tick");
  assert.ok(panel.includes("compactSmallFont.Dispose()"));
  assert.ok(panel.includes("SetTextIfChanged(coinLabel, balanceText)"));
  assert.ok(panel.includes("private static void SetTextIfChanged(Control control, string value)"));
});

test("Shutdown, STOP, session guard, 3-minute sync, and local pipe heartbeat remain present", () => {
  assert.ok(tray.includes("StopSessionFromPanelAsync(scheduleShutdown: false)"));
  assert.ok(tray.includes("StopSessionFromPanelAsync(scheduleShutdown: true)"));
  assert.ok(tray.includes("ExecutePendingStopAsync"));
  assert.ok(tray.includes("ConfirmStopAsync"));
  assert.ok(tray.includes("TimeSpan.FromMinutes(3)"));
  assert.ok(tray.includes("TimeSpan.FromMinutes(1)"));
  assert.ok(tray.includes("SendMonitorHeartbeatAsync"));
  assert.ok(tray.includes("TryProbeSessionGuardAsync"));
  assert.ok(tray.includes("IsIdleSessionConfirmed"));
  assert.ok(worker.includes('"androiddb_v0_agent_pulse"'));
  assert.ok(worker.includes('"androiddb_v0_agent_confirm_stop"'));
  assert.ok(shared.includes("GatewayHost"));
});

test("Only the Windows display formatting changes; no DB, RPC, API or Coin settlement source is added", () => {
  assert.ok(!tray.includes("androiddb_v0_agent_pulse"));
  assert.ok(!panel.includes("androiddb_v0_agent_pulse"));
  assert.ok(!panel.includes("UPDATE androiddb_v0."));
  assert.ok(!panel.includes("INSERT INTO androiddb_v0."));
});


test("Coin meter never raises a topmost overlay over a foreground fullscreen game", () => {
  assert.ok(panel.includes("FullscreenWindowDetector.IsForegroundWindowFullscreen()"));
  assert.ok(panel.includes("HideForFullscreen();"));
  assert.ok(panel.includes("public void GuardFullscreen()"));
  assert.ok(panel.includes("if (IsDisposed)"));
  const fullscreenGuard = body(panel, "public void GuardFullscreen()", "public void ClearSessionData");
  assert.ok(fullscreenGuard.includes("FullscreenWindowDetector.IsForegroundWindowFullscreen()"));
  assert.ok(fullscreenGuard.includes("HideForFullscreen();"));
  assert.ok(fullscreenGuard.includes("EnsureDesiredDisplayVisible();"), "the panel must restore after fullscreen ends");
  assert.ok(panel.includes("hiddenByFullscreen = true;"), "fullscreen hide must retain desired popup state");
  assert.ok(!panel.includes("BringToFront()"));
  assert.ok(panel.includes("if (wasHidden)"), "refresh must not relayout the visible popup on every heartbeat");
  assert.ok(!panel.includes("const int WsExTopMost"));
  const show = body(panel, "public void ShowForSession()", "public void HideForSession(string statusMessage");
  assert.ok(show.includes("FullscreenWindowDetector.IsForegroundWindowFullscreen()"));
  assert.ok(!show.includes("BringToFront()"));
  const detector = read("win-agent/Agent.Tray/FullscreenWindowDetector.cs");
  assert.ok(detector.includes("GetForegroundWindow()"));
  assert.ok(detector.includes("MonitorFromWindow"));
  assert.ok(detector.includes("GetMonitorInfo"));
  assert.ok(detector.includes("window.Right >= info.Monitor.Right - 2"));
});

test("Fullscreen guard performs only lightweight Win32 checks and passive UIA fallback is less frequent", () => {
  assert.ok(tray.includes("fullscreenGuardTimer.Interval = 500"));
  assert.ok(tray.includes("coinPanel.GuardFullscreen()"));
  assert.ok(tray.includes("standbyGuardTimer.Interval = 15_000"));
  assert.ok(tray.includes("nextSessionProbeUtc = now.AddSeconds(15)"));
  const tick = body(tray, "private async Task MaintainStarDeskWindowAsync()", "private void ScheduleAutoSyncRetry()");
  assert.ok(tick.includes("ProbeStarDeskAsync(null, CancellationToken.None)"));
  assert.ok(!tick.includes("allowOcr: true"));
});
