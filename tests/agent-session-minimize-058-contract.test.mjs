import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");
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

test("0.3.6 minimizes only after positive DB authorization and a valid session id", () => {
  const probe = body(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task SendSessionEventOnceAsync");
  assert.ok(probe.includes("TryProbeSessionGuardAsync"));
  assert.ok(probe.includes('authorizedValue.ValueKind == System.Text.Json.JsonValueKind.True'));
  assert.ok(probe.includes("Guid.TryParse(sessionIdText"));
  assert.ok(probe.includes("ApplyVerifiedSessionUiAsync"));
});

test("Auto-minimize is one-shot per DB session id, persisted across Agent Tray restarts", () => {
  const apply = body(
    tray,
    "private async Task ApplyVerifiedSessionUiAsync(",
    "private async Task<bool> EnsureIdleSessionContextAsync");
  assert.ok(apply.includes("lastAutoMinimizedSessionId"));
  assert.ok(apply.includes("SaveLastAutoMinimizedSessionId"));
  assert.ok(apply.includes("MinimizeForRemoteSession"));
  assert.ok(apply.includes("HideWindow()"));
  assert.ok(tray.includes("last-auto-minimized-session.txt"));
  assert.ok(tray.includes("File.Move(temporary, path, true)"));
  assert.ok(!apply.includes("while ("));
});

test("A manual restore is not fought with repeated minimize calls during the same session", () => {
  const probe = body(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task SendSessionEventOnceAsync");
  const activeStart = probe.indexOf("if (observed.RemoteSessionActive)");
  const idleStart = probe.indexOf("// StarDesk now reports a validated IDLE state.", activeStart);
  assert.ok(activeStart >= 0 && idleStart > activeStart);
  const active = probe.slice(activeStart, idleStart);
  assert.ok(active.includes("ApplyVerifiedSessionUiAsync"));
  assert.ok(active.includes("else"));
  assert.ok(active.includes("tidak ada force-minimize berulang"));

  // A window hidden to the notification area may be restored for monitoring,
  // but a normal taskbar-minimized window chosen by the operator is respected.
  const restoreStart = active.indexOf("if (observed.WindowHiddenOrMinimized &&");
  const activeTransition = active.indexOf("var enteredActive =", restoreStart);
  assert.ok(restoreStart >= 0 && activeTransition > restoreStart);
  const trayHiddenRestore = active.slice(restoreStart, activeTransition);
  assert.ok(trayHiddenRestore.includes("!observed.WindowMinimized"));
  assert.ok(trayHiddenRestore.includes("RestoreWindowForStandby"));

  // Once the authorized session is already active, polling does not re-run the
  // one-shot minimize action or fight an operator's manual restore.
  const steadyState = active.slice(active.lastIndexOf("else"));
  assert.ok(!steadyState.includes("ApplyVerifiedSessionUiAsync"));
  assert.ok(!steadyState.includes("MinimizeForRemoteSession"));
});

test("IDLE validation requires two UIA or three explicit OCR samples; UNKNOWN never qualifies", () => {
  const idle = body(
    tray,
    "private bool IsIdleSessionConfirmed(",
    "private void ResetIdleSessionConfirmation()");
  assert.ok(idle.includes('"uia" => 2'));
  assert.ok(idle.includes('"ocr" => 3'));
  assert.ok(idle.includes("if (requiredSamples == 0)"));
  assert.ok(idle.includes("pendingIdleSamples >= requiredSamples"));
  assert.ok(capture.includes('var sessionStateSource = session.Known ? "uia" : "";'));
  assert.ok(capture.includes('sessionStateSource = "ocr"'));
  assert.ok(capture.includes('string RemoteSessionStateSource = ""'));
});

test("STOP only confirms after two positive UIA IDLE readings or confirmed process exit", () => {
  const stop = body(
    tray,
    "private async Task ExecutePendingStopAsync(AgentStopCommand command)",
    "private void OnStarDeskWindowChanged");
  assert.ok(stop.includes("StarDeskHostSupervisor.IsRunning()"));
  assert.ok(stop.includes("allowOcr: false"));
  assert.ok(stop.includes("consecutiveIdleSamples >= 2"));
  assert.ok(stop.includes("ui-automation-confirmed-idle-twice"));
  assert.ok(stop.includes("ui-automation-confirmed-disconnected-twice"));
  assert.ok(stop.includes("STOP PENDING"));
  assert.ok(stop.includes("ConfirmStopAsync"));
});

test("Tray restart recovers server session and pending STOP from the existing pulse cache", () => {
  assert.ok(worker.includes('action == "session_context_probe"'));
  assert.ok(worker.includes("cachedActiveCoinSessionId"));
  assert.ok(worker.includes("cachedSessionContextUpdatedUtc"));
  assert.ok(worker.includes("contextAge <= TimeSpan.FromSeconds(45)"));
  assert.ok(pipeClient.includes("ProbeSessionContextAsync"));
  assert.ok(pipeClient.includes('action = "session_context_probe"'));
  assert.ok(tray.includes("EnsureIdleSessionContextAsync"));
  assert.ok(tray.includes("cache_fresh"));
  assert.ok(worker.includes("cachedActiveCoinSessionId = null"));
});

test("No database migration or API route is added by the Agent-only update", () => {
  assert.ok(worker.includes('"androiddb_v0_agent_pulse"'));
  assert.ok(worker.includes('"androiddb_v0_agent_session_context"'));
  assert.ok(!worker.includes('"androiddb_v0_agent_session_context_v2"'));
  assert.ok(!worker.includes("UPDATE androiddb_v0."));
  assert.ok(!worker.includes("DELETE FROM androiddb_v0."));
});

test("Service, Tray and installer versions are aligned at 0.3.18", () => {
  assert.ok(worker.includes('private const string Version = "0.3.18";'));
  assert.ok(serviceProject.includes("<Version>0.3.18</Version>"));
  assert.ok(trayProject.includes("<Version>0.3.18</Version>"));
  assert.ok(installer.includes('#define AppVersion "0.3.18"'));
  assert.ok(workflow.includes("Agent Desktop 0.3.18"));
});
