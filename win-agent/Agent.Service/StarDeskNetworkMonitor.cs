using System.Diagnostics;
using Microsoft.Diagnostics.Tracing;
using Microsoft.Diagnostics.Tracing.Parsers;
using Microsoft.Diagnostics.Tracing.Parsers.Kernel;
using Microsoft.Diagnostics.Tracing.Session;
using Microsoft.Extensions.Logging;

namespace AniGamesReady.Agent.Service;

internal sealed record StarDeskNetworkSnapshot(
    string State,
    bool EtwAvailable,
    bool ServerProcessRunning,
    int ServerProcessCount,
    long LowNetworkDurationMilliseconds,
    long ProcessMissingMilliseconds,
    long ReceivedBytesPerSecond,
    long SentBytesPerSecond);

/// <summary>
/// Reads per-process StarDesk Server network activity from the Windows kernel ETW
/// NetworkTCPIP stream. No database polling, adapter-wide counters or file capture.
/// </summary>
internal sealed class StarDeskNetworkMonitor(ILogger logger)
{
    private const string SessionName = "AniGamesReady.StarDeskAgent.Network.v1";
    private const long LowTrafficThresholdBytesPerSecond = 1024;
    private const long LowTrafficConfirmMilliseconds = 30_000;
    private const long ProcessRefreshMilliseconds = 2_000;
    private const long StopEtwAfterMissingMilliseconds = 10_000;
    private const int RateWindowSamples = 10;

    private readonly object processRefreshLock = new();
    private readonly object sampleLock = new();
    private int[] trackedProcessIds = Array.Empty<int>();
    private int processDiscoveryAvailable;
    private int etwAvailable;
    private long nextProcessRefreshTick64;
    private long processFirstSeenTick64;
    private long processMissingSinceTick64;
    private long lowTrafficSinceTick64;
    private long receivedTotal;
    private long sentTotal;
    private long lastReceivedTotal;
    private long lastSentTotal;
    private long historyStartedTick64;
    private int sampleIndex;
    private int sampleCount;
    private readonly long[] receivedSamples = new long[RateWindowSamples];
    private readonly long[] sentSamples = new long[RateWindowSamples];

    public Task RunAsync(CancellationToken cancellationToken) =>
        Task.Run(() => RunEtwLoop(cancellationToken), CancellationToken.None);

    public StarDeskNetworkSnapshot ReadSnapshot()
    {
        var now = Environment.TickCount64;
        RefreshTrackedProcesses(now);
        var ids = Volatile.Read(ref trackedProcessIds);
        var processRunning = ids.Length > 0;
        var discoveryKnown = Volatile.Read(ref processDiscoveryAvailable) == 1;
        var etwReady = Volatile.Read(ref etwAvailable) == 1;

        if (!discoveryKnown)
            return new StarDeskNetworkSnapshot("UNKNOWN", etwReady, processRunning, ids.Length, 0, 0, 0, 0);

        if (!processRunning)
        {
            var missingSince = Interlocked.Read(ref processMissingSinceTick64);
            var missingFor = missingSince > 0 ? Math.Max(0, now - missingSince) : 0;
            lock (sampleLock)
            {
                ResetRateWindow(now);
                lowTrafficSinceTick64 = 0;
            }
            return new StarDeskNetworkSnapshot("NO_PROCESS", etwReady, false, 0, 0, missingFor, 0, 0);
        }

        if (!etwReady)
            return new StarDeskNetworkSnapshot("UNKNOWN", false, true, ids.Length, 0, 0, 0, 0);

        lock (sampleLock)
        {
            if (processFirstSeenTick64 == 0)
            {
                processFirstSeenTick64 = now;
                lowTrafficSinceTick64 = now;
                ResetRateWindow(now);
            }

            var currentReceived = Interlocked.Read(ref receivedTotal);
            var currentSent = Interlocked.Read(ref sentTotal);
            var receivedDelta = Math.Max(0, currentReceived - lastReceivedTotal);
            var sentDelta = Math.Max(0, currentSent - lastSentTotal);
            lastReceivedTotal = currentReceived;
            lastSentTotal = currentSent;

            receivedSamples[sampleIndex] = receivedDelta;
            sentSamples[sampleIndex] = sentDelta;
            sampleIndex = (sampleIndex + 1) % RateWindowSamples;
            sampleCount = Math.Min(RateWindowSamples, sampleCount + 1);

            long receivedWindow = 0;
            long sentWindow = 0;
            for (var i = 0; i < sampleCount; i++)
            {
                receivedWindow += receivedSamples[i];
                sentWindow += sentSamples[i];
            }

            var windowMilliseconds = sampleCount >= RateWindowSamples
                ? RateWindowSamples * 1000L
                : Math.Max(1000, now - historyStartedTick64);
            var receivedBps = receivedWindow * 1000L / windowMilliseconds;
            var sentBps = sentWindow * 1000L / windowMilliseconds;
            if (receivedBps + sentBps > LowTrafficThresholdBytesPerSecond)
            {
                lowTrafficSinceTick64 = 0;
                return new StarDeskNetworkSnapshot("ACTIVE", true, true, ids.Length, 0, 0, receivedBps, sentBps);
            }

            if (lowTrafficSinceTick64 == 0)
                lowTrafficSinceTick64 = now;
            var lowFor = Math.Max(0, now - lowTrafficSinceTick64);
            var state = lowFor >= LowTrafficConfirmMilliseconds ? "LOW" : "WARMUP";
            return new StarDeskNetworkSnapshot(state, true, true, ids.Length, lowFor, 0, receivedBps, sentBps);
        }
    }

    private void RunEtwLoop(CancellationToken cancellationToken)
    {
        while (!cancellationToken.IsCancellationRequested)
        {
            RefreshTrackedProcesses(Environment.TickCount64);
            if (Volatile.Read(ref processDiscoveryAvailable) != 1 ||
                Volatile.Read(ref trackedProcessIds).Length == 0)
            {
                cancellationToken.WaitHandle.WaitOne(TimeSpan.FromSeconds(2));
                continue;
            }

            try
            {
                // Only start kernel ETW while StarDesk Server exists. The process
                // watchdog closes the session after a confirmed 10s absence.
                using var session = new TraceEventSession(SessionName)
                {
                    BufferSizeMB = 4,
                    StopOnDispose = true
                };
                session.EnableKernelProvider(KernelTraceEventParser.Keywords.NetworkTCPIP);
                using var source = session.Source;
                var kernel = source.Kernel;

                kernel.TcpIpSend += data => Record(data.ProcessID, data.size, sent: true);
                kernel.TcpIpRecv += data => Record(data.ProcessID, data.size, sent: false);
                kernel.TcpIpSendIPV6 += data => Record(data.ProcessID, data.size, sent: true);
                kernel.TcpIpRecvIPV6 += data => Record(data.ProcessID, data.size, sent: false);
                kernel.UdpIpSend += data => Record(data.ProcessID, data.size, sent: true);
                kernel.UdpIpRecv += data => Record(data.ProcessID, data.size, sent: false);
                kernel.UdpIpSendIPV6 += data => Record(data.ProcessID, data.size, sent: true);
                kernel.UdpIpRecvIPV6 += data => Record(data.ProcessID, data.size, sent: false);

                using var processWatchdog = new Timer(_ =>
                {
                    try
                    {
                        RefreshTrackedProcesses(Environment.TickCount64);
                        var idsNow = Volatile.Read(ref trackedProcessIds);
                        var missingSince = Interlocked.Read(ref processMissingSinceTick64);
                        if (idsNow.Length == 0 &&
                            missingSince > 0 &&
                            Environment.TickCount64 - missingSince >= StopEtwAfterMissingMilliseconds)
                            session.Stop(noThrow: true);
                    }
                    catch (Exception ex)
                    {
                        logger.LogDebug(ex, "StarDesk Server ETW process watchdog check failed.");
                    }
                }, null, TimeSpan.FromSeconds(2), TimeSpan.FromSeconds(2));

                Volatile.Write(ref etwAvailable, 1);
                logger.LogInformation("StarDesk Server per-process network monitor started (ETW TCP/UDP IPv4/IPv6).");
                using var stopRegistration = cancellationToken.Register(() =>
                {
                    try { session.Stop(noThrow: true); }
                    catch { /* Service shutdown owns the lifetime. */ }
                });
                source.Process();
            }
            catch (Exception ex) when (!cancellationToken.IsCancellationRequested)
            {
                Volatile.Write(ref etwAvailable, 0);
                logger.LogWarning(ex,
                    "StarDesk Server ETW monitor unavailable; network state is UNKNOWN and cannot stop a session.");
                cancellationToken.WaitHandle.WaitOne(TimeSpan.FromSeconds(20));
            }
            finally
            {
                Volatile.Write(ref etwAvailable, 0);
            }

            if (!cancellationToken.IsCancellationRequested)
                cancellationToken.WaitHandle.WaitOne(TimeSpan.FromSeconds(2));
        }
    }

    private void Record(int processId, int byteCount, bool sent)
    {
        if (byteCount <= 0 || byteCount > 16 * 1024 * 1024)
            return;
        if (Array.IndexOf(Volatile.Read(ref trackedProcessIds), processId) < 0)
            return;
        if (sent) Interlocked.Add(ref sentTotal, byteCount);
        else Interlocked.Add(ref receivedTotal, byteCount);
    }

    private void RefreshTrackedProcesses(long now)
    {
        if (now < Interlocked.Read(ref nextProcessRefreshTick64))
            return;

        lock (processRefreshLock)
        {
            if (now < nextProcessRefreshTick64)
                return;
            Interlocked.Exchange(ref nextProcessRefreshTick64, now + ProcessRefreshMilliseconds);
            try
            {
                var discovered = new List<int>();
                foreach (var name in new[] { "StarDeskServer", "StarDesk Server" })
                {
                    foreach (var process in Process.GetProcessesByName(name))
                    {
                        using (process)
                            if (process.Id > 0) discovered.Add(process.Id);
                    }
                }

                var next = discovered.Distinct().OrderBy(id => id).ToArray();
                var previous = Volatile.Read(ref trackedProcessIds);
                var changed = !previous.SequenceEqual(next);
                Volatile.Write(ref trackedProcessIds, next);
                Volatile.Write(ref processDiscoveryAvailable, 1);

                if (next.Length == 0)
                {
                    if (previous.Length > 0 || Interlocked.Read(ref processMissingSinceTick64) == 0)
                        Interlocked.Exchange(ref processMissingSinceTick64, now);
                    Interlocked.Exchange(ref processFirstSeenTick64, 0);
                }
                else
                {
                    Interlocked.Exchange(ref processMissingSinceTick64, 0);
                    if (previous.Length == 0 || changed)
                    {
                        Interlocked.Exchange(ref processFirstSeenTick64, now);
                        Interlocked.Exchange(ref lowTrafficSinceTick64, now);
                        lock (sampleLock) ResetRateWindow(now);
                    }
                }
            }
            catch (Exception ex)
            {
                Volatile.Write(ref processDiscoveryAvailable, 0);
                logger.LogDebug(ex, "StarDesk Server process discovery is temporarily unavailable.");
            }
        }
    }

    private void ResetRateWindow(long now)
    {
        Array.Clear(receivedSamples, 0, receivedSamples.Length);
        Array.Clear(sentSamples, 0, sentSamples.Length);
        sampleIndex = 0;
        sampleCount = 0;
        historyStartedTick64 = now;
        lastReceivedTotal = Interlocked.Read(ref receivedTotal);
        lastSentTotal = Interlocked.Read(ref sentTotal);
    }
}
