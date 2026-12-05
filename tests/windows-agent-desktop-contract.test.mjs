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
const reenrollmentMigration = read("backend/android-db/migrations/043_agent_reenrollment_after_revoke.sql");
const agentReadme = read("win-agent/README.txt");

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

test("Session probe bootstraps a visible UNKNOWN page only with fresh empty DB context", () => {
  const probe = methodBody(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task<AgentSessionEventResult> SendSessionEventOnceAsync");
  assert.ok(probe.includes("canBootstrapStartSession"));
  assert.ok(probe.includes("HasFreshDatabaseSessionContext()"));
  assert.ok(probe.includes("string.IsNullOrWhiteSpace(databaseActiveCoinSessionId)"));
  assert.ok(probe.includes("!databaseStopCommandPending"));
  assert.ok(probe.includes("allowNavigationWhenStateUnknown: canBootstrapStartSession"));
  assert.ok(probe.includes("ensureRemoteSupportPage: canBootstrapStartSession"));
  assert.ok(probe.includes("RestoreWindowForStandby"));
  assert.ok(probe.includes("Sesi berubah ACTIVE saat standby recovery"));
  assert.ok(probe.includes("allowCopy: false"));
  assert.ok(!probe.includes("AgentCapturePipeClient.SyncAsync("));
  assert.ok(!probe.includes("ReadPartial(forceCopy: true"));
  assert.ok(probe.includes("CanRestoreStarDeskForStandby()"));
  assert.ok(probe.includes("TryRestoreExistingMainWindowForStandby"));
  assert.ok(probe.includes("Jendela dapat dipakai untuk maintenance"));
});

test("Remote start minimizes once after DB authorization; ACTIVE never force-minimizes again", () => {
  const probe = methodBody(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task<AgentSessionEventResult> SendSessionEventOnceAsync");
  const activeStart = probe.indexOf("if (observed.RemoteSessionActive)");
  const idleStart = probe.indexOf("// StarDesk explicitly reports IDLE here.", activeStart);
  assert.ok(activeStart >= 0 && idleStart > activeStart);
  const activeBlock = probe.slice(activeStart, idleStart);
  assert.ok(activeBlock.includes("HasFreshDatabaseSessionContext()"));
  assert.ok(activeBlock.includes("authorization.IsAuthorizedConnected"));
  const entered = activeBlock.indexOf("if (enteredActive)");
  const denied = activeBlock.indexOf("if (!authorization.IsAuthorizedConnected)", entered);
  const minimize = activeBlock.indexOf("MinimizeForRemoteSession", entered);
  assert.ok(entered >= 0 && denied > entered && minimize > denied);
  assert.equal(tray.split("StarDeskUiCapture.MinimizeForRemoteSession").length - 1, 1);
  assert.ok(activeBlock.includes("diminimalkan satu kali"));
  assert.ok(activeBlock.includes("tidak dipaksa minimize ulang"));
  assert.ok(!activeBlock.includes("RestoreAndKeepWindowTopmostWithoutActivation"));
  assert.ok(!activeBlock.includes("KeepWindowTopmost"));
  assert.ok(!activeBlock.includes("RestoreWindowForStandby"));
  assert.ok(activeBlock.includes("SESI REMOTE DITOLAK DATABASE"));
  assert.ok(activeBlock.includes("DisconnectRejectedRemoteSessionAsync"));

  const idleSection = probe.slice(idleStart);
  assert.ok(idleSection.includes("RestoreWindowForStandby"));
  assert.ok(idleSection.includes("KeepWindowTopmost"));
  assert.ok(capture.includes("public static bool MinimizeForRemoteSession"));
  const minimizeMethod = methodBody(
    capture,
    "public static bool MinimizeForRemoteSession(IntPtr hwnd)",
    "public static bool HideForRemoteSession(IntPtr hwnd)");
  assert.ok(minimizeMethod.includes("HwndNotTopmost"));
  assert.ok(minimizeMethod.indexOf("HwndNotTopmost") < minimizeMethod.indexOf("ShowWindowAsync(hwnd, SwMinimize)"));
  assert.ok(capture.includes("public static bool KeepWindowTopmost"));
  assert.ok(!tray.includes("MinimizeForActiveRentalAsync"));
});

test("Closing StarDesk restores or relaunches its main window", () => {
  const probe = methodBody(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task<AgentSessionEventResult> SendSessionEventOnceAsync");
  const destroyedStart = probe.indexOf("if (windowEvent?.MainWindowDestroyed == true)");
  const destroyedEnd = probe.indexOf("// First read is passive", destroyedStart);
  assert.ok(destroyedStart >= 0 && destroyedEnd > destroyedStart);
  const destroyed = probe.slice(destroyedStart, destroyedEnd);
  assert.ok(destroyed.includes("TryLaunchOrActivate"));
  assert.ok(destroyed.includes("previousSessionActive == true || remoteSessionActive"));
  assert.ok(destroyed.includes("HasAuthoritativeActiveCoinSession()"));
  assert.ok(destroyed.includes("tidak dipulihkan ke depan"));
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

test("StarDesk 2.0 navigation expands Remote Support then selects Start Session", () => {
  assert.ok(capture.includes("explicitIdleNavigation && !wasHiddenOrMinimized"));
  assert.ok(capture.includes("allowNavigationWhenStateUnknown = false"));
  assert.ok(capture.includes("knownIdleForNavigation"));
  assert.ok(capture.includes("guardedUnknownBootstrap"));
  const navigate = methodBody(
    capture,
    "private static string TryNavigateRemoteSupport(",
    "private static List<AccessibleText> WaitForRemoteSupportPage(");
  assert.ok(navigate.indexOf("TryExpandNavigationGroup(root, \"Remote Support\"") <
    navigate.indexOf('TryActivateNavigationElement(root, "Start Session"'));
  assert.ok(navigate.indexOf('TryActivateNavigationElement(root, "Start Session"') <
    navigate.indexOf('TryActivateNavigationElement(root, "Remote Support", "legacy-remote-support"'));
  assert.ok(navigate.includes("HasVisibleNavigationElement(root, \"Start Session\")"));
  assert.ok(navigate.includes("HasExactNavigationElement(root, \"Start Session\")"));
  assert.ok(navigate.includes("expanded is null"));
  assert.ok(navigate.includes("groupActionAttempted = true;"));
  assert.ok(navigate.includes('TryActivateNavigationElement(root, "Remote Support", "remote-support-group")'));
  assert.ok(navigate.indexOf("if (groupActionAttempted)") <
    navigate.indexOf('TryActivateNavigationElement(root, "Remote Support", "legacy-remote-support")'));
  assert.ok(capture.includes("ExpandCollapsePattern.Pattern"));
  assert.ok(capture.includes("ExpandCollapseState.Collapsed"));
  assert.ok(navigate.includes('startSession + "-page-verified"'));

  const page = methodBody(
    capture,
    "private static bool IsRemoteSupportPage(",
    "private static string? TryActivateNavigationElement(");
  for (const signature of [
    "thisdevice", "deviceid", "verificationmethod",
    "controlpartnersdevice", "partnersdeviceid", "partnerdeviceid"
  ]) assert.ok(page.includes(signature));

  assert.ok(capture.includes("GetThisDeviceSection"));
  assert.ok(capture.includes("nodes = GetThisDeviceSection(nodes)"));
  assert.ok(capture.includes("IsRemoteSupportPage(nodes)"));

  const probe = methodBody(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task<AgentSessionEventResult> SendSessionEventOnceAsync");
  assert.ok(probe.includes("HasFreshDatabaseSessionContext()"));
  assert.ok(probe.includes("!databaseStopCommandPending"));
  assert.ok(probe.includes("allowNavigationWhenStateUnknown: canBootstrapStartSession"));
  assert.ok(!probe.includes("allowOcr: true"));
  assert.ok(capture.includes("bool allowOcr = true"));
});

test("Credential refresh runs every three minutes and immediately after startup or confirmed session end", () => {
  assert.ok(tray.includes("InviteRefreshInterval = TimeSpan.FromMinutes(3)"));
  assert.ok(tray.includes("InviteRefreshRetryInterval = TimeSpan.FromMinutes(1)"));
  const guard = methodBody(
    tray,
    "private async Task MaintainStarDeskWindowAsync()",
    "private void ScheduleAutoSyncRetry()");
  assert.ok(guard.includes("pendingSyncAfterIdle"));
  assert.ok(guard.includes("RefreshInviteIfDueAsync(forceImmediate: true)"));
  const sync = methodBody(
    tray,
    "private async Task RefreshInviteIfDueAsync(bool forceImmediate = false)",
    "private async Task SyncStarDeskAsync()");
  assert.ok(sync.includes("ReadPartial(allowCopy: false)"));
  assert.ok(sync.includes("ensureRemoteSupportPage: true"));
  assert.ok(sync.includes("forceCopy: true, refreshInviteLink: true"));
  assert.ok(sync.includes("AgentCapturePipeClient.SyncAsync(capture)"));
  assert.ok(sync.includes("lastRefresh = lastInviteRefreshUtc ?? currentStatus?.LastStarDeskSyncUtc"));
  assert.ok(sync.includes("if (!forceImmediate && lastRefresh.HasValue"));
  assert.ok(sync.includes("now < nextAutoSyncAttemptUtc"));
  assert.ok(sync.includes("nextAutoSyncAttemptUtc = DateTimeOffset.MinValue"));
  assert.ok(!sync.includes("MinimizeForActiveRentalAsync"));
  assert.ok(!sync.includes("MinimizeForRemoteSession"));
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
  assert.ok(!manual.includes("MinimizeForActiveRentalAsync"));
  assert.ok(!manual.includes("MinimizeForRemoteSession"));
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
    "public static void BeginFreshEnrollmentAfterRevocation(AgentConfig config)");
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

test("Revoked Agent can submit a fresh identity only through explicit Owner-approved re-enrollment", () => {
  const fresh = methodBody(
    shared,
    "public static void BeginFreshEnrollmentAfterRevocation(AgentConfig config)",
    "public static void Save(AgentConfig config)");
  assert.ok(fresh.includes("!config.IsRevoked"));
  assert.ok(fresh.includes("Guid.NewGuid().ToString"));
  assert.ok(fresh.includes("Base64Url(RandomNumberGenerator.GetBytes(32))"));
  assert.ok(fresh.includes("config.AgentTokenHash = Hash(config.AgentToken)"));
  assert.ok(fresh.includes("config.IsPaired = false"));
  assert.ok(fresh.includes("config.IsRevoked = false"));
  assert.ok(fresh.includes("Save(config)"));

  const reEnrollAction = worker.indexOf('if (action == "begin_fresh_enrollment")');
  const pairedGuard = worker.indexOf('if (config?.IsPaired != true || string.IsNullOrWhiteSpace(config.AgentToken))');
  assert.ok(reEnrollAction >= 0 && pairedGuard > reEnrollAction);
  assert.ok(worker.includes("if (config is null || !config.IsRevoked)"));
  assert.ok(worker.includes("AgentStorage.BeginFreshEnrollmentAfterRevocation(config);"));
  assert.ok(worker.includes("Persetujuan Owner tetap wajib."));
  assert.ok(captureClient.includes('action = "begin_fresh_enrollment"'));
  assert.ok(tray.includes('reEnrollButton.Visible = string.Equals(displayedState, "REVOKED"'));
  assert.ok(tray.includes("AgentCapturePipeClient.BeginFreshEnrollmentAsync()"));
  assert.ok(tray.includes("Pairing baru tetap harus disetujui Owner"));
  assert.ok(agentReadme.includes("migration 043"));

  // The DB keeps old revoked identity rows but enforces only one current Agent per PC.
  assert.ok(reenrollmentMigration.includes("DROP CONSTRAINT IF EXISTS agent_devices_rental_pc_id_key"));
  assert.ok(reenrollmentMigration.includes("WHERE revoked_at IS NULL"));
  assert.ok(!reenrollmentMigration.includes("DELETE FROM androiddb_v0.agent_devices"));
  assert.ok(!reenrollmentMigration.includes("UPDATE androiddb_v0.agent_devices"));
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
    "private static async Task<JsonElement> SendWithRetryAsync(",
    "private static string SafeFailureReason(");
  assert.ok(send.includes("catch (AgentCapturePipeException)"));
  assert.ok(send.includes("ex is IOException || ex is TimeoutException"));
  assert.ok(!send.includes("catch (Exception ex) when (ex is not OperationCanceledException)"));
  assert.ok(captureClient.includes("retry_after_seconds"));
  assert.ok(captureClient.includes("class AgentCapturePipeException"));
  assert.ok(shared.includes("public int RetryAfterSeconds { get; }"));
  assert.ok(worker.includes("retry_after_seconds = retryAfterSeconds"));
});

test("Session event retries are serialized, deduplicated, and return DB authorization", () => {
  const send = methodBody(
    tray,
    "private async Task<AgentSessionEventResult> SendSessionEventOnceAsync(",
    "private static string SafeReason(string message)");
  assert.ok(send.includes("lastSuccessfulSessionEventType == normalized"));
  assert.ok(send.includes("lastSessionEventResult"));
  assert.ok(send.includes("nextSessionEventRetryUtc"));
  assert.ok(send.includes("HasFreshServerHeartbeat"));
  assert.ok(send.includes("return result;"));
  assert.ok(send.includes("Math.Clamp(cooldown, 5, 300)"));
  assert.ok(captureClient.includes("ReadBoolean(response, \"stop_session_required\")"));
  assert.ok(captureClient.includes("ReadString(response, \"host_state\")"));
  assert.ok(captureClient.includes("public bool IsAuthorizedConnected"));
  assert.ok(captureClient.includes("SessionStatus == \"connected\""));
  assert.ok(captureClient.includes("HostState == \"active\""));
  const guard = methodBody(
    tray,
    "private async Task MaintainStarDeskWindowAsync()",
    "private void ScheduleAutoSyncRetry()");
  assert.ok(guard.includes("catch (Exception ex)"));
  assert.ok(guard.includes("Pemantauan StarDesk tertunda"));
});

test("Agent startup restores an existing tray-hidden StarDesk only with safe empty DB context", () => {
  const startup = methodBody(
    tray,
    "private async Task EnsureStarDeskReadyAtStartupAsync()",
    "private async Task MaintainStarDeskWindowAsync()");
  assert.ok(startup.indexOf("await SendMonitorHeartbeatAsync()") <
    startup.indexOf("if (!StarDeskHostSupervisor.IsRunning())"));
  assert.ok(startup.indexOf("await SendMonitorHeartbeatAsync()") <
    startup.indexOf("await ProbeStarDeskAsync(null"));
  assert.ok(startup.includes("databaseHasActiveSession"));
  assert.ok(startup.includes("databaseMustNotBeActivated"));
  assert.ok(startup.includes("StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false)"));
  assert.ok(startup.includes("startupSnapshot.RemoteSessionActive"));
  assert.ok(startup.includes("CanRestoreStarDeskForStandby()"));
  assert.ok(startup.includes("TryRestoreExistingMainWindowForStandby"));
  assert.ok(startup.includes("jendela StarDesk yang sudah ada dipulihkan dari tray"));
  assert.ok(worker.includes('"androiddb_v0_agent_session_context"'));
  assert.ok(tray.includes("databaseStopCommandPending = snapshot.StopCommand is not null;"));

  const restore = methodBody(
    capture,
    "public static bool TryRestoreExistingMainWindowForStandby(",
    "public static bool RestoreWindowForSessionEnd(");
  assert.ok(restore.includes("FindStarDeskWindows"));
  assert.ok(restore.includes("Process.GetProcessesByName(\"StarDesk\")"));
  assert.ok(restore.includes("RestoreWindowForStandby"));
});

test("Invalid ACTIVE session is disconnected, while UNKNOWN is not treated as invalid", () => {
  const probe = methodBody(
    tray,
    "private async Task ProbeStarDeskAsync(",
    "private async Task<AgentSessionEventResult> SendSessionEventOnceAsync");
  const activeStart = probe.indexOf("if (observed.RemoteSessionActive)");
  const idleStart = probe.indexOf("// StarDesk explicitly reports IDLE here.", activeStart);
  const activeBlock = probe.slice(activeStart, idleStart);
  assert.ok(activeBlock.includes("ExecutePendingStopAsync(stopCommand)"));
  assert.ok(activeBlock.includes("DisconnectRejectedRemoteSessionAsync"));
  assert.ok(activeBlock.includes("confirmedDisconnectAwaitingIdle"));
  assert.ok(activeBlock.includes("menunggu StarDesk mengonfirmasi IDLE"));
  const unknownStart = probe.indexOf("if (!observed.RemoteSessionStateKnown)");
  const unknownEnd = probe.indexOf("if (observed.RemoteSessionActive)", unknownStart);
  const unknownBlock = probe.slice(unknownStart, unknownEnd);
  assert.ok(unknownBlock.length > 0);
  assert.ok(!unknownBlock.includes("TryDisconnectRemoteSession"));
  assert.ok(!unknownBlock.includes("DisconnectRejectedRemoteSessionAsync"));
  assert.ok(unknownBlock.includes("HasAuthoritativeActiveCoinSession()"));
  assert.ok(!unknownBlock.includes("MinimizeForRemoteSession"));
});

test("Agent Service, Tray, installer and workflow all report version 0.3.6", () => {
  assert.ok(worker.includes('private const string Version = "0.3.6";'));
  assert.ok(trayProject.includes("<Version>0.3.6</Version>"));
  assert.ok(serviceProject.includes("<Version>0.3.6</Version>"));
  assert.ok(installer.includes('#define AppVersion "0.3.6"'));
  assert.ok(installer.includes("Ani-Games-Ready-StarDesk-Agent-Setup-0.3.6-win-x64"));
  assert.ok(workflow.includes("Agent Desktop 0.3.6"));
  assert.ok(workflow.includes("fix/agent-window-lifecycle-one-shot-minimize-startup-restore-20261205"));
  assert.ok(workflow.includes("fix/agent-stardesk20-start-session-navigation-20261205"));
  assert.ok(workflow.includes("fix/agent-remote-active-auto-minimize-invalid-disconnect-20261204"));
  assert.ok(workflow.includes("fix/agent-desktop-refresh-3m-immediate-topmost-20261204"));
  assert.ok(workflow.includes("fix/agent-desktop-idle-watchdog-startup-20261130"));
});


test("Coin meter is DB-authoritative and runs independently of UIA/OCR monitor status", () => {
  const heartbeat = methodBody(
    worker,
    "private async Task HeartbeatAndRunCommandsAsync(",
    "private async Task ExecuteCommandAsync(");
  const monitorStart = heartbeat.indexOf("if (monitorFresh)");
  const meterTick = heartbeat.indexOf("androiddb_v0_agent_stardesk_session_tick");
  assert.ok(monitorStart >= 0 && meterTick > monitorStart);
  assert.ok(heartbeat.includes("Authoritative Coin meter"));
  assert.ok(heartbeat.includes("OCR/UIA status"));
  assert.equal(tray.split('SendSessionEventOnceAsync("monitor_lost"').length - 1, 0);
  assert.ok(tray.includes("ReadPartial(allowCopy: false, allowOcr: false)"));
});

test("Durable DB Stop commands are consumed and acknowledged only after positive disconnect evidence", () => {
  assert.ok(worker.includes('"androiddb_v0_agent_session_context"'));
  assert.ok(worker.includes('"androiddb_v0_agent_confirm_stop"'));
  assert.ok(worker.includes("stop_session_required = AgentApiClient.ReadBoolean(sessionContext"));
  assert.ok(captureClient.includes("AgentStopCommand"));
  assert.ok(captureClient.includes("AgentMonitorSnapshot"));
  assert.ok(captureClient.includes("ConfirmStopAsync"));
  assert.ok(tray.includes("snapshot.StopCommand"));
  assert.ok(tray.includes("ExecutePendingStopAsync(snapshot.StopCommand)"));
  assert.ok(tray.includes("ExecutePendingStopAsync"));
  assert.ok(tray.includes("TryDisconnectRemoteSession"));
  assert.ok(tray.includes("confirmedValue.ValueKind == System.Text.Json.JsonValueKind.True"));
  assert.ok(capture.includes("ControlType.Button"));
  assert.ok(capture.includes("disconnect-control-not-found"));

  const stop = methodBody(
    tray,
    "private async Task ExecutePendingStopAsync(",
    "private void OnStarDeskWindowChanged(");
  const confirmCall = stop.indexOf("ConfirmStopAsync");
  const unconfirmedBranch = stop.indexOf("if (!confirmed)");
  const pendingFlagReset = stop.indexOf("databaseStopCommandPending = false;");
  assert.ok(confirmCall >= 0 && unconfirmedBranch > confirmCall);
  assert.ok(pendingFlagReset > unconfirmedBranch);
  assert.ok(stop.includes("confirmedDisconnectAwaitingIdle = true;"));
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
