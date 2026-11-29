using System.Drawing;
using System.Windows.Forms;
using AniGamesReady.Agent.Shared;

namespace AniGamesReady.Agent.Tray;

public sealed class AgentTrayForm : Form
{
    private readonly Label stateLabel = new();
    private readonly Label detailLabel = new();
    private readonly Label deviceIdLabel = new();
    private readonly Label codeLabel = new();
    private readonly Button copyButton = new();
    private readonly Button refreshButton = new();
    private readonly Button syncButton = new();
    private readonly Label starDeskLabel = new();
    private readonly Label autoSyncLabel = new();
    private readonly NotifyIcon trayIcon;
    private readonly System.Windows.Forms.Timer refreshTimer = new();
    private readonly System.Windows.Forms.Timer monitorHeartbeatTimer = new();
    private readonly System.Windows.Forms.Timer inviteRefreshTimer = new();
    private readonly System.Windows.Forms.Timer standbyGuardTimer = new();
    private static readonly TimeSpan InviteRefreshInterval = TimeSpan.FromMinutes(5);
    private static readonly TimeSpan InviteRefreshRetryInterval = TimeSpan.FromMinutes(1);
    private DateTimeOffset? lastInviteRefreshUtc;
    private DateTimeOffset? nextStarDeskLaunchRetryUtc;
    private bool inviteRefreshBusy;
    private bool standbyGuardBusy;
    private bool manualSyncPending;
    private AgentStatus? currentStatus;
    private bool allowClose;
    private bool manualSyncBusy;
    private bool monitorHeartbeatBusy;
    private string lastSyncedFingerprint = "";
    private string lastObservedPairFingerprint = "";
    private bool? previousSessionActive;
    private bool remoteSessionStateKnown;
    private bool remoteSessionActive;
    private bool pendingSyncAfterIdle;
    private bool retrySyncOnNextWindowEvent;
    private bool monitorLostSent;
    private DateTimeOffset? unknownSinceUtc;
    private bool starDeskWindowWasOpen;
    private CancellationTokenSource? starDeskEventDebounce;
    private StarDeskWindowEventWatcher? starDeskWatcher;
    private readonly SemaphoreSlim sessionEventGate = new(1, 1);
    private readonly SemaphoreSlim probeGate = new(1, 1);

    public AgentTrayForm()
    {
        Text = "Ani Games Ready — StarDesk Agent";
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = true;
        ClientSize = new Size(520, 382);
        BackColor = Color.FromArgb(7, 16, 31);
        ForeColor = Color.FromArgb(237, 246, 255);
        Font = new Font("Segoe UI", 9F);

        var brand = new Label
        {
            Text = "ANI GAMES READY  •  STAR DESK AGENT",
            ForeColor = Color.FromArgb(85, 216, 255),
            Font = new Font("Segoe UI", 12F, FontStyle.Bold),
            AutoSize = false,
            Location = new Point(22, 18),
            Size = new Size(475, 30)
        };
        Controls.Add(brand);

        stateLabel.SetBounds(22, 62, 470, 36);
        stateLabel.Font = new Font("Segoe UI", 16F, FontStyle.Bold);
        stateLabel.Text = "MEMUAT STATUS…";
        Controls.Add(stateLabel);

        detailLabel.SetBounds(22, 105, 475, 52);
        detailLabel.ForeColor = Color.FromArgb(160, 184, 207);
        detailLabel.Text = "Service Windows bekerja di latar belakang.";
        detailLabel.AutoEllipsis = true;
        Controls.Add(detailLabel);

        deviceIdLabel.SetBounds(22, 168, 475, 34);
        deviceIdLabel.ForeColor = Color.FromArgb(181, 209, 232);
        Controls.Add(deviceIdLabel);

        codeLabel.SetBounds(22, 207, 475, 42);
        codeLabel.Font = new Font("Consolas", 22F, FontStyle.Bold);
        codeLabel.ForeColor = Color.FromArgb(142, 233, 255);
        Controls.Add(codeLabel);

        copyButton.Text = "Salin kode pairing";
        copyButton.SetBounds(22, 302, 160, 38);
        copyButton.Click += (_, _) => CopyPairingCode();
        Controls.Add(copyButton);

        starDeskLabel.SetBounds(22, 246, 475, 18);
        starDeskLabel.ForeColor = Color.FromArgb(151, 225, 255);
        starDeskLabel.Text = "StarDesk: belum disinkronkan";
        starDeskLabel.AutoEllipsis = true;
        Controls.Add(starDeskLabel);

        autoSyncLabel.SetBounds(22, 268, 475, 20);
        autoSyncLabel.ForeColor = Color.FromArgb(112, 237, 189);
        autoSyncLabel.AutoEllipsis = true;
        autoSyncLabel.Text = "Auto-sync: menunggu Windows Agent dipasangkan.";
        Controls.Add(autoSyncLabel);

        refreshButton.Text = "Refresh status";
        refreshButton.SetBounds(190, 302, 135, 38);
        refreshButton.Click += (_, _) => RefreshStatus();
        Controls.Add(refreshButton);

        syncButton.Text = "Sinkronkan StarDesk";
        syncButton.SetBounds(335, 302, 162, 38);
        syncButton.Click += async (_, _) => await SyncStarDeskAsync();
        syncButton.Enabled = false;
        Controls.Add(syncButton);

        var foot = new Label
        {
            Text = "Tutup jendela atau tekan X untuk menyembunyikan ke system tray. Service Agent tetap berjalan.",
            ForeColor = Color.FromArgb(125, 151, 178),
            AutoSize = false,
            Location = new Point(22, 350),
            Size = new Size(475, 24),
            Font = new Font("Segoe UI", 8F)
        };
        Controls.Add(foot);

        var menu = new ContextMenuStrip();
        menu.Items.Add("Buka Ani Games Ready Agent", null, (_, _) => ShowWindow());
        menu.Items.Add("Salin kode pairing", null, (_, _) => CopyPairingCode());
        menu.Items.Add("Sinkronkan StarDesk", null, async (_, _) => await SyncStarDeskAsync());
        menu.Items.Add("Sembunyikan ke tray", null, (_, _) => HideWindow());
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Keluar Agent Desktop", null, (_, _) => ExitAgentDesktop());

        trayIcon = new NotifyIcon
        {
            Icon = SystemIcons.Application,
            Text = "Ani Games Ready StarDesk Agent",
            Visible = true,
            ContextMenuStrip = menu
        };
        trayIcon.DoubleClick += (_, _) => ShowWindow();

        refreshTimer.Interval = 2000;
        refreshTimer.Tick += (_, _) => RefreshStatus();
        refreshTimer.Start();

        // Local liveness only: this does not copy credentials or sync the pairing.
        monitorHeartbeatTimer.Interval = 15000;
        monitorHeartbeatTimer.Tick += async (_, _) => await SendMonitorHeartbeatAsync();
        monitorHeartbeatTimer.Start();

        // Credential refresh runs every five minutes, only after a positive IDLE reading.
        // ACTIVE/UNKNOWN sessions never trigger a StarDesk UI or clipboard action.
        inviteRefreshTimer.Interval = 15_000;
        inviteRefreshTimer.Tick += async (_, _) => await RefreshInviteIfDueAsync();
        inviteRefreshTimer.Start();

        // Reopen StarDesk only in confirmed standby if its process was closed.
        standbyGuardTimer.Interval = 2000;
        standbyGuardTimer.Tick += async (_, _) => await EnsureStarDeskRunningInStandbyAsync();
        standbyGuardTimer.Start();

        try
        {
            starDeskWatcher = new StarDeskWindowEventWatcher();
            starDeskWatcher.StarDeskChanged += OnStarDeskWindowChanged;
            autoSyncLabel.Text = "Event sync: memantau perubahan jendela StarDesk.";
        }
        catch
        {
            autoSyncLabel.Text = "Event sync belum aktif. Restart Agent setelah memeriksa izin Windows.";
        }

        Shown += async (_, _) =>
        {
            RefreshStatus();
            if (currentStatus?.IsPaired == true &&
                !StarDeskHostSupervisor.IsRunning())
            {
                // No host process means the previous session cannot remain billable.
                // Recover the installed StarDesk executable without touching another app.
                await SendSessionEventOnceAsync("ended", CancellationToken.None);
                previousSessionActive = false;
                remoteSessionStateKnown = true;
                remoteSessionActive = false;
                pendingSyncAfterIdle = true;
                if (StarDeskHostSupervisor.TryLaunchIfMissing(out var launchReason))
                    await Task.Delay(1500);
                else
                    autoSyncLabel.Text = "StarDesk belum terbuka ulang • " + launchReason;
            }
            await ProbeStarDeskAsync(null, CancellationToken.None);
        };
        FormClosing += OnFormClosing;
        Resize += (_, _) => { if (WindowState == FormWindowState.Minimized) HideWindow(); };
    }

    private void RefreshStatus()
    {
        currentStatus = AgentStorage.ReadStatus();
        if (currentStatus is null)
        {
            stateLabel.Text = "SERVICE BELUM SIAP";
            stateLabel.ForeColor = Color.FromArgb(255, 209, 139);
            detailLabel.Text = "Pastikan Windows Service Ani Games Ready StarDesk Agent sudah terpasang dan berjalan.";
            deviceIdLabel.Text = "";
            codeLabel.Text = "";
            copyButton.Enabled = false;
            syncButton.Enabled = false;
            starDeskLabel.Text = "StarDesk: service belum siap";
            return;
        }

        stateLabel.Text = currentStatus.State;
        stateLabel.ForeColor = currentStatus.State switch
        {
            "ONLINE" => Color.FromArgb(112, 237, 189),
            "MENUNGGU OWNER" => Color.FromArgb(255, 209, 139),
            "REVOKED" or "ERROR" => Color.FromArgb(255, 157, 176),
            _ => Color.FromArgb(85, 216, 255)
        };
        detailLabel.Text = currentStatus.Message +
            (currentStatus.LastHeartbeatUtc.HasValue
                ? Environment.NewLine + "Heartbeat: " + currentStatus.LastHeartbeatUtc.Value.ToLocalTime().ToString("dd MMM yyyy HH:mm:ss")
                : "");
        deviceIdLabel.Text = "Agent Device ID: " + currentStatus.AgentDeviceId;
        codeLabel.Text = currentStatus.IsPaired || string.IsNullOrWhiteSpace(currentStatus.PairingCode)
            ? "PAIRING SUDAH SELESAI"
            : "KODE: " + currentStatus.PairingCode;
        copyButton.Enabled = !currentStatus.IsPaired && !string.IsNullOrWhiteSpace(currentStatus.PairingCode);
        // Keep manual sync available in standby and ACTIVE/UNKNOWN. Unsafe requests
        // are queued until the host is positively IDLE.
        syncButton.Enabled = currentStatus.IsPaired && !manualSyncBusy;
        starDeskLabel.Text = string.IsNullOrWhiteSpace(currentStatus.StarDeskDeviceId)
            ? "StarDesk: belum disinkronkan"
            : "StarDesk ID: " + currentStatus.StarDeskDeviceId + " • " + (currentStatus.LastStarDeskSyncUtc?.ToLocalTime().ToString("dd MMM HH:mm:ss") ?? "tersimpan");
        autoSyncLabel.Text = currentStatus.IsPaired
            ? autoSyncLabel.Text
            : "Event sync: menunggu pairing Owner.";
        trayIcon.Text = "Ani Games Ready Agent • " + currentStatus.State;
        lastInviteRefreshUtc ??= currentStatus.LastStarDeskSyncUtc ?? DateTimeOffset.UtcNow;
    }

    private void CopyPairingCode()
    {
        RefreshStatus();
        var code = currentStatus?.PairingCode ?? "";
        if (code.Length != 8)
        {
            MessageBox.Show("Kode pairing belum tersedia atau Agent sudah dipasangkan.",
                "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }
        Clipboard.SetText(code);
        MessageBox.Show("Kode pairing berhasil disalin. Masukkan kode ini pada menu Agent PC di Admin Owner.",
            "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
    }

    private static string Fingerprint(StarDeskCaptureSnapshot capture)
    {
        var material = capture.DeviceId + "\0" + capture.VerificationCode + "\0" + capture.InviteUrl;
        return Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            System.Text.Encoding.UTF8.GetBytes(material))).ToLowerInvariant();
    }

    private static string PairFingerprint(StarDeskCaptureSnapshot capture)
    {
        var material = capture.DeviceId + "\0" + capture.VerificationCode + "\0" + capture.InviteUrl;
        return Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            System.Text.Encoding.UTF8.GetBytes(material))).ToLowerInvariant();
    }

    private async Task SendMonitorHeartbeatAsync()
    {
        if (monitorHeartbeatBusy || AgentStorage.ReadStatus()?.IsPaired != true)
            return;
        monitorHeartbeatBusy = true;
        try
        {
            await AgentCapturePipeClient.SendMonitorHeartbeatAsync();

            // If StarDesk exits without a final WinEvent, close a known active session.
            if ((previousSessionActive == true || monitorLostSent) &&
                System.Diagnostics.Process.GetProcessesByName("StarDesk").Length == 0)
            {
                await SendSessionEventOnceAsync("ended", CancellationToken.None);
                previousSessionActive = false;
                monitorLostSent = false;
                unknownSinceUtc = null;
                remoteSessionStateKnown = true;
                remoteSessionActive = false;
                starDeskWindowWasOpen = false;
                pendingSyncAfterIdle = true;
                autoSyncLabel.Text = "StarDesk ditutup • Coin berhenti; sync menunggu aplikasi dibuka lagi.";
                RefreshStatus();
            }

            // WinEvent is the fast path; this 15-second passive probe reconciles missed events.
            // It does not Copy & Share unless it sees a new, confirmed idle transition.
            await ProbeStarDeskAsync(null, CancellationToken.None);
        }
        catch
        {
            // The Windows Service expires the monitor lease if this local heartbeat stops.
        }
        finally
        {
            monitorHeartbeatBusy = false;
        }
    }

    private void OnStarDeskWindowChanged(object? sender, StarDeskWindowEventArgs e)
    {
        if (IsDisposed || Disposing) return;
        if (InvokeRequired)
        {
            try { BeginInvoke(new Action(() => QueueStarDeskProbe(e))); } catch { }
            return;
        }
        QueueStarDeskProbe(e);
    }

    private void QueueStarDeskProbe(StarDeskWindowEventArgs? e)
    {
        starDeskEventDebounce?.Cancel();
        starDeskEventDebounce?.Dispose();
        starDeskEventDebounce = new CancellationTokenSource();
        var token = starDeskEventDebounce.Token;
        _ = ProcessDebouncedStarDeskEventAsync(e, token);
    }

    private async Task ProcessDebouncedStarDeskEventAsync(
        StarDeskWindowEventArgs? e, CancellationToken cancellationToken)
    {
        try
        {
            // Coalesce bursts of WinEvent notifications into one state transition.
            await Task.Delay(TimeSpan.FromMilliseconds(850), cancellationToken);
            await ProbeStarDeskAsync(e, cancellationToken);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { }
        catch (Exception ex)
        {
            if (remoteSessionStateKnown && !remoteSessionActive)
                retrySyncOnNextWindowEvent = true;
            autoSyncLabel.Text = "Event sync gagal • " + SafeReason(ex.Message) + " • coba lagi pada event StarDesk berikutnya.";
        }
    }

    private async Task ProbeStarDeskAsync(
        StarDeskWindowEventArgs? windowEvent, CancellationToken cancellationToken)
    {
        if (!await probeGate.WaitAsync(0, cancellationToken))
            return;
        try
        {
            if (currentStatus?.IsPaired != true && AgentStorage.ReadStatus()?.IsPaired != true)
            {
                autoSyncLabel.Text = "Event sync: menunggu pairing Owner.";
                return;
            }

            if (windowEvent?.MainWindowDestroyed == true)
            {
                var sessionWasActiveOrLost = previousSessionActive == true || monitorLostSent;
                remoteSessionStateKnown = true;
                remoteSessionActive = false;
                starDeskWindowWasOpen = false;
                pendingSyncAfterIdle = true;
                if (sessionWasActiveOrLost)
                {
                    await SendSessionEventOnceAsync("ended", cancellationToken);
                    previousSessionActive = false;
                    monitorLostSent = false;
                    autoSyncLabel.Text = "StarDesk ditutup setelah sesi • Counter Coin dihentikan; Agent membuka ulang saat standby.";
                }
                else
                {
                    autoSyncLabel.Text = "StarDesk tertutup saat standby • Agent akan membuka ulang otomatis.";
                }
                RefreshStatus();
                return;
            }

            // Passive-only inspection: no navigation, Copy & Share, or credential capture.
            var observed = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(allowCopy: false), cancellationToken);

            if (observed.RemoteSessionStateKnown)
            {
                unknownSinceUtc = null;
                remoteSessionStateKnown = true;
                remoteSessionActive = observed.RemoteSessionActive;
                RefreshStatus();
            }

            if (!observed.RemoteSessionStateKnown)
            {
                unknownSinceUtc ??= DateTimeOffset.UtcNow;
                var unknownDuration = DateTimeOffset.UtcNow - unknownSinceUtc.Value;
                if (!monitorLostSent && unknownDuration >= TimeSpan.FromSeconds(45))
                {
                    await SendSessionEventOnceAsync("monitor_lost", cancellationToken);
                    monitorLostSent = true;
                    pendingSyncAfterIdle = true;
                }

                autoSyncLabel.Text = remoteSessionActive
                    ? (monitorLostSent
                        ? "STATUS REMOTE UNKNOWN • tagihan dihentikan; PC menunggu konfirmasi IDLE."
                        : "STAR DESK UNKNOWN • tidak menyentuh layar sampai status kembali pasti.")
                    : "Menunggu halaman Remote Support StarDesk terbaca • belum ada sync.";
                return;
            }

            if (observed.RemoteSessionActive)
            {
                unknownSinceUtc = null;
                starDeskWindowWasOpen = true;
                pendingSyncAfterIdle = false;
                retrySyncOnNextWindowEvent = false;

                if (previousSessionActive != true || monitorLostSent)
                {
                    await SendSessionEventOnceAsync("connected", cancellationToken);
                    previousSessionActive = true;
                    monitorLostSent = false;
                }

                // If a local operator reopens StarDesk during a renter's session,
                // hide it again so it never covers the rental screen.
                var hidden = observed.WindowHiddenOrMinimized ||
                    await Task.Run(
                        () => StarDeskUiCapture.HideForRemoteSession(observed.WindowHandle),
                        cancellationToken);
                autoSyncLabel.Text = hidden
                    ? "SESI REMOTE AKTIF • StarDesk tersembunyi; Agent dan meter Coin berjalan."
                    : "SESI REMOTE AKTIF • StarDesk belum berhasil disembunyikan; Agent tetap memantau.";
                return;
            }

            // The host UI explicitly reports IDLE here.
            unknownSinceUtc = null;
            var sessionJustEnded = previousSessionActive == true;
            var unknownReconciliation = monitorLostSent;
            var appJustOpened = !starDeskWindowWasOpen;
            var pairFingerprint = PairFingerprint(observed);
            var pairChanged = !string.IsNullOrWhiteSpace(observed.DeviceId) &&
                !string.IsNullOrWhiteSpace(observed.VerificationCode) &&
                !string.Equals(pairFingerprint, lastObservedPairFingerprint, StringComparison.Ordinal);

            if (sessionJustEnded || appJustOpened || pairChanged || manualSyncPending)
                pendingSyncAfterIdle = true;

            if (sessionJustEnded || unknownReconciliation || appJustOpened)
            {
                await SendSessionEventOnceAsync("ended", cancellationToken);
                previousSessionActive = false;
                monitorLostSent = false;
            }

            // The window must be visible in every positively confirmed standby state.
            var restoreAfterIdle = sessionJustEnded ||
                unknownReconciliation || observed.WindowHiddenOrMinimized;
            if (restoreAfterIdle)
            {
                var restored = observed.WindowHandle != IntPtr.Zero &&
                    await Task.Run(
                        () => StarDeskUiCapture.RestoreWindowForStandby(observed.WindowHandle),
                        cancellationToken);
                if (!restored)
                {
                    starDeskWindowWasOpen = false;
                    pendingSyncAfterIdle = true;
                    ScheduleAutoSyncRetry();
                    autoSyncLabel.Text = "HOST IDLE • StarDesk belum bisa ditampilkan; Agent mencoba ulang otomatis.";
                    RefreshStatus();
                    return;
                }

                await Task.Delay(350, cancellationToken);
                observed = await Task.Run(
                    () => StarDeskUiCapture.ReadPartial(allowCopy: false), cancellationToken);
                if (!observed.RemoteSessionStateKnown || observed.RemoteSessionActive)
                {
                    if (observed.RemoteSessionStateKnown)
                    {
                        remoteSessionStateKnown = true;
                        remoteSessionActive = observed.RemoteSessionActive;
                    }
                    autoSyncLabel.Text = "Status berubah saat StarDesk dipulihkan • sync ditahan sampai IDLE terkonfirmasi.";
                    RefreshStatus();
                    return;
                }
                remoteSessionStateKnown = true;
                remoteSessionActive = false;
                RefreshStatus();
            }

            starDeskWindowWasOpen = true;
            if (manualSyncPending)
                pendingSyncAfterIdle = true;

            if (!pendingSyncAfterIdle)
            {
                autoSyncLabel.Text = "HOST IDLE • StarDesk tampil pada halaman Remote Support; auto-sync 5 menit aktif.";
                return;
            }

            var refreshInviteLink = sessionJustEnded || unknownReconciliation ||
                appJustOpened || manualSyncPending;
            var capture = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(
                    forceCopy: true, refreshInviteLink: refreshInviteLink), cancellationToken);

            if (!capture.RemoteSessionStateKnown || capture.RemoteSessionActive ||
                capture.WindowHiddenOrMinimized)
            {
                if (capture.RemoteSessionStateKnown)
                {
                    remoteSessionStateKnown = true;
                    remoteSessionActive = capture.RemoteSessionActive;
                    RefreshStatus();
                }
                pendingSyncAfterIdle = true;
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Capture dibatalkan • status belum aman; sync dicoba ulang setelah IDLE terkonfirmasi.";
                return;
            }

            if (string.IsNullOrWhiteSpace(capture.DeviceId) ||
                string.IsNullOrWhiteSpace(capture.VerificationCode) ||
                string.IsNullOrWhiteSpace(capture.InviteUrl) ||
                (refreshInviteLink && !capture.CopyPairParsed))
            {
                pendingSyncAfterIdle = true;
                retrySyncOnNextWindowEvent = true;
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Copy & Share belum menghasilkan Device ID, Verification Code, dan Invite URL lengkap • coba ulang dalam 1 menit.";
                return;
            }

            lastObservedPairFingerprint = PairFingerprint(capture);
            var fingerprint = Fingerprint(capture);
            if (string.Equals(fingerprint, lastSyncedFingerprint, StringComparison.Ordinal))
            {
                pendingSyncAfterIdle = false;
                manualSyncPending = false;
                retrySyncOnNextWindowEvent = false;
                lastInviteRefreshUtc = DateTimeOffset.UtcNow;
                autoSyncLabel.Text = sessionJustEnded
                    ? "SESI SELESAI • halaman Remote Support dipulihkan; pairing sudah sama dengan DB."
                    : "HOST IDLE • Device ID, kode, dan link sudah cocok dengan DB.";
                RefreshStatus();
                return;
            }

            try
            {
                await AgentCapturePipeClient.SyncAsync(capture, cancellationToken);
                lastSyncedFingerprint = fingerprint;
                lastInviteRefreshUtc = DateTimeOffset.UtcNow;
                pendingSyncAfterIdle = false;
                manualSyncPending = false;
                retrySyncOnNextWindowEvent = false;
                autoSyncLabel.Text = sessionJustEnded
                    ? "SESI SELESAI • Remote Support tampil kembali; kode dan link langsung tersinkron."
                    : "Device ID, Verification Code, dan Invite URL berhasil disinkronkan.";
                RefreshStatus();
            }
            catch (Exception ex)
            {
                pendingSyncAfterIdle = true;
                retrySyncOnNextWindowEvent = true;
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Event sync gagal • " + SafeReason(ex.Message) +
                    " • coba ulang otomatis dalam 1 menit.";
            }
        }
        finally
        {
            probeGate.Release();
        }
    }

    private async Task SendSessionEventOnceAsync(string eventType, CancellationToken cancellationToken)
    {
        await sessionEventGate.WaitAsync(cancellationToken);
        try
        {
            await AgentCapturePipeClient.SendSessionEventAsync(eventType, cancellationToken);
        }
        finally
        {
            sessionEventGate.Release();
        }
    }

    private static string SafeReason(string message)
    {
        const string retryPrefix = "STAR_DESK_EVENT_SYNC_RETRY_EXHAUSTED:";
        var retryIndex = message.IndexOf(retryPrefix, StringComparison.Ordinal);
        if (retryIndex >= 0)
        {
            var code = message[(retryIndex + retryPrefix.Length)..].Trim();
            if (System.Text.RegularExpressions.Regex.IsMatch(
                code, "^[A-Z0-9_]{3,120}$", System.Text.RegularExpressions.RegexOptions.CultureInvariant))
                return "sync gagal • " + code;
        }
        if (System.Text.RegularExpressions.Regex.IsMatch(
            message, "^[A-Z0-9_]{3,120}$", System.Text.RegularExpressions.RegexOptions.CultureInvariant))
            return message;
        if (message.Contains("STAR_DESK_WINDOW_NOT_FOUND", StringComparison.OrdinalIgnoreCase))
            return "StarDesk belum terbuka";
        if (message.Contains("timeout", StringComparison.OrdinalIgnoreCase))
            return "koneksi timeout";
        if (message.Contains("AGENT_PAIRING_REQUIRED", StringComparison.OrdinalIgnoreCase))
            return "Agent belum paired";
        return "koneksi Agent/server";
    }

    private void ScheduleAutoSyncRetry()
    {
        // Make the five-minute timer due again in one minute without busy looping.
        lastInviteRefreshUtc = DateTimeOffset.UtcNow -
            InviteRefreshInterval + InviteRefreshRetryInterval;
    }

    private async Task RefreshInviteIfDueAsync()
    {
        if (inviteRefreshBusy || manualSyncBusy ||
            AgentStorage.ReadStatus()?.IsPaired != true)
            return;

        var now = DateTimeOffset.UtcNow;
        var lastRefresh = lastInviteRefreshUtc ??
            currentStatus?.LastStarDeskSyncUtc ?? now;
        if (now - lastRefresh < InviteRefreshInterval)
            return;

        if (!remoteSessionStateKnown || remoteSessionActive)
        {
            autoSyncLabel.Text = "Auto-sync 5 menit menunggu sesi selesai dan status IDLE terkonfirmasi.";
            return;
        }

        if (!StarDeskHostSupervisor.IsRunning())
        {
            pendingSyncAfterIdle = true;
            autoSyncLabel.Text = "StarDesk tertutup saat standby • Agent sedang membuka ulang sebelum sync.";
            return;
        }

        if (!await probeGate.WaitAsync(0))
            return;

        inviteRefreshBusy = true;
        try
        {
            autoSyncLabel.Text = "Auto-sync 5 menit • memeriksa sesi sebelum membaca kode dan link...";
            var state = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(allowCopy: false));
            if (!state.RemoteSessionStateKnown)
            {
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Auto-sync ditahan • status StarDesk UNKNOWN; coba periksa ulang 1 menit.";
                return;
            }

            remoteSessionStateKnown = true;
            remoteSessionActive = state.RemoteSessionActive;
            RefreshStatus();
            if (state.RemoteSessionActive)
            {
                autoSyncLabel.Text = "Auto-sync ditunda • sesi remote aktif; tidak menyentuh layar pelanggan.";
                return;
            }

            if (state.WindowHiddenOrMinimized)
            {
                var restored = state.WindowHandle != IntPtr.Zero &&
                    await Task.Run(
                        () => StarDeskUiCapture.RestoreWindowForStandby(state.WindowHandle));
                if (!restored)
                {
                    ScheduleAutoSyncRetry();
                    autoSyncLabel.Text = "Auto-sync ditunda • StarDesk belum bisa ditampilkan; coba ulang 1 menit.";
                    return;
                }
                await Task.Delay(350);
                state = await Task.Run(
                    () => StarDeskUiCapture.ReadPartial(allowCopy: false));
                if (!state.RemoteSessionStateKnown || state.RemoteSessionActive ||
                    state.WindowHiddenOrMinimized)
                {
                    ScheduleAutoSyncRetry();
                    autoSyncLabel.Text = "Auto-sync ditahan • status StarDesk berubah saat dipulihkan.";
                    return;
                }
            }

            autoSyncLabel.Text = "Auto-sync 5 menit • memperbarui Copy & Share resmi StarDesk...";
            var capture = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(
                    forceCopy: true, refreshInviteLink: true));
            if (capture.WindowHiddenOrMinimized ||
                !capture.RemoteSessionStateKnown || capture.RemoteSessionActive ||
                !capture.CopyPairParsed ||
                string.IsNullOrWhiteSpace(capture.DeviceId) ||
                string.IsNullOrWhiteSpace(capture.VerificationCode) ||
                string.IsNullOrWhiteSpace(capture.InviteUrl))
            {
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Auto-sync belum mendapat tiga data baru yang valid • coba ulang dalam 1 menit.";
                return;
            }

            var fingerprint = Fingerprint(capture);
            if (!string.Equals(fingerprint, lastSyncedFingerprint, StringComparison.Ordinal))
            {
                await AgentCapturePipeClient.SyncAsync(capture);
                lastSyncedFingerprint = fingerprint;
                lastObservedPairFingerprint = PairFingerprint(capture);
                autoSyncLabel.Text = "Auto-sync berhasil • Verification Code dan Invite URL terbaru tersimpan.";
            }
            else
            {
                // Copy & Share was re-read. Avoid a redundant API/DB write for an unchanged snapshot.
                autoSyncLabel.Text = "Auto-sync berhasil • data StarDesk masih sama; tidak ada write DB berulang.";
            }

            lastInviteRefreshUtc = DateTimeOffset.UtcNow;
            pendingSyncAfterIdle = false;
            manualSyncPending = false;
            RefreshStatus();
        }
        catch (Exception ex)
        {
            ScheduleAutoSyncRetry();
            autoSyncLabel.Text = "Auto-sync gagal • " + SafeReason(ex.Message) +
                " • Agent mencoba ulang dalam 1 menit.";
        }
        finally
        {
            inviteRefreshBusy = false;
            probeGate.Release();
        }
    }

    private async Task EnsureStarDeskRunningInStandbyAsync()
    {
        if (standbyGuardBusy || currentStatus?.IsPaired != true ||
            !remoteSessionStateKnown || remoteSessionActive)
            return;

        if (StarDeskHostSupervisor.IsRunning())
        {
            StarDeskHostSupervisor.RememberRunningExecutable();
            return;
        }

        if (nextStarDeskLaunchRetryUtc.HasValue &&
            DateTimeOffset.UtcNow < nextStarDeskLaunchRetryUtc.Value)
            return;

        standbyGuardBusy = true;
        try
        {
            var launch = await Task.Run(() =>
            {
                var started = StarDeskHostSupervisor.TryLaunchIfMissing(out var reason);
                return (started, reason);
            });

            if (!launch.started)
            {
                nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddMinutes(1);
                autoSyncLabel.Text = "StarDesk tidak dapat dibuka otomatis • " + launch.reason;
                return;
            }

            nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
            starDeskWindowWasOpen = false;
            pendingSyncAfterIdle = true;
            autoSyncLabel.Text = "StarDesk tertutup saat standby • aplikasi dibuka ulang; menunggu halaman Remote Support.";
            await Task.Delay(1500);
            await ProbeStarDeskAsync(null, CancellationToken.None);
        }
        finally
        {
            standbyGuardBusy = false;
        }
    }

    private async Task SyncStarDeskAsync()
    {
        RefreshStatus();
        if (currentStatus?.IsPaired != true)
        {
            MessageBox.Show("Pairing Windows Agent harus selesai terlebih dahulu.",
                "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }

        if (manualSyncBusy) return;
        manualSyncBusy = true;
        syncButton.Text = "Memeriksa sesi...";
        RefreshStatus();
        var probeLockAcquired = false;
        try
        {
            await probeGate.WaitAsync();
            probeLockAcquired = true;

            if (!StarDeskHostSupervisor.IsRunning())
            {
                manualSyncPending = true;
                pendingSyncAfterIdle = true;
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Sync manual ditampung • StarDesk tertutup; Agent membuka ulang saat standby.";
                return;
            }

            // Passive-only read first. Manual sync requested during ACTIVE/UNKNOWN is
            // queued, never displayed or copied over a renter's active screen.
            var sessionProbe = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(allowCopy: false));
            if (!sessionProbe.RemoteSessionStateKnown ||
                sessionProbe.RemoteSessionActive)
            {
                if (sessionProbe.RemoteSessionStateKnown)
                {
                    remoteSessionStateKnown = true;
                    remoteSessionActive = sessionProbe.RemoteSessionActive;
                }
                manualSyncPending = true;
                pendingSyncAfterIdle = true;
                autoSyncLabel.Text = sessionProbe.RemoteSessionActive
                    ? "Sync manual ditampung • sesi pelanggan masih aktif; layar StarDesk tidak disentuh."
                    : "Sync manual ditampung • status StarDesk UNKNOWN; menunggu IDLE terkonfirmasi.";
                MessageBox.Show(
                    "Permintaan sync manual tetap disimpan.\n\nAgent tidak akan mengubah layar StarDesk atau membaca kode/link ketika sesi remote aktif atau statusnya belum pasti. Sync berjalan otomatis begitu sesi selesai dan status IDLE terkonfirmasi.",
                    "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }

            remoteSessionStateKnown = true;
            remoteSessionActive = false;
            await SendSessionEventOnceAsync("ended", CancellationToken.None);
            previousSessionActive = false;
            monitorLostSent = false;
            unknownSinceUtc = null;

            if (sessionProbe.WindowHiddenOrMinimized)
            {
                var restored = sessionProbe.WindowHandle != IntPtr.Zero &&
                    await Task.Run(
                        () => StarDeskUiCapture.RestoreWindowForStandby(sessionProbe.WindowHandle));
                if (!restored)
                {
                    manualSyncPending = true;
                    pendingSyncAfterIdle = true;
                    ScheduleAutoSyncRetry();
                    MessageBox.Show(
                        "Status StarDesk sudah IDLE, tetapi jendelanya belum bisa ditampilkan. Agent akan mencoba lagi otomatis.",
                        "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return;
                }
                await Task.Delay(350);
            }

            syncButton.Text = "Memperbarui kode/link...";
            var capture = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(
                    forceCopy: true, refreshInviteLink: true));
            if (!capture.RemoteSessionStateKnown || capture.RemoteSessionActive ||
                capture.WindowHiddenOrMinimized || !capture.CopyPairParsed ||
                string.IsNullOrWhiteSpace(capture.DeviceId) ||
                string.IsNullOrWhiteSpace(capture.VerificationCode) ||
                string.IsNullOrWhiteSpace(capture.InviteUrl))
            {
                manualSyncPending = true;
                pendingSyncAfterIdle = true;
                ScheduleAutoSyncRetry();
                MessageBox.Show(
                    "Copy & Share belum menghasilkan snapshot lengkap yang valid. Tidak ada data yang dikirim. Agent akan mencoba ulang dalam 1 menit.",
                    "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            await AgentCapturePipeClient.SyncAsync(capture);
            lastSyncedFingerprint = Fingerprint(capture);
            lastObservedPairFingerprint = PairFingerprint(capture);
            lastInviteRefreshUtc = DateTimeOffset.UtcNow;
            remoteSessionStateKnown = true;
            remoteSessionActive = false;
            pendingSyncAfterIdle = false;
            manualSyncPending = false;
            retrySyncOnNextWindowEvent = false;
            autoSyncLabel.Text = "Manual sync berhasil • Verification Code dan Invite URL terbaru tersinkron.";
            MessageBox.Show(
                "Sync manual berhasil.\n\nDevice ID: " + capture.DeviceId +
                "\nVerification Code dan Invite URL diperbarui lalu disimpan terenkripsi di Android DB.",
                "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
            RefreshStatus();
        }
        catch (Exception ex)
        {
            manualSyncPending = true;
            if (remoteSessionStateKnown && !remoteSessionActive)
                ScheduleAutoSyncRetry();
            autoSyncLabel.Text = "Sync manual gagal • " + SafeReason(ex.Message) +
                " • permintaan tetap menunggu percobaan berikutnya.";
            MessageBox.Show(
                "Sinkronisasi StarDesk belum berhasil.\n\nKode penyebab: " + SafeReason(ex.Message) +
                "\n\nAgent tidak menampilkan Verification Code atau Invite URL di log.",
                "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            if (probeLockAcquired)
                probeGate.Release();
            syncButton.Text = "Sinkronkan StarDesk";
            manualSyncBusy = false;
            RefreshStatus();
        }
    }

    private void ExitAgentDesktop()
    {
        var result = MessageBox.Show(
            "Keluar dari Agent Desktop?\n\nWindows Service tetap terpasang dan berjalan. Namun pemantau layar StarDesk akan berhenti; bila sesi masih aktif, Service menghentikan counter setelah monitor hilang lebih dari 45 detik. Jalankan Agent Desktop lagi untuk melanjutkan pemantauan.",
            "Keluar Agent Desktop", MessageBoxButtons.YesNo, MessageBoxIcon.Warning);
        if (result != DialogResult.Yes)
            return;

        allowClose = true;
        Close();
    }

    private void OnFormClosing(object? sender, FormClosingEventArgs e)
    {
        if (e.CloseReason != CloseReason.UserClosing)
        {
            allowClose = true;
            return;
        }
        if (allowClose) return;
        e.Cancel = true;
        HideWindow();
    }

    private void ShowWindow()
    {
        Show();
        WindowState = FormWindowState.Normal;
        Activate();
        RefreshStatus();
    }

    private void HideWindow()
    {
        Hide();
        trayIcon.ShowBalloonTip(1800, "Ani Games Ready Agent",
            "Jendela disembunyikan. Windows Service tetap berjalan di latar belakang.",
            ToolTipIcon.Info);
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        refreshTimer.Stop();
        monitorHeartbeatTimer.Stop();
        inviteRefreshTimer.Stop();
        standbyGuardTimer.Stop();
        starDeskEventDebounce?.Cancel();
        starDeskEventDebounce?.Dispose();
        if (starDeskWatcher is not null)
        {
            starDeskWatcher.StarDeskChanged -= OnStarDeskWindowChanged;
            starDeskWatcher.Dispose();
        }
        trayIcon.Visible = false;
        trayIcon.Dispose();
        sessionEventGate.Dispose();
        probeGate.Dispose();
        base.OnFormClosed(e);
    }
}
