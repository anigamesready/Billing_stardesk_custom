import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");
const supervisor = read("win-agent/Agent.Tray/StarDeskHostSupervisor.cs");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const trayProject = read("win-agent/Agent.Tray/Agent.Tray.csproj");
const serviceProject = read("win-agent/Agent.Service/Agent.Service.csproj");
const installer = read("win-agent/installer/AniGamesReady-StarDesk-Agent.iss");

test("Manual sync stays available for paired Agent during standby, ACTIVE, and UNKNOWN", () => {
  assert.ok(tray.includes("syncButton.Enabled = currentStatus.IsPaired && !manualSyncBusy;"));
  assert.ok(tray.includes("private bool manualSyncPending;"));
  assert.ok(tray.includes("manualSyncPending = true;"));
  assert.ok(tray.includes("if (!sessionProbe.RemoteSessionStateKnown ||"));
  assert.ok(tray.includes("sessionProbe.RemoteSessionActive)"));
  assert.ok(tray.includes("Sync manual ditampung"));
  const manualStart = tray.indexOf("private async Task SyncStarDeskAsync()");
  const queuedStart = tray.indexOf("if (!sessionProbe.RemoteSessionStateKnown ||", manualStart);
  const queuedEnd = tray.indexOf("remoteSessionStateKnown = true;\n            remoteSessionActive = false;", queuedStart);
  assert.ok(queuedStart > manualStart && queuedEnd > queuedStart);
  assert.ok(!tray.slice(queuedStart, queuedEnd).includes("MessageBox.Show("));
});

test("Auto-sync refreshes Copy & Share every five minutes, with one-minute retry", () => {
  assert.ok(tray.includes("InviteRefreshInterval = TimeSpan.FromMinutes(5)"));
  assert.ok(tray.includes("InviteRefreshRetryInterval = TimeSpan.FromMinutes(1)"));
  assert.ok(tray.includes("inviteRefreshTimer.Interval = 15_000"));
  assert.ok(tray.includes("refreshInviteLink: true"));
  assert.ok(tray.includes("!capture.CopyPairParsed"));
  assert.ok(tray.includes("Device ID, Verification Code, dan Invite URL"));
});

test("ACTIVE/UNKNOWN handling never runs Copy & Share before a positive IDLE state", () => {
  const probeStart = tray.indexOf("private async Task ProbeStarDeskAsync");
  const activeStart = tray.indexOf("if (observed.RemoteSessionActive)", probeStart);
  const idleStart = tray.indexOf("// The host UI explicitly reports IDLE here.", activeStart);
  assert.ok(probeStart >= 0 && activeStart > probeStart && idleStart > activeStart);
  const beforeIdle = tray.slice(probeStart, idleStart);
  assert.ok(beforeIdle.includes("ReadPartial(allowCopy: false)"));
  assert.ok(!beforeIdle.includes("ReadPartial(forceCopy: true"));
});

test("StarDesk is hidden during remote, restored to front on IDLE, and relaunched after close", () => {
  assert.ok(capture.includes("private const int SwHide = 0"));
  assert.ok(capture.includes("ShowWindowAsync(hwnd, SwHide)"));
  assert.ok(capture.includes("private const int SwRestore = 9"));
  assert.ok(capture.includes("SetForegroundWindow(hwnd)"));
  assert.ok(tray.includes("HideForRemoteSession(observed.WindowHandle)"));
  assert.ok(tray.includes("RestoreWindowForStandby(observed.WindowHandle)"));
  assert.ok(tray.includes("EnsureStarDeskRunningInStandbyAsync"));
  assert.ok(supervisor.includes("TryLaunchIfMissing"));
  assert.ok(supervisor.includes("stardesk-executable.path"));
});

test("Agent Desktop Exit is explicit; window X still hides to tray", () => {
  assert.ok(tray.includes('menu.Items.Add("Keluar Agent Desktop"'));
  assert.ok(tray.includes("private void ExitAgentDesktop()"));
  assert.ok(tray.includes("e.Cancel = true;"));
  assert.ok(tray.includes("HideWindow();"));
  const closingStart = tray.indexOf("private void OnFormClosing");
  const closingEnd = tray.indexOf("private void ShowWindow", closingStart);
  const closing = tray.slice(closingStart, closingEnd);
  assert.ok(!closing.includes("inviteRefreshTimer.Stop()"));
  assert.ok(tray.includes("standbyGuardTimer.Stop()"));
});

test("Agent Service, Tray, and Windows installer all report version 0.2.12", () => {
  assert.ok(worker.includes('private const string Version = "0.2.12";'));
  assert.ok(trayProject.includes("<Version>0.2.12</Version>"));
  assert.ok(serviceProject.includes("<Version>0.2.12</Version>"));
  assert.ok(installer.includes('#define AppVersion "0.2.12"'));
  assert.ok(installer.includes("Ani-Games-Ready-StarDesk-Agent-Setup-0.2.12-win-x64"));
});
