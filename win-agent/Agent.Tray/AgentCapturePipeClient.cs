using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Text.Json;

namespace AniGamesReady.Agent.Tray;

public static class AgentCapturePipeClient
{
    private const string PipeName = "AniGamesReady.StarDeskAgent.Capture.v1";
    private const string MonitorPipeName = "AniGamesReady.StarDeskAgent.Monitor.v1";

    public static async Task<JsonElement> ResetRevokedIdentityAsync(
        CancellationToken cancellationToken = default)
    {
        var response = await SendAsync(new
        {
            action = "reset_revoked_identity",
            request_id = Guid.NewGuid()
        }, cancellationToken);
        var deviceId = response.TryGetProperty("agent_device_id", out var idValue) &&
            idValue.ValueKind == JsonValueKind.String ? idValue.GetString() : null;
        var pairingCode = response.TryGetProperty("pairing_code", out var codeValue) &&
            codeValue.ValueKind == JsonValueKind.String ? codeValue.GetString() : null;
        if (!Guid.TryParse(deviceId, out _) ||
            !System.Text.RegularExpressions.Regex.IsMatch(pairingCode ?? "", "^[0-9]{8}$"))
            throw new AgentCapturePipeException("AGENT_IDENTITY_RESET_RESPONSE_INVALID");
        return response;
    }

    public static Task SyncAsync(
        StarDeskCaptureSnapshot capture,
        CancellationToken cancellationToken = default)
    {
        if (string.IsNullOrWhiteSpace(capture.DeviceId) ||
            string.IsNullOrWhiteSpace(capture.VerificationCode) ||
            string.IsNullOrWhiteSpace(capture.InviteUrl))
            throw new InvalidOperationException("STARDESK_THREE_FIELD_CAPTURE_REQUIRED");

        return SendWithRetryAsync(new
        {
            action = "pairing_refresh",
            event_id = Guid.NewGuid(),
            stardesk_device_id = capture.DeviceId,
            verification_code = capture.VerificationCode,
            invite_url = capture.InviteUrl
        }, cancellationToken);
    }

    public static async Task SendSessionEventAsync(
        string eventType,
        CancellationToken cancellationToken = default)
    {
        _ = await SendSessionEventResultAsync(eventType, cancellationToken);
    }

    public static Task<JsonElement> SendSessionEventResultAsync(
        string eventType,
        CancellationToken cancellationToken = default)
    {
        var normalized = (eventType ?? "").Trim().ToLowerInvariant();
        if (normalized is not ("connected" or "ended" or "monitor_lost"))
            throw new ArgumentOutOfRangeException(nameof(eventType), "STARDESK_SESSION_EVENT_INVALID");

        return SendWithRetryResultAsync(new
        {
            action = "session_event",
            event_type = normalized,
            event_id = Guid.NewGuid()
        }, cancellationToken);
    }

    public static Task<JsonElement> ProbeSessionGuardAsync(
        CancellationToken cancellationToken = default) =>
        SendAsync(new
        {
            action = "session_guard_probe",
            event_id = Guid.NewGuid()
        }, cancellationToken);

    public static Task<JsonElement> ProbeSessionContextAsync(
        CancellationToken cancellationToken = default) =>
        SendAsync(new
        {
            action = "session_context_probe",
            request_id = Guid.NewGuid()
        }, cancellationToken);

    public static async Task<AgentMonitorHeartbeatResult> SendMonitorHeartbeatAsync(
        long idleMilliseconds,
        string remoteSessionState,
        long remoteSessionStateAgeMilliseconds,
        bool fullscreenForeground,
        CancellationToken cancellationToken = default)
    {
        var response = await SendAsync(new
        {
            action = "monitor_heartbeat",
            event_id = Guid.NewGuid(),
            idle_ms = idleMilliseconds,
            remote_session_state = remoteSessionState,
            remote_session_state_age_ms = remoteSessionStateAgeMilliseconds,
            fullscreen_foreground = fullscreenForeground
        }, cancellationToken, MonitorPipeName, TimeSpan.FromSeconds(5));

        var required = response.TryGetProperty("stop_session_required", out var requiredValue) &&
            requiredValue.ValueKind == JsonValueKind.True;
        var commandId = response.TryGetProperty("stop_command_id", out var commandValue) &&
            commandValue.ValueKind == JsonValueKind.String ? commandValue.GetString() : null;
        AgentStopCommand? pendingStop = null;
        if (required && Guid.TryParse(commandId, out var parsedCommandId))
        {
            var sessionId = response.TryGetProperty("session_id", out var sessionValue) &&
                sessionValue.ValueKind == JsonValueKind.String ? sessionValue.GetString() : null;
            var reason = response.TryGetProperty("stop_reason", out var reasonValue) &&
                reasonValue.ValueKind == JsonValueKind.String ? reasonValue.GetString() ?? "unknown" : "unknown";
            pendingStop = new AgentStopCommand(parsedCommandId, sessionId, reason);
        }

        return new AgentMonitorHeartbeatResult(
            pendingStop,
            ReadString(response, "server_network_state") ?? "UNKNOWN",
            ReadBoolean(response, "server_network_etw_available"),
            ReadBoolean(response, "server_process_running"),
            ReadInt32(response, "server_process_count"),
            ReadInt64(response, "server_network_low_ms"),
            ReadInt64(response, "server_process_missing_ms"),
            ReadInt64(response, "server_network_rx_bps"),
            ReadInt64(response, "server_network_tx_bps"));
    }

    private static string? ReadString(JsonElement element, string name)
    {
        if (element.ValueKind != JsonValueKind.Object ||
            !element.TryGetProperty(name, out var value) ||
            value.ValueKind != JsonValueKind.String)
            return null;
        return value.GetString();
    }

    private static bool ReadBoolean(JsonElement element, string name)
    {
        if (element.ValueKind != JsonValueKind.Object ||
            !element.TryGetProperty(name, out var value))
            return false;
        return value.ValueKind == JsonValueKind.True;
    }

    private static int ReadInt32(JsonElement element, string name)
    {
        if (element.ValueKind != JsonValueKind.Object ||
            !element.TryGetProperty(name, out var value) ||
            value.ValueKind != JsonValueKind.Number ||
            !value.TryGetInt32(out var parsed))
            return 0;
        return Math.Clamp(parsed, 0, 128);
    }

    private static long ReadInt64(JsonElement element, string name)
    {
        if (element.ValueKind != JsonValueKind.Object ||
            !element.TryGetProperty(name, out var value) ||
            value.ValueKind != JsonValueKind.Number ||
            !value.TryGetInt64(out var parsed))
            return 0;
        return Math.Max(0, parsed);
    }

    public static Task<JsonElement> ConfirmStopAsync(
        Guid commandId,
        CancellationToken cancellationToken = default) =>
        SendAsync(new
        {
            action = "confirm_stop",
            command_id = commandId,
            event_id = Guid.NewGuid()
        }, cancellationToken);

    public static async Task<JsonElement> PairWolRelayAsync(
        string pairingCode,
        CancellationToken cancellationToken = default)
    {
        var code = (pairingCode ?? "").Trim().ToUpperInvariant();
        if (!System.Text.RegularExpressions.Regex.IsMatch(code, "^[A-F0-9]{8}$"))
            throw new ArgumentException("WOL_RELAY_PAIR_CODE_INVALID", nameof(pairingCode));
        return await SendAsync(new
        {
            action = "wol_relay_pair",
            pair_code = code,
            event_id = Guid.NewGuid()
        }, cancellationToken);
    }

    public static Task<JsonElement> UnpairWolRelayAsync(
        CancellationToken cancellationToken = default) =>
        SendAsync(new
        {
            action = "wol_relay_unpair",
            event_id = Guid.NewGuid()
        }, cancellationToken);


    private static async Task SendWithRetryAsync(
        object request,
        CancellationToken cancellationToken)
    {
        _ = await SendWithRetryResultAsync(request, cancellationToken);
    }

    private static async Task<JsonElement> SendWithRetryResultAsync(
        object request,
        CancellationToken cancellationToken)
    {
        var delays = new[] { TimeSpan.Zero, TimeSpan.FromSeconds(2), TimeSpan.FromSeconds(5) };
        Exception? lastError = null;
        foreach (var delay in delays)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (delay > TimeSpan.Zero)
                await Task.Delay(delay, cancellationToken);
            try
            {
                // Retry the exact same request; never press Copy & Share again.
                return await SendAsync(request, cancellationToken);
            }
            catch (AgentCapturePipeException)
            {
                // The pipe delivered an application response. LOGIN/rate-limit/auth
                // errors are not transport failures and must never be retried here.
                throw;
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
            {
                // A named-pipe timeout is retryable; cancellation requested by shutdown
                // must still propagate immediately.
                lastError = new TimeoutException("PIPE_TIMEOUT");
            }
            catch (Exception ex) when (ex is IOException || ex is TimeoutException)
            {
                // Retry only local pipe/transport failures. Business/API rejections are final.
                lastError = ex;
            }
        }

        var reason = SafeFailureReason(lastError);
        throw new InvalidOperationException(
            "STAR_DESK_EVENT_SYNC_RETRY_EXHAUSTED:" + reason, lastError);
    }

    private static string SafeFailureReason(Exception? error)
    {
        var message = error?.Message?.Trim() ?? "";
        // Server error messages are opaque identifiers; only expose a strict code token.
        // Never surface clipboard text, invite URLs, verification codes, or raw responses.
        if (System.Text.RegularExpressions.Regex.IsMatch(
            message, "^[A-Z0-9_]{3,120}$", System.Text.RegularExpressions.RegexOptions.CultureInvariant))
            return message;
        if (error is TimeoutException || error is OperationCanceledException)
            return "PIPE_TIMEOUT";
        if (error is IOException)
            return "PIPE_UNAVAILABLE";
        return "SYNC_REJECTED";
    }

    private static async Task<JsonElement> SendAsync(object request, CancellationToken cancellationToken, string pipeName = PipeName, TimeSpan? timeoutPeriod = null)
    {
        using var pipe = new NamedPipeClientStream(
            ".", pipeName, PipeDirection.InOut, PipeOptions.Asynchronous);
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(timeoutPeriod ?? TimeSpan.FromSeconds(15));
        await pipe.ConnectAsync(timeout.Token);

        using var writer = new StreamWriter(pipe, new UTF8Encoding(false), 1024, true)
        {
            AutoFlush = true
        };
        using var reader = new StreamReader(pipe, Encoding.UTF8, false, 1024, true);

        await writer.WriteLineAsync(JsonSerializer.Serialize(request));
        var responseLine = await reader.ReadLineAsync(timeout.Token);
        if (string.IsNullOrWhiteSpace(responseLine) || responseLine.Length > 4096)
            throw new InvalidOperationException("AGENT_CAPTURE_PIPE_INVALID_RESPONSE");

        using var document = JsonDocument.Parse(responseLine);
        var root = document.RootElement;
        if (!root.TryGetProperty("ok", out var ok) || ok.ValueKind != JsonValueKind.True)
        {
            var error = root.TryGetProperty("error", out var e) && e.ValueKind == JsonValueKind.String
                ? e.GetString()
                : "STAR_DESK_SYNC_REJECTED";
            var retryAfterSeconds = 0;
            if (root.TryGetProperty("retry_after_seconds", out var retryValue) &&
                retryValue.ValueKind == JsonValueKind.Number &&
                retryValue.TryGetInt32(out var parsedRetry))
                retryAfterSeconds = Math.Clamp(parsedRetry, 0, 900);
            throw new AgentCapturePipeException(error ?? "STAR_DESK_SYNC_REJECTED", retryAfterSeconds);
        }

        return root.Clone();
    }
}

public sealed record AgentStopCommand(Guid CommandId, string? SessionId, string Reason);

public sealed record AgentMonitorHeartbeatResult(
    AgentStopCommand? PendingStop,
    string ServerNetworkState,
    bool NetworkEtwAvailable,
    bool ServerProcessRunning,
    int ServerProcessCount,
    long LowNetworkDurationMilliseconds,
    long ProcessMissingMilliseconds,
    long ReceivedBytesPerSecond,
    long SentBytesPerSecond);

public sealed class AgentCapturePipeException : Exception
{
    public int RetryAfterSeconds { get; }

    public AgentCapturePipeException(string errorCode, int retryAfterSeconds = 0)
        : base(System.Text.RegularExpressions.Regex.IsMatch(
            errorCode ?? "",
            "^[A-Z0-9_]{3,120}$",
            System.Text.RegularExpressions.RegexOptions.CultureInvariant)
            ? errorCode
            : "STAR_DESK_SYNC_REJECTED")
    {
        RetryAfterSeconds = Math.Clamp(retryAfterSeconds, 0, 900);
    }
}
