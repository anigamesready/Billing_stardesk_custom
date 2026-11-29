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
    private readonly System.Windows.Forms.Timer inviteLinkRefreshTimer = new();
    private const int InviteLinkRefreshIntervalMs = 20 * 60 * 1000;
    private const int InviteLinkRetryIntervalMs = 60 * 1000;
    private AgentStatus? currentStatus;
    private bool allowClose;
    private bool manualSyncBusy;
    private bool monitorHeartbeatBusy;
    private bool inviteLinkRefreshBusy;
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

        // StarDesk invite links expire after 30 minutes. Refresh at 20-minute
        // intervals while the visible StarDesk UI positively confirms IDLE.
        // If UI is hidden/active/unknown, retry in one minute without clicking.
        inviteLinkRefreshTimer.Interval = InviteLinkRefreshIntervalMs;
        inviteLinkRefreshTimer.Tick += async (_, _) => await RefreshInviteLinkAsync();
        inviteLinkRefreshTimer.Start();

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
                System.Diagnostics.Process.GetProcessesByName("StarDesk").Length == 0)
            {
                // Reconcile a host that may have been left locked by a previous monitor_lost.
                // A service restart or Tray restart must not leave the PC stuck indefinitely.
                await SendSessionEventOnceAsync("ended", CancellationToken.None);
                previousSessionActive = false;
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
        // Disable manual capture while a remote user is connected. The state is kept
        // conservatively when a minimized window cannot be inspected.
        syncButton.Enabled = currentStatus.IsPaired &&
            (!remoteSessionStateKnown || !remoteSessionActive) && !manualSyncBusy;
        starDeskLabel.Text = string.IsNullOrWhiteSpace(currentStatus.StarDeskDeviceId)
            ? "StarDesk: belum disinkronkan"
            : "StarDesk ID: " + currentStatus.StarDeskDeviceId + " • " + (currentStatus.LastStarDeskSyncUtc?.ToLocalTime().ToString("dd MMM HH:mm:ss") ?? "tersimpan");
        autoSyncLabel.Text = currentStatus.IsPaired
            ? autoSyncLabel.Text
            : "Event sync: menunggu pairing Owner.";
        trayIcon.Text = "Ani Games Ready Agent • " + currentStatus.State;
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
                remoteSessionStateKnown = true;
                remoteSessionActive = false;
                starDeskWindowWasOpen = false;
                if (previousSessionActive == true || monitorLostSent)
                {
                    pendingSyncAfterIdle = true;
                    await SendSessionEventOnceAsync("ended", cancellationToken);
                    previousSessionActive = false;
                    monitorLostSent = false;
                    autoSyncLabel.Text = "StarDesk ditutup • Coin berhenti; sync menunggu StarDesk dibuka lagi.";
                }
                else
                {
                    autoSyncLabel.Text = "Jendela StarDesk ditutup • tidak ada sesi aktif yang ditagih.";
                }
                RefreshStatus();
                return;
            }

            // Read-only: no Copy & Share, navigation, OCR desktop capture, or window show.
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
                // When a previously active host can no longer be verified, tell the server
                // once. DB closes the rental after a bounded tail and marks host UNKNOWN,
                // rather than letting an old ACTIVE flag bill indefinitely.
                unknownSinceUtc ??= DateTimeOffset.UtcNow;
                var unknownDuration = DateTimeOffset.UtcNow - unknownSinceUtc.Value;
                if (!monitorLostSent && unknownDuration >= TimeSpan.FromSeconds(45))
                {
                    // Minimize/short-lived UI Automation gaps are allowed a bounded grace period.
                    // If UI state still cannot be confirmed after 45 seconds, stop the old meter
                    // and write UNKNOWN so a stale ACTIVE bit cannot bill indefinitely.
                    await SendSessionEventOnceAsync("monitor_lost", cancellationToken);
                    monitorLostSent = true;
                    pendingSyncAfterIdle = true;
                }
                autoSyncLabel.Text = remoteSessionActive
                    ? (monitorLostSent
                        ? "STATUS REMOTE UNKNOWN • tagihan dihentikan; PC menunggu konfirmasi idle."
                        : "STAR DESK MINIMIZED/UNKNOWN • memberi waktu pembacaan ulang sebelum memutus meter.")
                    : "Menunggu halaman Remote Support StarDesk terbaca • belum ada sync.";
                return;
            }

            if (!observed.RemoteSessionActive && windowEvent is not null &&
                retrySyncOnNextWindowEvent && !observed.WindowHiddenOrMinimized)
            {
                // Retry once on a fresh StarDesk UI event only. The 15s passive monitor
                // never starts repeated Copy & Share attempts.
                pendingSyncAfterIdle = true;
                retrySyncOnNextWindowEvent = false;
            }

            if (observed.RemoteSessionActive)
            {
                unknownSinceUtc = null;
                starDeskWindowWasOpen = true;
                pendingSyncAfterIdle = false;
                retrySyncOnNextWindowEvent = false;
                if (previousSessionActive != true || monitorLostSent)
                {
                    // Reconcile a monitor-lost state if the StarDesk UI becomes positively ACTIVE again.
                    await SendSessionEventOnceAsync("connected", cancellationToken);
                    previousSessionActive = true;
                    monitorLostSent = false;
                    // Only the transition into ACTIVE minimizes StarDesk. Never repeat on every probe.
                    var minimized = await Task.Run(
                        () => StarDeskUiCapture.MinimizeForRemoteSession(observed.WindowHandle),
                        cancellationToken);
                    autoSyncLabel.Text = minimized
                        ? "SESI REMOTE AKTIF • StarDesk diminimalkan; Agent standby dan meter Coin berjalan."
                        : "SESI REMOTE AKTIF • Agent standby dan meter Coin berjalan; StarDesk tidak berhasil diminimalkan.";
                }
                else
                {
                    autoSyncLabel.Text = "SESI REMOTE AKTIF • Agent standby; tidak ada Copy & Share atau sync kredensial.";
                }
                return;
            }

            // The host UI explicitly reports IDLE here.
            unknownSinceUtc = null;
            var sessionJustEnded = previousSessionActive == true;
            var unknownReconciliation = monitorLostSent;
            var appJustOpened = !starDeskWindowWasOpen;
            var restoreAfterIdle = sessionJustEnded ||
                (unknownReconciliation && observed.WindowHiddenOrMinimized);
            var pairFingerprint = PairFingerprint(observed);
            var pairChanged = !string.IsNullOrWhiteSpace(observed.DeviceId) &&
                !string.IsNullOrWhiteSpace(observed.VerificationCode) &&
                !string.Equals(pairFingerprint, lastObservedPairFingerprint, StringComparison.Ordinal);

            if (sessionJustEnded || appJustOpened || pairChanged)
                pendingSyncAfterIdle = true;

            if (sessionJustEnded || unknownReconciliation || appJustOpened)
            {
                // Clear a sticky/unknown lock only after the current UI positively proves IDLE.
                await SendSessionEventOnceAsync("ended", cancellationToken);
                previousSessionActive = false;
                monitorLostSent = false;
            }

            if (restoreAfterIdle)
            {
                // Restore once, behind the game, only after a confirmed idle page.
                var restored = observed.WindowHandle != IntPtr.Zero &&
                    await Task.Run(
                        () => StarDeskUiCapture.RestoreWindowForSessionEnd(observed.WindowHandle),
                        cancellationToken);
                if (!restored)
                {
                    starDeskWindowWasOpen = true;
                    autoSyncLabel.Text = "SESI SELESAI • StarDesk idle, tetapi jendela tidak dapat dipulihkan; tampilkan manual untuk sync.";
                    RefreshStatus();
                    return;
                }
            }

            starDeskWindowWasOpen = true;
            if (!pendingSyncAfterIdle)
            {
                autoSyncLabel.Text = "HOST IDLE • Agent standby; tidak ada perubahan pairing atau sesi.";
                return;
            }

            if (observed.WindowHiddenOrMinimized && !restoreAfterIdle)
            {
                autoSyncLabel.Text = "HOST IDLE • StarDesk tetap minimized; sync satu kali menunggu aplikasi ditampilkan.";
                return;
            }

            // Refresh the official invite URL on initial idle discovery and after
            // a Remote session ends. Other pairing changes remain event-only captures.
            var refreshInviteLink = sessionJustEnded || unknownReconciliation || appJustOpened;
            var capture = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(
                    forceCopy: true, refreshInviteLink: refreshInviteLink), cancellationToken);
            if (capture.WindowHiddenOrMinimized)
            {
                pendingSyncAfterIdle = false;
                retrySyncOnNextWindowEvent = true;
                if (refreshInviteLink)
                    ScheduleInviteLinkRetry("StarDesk minimized • refresh Invite URL ditunda sampai jendela tampil.");
                else
                    autoSyncLabel.Text = "Capture ditunda • jendela StarDesk masih minimized. Agent akan mencoba lagi saat ada event tampilan StarDesk.";
                return;
            }
            if (!capture.RemoteSessionStateKnown || capture.RemoteSessionActive)
            {
                if (capture.RemoteSessionStateKnown)
                {
                    remoteSessionStateKnown = true;
                    remoteSessionActive = capture.RemoteSessionActive;
                    RefreshStatus();
                }
                pendingSyncAfterIdle = false;
                if (refreshInviteLink)
                    ScheduleInviteLinkRetry("Status StarDesk berubah/tidak diketahui • refresh link dicoba lagi 1 menit.");
                else
                    autoSyncLabel.Text = "Capture dibatalkan • status StarDesk berubah atau tidak diketahui.";
                return;
            }

            if (string.IsNullOrWhiteSpace(capture.DeviceId) ||
                string.IsNullOrWhiteSpace(capture.VerificationCode) ||
                string.IsNullOrWhiteSpace(capture.InviteUrl))
            {
                pendingSyncAfterIdle = false;
                retrySyncOnNextWindowEvent = true;
                if (refreshInviteLink)
                    ScheduleInviteLinkRetry("Snapshot StarDesk belum lengkap • tidak dikirim; refresh dicoba lagi 1 menit.");
                else
                    autoSyncLabel.Text = "Capture belum lengkap • tidak mengirim data salah. Agent akan mencoba lagi saat ada perubahan UI StarDesk.";
                return;
            }
            if (refreshInviteLink && !capture.InviteLinkRefreshed)
            {
                pendingSyncAfterIdle = false;
                retrySyncOnNextWindowEvent = true;
                ScheduleInviteLinkRetry("Copy & Share belum menghasilkan link baru • link lama tidak ditimpa; coba lagi 1 menit.");
                return;
            }

            lastObservedPairFingerprint = PairFingerprint(capture);
            var fingerprint = Fingerprint(capture);
            if (string.Equals(fingerprint, lastSyncedFingerprint, StringComparison.Ordinal) &&
                !capture.InviteLinkRefreshed)
            {
                pendingSyncAfterIdle = false;
                retrySyncOnNextWindowEvent = false;
                autoSyncLabel.Text = sessionJustEnded
                    ? "SESI SELESAI • pairing tidak berubah, sync ulang tidak diperlukan."
                    : "HOST IDLE • tiga data StarDesk sama dengan DB.";
                return;
            }

            try
            {
                await AgentCapturePipeClient.SyncAsync(capture, cancellationToken);
                if (capture.InviteLinkRefreshed)
                    ScheduleInviteLinkSuccess();
                lastSyncedFingerprint = fingerprint;
                pendingSyncAfterIdle = false;
                retrySyncOnNextWindowEvent = false;
                autoSyncLabel.Text = capture.InviteLinkRefreshed
                    ? "Link undangan diperbarui dan tersinkron • refresh otomatis berikutnya dalam 20 menit."
                    : sessionJustEnded
                        ? "SESI SELESAI • tiga data StarDesk terbaru tersinkron."
                        : "Tiga data StarDesk berhasil disinkronkan.";
                RefreshStatus();
            }
            catch (Exception ex)
            {
                // One attempt per transition. Do not enter a repeated Copy & Share loop.
                pendingSyncAfterIdle = false;
                retrySyncOnNextWindowEvent = true;
                autoSyncLabel.Text = "Event sync gagal • " + SafeReason(ex.Message) + " • coba lagi pada event StarDesk berikutnya.";
            }
        }
        finally
        {
            probeGate.Release();
        }
    }

    private void ScheduleInviteLinkRetry(string message)
    {
        if (IsDisposed || Disposing) return;
        inviteLinkRefreshTimer.Stop();
        inviteLinkRefreshTimer.Interval = InviteLinkRetryIntervalMs;
        inviteLinkRefreshTimer.Start();
        autoSyncLabel.Text = message;
    }

    private void ScheduleInviteLinkSuccess()
    {
        inviteLinkRefreshTimer.Stop();
        inviteLinkRefreshTimer.Interval = InviteLinkRefreshIntervalMs;
        inviteLinkRefreshTimer.Start();
    }

    private async Task RefreshInviteLinkAsync()
    {
        if (inviteLinkRefreshBusy || manualSyncBusy ||
            AgentStorage.ReadStatus()?.IsPaired != true)
            return;

        inviteLinkRefreshBusy = true;
        var probeLockAcquired = false;
        try
        {
            if (!await probeGate.WaitAsync(0))
            {
                ScheduleInviteLinkRetry("Refresh link menunggu proses Agent selesai • coba lagi 1 menit.");
                return;
            }
            probeLockAcquired = true;

            var state = await Task.Run(() => StarDeskUiCapture.ReadPartial(allowCopy: false));
            if (state.WindowHiddenOrMinimized)
            {
                ScheduleInviteLinkRetry("StarDesk tersembunyi/minimized • tidak menyentuh UI; refresh dicoba lagi 1 menit.");
                return;
            }
            if (!state.RemoteSessionStateKnown)
            {
                ScheduleInviteLinkRetry("Status StarDesk belum pasti • tidak menyalin link; refresh dicoba lagi 1 menit.");
                return;
            }
            if (state.RemoteSessionActive)
            {
                ScheduleInviteLinkRetry("Sesi Remote aktif • refresh link ditunda sampai StarDesk kembali idle.");
                return;
            }

            // Reconcile a previous monitor/session state only after a positive IDLE read.
            if (previousSessionActive == true || monitorLostSent)
            {
                await SendSessionEventOnceAsync("ended", CancellationToken.None);
                previousSessionActive = false;
                monitorLostSent = false;
                unknownSinceUtc = null;
            }

            var capture = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(forceCopy: true, refreshInviteLink: true));
            if (capture.WindowHiddenOrMinimized ||
                !capture.RemoteSessionStateKnown || capture.RemoteSessionActive)
            {
                ScheduleInviteLinkRetry("Status StarDesk berubah saat refresh • link tidak diperbarui; coba lagi 1 menit.");
                return;
            }
            if (!capture.InviteLinkRefreshed ||
                string.IsNullOrWhiteSpace(capture.DeviceId) ||
                string.IsNullOrWhiteSpace(capture.VerificationCode) ||
                string.IsNullOrWhiteSpace(capture.InviteUrl))
            {
                ScheduleInviteLinkRetry("Copy & Share belum menghasilkan link baru yang tervalidasi • link lama tidak ditimpa.");
                return;
            }

            await AgentCapturePipeClient.SyncAsync(capture);
            lastObservedPairFingerprint = PairFingerprint(capture);
            lastSyncedFingerprint = Fingerprint(capture);
            remoteSessionStateKnown = true;
            remoteSessionActive = false;
            starDeskWindowWasOpen = true;
            retrySyncOnNextWindowEvent = false;
            RefreshStatus();
            autoSyncLabel.Text = "Invite URL berhasil diperbarui dan disimpan terenkripsi • berikutnya 20 menit lagi.";
            ScheduleInviteLinkSuccess();
        }
        catch (Exception ex)
        {
            ScheduleInviteLinkRetry("Refresh link gagal • " + SafeReason(ex.Message) + " • coba lagi 1 menit.");
        }
        finally
        {
            if (probeLockAcquired) probeGate.Release();
            inviteLinkRefreshBusy = false;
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
        syncButton.Enabled = false;
        syncButton.Text = "Memeriksa sesi...";
        var probeLockAcquired = false;
        try
        {
            await probeGate.WaitAsync();
            probeLockAcquired = true;
            // Inspect without restoring, navigating, reading clipboard, or clicking Copy & Share.
            // Manual sync is allowed only after StarDesk explicitly reports an idle session.
            var sessionProbe = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(allowCopy: false));
            if (sessionProbe.RemoteSessionStateKnown)
            {
                remoteSessionStateKnown = true;
                remoteSessionActive = sessionProbe.RemoteSessionActive;
                RefreshStatus();
            }

            if (sessionProbe.WindowHiddenOrMinimized)
            {
                MessageBox.Show(
                    "StarDesk sedang diminimalkan. Agent tidak akan membukanya otomatis. Tampilkan StarDesk secara manual, lalu lakukan sync saat sesi remote sudah idle.",
                    "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }
            if (!sessionProbe.RemoteSessionStateKnown)
            {
                MessageBox.Show(
                    "Status StarDesk belum bisa dipastikan.\n\nTampilkan StarDesk dan tunggu sampai status Remote Assistance terbaca. Sinkronisasi ditahan demi keamanan sesi rental.",
                    "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }

            if (!remoteSessionActive)
            {
                // A deliberate manual sync on a visible, positively IDLE screen also
                // reconciles an UNKNOWN host state in the server before capture.
                await SendSessionEventOnceAsync("ended", CancellationToken.None);
                previousSessionActive = false;
                monitorLostSent = false;
                unknownSinceUtc = null;
                pendingSyncAfterIdle = false;
            }

            if (remoteSessionActive)
            {
                MessageBox.Show(
                    "Ada pengguna yang sedang menjalankan sesi remote StarDesk.\n\nAgent sekarang standby. Tidak ada Copy & Share atau sinkronisasi kredensial sampai sesi selesai.",
                    "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }

            syncButton.Text = "Membaca StarDesk...";
            var capture = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(forceCopy: true, refreshInviteLink: true));
            if (!capture.RemoteSessionStateKnown || capture.RemoteSessionActive ||
                !capture.InviteLinkRefreshed)
            {
                remoteSessionStateKnown = capture.RemoteSessionStateKnown;
                if (capture.RemoteSessionStateKnown)
                    remoteSessionActive = capture.RemoteSessionActive;
                RefreshStatus();
                MessageBox.Show(
                    "Status sesi berubah atau tidak dapat dipastikan saat proses capture. Tidak ada kredensial yang dikirim. Coba lagi setelah StarDesk benar-benar idle.",
                    "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }

            if (string.IsNullOrWhiteSpace(capture.DeviceId) ||
                string.IsNullOrWhiteSpace(capture.VerificationCode) ||
                string.IsNullOrWhiteSpace(capture.InviteUrl))
            {
                MessageBox.Show(
                    "Agent belum menerima tiga data lengkap dari StarDesk.\n\nPastikan halaman Remote Assistance tampil, lalu coba lagi setelah sesi remote berakhir.",
                    "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }

            await AgentCapturePipeClient.SyncAsync(capture);
            lastSyncedFingerprint = Fingerprint(capture);
            ScheduleInviteLinkSuccess();
            lastObservedPairFingerprint = PairFingerprint(capture);
            remoteSessionStateKnown = true;
            remoteSessionActive = false;
            retrySyncOnNextWindowEvent = false;
            autoSyncLabel.Text = "Manual sync berhasil • Agent kembali memantau event, bukan polling kredensial.";
            MessageBox.Show(
                "Tiga data StarDesk berhasil disinkronkan ke Android DB.\n\nDevice ID: " + capture.DeviceId +
                "\nVerification Code dan Invite URL tidak ditampilkan dan disimpan terenkripsi.",
                "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
            RefreshStatus();
        }
        catch (Exception ex)
        {
            if (remoteSessionStateKnown && !remoteSessionActive)
                retrySyncOnNextWindowEvent = true;
            // The pipe client exposes only an allowlisted backend error code/category.
            // Clipboard credentials and invitation tokens are never included here.
            MessageBox.Show(
                "Sinkronisasi StarDesk belum berhasil.\n\nKode penyebab: " + ex.Message +
                "\n\nPeriksa kode tersebut; Agent tidak akan mengulang Copy & Share secara berkala.",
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
        inviteLinkRefreshTimer.Stop();
        inviteLinkRefreshTimer.Dispose();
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
