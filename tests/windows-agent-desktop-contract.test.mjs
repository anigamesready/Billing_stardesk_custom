import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const captureClient = read("win-agent/Agent.Tray/AgentCapturePipeClient.cs");
const shared = read("win-agent/Agent.Shared/AgentContracts.cs");
const server = read("backend/android-db/server/server.mjs");
const agentRateLimiter = read("backend/android-db/server/agent-event-rate-limit.mjs");
const agentApiPatch = read("backend/android-db/termux/upgrade-stardesk-agent-event-rate-limit-041.sh");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");
const supervisor = read("win-agent/Agent.Tray/StarDeskHostSupervisor.cs");
const program = read("win-agent/Agent.Tray/Program.cs");
const installScript = read("win-agent/scripts/install.ps1");
const completeInstall = read("win-agent/installer/complete-install.ps1");
const installer = read("win-agent/installer/AniGamesReady-StarDesk-Agent.iss");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const trayProject = read("win-agent/Agent.Tray/Agent.Tray.csproj");
const serviceProject = read("win-agent/Agent.Service/Agent.Service.csproj");
const workflow = read(".github/workflows/build-windows-agent-desktop.yml");

function methodBody(source, signature, nextSignature) {
  const start = source.indexOf(signature);
  const end = source.indexOf(nextSignature, start);
  assert.ok(start >= 0 && end > start, "method boundaries not found: " + signature);
  return source.slice(start, end);
}

test("Windows startup launches Agent Desktop hidden to tray; Start Menu opens normally", () => {
  assert.ok(program.includes('"--startup-hidden"'));
  assert.ok(program.includes("new AgentTrayForm(startHiddenToTray)"));
  assert.ok(tray.includes("AgentTrayForm(bool startHiddenToTray = false)"));
  assert.ok(tray.includes("if (this.startHiddenToTray)"));
  assert.ok(installer.includes('Parameters: "--startup-hidden"'));
  assert.ok(installScript.includes('$shortcut.Arguments = "--startup-hidden"'));
  assert.ok(completeInstall.includes('$shortcut.Arguments = "--startup-hidden"'));
  assert.ok(completeInstall.includes('Start-Process -FilePath $trayExe -ArgumentList "--startup-hidden"'));
});

test("StarDesk startup recovery runs after pairing, and local watchdog checks every second", () => {
  assert.ok(tray.includes("EnsureStarDeskReadyAtStartupAsync()"));
  assert.ok(tray.includes("MaintainStarDeskWindowAsync()"));
  assert.ok(tray.includes("standbyGuardTimer.Interval = 1000"));
  assert.ok(tray.includes("nextSessionProbeUtc = now.AddSeconds(2)"));
  assert.ok(supervisor.includes("TryLaunchIfMissing"));
  assert.ok(supervisor.includes("TryLaunchOrActivate"));
});

test("Window watchdog is local-only; no credential sync or Copy & Share from its loop", () => {
  const guard = methodBody(
    tray,
    "private async Task MaintainStarDeskWindowAsync()",
    "private void ScheduleAutoSyncRetry()");
  assert.ok(guard.includes("StarDeskHostSupervisor.IsRunning()"));
  assert.ok(guard.includes("ProbeStarDeskAsync(null"));
  assert.ok(!guard.includes("AgentCapturePipeClient.SyncAsync("));
  assert.ok(!guard.includes("ReadPartial(forceCopy: true"));
  assert.ok(!guard.includes("SendMonitorHeartbeatAsync()"));
});

test("Session probe restores Remote Support in IDLE but never syncs credentials itself", () => {
  const probe = methodBody(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task SendSessionEventOnceAsync");
  assert.ok(probe.includes("ReadPartial(allowCopy: false)"));
  assert.ok(probe.includes("RestoreWindowForStandby"));
  assert.ok(probe.includes("ensureRemoteSupportPage: true"));
  assert.ok(probe.includes("allowCopy: false"));
  assert.ok(!probe.includes("AgentCapturePipeClient.SyncAsync("));
  assert.ok(!probe.includes("ReadPartial(forceCopy: true"));
});

test("Minimize is issued once on the ACTIVE transition, not continuously", () => {
  const probe = methodBody(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task SendSessionEventOnceAsync");
  const activeStart = probe.indexOf("if (observed.RemoteSessionActive)");
  const idleStart = probe.indexOf("// StarDesk explicitly reports IDLE here.", activeStart);
  assert.ok(activeStart >= 0 && idleStart > activeStart);
  const activeBlock = probe.slice(activeStart, idleStart);
  assert.equal(probe.split("MinimizeForRemoteSession(").length - 1, 1);
  assert.ok(activeBlock.includes("var enteredActive = previousSessionActive != true || monitorLostSent"));
  assert.ok(activeBlock.includes("tidak ada minimize berulang atau Copy & Share"));
});

test("Closing StarDesk restores or relaunches its main window", () => {
  const probe = methodBody(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task SendSessionEventOnceAsync");
  const destroyedStart = probe.indexOf("if (windowEvent?.MainWindowDestroyed == true)");
  const destroyedEnd = probe.indexOf("// Passive-only inspection", destroyedStart);
  assert.ok(destroyedStart >= 0 && destroyedEnd > destroyedStart);
  const destroyed = probe.slice(destroyedStart, destroyedEnd);
  assert.ok(destroyed.includes("TryLaunchOrActivate"));
  assert.ok(destroyed.includes("var hostProcessStillRunning = StarDeskHostSupervisor.IsRunning()"));
  assert.ok(destroyed.includes("if (!hostProcessStillRunning)"));
  assert.ok(supervisor.includes("ActivationNudgeCooldown"));
  assert.ok(supervisor.includes("TimeSpan.FromSeconds(2)"));
});

test("StarDesk window discovery accepts a blank-title main HWND from the exact process", () => {
  assert.ok(capture.includes("!isMainWindow && !IsStarDeskUiWindowTitle(title)"));
  assert.ok(capture.includes("!string.IsNullOrWhiteSpace(title)"));
  assert.ok(capture.includes("IsStarDeskMainProcess(name)"));
  assert.ok(capture.includes("GetWindowPlacement(hwnd"));
});

test("Remote Support navigation requires positive IDLE and cannot copy during watchdog checks", () => {
  assert.ok(capture.includes("explicitIdleNavigation && !wasHiddenOrMinimized"));
  assert.ok(capture.includes("session.Known && !session.Active && !IsRemoteSupportPage(nodes)"));
  assert.ok(capture.includes("bool ensureRemoteSupportPage = false"));
  assert.ok(capture.includes("if (allowCopy && !wasHiddenOrMinimized && session.Known && !session.Active"));
  assert.ok(capture.includes("bool allowOcr = true"));
});

test("Automatic credential sync remains on five minutes, with one-minute retry", () => {
  assert.ok(tray.includes("InviteRefreshInterval = TimeSpan.FromMinutes(5)"));
  assert.ok(tray.includes("InviteRefreshRetryInterval = TimeSpan.FromMinutes(1)"));
  const sync = methodBody(
    tray,
    "private async Task RefreshInviteIfDueAsync()",
    "private async Task SyncStarDeskAsync()");
  assert.ok(sync.includes("ReadPartial(allowCopy: false)"));
  assert.ok(sync.includes("ensureRemoteSupportPage: true"));
  assert.ok(sync.includes("forceCopy: true, refreshInviteLink: true"));
  assert.ok(sync.includes("AgentCapturePipeClient.SyncAsync(capture)"));
  assert.ok(sync.includes("lastRefresh = lastInviteRefreshUtc ?? currentStatus?.LastStarDeskSyncUtc"));
});

test("Manual sync stays available, but ACTIVE/UNKNOWN requests queue without a renter-screen popup", () => {
  assert.ok(tray.includes("syncButton.Enabled = currentStatus.IsPaired && serverConfirmedOnline && !manualSyncBusy;"));
  assert.ok(tray.includes("private bool manualSyncPending;"));
  const manual = methodBody(
    tray,
    "private async Task SyncStarDeskAsync()",
    "private void ExitAgentDesktop()");
  assert.ok(manual.includes("if (!sessionProbe.RemoteSessionStateKnown ||"));
  assert.ok(manual.includes("Sync manual ditampung"));
  const queueStart = manual.indexOf("Sync manual ditampung");
  const queueReturn = manual.indexOf("return;", queueStart);
  assert.ok(queueStart >= 0 && queueReturn > queueStart);
  assert.ok(!manual.slice(queueStart, queueReturn).includes("MessageBox.Show("));
});

test("Agent Desktop Exit remains explicit; X still hides to tray", () => {
  assert.ok(tray.includes('menu.Items.Add("Keluar Agent Desktop"'));
  assert.ok(tray.includes("private void ExitAgentDesktop()"));
  assert.ok(tray.includes("e.Cancel = true;"));
  assert.ok(tray.includes("HideWindow();"));
  assert.ok(tray.includes("standbyGuardTimer.Stop()"));
});

test("Missing DB Agent row creates a new Owner code while preserving identity; revoked Agents stay blocked", () => {
  const shared = read("win-agent/Agent.Shared/AgentContracts.cs");
  const reset = methodBody(
    shared,
    "public static void BeginPairingRecovery(AgentConfig config)",
    "public static void Save(AgentConfig config)");
  assert.ok(reset.includes("config.AgentDeviceId"));
  assert.ok(reset.includes("config.AgentToken"));
  assert.ok(reset.includes("RandomNumberGenerator.GetInt32(0, 100_000_000)"));
  assert.ok(reset.includes("config.PairCodeHash = Hash(pairCode)"));
  assert.ok(reset.includes("config.IsPaired = false"));
  assert.ok(reset.includes("Save(config)"));
  assert.ok(!reset.includes("Guid.NewGuid()"));

  assert.ok(worker.includes('string.Equals(ex.Message, "ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED"'));
  assert.ok(worker.includes("AgentStorage.BeginPairingRecovery(config);"));
  assert.ok(worker.includes("await RequestEnrollmentAsync(stoppingToken);"));
  assert.ok(worker.includes('recoveryEx.Message.Contains("AGENT_REVOKED"'));
  assert.ok(worker.includes('recoveryEx.Message.Contains("IDENTITY_REJECTED"'));
  assert.ok(worker.includes('PublishStatus(denied ? "REVOKED" : "OFFLINE"'));
});

test("Windows Agent connects to the Cloudflare Gateway using fixed IP pins with normal TLS verification", () => {
  assert.ok(shared.includes('public const string GatewayHost = "ani-games-db-android-stage-gateway.anigamesready.workers.dev"'));
  assert.ok(shared.includes("IPAddress.Parse(\"104.18.13.15\")"));
  assert.ok(shared.includes("IPAddress.Parse(\"104.18.12.15\")"));
  assert.ok(shared.includes("ConnectCallback = ConnectGatewayAsync"));
  assert.ok(shared.includes("UseProxy = false"));
  assert.ok(shared.includes("var endpoint = context.DnsEndPoint;") && shared.includes("endpoint.Host"));
  assert.ok(shared.includes("endpoint.Port != GatewayPort"));
  assert.ok(shared.includes("socket.ConnectAsync(new IPEndPoint(address, GatewayPort), cancellationToken)"));
  assert.ok(shared.includes("new NetworkStream(socket, ownsSocket: true)"));
  assert.ok(shared.includes("CLOUDFLARE_PINNED_GATEWAY_CONNECT_FAILED"));
  assert.ok(shared.includes("HttpRequestException(\"CLOUDFLARE_PINNED_GATEWAY_CONNECT_FAILED\", lastError)"));
  assert.ok(!shared.includes("RemoteCertificateValidationCallback"));
  assert.ok(!shared.includes("DangerousAcceptAnyServerCertificateValidator"));
  assert.ok(!shared.includes("ServerCertificateCustomValidationCallback"));
  assert.ok(worker.includes("AgentApiClient.DescribeFailure(ex)"));
  assert.ok(shared.includes("public static string DescribeFailure(Exception error)"));
});

test("Agent pairing and ONLINE labels require a fresh server heartbeat", () => {
  assert.ok(tray.includes("private static bool HasFreshServerHeartbeat(AgentStatus? status)"));
  assert.ok(tray.includes("age <= TimeSpan.FromSeconds(60)"));
  assert.ok(tray.includes("PAIRING TERVERIFIKASI"));
  assert.ok(tray.includes("IDENTITAS LOKAL • SERVER BELUM TERVERIFIKASI"));
  assert.ok(tray.includes("MENUNGGU KODE PAIRING"));
  assert.ok(tray.includes("var serverConfirmedOnline = HasFreshServerHeartbeat(currentStatus)"));
  assert.ok(!tray.includes("currentStatus.IsPaired || string.IsNullOrWhiteSpace(currentStatus.PairingCode)"));
});

test("All Windows Agent enrollment, Copy & Share and session routes use dedicated rate limiters", () => {
  const captureStart = server.indexOf('if (name === "androiddb_v0_agent_sync_stardesk_pairing")');
  const captureEnd = server.indexOf('if (name === "androiddb_v0_agent_stardesk_session_event")', captureStart);
  assert.ok(captureStart >= 0 && captureEnd > captureStart);
  const captureRoute = server.slice(captureStart, captureEnd);
  assert.ok(captureRoute.includes("consumeAgentStarDeskCaptureRate(key)"));
  assert.ok(captureRoute.includes("AGENT_STARDESK_CAPTURE_RATE_LIMITED"));
  assert.ok(!captureRoute.includes("callRateLimit"));

  const sessionStart = captureEnd;
  const sessionEnd = server.indexOf('if (name === "androiddb_v0_remote_request_session")', sessionStart);
  assert.ok(sessionEnd > sessionStart);
  const sessionRoute = server.slice(sessionStart, sessionEnd);
  assert.ok(sessionRoute.includes("consumeAgentSessionEventRate(key)"));
  assert.ok(sessionRoute.includes("AGENT_SESSION_EVENT_RATE_LIMITED"));
  assert.ok(!sessionRoute.includes("callRateLimit"));

  const enrollStart = server.indexOf('if (name === "androiddb_v0_agent_enroll_request")');
  const enrollEnd = server.indexOf('if (name === "androiddb_v0_host_enroll")', enrollStart);
  assert.ok(enrollStart >= 0 && enrollEnd > enrollStart);
  const enrollRoute = server.slice(enrollStart, enrollEnd);
  assert.ok(enrollRoute.includes("consumeAgentEnrollRate(key)"));
  assert.ok(enrollRoute.includes("AGENT_ENROLL_RATE_LIMITED"));
  assert.ok(!enrollRoute.includes("callRateLimit"));

  for (const token of ["consumeAgentSessionEventRate", "consumeAgentStarDeskCaptureRate", "consumeAgentEnrollRate"])
    assert.ok(server.includes(token));
  assert.ok(agentRateLimiter.includes("limit,"));
  assert.ok(agentRateLimiter.includes("windowMs,"));
  assert.ok(agentRateLimiter.includes("retryAfterSeconds"));
  assert.ok(agentRateLimiter.includes("Math.ceil((bucket.startedAt + windowMs - now) / 1000)"));
});

test("Termux API patch is restricted to StarDesk 039 / API 8789 and has guarded rollback", () => {
  for (const token of [
    'DB_NAME="stardesk_custom_v0"',
    'API_PORT="8789"',
    'SERVICE_NAME="stardesk-custom-v0-api"',
    'androiddb_v0_039_agent_pairing_recovery',
    'OLD_SERVER_BLOB="3d08d0de0455aaaf679b267a75b73de8e8649fe6"',
    'NEW_SERVER_BLOB="f412f9d0c0466193b2b98a7c4e5efe57d4003790"',
    'NEW_RATE_BLOB="3b47c0b9cb5b6b79a0906d407e6df0332d58a9a1"',
    "pg_isready",
    "git_blob_sha",
    "SERVER_BACKUP",
    "wait_health",
    '"$PREFIX/bin/sv" restart',
    "No database migration"
  ]) assert.ok(agentApiPatch.includes(token), "API patch guard missing: " + token);
  assert.ok(!agentApiPatch.includes('API_PORT="8788"'));
  assert.ok(!agentApiPatch.includes("UPDATE androiddb_v0."));
  assert.ok(!agentApiPatch.includes("DELETE FROM androiddb_v0."));
});

test("Agent pipe does not retry application rejections and propagates retry-after", () => {
  const send = methodBody(
    captureClient,
    "private static async Task SendWithRetryAsync(",
    "private static string SafeFailureReason(");
  assert.ok(send.includes("catch (AgentCapturePipeException)"));
  assert.ok(send.includes("ex is IOException || ex is TimeoutException"));
  assert.ok(!send.includes("catch (Exception ex) when (ex is not OperationCanceledException)"));
  assert.ok(captureClient.includes("retry_after_seconds"));
  assert.ok(captureClient.includes("class AgentCapturePipeException"));
  assert.ok(shared.includes("public int RetryAfterSeconds { get; }"));
  assert.ok(worker.includes("retry_after_seconds = retryAfterSeconds"));
});

test("Session event retries are serialized, deduplicated and delayed after rate-limit errors", () => {
  const send = methodBody(
    tray,
    "private async Task SendSessionEventOnceAsync(string eventType, CancellationToken cancellationToken)",
    "private static string SafeReason(string message)");
  assert.ok(send.includes("lastSuccessfulSessionEventType == normalized"));
  assert.ok(send.includes("nextSessionEventRetryUtc"));
  assert.ok(send.includes("HasFreshServerHeartbeat"));
  assert.ok(send.includes("Math.Clamp(cooldown, 5, 300)"));
  const guard = methodBody(
    tray,
    "private async Task MaintainStarDeskWindowAsync()",
    "private void ScheduleAutoSyncRetry()");
  assert.ok(guard.includes("catch (Exception ex)"));
  assert.ok(guard.includes("Pemantauan StarDesk tertunda"));
});

test("Agent Service, Tray, installer and workflow all report version 0.2.17", () => {
  assert.ok(worker.includes('private const string Version = "0.2.17";'));
  assert.ok(trayProject.includes("<Version>0.2.17</Version>"));
  assert.ok(serviceProject.includes("<Version>0.2.17</Version>"));
  assert.ok(installer.includes('#define AppVersion "0.2.17"'));
  assert.ok(installer.includes("Ani-Games-Ready-StarDesk-Agent-Setup-0.2.17-win-x64"));
  assert.ok(workflow.includes("Agent Desktop 0.2.17"));
  assert.ok(workflow.includes("fix/agent-desktop-idle-watchdog-startup-20261130"));
});
