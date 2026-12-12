using System.Runtime.InteropServices;
using System.IO.Pipes;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using AniGamesReady.Agent.Shared;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace AniGamesReady.Agent.Service;

public sealed class AgentWorker(
    AgentApiClient api,
    ILogger<AgentWorker> logger) : BackgroundService
{
    private const string Version = "0.3.3";
    private const uint EsContinuous = 0x80000000;
    private const uint EsSystemRequired = 0x00000001;
    private volatile bool preventSleep = true;
    private AgentConfig? config;
    private AgentStatus status = new();
    private DateTimeOffset serviceStartedUtc = DateTimeOffset.UtcNow;
    private long lastUiMonitorHeartbeatUtcTicks;
    private int monitorTimeoutEndSent;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        try
        {
            config = AgentStorage.LoadOrCreate();
            status.AgentDeviceId = config.AgentDeviceId;
            status.AgentVersion = Version;
            preventSleep = config.IsPaired;
            PublishStatus("STARTING", config.IsPaired ? "Menyambungkan Agent ke StarDesk Custom." : "Menunggu persetujuan Owner.");
        }
        catch (Exception ex)
        {
            logger.LogCritical(ex, "Agent credential store could not be opened.");
            PublishStatus("ERROR", ex.Message);
            return;
        }

        var powerGuardThread = new Thread(() => RunPowerGuard(stoppingToken))
        {
            IsBackground = true,
            Name = "AniGamesReady.WindowsPowerGuard"
        };
        powerGuardThread.Start();

        _ = RunStarDeskCapturePipeAsync(stoppingToken);
        _ = RunStarDeskMonitorPipeAsync(stoppingToken);

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                if (config is null) throw new InvalidOperationException("AGENT_CONFIG_MISSING");
                if (config.IsRevoked)
                    PublishStatus("REVOKED", "Akses Agent dicabut oleh Owner. Pairing otomatis dinonaktifkan.");
                else if (!config.IsPaired)
                    await RequestEnrollmentAsync(stoppingToken);
                else
                    await HeartbeatAndRunCommandsAsync(stoppingToken);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                break;
            }
            catch (Exception ex)
            {
                // A stale/missing server answer must never authorize Windows to sleep.
                preventSleep = true;
                logger.LogWarning(ex, "StarDesk Agent heartbeat cycle failed.");

                // A missing Agent row is recoverable only through a new Owner approval.
                // The DB recovery RPC refuses identities that were explicitly revoked.
                if (config?.IsPaired == true &&
                    string.Equals(ex.Message, "ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED", StringComparison.OrdinalIgnoreCase))
                {
                    try
                    {
                        AgentStorage.BeginPairingRecovery(config);
                        logger.LogWarning("Agent DB pairing is missing. Requesting fresh Owner approval with the existing protected identity.");
                        await RequestEnrollmentAsync(stoppingToken);
                    }
                    catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
                    {
                        break;
                    }
                    catch (Exception recoveryEx)
                    {
                        logger.LogWarning(recoveryEx, "Agent pairing recovery could not be registered.");
                        var denied = recoveryEx.Message.Contains("AGENT_REVOKED", StringComparison.OrdinalIgnoreCase) ||
                                     recoveryEx.Message.Contains("IDENTITY_REJECTED", StringComparison.OrdinalIgnoreCase);
                        if (denied && config is not null)
                        {
                            config.PairCode = "";
                            config.PairCodeHash = "";
                            config.IsRevoked = true;
                            AgentStorage.Save(config);
                        }
                        PublishStatus(denied ? "REVOKED" : "OFFLINE",
                            denied
                                ? "Akses Agent dicabut oleh Owner. Pairing otomatis tidak diizinkan."
                                : "Pemulihan pairing belum terdaftar: " + AgentApiClient.DescribeFailure(recoveryEx),
                            "");
                    }
                }
                else
                {
                    var revoked = ex.Message.Contains("AGENT_REVOKED", StringComparison.OrdinalIgnoreCase) ||
                                  ex.Message.Contains("IDENTITY_REJECTED", StringComparison.OrdinalIgnoreCase);
                    PublishStatus(revoked ? "REVOKED" : "OFFLINE",
                        revoked ? "Akses Agent sudah dicabut. Hubungi Owner untuk pemeriksaan Owner." :
                        "Gateway belum dapat dijangkau: " + AgentApiClient.DescribeFailure(ex),
                        "");
                }
            }

            try { await Task.Delay(TimeSpan.FromSeconds(15), stoppingToken); }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { break; }
        }
    }

    private const string CapturePipeName = "AniGamesReady.StarDeskAgent.Capture.v1";
    private const string MonitorPipeName = "AniGamesReady.StarDeskAgent.Monitor.v1";

    private async Task RunStarDeskCapturePipeAsync(CancellationToken stoppingToken)
    {
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                var security = new PipeSecurity();
                security.SetAccessRuleProtection(true, false);
                security.AddAccessRule(new PipeAccessRule(
                    new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null),
                    PipeAccessRights.FullControl, AccessControlType.Allow));
                security.AddAccessRule(new PipeAccessRule(
                    new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null),
                    PipeAccessRights.FullControl, AccessControlType.Allow));
                security.AddAccessRule(new PipeAccessRule(
                    new SecurityIdentifier(WellKnownSidType.InteractiveSid, null),
                    PipeAccessRights.ReadWrite, AccessControlType.Allow));

                using var pipe = NamedPipeServerStreamAcl.Create(
                    CapturePipeName, PipeDirection.InOut, 1, PipeTransmissionMode.Byte,
                    PipeOptions.Asynchronous, 4096, 4096, security);
                await pipe.WaitForConnectionAsync(stoppingToken);
                using var reader = new StreamReader(pipe, Encoding.UTF8, false, 1024, true);
                using var writer = new StreamWriter(pipe, new UTF8Encoding(false), 1024, true)
                {
                    AutoFlush = true
                };

                try
                {
                    var line = await reader.ReadLineAsync(stoppingToken);
                    if (string.IsNullOrWhiteSpace(line) || line.Length > 4096)
                        throw new InvalidOperationException("STAR_DESK_CAPTURE_REQUEST_INVALID");
                    using var document = JsonDocument.Parse(line);
                    var request = document.RootElement;
                    var action = AgentApiClient.ReadString(request, "action")?.Trim().ToLowerInvariant() ?? "";
                    if (action == "reset_revoked_identity")
                    {
                        if (config is null || !config.IsRevoked)
                            throw new InvalidOperationException("AGENT_IDENTITY_RESET_REQUIRES_REVOKED_STATE");

                        config = AgentStorage.RotateRevokedIdentity(config);
                        status.AgentDeviceId = config.AgentDeviceId;
                        status.LastHeartbeatUtc = null;
                        status.IsPaired = false;
                        status.AgentVersion = Version;
                        status.StarDeskDeviceId = "";
                        status.LastStarDeskSyncUtc = null;
                        PublishStatus("MENUNGGU OWNER",
                            "Identitas Agent baru dibuat. Masukkan kode 8 digit ini pada menu Agent Revoke History & Fallback di Admin.",
                            config.PairCode);
                        await writer.WriteLineAsync(JsonSerializer.Serialize(new
                        {
                            ok = true,
                            agent_device_id = config.AgentDeviceId,
                            pairing_code = config.PairCode,
                            state = "MENUNGGU OWNER"
                        }));
                    }
                    else
                    {
                        if (config?.IsPaired != true || string.IsNullOrWhiteSpace(config.AgentToken))
                            throw new InvalidOperationException("AGENT_PAIRING_REQUIRED");

                    if (action == "pairing_refresh")
                    {
                        var deviceId = AgentApiClient.ReadString(request, "stardesk_device_id")?.Trim() ?? "";
                        var verificationCode = AgentApiClient.ReadString(request, "verification_code")?.Trim().ToUpperInvariant() ?? "";
                        var inviteUrl = AgentApiClient.ReadString(request, "invite_url")?.Trim() ?? "";
                        if (deviceId.Length is < 1 or > 180 ||
                            !System.Text.RegularExpressions.Regex.IsMatch(verificationCode, "^[A-Z0-9]{8}$") ||
                            inviteUrl.Length is < 32 or > 2048)
                            throw new InvalidOperationException("STAR_DESK_THREE_FIELD_CAPTURE_INVALID");

                        var result = await api.RpcAsync("androiddb_v0_agent_sync_stardesk_pairing", new
                        {
                            p_stardesk_device_id = deviceId,
                            p_verification_code = verificationCode,
                            p_invite_url = inviteUrl
                        }, config.AgentToken, stoppingToken);

                        status.StarDeskDeviceId = AgentApiClient.ReadString(result, "stardesk_device_id") ?? deviceId;
                        status.LastStarDeskSyncUtc = DateTimeOffset.UtcNow;
                        PublishStatus("ONLINE", "Agent online. Tiga data StarDesk tersinkron; kode dan link disimpan terenkripsi.");
                        await writer.WriteLineAsync(JsonSerializer.Serialize(new
                        {
                            ok = true,
                            message = "Tiga data StarDesk tersinkron. Data rahasia disimpan terenkripsi di Android DB.",
                            stardesk_device_id = status.StarDeskDeviceId,
                            captured_at = status.LastStarDeskSyncUtc
                        }));
                    }
                    else if (action == "session_event")
                    {
                        var eventType = AgentApiClient.ReadString(request, "event_type")?.Trim().ToLowerInvariant() ?? "";
                        var eventIdText = AgentApiClient.ReadString(request, "event_id") ?? "";
                        if (eventType != "connected" && eventType != "ended" && eventType != "monitor_lost" || !Guid.TryParse(eventIdText, out var eventId))
                            throw new InvalidOperationException("STAR_DESK_SESSION_EVENT_INVALID");

                        var result = await api.RpcAsync("androiddb_v0_agent_stardesk_session_event", new
                        {
                            p_event_type = eventType,
                            p_event_id = eventId
                        }, config.AgentToken, stoppingToken);
                        var sessionStatus = AgentApiClient.ReadString(result, "status") ?? "unknown";
                        PublishStatus("ONLINE", eventType == "connected"
                            ? "Sesi StarDesk terdeteksi. Counter Coin dimulai hanya jika ada reservasi rental yang cocok."
                            : "Sesi StarDesk selesai. Counter Coin dihentikan dan diselesaikan di server.");
                        await writer.WriteLineAsync(JsonSerializer.Serialize(new
                        {
                            ok = true,
                            event_type = eventType,
                            session_status = sessionStatus
                        }));
                    }
                    else if (action == "confirm_stop")
                    {
                        var commandIdText = AgentApiClient.ReadString(request, "command_id") ?? "";
                        var eventIdText = AgentApiClient.ReadString(request, "event_id") ?? "";
                        if (!Guid.TryParse(commandIdText, out var commandId) ||
                            !Guid.TryParse(eventIdText, out var eventId))
                            throw new InvalidOperationException("STAR_DESK_STOP_CONFIRM_INVALID");

                        var confirmation = await api.RpcAsync(
                            "androiddb_v0_agent_confirm_stop",
                            new
                            {
                                p_command_id = commandId,
                                p_event_id = eventId
                            },
                            config.AgentToken,
                            stoppingToken);

                        await writer.WriteLineAsync(JsonSerializer.Serialize(new
                        {
                            ok = true,
                            confirmed = AgentApiClient.ReadBoolean(confirmation, "confirmed"),
                            reason = AgentApiClient.ReadString(confirmation, "reason"),
                            status = AgentApiClient.ReadString(confirmation, "status"),
                            host_state = AgentApiClient.ReadString(confirmation, "host_state"),
                            stop_command_id = AgentApiClient.ReadString(confirmation, "stop_command_id")
                        }));
                    }
                    else
                    {
                        throw new InvalidOperationException("STAR_DESK_PIPE_ACTION_NOT_ALLOWED");
                    }
                    }
                }
                catch (Exception ex) when (ex is not OperationCanceledException)
                {
                    // Do not log the request or any captured verification code.
                    logger.LogWarning("StarDesk UI capture sync failed: {Reason}", ex.Message);
                    var retryAfterSeconds = ex is AgentApiException apiError
                        ? apiError.RetryAfterSeconds
                        : 0;
                    await writer.WriteLineAsync(JsonSerializer.Serialize(new
                    {
                        ok = false,
                        error = ex.Message,
                        retry_after_seconds = retryAfterSeconds
                    }));
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                break;
            }
            catch (Exception ex)
            {
                logger.LogWarning("StarDesk capture pipe listener restarted: {Reason}", ex.Message);
                try { await Task.Delay(TimeSpan.FromSeconds(2), stoppingToken); }
                catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { break; }
            }
        }
    }

    private async Task RunStarDeskMonitorPipeAsync(CancellationToken stoppingToken)
    {
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                var security = new PipeSecurity();
                security.SetAccessRuleProtection(true, false);
                security.AddAccessRule(new PipeAccessRule(
                    new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null),
                    PipeAccessRights.FullControl, AccessControlType.Allow));
                security.AddAccessRule(new PipeAccessRule(
                    new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null),
                    PipeAccessRights.FullControl, AccessControlType.Allow));
                security.AddAccessRule(new PipeAccessRule(
                    new SecurityIdentifier(WellKnownSidType.InteractiveSid, null),
                    PipeAccessRights.ReadWrite, AccessControlType.Allow));

                using var pipe = NamedPipeServerStreamAcl.Create(
                    MonitorPipeName, PipeDirection.InOut, 1, PipeTransmissionMode.Byte,
                    PipeOptions.Asynchronous, 1024, 1024, security);
                await pipe.WaitForConnectionAsync(stoppingToken);
                using var reader = new StreamReader(pipe, Encoding.UTF8, false, 512, true);
                using var writer = new StreamWriter(pipe, new UTF8Encoding(false), 512, true)
                {
                    AutoFlush = true
                };

                try
                {
                    var line = await reader.ReadLineAsync(stoppingToken);
                    if (string.IsNullOrWhiteSpace(line) || line.Length > 512 ||
                        config?.IsPaired != true)
                        throw new InvalidOperationException("STAR_DESK_MONITOR_HEARTBEAT_INVALID");
                    using var document = JsonDocument.Parse(line);
                    var root = document.RootElement;
                    if (!root.TryGetProperty("action", out var action) ||
                        action.GetString() != "monitor_heartbeat")
                        throw new InvalidOperationException("STAR_DESK_MONITOR_HEARTBEAT_INVALID");

                    Interlocked.Exchange(ref lastUiMonitorHeartbeatUtcTicks,
                        DateTimeOffset.UtcNow.UtcDateTime.Ticks);
                    Interlocked.Exchange(ref monitorTimeoutEndSent, 0);

                    // The tray heartbeat is independent from UIA/OCR state detection.
                    // Fetch durable DB stop work here so it survives Service/Tray restarts.
                    var pendingStop = await api.RpcAsync(
                        "androiddb_v0_agent_pending_stop",
                        new { },
                        config.AgentToken,
                        stoppingToken);

                    await writer.WriteLineAsync(JsonSerializer.Serialize(new
                    {
                        ok = true,
                        received_at = DateTimeOffset.UtcNow,
                        stop_session_required = AgentApiClient.ReadBoolean(pendingStop, "stop_session_required"),
                        stop_command_id = AgentApiClient.ReadString(pendingStop, "stop_command_id"),
                        session_id = AgentApiClient.ReadString(pendingStop, "session_id"),
                        stop_reason = AgentApiClient.ReadString(pendingStop, "reason")
                    }));
                }
                catch (Exception ex) when (ex is not OperationCanceledException)
                {
                    logger.LogWarning("StarDesk UI monitor heartbeat rejected: {Reason}", ex.Message);
                    await writer.WriteLineAsync(JsonSerializer.Serialize(new
                    {
                        ok = false,
                        error = "STAR_DESK_MONITOR_HEARTBEAT_REJECTED"
                    }));
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                break;
            }
            catch (Exception ex)
            {
                logger.LogWarning("StarDesk UI monitor pipe restarted: {Reason}", ex.Message);
                try { await Task.Delay(TimeSpan.FromSeconds(2), stoppingToken); }
                catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { break; }
            }
        }
    }

    private async Task RequestEnrollmentAsync(CancellationToken cancellationToken)
    {
        var c = config ?? throw new InvalidOperationException("AGENT_CONFIG_MISSING");
        var result = await api.RpcAsync("androiddb_v0_agent_enroll_request", new
        {
            p_agent_device_id = c.AgentDeviceId,
            p_agent_token_hash = c.AgentTokenHash,
            p_pair_code_hash = c.PairCodeHash,
            p_computer_name = Environment.MachineName,
            p_windows_version = RuntimeInformation.OSDescription,
            p_gpu_name = "GPU belum dideteksi — atur kelas GPU di Admin Owner",
            p_agent_version = Version
        }, null, cancellationToken);

        if (AgentApiClient.ReadBoolean(result, "paired"))
        {
            c.IsPaired = true;
            c.PairCode = "";
            c.PairCodeHash = "";
            AgentStorage.Save(c);
            PublishStatus("MENGHUBUNGKAN SERVER", "Pairing sudah tercatat. Menunggu heartbeat server pertama sebelum menandai Agent ONLINE.");
        }
        else
        {
            PublishStatus("MENUNGGU OWNER", "Masukkan kode 8 digit ini pada menu Agent PC di Admin Android.", c.PairCode);
        }
    }

    private async Task HeartbeatAndRunCommandsAsync(CancellationToken cancellationToken)
    {
        var c = config ?? throw new InvalidOperationException("AGENT_CONFIG_MISSING");
        // Fail closed during each network round-trip; only a valid server heartbeat can release the guard.
        preventSleep = true;
        var result = await api.RpcAsync("androiddb_v0_agent_heartbeat", new
        {
            p_agent_version = Version,
            p_computer_name = Environment.MachineName,
            p_windows_version = RuntimeInformation.OSDescription,
            p_gpu_name = "GPU ditetapkan oleh Owner Admin"
        }, c.AgentToken, cancellationToken);

        if (!AgentApiClient.ReadBoolean(result, "paired"))
            throw new InvalidOperationException("ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED");

        if (result.TryGetProperty("power_guard", out var powerGuard) &&
            powerGuard.ValueKind is JsonValueKind.True or JsonValueKind.False)
            preventSleep = powerGuard.GetBoolean();
        else
            preventSleep = true; // Older or incomplete API response: do not suspend a possibly rented PC.

        status.LastHeartbeatUtc = DateTimeOffset.UtcNow;
        PublishStatus("ONLINE", "Agent terhubung. Heartbeat PC dan Coin meter berjalan terpisah dari sinkronisasi Copy & Share.");

        // Copy & Share synchronization is event-only. The 15s meter tick is separate.
        // It is allowed only while the interactive UI event monitor is still alive.
        var nowUtc = DateTimeOffset.UtcNow;
        var monitorTicks = Interlocked.Read(ref lastUiMonitorHeartbeatUtcTicks);
        var monitorFresh = monitorTicks > 0 &&
            nowUtc - new DateTimeOffset(monitorTicks, TimeSpan.Zero) <= TimeSpan.FromSeconds(30);
        var monitorExpired = monitorTicks > 0
            ? nowUtc - new DateTimeOffset(monitorTicks, TimeSpan.Zero) > TimeSpan.FromSeconds(45)
            : nowUtc - serviceStartedUtc > TimeSpan.FromSeconds(45);

        if (monitorFresh)
        {
            Interlocked.Exchange(ref monitorTimeoutEndSent, 0);
            try
            {
                await api.RpcAsync("androiddb_v0_agent_ui_monitor_heartbeat", new { },
                    c.AgentToken, cancellationToken);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                logger.LogWarning("UI monitor heartbeat belum berhasil: {Reason}", ex.Message);
            }
        }
        else if (monitorExpired && Interlocked.Exchange(ref monitorTimeoutEndSent, 1) == 0)
        {
            try
            {
                // A dead Tray monitor requests a fail-safe STOP, but never settles
                // a connected session. Migration 042 leaves it billable until the
                // Agent confirms that StarDesk is actually disconnected.
                await api.RpcAsync("androiddb_v0_agent_stardesk_session_event", new
                {
                    p_event_type = "monitor_lost",
                    p_event_id = Guid.NewGuid()
                }, c.AgentToken, cancellationToken);
                PublishStatus("ONLINE", "Monitor UI tidak terdeteksi. STOP diminta ke Agent; meter DB tetap berjalan sampai Disconnect dikonfirmasi.");
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                logger.LogWarning("STOP saat monitor offline belum berhasil: {Reason}", ex.Message);
                Interlocked.Exchange(ref monitorTimeoutEndSent, 0);
            }
        }

        // Authoritative Coin meter: tick on every server heartbeat, regardless of
        // OCR/UIA status or the Tray's window-detection result. The DB session row
        // decides whether billing is still active and uses server timestamps.
        try
        {
            var meter = await api.RpcAsync("androiddb_v0_agent_stardesk_session_tick", new
            {
                p_event_id = Guid.NewGuid()
            }, c.AgentToken, cancellationToken);
            if (AgentApiClient.ReadBoolean(meter, "coin_exhausted"))
                PublishStatus("ONLINE", "Coin habis. DB membuat STOP durable; menunggu Agent membuktikan stream StarDesk terputus.");
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning("Coin meter tick belum berhasil: {Reason}", ex.Message);
        }

        if (!result.TryGetProperty("commands", out var commands) || commands.ValueKind != JsonValueKind.Array)
            return;

        foreach (var command in commands.EnumerateArray())
        {
            cancellationToken.ThrowIfCancellationRequested();
            var id = AgentApiClient.ReadString(command, "id");
            var name = AgentApiClient.ReadString(command, "command");
            if (!Guid.TryParse(id, out var commandId) || string.IsNullOrWhiteSpace(name))
                continue;

            await ExecuteCommandAsync(commandId, name, command, cancellationToken);
        }
    }

    private async Task ExecuteCommandAsync(
        Guid commandId, string commandName, JsonElement command, CancellationToken cancellationToken)
    {
        var c = config ?? throw new InvalidOperationException("AGENT_CONFIG_MISSING");
        try
        {
            await api.RpcAsync("androiddb_v0_agent_ack", new
            {
                p_command_id = commandId,
                p_status = "started",
                p_result = "Agent menerima perintah yang diizinkan."
            }, c.AgentToken, cancellationToken);

            // A new Coin/Remote session may have started after Admin queued the command.
            // Recheck the latest server power_guard immediately before any suspend action.
            if (preventSleep && commandName is "sleep" or "hibernate")
                throw new InvalidOperationException("ANDROIDDB_V0_AGENT_POWER_GUARD_ACTIVE");

            var result = await WindowsCommandExecutor.ExecuteAsync(commandName, command, cancellationToken);
            await api.RpcAsync("androiddb_v0_agent_ack", new
            {
                p_command_id = commandId,
                p_status = "completed",
                p_result = result
            }, c.AgentToken, cancellationToken);
            logger.LogInformation("Agent command {CommandId} finished: {Command}", commandId, commandName);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Agent command {CommandId} failed.", commandId);
            try
            {
                await api.RpcAsync("androiddb_v0_agent_ack", new
                {
                    p_command_id = commandId,
                    p_status = "failed",
                    p_result = ex.Message
                }, c.AgentToken, cancellationToken);
            }
            catch (Exception ackEx)
            {
                logger.LogError(ackEx, "Could not send failed acknowledgement for {CommandId}.", commandId);
            }
        }
    }

    private void RunPowerGuard(CancellationToken stoppingToken)
    {
        bool? lastApplied = null;
        try
        {
            // SetThreadExecutionState is thread-affined. Keep this dedicated thread alive
            // and refresh the request every 10 seconds while a server session is active.
            while (!stoppingToken.IsCancellationRequested)
            {
                var holdAwake = preventSleep;
                var flags = EsContinuous | (holdAwake ? EsSystemRequired : 0u);
                var result = SetThreadExecutionState(flags);
                if (result == 0)
                {
                    logger.LogWarning("Windows power guard update failed: {Win32Error}", Marshal.GetLastWin32Error());
                    lastApplied = null;
                }
                else if (lastApplied != holdAwake)
                {
                    logger.LogInformation("Windows power guard changed: {Mode}",
                        holdAwake ? "hold-awake for active/unknown server state" : "allow configured idle Sleep/Hibernate");
                    lastApplied = holdAwake;
                }

                stoppingToken.WaitHandle.WaitOne(TimeSpan.FromSeconds(10));
            }
        }
        finally
        {
            // Release only this Service thread's execution-state request at shutdown.
            SetThreadExecutionState(EsContinuous);
        }
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint SetThreadExecutionState(uint executionState);

    private void PublishStatus(string state, string message, string? pairingCode = null)
    {
        status.State = state;
        status.Message = message;
        status.PairingCode = pairingCode ?? (config?.IsPaired == true ? "" : config?.PairCode ?? "");
        status.IsPaired = config?.IsPaired == true;
        status.AgentDeviceId = config?.AgentDeviceId ?? status.AgentDeviceId;
        status.AgentVersion = Version;
        try { AgentStorage.WriteStatus(status); }
        catch (Exception ex) { logger.LogError(ex, "Cannot write tray status."); }
    }
}

internal static class WindowsCommandExecutor
{
    public static async Task<string> ExecuteAsync(
        string command, JsonElement envelope, CancellationToken cancellationToken)
    {
        return command switch
        {
            "message" => await SendMessageAsync(envelope, cancellationToken),
            "logoff" => LogoffInteractiveSessions(),
            "restart" => await SchedulePowerActionAsync(restart: true, cancellationToken),
            "shutdown" => await SchedulePowerActionAsync(restart: false, cancellationToken),
            "sleep" => SleepWindows(),
            "hibernate" => HibernateWindows(),
            "power_policy" => await ApplyPowerPolicyAsync(envelope, cancellationToken),
            _ => throw new InvalidOperationException("AGENT_COMMAND_NOT_ALLOWED")
        };
    }

    [DllImport("PowrProf.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetSuspendState(
        [MarshalAs(UnmanagedType.U1)] bool hibernate,
        [MarshalAs(UnmanagedType.U1)] bool forceCritical,
        [MarshalAs(UnmanagedType.U1)] bool disableWakeEvent);

    private static string SleepWindows()
    {
        // False selects Sleep (not Hibernate); Windows returns from this call after resume.
        if (!SetSuspendState(hibernate: false, forceCritical: false, disableWakeEvent: false))
            throw new InvalidOperationException("WINDOWS_SLEEP_REJECTED_" + Marshal.GetLastWin32Error());
        return "Windows telah bangun kembali setelah perintah Sleep; Agent mengonfirmasi penyelesaian.";
    }

    private static string HibernateWindows()
    {
        if (!SetSuspendState(hibernate: true, forceCritical: false, disableWakeEvent: false))
            throw new InvalidOperationException("WINDOWS_HIBERNATE_REJECTED_" + Marshal.GetLastWin32Error());
        return "Windows telah bangun kembali dari Hibernate; Agent mengonfirmasi penyelesaian.";
    }

    private static async Task<string> ApplyPowerPolicyAsync(
        JsonElement envelope, CancellationToken cancellationToken)
    {
        if (!envelope.TryGetProperty("payload", out var payload) ||
            payload.ValueKind != JsonValueKind.Object ||
            !payload.TryGetProperty("sleep_after_minutes", out var sleepValue) ||
            !sleepValue.TryGetInt32(out var sleepMinutes) ||
            !payload.TryGetProperty("hibernate_after_minutes", out var hibernateValue) ||
            !hibernateValue.TryGetInt32(out var hibernateMinutes) ||
            sleepMinutes is < 0 or > 1440 ||
            hibernateMinutes is < 0 or > 10080 ||
            (hibernateMinutes > 0 && sleepMinutes == 0))
            throw new InvalidOperationException("AGENT_POWER_POLICY_INVALID");

        var exe = Path.Combine(Environment.SystemDirectory, "powercfg.exe");
        async Task RunPowerCfgAsync(params string[] arguments)
        {
            var start = new System.Diagnostics.ProcessStartInfo(exe)
            {
                UseShellExecute = false,
                CreateNoWindow = true
            };
            foreach (var argument in arguments)
                start.ArgumentList.Add(argument);

            using var process = System.Diagnostics.Process.Start(start)
                ?? throw new InvalidOperationException("WINDOWS_POWERCFG_START_FAILED");
            await process.WaitForExitAsync(cancellationToken);
            if (process.ExitCode != 0)
                throw new InvalidOperationException("WINDOWS_POWERCFG_REJECTED_" + process.ExitCode);
        }

        // Hibernate must be available before setting its timeout. Zero disables that timer.
        if (hibernateMinutes > 0)
            await RunPowerCfgAsync("/hibernate", "on");

        var sleepText = sleepMinutes.ToString(System.Globalization.CultureInfo.InvariantCulture);
        var hibernateText = hibernateMinutes.ToString(System.Globalization.CultureInfo.InvariantCulture);
        await RunPowerCfgAsync("/change", "standby-timeout-ac", sleepText);
        await RunPowerCfgAsync("/change", "standby-timeout-dc", sleepText);
        await RunPowerCfgAsync("/change", "hibernate-timeout-ac", hibernateText);
        await RunPowerCfgAsync("/change", "hibernate-timeout-dc", hibernateText);

        return $"Power policy tersimpan: Sleep setelah {sleepMinutes} menit idle; Hibernate {hibernateMinutes} menit setelah PC masuk Sleep. Nilai 0 menonaktifkan timer terkait.";
    }

    private static async Task<string> SendMessageAsync(JsonElement envelope, CancellationToken cancellationToken)
    {
        if (!envelope.TryGetProperty("payload", out var payload) ||
            !payload.TryGetProperty("message", out var value))
            throw new InvalidOperationException("AGENT_MESSAGE_EMPTY");
        var message = (value.GetString() ?? "").Trim();
        message = new string(message.Where(ch => !char.IsControl(ch)).Take(240).ToArray());
        if (message.Length == 0) throw new InvalidOperationException("AGENT_MESSAGE_EMPTY");

        var exe = Path.Combine(Environment.SystemDirectory, "msg.exe");
        var start = new System.Diagnostics.ProcessStartInfo(exe)
        {
            UseShellExecute = false,
            CreateNoWindow = true
        };
        start.ArgumentList.Add("/TIME:60");
        start.ArgumentList.Add("*");
        start.ArgumentList.Add(message);
        using var process = System.Diagnostics.Process.Start(start)
            ?? throw new InvalidOperationException("WINDOWS_MESSAGE_START_FAILED");
        await process.WaitForExitAsync(cancellationToken);
        if (process.ExitCode != 0)
            throw new InvalidOperationException("WINDOWS_MESSAGE_DELIVERY_FAILED");
        return "Pesan diterima oleh msg.exe untuk sesi Windows aktif. Tampilan di layar pengguna tidak dapat diverifikasi.";
    }

    private static string LogoffInteractiveSessions()
    {
        if (!WTSEnumerateSessions(IntPtr.Zero, 0, 1, out var buffer, out var count))
            throw new InvalidOperationException("WINDOWS_SESSION_ENUMERATION_FAILED");

        try
        {
            var size = Marshal.SizeOf<WtsSessionInfo>();
            var loggedOff = 0;
            var errors = 0;
            for (var i = 0; i < count; i++)
            {
                var item = Marshal.PtrToStructure<WtsSessionInfo>(IntPtr.Add(buffer, i * size));
                if (item.SessionId <= 0 || item.State != WtsConnectState.Active) continue;
                if (WTSLogoffSession(IntPtr.Zero, item.SessionId, false))
                    loggedOff++;
                else
                    errors++;
            }
            if (loggedOff == 0 && errors == 0)
                throw new InvalidOperationException("NO_ACTIVE_WINDOWS_USER_SESSION");
            if (loggedOff == 0)
                throw new InvalidOperationException("WINDOWS_LOGOFF_REJECTED");
            return $"Logoff dikirim ke {loggedOff} sesi Windows aktif tanpa force-close.";
        }
        finally
        {
            WTSFreeMemory(buffer);
        }
    }

    private static async Task<string> SchedulePowerActionAsync(bool restart, CancellationToken cancellationToken)
    {
        var exe = Path.Combine(Environment.SystemDirectory, "shutdown.exe");
        var start = new System.Diagnostics.ProcessStartInfo(exe)
        {
            UseShellExecute = false,
            CreateNoWindow = true
        };
        start.ArgumentList.Add(restart ? "/r" : "/s");
        start.ArgumentList.Add("/t");
        start.ArgumentList.Add("10");
        start.ArgumentList.Add("/c");
        start.ArgumentList.Add(restart
            ? "Restart diminta oleh Ani Games Ready Owner"
            : "Shutdown diminta oleh Ani Games Ready Owner");

        using var process = System.Diagnostics.Process.Start(start)
            ?? throw new InvalidOperationException("WINDOWS_POWER_ACTION_START_FAILED");
        await process.WaitForExitAsync(cancellationToken);
        if (process.ExitCode != 0)
            throw new InvalidOperationException("WINDOWS_POWER_ACTION_REJECTED");
        return (restart ? "Restart" : "Shutdown") +
               " diterima Windows dan dijadwalkan 10 detik. Tidak menggunakan opsi force-close aplikasi.";
    }

    private enum WtsConnectState
    {
        Active = 0, Connected, ConnectQuery, Shadow, Disconnected,
        Idle, Listen, Reset, Down, Init
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct WtsSessionInfo
    {
        public int SessionId;
        public IntPtr StationName;
        public WtsConnectState State;
    }

    [DllImport("wtsapi32.dll", EntryPoint = "WTSEnumerateSessionsW", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool WTSEnumerateSessions(
        IntPtr server, int reserved, int version, out IntPtr sessionInfo, out int count);

    [DllImport("wtsapi32.dll", SetLastError = true)]
    private static extern bool WTSLogoffSession(IntPtr server, int sessionId, bool wait);

    [DllImport("wtsapi32.dll")]
    private static extern void WTSFreeMemory(IntPtr memory);
}
