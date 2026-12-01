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
    private readonly bool startHiddenToTray;
    private DateTimeOffset nextSessionProbeUtc = DateTimeOffset.MinValue;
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
    private bool monitorLostSent;
    private DateTimeOffset? unknownSinceUtc;
    private bool starDeskWindowWasOpen;
    private CancellationTokenSource? starDeskEventDebounce;
    private StarDeskWindowEventWatcher? starDeskWatcher;
    private readonly SemaphoreSlim sessionEventGate = new(1, 1);
    private readonly SemaphoreSlim probeGate = new(1, 1);
    private string lastSuccessfulSessionEventType = "";
    private DateTimeOffset nextSessionEventRetryUtc = DateTimeOffset.MinValue;

    public AgentTrayForm(bool startHiddenToTray = false)
    {
        this.startHiddenToTray = startHiddenToTray;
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

        // Local-only guard: check the host process/window every second. It does not
        // send status to the DB; session events and 5-minute credential sync are separate.
        standbyGuardTimer.Interval = 1000;
        standbyGuardTimer.Tick += async (_, _) => await MaintainStarDeskWindowAsync();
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
            // Hide the Agent dashboard immediately so it never flashes over the renter
            // desktop during Windows startup. StarDesk recovery then runs behind it.
            if (this.startHiddenToTray)
                HideWindow();

            RefreshStatus();
            if (currentStatus?.IsPaired == true)
                await EnsureStarDeskReadyAtStartupAsync();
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

        var serverConfirmedOnline = HasFreshServerHeartbeat(currentStatus);
        var displayedState = currentStatus.State == "ONLINE" && !serverConfirmedOnline
            ? "OFFLINE"
            : currentStatus.State;
        stateLabel.Text = displayedState;
        stateLabel.ForeColor = displayedState switch
        {
            "ONLINE" => Color.FromArgb(112, 237, 189),
            "MENUNGGU OWNER" or "MENGHUBUNGKAN SERVER" => Color.FromArgb(255, 209, 139),
            "OFFLINE" or "REVOKED" or "ERROR" => Color.FromArgb(255, 157, 176),
            _ => Color.FromArgb(85, 216, 255)
        };
        detailLabel.Text = currentStatus.Message +
            (currentStatus.LastHeartbeatUtc.HasValue
                ? Environment.NewLine + "Heartbeat: " + currentStatus.LastHeartbeatUtc.Value.ToLocalTime().ToString("dd MMM yyyy HH:mm:ss")
                : "");
        if (currentStatus.IsPaired && !serverConfirmedOnline)
            detailLabel.Text += Environment.NewLine + "Identitas lokal tersimpan, tetapi heartbeat server belum terkonfirmasi. Agent belum dianggap ONLINE.";
        deviceIdLabel.Text = "Agent Device ID: " + currentStatus.AgentDeviceId;
        var pairingCode = currentStatus.PairingCode?.Trim() ?? "";
        codeLabel.Text = currentStatus.IsPaired
            ? (serverConfirmedOnline
                ? "PAIRING TERVERIFIKASI"
                : "IDENTITAS LOKAL • SERVER BELUM TERVERIFIKASI")
            : (System.Text.RegularExpressions.Regex.IsMatch(pairingCode, "^[0-9]{8}$")
                ? "KODE: " + pairingCode
                : "MENUNGGU KODE PAIRING");
        copyButton.Enabled = !currentStatus.IsPaired &&
            System.Text.RegularExpressions.Regex.IsMatch(pairingCode, "^[0-9]{8}$");
        // Manual sync is enabled only after a recent, successful server heartbeat.
        syncButton.Enabled = currentStatus.IsPaired && serverConfirmedOnline && !manualSyncBusy;
        starDeskLabel.Text = string.IsNullOrWhiteSpace(currentStatus.StarDeskDeviceId)
            ? "StarDesk: belum disinkronkan"
            : "StarDesk ID: " + currentStatus.StarDeskDeviceId + " • " + (currentStatus.LastStarDeskSyncUtc?.ToLocalTime().ToString("dd MMM HH:mm:ss") ?? "tersimpan");
        if (!currentStatus.IsPaired)
            autoSyncLabel.Text = "Event sync: menunggu pairing Owner.";
        else if (!serverConfirmedOnline)
            autoSyncLabel.Text = "Event sync ditahan: menunggu heartbeat server yang valid.";
        trayIcon.Text = "Ani Games Ready Agent • " + displayedState;
        lastInviteRefreshUtc ??= currentStatus.LastStarDeskSyncUtc;
    }

    private static bool HasFreshServerHeartbeat(AgentStatus? status)
    {
        if (status is null || !string.Equals(status.State, "ONLINE", StringComparison.Ordinal))
            return false;
        if (!status.LastHeartbeatUtc.HasValue)
            return false;
        var age = DateTimeOffset.UtcNow - status.LastHeartbeatUtc.Value;
        return age >= TimeSpan.FromSeconds(-30) && age <= TimeSpan.FromSeconds(60);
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
            // This is a local named-pipe liveness signal to the Windows Service.
            // The one-second window watchdog below is also local; neither operation
            // writes StarDesk credentials or session state to the DB.
            await AgentCapturePipeClient.SendMonitorHeartbeatAsync();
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
                starDeskWindowWasOpen = false;
                pendingSyncAfterIdle = true;
                var hostProcessStillRunning = StarDeskHostSupervisor.IsRunning();

                if (!hostProcessStillRunning)
                {
                    // Only conclude that the session ended when the StarDesk process
                    // itself has gone away. A destroyed HWND alone can mean close-to-tray.
                    if (previousSessionActive == true || monitorLostSent)
                    {
                        await SendSessionEventOnceAsync("ended", cancellationToken);
                        previousSessionActive = false;
                        monitorLostSent = false;
                    }

                    remoteSessionStateKnown = true;
                    remoteSessionActive = false;
                    if (StarDeskHostSupervisor.TryLaunchIfMissing(out var launchReason))
                    {
                        nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                        autoSyncLabel.Text = "Proses StarDesk berhenti • aplikasi dibuka kembali.";
                    }
                    else
                    {
                        autoSyncLabel.Text = "Proses StarDesk berhenti • " + launchReason;
                    }
                }
                else
                {
                    // Process still exists (for example, StarDesk closed its UI to tray).
                    // Preserve the last session state; do not stop Coin until IDLE is read.
                    if (StarDeskHostSupervisor.TryLaunchOrActivate(out var activationReason))
                    {
                        nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                        autoSyncLabel.Text = "StarDesk masih berjalan di tray • meminta jendela utama tampil kembali.";
                    }
                    else
                    {
                        autoSyncLabel.Text = "Jendela StarDesk hilang tetapi proses masih hidup • " + activationReason;
                    }
                }

                nextSessionProbeUtc = DateTimeOffset.UtcNow.AddSeconds(2);
                RefreshStatus();
                return;
            }

            // Passive-only inspection: no Copy & Share, clipboard, navigation, or DB write.
            var observed = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(allowCopy: false), cancellationToken);

            if (observed.WindowHandle == IntPtr.Zero)
            {
                // A missing HWND is not proof of IDLE. Keep the previous session state
                // conservative; if a session was active, the monitor-loss safety window
                // will stop billing instead of inventing an idle transition.
                if (!observed.RemoteSessionStateKnown)
                {
                    unknownSinceUtc ??= DateTimeOffset.UtcNow;
                    var unknownDuration = DateTimeOffset.UtcNow - unknownSinceUtc.Value;
                    if (previousSessionActive == true && !monitorLostSent &&
                        unknownDuration >= TimeSpan.FromSeconds(45))
                    {
                        await SendSessionEventOnceAsync("monitor_lost", cancellationToken);
                        monitorLostSent = true;
                        pendingSyncAfterIdle = true;
                    }
                }

                if (remoteSessionStateKnown && !remoteSessionActive &&
                    (!nextStarDeskLaunchRetryUtc.HasValue ||
                     DateTimeOffset.UtcNow >= nextStarDeskLaunchRetryUtc.Value))
                {
                    if (StarDeskHostSupervisor.TryLaunchOrActivate(out var reason))
                        nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                    else
                        autoSyncLabel.Text = "StarDesk belum menampilkan jendela utama • " + reason;
                }
                else if (previousSessionActive == true || remoteSessionActive)
                {
                    autoSyncLabel.Text = monitorLostSent
                        ? "STAR DESK UNKNOWN • counter Coin diamankan; menunggu jendela kembali."
                        : "STAR DESK UNKNOWN • memeriksa jendela lokal; tidak mengubah layar pelanggan.";
                }
                else
                {
                    autoSyncLabel.Text = "Menunggu jendela utama StarDesk • pemeriksaan lokal aktif.";
                }
                return;
            }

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
                if (previousSessionActive == true && !monitorLostSent &&
                    unknownDuration >= TimeSpan.FromSeconds(45))
                {
                    await SendSessionEventOnceAsync("monitor_lost", cancellationToken);
                    monitorLostSent = true;
                    pendingSyncAfterIdle = true;
                }

                autoSyncLabel.Text = previousSessionActive == true
                    ? "STAR DESK UNKNOWN • monitor lokal tetap berjalan; tidak memaksa minimize atau restore."
                    : "STAR DESK UNKNOWN • menunggu status sesi yang dapat dipastikan.";
                return;
            }

            if (observed.RemoteSessionActive)
            {
                unknownSinceUtc = null;
                starDeskWindowWasOpen = true;
                pendingSyncAfterIdle = false;

                var enteredActive = previousSessionActive != true || monitorLostSent;
                if (enteredActive)
                {
                    await SendSessionEventOnceAsync("connected", cancellationToken);
                    previousSessionActive = true;
                    monitorLostSent = false;

                    // Minimize exactly once on the IDLE -> ACTIVE transition.
                    // While the same session remains active, the watchdog never
                    // reissues minimize; a deliberate local restore is not fought.
                    var minimized = observed.WindowHiddenOrMinimized ||
                        await Task.Run(
                            () => StarDeskUiCapture.MinimizeForRemoteSession(observed.WindowHandle),
                            cancellationToken);
                    autoSyncLabel.Text = minimized
                        ? "SESI REMOTE AKTIF • StarDesk diminimalkan satu kali; Agent tray dan meter Coin berjalan."
                        : "SESI REMOTE AKTIF • perintah minimize awal gagal; tidak akan dipaksa berulang.";
                }
                else
                {
                    autoSyncLabel.Text = "SESI REMOTE AKTIF • pemantauan lokal berjalan; tidak ada minimize berulang atau Copy & Share.";
                }
                return;
            }

            // StarDesk explicitly reports IDLE here.
            unknownSinceUtc = null;
            var sessionJustEnded = previousSessionActive == true;
            var unknownReconciliation = monitorLostSent;
            var appJustOpened = !starDeskWindowWasOpen;

            if (sessionJustEnded || unknownReconciliation || appJustOpened)
            {
                await SendSessionEventOnceAsync("ended", cancellationToken);
                previousSessionActive = false;
                monitorLostSent = false;
            }

            // The host window is mandatory in standby. Restore it whenever the local
            // guard finds it minimized/hidden, and also on startup/session-end transitions.
            var restoreAfterIdle = sessionJustEnded || unknownReconciliation ||
                appJustOpened || observed.WindowHiddenOrMinimized;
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
                    autoSyncLabel.Text = "HOST IDLE • StarDesk belum berhasil ditampilkan; watchdog lokal mencoba lagi.";
                    nextSessionProbeUtc = DateTimeOffset.UtcNow.AddSeconds(1);
                    RefreshStatus();
                    return;
                }

                await Task.Delay(250, cancellationToken);
            }

            // Ensure the Remote Support page using UI Automation only. This operation
            // cannot copy credentials, touch the clipboard, or send any network status.
            var supportPage = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(
                    allowCopy: false,
                    ensureRemoteSupportPage: true,
                    allowOcr: false),
                cancellationToken);

            if (!supportPage.RemoteSessionStateKnown || supportPage.RemoteSessionActive)
            {
                if (supportPage.RemoteSessionStateKnown)
                {
                    remoteSessionStateKnown = true;
                    remoteSessionActive = supportPage.RemoteSessionActive;
                    if (supportPage.RemoteSessionActive)
                    {
                        autoSyncLabel.Text = "Sesi berubah menjadi ACTIVE saat memulihkan Remote Support; tidak melakukan refresh.";
                        RefreshStatus();
                        return;
                    }
                }

                autoSyncLabel.Text = "StarDesk tampil, tetapi halaman Remote Support belum terverifikasi • penjagaan lokal tetap aktif.";
                RefreshStatus();
                return;
            }

            if (supportPage.WindowHiddenOrMinimized)
            {
                var restored = supportPage.WindowHandle != IntPtr.Zero &&
                    await Task.Run(
                        () => StarDeskUiCapture.RestoreWindowForStandby(supportPage.WindowHandle),
                        cancellationToken);
                if (!restored)
                {
                    autoSyncLabel.Text = "Remote Support terdeteksi IDLE, tetapi jendela belum tampil • coba ulang lokal.";
                    nextSessionProbeUtc = DateTimeOffset.UtcNow.AddSeconds(1);
                    return;
                }
            }

            remoteSessionStateKnown = true;
            remoteSessionActive = false;
            starDeskWindowWasOpen = true;
            if (sessionJustEnded || unknownReconciliation || appJustOpened)
                pendingSyncAfterIdle = true;

            autoSyncLabel.Text = "STANDBY • StarDesk dijaga tetap terbuka pada Remote Support. Sync kredensial tetap 5 menit.";
            RefreshStatus();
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
            var normalized = (eventType ?? "").Trim().ToLowerInvariant();
            if (lastSuccessfulSessionEventType == normalized)
                return;

            var now = DateTimeOffset.UtcNow;
            if (now < nextSessionEventRetryUtc)
            {
                var retryAfter = (int)Math.Ceiling((nextSessionEventRetryUtc - now).TotalSeconds);
                throw new AgentCapturePipeException("AGENT_SESSION_EVENT_RETRY_DEFERRED", retryAfter);
            }

            if (!HasFreshServerHeartbeat(AgentStorage.ReadStatus()))
                throw new AgentCapturePipeException("AGENT_HEARTBEAT_NOT_CONFIRMED", 10);

            try
            {
                await AgentCapturePipeClient.SendSessionEventAsync(normalized, cancellationToken);
                lastSuccessfulSessionEventType = normalized;
                nextSessionEventRetryUtc = DateTimeOffset.MinValue;
            }
            catch (AgentCapturePipeException ex)
            {
                var cooldown = ex.RetryAfterSeconds > 0 ? ex.RetryAfterSeconds : 5;
                nextSessionEventRetryUtc = DateTimeOffset.UtcNow.AddSeconds(Math.Clamp(cooldown, 5, 300));
                throw;
            }
            catch
            {
                nextSessionEventRetryUtc = DateTimeOffset.UtcNow.AddSeconds(5);
                throw;
            }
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

    private async Task EnsureStarDeskReadyAtStartupAsync()
    {
        if (currentStatus?.IsPaired != true)
            return;

        if (!StarDeskHostSupervisor.IsRunning())
        {
            if (StarDeskHostSupervisor.TryLaunchIfMissing(out var launchReason))
            {
                nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                autoSyncLabel.Text = "Startup • membuka StarDesk untuk Remote Support...";
                await Task.Delay(1500);
            }
            else
            {
                nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                autoSyncLabel.Text = "Startup StarDesk belum berhasil • " + launchReason;
            }
        }
        else
        {
            // If StarDesk stayed resident in its notification area with no main HWND,
            // invoke its single-instance activation path once at startup.
            if (StarDeskHostSupervisor.TryLaunchOrActivate(out var activationReason))
            {
                nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                autoSyncLabel.Text = "Startup • meminta jendela utama StarDesk tampil kembali...";
                await Task.Delay(1200);
            }
            else
            {
                StarDeskHostSupervisor.RememberRunningExecutable();
                autoSyncLabel.Text = "Startup • memeriksa jendela StarDesk dan state sesi secara lokal.";
            }
        }

        await ProbeStarDeskAsync(null, CancellationToken.None);
    }

    private async Task MaintainStarDeskWindowAsync()
    {
        if (standbyGuardBusy || AgentStorage.ReadStatus()?.IsPaired != true)
            return;

        var now = DateTimeOffset.UtcNow;
        if (now < nextSessionProbeUtc)
            return;
        nextSessionProbeUtc = now.AddSeconds(2);

        standbyGuardBusy = true;
        try
        {
            if (!StarDeskHostSupervisor.IsRunning())
            {
                // A missing StarDesk process cannot continue an active remote stream.
                // Close a known session once, then restart the host without periodic DB writes.
                if (previousSessionActive == true || monitorLostSent)
                {
                    await SendSessionEventOnceAsync("ended", CancellationToken.None);
                    previousSessionActive = false;
                    monitorLostSent = false;
                }

                remoteSessionStateKnown = true;
                remoteSessionActive = false;
                starDeskWindowWasOpen = false;
                pendingSyncAfterIdle = true;

                if (!nextStarDeskLaunchRetryUtc.HasValue ||
                    now >= nextStarDeskLaunchRetryUtc.Value)
                {
                    if (StarDeskHostSupervisor.TryLaunchIfMissing(out var launchReason))
                    {
                        nextStarDeskLaunchRetryUtc = now.AddSeconds(15);
                        autoSyncLabel.Text = "StarDesk tertutup saat standby • proses dibuka ulang; memulihkan Remote Support.";
                        await Task.Delay(1200);
                    }
                    else
                    {
                        nextStarDeskLaunchRetryUtc = now.AddMinutes(1);
                        autoSyncLabel.Text = "StarDesk belum terbuka • " + launchReason;
                    }
                }
            }
            else
            {
                StarDeskHostSupervisor.RememberRunningExecutable();
            }

            // The expensive UI Automation/OCR probe runs locally every ~2 seconds.
            // This loop does not copy credentials or make network/DB status writes.
            await ProbeStarDeskAsync(null, CancellationToken.None);
        }
        catch (Exception ex)
        {
            // This timer runs on the WinForms UI context. Never let a remote API or
            // session-event rejection escape as an unhandled application exception.
            autoSyncLabel.Text = "Pemantauan StarDesk tertunda • " + SafeReason(ex.Message) +
                " • Agent dan jendela utama tetap berjalan.";
        }
        finally
        {
            standbyGuardBusy = false;
        }
    }

    private void ScheduleAutoSyncRetry()
    {
        lastInviteRefreshUtc = DateTimeOffset.UtcNow -
            InviteRefreshInterval + InviteRefreshRetryInterval;
    }

    private async Task RefreshInviteIfDueAsync()
    {
        var agentStatus = AgentStorage.ReadStatus();
        if (inviteRefreshBusy || manualSyncBusy ||
            agentStatus?.IsPaired != true || !HasFreshServerHeartbeat(agentStatus))
            return;

        var now = DateTimeOffset.UtcNow;
        var lastRefresh = lastInviteRefreshUtc ?? currentStatus?.LastStarDeskSyncUtc;
        if (lastRefresh.HasValue && now - lastRefresh.Value < InviteRefreshInterval)
            return;

        // Window health is checked locally each second by MaintainStarDeskWindowAsync.
        // This five-minute path alone reads Copy & Share and may write the pairing DB.
        if (!remoteSessionStateKnown || remoteSessionActive ||
            !StarDeskHostSupervisor.IsRunning())
            return;

        if (!await probeGate.WaitAsync(0))
            return;

        inviteRefreshBusy = true;
        try
        {
            autoSyncLabel.Text = "Auto-sync 5 menit • memvalidasi IDLE dan halaman Remote Support...";
            var state = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(allowCopy: false));
            if (!state.RemoteSessionStateKnown || state.RemoteSessionActive)
            {
                if (state.RemoteSessionStateKnown)
                {
                    remoteSessionStateKnown = true;
                    remoteSessionActive = state.RemoteSessionActive;
                }
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Auto-sync ditahan • StarDesk belum memastikan IDLE.";
                return;
            }

            remoteSessionStateKnown = true;
            remoteSessionActive = false;
            if (state.WindowHiddenOrMinimized)
            {
                var restored = state.WindowHandle != IntPtr.Zero &&
                    await Task.Run(
                        () => StarDeskUiCapture.RestoreWindowForStandby(state.WindowHandle));
                if (!restored)
                {
                    ScheduleAutoSyncRetry();
                    autoSyncLabel.Text = "Auto-sync ditunda • jendela StarDesk belum bisa ditampilkan.";
                    return;
                }
                await Task.Delay(300);
            }

            var supportPage = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(
                    allowCopy: false,
                    ensureRemoteSupportPage: true,
                    allowOcr: false));
            if (!supportPage.RemoteSessionStateKnown || supportPage.RemoteSessionActive ||
                supportPage.WindowHiddenOrMinimized)
            {
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Auto-sync ditahan • Remote Support belum terverifikasi IDLE dan terlihat.";
                return;
            }

            autoSyncLabel.Text = "Auto-sync 5 menit • membaca ulang Copy & Share resmi StarDesk...";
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
                autoSyncLabel.Text = "Auto-sync belum mendapat tiga data valid • coba ulang dalam 1 menit.";
                return;
            }

            var fingerprint = Fingerprint(capture);
            if (!string.Equals(fingerprint, lastSyncedFingerprint, StringComparison.Ordinal))
            {
                await AgentCapturePipeClient.SyncAsync(capture);
                lastSyncedFingerprint = fingerprint;
                lastObservedPairFingerprint = PairFingerprint(capture);
                autoSyncLabel.Text = "Auto-sync berhasil • kode dan link terbaru tersimpan.";
            }
            else
            {
                // The StarDesk copy was refreshed, but identical data creates no DB write.
                autoSyncLabel.Text = "Auto-sync berhasil • data sama; tidak ada write DB berulang.";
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
                " • coba ulang dalam 1 menit.";
        }
        finally
        {
            inviteRefreshBusy = false;
            probeGate.Release();
        }
    }

    private async Task SyncStarDeskAsync()
    {
        RefreshStatus();
        if (currentStatus?.IsPaired != true)
        {
            MessageBox.Show("Pairing Windows Agent harus disetujui Owner terlebih dahulu.",
                "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }
        if (!HasFreshServerHeartbeat(currentStatus))
        {
            MessageBox.Show("Agent belum mendapatkan heartbeat server terbaru. Sinkronisasi ditahan sampai koneksi Agent ONLINE terverifikasi.",
                "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Warning);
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
                // Do not show a modal dialog on the host desktop: it may be visible
                // to the renter's live stream. The queued state is shown in Agent UI.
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

            var supportPage = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(
                    allowCopy: false,
                    ensureRemoteSupportPage: true,
                    allowOcr: false));
            if (!supportPage.RemoteSessionStateKnown || supportPage.RemoteSessionActive ||
                supportPage.WindowHiddenOrMinimized)
            {
                manualSyncPending = true;
                pendingSyncAfterIdle = true;
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Sync manual ditahan • menu Remote Support belum terverifikasi IDLE dan terlihat.";
                return;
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
