using System.Runtime.InteropServices;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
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
    private const string Version = "0.3.19";
    private readonly StarDeskNetworkMonitor starDeskNetworkMonitor = new(logger);
    private StarDeskNetworkSnapshot? latestStarDeskNetworkSnapshot;
    private long latestStarDeskNetworkSnapshotTick64;
    private const uint EsContinuous = 0x80000000;
    private const uint EsSystemRequired = 0x00000001;
    // DB androiddb_v0_agent_ack validates p_result at 1,000 characters.
    // Leave headroom for Unicode normalization/serialization and always bound
    // both success and failure telemetry before the RPC is sent.
    private const int MaxAgentAckResultChars = 900;
    private volatile bool preventSleep = true;
    private volatile bool powerGuardKnown;
    private volatile bool powerPolicyKnown;
    private volatile bool powerPolicyAppliedKnown;
    private volatile bool foregroundFullscreen;
    private int appliedSleepAfterMinutes = -1;
    private int appliedHibernateAfterMinutes = -1;
    private volatile string latestUiSessionState = "UNKNOWN";
    private int sleepAfterMinutes;
    private int hibernateAfterMinutes;
    private long powerPolicyReceivedTick64;
    private long lastPowerMonitorHeartbeatTick64;
    private long lastInputActivityTick64;
    private long lastUiSessionStateTick64;
    private long powerEligibilitySinceTick64;
    private long powerSuspendCooldownUntilTick64;
    private int idleSuspendInProgress;
    // One suspend per idle cycle. After Sleep/Hibernate the counter stays off until
    // there is new evidence: real input, a rental, or an Admin policy change.
    private readonly object powerLatchLock = new();
    private bool powerLatched;
    private long powerLatchTick64;
    private string powerLatchPolicyKey = "";
    private string powerPolicyKey = "";
    private AgentConfig? config;
    private AgentStatus status = new();
    private DateTimeOffset serviceStartedUtc = DateTimeOffset.UtcNow;
    private long lastUiMonitorHeartbeatUtcTicks;
    private int monitorTimeoutEndSent;
    private DateTimeOffset nextWolNetworkUpdateUtc = DateTimeOffset.MinValue;
    private DateTimeOffset nextWolStatusPollUtc = DateTimeOffset.MinValue;
    private sealed record PendingStopSnapshot(string CommandId, string? SessionId, string Reason);
    private readonly object pendingStopCacheLock = new();
    private PendingStopSnapshot? pendingStopCache;
    private DateTimeOffset? nextCoinStopAtUtc;
    private string? cachedActiveCoinSessionId;
    private string cachedSessionHostState = "unknown";
    private DateTimeOffset? cachedSessionContextUpdatedUtc;
    private decimal? cachedCoinBalance;
    private DateTimeOffset? cachedCoinBalanceUpdatedUtc;
    private string? cachedCoinMeterSessionId;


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
        _ = starDeskNetworkMonitor.RunAsync(stoppingToken);

        while (!stoppingToken.IsCancellationRequested)
        {
            var nextCycleDelay = TimeSpan.FromSeconds(15);
            try
            {
                if (config is null) throw new InvalidOperationException("AGENT_CONFIG_MISSING");
                if (config.IsRevoked)
                    PublishStatus("REVOKED", "Akses Agent dicabut oleh Owner. Pairing otomatis dinonaktifkan.");
                else if (!config.IsPaired)
                    await RequestEnrollmentAsync(stoppingToken);
                else
                {
                    await HeartbeatAndRunCommandsAsync(stoppingToken);
                    nextCycleDelay = GetNextHeartbeatDelay();
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                break;
            }
            catch (Exception ex)
            {
                // Keep the ordinary retry backoff if the gateway/DB is unavailable.
                // A near-zero projected end must not create a one-second retry storm.
                nextCycleDelay = TimeSpan.FromSeconds(15);
                preventSleep = true;
                powerGuardKnown = false;
                powerPolicyKnown = false;
                ResetPowerEligibility();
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

            try { await Task.Delay(nextCycleDelay, stoppingToken); }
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

                    if (action == "wol_relay_pair")
                    {
                        var pairCode = AgentApiClient.ReadString(request, "pair_code")?.Trim().ToUpperInvariant() ?? "";
                        if (!System.Text.RegularExpressions.Regex.IsMatch(pairCode, "^[A-F0-9]{8}$"))
                            throw new InvalidOperationException("WOL_RELAY_PAIR_CODE_INVALID");
                        var result = await api.RpcAsync("androiddb_v0_agent_pair_wol_relay",
                            new { p_pair_code = pairCode }, config.AgentToken, stoppingToken);
                        status.WolRelayId = AgentApiClient.ReadString(result, "relay_id") ?? "";
                        status.WolRelayName = AgentApiClient.ReadString(result, "relay_name") ?? "";
                        status.WolRelayStatus = AgentApiClient.ReadString(result, "relay_status") ?? "offline";
                        PublishStatus("ONLINE", "WoL Relay terpasang: " + status.WolRelayName +
                            ". PC ini akan menggunakan relay tersebut secara eksplisit.");
                        await writer.WriteLineAsync(JsonSerializer.Serialize(new
                        {
                            ok = true, relay_id = status.WolRelayId,
                            relay_name = status.WolRelayName,
                            relay_status = status.WolRelayStatus, paired = true
                        }));
                    }
                    else if (action == "wol_relay_unpair")
                    {
                        var result = await api.RpcAsync("androiddb_v0_agent_unpair_wol_relay", new { },
                            config.AgentToken, stoppingToken);
                        status.WolRelayId = "";
                        status.WolRelayName = "";
                        status.WolRelayStatus = "";
                        PublishStatus("ONLINE", "Binding WoL Relay PC ini sudah dilepas.");
                        await writer.WriteLineAsync(JsonSerializer.Serialize(new
                        {
                            ok = true, unpaired = AgentApiClient.ReadBoolean(result, "unpaired")
                        }));
                    }
                    else if (action == "pairing_refresh")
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
                    else if (action == "session_context_probe")
                    {
                        // Read the last DB context received through the ordinary pulse.
                        // This local pipe action does not issue another HTTP request or write to DB.
                        string? activeSessionId;
                        string hostState;
                        PendingStopSnapshot? pending;
                        DateTimeOffset? contextUpdatedUtc;
                        decimal? coinBalance;
                        DateTimeOffset? coinBalanceUpdatedUtc;
                        string? coinMeterSessionId;
                        DateTimeOffset? projectedEndUtc;
                        lock (pendingStopCacheLock)
                        {
                            activeSessionId = cachedActiveCoinSessionId;
                            hostState = cachedSessionHostState;
                            pending = pendingStopCache;
                            contextUpdatedUtc = cachedSessionContextUpdatedUtc;
                            coinBalance = cachedCoinBalance;
                            coinBalanceUpdatedUtc = cachedCoinBalanceUpdatedUtc;
                            coinMeterSessionId = cachedCoinMeterSessionId;
                            projectedEndUtc = nextCoinStopAtUtc;
                        }

                        var contextAge = contextUpdatedUtc.HasValue
                            ? DateTimeOffset.UtcNow - contextUpdatedUtc.Value
                            : TimeSpan.MaxValue;
                        var cacheFresh = contextAge >= TimeSpan.Zero &&
                            contextAge <= TimeSpan.FromSeconds(45);
                        await writer.WriteLineAsync(JsonSerializer.Serialize(new
                        {
                            ok = true,
                            cache_fresh = cacheFresh,
                            active_coin_session_id = activeSessionId,
                            stop_session_required = pending is not null,
                            stop_command_id = pending?.CommandId,
                            session_id = pending?.SessionId,
                            stop_reason = pending?.Reason,
                            host_state = hostState,
                            coin_balance = coinBalance,
                            coin_balance_updated_utc = coinBalanceUpdatedUtc,
                            coin_meter_session_id = coinMeterSessionId,
                            projected_end_at_local = projectedEndUtc,
                            user_id = (string?)null
                        }));
                    }
                    else if (action == "session_guard_probe")
                    {
                        var context = await api.RpcAsync(
                            "androiddb_v0_agent_session_context",
                            new { },
                            config.AgentToken,
                            stoppingToken);
                        UpdatePendingStopCache(context);

                        if (AgentApiClient.ReadBoolean(context, "stop_session_required"))
                        {
                            var pending = GetPendingStopCache();
                            await writer.WriteLineAsync(JsonSerializer.Serialize(new
                            {
                                ok = true,
                                authorized = false,
                                stop_session_required = pending is not null,
                                stop_command_id = pending?.CommandId,
                                session_id = pending?.SessionId,
                                reason = pending?.Reason ?? "database_stop",
                                host_state = AgentApiClient.ReadString(context, "host_state")
                            }));
                        }
                        else
                        {
                            var activeSessionId = AgentApiClient.ReadString(context, "active_coin_session_id");
                            if (!string.IsNullOrWhiteSpace(activeSessionId))
                            {
                                await writer.WriteLineAsync(JsonSerializer.Serialize(new
                                {
                                    ok = true,
                                    authorized = true,
                                    stop_session_required = false,
                                    session_id = activeSessionId,
                                    host_state = AgentApiClient.ReadString(context, "host_state")
                                }));
                            }
                            else
                            {
                                // The UI shows an external controller, but DB has no
                                // active Coin binding. Reuse the server's existing
                                // CONNECTED validator: it starts a valid reservation
                                // or queues a durable STOP for an unregistered stream.
                                var eventIdText = AgentApiClient.ReadString(request, "event_id") ?? "";
                                if (!Guid.TryParse(eventIdText, out var eventId))
                                    throw new InvalidOperationException("STAR_DESK_SESSION_GUARD_EVENT_INVALID");

                                var connected = await api.RpcAsync(
                                    "androiddb_v0_agent_stardesk_session_event",
                                    new { p_event_type = "connected", p_event_id = eventId },
                                    config.AgentToken,
                                    stoppingToken);
                                UpdatePendingStopCache(connected);

                                var refreshed = await api.RpcAsync(
                                    "androiddb_v0_agent_session_context",
                                    new { },
                                    config.AgentToken,
                                    stoppingToken);
                                UpdatePendingStopCache(refreshed);
                                var pending = GetPendingStopCache();
                                var refreshedSessionId = AgentApiClient.ReadString(refreshed, "active_coin_session_id");
                                var authorized = !string.IsNullOrWhiteSpace(refreshedSessionId) && pending is null;

                                await writer.WriteLineAsync(JsonSerializer.Serialize(new
                                {
                                    ok = true,
                                    authorized,
                                    stop_session_required = pending is not null,
                                    stop_command_id = pending?.CommandId,
                                    session_id = pending?.SessionId ?? refreshedSessionId ??
                                        AgentApiClient.ReadString(connected, "session_id"),
                                    reason = pending?.Reason ?? AgentApiClient.ReadString(connected, "reason"),
                                    host_state = AgentApiClient.ReadString(refreshed, "host_state")
                                }));
                            }
                        }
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
                        JsonElement? refreshedContext = null;
                        if (eventType == "ended")
                        {
                            // Do not clear the panel/session cache from an HTTP success alone.
                            // Refresh the DB context once and clear only after the server reports
                            // no active Coin session and no durable STOP remaining.
                            refreshedContext = await api.RpcAsync(
                                "androiddb_v0_agent_session_context", new { }, config.AgentToken, stoppingToken);
                            UpdatePendingStopCache(refreshedContext.Value);
                        }

                        var activeSessionAfterEvent = refreshedContext.HasValue
                            ? AgentApiClient.ReadString(refreshedContext.Value, "active_coin_session_id")
                            : AgentApiClient.ReadString(result, "active_coin_session_id");
                        var stopAfterEvent = refreshedContext.HasValue
                            ? AgentApiClient.ReadBoolean(refreshedContext.Value, "stop_session_required")
                            : AgentApiClient.ReadBoolean(result, "stop_session_required");
                        var hostAfterEvent = refreshedContext.HasValue
                            ? AgentApiClient.ReadString(refreshedContext.Value, "host_state")
                            : AgentApiClient.ReadString(result, "host_state");
                        var terminationStatus = AgentApiClient.ReadString(result, "termination_status");
                        var terminationConfirmed =
                            string.Equals(sessionStatus, "ended", StringComparison.OrdinalIgnoreCase) &&
                            string.Equals(terminationStatus, "confirmed", StringComparison.OrdinalIgnoreCase);
                        var cleanDatabaseContext =
                            string.IsNullOrWhiteSpace(activeSessionAfterEvent) &&
                            !stopAfterEvent &&
                            string.Equals(hostAfterEvent, "idle", StringComparison.OrdinalIgnoreCase);

                        // The live post-event DB context is authoritative. If another
                        // trigger already ended this rental, an idempotent/ignored ENDED
                        // response must still converge to success when no active rental
                        // or durable STOP remains and the host is IDLE.
                        var dbClean = eventType == "ended" && cleanDatabaseContext;

                        if (dbClean)
                        {
                            lock (pendingStopCacheLock)
                            {
                                cachedActiveCoinSessionId = null;
                                nextCoinStopAtUtc = null;
                                cachedSessionHostState = "idle";
                                cachedSessionContextUpdatedUtc = DateTimeOffset.UtcNow;
                                cachedCoinMeterSessionId = null;
                                cachedCoinBalance = null;
                                cachedCoinBalanceUpdatedUtc = null;
                            }
                        }

                        PublishStatus("ONLINE", eventType == "connected"
                            ? "Sesi StarDesk terdeteksi. Counter Coin dimulai hanya jika ada reservasi rental yang cocok."
                            : dbClean
                                ? "Sesi StarDesk selesai. Coin dan status sesi telah dikonfirmasi bersih oleh database."
                                : "Sesi StarDesk dihentikan secara lokal; menunggu konfirmasi final database.");
                        await writer.WriteLineAsync(JsonSerializer.Serialize(new
                        {
                            ok = true,
                            event_type = eventType,
                            session_status = sessionStatus,
                            ignored = AgentApiClient.ReadBoolean(result, "ignored"),
                            reason = AgentApiClient.ReadString(result, "reason"),
                            termination_status = AgentApiClient.ReadString(result, "termination_status"),
                            termination_confirmed = terminationConfirmed,
                            host_state = hostAfterEvent,
                            active_coin_session_id = activeSessionAfterEvent,
                            stop_session_required = stopAfterEvent,
                            db_clean = dbClean,
                            session_id = AgentApiClient.ReadString(result, "session_id")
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

                        var stopConfirmed = AgentApiClient.ReadBoolean(confirmation, "confirmed");

                        // Always re-read the authoritative context. This also handles
                        // duplicate STOP callers whose command was confirmed by another
                        // trigger while they were waiting in the local termination queue.
                        var refreshedStopContext = await api.RpcAsync(
                            "androiddb_v0_agent_session_context", new { }, config.AgentToken, stoppingToken);
                        UpdatePendingStopCache(refreshedStopContext);

                        var noActiveSession = string.IsNullOrWhiteSpace(
                            AgentApiClient.ReadString(refreshedStopContext, "active_coin_session_id"));
                        var noPendingStop = !AgentApiClient.ReadBoolean(
                            refreshedStopContext, "stop_session_required");
                        var hostIdle = string.Equals(
                            AgentApiClient.ReadString(refreshedStopContext, "host_state"),
                            "idle", StringComparison.OrdinalIgnoreCase);
                        var dbClean = noActiveSession && noPendingStop && hostIdle;

                        if (dbClean)
                        {
                            lock (pendingStopCacheLock)
                            {
                                pendingStopCache = null;
                                nextCoinStopAtUtc = null;
                                cachedActiveCoinSessionId = null;
                                cachedSessionHostState = "idle";
                                cachedSessionContextUpdatedUtc = DateTimeOffset.UtcNow;
                                cachedCoinMeterSessionId = null;
                                cachedCoinBalance = null;
                                cachedCoinBalanceUpdatedUtc = null;
                            }
                        }

                        await writer.WriteLineAsync(JsonSerializer.Serialize(new
                        {
                            ok = true,
                            // A clean live DB context is also a valid confirmation when a
                            // competing trigger already completed the exact stop command.
                            confirmed = stopConfirmed || dbClean,
                            db_clean = dbClean,
                            reason = AgentApiClient.ReadString(confirmation, "reason"),
                            status = AgentApiClient.ReadString(confirmation, "status"),
                            host_state = AgentApiClient.ReadString(refreshedStopContext, "host_state"),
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

                    var monitorNowTick64 = Environment.TickCount64;
                    Interlocked.Exchange(ref lastUiMonitorHeartbeatUtcTicks,
                        DateTimeOffset.UtcNow.UtcDateTime.Ticks);
                    Interlocked.Exchange(ref lastPowerMonitorHeartbeatTick64, monitorNowTick64);
                    Interlocked.Exchange(ref monitorTimeoutEndSent, 0);

                    // The Tray reports its session-local LastInputInfo age and the
                    // latest bounded StarDesk UIA/OCR state. The Service owns the
                    // authoritative countdown and validates DB/power guards itself.
                    if (root.TryGetProperty("idle_ms", out var idleValue) &&
                        idleValue.ValueKind == JsonValueKind.Number &&
                        idleValue.TryGetInt64(out var idleMilliseconds) &&
                        idleMilliseconds >= 0 && idleMilliseconds <= 7L * 24 * 60 * 60 * 1000)
                    {
                        var candidateInputTick = Math.Max(0, monitorNowTick64 - idleMilliseconds);
                        var previousInputTick = Interlocked.Read(ref lastInputActivityTick64);
                        if (previousInputTick == 0 || candidateInputTick > previousInputTick)
                            Interlocked.Exchange(ref lastInputActivityTick64, candidateInputTick);
                    }
                    else
                    {
                        Interlocked.Exchange(ref lastInputActivityTick64, 0);
                    }

                    var stateText = AgentApiClient.ReadString(root, "remote_session_state")?.Trim().ToUpperInvariant() ?? "UNKNOWN";
                    var stateAge = root.TryGetProperty("remote_session_state_age_ms", out var stateAgeValue) &&
                        stateAgeValue.ValueKind == JsonValueKind.Number && stateAgeValue.TryGetInt64(out var parsedAge)
                        ? parsedAge : long.MaxValue;
                    if (stateText is "ACTIVE" or "IDLE" && stateAge is >= 0 and <= 30_000)
                    {
                        latestUiSessionState = stateText;
                        Interlocked.Exchange(ref lastUiSessionStateTick64,
                            Math.Max(0, monitorNowTick64 - stateAge));
                    }
                    else
                    {
                        latestUiSessionState = "UNKNOWN";
                        Interlocked.Exchange(ref lastUiSessionStateTick64, monitorNowTick64);
                    }

                    foregroundFullscreen = AgentApiClient.ReadBoolean(root, "fullscreen_foreground");
                    if (latestUiSessionState != "IDLE" || foregroundFullscreen)
                        ResetPowerEligibility();

                    // STOP is fetched once with the regular DB pulse and cached in
                    // this Windows Service. This local pipe is fast and does not add
                    // one Cloudflare/DB request per Tray poll.
                    var pendingStop = GetPendingStopCache();
                    var serverNetwork = starDeskNetworkMonitor.ReadSnapshot();
                    Volatile.Write(ref latestStarDeskNetworkSnapshot, serverNetwork);
                    Interlocked.Exchange(ref latestStarDeskNetworkSnapshotTick64, Environment.TickCount64);

                    await writer.WriteLineAsync(JsonSerializer.Serialize(new
                    {
                        ok = true,
                        received_at = DateTimeOffset.UtcNow,
                        stop_session_required = pendingStop is not null,
                        stop_command_id = pendingStop?.CommandId,
                        session_id = pendingStop?.SessionId,
                        stop_reason = pendingStop?.Reason,
                        server_process_running = serverNetwork.ServerProcessRunning,
                        server_process_count = serverNetwork.ServerProcessCount,
                        server_network_state = serverNetwork.State,
                        server_network_etw_available = serverNetwork.EtwAvailable,
                        server_network_low_ms = serverNetwork.LowNetworkDurationMilliseconds,
                        server_process_missing_ms = serverNetwork.ProcessMissingMilliseconds,
                        server_network_rx_bps = serverNetwork.ReceivedBytesPerSecond,
                        server_network_tx_bps = serverNetwork.SentBytesPerSecond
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

    private async Task RefreshWolRelayStatusAsync(string agentToken, CancellationToken cancellationToken)
    {
        try
        {
            var result = await api.RpcAsync("androiddb_v0_agent_wol_relay_status", new { }, agentToken, cancellationToken);
            if (AgentApiClient.ReadBoolean(result, "paired"))
            {
                status.WolRelayId = AgentApiClient.ReadString(result, "relay_id") ?? "";
                status.WolRelayName = AgentApiClient.ReadString(result, "relay_name") ?? "";
                status.WolRelayStatus = AgentApiClient.ReadString(result, "relay_status") ?? "offline";
            }
            else
            {
                status.WolRelayId = "";
                status.WolRelayName = "";
                status.WolRelayStatus = "";
            }
            try { AgentStorage.WriteStatus(status); }
            catch (Exception ex) { logger.LogWarning("WoL relay status cache write failed: {Reason}", ex.Message); }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { throw; }
        catch (Exception ex)
        {
            logger.LogWarning("WoL relay status refresh skipped: {Reason}", ex.Message);
        }
    }

    private async Task RefreshWolNetworkAsync(string agentToken, CancellationToken cancellationToken)
    {
        try
        {
            var network = DetectWolNetwork();
            if (network is null) return;
            await api.RpcAsync("androiddb_v0_agent_update_wol_network", new
            {
                p_mac_address = network.Value.MacAddress,
                p_broadcast_address = network.Value.BroadcastAddress,
                p_udp_port = 9
            }, agentToken, cancellationToken);
            logger.LogInformation("WoL target network metadata refreshed for the paired PC.");
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { throw; }
        catch (Exception ex)
        {
            logger.LogWarning("WoL target network refresh skipped: {Reason}", ex.Message);
        }
    }

    private static (string MacAddress, string BroadcastAddress)? DetectWolNetwork()
    {
        var adapters = NetworkInterface.GetAllNetworkInterfaces()
            .Where(n => n.OperationalStatus == OperationalStatus.Up &&
                (n.NetworkInterfaceType == NetworkInterfaceType.Ethernet ||
                 n.NetworkInterfaceType == NetworkInterfaceType.Wireless80211))
            .OrderBy(n => n.NetworkInterfaceType == NetworkInterfaceType.Ethernet ? 0 : 1);
        foreach (var adapter in adapters)
        {
            var macBytes = adapter.GetPhysicalAddress().GetAddressBytes();
            if (macBytes.Length != 6 || (macBytes[0] & 1) != 0 || macBytes.All(b => b == 0)) continue;
            var mac = string.Join(":", macBytes.Select(b => b.ToString("X2")));
            var properties = adapter.GetIPProperties();
            if (!properties.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork)) continue;
            foreach (var address in properties.UnicastAddresses)
            {
                if (address.Address.AddressFamily != AddressFamily.InterNetwork ||
                    address.IPv4Mask is null || !IsPrivateIpv4(address.Address)) continue;
                var ip = address.Address.GetAddressBytes();
                var mask = address.IPv4Mask.GetAddressBytes();
                if (ip.Length != 4 || mask.Length != 4) continue;
                var broadcast = new byte[4];
                for (var i = 0; i < 4; i++) broadcast[i] = (byte)(ip[i] | (~mask[i] & 0xFF));
                return (mac, new IPAddress(broadcast).ToString());
            }
        }
        return null;
    }

    private static bool IsPrivateIpv4(IPAddress address)
    {
        var bytes = address.GetAddressBytes();
        if (bytes.Length != 4) return false;
        return bytes[0] == 10 ||
            (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
            (bytes[0] == 192 && bytes[1] == 168);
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

        // Keep the existing 15s service cadence and the same monitor lease policy.
        // The server batches heartbeat, UI-monitor lease, monitor_lost and Coin tick
        // into one authenticated HTTP request while executing the existing DB RPCs
        // in the same order as before.
        var nowUtc = DateTimeOffset.UtcNow;
        var monitorTicks = Interlocked.Read(ref lastUiMonitorHeartbeatUtcTicks);
        var monitorFresh = monitorTicks > 0 &&
            nowUtc - new DateTimeOffset(monitorTicks, TimeSpan.Zero) <= TimeSpan.FromSeconds(30);
        var monitorExpired = monitorTicks > 0
            ? nowUtc - new DateTimeOffset(monitorTicks, TimeSpan.Zero) > TimeSpan.FromSeconds(45)
            : nowUtc - serviceStartedUtc > TimeSpan.FromSeconds(45);

        if (monitorFresh)
            Interlocked.Exchange(ref monitorTimeoutEndSent, 0);

        var sendMonitorLost = !monitorFresh &&
            monitorExpired &&
            Interlocked.Exchange(ref monitorTimeoutEndSent, 1) == 0;
        Guid? monitorLostEventId = sendMonitorLost ? Guid.NewGuid() : null;

        JsonElement result;
        try
        {
            result = await api.RpcAsync("androiddb_v0_agent_pulse", new
            {
                p_agent_version = Version,
                p_computer_name = Environment.MachineName,
                p_windows_version = RuntimeInformation.OSDescription,
                p_gpu_name = "GPU ditetapkan oleh Owner Admin",
                p_monitor_alive = monitorFresh,
                p_monitor_lost_event_id = monitorLostEventId,
                p_event_id = Guid.NewGuid()
            }, c.AgentToken, cancellationToken);
        }
        catch
        {
            // If the batch transport itself fails, allow the existing one-shot
            // monitor_lost request to be attempted again on the next service cycle.
            if (sendMonitorLost)
                Interlocked.Exchange(ref monitorTimeoutEndSent, 0);
            throw;
        }

        if (!AgentApiClient.ReadBoolean(result, "paired"))
            throw new InvalidOperationException("ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED");

        // DB session context (including durable STOP) is piggybacked on the
        // existing 15-second pulse. Tray consumes this cache over a local pipe.
        if (result.TryGetProperty("session_context", out var sessionContext) &&
            sessionContext.ValueKind == JsonValueKind.Object)
            UpdatePendingStopCache(sessionContext);
        if (result.TryGetProperty("session_meter", out var pulseMeter) &&
            pulseMeter.ValueKind == JsonValueKind.Object)
            UpdateCoinMeterCache(pulseMeter, sessionContext);

        if (result.TryGetProperty("power_guard", out var powerGuard) &&
            powerGuard.ValueKind is JsonValueKind.True or JsonValueKind.False)
        {
            powerGuardKnown = true;
            preventSleep = powerGuard.GetBoolean();
        }
        else
        {
            // Fail closed: an absent server guard must never let an active rental PC sleep.
            powerGuardKnown = false;
            preventSleep = true;
        }

        if (result.TryGetProperty("power_policy", out var policy) &&
            policy.ValueKind == JsonValueKind.Object)
        {
            UpdatePowerPolicy(policy);
            var hasQueuedPowerPolicy = result.TryGetProperty("commands", out var queuedForPolicy) &&
                queuedForPolicy.ValueKind == JsonValueKind.Array &&
                queuedForPolicy.EnumerateArray().Any(command =>
                    string.Equals(AgentApiClient.ReadString(command, "command"), "power_policy",
                        StringComparison.OrdinalIgnoreCase));
            if (!hasQueuedPowerPolicy)
                await EnsurePowerPolicyAppliedAsync(cancellationToken);
        }
        else
        {
            // No DB policy is equivalent to disabled, never inherit a stale local timer.
            powerPolicyKnown = false;
            powerPolicyAppliedKnown = false;
            sleepAfterMinutes = 0;
            hibernateAfterMinutes = 0;
            ResetPowerEligibility();
        }

        if (preventSleep || !powerGuardKnown || !powerPolicyAppliedKnown)
            ResetPowerEligibility();

        status.LastHeartbeatUtc = DateTimeOffset.UtcNow;
        if (DateTimeOffset.UtcNow >= nextWolStatusPollUtc)
        {
            nextWolStatusPollUtc = DateTimeOffset.UtcNow.AddMinutes(1);
            await RefreshWolRelayStatusAsync(c.AgentToken, cancellationToken);
        }
        if (DateTimeOffset.UtcNow >= nextWolNetworkUpdateUtc)
        {
            nextWolNetworkUpdateUtc = DateTimeOffset.UtcNow.AddMinutes(10);
            await RefreshWolNetworkAsync(c.AgentToken, cancellationToken);
        }
        PublishStatus("ONLINE", "Agent terhubung. Heartbeat PC dan Coin meter berjalan melalui satu pulse server; STOP durable tetap terpisah.");

        if (result.TryGetProperty("ui_monitor", out var monitorResult) &&
            monitorResult.ValueKind == JsonValueKind.Object &&
            monitorResult.TryGetProperty("ok", out var monitorOk) &&
            monitorOk.ValueKind == JsonValueKind.False)
        {
            logger.LogWarning("UI monitor heartbeat belum berhasil: {Reason}",
                AgentApiClient.ReadString(monitorResult, "error") ?? "UI_MONITOR_HEARTBEAT_FAILED");
        }

        if (sendMonitorLost)
        {
            if (result.TryGetProperty("monitor_lost", out var monitorLostResult) &&
                AgentApiClient.ReadBoolean(monitorLostResult, "ok"))
            {
                PublishStatus("ONLINE", "Monitor UI tidak terdeteksi. STOP diminta ke Agent; meter DB tetap berjalan sampai Disconnect dikonfirmasi.");
            }
            else
            {
                logger.LogWarning("STOP saat monitor offline belum berhasil: {Reason}",
                    result.TryGetProperty("monitor_lost", out var failedStop)
                        ? AgentApiClient.ReadString(failedStop, "error") ?? "MONITOR_LOST_EVENT_FAILED"
                        : "MONITOR_LOST_RESULT_MISSING");
                Interlocked.Exchange(ref monitorTimeoutEndSent, 0);
            }
        }

        // Authoritative Coin meter remains a DB operation on every 15s pulse.
        // The debit still uses server time and is independent of OCR/UIA status.
        // Only its HTTP transport is combined with the existing heartbeat calls.
        if (!result.TryGetProperty("session_meter", out var meter) ||
            !AgentApiClient.ReadBoolean(meter, "ok"))
        {
            logger.LogWarning("Coin meter tick belum berhasil: {Reason}",
                result.TryGetProperty("session_meter", out var failedMeter)
                    ? AgentApiClient.ReadString(failedMeter, "error") ?? "SESSION_METER_TICK_FAILED"
                    : "SESSION_METER_RESULT_MISSING");
        }
        else if (AgentApiClient.ReadBoolean(meter, "coin_exhausted"))
        {
            PublishStatus("ONLINE", "Coin habis. DB membuat STOP durable; menunggu Agent membuktikan stream StarDesk terputus.");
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

    private static string LimitAckResult(string? value)
    {
        var compact = (value ?? string.Empty)
            .Replace('\r', ' ')
            .Replace('\n', ' ')
            .Trim();
        if (compact.Length <= MaxAgentAckResultChars)
            return compact;

        const string suffix = "…[hasil dipotong]";
        var keep = MaxAgentAckResultChars - suffix.Length;
        return compact[..keep] + suffix;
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

            // Fail closed when a session became active after Admin queued a suspend request.
            if (preventSleep && commandName is "sleep" or "hibernate")
                throw new InvalidOperationException("ANDROIDDB_V0_AGENT_POWER_GUARD_ACTIVE");

            if (commandName is "sleep" or "hibernate")
                LatchPowerCycle();
            var result = await WindowsCommandExecutor.ExecuteAsync(commandName, command, cancellationToken, preventSleep, powerGuardKnown);
            if (commandName == "power_policy")
                MarkPowerPolicyApplied(command);
            await api.RpcAsync("androiddb_v0_agent_ack", new
            {
                p_command_id = commandId,
                p_status = "completed",
                p_result = LimitAckResult(result)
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
                    p_result = LimitAckResult(ex.Message)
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
            // SetThreadExecutionState is thread-affined. This dedicated Service
            // thread also owns the Agent idle countdown; no Windows automatic
            // standby timeout or independent Tray countdown is trusted.
            while (!stoppingToken.IsCancellationRequested)
            {
                var holdAwake = preventSleep || !powerGuardKnown || !powerPolicyKnown || !powerPolicyAppliedKnown;
                var flags = EsContinuous | (holdAwake ? EsSystemRequired : 0u);
                var result = SetThreadExecutionState(flags);
                if (result == 0)
                {
                    logger.LogWarning("Windows power guard update failed: {Win32Error}", Marshal.GetLastWin32Error());
                    lastApplied = null;
                    ResetPowerEligibility();
                }
                else if (lastApplied != holdAwake)
                {
                    var mode = !powerGuardKnown
                        ? "hold-awake because server power_guard is missing (fail closed)"
                        : holdAwake
                            ? "hold-awake because server reports an active/uncertain rental"
                            : "Agent-owned idle counter may run after fresh DB + UI + input checks";
                    logger.LogInformation("Windows power guard changed: {Mode}", mode);
                    lastApplied = holdAwake;
                }

                if (!holdAwake)
                    TryExecuteIdlePowerCountdown(stoppingToken);
                else
                {
                    ResetPowerEligibility();
                    var holdReason = !powerGuardKnown
                        ? "DB_POWER_GUARD_UNKNOWN"
                        : preventSleep
                            ? "RENTAL_STOP_OR_REMOTE_PLAY_GUARD"
                            : !powerPolicyKnown
                                ? "POWER_POLICY_UNKNOWN"
                                : "WINDOWS_POWER_POLICY_NOT_APPLIED";
                    PublishIdlePowerCountdownStatus(false, 0, holdReason);
                }

                stoppingToken.WaitHandle.WaitOne(TimeSpan.FromSeconds(1));
            }
        }
        finally
        {
            // Release only this Service thread's execution-state request at shutdown.
            SetThreadExecutionState(EsContinuous);
        }
    }

    private async Task EnsurePowerPolicyAppliedAsync(CancellationToken cancellationToken)
    {
        if (!powerPolicyKnown || config?.IsPaired != true)
            return;
        if (powerPolicyAppliedKnown &&
            appliedSleepAfterMinutes == sleepAfterMinutes &&
            appliedHibernateAfterMinutes == hibernateAfterMinutes)
            return;

        var targetSleepMinutes = sleepAfterMinutes;
        var targetHibernateMinutes = hibernateAfterMinutes;
        using var document = JsonDocument.Parse(JsonSerializer.Serialize(new
        {
            payload = new
            {
                sleep_after_minutes = targetSleepMinutes,
                hibernate_after_minutes = targetHibernateMinutes
            }
        }));
        var result = await WindowsCommandExecutor.ExecuteAsync(
            "power_policy", document.RootElement, cancellationToken,
            powerGuardActive: preventSleep, powerGuardKnown: powerGuardKnown);

        appliedSleepAfterMinutes = targetSleepMinutes;
        appliedHibernateAfterMinutes = targetHibernateMinutes;
        powerPolicyAppliedKnown = powerPolicyKnown &&
            sleepAfterMinutes == targetSleepMinutes &&
            hibernateAfterMinutes == targetHibernateMinutes;
        if (!powerPolicyAppliedKnown)
            ResetPowerEligibility();
        logger.LogInformation(
            "Persistent DB power policy restored on Windows: Agent idle Sleep {SleepMinutes} minutes; Hibernate {HibernateMinutes} minutes.",
            appliedSleepAfterMinutes, appliedHibernateAfterMinutes);
    }

    private void MarkPowerPolicyApplied(JsonElement command)
    {
        if (!command.TryGetProperty("payload", out var payload) ||
            payload.ValueKind != JsonValueKind.Object ||
            !payload.TryGetProperty("sleep_after_minutes", out var sleepValue) ||
            !sleepValue.TryGetInt32(out var sleepMinutes) ||
            !payload.TryGetProperty("hibernate_after_minutes", out var hibernateValue) ||
            !hibernateValue.TryGetInt32(out var hibernateMinutes))
        {
            powerPolicyAppliedKnown = false;
            return;
        }

        appliedSleepAfterMinutes = sleepMinutes;
        appliedHibernateAfterMinutes = hibernateMinutes;
        powerPolicyAppliedKnown = powerPolicyKnown &&
            appliedSleepAfterMinutes == sleepAfterMinutes &&
            appliedHibernateAfterMinutes == hibernateAfterMinutes;
        if (!powerPolicyAppliedKnown)
            ResetPowerEligibility();
    }

    private void UpdatePowerPolicy(JsonElement policy)
    {
        if (!policy.TryGetProperty("sleep_after_minutes", out var sleepValue) ||
            !sleepValue.TryGetInt32(out var sleepMinutes) ||
            !policy.TryGetProperty("hibernate_after_minutes", out var hibernateValue) ||
            !hibernateValue.TryGetInt32(out var hibernateMinutes) ||
            sleepMinutes is < 0 or > 1440 ||
            hibernateMinutes is < 0 or > 10080 ||
            (hibernateMinutes > 0 && sleepMinutes == 0))
        {
            powerPolicyKnown = false;
            sleepAfterMinutes = 0;
            hibernateAfterMinutes = 0;
            ResetPowerEligibility();
            logger.LogWarning("DB returned an invalid idle power policy; Agent-owned Sleep remains disabled.");
            return;
        }

        var changed = sleepAfterMinutes != sleepMinutes || hibernateAfterMinutes != hibernateMinutes;
        // updated_at changes when Admin saves again, even with the same minutes.
        powerPolicyKey = sleepMinutes + "/" + hibernateMinutes + "/" +
            (AgentApiClient.ReadString(policy, "updated_at") ?? "");
        sleepAfterMinutes = sleepMinutes;
        hibernateAfterMinutes = hibernateMinutes;
        Interlocked.Exchange(ref powerPolicyReceivedTick64, Environment.TickCount64);
        powerPolicyKnown = true;
        if (changed || sleepMinutes == 0 ||
            !powerPolicyAppliedKnown ||
            appliedSleepAfterMinutes != sleepMinutes ||
            appliedHibernateAfterMinutes != hibernateMinutes)
        {
            powerPolicyAppliedKnown = false;
            ResetPowerEligibility();
        }
    }

    private bool IsIdlePowerEnvironmentReady(long nowTick64, out string reason)
    {
        reason = "";
        if (config?.IsPaired != true)
        {
            reason = "AGENT_NOT_PAIRED";
            return false;
        }
        if (!powerPolicyKnown || nowTick64 - Interlocked.Read(ref powerPolicyReceivedTick64) > 45_000)
        {
            reason = "POWER_POLICY_UNKNOWN_OR_STALE";
            return false;
        }
        if (!powerPolicyAppliedKnown ||
            appliedSleepAfterMinutes != sleepAfterMinutes ||
            appliedHibernateAfterMinutes != hibernateAfterMinutes)
        {
            reason = "WINDOWS_POWER_POLICY_NOT_APPLIED";
            return false;
        }
        if (sleepAfterMinutes <= 0)
        {
            reason = "AUTO_SLEEP_DISABLED_IN_DB";
            return false;
        }
        if (!powerGuardKnown || preventSleep)
        {
            reason = "DB_POWER_GUARD_ACTIVE_OR_UNKNOWN";
            return false;
        }

        // Recent per-process StarDesk Server traffic is a local hold-awake signal.
        // It does not authorize a rental or change DB billing state; it only prevents
        // automatic Sleep while the remote server is demonstrably exchanging data.
        var networkSnapshot = Volatile.Read(ref latestStarDeskNetworkSnapshot);
        var networkSnapshotTick = Interlocked.Read(ref latestStarDeskNetworkSnapshotTick64);
        if (networkSnapshot is not null &&
            networkSnapshotTick > 0 &&
            nowTick64 - networkSnapshotTick <= 3_000 &&
            networkSnapshot.EtwAvailable &&
            networkSnapshot.ServerProcessRunning &&
            (networkSnapshot.State is "ACTIVE" or "WARMUP"))
        {
            reason = "STARDESK_SERVER_NETWORK_ACTIVE";
            return false;
        }

        var monitorTick = Interlocked.Read(ref lastPowerMonitorHeartbeatTick64);
        if (monitorTick == 0 || nowTick64 - monitorTick > 3_000)
        {
            reason = "TRAY_MONITOR_STALE";
            return false;
        }
        var uiStateTick = Interlocked.Read(ref lastUiSessionStateTick64);
        if (uiStateTick == 0 || nowTick64 - uiStateTick > 30_000 ||
            !string.Equals(latestUiSessionState, "IDLE", StringComparison.Ordinal))
        {
            reason = "STARDESK_NOT_CONFIRMED_IDLE";
            return false;
        }
        if (foregroundFullscreen)
        {
            reason = "FOREGROUND_FULLSCREEN";
            return false;
        }

        var inputTick = Interlocked.Read(ref lastInputActivityTick64);
        if (inputTick == 0 || nowTick64 < inputTick)
        {
            reason = "WINDOWS_LAST_INPUT_UNAVAILABLE";
            return false;
        }

        lock (pendingStopCacheLock)
        {
            if (!cachedSessionContextUpdatedUtc.HasValue ||
                DateTimeOffset.UtcNow - cachedSessionContextUpdatedUtc.Value > TimeSpan.FromSeconds(45) ||
                !string.IsNullOrWhiteSpace(cachedActiveCoinSessionId) ||
                pendingStopCache is not null ||
                !string.Equals(cachedSessionHostState, "idle", StringComparison.OrdinalIgnoreCase))
            {
                reason = "DB_SESSION_CONTEXT_NOT_CLEAN_OR_STALE";
                return false;
            }
        }
        return true;
    }

    private void LatchPowerCycle()
    {
        lock (powerLatchLock)
        {
            powerLatched = true;
            powerLatchTick64 = Environment.TickCount64;
            powerLatchPolicyKey = powerPolicyKey;
        }
    }

    private bool IsPowerCycleLatched()
    {
        lock (powerLatchLock)
        {
            if (!powerLatched)
                return false;

            // 5 seconds ignores the key/mouse event that only woke the PC.
            var newInput = Interlocked.Read(ref lastInputActivityTick64) > powerLatchTick64 + 5_000;
            var newPolicy = powerPolicyKey.Length > 0 &&
                !string.Equals(powerPolicyKey, powerLatchPolicyKey, StringComparison.Ordinal);
            bool rental;
            lock (pendingStopCacheLock)
                rental = !string.IsNullOrWhiteSpace(cachedActiveCoinSessionId);
            rental |= string.Equals(latestUiSessionState, "ACTIVE", StringComparison.Ordinal);

            if (!newInput && !newPolicy && !rental)
                return true;

            powerLatched = false;
            logger.LogInformation("Idle power cycle re-armed: {Reason}",
                newInput ? "new input" : newPolicy ? "policy updated" : "rental session");
            return false;
        }
    }

    private void ResetPowerEligibility() =>
        Interlocked.Exchange(ref powerEligibilitySinceTick64, 0);

    private void PublishIdlePowerCountdownStatus(bool active, int secondsRemaining, string state)
    {
        lock (status)
        {
            status.AutoSleepCountdownActive = active;
            status.AutoSleepCountdownSecondsRemaining = Math.Max(0, secondsRemaining);
            status.AutoSleepCountdownState = state;
            status.AutoSleepCountdownUpdatedUtc = DateTimeOffset.UtcNow;
            try
            {
                // One small local status snapshot per power-guard tick; no extra DB/API traffic.
                AgentStorage.WriteStatus(status);
            }
            catch (Exception ex)
            {
                logger.LogWarning(ex, "Could not publish local Agent idle countdown status.");
            }
        }
    }

    private void TryExecuteIdlePowerCountdown(CancellationToken stoppingToken)
    {
        if (Interlocked.Exchange(ref idleSuspendInProgress, 1) != 0)
            return;

        try
        {
            var nowTick64 = Environment.TickCount64;
            if (IsPowerCycleLatched())
            {
                ResetPowerEligibility();
                PublishIdlePowerCountdownStatus(false, 0, "WAITING_FOR_NEW_ACTIVITY_AFTER_SLEEP");
                return;
            }
            if (Interlocked.Read(ref powerSuspendCooldownUntilTick64) > nowTick64)
            {
                ResetPowerEligibility();
                PublishIdlePowerCountdownStatus(false, 0, "POST_WAKE_QUIET_GRACE");
                return;
            }
            if (!IsIdlePowerEnvironmentReady(nowTick64, out var blockReason))
            {
                ResetPowerEligibility();
                PublishIdlePowerCountdownStatus(false, 0, blockReason);
                return;
            }

            var eligibleSince = Interlocked.Read(ref powerEligibilitySinceTick64);
            if (eligibleSince == 0)
            {
                Interlocked.Exchange(ref powerEligibilitySinceTick64, nowTick64);
                eligibleSince = nowTick64;
            }

            var lastInput = Interlocked.Read(ref lastInputActivityTick64);
            var resumeGraceUntil = Interlocked.Read(ref powerSuspendCooldownUntilTick64);
            var idleStart = Math.Max(Math.Max(eligibleSince, lastInput), resumeGraceUntil);
            var elapsed = Math.Max(0, nowTick64 - idleStart);
            var required = TimeSpan.FromMinutes(sleepAfterMinutes).TotalMilliseconds;
            var remainingMilliseconds = Math.Max(0, required - elapsed);
            var remainingSeconds = (int)Math.Clamp(
                Math.Ceiling(remainingMilliseconds / 1000d), 0, 24 * 60 * 60);
            PublishIdlePowerCountdownStatus(true, remainingSeconds, "CONFIRMED_IDLE_COUNTDOWN");
            if (remainingSeconds > 0)
                return;

            // A one-shot authoritative DB confirmation reuses session-context reconciliation
            // and rechecks Coin, durable STOP, host state and organization-wide Remote Play.
            var c = config ?? throw new InvalidOperationException("AGENT_CONFIG_MISSING");
            var context = api.RpcAsync(
                "androiddb_v0_agent_power_context", new { }, c.AgentToken, stoppingToken)
                .GetAwaiter().GetResult();
            var hasPowerGuard = context.TryGetProperty("power_guard", out var finalPowerGuard) &&
                finalPowerGuard.ValueKind is JsonValueKind.True or JsonValueKind.False;
            var hasCoinState = context.TryGetProperty("active_coin_session", out var finalCoinActive) &&
                finalCoinActive.ValueKind is JsonValueKind.True or JsonValueKind.False;
            var hasStopState = context.TryGetProperty("stop_session_required", out var finalStopPending) &&
                finalStopPending.ValueKind is JsonValueKind.True or JsonValueKind.False;
            var hasRemoteState = context.TryGetProperty("remote_play_active", out var finalRemoteActive) &&
                finalRemoteActive.ValueKind is JsonValueKind.True or JsonValueKind.False;
            var hasHostState = context.TryGetProperty("host_state", out var finalHostState) &&
                finalHostState.ValueKind == JsonValueKind.String;
            var hasPolicy = context.TryGetProperty("power_policy", out var latestPolicy) &&
                latestPolicy.ValueKind == JsonValueKind.Object;
            if (!AgentApiClient.ReadBoolean(context, "ok") ||
                !hasPowerGuard || finalPowerGuard.GetBoolean() ||
                !hasCoinState || finalCoinActive.GetBoolean() ||
                !hasStopState || finalStopPending.GetBoolean() ||
                !hasRemoteState || finalRemoteActive.GetBoolean() ||
                !hasHostState ||
                !string.Equals(finalHostState.GetString(), "idle", StringComparison.OrdinalIgnoreCase) ||
                !hasPolicy)
            {
                var finalGateReason = !hasPowerGuard ? "FINAL_DB_POWER_GUARD_MISSING"
                    : finalPowerGuard.GetBoolean() ? "FINAL_DB_POWER_GUARD_ACTIVE"
                    : !hasCoinState ? "FINAL_DB_COIN_STATE_MISSING"
                    : finalCoinActive.GetBoolean() ? "FINAL_DB_COIN_SESSION_ACTIVE"
                    : !hasStopState ? "FINAL_DB_STOP_STATE_MISSING"
                    : finalStopPending.GetBoolean() ? "FINAL_DB_STOP_PENDING"
                    : !hasRemoteState ? "FINAL_DB_REMOTE_PLAY_STATE_MISSING"
                    : finalRemoteActive.GetBoolean() ? "FINAL_DB_REMOTE_PLAY_ACTIVE"
                    : !hasHostState ? "FINAL_DB_HOST_STATE_MISSING"
                    : !string.Equals(finalHostState.GetString(), "idle", StringComparison.OrdinalIgnoreCase)
                        ? "FINAL_DB_HOST_NOT_IDLE"
                    : "FINAL_DB_POWER_POLICY_MISSING";
                logger.LogInformation("Agent idle counter ditahan oleh DB final gate: {Reason}", finalGateReason);
                ResetPowerEligibility();
                PublishIdlePowerCountdownStatus(false, 0, finalGateReason);
                return;
            }

            UpdatePowerPolicy(latestPolicy);

            // Recheck local input/UI/guard after the DB roundtrip to close the race
            // where a renter reconnects or input arrives while the final gate runs.
            var afterDbTick64 = Environment.TickCount64;
            if (!IsIdlePowerEnvironmentReady(afterDbTick64, out blockReason))
            {
                ResetPowerEligibility();
                PublishIdlePowerCountdownStatus(false, 0, blockReason);
                return;
            }
            var afterInput = Interlocked.Read(ref lastInputActivityTick64);
            var afterEligible = Interlocked.Read(ref powerEligibilitySinceTick64);
            var afterCooldown = Interlocked.Read(ref powerSuspendCooldownUntilTick64);
            var afterIdleStart = Math.Max(Math.Max(afterInput, afterEligible), afterCooldown);
            var remainingAfterDbMs =
                TimeSpan.FromMinutes(sleepAfterMinutes).TotalMilliseconds - (afterDbTick64 - afterIdleStart);
            if (remainingAfterDbMs > 0)
            {
                PublishIdlePowerCountdownStatus(
                    true,
                    (int)Math.Clamp(Math.Ceiling(remainingAfterDbMs / 1000d), 0, 24 * 60 * 60),
                    "CONFIRMED_IDLE_COUNTDOWN");
                return;
            }

            PublishIdlePowerCountdownStatus(false, 0, "SLEEP_REQUESTED");
            logger.LogInformation(
                "Agent-owned idle counter reached {SleepMinutes} minutes; DB policy allows Sleep. Hibernate-after-Sleep is {HibernateMinutes} minutes.",
                sleepAfterMinutes, hibernateAfterMinutes);
            LatchPowerCycle();
            var outcome = WindowsCommandExecutor.RequestIdleSleep();
            // Re-stamp after resume so time spent asleep never counts as new activity.
            LatchPowerCycle();
            Interlocked.Exchange(ref powerSuspendCooldownUntilTick64, Environment.TickCount64 + 60_000);
            ResetPowerEligibility();
            PublishIdlePowerCountdownStatus(false, 0, "RESUMED_POST_SLEEP_GRACE");
            logger.LogInformation("Agent-owned Sleep returned after resume: {Outcome}", outcome);
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
            // The dedicated background thread exits cleanly with the Windows Service.
            return;
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Agent-owned idle Sleep was not executed; the DB/Windows safety gate remains active.");
            Interlocked.Exchange(ref powerSuspendCooldownUntilTick64,
                Environment.TickCount64 + 60_000);
            ResetPowerEligibility();
            PublishIdlePowerCountdownStatus(false, 0, "SLEEP_REQUEST_FAILED");
        }
        finally
        {
            Interlocked.Exchange(ref idleSuspendInProgress, 0);
        }
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint SetThreadExecutionState(uint executionState);

    private void UpdatePendingStopCache(JsonElement context)
    {
        if (context.ValueKind != JsonValueKind.Object)
            return;
        if (context.TryGetProperty("ok", out var okValue) &&
            okValue.ValueKind == JsonValueKind.False)
            return;
        if (!context.TryGetProperty("stop_session_required", out _))
            return;

        DateTimeOffset? projectedEnd = null;
        var projectedText = AgentApiClient.ReadString(context, "projected_end_at");
        var serverTimeText = AgentApiClient.ReadString(context, "server_time");
        var hasProjectedEnd = DateTimeOffset.TryParse(
            projectedText,
            System.Globalization.CultureInfo.InvariantCulture,
            System.Globalization.DateTimeStyles.AssumeUniversal |
                System.Globalization.DateTimeStyles.AdjustToUniversal,
            out var parsedProjectedEnd);
        var hasServerTime = DateTimeOffset.TryParse(
            serverTimeText,
            System.Globalization.CultureInfo.InvariantCulture,
            System.Globalization.DateTimeStyles.AssumeUniversal |
                System.Globalization.DateTimeStyles.AdjustToUniversal,
            out var parsedServerTime);
        if (hasProjectedEnd && hasServerTime)
        {
            // Use the DB's own clock to compute a duration, then apply that duration
            // to local receipt time. Windows clock drift must not move Coin exhaustion.
            var remaining = parsedProjectedEnd - parsedServerTime;
            if (remaining < TimeSpan.Zero)
                remaining = TimeSpan.Zero;
            projectedEnd = DateTimeOffset.UtcNow.Add(remaining);
        }

        var activeSessionText = AgentApiClient.ReadString(context, "active_coin_session_id");
        var activeSessionId = Guid.TryParse(activeSessionText, out var activeId)
            ? activeId.ToString("D")
            : null;
        var hostState = AgentApiClient.ReadString(context, "host_state") ?? "unknown";
        var stopRequired = AgentApiClient.ReadBoolean(context, "stop_session_required");

        if (!stopRequired)
        {
            lock (pendingStopCacheLock)
            {
                pendingStopCache = null;
                nextCoinStopAtUtc = projectedEnd;
                cachedActiveCoinSessionId = activeSessionId;
                cachedSessionHostState = hostState;
                cachedSessionContextUpdatedUtc = DateTimeOffset.UtcNow;
            }
            return;
        }

        var commandId = AgentApiClient.ReadString(context, "stop_command_id");
        if (!Guid.TryParse(commandId, out _))
            return;

        var sessionId = AgentApiClient.ReadString(context, "session_id")
            ?? AgentApiClient.ReadString(context, "active_coin_session_id");
        var reason = AgentApiClient.ReadString(context, "reason")
            ?? AgentApiClient.ReadString(context, "stop_reason")
            ?? "database_stop";
        lock (pendingStopCacheLock)
        {
            pendingStopCache = new PendingStopSnapshot(commandId!, sessionId, reason);
            nextCoinStopAtUtc = null;
            cachedActiveCoinSessionId = activeSessionId;
            cachedSessionHostState = hostState;
            cachedSessionContextUpdatedUtc = DateTimeOffset.UtcNow;
        }
    }

    private void UpdateCoinMeterCache(JsonElement meter, JsonElement sessionContext)
    {
        if (meter.ValueKind != JsonValueKind.Object ||
            sessionContext.ValueKind != JsonValueKind.Object ||
            !AgentApiClient.ReadBoolean(meter, "ok"))
            return;

        var activeSessionId = AgentApiClient.ReadString(sessionContext, "active_coin_session_id");
        var meterSessionId = AgentApiClient.ReadString(meter, "session_id");
        if (!Guid.TryParse(activeSessionId, out var activeGuid) ||
            !Guid.TryParse(meterSessionId, out var meterGuid) ||
            activeGuid != meterGuid)
            return;

        if (!meter.TryGetProperty("balance", out var balanceValue) ||
            balanceValue.ValueKind != JsonValueKind.Number ||
            !balanceValue.TryGetDecimal(out var balance))
            return;

        lock (pendingStopCacheLock)
        {
            cachedCoinBalance = Math.Max(0m, balance);
            cachedCoinBalanceUpdatedUtc = DateTimeOffset.UtcNow;
            cachedCoinMeterSessionId = meterGuid.ToString("D");
        }
    }

    private TimeSpan GetNextHeartbeatDelay()
    {
        lock (pendingStopCacheLock)
        {
            if (nextCoinStopAtUtc is null)
                return TimeSpan.FromSeconds(15);

            var remaining = nextCoinStopAtUtc.Value - DateTimeOffset.UtcNow;
            if (remaining <= TimeSpan.FromMilliseconds(250))
                return TimeSpan.FromMilliseconds(250);
            return remaining < TimeSpan.FromSeconds(15)
                ? remaining
                : TimeSpan.FromSeconds(15);
        }
    }

    private PendingStopSnapshot? GetPendingStopCache()
    {
        lock (pendingStopCacheLock)
            return pendingStopCache;
    }

    private void ClearPendingStopCache(string commandId)
    {
        lock (pendingStopCacheLock)
        {
            if (string.Equals(pendingStopCache?.CommandId, commandId, StringComparison.OrdinalIgnoreCase))
            {
                pendingStopCache = null;
                nextCoinStopAtUtc = null;
                cachedActiveCoinSessionId = null;
                cachedSessionHostState = "idle";
                cachedSessionContextUpdatedUtc = DateTimeOffset.UtcNow;
            }
        }
    }

    private void PublishStatus(string state, string message, string? pairingCode = null)
    {
        lock (status)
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
}

internal static class WindowsCommandExecutor
{
    public static async Task<string> ExecuteAsync(
        string command,
        JsonElement envelope,
        CancellationToken cancellationToken,
        bool powerGuardActive,
        bool powerGuardKnown)
    {
        return command switch
        {
            "message" => await SendMessageAsync(envelope, cancellationToken),
            "logoff" => LogoffInteractiveSessions(),
            "restart" => await SchedulePowerActionAsync(restart: true, cancellationToken),
            "shutdown" => await SchedulePowerActionAsync(restart: false, cancellationToken),
            "sleep" => SleepWindows(),
            "hibernate" => HibernateWindows(),
            "power_policy" => await ApplyPowerPolicyAsync(envelope, cancellationToken, powerGuardActive, powerGuardKnown),
            _ => throw new InvalidOperationException("AGENT_COMMAND_NOT_ALLOWED")
        };
    }

    [DllImport("PowrProf.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetSuspendState(
        [MarshalAs(UnmanagedType.U1)] bool hibernate,
        [MarshalAs(UnmanagedType.U1)] bool forceCritical,
        [MarshalAs(UnmanagedType.U1)] bool disableWakeEvent);

    internal static string RequestIdleSleep() => SleepWindows();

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
        JsonElement envelope,
        CancellationToken cancellationToken,
        bool powerGuardActive,
        bool powerGuardKnown)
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

        async Task<string> CapturePowerCfgAsync(params string[] arguments)
        {
            var start = new System.Diagnostics.ProcessStartInfo(exe)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true
            };
            foreach (var argument in arguments)
                start.ArgumentList.Add(argument);

            using var process = System.Diagnostics.Process.Start(start)
                ?? throw new InvalidOperationException("WINDOWS_POWERCFG_START_FAILED");

            var stdoutTask = process.StandardOutput.ReadToEndAsync();
            var stderrTask = process.StandardError.ReadToEndAsync();
            await process.WaitForExitAsync(cancellationToken);
            var stdout = await stdoutTask;
            var stderr = await stderrTask;
            if (process.ExitCode != 0)
            {
                var detail = CompactPowerCfgOutput(stderr, 240);
                throw new InvalidOperationException(
                    "WINDOWS_POWERCFG_READBACK_REJECTED_" + process.ExitCode +
                    (string.IsNullOrWhiteSpace(detail) ? "" : "_" + detail));
            }
            return string.Join(Environment.NewLine,
                new[] { stdout, stderr }.Where(value => !string.IsNullOrWhiteSpace(value))).Trim();
        }

        static string CompactPowerCfgOutput(string value, int maxChars = 650)
        {
            var compact = System.Text.RegularExpressions.Regex.Replace(value ?? "", @"\s+", " ").Trim();
            return compact.Length <= maxChars ? compact : compact[..maxChars] + "...";
        }

        // Hibernate must be available before setting its timeout. Zero disables that timer.
        if (hibernateMinutes > 0)
            await RunPowerCfgAsync("/hibernate", "on");

        var hibernateText = hibernateMinutes.ToString(System.Globalization.CultureInfo.InvariantCulture);
        // Windows' automatic idle timer is deliberately disabled. The DB-owned
        // Agent counter makes the Sleep decision after fresh input/UI/DB checks.
        // Keep HIBERNATEIDLE so Windows can transition from Sleep to Hibernate.
        await RunPowerCfgAsync("/change", "standby-timeout-ac", "0");
        await RunPowerCfgAsync("/change", "standby-timeout-dc", "0");
        await RunPowerCfgAsync("/change", "hibernate-timeout-ac", hibernateText);
        await RunPowerCfgAsync("/change", "hibernate-timeout-dc", hibernateText);

        // Read back the active plan and Windows power requests so an ACK cannot
        // claim that the PC will sleep when Windows is still being held awake.
        var activeScheme = await CapturePowerCfgAsync("/getactivescheme");
        var sleepReadback = await CapturePowerCfgAsync(
            "/query", "SCHEME_CURRENT", "SUB_SLEEP", "STANDBYIDLE");
        var hibernateReadback = await CapturePowerCfgAsync(
            "/query", "SCHEME_CURRENT", "SUB_SLEEP", "HIBERNATEIDLE");
        var requestsOutput = await CapturePowerCfgAsync("/requests");

        var requestLines = requestsOutput
            .Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries)
            .Select(line => line.Trim())
            .Where(line => line.Length > 0 &&
                !line.EndsWith(':') &&
                !line.Equals("None", StringComparison.OrdinalIgnoreCase) &&
                !line.Equals("None.", StringComparison.OrdinalIgnoreCase))
            .Take(12)
            .ToArray();
        var requestSummary = requestLines.Length == 0
            ? "Tidak ada power request aktif yang terdeteksi."
            : CompactPowerCfgOutput(string.Join(" | ", requestLines), 750);

        var guardSummary = !powerGuardKnown
            ? "BLOCKED: Agent tidak menerima power_guard dari DB. Agent sengaja menahan PC tetap aktif (fail-closed); periksa migration DB051 dan pulse DB055."
            : powerGuardActive
                ? "BLOCKED: server masih mengunci Sleep/Hibernate karena sesi Coin/Remote Play aktif atau status sesi belum aman. Timer tetap tersimpan, tetapi PC belum boleh tidur."
                : "RELEASED: server mengizinkan Windows menjalankan timer idle Sleep/Hibernate.";

        return
            $"Pengaturan Auto Sleep/Hibernate diterapkan dan dibaca ulang dari Windows power plan. " +
            $"Target DB: Agent-owned Sleep setelah {sleepMinutes} menit idle; Hibernate {hibernateMinutes} menit setelah Windows masuk Sleep. " +
            $"Windows automatic standby timer: DISABLED (Agent owns the countdown). " +
            $"Power plan: {CompactPowerCfgOutput(activeScheme, 260)}. " +
            $"Readback Sleep: {CompactPowerCfgOutput(sleepReadback, 520)}. " +
            $"Readback Hibernate: {CompactPowerCfgOutput(hibernateReadback, 520)}. " +
            $"Server power guard: {guardSummary} " +
            $"Windows power requests: {requestSummary}";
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
