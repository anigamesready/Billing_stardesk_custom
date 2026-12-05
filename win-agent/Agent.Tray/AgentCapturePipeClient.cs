using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Text.Json;

namespace AniGamesReady.Agent.Tray;

public static class AgentCapturePipeClient
{
    private const string PipeName = "AniGamesReady.StarDeskAgent.Capture.v1";
    private const string MonitorPipeName = "AniGamesReady.StarDeskAgent.Monitor.v1";

    public static Task<JsonElement> BeginFreshEnrollmentAsync(
        CancellationToken cancellationToken = default) =>
        SendAsync(new
        {
            action = "begin_fresh_enrollment",
            event_id = Guid.NewGuid()
        }, cancellationToken, PipeName, TimeSpan.FromSeconds(35));

    public static async Task SyncAsync(
        StarDeskCaptureSnapshot capture,
        CancellationToken cancellationToken = default)
    {
        if (string.IsNullOrWhiteSpace(capture.DeviceId) ||
            string.IsNullOrWhiteSpace(capture.VerificationCode) ||
            string.IsNullOrWhiteSpace(capture.InviteUrl))
            throw new InvalidOperationException("STARDESK_THREE_FIELD_CAPTURE_REQUIRED");

        await SendWithRetryAsync(new
        {
            action = "pairing_refresh",
            event_id = Guid.NewGuid(),
            stardesk_device_id = capture.DeviceId,
            verification_code = capture.VerificationCode,
            invite_url = capture.InviteUrl
        }, cancellationToken);
    }

    public static async Task<AgentSessionEventResult> SendSessionEventAsync(
        string eventType,
        CancellationToken cancellationToken = default)
    {
        var normalized = (eventType ?? "").Trim().ToLowerInvariant();
        if (normalized is not ("connected" or "ended" or "monitor_lost"))
            throw new ArgumentOutOfRangeException(nameof(eventType), "STARDESK_SESSION_EVENT_INVALID");

        var response = await SendWithRetryAsync(new
        {
            action = "session_event",
            event_type = normalized,
            event_id = Guid.NewGuid()
        }, cancellationToken);

        var stopRequired = ReadBoolean(response, "stop_session_required");
        var stopCommandText = ReadString(response, "stop_command_id");
        Guid? stopCommandId = Guid.TryParse(stopCommandText, out var parsedStopCommand)
            ? parsedStopCommand
            : null;
        long lastEventSequence = 0;
        if (response.TryGetProperty("last_session_event_seq", out var sequenceValue) &&
            sequenceValue.ValueKind == JsonValueKind.Number)
            sequenceValue.TryGetInt64(out lastEventSequence);
        return new AgentSessionEventResult(
            normalized,
            ReadString(response, "session_status") ?? "unknown",
            ReadString(response, "host_state") ?? "unknown",
            stopRequired,
            stopCommandId,
            ReadString(response, "session_id"),
            ReadString(response, "reason") ?? "",
            lastEventSequence);
    }

    public static async Task<AgentMonitorSnapshot> SendMonitorHeartbeatAsync(
        CancellationToken cancellationToken = default)
    {
        var response = await SendAsync(new
        {
            action = "monitor_heartbeat",
            event_id = Guid.NewGuid()
        }, cancellationToken, MonitorPipeName, TimeSpan.FromSeconds(5));

        AgentStopCommand? stopCommand = null;
        var required = ReadBoolean(response, "stop_session_required");
        var commandId = ReadString(response, "stop_command_id");
        if (required && Guid.TryParse(commandId, out var parsedCommandId))
            stopCommand = new AgentStopCommand(
                parsedCommandId,
                ReadString(response, "session_id"),
                ReadString(response, "stop_reason") ?? "unknown");

        long lastEventSequence = 0;
        if (response.TryGetProperty("last_session_event_seq", out var sequenceValue) &&
            sequenceValue.ValueKind == JsonValueKind.Number)
            sequenceValue.TryGetInt64(out lastEventSequence);

        return new AgentMonitorSnapshot(
            stopCommand,
            ReadString(response, "active_coin_session_id"),
            ReadString(response, "host_state") ?? "unknown",
            lastEventSequence);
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

    private static async Task<JsonElement> SendWithRetryAsync(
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

    private static string? ReadString(JsonElement element, string property) =>
        element.TryGetProperty(property, out var value) &&
        value.ValueKind == JsonValueKind.String
            ? value.GetString()
            : null;

    private static bool ReadBoolean(JsonElement element, string property) =>
        element.TryGetProperty(property, out var value) &&
        value.ValueKind == JsonValueKind.True;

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

public sealed record AgentMonitorSnapshot(
    AgentStopCommand? StopCommand,
    string? ActiveCoinSessionId,
    string HostState,
    long LastSessionEventSequence);

public sealed record AgentSessionEventResult(
    string EventType,
    string SessionStatus,
    string HostState,
    bool StopRequired,
    Guid? StopCommandId,
    string? SessionId,
    string Reason,
    long LastSessionEventSequence)
{
    public bool IsAuthorizedConnected =>
        EventType == "connected" &&
        SessionStatus == "connected" &&
        !StopRequired &&
        HostState == "active";

    public AgentStopCommand? ToStopCommand() =>
        StopRequired && StopCommandId.HasValue
            ? new AgentStopCommand(StopCommandId.Value, SessionId, Reason)
            : null;
}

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
