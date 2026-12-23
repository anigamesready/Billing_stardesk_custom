using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace AniGamesReady.Agent.Shared;

public sealed class AgentConfig
{
    public string AgentDeviceId { get; set; } = "";
    public string AgentToken { get; set; } = "";
    public string AgentTokenHash { get; set; } = "";
    public string PairCode { get; set; } = "";
    public string PairCodeHash { get; set; } = "";
    public bool IsPaired { get; set; }
    public bool IsRevoked { get; set; }
}

internal sealed class StoredAgentConfig
{
    public string AgentDeviceId { get; set; } = "";
    public string ProtectedToken { get; set; } = "";
    public string AgentTokenHash { get; set; } = "";
    public string PairCode { get; set; } = "";
    public string PairCodeHash { get; set; } = "";
    public bool IsPaired { get; set; }
    public bool IsRevoked { get; set; }
}

public sealed class AgentStatus
{
    public string AgentDeviceId { get; set; } = "";
    public string State { get; set; } = "STARTING";
    public string PairingCode { get; set; } = "";
    public bool IsPaired { get; set; }
    public string Message { get; set; } = "";
    public DateTimeOffset? LastHeartbeatUtc { get; set; }
    public string AgentVersion { get; set; } = "0.3.18";
    public string StarDeskDeviceId { get; set; } = "";
    public DateTimeOffset? LastStarDeskSyncUtc { get; set; }
    public string WolRelayId { get; set; } = "";
    public string WolRelayName { get; set; } = "";
    public string WolRelayStatus { get; set; } = "";
    // Written by Agent Service from its authoritative idle counter. Tray only displays this snapshot.
    public bool AutoSleepCountdownActive { get; set; }
    public int AutoSleepCountdownSecondsRemaining { get; set; }
    public string AutoSleepCountdownState { get; set; } = "UNKNOWN";
    public DateTimeOffset? AutoSleepCountdownUpdatedUtc { get; set; }
}

public static class AgentStorage
{
    private static readonly byte[] Entropy = Encoding.UTF8.GetBytes("AniGamesReady-StarDesk-Agent-v1");
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true };
    private static readonly object StatusWriteLock = new();
    public static string RootDirectory => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
        "AniGamesReady", "StarDeskAgent");
    private static string PrivateDirectory => Path.Combine(RootDirectory, "private");
    private static string ConfigPath => Path.Combine(PrivateDirectory, "agent.json");
    public static string StatusPath => Path.Combine(RootDirectory, "status.json");

    public static AgentConfig LoadOrCreate()
    {
        Directory.CreateDirectory(PrivateDirectory);
        if (File.Exists(ConfigPath))
        {
            try
            {
                var stored = JsonSerializer.Deserialize<StoredAgentConfig>(File.ReadAllText(ConfigPath))
                    ?? throw new InvalidDataException("AGENT_CONFIG_EMPTY");
                var encrypted = Convert.FromBase64String(stored.ProtectedToken);
                var token = Encoding.UTF8.GetString(ProtectedData.Unprotect(
                    encrypted, Entropy, DataProtectionScope.CurrentUser));
                if (string.IsNullOrWhiteSpace(stored.AgentDeviceId) ||
                    string.IsNullOrWhiteSpace(token) ||
                    Hash(token) != stored.AgentTokenHash)
                    throw new InvalidDataException("AGENT_CONFIG_INVALID");
                return new AgentConfig
                {
                    AgentDeviceId = stored.AgentDeviceId,
                    AgentToken = token,
                    AgentTokenHash = stored.AgentTokenHash,
                    PairCode = stored.PairCode,
                    PairCodeHash = stored.PairCodeHash,
                    IsPaired = stored.IsPaired,
                    IsRevoked = stored.IsRevoked
                };
            }
            catch (Exception ex)
            {
                throw new InvalidOperationException(
                    "Credential Agent tidak dapat dibuka oleh akun service Windows. Jangan hapus file private/agent.json; periksa akun service atau lakukan pemulihan Agent.",
                    ex);
            }
        }

        var rawToken = Base64Url(RandomNumberGenerator.GetBytes(32));
        var pairCode = RandomNumberGenerator.GetInt32(0, 100_000_000).ToString("D8");
        var config = new AgentConfig
        {
            AgentDeviceId = Guid.NewGuid().ToString("D"),
            AgentToken = rawToken,
            AgentTokenHash = Hash(rawToken),
            PairCode = pairCode,
            PairCodeHash = Hash(pairCode),
            IsPaired = false,
            IsRevoked = false
        };
        Save(config);
        return config;
    }

    public static void BeginPairingRecovery(AgentConfig config)
    {
        if (string.IsNullOrWhiteSpace(config.AgentDeviceId) ||
            string.IsNullOrWhiteSpace(config.AgentToken) ||
            Hash(config.AgentToken) != config.AgentTokenHash)
            throw new InvalidDataException("AGENT_CONFIG_INVALID");

        // Keep the LocalSystem DPAPI identity/token; rotate only the one-time Owner code.
        var pairCode = RandomNumberGenerator.GetInt32(0, 100_000_000).ToString("D8");
        config.PairCode = pairCode;
        config.PairCodeHash = Hash(pairCode);
        config.IsPaired = false;
        Save(config);
    }

    public static AgentConfig RotateRevokedIdentity(AgentConfig config)
    {
        if (config is null || !config.IsRevoked)
            throw new InvalidOperationException("AGENT_IDENTITY_RESET_REQUIRES_REVOKED_STATE");
        if (string.IsNullOrWhiteSpace(config.AgentDeviceId) ||
            string.IsNullOrWhiteSpace(config.AgentToken) ||
            Hash(config.AgentToken) != config.AgentTokenHash)
            throw new InvalidDataException("AGENT_CONFIG_INVALID");

        // Run by the LocalSystem Windows Service so DPAPI CurrentUser protection
        // is applied under the same Windows identity that owns agent.json.
        // The old server-side row/token remains revoked; only the local identity is rotated.
        var replacement = new AgentConfig
        {
            AgentDeviceId = Guid.NewGuid().ToString("D"),
            AgentToken = Base64Url(RandomNumberGenerator.GetBytes(32)),
            PairCode = RandomNumberGenerator.GetInt32(0, 100_000_000).ToString("D8"),
            IsPaired = false,
            IsRevoked = false
        };
        replacement.AgentTokenHash = Hash(replacement.AgentToken);
        replacement.PairCodeHash = Hash(replacement.PairCode);
        Save(replacement);
        return replacement;
    }

    public static void Save(AgentConfig config)
    {
        Directory.CreateDirectory(PrivateDirectory);
        var protectedToken = ProtectedData.Protect(
            Encoding.UTF8.GetBytes(config.AgentToken), Entropy, DataProtectionScope.CurrentUser);
        var stored = new StoredAgentConfig
        {
            AgentDeviceId = config.AgentDeviceId,
            ProtectedToken = Convert.ToBase64String(protectedToken),
            AgentTokenHash = config.AgentTokenHash,
            PairCode = config.IsPaired ? "" : config.PairCode,
            PairCodeHash = config.IsPaired ? "" : config.PairCodeHash,
            IsPaired = config.IsPaired,
            IsRevoked = config.IsRevoked
        };
        var temp = ConfigPath + ".tmp";
        File.WriteAllText(temp, JsonSerializer.Serialize(stored, JsonOptions));
        File.Move(temp, ConfigPath, true);
    }

    public static void WriteStatus(AgentStatus status)
    {
        lock (StatusWriteLock)
        {
            Directory.CreateDirectory(RootDirectory);
            var temp = StatusPath + ".tmp";
            File.WriteAllText(temp, JsonSerializer.Serialize(status, JsonOptions));
            File.Move(temp, StatusPath, true);
        }
    }

    public static AgentStatus? ReadStatus()
    {
        try
        {
            if (!File.Exists(StatusPath)) return null;
            return JsonSerializer.Deserialize<AgentStatus>(File.ReadAllText(StatusPath));
        }
        catch
        {
            return null;
        }
    }

    public static string Hash(string value) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(value))).ToLowerInvariant();

    private static string Base64Url(byte[] value) =>
        Convert.ToBase64String(value).TrimEnd('=').Replace('+', '-').Replace('/', '_');
}

public sealed class AgentApiClient
{
    public const string GatewayHost = "ani-games-db-android-stage-gateway.anigamesready.workers.dev";
    public const int GatewayPort = 443;
    private static readonly IPAddress[] GatewayAddresses =
    [
        IPAddress.Parse("104.18.13.15"),
        IPAddress.Parse("104.18.12.15")
    ];
    private const string RpcBase =
        "https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk/rest/v1/rpc/";
    private static readonly HttpClient Client = new(CreateHandler())
    {
        Timeout = TimeSpan.FromSeconds(20)
    };

    private static SocketsHttpHandler CreateHandler() => new()
    {
        AutomaticDecompression = System.Net.DecompressionMethods.GZip | System.Net.DecompressionMethods.Deflate,
        ConnectTimeout = TimeSpan.FromSeconds(10),
        PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        UseProxy = false,
        ConnectCallback = ConnectGatewayAsync
    };

    // Match the Android clients: pin the TCP destination to the known Cloudflare
    // anycast IPv4 addresses, but let HttpClient perform normal TLS SNI and
    // certificate/hostname validation against the original workers.dev URI.
    // No custom certificate callback or trust bypass is installed.
    private static async ValueTask<Stream> ConnectGatewayAsync(
        SocketsHttpConnectionContext context,
        CancellationToken cancellationToken)
    {
        var endpoint = context.DnsEndPoint;
        if (!string.Equals(endpoint.Host, GatewayHost, StringComparison.OrdinalIgnoreCase) ||
            endpoint.Port != GatewayPort)
            throw new HttpRequestException("AGENT_GATEWAY_ENDPOINT_NOT_ALLOWED");

        Exception? lastError = null;
        foreach (var address in GatewayAddresses)
        {
            var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp)
            {
                NoDelay = true
            };
            try
            {
                await socket.ConnectAsync(new IPEndPoint(address, GatewayPort), cancellationToken);
                if (socket.RemoteEndPoint is not IPEndPoint remote ||
                    !GatewayAddresses.Contains(remote.Address))
                    throw new IOException("AGENT_GATEWAY_PIN_VALIDATION_FAILED");
                return new NetworkStream(socket, ownsSocket: true);
            }
            catch (OperationCanceledException)
            {
                socket.Dispose();
                throw;
            }
            catch (Exception ex) when (ex is SocketException or IOException)
            {
                lastError = ex;
                socket.Dispose();
            }
        }

        throw new HttpRequestException("CLOUDFLARE_PINNED_GATEWAY_CONNECT_FAILED", lastError);
    }

    public static string DescribeFailure(Exception error)
    {
        var parts = new List<string>();
        Exception? current = error;
        for (var depth = 0; current is not null && depth < 4; depth++, current = current.InnerException)
        {
            var message = (current.Message ?? "").Replace('\r', ' ').Replace('\n', ' ').Trim();
            if (message.Length > 180) message = message[..180];
            var detail = string.IsNullOrWhiteSpace(message) ? current.GetType().Name : current.GetType().Name + ": " + message;
            parts.Add(detail);
        }
        return string.Join(" | ", parts);
    }

    public async Task<JsonElement> RpcAsync(
        string name, object payload, string? bearerToken, CancellationToken cancellationToken)
    {
        if (!System.Text.RegularExpressions.Regex.IsMatch(name, "^[a-z0-9_]{1,80}$"))
            throw new ArgumentException("RPC_NAME_INVALID", nameof(name));

        using var request = new HttpRequestMessage(HttpMethod.Post, RpcBase + name);
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        if (!string.IsNullOrWhiteSpace(bearerToken))
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearerToken);
        request.Content = new StringContent(
            JsonSerializer.Serialize(payload), Encoding.UTF8, "application/json");

        using var response = await Client.SendAsync(
            request, HttpCompletionOption.ResponseContentRead, cancellationToken);
        var body = await response.Content.ReadAsStringAsync(cancellationToken);
        JsonDocument document;
        try { document = JsonDocument.Parse(string.IsNullOrWhiteSpace(body) ? "{}" : body); }
        catch (JsonException ex) { throw new InvalidOperationException("GATEWAY_INVALID_JSON", ex); }

        using (document)
        {
            var root = document.RootElement.Clone();
            var message = ReadString(root, "message") ?? ReadString(root, "error");
            if (!response.IsSuccessStatusCode ||
                (root.TryGetProperty("ok", out var ok) && ok.ValueKind == JsonValueKind.False))
            {
                var retryAfterSeconds = response.Headers.RetryAfter?.Delta is { } delta
                    ? (int)Math.Ceiling(Math.Max(0, delta.TotalSeconds))
                    : response.Headers.RetryAfter?.Date is { } retryDate
                        ? (int)Math.Ceiling(Math.Max(0, (retryDate - DateTimeOffset.UtcNow).TotalSeconds))
                        : 0;
                if (root.TryGetProperty("retry_after_seconds", out var retryValue))
                {
                    if (retryValue.ValueKind == JsonValueKind.Number && retryValue.TryGetInt32(out var bodyRetry))
                        retryAfterSeconds = bodyRetry;
                    else if (retryValue.ValueKind == JsonValueKind.String &&
                             int.TryParse(retryValue.GetString(), out var bodyRetryString))
                        retryAfterSeconds = bodyRetryString;
                }
                throw new AgentApiException(
                    message ?? $"HTTP_{(int)response.StatusCode}",
                    (int)response.StatusCode,
                    Math.Clamp(retryAfterSeconds, 0, 900));
            }
            return root;
        }
    }

    public static string? ReadString(JsonElement element, string name) =>
        element.ValueKind == JsonValueKind.Object &&
        element.TryGetProperty(name, out var value) &&
        value.ValueKind == JsonValueKind.String ? value.GetString() : null;

    public static bool ReadBoolean(JsonElement element, string name) =>
        element.ValueKind == JsonValueKind.Object &&
        element.TryGetProperty(name, out var value) &&
        (value.ValueKind == JsonValueKind.True ||
         (value.ValueKind == JsonValueKind.String && bool.TryParse(value.GetString(), out var parsed) && parsed));
}

public sealed class AgentApiException : Exception
{
    public int HttpStatusCode { get; }
    public int RetryAfterSeconds { get; }

    public AgentApiException(string message, int httpStatusCode = 0, int retryAfterSeconds = 0)
        : base(message)
    {
        HttpStatusCode = httpStatusCode;
        RetryAfterSeconds = Math.Clamp(retryAfterSeconds, 0, 900);
    }
}
