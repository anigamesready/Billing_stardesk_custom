import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");
const pipe = read("win-agent/Agent.Tray/AgentCapturePipeClient.cs");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const server = read("backend/android-db/server/server.mjs");

function body(source, start, end) {
  const a = source.indexOf(start);
  const b = source.indexOf(end, a);
  assert.ok(a >= 0 && b > a, "method boundaries missing: " + start);
  return source.slice(a, b);
}

test("Agent startup performs an immediate credential sync after verified IDLE", () => {
  const startup = body(
    tray,
    "private async Task EnsureStarDeskReadyAtStartupAsync()",
    "private async Task MaintainStarDeskWindowAsync()");
  assert.ok(startup.includes("await ProbeStarDeskAsync(null, CancellationToken.None)"));
  assert.ok(startup.includes("pendingSyncAfterIdle"));
  assert.ok(startup.includes("remoteSessionStateKnown && !remoteSessionActive"));
  assert.ok(startup.includes("RefreshInviteIfDueAsync(forceAfterIdle: true)"));

  const shown = body(tray, "Shown += async", "FormClosing += OnFormClosing");
  assert.ok(shown.includes("EnsureStarDeskReadyAtStartupAsync()"),
    "Windows startup must enter the StarDesk recovery and immediate-sync path");
});

test("Periodic automatic credential sync uses a three-minute cadence and a one-minute retry", () => {
  assert.ok(tray.includes("InviteRefreshInterval = TimeSpan.FromMinutes(3)"));
  assert.ok(tray.includes("InviteRefreshRetryInterval = TimeSpan.FromMinutes(1)"));
  assert.ok(tray.includes("inviteRefreshTimer.Interval = 10_000"),
    "10-second timer is a local scheduler only");
  const retry = body(tray, "private void ScheduleAutoSyncRetry()", "private async Task RefreshInviteIfDueAsync");
  assert.ok(retry.includes("nextInviteRetryUtc = DateTimeOffset.UtcNow + InviteRefreshRetryInterval"));
  assert.ok(!retry.includes("lastInviteRefreshUtc = DateTimeOffset.UtcNow -"));
});

test("Agent standby status and source comments report three-minute auto-sync, not the old five-minute cadence", () => {
  assert.ok(tray.includes("Auto-sync kredensial setiap 3 menit"));
  assert.ok(!tray.includes("Sync kredensial tetap 5 menit"));
  assert.ok(!tray.includes("five-minute"));
  assert.ok(!tray.includes("5-minute credential sync"));
});

test("Immediate post-session sync bypasses only the normal cadence, not the retry guard", () => {
  const sync = body(
    tray,
    "private async Task RefreshInviteIfDueAsync(bool forceAfterIdle = false)",
    "private async Task SyncStarDeskAsync()");
  assert.ok(sync.includes("if (now < nextInviteRetryUtc)"));
  assert.ok(sync.includes("var immediateAfterIdle = forceAfterIdle || pendingSyncAfterIdle || manualSyncPending"));
  assert.ok(sync.includes("if (!immediateAfterIdle && lastRefresh.HasValue"));
  assert.ok(sync.indexOf("if (now < nextInviteRetryUtc)") <
    sync.indexOf("if (!immediateAfterIdle && lastRefresh.HasValue"));
  assert.ok(sync.includes("!remoteSessionStateKnown || remoteSessionActive"));
  assert.ok(sync.includes("if (!await probeGate.WaitAsync(0))"));
});

test("Normal session end triggers sync only after DB confirms db_clean", () => {
  const ended = body(
    tray,
    "private async Task SendSessionEventOnceAsync(",
    "private static string LastAutoMinimizedSessionPath");
  const clean = ended.indexOf("var dbClean =");
  const schedule = ended.indexOf("pendingSyncAfterIdle = true;");
  assert.ok(clean >= 0 && schedule > clean);
  assert.ok(ended.includes('SendSessionEventResultAsync(normalized, cancellationToken)'));
  assert.ok(ended.includes('if (normalized == "ended")'));
  assert.ok(ended.includes("if (!dbClean)"));
  assert.ok(ended.includes("nextInviteRetryUtc = DateTimeOffset.MinValue"));
});

test("Durable STOP queues sync only after positive disconnect evidence and DB confirmation", () => {
  const stop = body(
    tray,
    "private async Task ExecutePendingStopAsync(",
    "private void OnStarDeskWindowChanged(");
  const disconnect = stop.indexOf("if (!disconnected)");
  const confirm = stop.indexOf("ConfirmStopAsync(command.CommandId)");
  const clean = stop.indexOf("if (!confirmed || !dbClean)");
  const restore = stop.indexOf("await RestoreStartSessionAfterCleanEndAsync()");
  const schedule = stop.indexOf("pendingSyncAfterIdle = true;");
  assert.ok(disconnect >= 0 && confirm > disconnect);
  assert.ok(clean > confirm);
  assert.ok(restore > clean);
  assert.ok(schedule > restore);
  assert.ok(stop.includes("remoteSessionActive = false"));
});

test("Floating-panel STOP queues immediate sync after its existing clean-stop path", () => {
  const stop = body(
    tray,
    "private async Task<bool> StopSessionFromPanelAsync(",
    "private async Task<bool> TryDisconnectStarDeskHostAsync(");
  assert.ok(stop.includes("SendSessionEventResultAsync(\"ended\")"));
  assert.ok(stop.includes("db_clean"));
  const restore = stop.indexOf("await RestoreStartSessionAfterCleanEndAsync()");
  const schedule = stop.indexOf("pendingSyncAfterIdle = true;");
  assert.ok(restore >= 0 && schedule > restore);
  assert.ok(stop.includes("if (scheduleShutdown)"));
});

test("A pending Shutdown suppresses capture; confirmed cancellation resumes queued sync immediately", () => {
  const sync = body(
    tray,
    "private async Task RefreshInviteIfDueAsync(bool forceAfterIdle = false)",
    "private async Task SyncStarDeskAsync()");
  assert.ok(sync.includes("shutdownScheduled"));

  const cancel = body(
    tray,
    "private void CancelScheduledShutdown()",
    "private async Task ApplyVerifiedSessionUiAsync");
  assert.ok(cancel.includes('RunShutdownCommand("/a")'));
  assert.ok(cancel.includes("shutdownScheduled = false"));
  assert.ok(cancel.includes("pendingSyncAfterIdle = true"));
  assert.ok(cancel.includes("nextInviteRetryUtc = DateTimeOffset.MinValue"));
  assert.ok(cancel.includes("RefreshInviteIfDueAsync(forceAfterIdle: true)"));
});

test("Copy & Share is strictly blocked for ACTIVE/UNKNOWN, hidden windows, or unverified Start Session page", () => {
  const sync = body(
    tray,
    "private async Task RefreshInviteIfDueAsync(bool forceAfterIdle = false)",
    "private async Task SyncStarDeskAsync()");
  const supportCheck = sync.indexOf("!supportPage.StartSessionPageVerified");
  const copy = sync.indexOf("forceCopy: true, refreshInviteLink: true");
  assert.ok(supportCheck >= 0 && copy > supportCheck);
  const captureCheck = sync.indexOf("!capture.StartSessionPageVerified");
  const write = sync.indexOf("AgentCapturePipeClient.SyncAsync(capture)");
  assert.ok(captureCheck >= 0 && write > captureCheck);
  assert.ok(sync.includes('capture.RemoteSessionStateSource, "uia"'));
  assert.ok(sync.includes("capture.CopyPairParsed"));
  assert.ok(sync.includes("string.IsNullOrWhiteSpace(capture.DeviceId)"));
  assert.ok(sync.includes("string.IsNullOrWhiteSpace(capture.VerificationCode)"));
  assert.ok(sync.includes("string.IsNullOrWhiteSpace(capture.InviteUrl)"));

  assert.ok(capture.includes("if (allowCopy && !wasHiddenOrMinimized && session.Known && !session.Active"));
});

test("Manual sync uses the same verified Start Session + three-field checks", () => {
  const manual = body(
    tray,
    "private async Task SyncStarDeskAsync()",
    "private void ExitAgentDesktop()");
  assert.ok(manual.includes("supportPage.StartSessionPageVerified"));
  assert.ok(manual.includes('capture.RemoteSessionStateSource, "uia"'));
  assert.ok(manual.includes("capture.StartSessionPageVerified"));
  assert.ok(manual.includes("capture.CopyPairParsed"));
  assert.ok(manual.includes("AgentCapturePipeClient.SyncAsync(capture)"));
});

test("A repeated identical credential fingerprint does not create repeated DB writes", () => {
  const sync = body(
    tray,
    "private async Task RefreshInviteIfDueAsync(bool forceAfterIdle = false)",
    "private async Task SyncStarDeskAsync()");
  assert.ok(sync.includes("var fingerprint = Fingerprint(capture)"));
  assert.ok(sync.includes("if (!string.Equals(fingerprint, lastSyncedFingerprint"));
  assert.ok(sync.includes("data sama; tidak ada write DB berulang"));
});

test("The fix reuses the existing local pairing pipe and encrypted pairing RPC without DB schema changes", () => {
  assert.ok(pipe.includes('action = "pairing_refresh"'));
  assert.ok(pipe.includes("stardesk_device_id = capture.DeviceId"));
  assert.ok(pipe.includes("verification_code = capture.VerificationCode"));
  assert.ok(pipe.includes("invite_url = capture.InviteUrl"));
  assert.ok(worker.includes('"androiddb_v0_agent_sync_stardesk_pairing"'));
  assert.ok(server.includes("consumeAgentStarDeskCaptureRate"));
  assert.ok(server.includes('createCipheriv("aes-256-gcm"'));
  assert.ok(server.includes("verification_ciphertext") || server.includes("verification.ciphertext"));
});
