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
const meterSafety = read("backend/android-db/migrations/042_agent_stop_meter_continuity.sql");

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

test("StarDesk startup recovery runs after pairing, with a lightweight 15-second fallback watchdog", () => {
  assert.ok(tray.includes("EnsureStarDeskReadyAtStartupAsync()"));
  assert.ok(tray.includes("MaintainStarDeskWindowAsync()"));
  assert.ok(tray.includes("standbyGuardTimer.Interval = 15_000"));
  assert.ok(tray.includes("nextSessionProbeUtc = now.AddSeconds(15)"));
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
  assert.ok(probe.includes("ReadPartial(allowCopy: false, allowOcr: false)"));
  assert.ok(probe.includes("TryProbeSessionGuardAsync"));
  assert.ok(probe.includes("ExternalControlPresent"));
  assert.ok(probe.includes("RestoreWindowForStandby"));
  assert.ok(probe.includes("ensureRemoteSupportPage: true"));
  assert.ok(probe.includes("allowCopy: false"));
  assert.ok(!probe.includes("AgentCapturePipeClient.SyncAsync("));
  assert.ok(!probe.includes("ReadPartial(forceCopy: true"));
});

test("A DB-authorized session shows the renter panel and preserves one-time StarDesk minimize", () => {
  const probe = methodBody(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task SendSessionEventOnceAsync");
  const activeStart = probe.indexOf("if (observed.RemoteSessionActive)");
  const idleStart = probe.indexOf("// StarDesk now reports a validated IDLE state.", activeStart);
  assert.ok(activeStart >= 0 && idleStart > activeStart);
  const activeBlock = probe.slice(activeStart, idleStart);
  assert.ok(activeBlock.includes("TryProbeSessionGuardAsync"));
  assert.ok(activeBlock.includes("var authorized ="));
  assert.ok(activeBlock.includes("Guid.TryParse(sessionIdText"));
  assert.ok(activeBlock.includes("ApplyVerifiedSessionUiAsync"));
  assert.ok(activeBlock.includes("WindowHiddenOrMinimized"));
  assert.ok(activeBlock.includes("!observed.WindowMinimized"));

  const apply = methodBody(
    tray,
    "private async Task ApplyVerifiedSessionUiAsync(",
    "private async Task<bool> EnsureIdleSessionContextAsync");
  assert.ok(apply.includes("coinPanel.ShowForSession()"));
  assert.ok(apply.includes("lastAutoMinimizedSessionId"));
  assert.ok(apply.includes("SaveLastAutoMinimizedSessionId"));
  assert.ok(apply.includes("MinimizeForRemoteSession"));
  assert.ok(apply.includes("HideWindow()"));
  assert.ok(apply.includes("alreadyMinimizedForThisSession"));
});
test("Closing StarDesk restores or relaunches its main window", () => {
  const probe = methodBody(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task SendSessionEventOnceAsync");
  const destroyedStart = probe.indexOf("if (windowEvent?.MainWindowDestroyed == true)");
  const destroyedEnd = probe.indexOf("// First inspect the existing StarDesk window", destroyedStart);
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
  assert.ok(capture.includes('Process.GetProcessesByName("StarDesk")'));
  assert.ok(capture.includes("GetWindowPlacement(hwnd"));
});

test("Remote Support > Start Session discovery supports known IDLE and DB-gated UNKNOWN bootstrap only", () => {
  assert.ok(capture.includes("explicitIdleNavigation && !wasHiddenOrMinimized"));
  assert.ok(capture.includes("var guardedUnknownBootstrap = allowNavigationWhenStateUnknown && !session.Known;"));
  assert.ok(capture.includes("(navigationAuthorizedByUi || guardedUnknownBootstrap)"));
  assert.ok(capture.includes("session.Known && !session.Active"));
  assert.ok(capture.includes("NavigateToStartSession(window.Handle, root, nodes"));
  assert.ok(capture.includes("IsStartSessionPage(root, nodes)"));
  assert.ok(capture.includes("bool ensureRemoteSupportPage = false"));
  assert.ok(capture.includes("bool allowNavigationWhenStateUnknown = false"));
  assert.ok(capture.includes("ExpandCollapsePattern.Pattern"));
  assert.ok(capture.includes("TogglePattern.Pattern"));
  assert.ok(capture.includes("start-session-page-verified="));
  assert.ok(capture.includes("bool allowOcr = true"));
});

test("Unknown-page bootstrap is blocked unless the local Service cache proves fresh DB idle with no active rental or STOP", () => {
  const probe = methodBody(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task SendSessionEventOnceAsync");
  assert.ok(probe.includes("CanBootstrapStartSessionDiscoveryAsync(cancellationToken)"));
  assert.ok(probe.includes("ExternalControlPresent"));
  assert.ok(probe.includes("allowNavigationWhenStateUnknown: true"));
  assert.ok(probe.includes("allowCopy: false"));
  assert.ok(!probe.includes("AgentCapturePipeClient.SyncAsync("));
  const gate = methodBody(
    tray,
    "private async Task<bool> CanBootstrapStartSessionDiscoveryAsync(",
    "private async Task<bool> EnsureIdleSessionContextAsync");
  assert.ok(gate.includes("ProbeSessionContextAsync"));
  assert.ok(gate.includes("cache_fresh"));
  assert.ok(gate.includes("active_coin_session_id"));
  assert.ok(gate.includes("stop_session_required"));
  assert.ok(gate.includes('"idle"'));
  assert.ok(gate.includes("HasFreshServerHeartbeat"));
  assert.ok(gate.includes("now.AddSeconds(8)"));
  assert.ok(!gate.includes("RpcAsync("));
});

test("Post-session-end restore re-discovers Start Session only after fresh DB-clean cache gate", () => {
  const restore = methodBody(
    tray,
    "private async Task RestoreStarDeskStartSessionAsync()",
    "private static bool RunShutdownCommand");
  assert.ok(restore.includes("CanBootstrapStartSessionDiscoveryAsync"));
  assert.ok(restore.includes("allowNavigationWhenStateUnknown: allowUnknownPageDiscovery"));
  assert.ok(restore.includes("ensureRemoteSupportPage: true"));
  assert.ok(restore.includes("StartSessionPageVerified"));
});

test("Copy & Share is possible only after the exact Start Session page and positive visible IDLE are verified", () => {
  const captureBody = methodBody(
    capture,
    "public static StarDeskCaptureSnapshot ReadPartial(",
    "public static IntPtr FindBestMainWindowHandle()");
  assert.ok(captureBody.includes("startSessionPageVerified &&"));
  assert.ok(captureBody.includes("session.Known && !session.Active"));
  assert.ok(captureBody.includes("!wasHiddenOrMinimized"));
  assert.ok(captureBody.includes("IsStartSessionPage(root, nodes)"));
  assert.ok(capture.includes("return IsRemoteSupportPage(nodes) &&"));
  assert.ok(capture.includes("Control Partner's Device"));
  assert.ok(capture.includes("Partner's Device ID"));
});

test("Automatic credential sync runs every 3 minutes using a lightweight 10-second local scheduler", () => {
  assert.ok(tray.includes("InviteRefreshInterval = TimeSpan.FromMinutes(3)"));
  assert.ok(tray.includes("InviteRefreshRetryInterval = TimeSpan.FromMinutes(1)"));
  assert.ok(tray.includes("inviteRefreshTimer.Interval = 10_000"),
    "the 10-second timer is a local scheduler, not a DB/API poll");
  const sync = methodBody(
    tray,
    "private async Task RefreshInviteIfDueAsync(bool forceAfterIdle = false)",
    "private async Task SyncStarDeskAsync()");
  assert.ok(sync.includes("nextInviteRetryUtc"));
  assert.ok(sync.includes("immediateAfterIdle = forceAfterIdle || pendingSyncAfterIdle || manualSyncPending"));
  assert.ok(sync.includes("!immediateAfterIdle"));
  assert.ok(sync.includes("ReadPartial(allowCopy: false)"));
  assert.ok(sync.includes("ensureRemoteSupportPage: true"));
  assert.ok(sync.includes("supportPage.StartSessionPageVerified"));
  assert.ok(sync.includes("forceCopy: true, refreshInviteLink: true"));
  assert.ok(sync.includes("capture.RemoteSessionStateSource, \"uia\""));
  assert.ok(sync.includes("capture.StartSessionPageVerified"));
  assert.ok(sync.includes("capture.CopyPairParsed"));
  assert.ok(sync.includes("AgentCapturePipeClient.SyncAsync(capture)"));
  assert.ok(sync.includes("lastRefresh = lastInviteRefreshUtc ?? currentStatus?.LastStarDeskSyncUtc"));
  assert.ok(sync.includes("lastSyncedFingerprint"));
  assert.ok(sync.includes("nextInviteRetryUtc = DateTimeOffset.MinValue"));
  assert.ok(sync.includes("pendingSyncAfterIdle = false"));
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
    "public static AgentConfig RotateRevokedIdentity(AgentConfig config)");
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

test("Explicit revoked reset rotates to a new ID/token only after Owner revocation", () => {
  const rotate = methodBody(
    shared,
    "public static AgentConfig RotateRevokedIdentity(AgentConfig config)",
    "public static void Save(AgentConfig config)");
  assert.ok(rotate.includes("!config.IsRevoked"));
  assert.ok(rotate.includes("Guid.NewGuid().ToString"));
  assert.ok(rotate.includes("Base64Url(RandomNumberGenerator.GetBytes(32))"));
  assert.ok(rotate.includes("replacement.AgentTokenHash = Hash(replacement.AgentToken)"));
  assert.ok(rotate.includes("replacement.PairCodeHash = Hash(replacement.PairCode)"));
  assert.ok(rotate.includes("Save(replacement)"));
  assert.ok(!rotate.includes("config.AgentDeviceId ="));
  assert.ok(!rotate.includes("config.AgentToken ="));

  const resetAction = worker.indexOf('if (action == "reset_revoked_identity")');
  const pairingGate = worker.indexOf('if (config?.IsPaired != true', resetAction);
  assert.ok(resetAction >= 0 && pairingGate > resetAction,
    "reset action must be handled before the normal paired-credential gate");
  assert.ok(worker.includes("config = AgentStorage.RotateRevokedIdentity(config)"));
  assert.ok(worker.includes("AGENT_IDENTITY_RESET_REQUIRES_REVOKED_STATE"));
  assert.ok(worker.includes("pairing_code = config.PairCode"));

  assert.ok(captureClient.includes('action = "reset_revoked_identity"'));
  assert.ok(captureClient.includes("ResetRevokedIdentityAsync"));
  assert.ok(tray.includes("resetIdentityButton.Visible = string.Equals(displayedState, \"REVOKED\""));
  assert.ok(tray.includes("ResetRevokedIdentityAsync()"));
  assert.ok(tray.includes("AgentCapturePipeClient.ResetRevokedIdentityAsync()"));
  assert.ok(tray.includes("Identitas lama tetap REVOKED di server"));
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

test("Agent Service, Tray, installer and workflow all report version 0.3.16", () => {
  assert.ok(worker.includes('private const string Version = "0.3.16";'));
  assert.ok(read("win-agent/Agent.Shared/AgentContracts.cs").includes('AgentVersion { get; set; } = "0.3.16";'));
  assert.ok(trayProject.includes("<Version>0.3.16</Version>"));
  assert.ok(serviceProject.includes("<Version>0.3.16</Version>"));
  assert.ok(installer.includes('#define AppVersion "0.3.16"'));
  assert.ok(installer.includes("Ani-Games-Ready-StarDesk-Agent-Setup-0.3.16-win-x64"));
  assert.ok(workflow.includes("Agent Desktop 0.3.16"));
  assert.ok(workflow.includes("feature/agent-desktop-038-floating-coin-20261217"));
});


test("Coin meter is DB-authoritative and runs independently of UIA/OCR monitor status", () => {
  const heartbeat = methodBody(
    worker,
    "private async Task HeartbeatAndRunCommandsAsync(",
    "private async Task ExecuteCommandAsync(");
  assert.ok(heartbeat.includes("monitorFresh"));
  assert.ok(heartbeat.includes("p_monitor_alive = monitorFresh"));
  assert.ok(heartbeat.includes("androiddb_v0_agent_pulse"));
  assert.ok(heartbeat.includes("session_meter"));
  assert.ok(heartbeat.includes("Authoritative Coin meter"));
  assert.ok(heartbeat.includes("OCR/UIA status"));
  assert.ok(!heartbeat.includes("androiddb_v0_agent_heartbeat"));
  assert.ok(!heartbeat.includes("androiddb_v0_agent_ui_monitor_heartbeat"));
  assert.ok(!heartbeat.includes("androiddb_v0_agent_stardesk_session_tick"));
  assert.equal(tray.split('SendSessionEventOnceAsync("monitor_lost"').length - 1, 0);
  assert.ok(tray.includes("ReadPartial(allowCopy: false, allowOcr: false)"));
});

test("Durable DB Stop commands are cached by the Service and acknowledged only after positive disconnect evidence", () => {
  assert.ok(worker.includes('"androiddb_v0_agent_session_context"'));
  assert.ok(worker.includes("UpdatePendingStopCache"));
  assert.ok(worker.includes("GetPendingStopCache"));
  assert.doesNotMatch(worker, /RpcAsync\("androiddb_v0_agent_pending_stop"/);
  assert.ok(worker.includes('"androiddb_v0_agent_confirm_stop"'));
  assert.ok(captureClient.includes("AgentStopCommand"));
  assert.ok(captureClient.includes("ConfirmStopAsync"));
  assert.ok(tray.includes("ExecutePendingStopAsync"));
  assert.ok(tray.includes("TryDisconnectRemoteSession"));
  assert.ok(tray.includes("confirmedValue.ValueKind == System.Text.Json.JsonValueKind.True"));
  assert.ok(capture.includes("ControlType.Button"));
  assert.ok(capture.includes("disconnect-control-not-found"));
  assert.ok(capture.includes("HasExternalControlButton"));
  assert.ok(tray.includes("ProbeSessionGuardAsync"));
});


test("Agent pulse batches periodic calls and sends durable STOP context through the local cache", () => {
  const heartbeat = methodBody(
    worker,
    "private async Task HeartbeatAndRunCommandsAsync(",
    "private async Task ExecuteCommandAsync(");
  assert.ok(heartbeat.includes('"androiddb_v0_agent_pulse"'));
  assert.ok(heartbeat.includes("p_monitor_lost_event_id"));
  assert.ok(heartbeat.includes("session_meter"));
  assert.ok(worker.includes("UpdatePendingStopCache"));
  assert.ok(worker.includes("GetPendingStopCache"));
  assert.ok(worker.includes('"androiddb_v0_agent_session_context"'));
  assert.ok(server.includes('androiddb_v0_agent_pulse: { auth: "agent"'));
});

test("UNKNOWN/monitor_lost queues STOP but DB billing continues until the Agent confirms the host is idle", () => {
  assert.ok(meterSafety.includes("continue_until_agent_disconnect_confirmation"));
  assert.ok(meterSafety.includes("termination_status='pending'"));
  assert.ok(meterSafety.includes("ANDROIDDB_V0_MONITOR_LOST_CONTINUITY_MARKER_MISSING"));
  assert.ok(meterSafety.includes("ANDROIDDB_V0_COIN_METER_CONTINUITY_MARKER_MISSING"));
  assert.equal(meterSafety.split("IF FALSE THEN").length - 1, 2);
  const replacementStart = meterSafety.indexOf("v_new := $new$");
  const replacementEnd = meterSafety.indexOf("$new$;", replacementStart);
  assert.ok(replacementStart >= 0 && replacementEnd > replacementStart);
  const replacement = meterSafety.slice(replacementStart, replacementEnd);
  assert.ok(!replacement.includes("SET status=CASE WHEN status='connected' THEN 'ended' ELSE status END"));
});



test("Verified-session minimize identity is stored per DB session across Tray restarts", () => {
  assert.ok(tray.includes("last-auto-minimized-session.txt"));
  assert.ok(tray.includes("LoadLastAutoMinimizedSessionId"));
  assert.ok(tray.includes("SaveLastAutoMinimizedSessionId"));
  assert.ok(tray.includes("File.Move(temporary, path, true)"));
  assert.ok(tray.includes("var alreadyMinimizedForThisSession = string.Equals("));
  assert.ok(tray.includes("lastAutoMinimizedSessionId"));
  assert.ok(tray.includes("SaveLastAutoMinimizedSessionId"));
});

test("Session end requires repeated explicit IDLE evidence; UNKNOWN is never idle", () => {
  const idle = methodBody(
    tray,
    "private bool IsIdleSessionConfirmed(",
    "private void ResetIdleSessionConfirmation()");
  assert.ok(idle.includes('"uia" => 2'));
  assert.ok(idle.includes('"ocr" => 3'));
  assert.ok(idle.includes('var requiredSamples = source switch'));
  assert.ok(idle.includes('var maximumGap'));
  assert.ok(idle.includes('if (requiredSamples == 0)'));
  assert.ok(capture.includes('var sessionStateSource = session.Known ? "uia" : "";'));
  assert.ok(capture.includes('sessionStateSource = "ocr"'));
  assert.ok(capture.includes('string RemoteSessionStateSource = ""'));
});

test("Coin STOP confirmation requires process exit or repeated UIA disconnect proof", () => {
  const stop = methodBody(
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

test("Tray restart recovers server-authoritative session context without another DB request", () => {
  assert.ok(worker.includes('action == "session_context_probe"'));
  assert.ok(worker.includes("cachedActiveCoinSessionId"));
  assert.ok(worker.includes("cachedSessionContextUpdatedUtc"));
  assert.ok(worker.includes("contextAge <= TimeSpan.FromSeconds(45)"));
  assert.ok(captureClient.includes("ProbeSessionContextAsync"));
  assert.ok(captureClient.includes('action = "session_context_probe"'));
  assert.ok(tray.includes("EnsureIdleSessionContextAsync"));
  assert.ok(tray.includes("cache_fresh"));
  assert.ok(worker.includes("cachedActiveCoinSessionId = null"));
});
