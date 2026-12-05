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
    private readonly Button reEnrollButton = new();
    private readonly Label starDeskLabel = new();
    private readonly Label autoSyncLabel = new();
    private readonly NotifyIcon trayIcon;
    private readonly System.Windows.Forms.Timer refreshTimer = new();
    private readonly System.Windows.Forms.Timer monitorHeartbeatTimer = new();
    private readonly System.Windows.Forms.Timer inviteRefreshTimer = new();
    private readonly System.Windows.Forms.Timer standbyGuardTimer = new();
    private static readonly TimeSpan InviteRefreshInterval = TimeSpan.FromMinutes(3);
    private static readonly TimeSpan InviteRefreshRetryInterval = TimeSpan.FromMinutes(1);
    private readonly bool startHiddenToTray;
    private DateTimeOffset nextSessionProbeUtc = DateTimeOffset.MinValue;
    private DateTimeOffset? lastInviteRefreshUtc;
    private DateTimeOffset nextAutoSyncAttemptUtc = DateTimeOffset.MinValue;
    private DateTimeOffset? nextStarDeskLaunchRetryUtc;
    private bool inviteRefreshBusy;
    private bool standbyGuardBusy;
    private bool manualSyncPending;
    private AgentStatus? currentStatus;
    private bool allowClose;
    private bool manualSyncBusy;
    private bool reEnrollmentBusy;
    private bool monitorHeartbeatBusy;
    private bool pendingStopBusy;
    private string lastSyncedFingerprint = "";
    private string lastObservedPairFingerprint = "";
    private bool? previousSessionActive;
    private bool remoteSessionStateKnown;
    private bool remoteSessionActive;
    private bool pendingSyncAfterIdle;
    private bool monitorLostSent;
    private bool confirmedDisconnectAwaitingIdle;
    private DateTimeOffset? unknownSinceUtc;
    private bool starDeskWindowWasOpen;
    private CancellationTokenSource? starDeskEventDebounce;
    private StarDeskWindowEventWatcher? starDeskWatcher;
    private readonly SemaphoreSlim sessionEventGate = new(1, 1);
    private readonly SemaphoreSlim probeGate = new(1, 1);
    private string lastSuccessfulSessionEventType = "";
    private AgentSessionEventResult? lastSessionEventResult;
    private long lastDatabaseSessionEventSequence;
    private bool databaseSessionContextKnown;
    private bool databaseStopCommandPending;
    private string? databaseActiveCoinSessionId;
    private string databaseSessionHostState = "unknown";
    private DateTimeOffset? databaseSessionContextAtUtc;
    private DateTimeOffset nextStartSessionNavigationRetryUtc = DateTimeOffset.MinValue;
    private DateTimeOffset nextInvalidSessionDisconnectUtc = DateTimeOffset.MinValue;
    private DateTimeOffset nextSessionEventRetryUtc = DateTimeOffset.MinValue;

    public AgentTrayForm(bool startHiddenToTray = false)
    {
        this.startHiddenToTray = startHiddenToTray;
        Text = "Ani Games Ready — StarDesk Agent";
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = true;
        ClientSize = new Size(520, 422);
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

        reEnrollButton.Text = "Ajukan pairing ulang • Agent REVOKED";
        reEnrollButton.SetBounds(22, 350, 475, 34);
        reEnrollButton.Visible = false;
        reEnrollButton.Enabled = false;
        reEnrollButton.Click += async (_, _) => await RequestFreshPairingAsync();
        Controls.Add(reEnrollButton);

        var foot = new Label
        {
            Text = "Tutup jendela atau tekan X untuk menyembunyikan ke system tray. Service Agent tetap berjalan.",
            ForeColor = Color.FromArgb(125, 151, 178),
            AutoSize = false,
            Location = new Point(22, 391),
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

        // Credential refresh runs every three minutes, and immediately after startup/session-end IDLE confirmation.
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
            reEnrollButton.Visible = false;
            reEnrollButton.Enabled = false;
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
        reEnrollButton.Visible = string.Equals(displayedState, "REVOKED", StringComparison.Ordinal);
        reEnrollButton.Enabled = reEnrollButton.Visible && !reEnrollmentBusy;
        reEnrollButton.Text = reEnrollmentBusy ? "Mengajukan enrolment baru..." : "Ajukan pairing ulang • Agent REVOKED";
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

    private async Task RequestFreshPairingAsync()
    {
        RefreshStatus();
        if (!string.Equals(currentStatus?.State, "REVOKED", StringComparison.Ordinal))
            return;

        var answer = MessageBox.Show(
            "Agent ini pernah dicabut Owner. Tindakan ini akan membuat Device ID dan token Agent BARU; identitas lama tetap berstatus REVOKED.\n\n" +
            "Pairing baru tetap harus disetujui Owner melalui Admin > Agent PC. PC tidak boleh sedang dipakai pelanggan.\n\n" +
            "Saat memasukkan kode baru di Admin, gunakan nama PC, kelas GPU, dan tarif yang sama seperti data PC lama agar rental PC yang sama dapat dipakai kembali.\n\n" +
            "Lanjutkan mengajukan pairing ulang?",
            "Pairing Ulang Agent yang Dicabut",
            MessageBoxButtons.YesNo,
            MessageBoxIcon.Warning);
        if (answer != DialogResult.Yes)
            return;

        reEnrollmentBusy = true;
        RefreshStatus();
        try
        {
            await AgentCapturePipeClient.BeginFreshEnrollmentAsync();
            MessageBox.Show(
                "Permintaan enrolment baru berhasil dikirim.\n\nSalin kode pairing 8 digit, lalu masukkan pada Admin > Agent PC. Owner harus menyetujui pairing baru sebelum PC kembali ONLINE.",
                "Menunggu Persetujuan Owner",
                MessageBoxButtons.OK,
                MessageBoxIcon.Information);
        }
        catch (Exception ex)
        {
            MessageBox.Show(
                "Permintaan pairing ulang belum selesai.\n\nKode penyebab: " + SafeReason(ex.Message) +
                "\n\nIdentitas lama tidak diaktifkan kembali. Periksa koneksi Agent/API lalu refresh status.",
                "Pairing Ulang Belum Berhasil",
                MessageBoxButtons.OK,
                MessageBoxIcon.Warning);
        }
        finally
        {
            reEnrollmentBusy = false;
            RefreshStatus();
        }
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
            // The service returns the authoritative DB session context, including
            // an existing active rental and any durable Stop command. This prevents
            // an Agent Tray restart from replaying CONNECTED as an unreserved stream.
            var snapshot = await AgentCapturePipeClient.SendMonitorHeartbeatAsync();
            databaseSessionContextKnown = true;
            databaseStopCommandPending = snapshot.StopCommand is not null;
            databaseSessionContextAtUtc = DateTimeOffset.UtcNow;

            // A monitor response can race a just-completed session event. Ignore an
            // older sequence so a stale empty context cannot revoke a newly accepted session.
            if (snapshot.LastSessionEventSequence >= lastDatabaseSessionEventSequence)
            {
                var sequenceAdvanced = snapshot.LastSessionEventSequence > lastDatabaseSessionEventSequence;
                lastDatabaseSessionEventSequence = snapshot.LastSessionEventSequence;
                databaseActiveCoinSessionId = snapshot.ActiveCoinSessionId;
                databaseSessionHostState = snapshot.HostState;

                if (snapshot.StopCommand is null &&
                    !string.IsNullOrWhiteSpace(snapshot.ActiveCoinSessionId))
                {
                    lastSessionEventResult = new AgentSessionEventResult(
                        "connected", "connected", snapshot.HostState, false, null,
                        snapshot.ActiveCoinSessionId, "", snapshot.LastSessionEventSequence);
                    lastSuccessfulSessionEventType = "connected";
                    previousSessionActive = true;
                    monitorLostSent = false;
                }
                else if (snapshot.StopCommand is null &&
                    string.IsNullOrWhiteSpace(snapshot.ActiveCoinSessionId) &&
                    (sequenceAdvanced ||
                     lastSessionEventResult?.EventType == "connected"))
                {
                    previousSessionActive = false;
                    monitorLostSent = false;
                    if (lastSessionEventResult?.EventType == "connected")
                    {
                        lastSessionEventResult = null;
                        lastSuccessfulSessionEventType = "";
                    }
                    databaseActiveCoinSessionId = null;
                    databaseSessionHostState = snapshot.HostState;
                }
            }

            if (snapshot.StopCommand is not null)
                await ExecutePendingStopAsync(snapshot.StopCommand);
        }
        catch (Exception ex)
        {
            autoSyncLabel.Text = "Monitor Agent tertunda • " + SafeReason(ex.Message);
            // The Windows Service expires the Tray monitor lease if this pipe stops.
        }
        finally
        {
            monitorHeartbeatBusy = false;
        }
    }

    private async Task ExecutePendingStopAsync(AgentStopCommand command)
    {
        if (pendingStopBusy || command.CommandId == Guid.Empty)
            return;

        pendingStopBusy = true;
        try
        {
            bool disconnected = !StarDeskHostSupervisor.IsRunning();
            string stopDetail = disconnected ? "stardesk-process-not-running" : "not-attempted";

            if (!disconnected)
            {
                var before = await Task.Run(() =>
                    StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false));
                if (before.RemoteSessionStateKnown && !before.RemoteSessionActive)
                {
                    disconnected = true;
                    stopDetail = "ui-automation-confirmed-idle";
                }
                else
                {
                    var invoked = await Task.Run(() =>
                        StarDeskUiCapture.TryDisconnectRemoteSession(out stopDetail));
                    if (invoked)
                    {
                        for (var attempt = 0; attempt < 12; attempt++)
                        {
                            await Task.Delay(650);
                            if (!StarDeskHostSupervisor.IsRunning())
                            {
                                disconnected = true;
                                stopDetail = "stardesk-process-stopped";
                                break;
                            }

                            var after = await Task.Run(() =>
                                StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false));
                            if (after.RemoteSessionStateKnown && !after.RemoteSessionActive)
                            {
                                disconnected = true;
                                stopDetail = "ui-automation-confirmed-disconnected";
                                break;
                            }
                        }
                    }
                }
            }

            if (!disconnected)
            {
                autoSyncLabel.Text = "STOP PENDING • tombol Disconnect StarDesk belum terverifikasi. Meter DB tetap berjalan; perlu pemeriksaan Owner.";
                return;
            }

            var acknowledgement = await AgentCapturePipeClient.ConfirmStopAsync(command.CommandId);
            var confirmed = acknowledgement.TryGetProperty("confirmed", out var confirmedValue) &&
                confirmedValue.ValueKind == System.Text.Json.JsonValueKind.True;
            if (!confirmed)
            {
                var reason = acknowledgement.TryGetProperty("reason", out var reasonValue) &&
                    reasonValue.ValueKind == System.Text.Json.JsonValueKind.String
                    ? reasonValue.GetString() ?? "HOST_IDLE_NOT_CONFIRMED"
                    : "HOST_IDLE_NOT_CONFIRMED";
                autoSyncLabel.Text = "STOP PENDING • StarDesk sudah terputus tetapi DB belum mengonfirmasi (" +
                    SafeReason(reason) + "). Agent akan mencoba lagi.";
                return;
            }

            remoteSessionStateKnown = true;
            remoteSessionActive = false;
            previousSessionActive = false;
            monitorLostSent = false;
            unknownSinceUtc = null;
            lastSuccessfulSessionEventType = "ended";
            lastSessionEventResult = new AgentSessionEventResult(
                "ended", "ended", "idle", false, null,
                command.SessionId, "", lastDatabaseSessionEventSequence);
            confirmedDisconnectAwaitingIdle = true;
            lastDatabaseSessionEventSequence = Math.Max(
                lastDatabaseSessionEventSequence, lastSessionEventResult.LastSessionEventSequence);
            databaseActiveCoinSessionId = null;
            databaseStopCommandPending = false;
            databaseSessionHostState = "idle";
            databaseSessionContextKnown = true;
            databaseSessionContextAtUtc = DateTimeOffset.UtcNow;
            autoSyncLabel.Text = "STOP CONFIRMED • StarDesk terputus dan settlement Coin dikonfirmasi database.";
            RefreshStatus();
        }
        catch (Exception ex)
        {
            autoSyncLabel.Text = "STOP PENDING • konfirmasi tertunda: " + SafeReason(ex.Message);
        }
        finally
        {
            pendingStopBusy = false;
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
                else if (previousSessionActive == true || remoteSessionActive ||
                    databaseStopCommandPending ||
                    !string.IsNullOrWhiteSpace(databaseActiveCoinSessionId) ||
                    string.Equals(databaseSessionHostState, "active", StringComparison.Ordinal) ||
                    HasAuthoritativeActiveCoinSession())
                {
                    // A destroyed HWND while a session/STOP is present in either DB
                    // or local state can mean close-to-tray. Never foreground StarDesk.
                    StarDeskHostSupervisor.RememberRunningExecutable();
                    autoSyncLabel.Text = "StarDesk UI tertutup saat remote aktif • tidak dipulihkan ke depan.";
                }
                else
                {
                    // The app may already be running but hidden to the notification
                    // area. Restore its original HWND before asking the single-instance
                    // executable to nudge itself; do not launch a duplicate process.
                    var restoredExisting = await Task.Run(
                        () => StarDeskUiCapture.TryRestoreExistingMainWindowForStandby(out _),
                        cancellationToken);
                    if (restoredExisting)
                    {
                        nextStarDeskLaunchRetryUtc = null;
                        autoSyncLabel.Text = "StarDesk masih berjalan di tray • jendela utama dipulihkan.";
                    }
                    else if (StarDeskHostSupervisor.TryLaunchOrActivate(out var activationReason))
                    {
                        nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                        autoSyncLabel.Text = "StarDesk masih berjalan di tray • meminta instance utama menampilkan jendela.";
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

            // First read is passive: no Copy & Share, clipboard, or session write.
            // On a fresh DB context with no active rental/STOP, a visible StarDesk
            // window may be safely guided to the Start Session page even when its
            // current tab does not expose IDLE markers. The page itself is then
            // re-read and must pass the full UIA signature before it can count as IDLE.
            var canBootstrapStartSession = HasFreshDatabaseSessionContext() &&
                string.IsNullOrWhiteSpace(databaseActiveCoinSessionId) &&
                !databaseStopCommandPending &&
                !string.Equals(databaseSessionHostState, "active", StringComparison.Ordinal) &&
                previousSessionActive != true &&
                !monitorLostSent &&
                !confirmedDisconnectAwaitingIdle;
            if (DateTimeOffset.UtcNow < nextStartSessionNavigationRetryUtc)
                canBootstrapStartSession = false;
            else if (canBootstrapStartSession)
                nextStartSessionNavigationRetryUtc = DateTimeOffset.UtcNow.AddSeconds(8);

            var observed = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(
                    allowCopy: false,
                    ensureRemoteSupportPage: canBootstrapStartSession,
                    allowOcr: false,
                    allowNavigationWhenStateUnknown: canBootstrapStartSession),
                cancellationToken);

            // StarDesk may have started before Agent and hidden its main form to the
            // notification area. If DB proves there is no billable session or pending
            // STOP, restore that existing HWND instead of waiting forever on UNKNOWN.
            // This is the one-shot IDLE recovery path; it never runs for UIA ACTIVE.
            if (CanRestoreStarDeskForStandby() &&
                !observed.RemoteSessionStateKnown &&
                (observed.WindowHiddenOrMinimized || observed.WindowHandle == IntPtr.Zero) &&
                (!nextStarDeskLaunchRetryUtc.HasValue ||
                 DateTimeOffset.UtcNow >= nextStarDeskLaunchRetryUtc.Value))
            {
                var restoreAttempted = observed.WindowHandle != IntPtr.Zero;
                var restored = await Task.Run(() =>
                {
                    if (observed.WindowHandle != IntPtr.Zero &&
                        StarDeskUiCapture.RestoreWindowForStandby(observed.WindowHandle))
                        return true;
                    return StarDeskUiCapture.TryRestoreExistingMainWindowForStandby(out _);
                }, cancellationToken);

                if (restored)
                {
                    nextStarDeskLaunchRetryUtc = null;
                    starDeskWindowWasOpen = true;
                    await Task.Delay(350, cancellationToken);
                    observed = await Task.Run(
                        () => StarDeskUiCapture.ReadPartial(
                            allowCopy: false,
                            ensureRemoteSupportPage: true,
                            allowOcr: false,
                            allowNavigationWhenStateUnknown: true),
                        cancellationToken);
                }
                else
                {
                    if (observed.WindowHandle == IntPtr.Zero)
                        StarDeskHostSupervisor.TryLaunchOrActivate(out _);
                    nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                    autoSyncLabel.Text = restoreAttempted
                        ? "STAR DESK STARTUP • jendela lama ditemukan tetapi belum bisa dipulihkan; mencoba ulang."
                        : "STAR DESK STARTUP • mencari instance StarDesk di tray; permintaan pemulihan dijadwalkan ulang.";
                }
            }

            if (observed.WindowHandle == IntPtr.Zero)
            {
                // A missing HWND is not proof of IDLE. Keep the previous session state
                // conservative; if a session was active, the monitor-loss safety window
                // will stop billing instead of inventing an idle transition.
                if (!observed.RemoteSessionStateKnown)
                {
                    // UNKNOWN is a read-quality diagnostic, never a session-end event.
                    // The DB session keeps billing until an explicit disconnect is confirmed.
                    unknownSinceUtc ??= DateTimeOffset.UtcNow;
                }

                if (CanRestoreStarDeskForStandby() &&
                    (!nextStarDeskLaunchRetryUtc.HasValue ||
                     DateTimeOffset.UtcNow >= nextStarDeskLaunchRetryUtc.Value))
                {
                    var restoredExisting = await Task.Run(
                        () => StarDeskUiCapture.TryRestoreExistingMainWindowForStandby(out _),
                        cancellationToken);
                    if (restoredExisting)
                    {
                        nextStarDeskLaunchRetryUtc = null;
                        starDeskWindowWasOpen = true;
                        autoSyncLabel.Text = "StarDesk tersembunyi ke tray • jendela utama dipanggil kembali.";
                    }
                    else if (StarDeskHostSupervisor.TryLaunchOrActivate(out var reason))
                        nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                    else
                    {
                        nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                        autoSyncLabel.Text = "StarDesk belum menampilkan jendela utama • " + reason;
                    }
                }
                else if (previousSessionActive == true || remoteSessionActive ||
                    databaseStopCommandPending || HasAuthoritativeActiveCoinSession())
                {
                    autoSyncLabel.Text = monitorLostSent || databaseStopCommandPending
                        ? "STAR DESK UNKNOWN • sesi/STOP masih diamankan; jendela pelanggan tidak disentuh."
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

                // UNKNOWN is not permission to hide, restore, or end a renter window.
                // If DB still has an active session, leave the StarDesk window exactly
                // as the operator left it; the DB coin meter remains authoritative.
                autoSyncLabel.Text = HasAuthoritativeActiveCoinSession()
                    ? "DB SESSION ACTIVE • UIA UNKNOWN; tidak memaksa minimize. Jendela dapat dipakai untuk maintenance."
                    : previousSessionActive == true
                        ? "STAR DESK UNKNOWN • meter Coin DB tetap berjalan; menunggu bukti IDLE atau perintah Stop."
                        : canBootstrapStartSession
                            ? "STAR DESK UNKNOWN • mencari Remote Support > Start Session; belum ada Copy/DB write."
                            : "STAR DESK UNKNOWN • status sesi belum terbaca; OCR tidak dipakai untuk perhitungan Coin.";
                return;
            }

            if (observed.RemoteSessionActive)
            {
                unknownSinceUtc = null;
                starDeskWindowWasOpen = true;
                pendingSyncAfterIdle = false;

                if (confirmedDisconnectAwaitingIdle)
                {
                    autoSyncLabel.Text = "DISCONNECT SUDAH DIKONFIRMASI • menunggu StarDesk mengonfirmasi IDLE sebelum sesi baru.";
                    return;
                }

                if (databaseStopCommandPending)
                {
                    autoSyncLabel.Text = "STOP DB MASIH PENDING • sesi tidak divalidasi ulang atau dinavigasi sampai Disconnect terkonfirmasi.";
                    return;
                }

                // A positive StarDesk ACTIVE marker is not sufficient authorization.
                // The database must confirm an existing connected session or approve
                // the matching reservation before the customer stream is allowed.
                if (!HasFreshDatabaseSessionContext())
                {
                    autoSyncLabel.Text = "REMOTE ACTIVE • menunggu verifikasi status sesi dari database; tidak memaksa jendela StarDesk.";
                    return;
                }

                // A DB session id with host_state UNKNOWN is not permission to
                // replay CONNECTED: the wrapper would treat it as an unreserved
                // connection. Wait for a fresh DB context or a durable Stop command.
                if (!string.IsNullOrWhiteSpace(databaseActiveCoinSessionId) &&
                    !string.Equals(databaseSessionHostState, "active", StringComparison.Ordinal))
                {
                    autoSyncLabel.Text = "REMOTE ACTIVE • sesi tercatat di DB tetapi status host belum terkonfirmasi; menunggu context/STOP berikutnya.";
                    return;
                }

                var enteredActive = previousSessionActive != true || monitorLostSent ||
                    lastSessionEventResult?.IsAuthorizedConnected != true;
                if (enteredActive)
                {
                    var authorization = await SendSessionEventOnceAsync("connected", cancellationToken);
                    if (!authorization.IsAuthorizedConnected)
                    {
                        autoSyncLabel.Text = "SESI REMOTE DITOLAK DATABASE • meminta Disconnect otomatis (" +
                            SafeReason(authorization.Reason) + ").";
                        if (DateTimeOffset.UtcNow >= nextInvalidSessionDisconnectUtc)
                        {
                            nextInvalidSessionDisconnectUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                            var stopCommand = authorization.ToStopCommand();
                            if (stopCommand is not null)
                                await ExecutePendingStopAsync(stopCommand);
                            else if (authorization.SessionStatus is "unreserved" or "failed")
                                await DisconnectRejectedRemoteSessionAsync(authorization.Reason, cancellationToken);
                            else
                                autoSyncLabel.Text = "REMOTE ACTIVE • respons DB belum cukup untuk memutus sesi; menunggu verifikasi ulang.";
                        }
                        return;
                    }

                    lastDatabaseSessionEventSequence = Math.Max(
                        lastDatabaseSessionEventSequence, authorization.LastSessionEventSequence);
                    databaseActiveCoinSessionId = authorization.SessionId;
                    databaseSessionHostState = authorization.HostState;
                    databaseSessionContextKnown = true;
                    databaseSessionContextAtUtc = DateTimeOffset.UtcNow;
                    previousSessionActive = true;
                    monitorLostSent = false;

                    // Minimize exactly once on the authorized transition to ACTIVE.
                    // Do not repeat this from the 2-second watchdog: the Owner must
                    // be able to restore StarDesk temporarily for maintenance.
                    var minimizedAtSessionStart = observed.WindowHandle != IntPtr.Zero &&
                        await Task.Run(
                            () => StarDeskUiCapture.MinimizeForRemoteSession(observed.WindowHandle),
                            cancellationToken);
                    autoSyncLabel.Text = minimizedAtSessionStart
                        ? "REMOTE ACTIVE • sesi disetujui DB; StarDesk diminimalkan satu kali saat sesi dimulai."
                        : "REMOTE ACTIVE • sesi disetujui DB; tidak ada force-minimize berulang.";
                    return;
                }

                // The session was already ACTIVE before this probe. Leave the
                // StarDesk window in its current state; maintenance must remain possible.
                autoSyncLabel.Text = "REMOTE ACTIVE • sesi valid; jendela StarDesk tidak dipaksa minimize ulang.";
                return;
            }

            // StarDesk explicitly reports IDLE here.
            unknownSinceUtc = null;
            confirmedDisconnectAwaitingIdle = false;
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

            // Ensure the Start Session / Remote Support page using UI Automation only. This operation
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
                        // A remote session may begin between the first IDLE read and
                        // standby recovery. Leave the window alone here; the next ACTIVE
                        // probe performs DB authorization and a single minimize if valid.
                        autoSyncLabel.Text = "Sesi berubah ACTIVE saat standby recovery • validasi DB menyusul; tanpa force-minimize.";
                        RefreshStatus();
                        return;
                    }
                }

                autoSyncLabel.Text = "StarDesk tampil, tetapi halaman Start Session / Remote Support belum terverifikasi • penjagaan lokal tetap aktif.";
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
                    autoSyncLabel.Text = "Start Session / Remote Support terdeteksi IDLE, tetapi jendela belum tampil • coba ulang lokal.";
                    nextSessionProbeUtc = DateTimeOffset.UtcNow.AddSeconds(1);
                    return;
                }
            }

            if (supportPage.WindowHandle != IntPtr.Zero)
                await Task.Run(() => StarDeskUiCapture.KeepWindowTopmost(supportPage.WindowHandle), cancellationToken);

            remoteSessionStateKnown = true;
            remoteSessionActive = false;
            starDeskWindowWasOpen = true;
            if (sessionJustEnded || unknownReconciliation || appJustOpened)
                pendingSyncAfterIdle = true;

            autoSyncLabel.Text = "STANDBY • StarDesk dijaga tetap terbuka pada Start Session / Remote Support. Sync kredensial tiap 3 menit.";
            RefreshStatus();
        }
        finally
        {
            probeGate.Release();
        }
    }

    private bool HasFreshDatabaseSessionContext()
    {
        if (!databaseSessionContextKnown || !databaseSessionContextAtUtc.HasValue)
            return false;
        var age = DateTimeOffset.UtcNow - databaseSessionContextAtUtc.Value;
        return age >= TimeSpan.FromSeconds(-30) && age <= TimeSpan.FromSeconds(45);
    }

    private bool HasAuthoritativeActiveCoinSession() =>
        HasFreshDatabaseSessionContext() &&
        !string.IsNullOrWhiteSpace(databaseActiveCoinSessionId) &&
        string.Equals(databaseSessionHostState, "active", StringComparison.Ordinal);

    // A hidden StarDesk window may be restored only when a fresh DB context proves
    // there is no active rental, no durable STOP, and no previously active local session.
    private bool CanRestoreStarDeskForStandby() =>
        HasFreshDatabaseSessionContext() &&
        string.IsNullOrWhiteSpace(databaseActiveCoinSessionId) &&
        !databaseStopCommandPending &&
        !string.Equals(databaseSessionHostState, "active", StringComparison.Ordinal) &&
        previousSessionActive != true &&
        !monitorLostSent;

    private async Task DisconnectRejectedRemoteSessionAsync(
        string reason, CancellationToken cancellationToken)
    {
        if (!StarDeskHostSupervisor.IsRunning())
        {
            remoteSessionStateKnown = true;
            remoteSessionActive = false;
            previousSessionActive = false;
            lastSessionEventResult = null;
            lastSuccessfulSessionEventType = "ended";
            confirmedDisconnectAwaitingIdle = true;
            autoSyncLabel.Text = "SESI TIDAK VALID • proses StarDesk sudah berhenti.";
            return;
        }

        var invoked = await Task.Run(
            () => StarDeskUiCapture.TryDisconnectRemoteSession(out _),
            cancellationToken);
        if (!invoked)
        {
            autoSyncLabel.Text = "SESI TIDAK VALID • tombol Disconnect belum ditemukan; Agent akan mencoba ulang.";
            return;
        }

        for (var attempt = 0; attempt < 12; attempt++)
        {
            await Task.Delay(650, cancellationToken);
            if (!StarDeskHostSupervisor.IsRunning())
            {
                remoteSessionStateKnown = true;
                remoteSessionActive = false;
                previousSessionActive = false;
                lastSessionEventResult = null;
                lastSuccessfulSessionEventType = "ended";
                confirmedDisconnectAwaitingIdle = true;
                autoSyncLabel.Text = "SESI TIDAK VALID • proses StarDesk berhenti setelah Disconnect.";
                return;
            }

            var after = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false),
                cancellationToken);
            if (after.RemoteSessionStateKnown && !after.RemoteSessionActive)
            {
                remoteSessionStateKnown = true;
                remoteSessionActive = false;
                previousSessionActive = false;
                lastSessionEventResult = null;
                lastSuccessfulSessionEventType = "ended";
                confirmedDisconnectAwaitingIdle = true;
                autoSyncLabel.Text = "SESI TIDAK VALID • Disconnect terverifikasi; " +
                    SafeReason(reason) + ".";
                return;
            }
        }

        autoSyncLabel.Text = "SESI TIDAK VALID • Disconnect sudah dikirim tetapi status putus belum terverifikasi; Agent akan coba lagi.";
    }

    private async Task<AgentSessionEventResult> SendSessionEventOnceAsync(
        string eventType, CancellationToken cancellationToken)
    {
        await sessionEventGate.WaitAsync(cancellationToken);
        try
        {
            var normalized = (eventType ?? "").Trim().ToLowerInvariant();
            if (lastSuccessfulSessionEventType == normalized && lastSessionEventResult is not null)
                return lastSessionEventResult;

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
                var result = await AgentCapturePipeClient.SendSessionEventAsync(normalized, cancellationToken);
                lastSessionEventResult = result;
                lastSuccessfulSessionEventType = normalized;
                lastDatabaseSessionEventSequence = Math.Max(
                    lastDatabaseSessionEventSequence, result.LastSessionEventSequence);
                nextSessionEventRetryUtc = DateTimeOffset.MinValue;
                return result;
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

        // Read DB state first, then inspect the existing StarDesk window passively.
        // Never foreground a minimized/unknown host over a renter just because the
        // DB currently has no Coin session row.
        await SendMonitorHeartbeatAsync();
        var databaseHasActiveSession = HasFreshDatabaseSessionContext() &&
            !string.IsNullOrWhiteSpace(databaseActiveCoinSessionId);
        var databaseMustNotBeActivated = HasFreshDatabaseSessionContext() &&
            (databaseHasActiveSession ||
             databaseStopCommandPending ||
             string.Equals(databaseSessionHostState, "active", StringComparison.Ordinal));

        if (!StarDeskHostSupervisor.IsRunning())
        {
            // A missing StarDesk process cannot still carry a live desktop stream.
            // Settle any stale DB session, then launch the normal standby app.
            if (databaseHasActiveSession)
            {
                try
                {
                    await SendSessionEventOnceAsync("ended", CancellationToken.None);
                    previousSessionActive = false;
                    databaseActiveCoinSessionId = null;
                    databaseStopCommandPending = false;
                    databaseSessionHostState = "idle";
                    lastSessionEventResult = null;
                    lastSuccessfulSessionEventType = "ended";
                }
                catch (Exception ex)
                {
                    autoSyncLabel.Text = "Startup • StarDesk host berhenti; settlement sesi DB tertunda: " +
                        SafeReason(ex.Message);
                }
            }

            if (databaseStopCommandPending)
            {
                autoSyncLabel.Text = "Startup • STOP DB masih PENDING; StarDesk tidak dibuka ulang sebelum putus terkonfirmasi.";
                return;
            }

            if (StarDeskHostSupervisor.TryLaunchIfMissing(out var launchReason))
            {
                nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                autoSyncLabel.Text = "Startup • membuka StarDesk untuk Remote Support > Start Session...";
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
            StarDeskHostSupervisor.RememberRunningExecutable();

            // Read a minimized/hidden window without raising it. The probe can still
            // see UIA status markers and decide whether the session is ACTIVE or IDLE.
            var startupSnapshot = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false));

            if (databaseMustNotBeActivated)
            {
                autoSyncLabel.Text = databaseStopCommandPending
                    ? "Startup • STOP DB masih PENDING; jendela StarDesk tidak diangkat ke depan."
                    : "Startup • sesi StarDesk aktif di DB; jendela tidak diangkat ke depan.";
            }
            else if (startupSnapshot.RemoteSessionStateKnown && startupSnapshot.RemoteSessionActive)
            {
                autoSyncLabel.Text = "Startup • remote ACTIVE terdeteksi; validasi DB berjalan tanpa memunculkan jendela.";
            }
            else if (CanRestoreStarDeskForStandby() &&
                !startupSnapshot.RemoteSessionStateKnown &&
                (startupSnapshot.WindowHiddenOrMinimized || startupSnapshot.WindowHandle == IntPtr.Zero))
            {
                // StarDesk may finish its own startup first and hide to the tray before
                // Agent Desktop starts. The fresh empty DB context above makes it safe
                // to restore the original StarDesk HWND instead of launching a duplicate.
                var restoredExisting = await Task.Run(
                    () => StarDeskUiCapture.TryRestoreExistingMainWindowForStandby(out _));
                if (restoredExisting)
                {
                    nextStarDeskLaunchRetryUtc = null;
                    starDeskWindowWasOpen = true;
                    autoSyncLabel.Text = "Startup • jendela StarDesk yang sudah ada dipulihkan dari tray.";
                    await Task.Delay(350);
                }
                else
                {
                    if (startupSnapshot.WindowHandle == IntPtr.Zero)
                        StarDeskHostSupervisor.TryLaunchOrActivate(out _);
                    nextStarDeskLaunchRetryUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                    autoSyncLabel.Text = "Startup • instance StarDesk ditemukan; permintaan pemulihan dijadwalkan ulang.";
                }
            }
            else
            {
                autoSyncLabel.Text = "Startup • memeriksa Remote Support > Start Session secara pasif.";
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
                        autoSyncLabel.Text = "StarDesk tertutup saat standby • proses dibuka ulang; memulihkan Start Session / Remote Support.";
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
            if (pendingSyncAfterIdle && DateTimeOffset.UtcNow >= nextAutoSyncAttemptUtc)
                await RefreshInviteIfDueAsync(forceImmediate: true);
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
        var retryAt = DateTimeOffset.UtcNow + InviteRefreshRetryInterval;
        nextAutoSyncAttemptUtc = retryAt;
        lastInviteRefreshUtc = retryAt - InviteRefreshInterval;
    }

    private async Task RefreshInviteIfDueAsync(bool forceImmediate = false)
    {
        var agentStatus = AgentStorage.ReadStatus();
        if (inviteRefreshBusy || manualSyncBusy ||
            agentStatus?.IsPaired != true || !HasFreshServerHeartbeat(agentStatus))
            return;

        var now = DateTimeOffset.UtcNow;
        if (now < nextAutoSyncAttemptUtc)
            return;

        var lastRefresh = lastInviteRefreshUtc ?? currentStatus?.LastStarDeskSyncUtc;
        if (!forceImmediate && lastRefresh.HasValue && now - lastRefresh.Value < InviteRefreshInterval)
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
            autoSyncLabel.Text = forceImmediate
                ? "Auto-sync segera • memvalidasi IDLE dan Start Session / Remote Support..."
                : "Auto-sync 3 menit • memvalidasi IDLE dan halaman Start Session / Remote Support...";
            var state = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(allowCopy: false));
            if (!state.RemoteSessionStateKnown || state.RemoteSessionActive)
            {
                if (state.RemoteSessionStateKnown)
                {
                    remoteSessionStateKnown = true;
                    remoteSessionActive = state.RemoteSessionActive;
                }
                // ACTIVE/UNKNOWN manual-refresh probes never alter the host window.
                // The one-shot minimization belongs exclusively to the authorized
                // CONNECTED transition in ProbeStarDeskAsync.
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
                autoSyncLabel.Text = "Auto-sync ditahan • Start Session / Remote Support belum terverifikasi IDLE dan terlihat.";
                return;
            }

            autoSyncLabel.Text = forceImmediate
                ? "Auto-sync segera • membaca ulang Copy & Share resmi StarDesk..."
                : "Auto-sync 3 menit • membaca ulang Copy & Share resmi StarDesk...";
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
            nextAutoSyncAttemptUtc = DateTimeOffset.MinValue;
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
                // A manual sync request must not minimize or otherwise disturb a
                // renter's/Owner's StarDesk window. Queue it until confirmed IDLE.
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
                autoSyncLabel.Text = "Sync manual ditahan • menu Start Session / Remote Support belum terverifikasi IDLE dan terlihat.";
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
            nextAutoSyncAttemptUtc = DateTimeOffset.MinValue;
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
            "Keluar dari Agent Desktop?\n\nWindows Service tetap berjalan. Bila sesi remote masih aktif, DB tetap menghitung Coin meski Agent Tray ditutup. Jalankan Agent Desktop kembali agar perintah Disconnect dapat dijalankan dan dikonfirmasi; jangan keluar saat pelanggan masih terhubung.",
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
