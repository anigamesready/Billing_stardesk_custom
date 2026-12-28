using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using AniGamesReady.Agent.Shared;

namespace AniGamesReady.Agent.Tray;

public sealed class AgentTrayForm : Form
{
    [StructLayout(LayoutKind.Sequential)]
    private struct LastInputInfo
    {
        public uint cbSize;
        public uint dwTime;
    }

    [DllImport("user32.dll")]
    private static extern bool GetLastInputInfo(ref LastInputInfo info);

    [DllImport("kernel32.dll")]
    private static extern uint GetTickCount();
    private readonly Label stateLabel = new();
    private readonly Label detailLabel = new();
    private readonly Label deviceIdLabel = new();
    private readonly Label codeLabel = new();
    private readonly Button copyButton = new();
    private readonly Button refreshButton = new();
    private readonly Button syncButton = new();
    private readonly Button resetIdentityButton = new();
    private readonly Label starDeskLabel = new();
    private readonly Label autoSyncLabel = new();
    private readonly Label wolRelayLabel = new();
    private readonly Button wolRelayButton = new();
    private readonly Button wolUnpairButton = new();
    private readonly NotifyIcon trayIcon;
    private readonly System.Windows.Forms.Timer refreshTimer = new();
    private readonly System.Windows.Forms.Timer monitorHeartbeatTimer = new();
    private readonly System.Windows.Forms.Timer inviteRefreshTimer = new();
    private readonly System.Windows.Forms.Timer standbyGuardTimer = new();
    private readonly System.Windows.Forms.Timer panelRefreshTimer = new();
    private readonly System.Windows.Forms.Timer standbyCountdownUiTimer = new();
    private readonly System.Windows.Forms.Timer closeButtonGuardTimer = new();
    private readonly System.Windows.Forms.Timer fullscreenGuardTimer = new();
    private readonly System.Windows.Forms.Timer disconnectRecoveryTimer = new();
    private readonly FloatingCoinPanelForm coinPanel;
    private readonly StarDeskCloseButtonGuard closeButtonGuard;
    private static readonly TimeSpan InviteRefreshInterval = TimeSpan.FromMinutes(3);
    private static readonly TimeSpan InviteRefreshRetryInterval = TimeSpan.FromMinutes(1);
    private readonly bool startHiddenToTray;
    private DateTimeOffset nextSessionProbeUtc = DateTimeOffset.MinValue;
    private DateTimeOffset nextEventDrivenProbeUtc = DateTimeOffset.MinValue;
    private DateTimeOffset nextSessionGuardProbeUtc = DateTimeOffset.MinValue;
    private DateTimeOffset nextServerNetworkGuardProbeUtc = DateTimeOffset.MinValue;
    private DateTimeOffset? lastInviteRefreshUtc;
    private DateTimeOffset nextInviteRetryUtc = DateTimeOffset.MinValue;
    private DateTimeOffset? nextStarDeskLaunchRetryUtc;
    private bool inviteRefreshBusy;
    private bool standbyGuardBusy;
    private bool manualSyncPending;
    private AgentStatus? currentStatus;
    private bool allowClose;
    private bool manualSyncBusy;
    private bool monitorHeartbeatBusy;
    private bool pendingStopBusy;
    private string lastSyncedFingerprint = "";
    private string lastObservedPairFingerprint = "";
    private bool? previousSessionActive;
    private bool remoteSessionStateKnown;
    private bool remoteSessionActive;
    private bool pendingSyncAfterIdle;
    private bool monitorLostSent;
    private DateTimeOffset? unknownSinceUtc;
    private string latestPowerSessionState = "UNKNOWN";
    private DateTimeOffset? latestPowerSessionStateUtc;
    private bool starDeskWindowWasOpen;
    private CancellationTokenSource? starDeskEventDebounce;
    private StarDeskWindowEventWatcher? starDeskWatcher;
    private readonly SemaphoreSlim sessionEventGate = new(1, 1);
    // All session-ending triggers converge here; callers queue instead of silently dropping STOP.
    private readonly SemaphoreSlim sessionTerminationGate = new(1, 1);
    private readonly SemaphoreSlim probeGate = new(1, 1);
    private string lastSuccessfulSessionEventType = "";
    private DateTimeOffset nextSessionEventRetryUtc = DateTimeOffset.MinValue;
    private string activeAuthorizedSessionId = "";
    private string lastAutoMinimizedSessionId = LoadLastAutoMinimizedSessionId();
    private string pendingIdleSessionId = "";
    private string pendingIdleSource = "";
    private DateTimeOffset? pendingIdleLastSampleUtc;
    private int pendingIdleSamples;
    private bool idleSessionContextChecked;
    private DateTimeOffset nextSessionContextProbeUtc = DateTimeOffset.MinValue;
    private DateTimeOffset nextStartSessionNavigationRetryUtc = DateTimeOffset.MinValue;
    private DateTimeOffset lastStaleStopRetryUtc = DateTimeOffset.MinValue;
    private bool panelRefreshBusy;
    private bool panelStopBusy;
    private bool shutdownScheduled;
    private string panelSessionId = "";
    private decimal? panelCoinBalance;
    private DateTimeOffset? panelCoinBalanceUpdatedUtc;

    public AgentTrayForm(bool startHiddenToTray = false)
    {
        this.startHiddenToTray = startHiddenToTray;
        coinPanel = new FloatingCoinPanelForm();
        coinPanel.StopRequested += async (_, _) => await StopSessionFromPanelAsync(scheduleShutdown: false);
        coinPanel.ShutdownRequested += async (_, _) => await StopSessionFromPanelAsync(scheduleShutdown: true);
        coinPanel.CancelShutdownRequested += (_, _) => CancelScheduledShutdown();
        closeButtonGuard = new StarDeskCloseButtonGuard();

        Text = "Ani Games Ready — StarDesk Agent";
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = true;
        ClientSize = new Size(520, 492);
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
        copyButton.SetBounds(22, 320, 160, 38);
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

        wolRelayLabel.SetBounds(22, 290, 475, 20);
        wolRelayLabel.ForeColor = Color.FromArgb(255, 214, 128);
        wolRelayLabel.AutoEllipsis = true;
        wolRelayLabel.Text = "WoL Relay: belum dipasangkan.";
        Controls.Add(wolRelayLabel);

        refreshButton.Text = "Refresh status";
        refreshButton.SetBounds(190, 320, 135, 38);
        refreshButton.Click += (_, _) => RefreshStatus();
        Controls.Add(refreshButton);

        syncButton.Text = "Sinkronkan StarDesk";
        syncButton.SetBounds(335, 320, 162, 38);
        syncButton.Click += async (_, _) => await SyncStarDeskAsync();
        syncButton.Enabled = false;
        Controls.Add(syncButton);

        wolRelayButton.Text = "Pair WoL Relay";
        wolRelayButton.SetBounds(22, 365, 230, 38);
        wolRelayButton.Click += async (_, _) => await PairWolRelayAsync();
        Controls.Add(wolRelayButton);
        wolUnpairButton.Text = "Unpair WoL Relay";
        wolUnpairButton.SetBounds(267, 365, 230, 38);
        wolUnpairButton.Click += async (_, _) => await UnpairWolRelayAsync();
        Controls.Add(wolUnpairButton);

        resetIdentityButton.Text = "Buat identitas Agent baru (REVOKED)";
        resetIdentityButton.SetBounds(22, 410, 475, 38);
        resetIdentityButton.Visible = false;
        resetIdentityButton.Enabled = false;
        resetIdentityButton.Click += async (_, _) => await ResetRevokedIdentityAsync();
        Controls.Add(resetIdentityButton);

        var foot = new Label
        {
            Text = "Tutup jendela atau tekan X untuk menyembunyikan ke system tray. Service Agent tetap berjalan.",
            ForeColor = Color.FromArgb(125, 151, 178),
            AutoSize = false,
            Location = new Point(22, 458),
            Size = new Size(475, 24),
            Font = new Font("Segoe UI", 8F)
        };
        Controls.Add(foot);

        var menu = new ContextMenuStrip();
        menu.Items.Add("Buka Ani Games Ready Agent", null, (_, _) => ShowWindow());
        menu.Items.Add("Salin kode pairing", null, (_, _) => CopyPairingCode());
        menu.Items.Add("Sinkronkan StarDesk", null, async (_, _) => await SyncStarDeskAsync());
        menu.Items.Add("Pair WoL Relay", null, async (_, _) => await PairWolRelayAsync());
        menu.Items.Add("Unpair WoL Relay", null, async (_, _) => await UnpairWolRelayAsync());
        menu.Items.Add("Buat identitas baru (hanya jika REVOKED)", null, async (_, _) => await ResetRevokedIdentityAsync());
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

        refreshTimer.Interval = 5000;
        refreshTimer.Tick += (_, _) => RefreshStatus();
        refreshTimer.Start();

        // Local liveness only: this does not copy credentials or sync the pairing.
        // Local named-pipe poll only. STOP is cached by the Windows Service from
        // the normal DB pulse, so this does not add repeated Cloudflare requests.
        // Check every second so Coin exhaustion is delivered promptly without adding
        // DB/API traffic or another UIA/OCR pass.
        monitorHeartbeatTimer.Interval = 1_000;
        monitorHeartbeatTimer.Tick += async (_, _) => await SendMonitorHeartbeatAsync();
        monitorHeartbeatTimer.Start();

        // Local scheduler checks every 10 seconds; startup/session-end triggers still call it immediately.
        // Actual Copy & Share/API sync is throttled to 3 minutes; ACTIVE/UNKNOWN never sync.
        inviteRefreshTimer.Interval = 10_000;
        inviteRefreshTimer.Tick += async (_, _) => await RefreshInviteIfDueAsync();
        inviteRefreshTimer.Start();

        // Local-only fallback guard: check StarDesk process/window every 5 seconds. It does not
        // send status to the DB; session events and 3-minute credential sync are separate.
        standbyGuardTimer.Interval = 15_000;
        standbyGuardTimer.Tick += async (_, _) => await MaintainStarDeskWindowAsync();
        standbyGuardTimer.Start();

        // Panel refresh reads the Service's 15-second DB cache through a local named pipe.
        // No new HTTP, Cloudflare or database polling is introduced.
        panelRefreshTimer.Interval = 5000;
        panelRefreshTimer.Tick += async (_, _) => await RefreshFloatingPanelAsync();
        panelRefreshTimer.Start();

        // Display-only snapshot from the Service's authoritative one-second idle countdown.
        // This reads ProgramData locally and never creates another DB/API timer.
        standbyCountdownUiTimer.Interval = 1000;
        standbyCountdownUiTimer.Tick += (_, _) => RefreshStandbyCountdownOverlay();
        standbyCountdownUiTimer.Start();

        // The X guard revalidates UIA bounds every 15 seconds and intercepts only a matching click.
        // own title-bar Close button. Other app windows and other title-bar buttons
        // are passed through unchanged.
        closeButtonGuardTimer.Interval = 15_000;
        closeButtonGuardTimer.Tick += (_, _) =>
        {
            var armed = closeButtonGuard.Refresh();
            if (!armed && StarDeskHostSupervisor.IsRunning())
                starDeskLabel.Text = "StarDesk: jendela berjalan • tombol X belum teridentifikasi UIA";
            else if (armed)
                starDeskLabel.Text = "StarDesk: tombol X diarahkan ke minimize taskbar";
        };
        closeButtonGuardTimer.Start();

        // Cheap Win32-only guard: hide the non-activating Coin overlay promptly
        // when a fullscreen game takes the foreground. No UIA, OCR or DB work.
        fullscreenGuardTimer.Interval = 500;
        fullscreenGuardTimer.Tick += (_, _) => coinPanel.GuardFullscreen();
        fullscreenGuardTimer.Start();

        // Event-driven disconnect recovery runs only while a previously DB-authorized
        // session becomes UNKNOWN. It performs a targeted StarDesk probe; OCR remains
        // throttled by StarDeskScreenOcr and Copy & Share is never allowed here.
        disconnectRecoveryTimer.Interval = 2_000;
        disconnectRecoveryTimer.Tick += async (_, _) =>
        {
            if (previousSessionActive != true &&
                !Guid.TryParse(activeAuthorizedSessionId, out _) &&
                !monitorLostSent)
            {
                disconnectRecoveryTimer.Stop();
                return;
            }
            var awaitingIdleConfirmation = previousSessionActive == true &&
                remoteSessionActive && pendingIdleSamples > 0;
            if (!unknownSinceUtc.HasValue && !awaitingIdleConfirmation)
            {
                disconnectRecoveryTimer.Stop();
                return;
            }
            await ProbeStarDeskAsync(null, CancellationToken.None);
        };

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
        FormClosed += (_, _) =>
        {
            refreshTimer.Stop();
            monitorHeartbeatTimer.Stop();
            inviteRefreshTimer.Stop();
            standbyGuardTimer.Stop();
            panelRefreshTimer.Stop();
            standbyCountdownUiTimer.Stop();
            closeButtonGuardTimer.Stop();
            fullscreenGuardTimer.Stop();
            disconnectRecoveryTimer.Stop();
            starDeskEventDebounce?.Cancel();
            starDeskEventDebounce?.Dispose();
            starDeskWatcher?.Dispose();
            coinPanel.Close();
            closeButtonGuard.Dispose();
        };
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
        resetIdentityButton.Visible = string.Equals(displayedState, "REVOKED", StringComparison.Ordinal);
        resetIdentityButton.Enabled = resetIdentityButton.Visible;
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
        wolRelayLabel.Text = string.IsNullOrWhiteSpace(currentStatus.WolRelayId)
            ? "WoL Relay: belum dipasangkan • pilih lokasi dengan kode dari aplikasi relay."
            : "WoL Relay: " + currentStatus.WolRelayName + " • " +
              (string.IsNullOrWhiteSpace(currentStatus.WolRelayStatus) ? "status menunggu" : currentStatus.WolRelayStatus.ToUpperInvariant());
        wolRelayButton.Enabled = currentStatus.IsPaired;
        wolUnpairButton.Enabled = currentStatus.IsPaired && !string.IsNullOrWhiteSpace(currentStatus.WolRelayId);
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

    private async Task PairWolRelayAsync()
    {
        RefreshStatus();
        if (currentStatus?.IsPaired != true)
        {
            MessageBox.Show("Pairing WoL Relay hanya tersedia setelah Windows Agent dipasangkan dengan Owner.",
                "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }
        using var prompt = new Form
        {
            Text = "Pair WoL Relay", StartPosition = FormStartPosition.CenterParent,
            FormBorderStyle = FormBorderStyle.FixedDialog, MaximizeBox = false, MinimizeBox = false,
            ClientSize = new Size(370, 154), BackColor = BackColor, ForeColor = ForeColor
        };
        var label = new Label
        {
            Text = "Masukkan kode 8 karakter dari HP relay lokasi yang dipilih:",
            AutoSize = false, Location = new Point(14, 14), Size = new Size(342, 38), ForeColor = ForeColor
        };
        var input = new TextBox
        {
            Location = new Point(14, 58), Size = new Size(342, 28), MaxLength = 8,
            CharacterCasing = CharacterCasing.Upper, Font = new Font("Consolas", 14F, FontStyle.Bold)
        };
        var pair = new Button { Text = "Pair PC ke relay ini", DialogResult = DialogResult.OK, Location = new Point(14, 104), Size = new Size(200, 34) };
        var cancel = new Button { Text = "Batal", DialogResult = DialogResult.Cancel, Location = new Point(226, 104), Size = new Size(130, 34) };
        prompt.Controls.AddRange(new Control[] { label, input, pair, cancel });
        prompt.AcceptButton = pair;
        prompt.CancelButton = cancel;
        if (prompt.ShowDialog(this) != DialogResult.OK) return;
        var code = input.Text.Trim().ToUpperInvariant();
        if (!System.Text.RegularExpressions.Regex.IsMatch(code, "^[A-F0-9]{8}$"))
        {
            MessageBox.Show("Kode pairing relay harus 8 karakter heksadesimal.",
                "Kode tidak valid", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }
        wolRelayButton.Enabled = false;
        wolRelayButton.Text = "Memasangkan…";
        try
        {
            var result = await AgentCapturePipeClient.PairWolRelayAsync(code);
            var relayName = result.TryGetProperty("relay_name", out var nameValue) &&
                nameValue.ValueKind == System.Text.Json.JsonValueKind.String ? nameValue.GetString() ?? "Relay" : "Relay";
            RefreshStatus();
            MessageBox.Show("PC ini sekarang menggunakan relay: " + relayName +
                ".\n\nPerintah WoL untuk PC ini hanya akan diarahkan ke relay tersebut.",
                "WoL Relay terpasang", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
        catch (Exception ex)
        {
            MessageBox.Show("Pairing WoL Relay gagal: " + SafeReason(ex.Message),
                "Pairing gagal", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            wolRelayButton.Text = "Pair WoL Relay";
            RefreshStatus();
        }
    }

    private async Task UnpairWolRelayAsync()
    {
        RefreshStatus();
        if (currentStatus?.IsPaired != true || string.IsNullOrWhiteSpace(currentStatus.WolRelayId)) return;
        var confirm = MessageBox.Show(
            "Lepas binding WoL Relay dari PC ini?\n\nPC tidak akan menerima perintah Power On sampai dipasangkan lagi.",
            "Unpair WoL Relay", MessageBoxButtons.YesNo, MessageBoxIcon.Warning);
        if (confirm != DialogResult.Yes) return;
        wolUnpairButton.Enabled = false;
        try
        {
            await AgentCapturePipeClient.UnpairWolRelayAsync();
            RefreshStatus();
            MessageBox.Show("Binding WoL Relay PC ini telah dilepas.",
                "WoL Relay dilepas", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
        catch (Exception ex)
        {
            MessageBox.Show("Unpair WoL Relay gagal: " + SafeReason(ex.Message),
                "Unpair gagal", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally { RefreshStatus(); }
    }

    private async Task ResetRevokedIdentityAsync()
    {
        RefreshStatus();
        if (!string.Equals(currentStatus?.State, "REVOKED", StringComparison.Ordinal))
        {
            MessageBox.Show("Reset identitas hanya tersedia setelah Owner mencabut pairing Agent ini.",
                "Ani Games Ready Agent", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }

        var confirmed = MessageBox.Show(
            "Buat identitas dan token Agent baru untuk PC ini?\n\n" +
            "Identitas lama tetap REVOKED di server dan tidak dapat digunakan lagi. " +
            "Setelah kode baru muncul, masukkan pada menu Agent Revoke History & Fallback di Admin.\n\nLanjutkan?",
            "Reset identitas Agent yang dicabut",
            MessageBoxButtons.YesNo,
            MessageBoxIcon.Warning);
        if (confirmed != DialogResult.Yes) return;

        resetIdentityButton.Enabled = false;
        resetIdentityButton.Text = "Membuat identitas baru…";
        try
        {
            var result = await AgentCapturePipeClient.ResetRevokedIdentityAsync();
            var code = result.TryGetProperty("pairing_code", out var value) &&
                value.ValueKind == System.Text.Json.JsonValueKind.String
                ? value.GetString() ?? ""
                : "";
            RefreshStatus();
            codeLabel.Text = "KODE BARU: " + code;
            copyButton.Enabled = true;
            autoSyncLabel.Text = "Identitas baru siap • masukkan kode ini di Admin > Agent Revoke History & Fallback.";
            MessageBox.Show(
                "Identitas Agent baru berhasil dibuat.\n\nKode pairing: " + code +
                "\n\nMasukkan kode ini pada baris PC yang sama di Admin > Agent Revoke History & Fallback.",
                "Identitas baru siap", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
        catch (Exception ex)
        {
            MessageBox.Show(
                "Identitas baru belum berhasil dibuat.\n\nKode: " + SafeReason(ex.Message),
                "Reset identitas Agent gagal", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            resetIdentityButton.Text = "Buat identitas Agent baru (REVOKED)";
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

    private static long GetInteractiveSessionIdleMilliseconds()
    {
        try
        {
            var info = new LastInputInfo { cbSize = (uint)Marshal.SizeOf<LastInputInfo>() };
            if (!GetLastInputInfo(ref info))
                return -1;
            var idle = unchecked((uint)GetTickCount() - SyntheticInput.Filter(info.dwTime));
            return idle <= 7U * 24U * 60U * 60U * 1000U ? idle : -1;
        }
        catch
        {
            return -1;
        }
    }

    private (string State, long AgeMilliseconds) GetPowerSessionObservation()
    {
        if (!latestPowerSessionStateUtc.HasValue)
            return ("UNKNOWN", long.MaxValue);
        var age = DateTimeOffset.UtcNow - latestPowerSessionStateUtc.Value;
        if (age < TimeSpan.Zero || age > TimeSpan.FromSeconds(30))
            return ("UNKNOWN", long.MaxValue);
        return (latestPowerSessionState, (long)age.TotalMilliseconds);
    }

    private void SetPowerSessionObservation(string state)
    {
        latestPowerSessionState = state;
        latestPowerSessionStateUtc = DateTimeOffset.UtcNow;
    }

    private async Task SendMonitorHeartbeatAsync()
    {
        if (monitorHeartbeatBusy || AgentStorage.ReadStatus()?.IsPaired != true)
            return;

        monitorHeartbeatBusy = true;
        try
        {
            // GetLastInputInfo is read in the interactive Tray session (not LocalSystem).
            // The Service owns the authoritative timer and DB gate; this is only a
            // local activity timestamp, not a rental authorization signal.
            var idleMilliseconds = GetInteractiveSessionIdleMilliseconds();
            var sessionObservation = GetPowerSessionObservation();
            var monitor = await AgentCapturePipeClient.SendMonitorHeartbeatAsync(
                idleMilliseconds,
                sessionObservation.State,
                sessionObservation.AgeMilliseconds,
                FullscreenWindowDetector.IsForegroundWindowFullscreen());
            var pendingStop = monitor.PendingStop;
            if (pendingStop is not null)
                await ExecutePendingStopAsync(pendingStop);

            await ObserveServerNetworkAsync(monitor);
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

    private async Task ObserveServerNetworkAsync(AgentMonitorHeartbeatResult observation)
    {
        // ETW/process evidence accelerates a read-only probe only. It is never rental authorization.
        var authorizedSessionKnown =
            previousSessionActive == true ||
            monitorLostSent ||
            Guid.TryParse(activeAuthorizedSessionId, out _);
        if (!authorizedSessionKnown)
            return;

        var state = (observation.ServerNetworkState ?? "UNKNOWN").Trim().ToUpperInvariant();
        var lowTrafficConfirmed =
            observation.NetworkEtwAvailable &&
            state == "LOW" &&
            observation.ServerProcessRunning &&
            observation.LowNetworkDurationMilliseconds >= 30_000;
        var serverProcessMissing =
            state == "NO_PROCESS" &&
            !observation.ServerProcessRunning &&
            observation.ProcessMissingMilliseconds >= 15_000;

        if (!lowTrafficConfirmed && !serverProcessMissing)
            return;

        var now = DateTimeOffset.UtcNow;
        if (now < nextServerNetworkGuardProbeUtc)
            return;

        // Rate-limit the additional UI Automation probe to once every 20 seconds.
        nextServerNetworkGuardProbeUtc = now.AddSeconds(20);
        autoSyncLabel.Text = lowTrafficConfirmed
            ? "NETWORK STAR DESK RENDAH • memeriksa ulang UI sesi; Coin tetap dijaga sampai IDLE dan DB terkonfirmasi."
            : "STAR DESK SERVER TIDAK BERJALAN • memeriksa ulang sesi; proses saja tidak cukup untuk menghapus status.";

        // The existing probe owns repeated UIA/OCR IDLE, durable STOP, DB settlement and db_clean.
        // No direct ENDED event or local/database cleanup is permitted in this observer.
        await ProbeStarDeskAsync(null, CancellationToken.None);
    }

    private async Task ExecutePendingStopAsync(AgentStopCommand command)
    {
        if (command.CommandId == Guid.Empty)
            return;

        // Do not drop a DB STOP merely because a user STOP or app-exit event is
        // already in progress. Wait, then re-evaluate the durable command.
        await sessionTerminationGate.WaitAsync();
        pendingStopBusy = true;
        try
        {
            await ExecutePendingStopCoreAsync(command);
        }
        finally
        {
            pendingStopBusy = false;
            sessionTerminationGate.Release();
        }
    }

    private async Task ExecutePendingStopCoreAsync(AgentStopCommand command)
    {
        try
        {
            // A queued duplicate may have waited behind a successful STOP. Never let
            // an obsolete command disconnect a newly started renter's session.
            var latestContext = await AgentCapturePipeClient.ProbeSessionContextAsync();
            var contextFresh = latestContext.TryGetProperty("cache_fresh", out var freshValue) &&
                freshValue.ValueKind == System.Text.Json.JsonValueKind.True;
            if (!contextFresh)
            {
                autoSyncLabel.Text = "STOP menunggu • konteks database belum segar; tidak menyentuh sesi StarDesk agar perintah lama tidak mengenai penyewa baru.";
                return;
            }

            var pendingNow = AgentApiClient.ReadBoolean(latestContext, "stop_session_required");
            var commandNow = AgentApiClient.ReadString(latestContext, "stop_command_id");
            if (!pendingNow ||
                !string.Equals(commandNow, command.CommandId.ToString("D"), StringComparison.OrdinalIgnoreCase))
            {
                autoSyncLabel.Text = "STOP duplikat diabaikan • DB sudah memproses perintah ini atau memiliki perintah baru.";
                return;
            }

            bool processRunning = StarDeskHostSupervisor.IsRunning();
            bool disconnected = !processRunning;
            string stopDetail = disconnected ? "stardesk-process-not-running" : "not-attempted";

            if (disconnected)
            {
                // Confirm process exit twice before settling from process absence alone.
                await Task.Delay(650);
                disconnected = !StarDeskHostSupervisor.IsRunning();
                if (!disconnected)
                    stopDetail = "stardesk-process-reappeared";
            }

            if (!disconnected)
            {
                // One IDLE/UNKNOWN read is not enough to settle a rental.
                // Require two consecutive positive UI Automation IDLE readings.
                var before = await Task.Run(() =>
                    StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false));
                if (before.RemoteSessionStateKnown &&
                    !before.RemoteSessionActive &&
                    before.RemoteSessionStateSource == "uia")
                {
                    await Task.Delay(700);
                    var idleConfirmation = await Task.Run(() =>
                        StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false));
                    if (idleConfirmation.RemoteSessionStateKnown &&
                        !idleConfirmation.RemoteSessionActive &&
                        idleConfirmation.RemoteSessionStateSource == "uia")
                    {
                        disconnected = true;
                        stopDetail = "ui-automation-confirmed-idle-twice";
                    }
                }

                if (!disconnected)
                {
                    var invoked = await Task.Run(() =>
                        StarDeskUiCapture.TryDisconnectRemoteSession(out stopDetail));
                    if (invoked)
                    {
                        var consecutiveIdleSamples = 0;
                        for (var attempt = 0; attempt < 12; attempt++)
                        {
                            await Task.Delay(650);
                            if (!StarDeskHostSupervisor.IsRunning())
                            {
                                await Task.Delay(650);
                                if (!StarDeskHostSupervisor.IsRunning())
                                {
                                    disconnected = true;
                                    stopDetail = "stardesk-process-stopped";
                                    break;
                                }
                            }

                            var after = await Task.Run(() =>
                                StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false));
                            if (after.RemoteSessionStateKnown &&
                                !after.RemoteSessionActive &&
                                after.RemoteSessionStateSource == "uia")
                            {
                                consecutiveIdleSamples++;
                                if (consecutiveIdleSamples >= 2)
                                {
                                    disconnected = true;
                                    stopDetail = "ui-automation-confirmed-disconnected-twice";
                                    break;
                                }
                            }
                            else
                            {
                                consecutiveIdleSamples = 0;
                            }
                        }
                    }
                }
            }

            if (!disconnected)
            {
                autoSyncLabel.Text = "STOP PENDING • Disconnect belum terbukti dari dua pembacaan UIA atau proses StarDesk masih hidup. Meter DB tetap berjalan; perlu pemeriksaan Owner.";
                return;
            }

            var acknowledgement = await AgentCapturePipeClient.ConfirmStopAsync(command.CommandId);
            var confirmed = acknowledgement.TryGetProperty("confirmed", out var confirmedValue) &&
                confirmedValue.ValueKind == System.Text.Json.JsonValueKind.True;
            var dbClean = acknowledgement.TryGetProperty("db_clean", out var cleanValue) &&
                cleanValue.ValueKind == System.Text.Json.JsonValueKind.True;
            if (!confirmed || !dbClean)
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
            activeAuthorizedSessionId = "";
            idleSessionContextChecked = true;
            monitorLostSent = false;
            unknownSinceUtc = null;
            ResetIdleSessionConfirmation();
            lastSuccessfulSessionEventType = "ended";
            autoSyncLabel.Text = "STOP CONFIRMED • Disconnect terverifikasi dan settlement Coin dikonfirmasi database.";
            ClearLocalSessionPresentation(
                hidePanel: true,
                statusMessage: "Sesi selesai • rental dan saldo sesi telah dikonfirmasi bersih oleh database.");
            await RestoreStarDeskStartSessionAsync();
            pendingSyncAfterIdle = true;
            nextInviteRetryUtc = DateTimeOffset.MinValue;
            autoSyncLabel.Text = "STOP CONFIRMED • StarDesk bersih; auto-sync kredensial segera dijadwalkan.";
        }
        catch (Exception ex)
        {
            autoSyncLabel.Text = "STOP PENDING • konfirmasi tertunda: " + SafeReason(ex.Message);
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

            // Coalesce high-frequency StarDesk label/value changes. Real top-level
            // window destruction is never delayed by this throttle; the 5-second
            // watchdog remains the fallback if a non-critical event is coalesced.
            if (e?.MainWindowDestroyed != true)
            {
                var now = DateTimeOffset.UtcNow;
                if (now < nextEventDrivenProbeUtc)
                    return;
                nextEventDrivenProbeUtc = now.AddSeconds(3);
            }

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
                    // Confirm the process is still absent after a short grace period;
                    // transient process/window races must not settle a rental.
                    await Task.Delay(650, cancellationToken);
                    hostProcessStillRunning = StarDeskHostSupervisor.IsRunning();
                }

                if (!hostProcessStillRunning)
                {
                    // Only conclude that the session ended when the StarDesk process
                    // itself is still absent after the confirmation window.
                    if (previousSessionActive == true || monitorLostSent ||
                        Guid.TryParse(activeAuthorizedSessionId, out _))
                    {
                        await SendSessionEventOnceAsync("ended", cancellationToken);
                        previousSessionActive = false;
                        activeAuthorizedSessionId = "";
                        idleSessionContextChecked = true;
                        monitorLostSent = false;
                        ResetIdleSessionConfirmation();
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

                if (previousSessionActive == true || remoteSessionActive ||
                    Guid.TryParse(activeAuthorizedSessionId, out _))
                {
                    SetPowerSessionObservation("UNKNOWN");
                    unknownSinceUtc ??= DateTimeOffset.UtcNow;
                    if (!disconnectRecoveryTimer.Enabled)
                        disconnectRecoveryTimer.Start();
                }
                else
                {
                    SetPowerSessionObservation("UNKNOWN");
                }

                nextSessionProbeUtc = DateTimeOffset.UtcNow.AddSeconds(FullscreenWindowDetector.IsForegroundWindowFullscreen() ? 15 : 2);
                RefreshStatus();
                return;
            }

            // First inspect the existing StarDesk window without navigation or clipboard access.
            // If UIA cannot identify the screen, permit a read-only page-discovery attempt only
            // after the local Service cache proves a fresh DB context with host idle, no active
            // rental pointer and no durable STOP. This does not authorize Copy & Share by itself.
            var observed = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false), cancellationToken);

            var dbSessionWasActive = previousSessionActive == true ||
                remoteSessionActive || monitorLostSent ||
                Guid.TryParse(activeAuthorizedSessionId, out _);
            if (!observed.RemoteSessionStateKnown && dbSessionWasActive)
            {
                unknownSinceUtc ??= DateTimeOffset.UtcNow;
                SetPowerSessionObservation("UNKNOWN");
                if (!disconnectRecoveryTimer.Enabled)
                    disconnectRecoveryTimer.Start();

                // When a previously authorized renter disappears but StarDesk's UIA
                // text changes unexpectedly, collect a throttled read-only OCR snapshot.
                // This never touches clipboard or Copy & Share. OCR must still pass the
                // existing three-sample IDLE confirmation before ENDED/settlement.
                if (DateTimeOffset.UtcNow - unknownSinceUtc.Value >= TimeSpan.FromSeconds(5) &&
                    observed.WindowHandle != IntPtr.Zero)
                {
                    var recovered = await Task.Run(
                        () => StarDeskUiCapture.ReadPartial(
                            allowCopy: false,
                            allowOcr: true),
                        cancellationToken);
                    if (recovered.RemoteSessionStateKnown)
                        observed = recovered;
                }
            }
            else if (observed.RemoteSessionStateKnown)
            {
                unknownSinceUtc = null;
                disconnectRecoveryTimer.Stop();
                if (observed.RemoteSessionActive)
                    SetPowerSessionObservation("ACTIVE");
                else if (dbSessionWasActive)
                    SetPowerSessionObservation("UNKNOWN");
                // Clean IDLE: keep the previous value until this probe finishes.
            }

            if (!observed.RemoteSessionStateKnown &&
                !observed.ExternalControlPresent &&
                observed.WindowHandle != IntPtr.Zero &&
                await CanBootstrapStartSessionDiscoveryAsync(cancellationToken))
            {
                if (observed.WindowHiddenOrMinimized)
                {
                    var restoredForDiscovery = await Task.Run(
                        () => StarDeskUiCapture.RestoreWindowForStandby(observed.WindowHandle),
                        cancellationToken);
                    if (!restoredForDiscovery)
                    {
                        autoSyncLabel.Text = "StarDesk UI UNKNOWN • pemulihan halaman Start Session ditunda (fullscreen/jendela belum siap).";
                        RefreshStatus();
                        return;
                    }
                    await Task.Delay(250, cancellationToken);
                }

                var discovered = await Task.Run(
                    () => StarDeskUiCapture.ReadPartial(
                        allowCopy: false,
                        ensureRemoteSupportPage: true,
                        allowOcr: false,
                        allowNavigationWhenStateUnknown: true),
                    cancellationToken);

                // Page discovery is useful diagnostic evidence, but it never promotes
                // UNKNOWN to IDLE unless UIA itself returns a recognized safe state.
                if (discovered.StartSessionPageVerified || discovered.RemoteSessionStateKnown)
                    observed = discovered;
            }

            if (observed.WindowHandle == IntPtr.Zero)
            {
                // A missing HWND is not proof of IDLE. Keep the previous session state
                // conservative; if a session was active, the monitor-loss safety window
                // will stop billing instead of inventing an idle transition.
                if (!observed.RemoteSessionStateKnown)
                {
                    // UNKNOWN is never sent as IDLE; the Service therefore cannot
                    // start the Agent-owned power counter while a renter may remain active.
                    unknownSinceUtc ??= DateTimeOffset.UtcNow;
                    SetPowerSessionObservation("UNKNOWN");
                    if (dbSessionWasActive && !disconnectRecoveryTimer.Enabled)
                        disconnectRecoveryTimer.Start();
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

            // If Tray restarted while the renter was connected, recover the
            // server-confirmed active session from the Service's recent pulse cache.
            // This is a local named-pipe read, not another Cloudflare/DB request.
            if (observed.RemoteSessionStateKnown &&
                !observed.RemoteSessionActive &&
                previousSessionActive != true &&
                !remoteSessionActive &&
                string.IsNullOrWhiteSpace(activeAuthorizedSessionId) &&
                !idleSessionContextChecked)
            {
                var contextReady = await EnsureIdleSessionContextAsync(cancellationToken);
                if (!contextReady)
                    return;
            }

            if (observed.RemoteSessionStateKnown)
            {
                unknownSinceUtc = null;
                if (observed.RemoteSessionActive)
                {
                    ResetIdleSessionConfirmation();
                    remoteSessionStateKnown = true;
                    remoteSessionActive = true;
                }
                else
                {
                    var hasActiveDatabaseSession =
                        previousSessionActive == true ||
                        remoteSessionActive ||
                        monitorLostSent ||
                        Guid.TryParse(activeAuthorizedSessionId, out _);
                    if (hasActiveDatabaseSession && !IsIdleSessionConfirmed(observed))
                    {
                        // Hold the prior ACTIVE state until repeated explicit IDLE
                        // evidence is available; do not allow sync or settlement early.
                        SetPowerSessionObservation("ACTIVE");
                        if (!disconnectRecoveryTimer.Enabled)
                            disconnectRecoveryTimer.Start();
                        remoteSessionStateKnown = true;
                        remoteSessionActive = true;
                        autoSyncLabel.Text = "DISCONNECT TERDETEKSI • menunggu konfirmasi IDLE kedua sebelum menghentikan Coin.";
                        RefreshStatus();
                        return;
                    }

                    remoteSessionStateKnown = true;
                    remoteSessionActive = false;
                }
                RefreshStatus();
            }

            if (!observed.RemoteSessionStateKnown)
            {
                unknownSinceUtc ??= DateTimeOffset.UtcNow;

                // A row-level Disconnect control is enough to ask the DB whether
                // the external controller owns a valid, connected Coin session.
                if (observed.ExternalControlPresent &&
                    DateTimeOffset.UtcNow >= nextSessionGuardProbeUtc)
                {
                    nextSessionGuardProbeUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                    var guardResult = await TryProbeSessionGuardAsync(cancellationToken);
                    if (!guardResult.HasValue)
                        return;
                    var guard = guardResult.Value;
                    var stopRequired = guard.TryGetProperty("stop_session_required", out var stopValue) &&
                        stopValue.ValueKind == System.Text.Json.JsonValueKind.True;
                    if (stopRequired)
                    {
                        var stopId = guard.TryGetProperty("stop_command_id", out var stopIdValue) &&
                            stopIdValue.ValueKind == System.Text.Json.JsonValueKind.String
                            ? stopIdValue.GetString() : null;
                        var sessionId = guard.TryGetProperty("session_id", out var sessionValue) &&
                            sessionValue.ValueKind == System.Text.Json.JsonValueKind.String
                            ? sessionValue.GetString() : null;
                        var reason = guard.TryGetProperty("reason", out var reasonValue) &&
                            reasonValue.ValueKind == System.Text.Json.JsonValueKind.String
                            ? reasonValue.GetString() ?? "unauthorized_external_session"
                            : "unauthorized_external_session";
                        if (Guid.TryParse(stopId, out var commandId))
                        {
                            await ExecutePendingStopAsync(new AgentStopCommand(commandId, sessionId, reason));
                            return;
                        }
                    }

                    var authorized = guard.TryGetProperty("authorized", out var authorizedValue) &&
                        authorizedValue.ValueKind == System.Text.Json.JsonValueKind.True;
                    if (authorized)
                    {
                        var sessionIdText = AgentApiClient.ReadString(guard, "session_id") ??
                            AgentApiClient.ReadString(guard, "active_coin_session_id");
                        if (!Guid.TryParse(sessionIdText, out var verifiedSessionId))
                        {
                            autoSyncLabel.Text = "GUARD DB • sesi terdeteksi tetapi ID sesi belum valid; tidak mengubah status billing.";
                            return;
                        }

                        activeAuthorizedSessionId = verifiedSessionId.ToString("D");
                        previousSessionActive = true;
                        idleSessionContextChecked = true;
                        remoteSessionActive = true;
                        lastSuccessfulSessionEventType = "connected";
                        SetPowerSessionObservation("ACTIVE");
                        unknownSinceUtc = null;
                        disconnectRecoveryTimer.Stop();
                        ResetIdleSessionConfirmation();
                        await ApplyVerifiedSessionUiAsync(
                            activeAuthorizedSessionId, observed.WindowHandle, cancellationToken);
                        autoSyncLabel.Text = "STAR DESK UI UNKNOWN • DB mengonfirmasi sesi Coin; Agent tetap memantau tanpa menebak status.";
                        return;
                    }

                    autoSyncLabel.Text = "STAR DESK UI UNKNOWN • sesi eksternal belum mendapat otorisasi DB; guard meminta verifikasi.";
                    return;
                }

                SetPowerSessionObservation("UNKNOWN");
                autoSyncLabel.Text = observed.ExternalControlPresent
                    ? "STAR DESK UNKNOWN • tombol Disconnect terlihat; menunggu pemeriksaan otorisasi DB."
                    : previousSessionActive == true
                        ? "STAR DESK UNKNOWN • meter Coin DB tetap berjalan; Agent sedang memeriksa ulang status disconnect."
                        : "STAR DESK UNKNOWN • status UIA belum terbaca; menunggu event/probe berikutnya.";
                return;
            }

            if (observed.RemoteSessionActive)
            {
                unknownSinceUtc = null;
                disconnectRecoveryTimer.Stop();
                SetPowerSessionObservation("ACTIVE");
                starDeskWindowWasOpen = true;
                pendingSyncAfterIdle = false;

                // A hidden-to-notification-area StarDesk window is restored to the
                // existing instance while the DB session remains ACTIVE. A normal
                // taskbar-minimized window is respected and is not forced to restore.
                if (observed.WindowHiddenOrMinimized &&
                    !observed.WindowMinimized &&
                    observed.WindowHandle != IntPtr.Zero)
                {
                    var restored = await Task.Run(
                        () => StarDeskUiCapture.RestoreWindowForStandby(observed.WindowHandle),
                        cancellationToken);
                    autoSyncLabel.Text = restored
                        ? "StarDesk dipulihkan dari notification area; sesi Coin tetap aktif."
                        : "StarDesk masih tersembunyi; sesi Coin tetap aktif dan status tidak diubah.";
                    if (!restored)
                    {
                        nextSessionProbeUtc = DateTimeOffset.UtcNow.AddSeconds(
                            FullscreenWindowDetector.IsForegroundWindowFullscreen() ? 15 : 2);
                        return;
                    }
                }

                var enteredActive = previousSessionActive != true || monitorLostSent;
                if (enteredActive)
                {
                    if (DateTimeOffset.UtcNow < nextSessionGuardProbeUtc)
                    {
                        autoSyncLabel.Text = "GUARD AKTIF • menunggu pemeriksaan otorisasi DB berikutnya.";
                        return;
                    }

                    nextSessionGuardProbeUtc = DateTimeOffset.UtcNow.AddSeconds(15);
                    var guardResult = await TryProbeSessionGuardAsync(cancellationToken);
                    if (!guardResult.HasValue)
                        return;
                    var guard = guardResult.Value;
                    var stopRequired = guard.TryGetProperty("stop_session_required", out var stopValue) &&
                        stopValue.ValueKind == System.Text.Json.JsonValueKind.True;
                    if (stopRequired)
                    {
                        var stopId = guard.TryGetProperty("stop_command_id", out var stopIdValue) &&
                            stopIdValue.ValueKind == System.Text.Json.JsonValueKind.String
                            ? stopIdValue.GetString() : null;
                        var sessionId = guard.TryGetProperty("session_id", out var sessionValue) &&
                            sessionValue.ValueKind == System.Text.Json.JsonValueKind.String
                            ? sessionValue.GetString() : null;
                        var reason = guard.TryGetProperty("reason", out var reasonValue) &&
                            reasonValue.ValueKind == System.Text.Json.JsonValueKind.String
                            ? reasonValue.GetString() ?? "unauthorized_external_session"
                            : "unauthorized_external_session";
                        if (Guid.TryParse(stopId, out var commandId))
                        {
                            await ExecutePendingStopAsync(new AgentStopCommand(commandId, sessionId, reason));
                            return;
                        }
                    }

                    var authorized = guard.TryGetProperty("authorized", out var authorizedValue) &&
                        authorizedValue.ValueKind == System.Text.Json.JsonValueKind.True;
                    if (!authorized)
                    {
                        if (observed.PageKind == StarDeskPageKind.RemoteAccessWrongPage &&
                            !observed.ExternalControlPresent &&
                            observed.WindowHandle != IntPtr.Zero &&
                            await CanBootstrapStartSessionDiscoveryAsync(cancellationToken))
                        {
                            if (observed.WindowHiddenOrMinimized)
                            {
                                await Task.Run(
                                    () => StarDeskUiCapture.RestoreWindowForStandby(observed.WindowHandle),
                                    cancellationToken);
                                await Task.Delay(250, cancellationToken);
                            }

                            var recoveredPage = await Task.Run(
                                () => StarDeskUiCapture.ReadPartial(
                                    allowCopy: false,
                                    ensureRemoteSupportPage: true,
                                    allowOcr: false,
                                    allowNavigationWhenStateUnknown: true),
                                cancellationToken);
                            if (recoveredPage.StartSessionPageVerified)
                            {
                                remoteSessionStateKnown = true;
                                remoteSessionActive = false;
                                autoSyncLabel.Text = "StarDesk dipulihkan dari Remote Access ke Remote Support > Start Session (DB idle terkonfirmasi).";
                                RefreshStatus();
                                return;
                            }
                        }

                        autoSyncLabel.Text = "GUARD AKTIF • StarDesk mendeteksi sesi, tetapi DB belum mengizinkan akses.";
                        return;
                    }

                    var sessionIdText = AgentApiClient.ReadString(guard, "session_id") ??
                        AgentApiClient.ReadString(guard, "active_coin_session_id");
                    if (!Guid.TryParse(sessionIdText, out var verifiedSessionId))
                    {
                        autoSyncLabel.Text = "GUARD DB • sesi terotorisasi tetapi ID sesi tidak valid; billing tidak disentuh.";
                        return;
                    }

                    activeAuthorizedSessionId = verifiedSessionId.ToString("D");
                    previousSessionActive = true;
                    idleSessionContextChecked = true;
                    monitorLostSent = false;
                    lastSuccessfulSessionEventType = "connected";
                    nextSessionEventRetryUtc = DateTimeOffset.MinValue;
                    ResetIdleSessionConfirmation();

                    // Preserve the approved one-time minimize after exact DB
                    // authorization; the separate topmost Coin panel remains visible.
                    await ApplyVerifiedSessionUiAsync(
                        activeAuthorizedSessionId, observed.WindowHandle, cancellationToken);
                    autoSyncLabel.Text = "SESI REMOTE TERVERIFIKASI • StarDesk tetap tampil; Coin panel siap digunakan penyewa.";
                }
                else
                {
                    // Keep the same StarDesk window state chosen by the user. The local
                    // panel is refreshed independently from the DB pulse cache.
                    coinPanel.ShowForSession();
                    autoSyncLabel.Text = "SESI REMOTE AKTIF • pemantauan lokal berjalan; tidak ada force-minimize berulang selama sesi yang sama.";
                }
                return;
            }

            // StarDesk now reports a validated IDLE state. The state above has
            // already passed the required repeated evidence if a DB session was active.
            unknownSinceUtc = null;
            var sessionJustEnded = previousSessionActive == true ||
                Guid.TryParse(activeAuthorizedSessionId, out _);
            var unknownReconciliation = monitorLostSent;
            var appJustOpened = !starDeskWindowWasOpen;

            if (sessionJustEnded || unknownReconciliation)
            {
                await SendSessionEventOnceAsync("ended", cancellationToken);
                previousSessionActive = false;
                activeAuthorizedSessionId = "";
                idleSessionContextChecked = true;
                monitorLostSent = false;
                ResetIdleSessionConfirmation();
            }

            // The host window is mandatory in standby. Restore it whenever the local
            // guard finds it minimized/hidden, and also on startup/session-end transitions.
            var restoreAfterIdle = sessionJustEnded || unknownReconciliation ||
                appJustOpened || (observed.WindowHiddenOrMinimized && !observed.WindowMinimized);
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
                    nextSessionProbeUtc = DateTimeOffset.UtcNow.AddSeconds(
                        FullscreenWindowDetector.IsForegroundWindowFullscreen() ? 15 : 1);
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

            if (!supportPage.RemoteSessionStateKnown ||
                supportPage.RemoteSessionActive ||
                !supportPage.StartSessionPageVerified)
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

                autoSyncLabel.Text = supportPage.RemoteSessionStateKnown &&
                    !supportPage.RemoteSessionActive
                    ? "StarDesk IDLE • Remote Support tampil tetapi submenu Start Session belum terverifikasi UIA."
                    : "StarDesk tampil, tetapi status sesi Remote Support belum terverifikasi • penjagaan lokal tetap aktif.";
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
                    nextSessionProbeUtc = DateTimeOffset.UtcNow.AddSeconds(
                        FullscreenWindowDetector.IsForegroundWindowFullscreen() ? 15 : 1);
                    return;
                }
            }

            remoteSessionStateKnown = true;
            remoteSessionActive = false;
            starDeskWindowWasOpen = true;
            if (sessionJustEnded || unknownReconciliation || appJustOpened)
                pendingSyncAfterIdle = true;

            if (idleSessionContextChecked && previousSessionActive != true &&
                !monitorLostSent && string.IsNullOrWhiteSpace(activeAuthorizedSessionId))
            {
                SetPowerSessionObservation("IDLE");
                unknownSinceUtc = null;
                disconnectRecoveryTimer.Stop();
            }
            else
            {
                SetPowerSessionObservation("UNKNOWN");
            }

            autoSyncLabel.Text = "STANDBY • StarDesk dijaga tetap terbuka pada Remote Support. Auto-sync kredensial setiap 3 menit; startup/sesi bersih memicu sync segera.";
            RefreshStatus();
        }
        finally
        {
            probeGate.Release();
        }
    }

    private async Task SendSessionEventOnceAsync(string eventType, CancellationToken cancellationToken)
    {
        await sessionTerminationGate.WaitAsync(cancellationToken);
        try
        {
            await SendSessionEventOnceCoreAsync(eventType, cancellationToken);
        }
        finally
        {
            sessionTerminationGate.Release();
        }
    }

    private async Task SendSessionEventOnceCoreAsync(string eventType, CancellationToken cancellationToken)
    {
        await sessionEventGate.WaitAsync(cancellationToken);
        try
        {
            var normalized = (eventType ?? "").Trim().ToLowerInvariant();
            if (lastSuccessfulSessionEventType == normalized)
            {
                // An already-confirmed END is idempotent. Finish any remaining local
                // presentation cleanup only when local state also proves there is no
                // new/active renter; never clear a newly-started session on a duplicate.
                if (normalized == "ended" &&
                    previousSessionActive != true &&
                    !remoteSessionActive &&
                    !monitorLostSent &&
                    !Guid.TryParse(activeAuthorizedSessionId, out _) &&
                    string.Equals(latestPowerSessionState, "IDLE", StringComparison.OrdinalIgnoreCase))
                {
                    ClearLocalSessionPresentation(
                        hidePanel: true,
                        statusMessage: "Sesi selesai • konfirmasi END sebelumnya sudah tersimpan di database.");
                }
                return;
            }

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
                var eventResult = await AgentCapturePipeClient.SendSessionEventResultAsync(normalized, cancellationToken);
                if (normalized == "ended")
                {
                    var dbClean = eventResult.TryGetProperty("db_clean", out var cleanValue) &&
                        cleanValue.ValueKind == System.Text.Json.JsonValueKind.True;
                    if (!dbClean)
                    {
                        var reason = eventResult.TryGetProperty("reason", out var reasonValue) &&
                            reasonValue.ValueKind == System.Text.Json.JsonValueKind.String
                            ? reasonValue.GetString() ?? "DB_SESSION_NOT_CONFIRMED"
                            : "DB_SESSION_NOT_CONFIRMED";
                        throw new InvalidOperationException("SESSION_END_NOT_CONFIRMED_" + SafeReason(reason));
                    }
                    // DB has positively confirmed END + settlement. All callers now
                    // converge on one idempotent local cleanup before a new session.
                    ClearLocalSessionPresentation(
                        hidePanel: true,
                        statusMessage: "Sesi selesai • END dan settlement telah dikonfirmasi database.");
                    pendingSyncAfterIdle = true;
                    nextInviteRetryUtc = DateTimeOffset.MinValue;
                }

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

    private static string LastAutoMinimizedSessionPath =>
        Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "AniGamesReady", "StarDeskAgent", "last-auto-minimized-session.txt");

    private static string LoadLastAutoMinimizedSessionId()
    {
        try
        {
            var path = LastAutoMinimizedSessionPath;
            return Guid.TryParse(File.ReadAllText(path).Trim(), out var sessionId)
                ? sessionId.ToString("D")
                : "";
        }
        catch
        {
            return "";
        }
    }

    private static void SaveLastAutoMinimizedSessionId(string sessionId)
    {
        try
        {
            var path = LastAutoMinimizedSessionPath;
            var directory = Path.GetDirectoryName(path);
            if (string.IsNullOrWhiteSpace(directory))
                return;
            Directory.CreateDirectory(directory);
            var temporary = path + ".tmp";
            File.WriteAllText(temporary, sessionId);
            File.Move(temporary, path, true);
        }
        catch
        {
            // In-memory de-duplication still protects this Agent run.
        }
    }

    private void RefreshStandbyCountdownOverlay()
    {
        if (IsDisposed || Disposing)
            return;

        var snapshot = AgentStorage.ReadStatus();
        var updatedUtc = snapshot?.AutoSleepCountdownUpdatedUtc;
        var age = updatedUtc.HasValue ? DateTimeOffset.UtcNow - updatedUtc.Value : TimeSpan.MaxValue;
        var fresh = age >= TimeSpan.Zero && age <= TimeSpan.FromSeconds(4);

        if (snapshot?.IsPaired == true &&
            fresh &&
            snapshot.AutoSleepCountdownActive &&
            snapshot.AutoSleepCountdownSecondsRemaining >= 0)
        {
            // Session mode wins over standby mode. A new renter must never see
            // the neutral standby countdown replace the active STOP/Coin panel.
            coinPanel.ShowStandbyCountdown(snapshot.AutoSleepCountdownSecondsRemaining);
            return;
        }

        coinPanel.HideStandbyCountdown();
    }

    private async Task RefreshFloatingPanelAsync()
    {
        if (panelRefreshBusy || panelStopBusy || coinPanel.IsShutdownCountdownActive ||
            IsDisposed || AgentStorage.ReadStatus()?.IsPaired != true)
            return;

        panelRefreshBusy = true;
        try
        {
            var context = await AgentCapturePipeClient.ProbeSessionContextAsync();
            var cacheFresh = context.TryGetProperty("cache_fresh", out var freshValue) &&
                freshValue.ValueKind == System.Text.Json.JsonValueKind.True;
            var activeText = AgentApiClient.ReadString(context, "active_coin_session_id");
            var stopRequired = AgentApiClient.ReadBoolean(context, "stop_session_required");
            var pendingSessionText = AgentApiClient.ReadString(context, "session_id");
            var hostState = AgentApiClient.ReadString(context, "host_state") ?? "unknown";
            var sessionIdText = Guid.TryParse(activeText, out _) ? activeText :
                (stopRequired && Guid.TryParse(pendingSessionText, out _) ? pendingSessionText : null);

            if (!cacheFresh)
            {
                if (coinPanel.IsSessionDisplayRequested)
                {
                    coinPanel.UpdateSession(panelCoinBalance, panelCoinBalanceUpdatedUtc,
                        "KONEKSI TERTUNDA • menunggu status DB terbaru; panel STOP tetap dipertahankan", null);
                    coinPanel.ShowForSession();
                }
                return;
            }

            if (string.IsNullOrWhiteSpace(sessionIdText))
            {
                var dbClean = IsCleanDatabaseSessionContext(context);
                var localIdleConfirmed =
                    remoteSessionStateKnown &&
                    !remoteSessionActive &&
                    previousSessionActive != true &&
                    !monitorLostSent &&
                    !Guid.TryParse(activeAuthorizedSessionId, out _) &&
                    string.Equals(latestPowerSessionState, "IDLE", StringComparison.OrdinalIgnoreCase);

                // A missing DB pointer alone is not permission to hide the renter's panel.
                // Keep STOP visible until the DB is clean AND the local StarDesk monitor
                // has separately confirmed IDLE. This removes the flicker during STOP/END
                // reconciliation and protects the next renter from stale panel teardown.
                if (dbClean && localIdleConfirmed)
                {
                    if (coinPanel.IsSessionDisplayRequested ||
                        !string.IsNullOrWhiteSpace(panelSessionId))
                    {
                        panelSessionId = "";
                        panelCoinBalance = null;
                        panelCoinBalanceUpdatedUtc = null;
                        coinPanel.HideForSession("Sesi selesai • DB bersih dan StarDesk IDLE terkonfirmasi.");
                    }
                }
                else if (coinPanel.IsSessionDisplayRequested)
                {
                    if (stopRequired)
                        TryScheduleStaleStopRetry(context, sessionIdText);
                    var panelMessage = stopRequired
                        ? "STOP MENUNGGU • status belum bersih; tombol STOP tetap tersedia"
                        : dbClean
                            ? "DB bersih • menunggu konfirmasi IDLE StarDesk sebelum panel ditutup"
                            : "STATUS HOST BELUM PASTI • panel STOP dipertahankan";
                    coinPanel.UpdateSession(panelCoinBalance, panelCoinBalanceUpdatedUtc, panelMessage, null);
                    coinPanel.ShowForSession();
                }
                return;
            }

            if (!string.Equals(panelSessionId, sessionIdText, StringComparison.OrdinalIgnoreCase))
            {
                // Never carry the previous renter's cached amount or label into a new session.
                panelSessionId = sessionIdText;
                panelCoinBalance = null;
                panelCoinBalanceUpdatedUtc = null;
                coinPanel.ClearSessionData("Sesi rental baru terdeteksi • memuat data Coin terbaru.");
            }

            var meterSessionId = AgentApiClient.ReadString(context, "coin_meter_session_id");
            if (string.Equals(meterSessionId, panelSessionId, StringComparison.OrdinalIgnoreCase) &&
                context.TryGetProperty("coin_balance", out var balanceValue) &&
                balanceValue.ValueKind == System.Text.Json.JsonValueKind.Number &&
                balanceValue.TryGetDecimal(out var balance))
            {
                panelCoinBalance = Math.Max(0m, balance);
                var asOfText = AgentApiClient.ReadString(context, "coin_balance_updated_utc");
                if (DateTimeOffset.TryParse(asOfText, out var parsedAsOf))
                    panelCoinBalanceUpdatedUtc = parsedAsOf;
            }

            if (Guid.TryParse(activeText, out var activeId))
            {
                activeAuthorizedSessionId = activeId.ToString("D");
                previousSessionActive = true;
                remoteSessionActive = true;
                remoteSessionStateKnown = string.Equals(hostState, "active", StringComparison.OrdinalIgnoreCase);
            }

            if (stopRequired)
                TryScheduleStaleStopRetry(context, sessionIdText);

            var panelStatus = stopRequired
                ? "STOP MENUNGGU • tekan STOP untuk mencoba Disconnect lagi"
                : string.Equals(hostState, "active", StringComparison.OrdinalIgnoreCase)
                    ? "SESI AKTIF • tekan STOP SESI sebelum keluar"
                    : "SESI TERDAFTAR • status host belum pasti";

            coinPanel.UpdateSession(panelCoinBalance, panelCoinBalanceUpdatedUtc, panelStatus, null);
            coinPanel.ShowForSession();
        }
        catch (Exception ex)
        {
            if (coinPanel.Visible)
                coinPanel.UpdateSession(panelCoinBalance, panelCoinBalanceUpdatedUtc,
                    "KONEKSI TERTUNDA • " + SafeReason(ex.Message), null);
        }
        finally
        {
            panelRefreshBusy = false;
        }
    }

    private async Task<bool> StopSessionFromPanelAsync(bool scheduleShutdown)
    {
        await sessionTerminationGate.WaitAsync();
        panelStopBusy = true;
        coinPanel.SetBusy(true, scheduleShutdown
            ? "Memastikan semua sesi rental berhenti sebelum Shutdown..."
            : "Memastikan Disconnect dan logout rental di database...");
        try
        {
            var context = await AgentCapturePipeClient.ProbeSessionContextAsync();
            var cacheFresh = context.TryGetProperty("cache_fresh", out var freshValue) &&
                freshValue.ValueKind == System.Text.Json.JsonValueKind.True;
            if (!cacheFresh)
            {
                coinPanel.SetBusy(false, "Status DB belum terbaru. STOP/Shutdown ditahan agar sesi tidak tertinggal.");
                return false;
            }

            var pendingStop = AgentApiClient.ReadBoolean(context, "stop_session_required");
            var activeSessionText = AgentApiClient.ReadString(context, "active_coin_session_id");
            var pendingSessionText = AgentApiClient.ReadString(context, "session_id");

            var alreadyCleanByOtherTrigger =
                !pendingStop &&
                !Guid.TryParse(activeSessionText, out _) &&
                IsCleanDatabaseSessionContext(context);

            if (alreadyCleanByOtherTrigger)
            {
                // App-exit or Coin STOP may have won the race while this manual
                // request waited on the shared gate. A fresh clean DB context is
                // a successful idempotent STOP, not a missing-session error.
                autoSyncLabel.Text = "STOP idempoten • pemicu lain sudah mengakhiri sesi dan DB terkonfirmasi bersih.";
            }
            else if (pendingStop)
            {
                var commandText = AgentApiClient.ReadString(context, "stop_command_id");
                var reason = AgentApiClient.ReadString(context, "stop_reason") ?? "database_stop";
                if (!Guid.TryParse(commandText, out var commandId))
                {
                    coinPanel.SetBusy(false, "STOP DB terdeteksi tetapi ID perintah belum valid. Hubungi operator.");
                    return false;
                }

                await ExecutePendingStopCoreAsync(new AgentStopCommand(
                    commandId, pendingSessionText ?? activeSessionText, reason));
                var postStopContext = await AgentCapturePipeClient.ProbeSessionContextAsync();
                if (!IsCleanDatabaseSessionContext(postStopContext))
                {
                    coinPanel.SetBusy(false, "STOP belum dikonfirmasi bersih: DB masih mencatat sesi/pending STOP atau host belum IDLE.");
                    return false;
                }
            }
            else
            {
                if (!Guid.TryParse(activeSessionText, out var sessionId))
                {
                    coinPanel.SetBusy(false, "Tidak ada sesi Coin aktif yang terverifikasi. Tidak ada akun yang dihapus.");
                    return false;
                }

                activeAuthorizedSessionId = sessionId.ToString("D");
                previousSessionActive = true;

                var disconnected = await TryDisconnectStarDeskHostAsync();
                if (!disconnected)
                {
                    coinPanel.SetBusy(false,
                        "Disconnect belum terbukti. STOP dan Shutdown ditahan; counter DB tetap dijaga.");
                    return false;
                }

                // DB compatibility RPC resolves the actual CONNECTED rental row by Agent+PC.
                // The Service only returns db_clean when that exact row is ended + termination confirmed
                // and no other active rental/pending STOP remains for this host.
                var endResult = await AgentCapturePipeClient.SendSessionEventResultAsync("ended");
                var dbClean = endResult.TryGetProperty("db_clean", out var cleanValue) &&
                    cleanValue.ValueKind == System.Text.Json.JsonValueKind.True;
                if (!dbClean)
                {
                    var reason = AgentApiClient.ReadString(endResult, "reason") ?? "DB_SESSION_NOT_CONFIRMED";
                    coinPanel.SetBusy(false,
                        "StarDesk sudah terputus, tetapi seluruh rental belum dikonfirmasi selesai (" +
                        SafeReason(reason) + "). Jangan matikan PC dulu.");
                    return false;
                }

                // Re-read the context after the ENDED event. A successful response is
                // not enough unless the current Agent/PC has no connected rental row.
                var postEndContext = await AgentCapturePipeClient.ProbeSessionContextAsync();
                if (!IsCleanDatabaseSessionContext(postEndContext))
                {
                    coinPanel.SetBusy(false,
                        "DB belum benar-benar bersih. STOP/Shutdown ditahan agar tidak meninggalkan sesi rental.");
                    return false;
                }
            }

            // This successful path is the winner for this session; queued app-exit
            // or timer triggers will observe it rather than trying to settle twice.
            lastSuccessfulSessionEventType = "ended";
            nextSessionEventRetryUtc = DateTimeOffset.MinValue;
            ClearLocalSessionPresentation(
                hidePanel: !scheduleShutdown,
                statusMessage: scheduleShutdown
                    ? "Rental selesai • menyiapkan Shutdown."
                    : "Sesi selesai • siap menerima penyewa berikutnya.");

            await RestoreStarDeskStartSessionAsync();
            pendingSyncAfterIdle = true;
            nextInviteRetryUtc = DateTimeOffset.MinValue;

            if (scheduleShutdown)
            {
                if (!ScheduleWindowsShutdown())
                {
                    coinPanel.SetBusy(false, "Sesi DB sudah bersih, tetapi Windows menolak perintah Shutdown.");
                    return false;
                }

                // Display only the neutral shutdown countdown; old Coin/user data is gone.
                coinPanel.ShowForSession();
                coinPanel.BeginShutdownCountdown(10);
                return true;
            }

            return true;
        }
        catch (Exception ex)
        {
            coinPanel.SetBusy(false, "STOP belum selesai • " + SafeReason(ex.Message));
            autoSyncLabel.Text = "STOP pengguna tertunda • " + SafeReason(ex.Message);
            return false;
        }
        finally
        {
            panelStopBusy = false;
            sessionTerminationGate.Release();
            if (!shutdownScheduled && coinPanel.Visible)
                _ = RefreshFloatingPanelAsync();
        }
    }

    private static bool IsCleanDatabaseSessionContext(System.Text.Json.JsonElement context)
    {
        var cacheFresh = context.TryGetProperty("cache_fresh", out var freshValue) &&
            freshValue.ValueKind == System.Text.Json.JsonValueKind.True;
        return cacheFresh &&
            string.IsNullOrWhiteSpace(AgentApiClient.ReadString(context, "active_coin_session_id")) &&
            !AgentApiClient.ReadBoolean(context, "stop_session_required") &&
            string.Equals(AgentApiClient.ReadString(context, "host_state"), "idle",
                StringComparison.OrdinalIgnoreCase);
    }

    private void TryScheduleStaleStopRetry(System.Text.Json.JsonElement context, string? sessionIdText)
    {
        if (pendingStopBusy || panelStopBusy || shutdownScheduled)
            return;

        var now = DateTimeOffset.UtcNow;
        if (now - lastStaleStopRetryUtc < TimeSpan.FromSeconds(8))
            return;

        var commandText = AgentApiClient.ReadString(context, "stop_command_id");
        if (!Guid.TryParse(commandText, out var commandId))
            return;

        var reason = AgentApiClient.ReadString(context, "stop_reason") ?? "database_stop";
        lastStaleStopRetryUtc = now;
        _ = ExecutePendingStopAsync(new AgentStopCommand(commandId, sessionIdText, reason));
    }

    private void ClearLocalSessionPresentation(bool hidePanel, string statusMessage)
    {
        // Clear every local pointer before the next DB refresh can show another renter.
        previousSessionActive = false;
        activeAuthorizedSessionId = "";
        remoteSessionActive = false;
        remoteSessionStateKnown = true;
        lastSuccessfulSessionEventType = "ended";
        idleSessionContextChecked = true;
        monitorLostSent = false;
        unknownSinceUtc = null;
        ResetIdleSessionConfirmation();

        panelSessionId = "";
        panelCoinBalance = null;
        panelCoinBalanceUpdatedUtc = null;
        coinPanel.ClearSessionData(statusMessage);
        SetPowerSessionObservation("IDLE");
        unknownSinceUtc = null;
        disconnectRecoveryTimer.Stop();
        if (hidePanel)
            coinPanel.HideForSession(statusMessage);
        RefreshStatus();
    }

    private async Task<bool> TryDisconnectStarDeskHostAsync()
    {
        bool IsUiaIdle(StarDeskCaptureSnapshot snapshot) =>
            snapshot.RemoteSessionStateKnown &&
            !snapshot.RemoteSessionActive &&
            string.Equals(snapshot.RemoteSessionStateSource, "uia", StringComparison.OrdinalIgnoreCase);

        var processRunning = StarDeskHostSupervisor.IsRunning();
        if (!processRunning)
        {
            await Task.Delay(700);
            return !StarDeskHostSupervisor.IsRunning();
        }

        // Restore the same existing StarDesk instance so its row-level Disconnect
        // control can be operated. This does not launch a duplicate session.
        var hwnd = StarDeskUiCapture.FindBestMainWindowHandle();
        if (hwnd != IntPtr.Zero)
            await Task.Run(() => StarDeskUiCapture.RestoreWindowForSessionEnd(hwnd));
        await Task.Delay(250);

        var first = await Task.Run(() =>
            StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false));
        if (IsUiaIdle(first))
        {
            await Task.Delay(1250);
            var second = await Task.Run(() =>
                StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false));
            if (IsUiaIdle(second))
                return true;
        }

        var invoked = await Task.Run(() =>
            StarDeskUiCapture.TryDisconnectRemoteSession(out _));
        if (!invoked)
            return false;

        DateTimeOffset? firstIdleUtc = null;
        for (var attempt = 0; attempt < 18; attempt++)
        {
            await Task.Delay(650);

            if (!StarDeskHostSupervisor.IsRunning())
            {
                await Task.Delay(650);
                if (!StarDeskHostSupervisor.IsRunning())
                    return true;
            }

            var current = await Task.Run(() =>
                StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false));
            if (!IsUiaIdle(current))
            {
                firstIdleUtc = null;
                continue;
            }

            if (!firstIdleUtc.HasValue)
            {
                firstIdleUtc = DateTimeOffset.UtcNow;
                continue;
            }

            if (DateTimeOffset.UtcNow - firstIdleUtc.Value >= TimeSpan.FromMilliseconds(1200))
                return true;
        }

        return false;
    }

    private async Task RestoreStarDeskStartSessionAsync()
    {
        if (FullscreenWindowDetector.IsForegroundWindowFullscreen())
        {
            autoSyncLabel.Text = "Sesi DB sudah bersih • pemulihan StarDesk ditunda agar tidak mengganggu game fullscreen.";
            nextSessionProbeUtc = DateTimeOffset.UtcNow.AddSeconds(15);
            return;
        }

        var hwnd = StarDeskUiCapture.FindBestMainWindowHandle();
        if (hwnd == IntPtr.Zero)
        {
            if (!StarDeskHostSupervisor.IsRunning())
                StarDeskHostSupervisor.TryLaunchIfMissing(out _);
            else
                StarDeskHostSupervisor.TryLaunchOrActivate(out _);

            await Task.Delay(1200);
            hwnd = StarDeskUiCapture.FindBestMainWindowHandle();
        }

        if (hwnd == IntPtr.Zero ||
            !await Task.Run(() => StarDeskUiCapture.EnsureStandbyTopmostNoActivate(hwnd)))
        {
            autoSyncLabel.Text = "Sesi DB sudah bersih • jendela StarDesk akan dipulihkan oleh watchdog.";
            return;
        }

        await Task.Delay(250);
        // This routine is called only after the session-end/STOP path has obtained
        // DB-clean confirmation. Recheck the fresh Service cache before allowing
        // navigation from a page whose UIA session markers are temporarily UNKNOWN.
        var allowUnknownPageDiscovery = await CanBootstrapStartSessionDiscoveryAsync(
            CancellationToken.None, bypassRetryWindow: true);
        var snapshot = await Task.Run(() => StarDeskUiCapture.ReadPartial(
            allowCopy: false,
            ensureRemoteSupportPage: true,
            allowOcr: false,
            allowNavigationWhenStateUnknown: allowUnknownPageDiscovery));

        if (snapshot.RemoteSessionStateKnown && !snapshot.RemoteSessionActive &&
            snapshot.StartSessionPageVerified)
        {
            remoteSessionStateKnown = true;
            remoteSessionActive = false;
            starDeskWindowWasOpen = true;
            autoSyncLabel.Text = "SESI SELESAI • StarDesk kembali ke Remote Support > Start Session.";
        }
        else
        {
            autoSyncLabel.Text = "Sesi DB sudah bersih • StarDesk tampil, verifikasi halaman Start Session masih menunggu UIA.";
        }
    }

    private static bool RunShutdownCommand(string arguments)
    {
        try
        {
            var shutdownExe = Path.Combine(Environment.SystemDirectory, "shutdown.exe");
            using var process = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
            {
                FileName = shutdownExe,
                Arguments = arguments,
                UseShellExecute = false,
                CreateNoWindow = true
            });
            return process is not null &&
                process.WaitForExit(4000) &&
                process.ExitCode == 0;
        }
        catch
        {
            return false;
        }
    }

    private bool ScheduleWindowsShutdown()
    {
        if (shutdownScheduled)
            return true;

        const string arguments = "/s /t 10 /c \"Ani Games Ready: sesi remote telah diakhiri dengan aman.\"";
        if (!RunShutdownCommand(arguments))
            return false;

        shutdownScheduled = true;
        return true;
    }

    private void CancelScheduledShutdown()
    {
        if (!shutdownScheduled)
        {
            coinPanel.CancelShutdownCountdownDisplay("Tidak ada Shutdown yang sedang dijadwalkan.");
            return;
        }

        // Keep the countdown and retry affordance alive unless Windows confirms /a.
        if (RunShutdownCommand("/a"))
        {
            shutdownScheduled = false;
            coinPanel.CancelShutdownCountdownDisplay("Shutdown dibatalkan. Sesi remote sudah selesai dan PC tetap menyala.");
            pendingSyncAfterIdle = true;
            nextInviteRetryUtc = DateTimeOffset.MinValue;
            _ = RefreshInviteIfDueAsync(forceAfterIdle: true);
            return;
        }

        coinPanel.SetBusy(true,
            "Pembatalan belum dikonfirmasi Windows. Shutdown masih terjadwal; tekan BATALKAN lagi atau hubungi operator.");
    }

    private async Task ApplyVerifiedSessionUiAsync(
        string sessionId, IntPtr starDeskWindow, CancellationToken cancellationToken)
    {
        if (!Guid.TryParse(sessionId, out var parsedSessionId))
            return;

        var normalizedSessionId = parsedSessionId.ToString("D");
        activeAuthorizedSessionId = normalizedSessionId;
        previousSessionActive = true;
        remoteSessionStateKnown = true;
        remoteSessionActive = true;

        // Preserve the approved 0.3.6 behavior: minimize StarDesk exactly once
        // after DB authorization for this rental. Persist before the UI action so
        // a Tray restart or repeated probe cannot force-minimize it again.
        var alreadyMinimizedForThisSession = string.Equals(
            lastAutoMinimizedSessionId,
            normalizedSessionId,
            StringComparison.OrdinalIgnoreCase);

        var starDeskMinimized = alreadyMinimizedForThisSession;
        if (!alreadyMinimizedForThisSession)
        {
            lastAutoMinimizedSessionId = normalizedSessionId;
            SaveLastAutoMinimizedSessionId(normalizedSessionId);

            starDeskMinimized = starDeskWindow != IntPtr.Zero &&
                await Task.Run(
                    () => StarDeskUiCapture.MinimizeForRemoteSession(starDeskWindow),
                    cancellationToken);
        }

        // The Agent dashboard goes to its existing tray icon. The separate
        // topmost Coin panel remains visible on the desktop streamed by StarDesk.
        if (Visible)
            HideWindow();

        coinPanel.ShowForSession();
        await RefreshFloatingPanelAsync();

        autoSyncLabel.Text = alreadyMinimizedForThisSession
            ? "Sesi DB terverifikasi • minimize satu kali sudah tercatat; tidak ada force-minimize berulang; Coin panel aktif."
            : starDeskMinimized
                ? "Sesi DB terverifikasi • StarDesk diminimalkan sekali; Agent ke tray; Coin panel aktif."
                : "Sesi DB terverifikasi • Agent ke tray; StarDesk belum dapat diminimalkan; Coin panel aktif.";
    }

    private async Task<bool> CanBootstrapStartSessionDiscoveryAsync(
        CancellationToken cancellationToken,
        bool bypassRetryWindow = false)
    {
        var now = DateTimeOffset.UtcNow;
        if (!bypassRetryWindow && now < nextStartSessionNavigationRetryUtc)
            return false;
        nextStartSessionNavigationRetryUtc = now.AddSeconds(8);

        var agentStatus = AgentStorage.ReadStatus();
        if (agentStatus?.IsPaired != true ||
            !HasFreshServerHeartbeat(agentStatus) ||
            shutdownScheduled || pendingStopBusy || panelStopBusy ||
            monitorLostSent || previousSessionActive == true || remoteSessionActive ||
            Guid.TryParse(activeAuthorizedSessionId, out _))
            return false;

        try
        {
            // This is a local named-pipe read of the normal 15-second Service pulse cache.
            // It does not issue HTTP/DB traffic or change rental/session data.
            var context = await AgentCapturePipeClient.ProbeSessionContextAsync(cancellationToken);
            var cacheFresh = context.TryGetProperty("cache_fresh", out var freshValue) &&
                freshValue.ValueKind == System.Text.Json.JsonValueKind.True;
            if (!cacheFresh)
            {
                autoSyncLabel.Text = "Start Session discovery ditahan • menunggu konteks DB Service yang segar.";
                return false;
            }

            var stopRequired = context.TryGetProperty("stop_session_required", out var stopValue) &&
                stopValue.ValueKind == System.Text.Json.JsonValueKind.True;
            if (stopRequired)
            {
                autoSyncLabel.Text = "Start Session discovery ditahan • masih ada STOP DB pending.";
                return false;
            }

            var activeSessionText = context.TryGetProperty("active_coin_session_id", out var sessionValue) &&
                sessionValue.ValueKind == System.Text.Json.JsonValueKind.String
                ? sessionValue.GetString()
                : null;
            if (Guid.TryParse(activeSessionText, out var activeSessionId))
            {
                activeAuthorizedSessionId = activeSessionId.ToString("D");
                previousSessionActive = true;
                lastSuccessfulSessionEventType = "connected";
                autoSyncLabel.Text = "Start Session discovery ditahan • DB masih memiliki sesi rental aktif.";
                return false;
            }

            var hostState = context.TryGetProperty("host_state", out var hostValue) &&
                hostValue.ValueKind == System.Text.Json.JsonValueKind.String
                ? hostValue.GetString()
                : null;

            return string.IsNullOrWhiteSpace(activeSessionText) &&
                (string.Equals(hostState, "idle", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(hostState, "unknown", StringComparison.OrdinalIgnoreCase)) &&
                previousSessionActive != true &&
                !monitorLostSent &&
                !shutdownScheduled;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            autoSyncLabel.Text = "Start Session discovery ditahan • konteks DB Service belum dapat dibaca: " +
                SafeReason(ex.Message);
            return false;
        }
    }

    private async Task<bool> EnsureIdleSessionContextAsync(CancellationToken cancellationToken)
    {
        if (idleSessionContextChecked)
            return true;

        var now = DateTimeOffset.UtcNow;
        if (now < nextSessionContextProbeUtc)
            return false;
        nextSessionContextProbeUtc = now.AddSeconds(2);

        try
        {
            var context = await AgentCapturePipeClient.ProbeSessionContextAsync(cancellationToken);
            var cacheFresh = context.TryGetProperty("cache_fresh", out var freshValue) &&
                freshValue.ValueKind == System.Text.Json.JsonValueKind.True;
            if (!cacheFresh)
            {
                autoSyncLabel.Text = "GUARD SESI • menunggu konteks DB terbaru dari pulse Service; status IDLE belum menyelesaikan billing.";
                return false;
            }

            var stopRequired = context.TryGetProperty("stop_session_required", out var stopValue) &&
                stopValue.ValueKind == System.Text.Json.JsonValueKind.True;
            if (stopRequired)
            {
                idleSessionContextChecked = true;
                var stopId = context.TryGetProperty("stop_command_id", out var stopIdValue) &&
                    stopIdValue.ValueKind == System.Text.Json.JsonValueKind.String
                    ? stopIdValue.GetString() : null;
                var sessionId = context.TryGetProperty("session_id", out var sessionValue) &&
                    sessionValue.ValueKind == System.Text.Json.JsonValueKind.String
                    ? sessionValue.GetString() : null;
                var reason = context.TryGetProperty("stop_reason", out var reasonValue) &&
                    reasonValue.ValueKind == System.Text.Json.JsonValueKind.String
                    ? reasonValue.GetString() ?? "database_stop" : "database_stop";
                if (Guid.TryParse(stopId, out var commandId))
                    await ExecutePendingStopAsync(new AgentStopCommand(commandId, sessionId, reason));
                else
                    autoSyncLabel.Text = "STOP DB masih pending tetapi ID perintah belum valid; Agent tidak menganggap sesi selesai.";
                return false;
            }

            var activeSessionText = context.TryGetProperty("active_coin_session_id", out var sessionIdValue) &&
                sessionIdValue.ValueKind == System.Text.Json.JsonValueKind.String
                ? sessionIdValue.GetString() : null;
            if (Guid.TryParse(activeSessionText, out var activeSessionId))
            {
                activeAuthorizedSessionId = activeSessionId.ToString("D");
                previousSessionActive = true;
                lastSuccessfulSessionEventType = "connected";
            }

            idleSessionContextChecked = true;
            return true;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            autoSyncLabel.Text = "GUARD SESI • konteks DB belum dapat dibaca; tidak ada settlement otomatis: " +
                SafeReason(ex.Message);
            return false;
        }
    }

    private bool IsIdleSessionConfirmed(StarDeskCaptureSnapshot observed)
    {
        if (!observed.RemoteSessionStateKnown || observed.RemoteSessionActive)
        {
            ResetIdleSessionConfirmation();
            return false;
        }

        var source = observed.RemoteSessionStateSource;
        var requiredSamples = source switch
        {
            "uia" => 2,
            "ocr" => 3,
            _ => 0
        };
        if (requiredSamples == 0)
            return false;

        var minimumSpacing = source == "uia"
            ? TimeSpan.FromMilliseconds(1200)
            : TimeSpan.FromSeconds(5.5);
        var maximumGap = source == "uia"
            ? TimeSpan.FromSeconds(15)
            : TimeSpan.FromSeconds(25);
        var now = DateTimeOffset.UtcNow;
        var sessionKey = Guid.TryParse(activeAuthorizedSessionId, out var activeId)
            ? activeId.ToString("D")
            : "active-session";

        if (pendingIdleSessionId != sessionKey ||
            pendingIdleSource != source ||
            !pendingIdleLastSampleUtc.HasValue ||
            now - pendingIdleLastSampleUtc.Value > maximumGap)
        {
            pendingIdleSessionId = sessionKey;
            pendingIdleSource = source;
            pendingIdleSamples = 1;
            pendingIdleLastSampleUtc = now;
            return false;
        }

        if (now - pendingIdleLastSampleUtc.Value < minimumSpacing)
            return false;

        pendingIdleSamples++;
        pendingIdleLastSampleUtc = now;
        return pendingIdleSamples >= requiredSamples;
    }

    private void ResetIdleSessionConfirmation()
    {
        pendingIdleSessionId = "";
        pendingIdleSource = "";
        pendingIdleLastSampleUtc = null;
        pendingIdleSamples = 0;
    }

    private async Task<System.Text.Json.JsonElement?> TryProbeSessionGuardAsync(
        CancellationToken cancellationToken)
    {
        if (!HasFreshServerHeartbeat(AgentStorage.ReadStatus()))
        {
            autoSyncLabel.Text = "GUARD DB ditahan • heartbeat Agent belum terkonfirmasi ONLINE.";
            return null;
        }

        try
        {
            return await AgentCapturePipeClient.ProbeSessionGuardAsync(cancellationToken);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            // Do not interpret a transport failure as authorization. Keep the session
            // state conservative and retry after the existing guard interval.
            autoSyncLabel.Text = "GUARD DB belum dapat dibaca • " + SafeReason(ex.Message);
            return null;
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
        if (pendingSyncAfterIdle && remoteSessionStateKnown && !remoteSessionActive)
            await RefreshInviteIfDueAsync(forceAfterIdle: true);
    }

    private async Task MaintainStarDeskWindowAsync()
    {
        if (standbyGuardBusy || AgentStorage.ReadStatus()?.IsPaired != true)
            return;

        var now = DateTimeOffset.UtcNow;
        if (now < nextSessionProbeUtc)
            return;
        nextSessionProbeUtc = now.AddSeconds(15);

        standbyGuardBusy = true;
        try
        {
            // Refresh only StarDesk.exe-specific WinEvent hooks. The watcher no longer
            // observes game/launcher window events across the whole Windows desktop.
            starDeskWatcher?.RefreshProcessHooks();

            if (!StarDeskHostSupervisor.IsRunning())
            {
                // Require a stable process exit, not a one-sample process lookup race.
                await Task.Delay(650);
                if (!StarDeskHostSupervisor.IsRunning())
                {
                    // A confirmed process exit means the StarDesk client connection is gone.
                    // End only the known session, then relaunch the host for the next renter.
                    if (previousSessionActive == true || monitorLostSent ||
                        Guid.TryParse(activeAuthorizedSessionId, out _))
                    {
                        await SendSessionEventOnceAsync("ended", CancellationToken.None);
                        SetPowerSessionObservation("IDLE");
                        disconnectRecoveryTimer.Stop();
                        previousSessionActive = false;
                        activeAuthorizedSessionId = "";
                        idleSessionContextChecked = true;
                        monitorLostSent = false;
                        ResetIdleSessionConfirmation();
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
            }
            else
            {
                StarDeskHostSupervisor.RememberRunningExecutable();
            }

            // Passive UIA remains a 15-second fallback; StarDesk WinEvents can trigger
            // an earlier debounced probe. Routine monitoring never invokes OCR.
            await ProbeStarDeskAsync(null, CancellationToken.None);
            await EnforceIdleStarDeskTopmostAsync();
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

    private async Task EnforceIdleStarDeskTopmostAsync()
    {
        if (shutdownScheduled || panelStopBusy || pendingStopBusy ||
            !remoteSessionStateKnown || remoteSessionActive || previousSessionActive == true ||
            monitorLostSent || FullscreenWindowDetector.IsForegroundWindowFullscreen() ||
            !StarDeskHostSupervisor.IsRunning())
            return;

        try
        {
            // Read the Service's existing pulse cache; no HTTP/DB polling is added here.
            var context = await AgentCapturePipeClient.ProbeSessionContextAsync();
            if (!IsCleanDatabaseSessionContext(context))
                return;

            var hwnd = StarDeskUiCapture.FindBestMainWindowHandle();
            if (hwnd == IntPtr.Zero)
                return;

            // Keep StarDesk visible and topmost while idle, without stealing focus.
            await Task.Run(() => StarDeskUiCapture.EnsureStandbyTopmostNoActivate(hwnd));
        }
        catch
        {
            // Failure to observe a fresh clean DB context must never force-top StarDesk.
        }
    }

    private void ScheduleAutoSyncRetry()
    {
        nextInviteRetryUtc = DateTimeOffset.UtcNow + InviteRefreshRetryInterval;
    }

    private async Task RefreshInviteIfDueAsync(bool forceAfterIdle = false)
    {
        var agentStatus = AgentStorage.ReadStatus();
        if (inviteRefreshBusy || manualSyncBusy || panelStopBusy || pendingStopBusy ||
            shutdownScheduled || agentStatus?.IsPaired != true ||
            !HasFreshServerHeartbeat(agentStatus))
            return;

        var now = DateTimeOffset.UtcNow;
        if (now < nextInviteRetryUtc)
            return;

        var immediateAfterIdle = forceAfterIdle || pendingSyncAfterIdle || manualSyncPending;
        var lastRefresh = lastInviteRefreshUtc ?? currentStatus?.LastStarDeskSyncUtc;
        if (!immediateAfterIdle && lastRefresh.HasValue &&
            now - lastRefresh.Value < InviteRefreshInterval)
            return;

        // Window health is checked locally each second by MaintainStarDeskWindowAsync.
        // The scheduled/immediate IDLE path alone reads Copy & Share and may write the pairing DB.
        if (!remoteSessionStateKnown || remoteSessionActive ||
            !StarDeskHostSupervisor.IsRunning())
            return;

        if (!await probeGate.WaitAsync(0))
            return;

        inviteRefreshBusy = true;
        try
        {
            autoSyncLabel.Text = immediateAfterIdle
                ? "Auto-sync segera • memvalidasi IDLE dan halaman Start Session..."
                : "Auto-sync 3 menit • memvalidasi IDLE dan halaman Start Session...";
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
                supportPage.WindowHiddenOrMinimized || !supportPage.StartSessionPageVerified)
            {
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Auto-sync ditahan • halaman Remote Support > Start Session belum terverifikasi UIA.";
                return;
            }

            autoSyncLabel.Text = "Auto-sync • membaca ulang Copy & Share resmi StarDesk...";
            var capture = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(
                    forceCopy: true, refreshInviteLink: true));
            if (capture.WindowHiddenOrMinimized ||
                !capture.RemoteSessionStateKnown || capture.RemoteSessionActive ||
                !string.Equals(capture.RemoteSessionStateSource, "uia", StringComparison.OrdinalIgnoreCase) ||
                !capture.StartSessionPageVerified || !capture.CopyPairParsed ||
                string.IsNullOrWhiteSpace(capture.DeviceId) ||
                string.IsNullOrWhiteSpace(capture.VerificationCode) ||
                string.IsNullOrWhiteSpace(capture.InviteUrl))
            {
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Auto-sync gagal • Device ID, Verification Code, Invite URL atau bukti UIA belum lengkap; tidak ada data dikirim. Retry 1 menit.";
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
            nextInviteRetryUtc = DateTimeOffset.MinValue;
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

            var sessionContext = await AgentCapturePipeClient.ProbeSessionContextAsync();
            var contextFresh = sessionContext.TryGetProperty("cache_fresh", out var contextFreshValue) &&
                contextFreshValue.ValueKind == System.Text.Json.JsonValueKind.True;
            if (!contextFresh)
            {
                manualSyncPending = true;
                pendingSyncAfterIdle = true;
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Sync manual ditahan • konteks DB belum segar; sesi tidak diubah.";
                return;
            }

            var stopRequired = AgentApiClient.ReadBoolean(sessionContext, "stop_session_required");
            if (stopRequired)
            {
                var stopCommandText = AgentApiClient.ReadString(sessionContext, "stop_command_id");
                var stopSessionText = AgentApiClient.ReadString(sessionContext, "session_id");
                var stopReason = AgentApiClient.ReadString(sessionContext, "stop_reason") ?? "database_stop";
                if (!Guid.TryParse(stopCommandText, out var stopCommandId))
                {
                    manualSyncPending = true;
                    pendingSyncAfterIdle = true;
                    ScheduleAutoSyncRetry();
                    autoSyncLabel.Text = "Sync manual ditahan • STOP DB terdeteksi tetapi ID perintah belum valid.";
                    return;
                }

                await ExecutePendingStopAsync(new AgentStopCommand(stopCommandId, stopSessionText, stopReason));
                sessionContext = await AgentCapturePipeClient.ProbeSessionContextAsync();
                if (!IsCleanDatabaseSessionContext(sessionContext))
                {
                    manualSyncPending = true;
                    pendingSyncAfterIdle = true;
                    ScheduleAutoSyncRetry();
                    autoSyncLabel.Text = "Sync manual menunggu STOP • DB belum mengonfirmasi sesi bersih.";
                    return;
                }
            }
            else
            {
                var localSessionWasActive = previousSessionActive == true ||
                    remoteSessionActive || monitorLostSent ||
                    Guid.TryParse(activeAuthorizedSessionId, out _);

                if (localSessionWasActive)
                {
                    // A single IDLE snapshot is only a probe. When ending a known
                    // rental, require the same repeated positive UIA proof used by
                    // automatic disconnect recovery before sending END to the DB.
                    var idleConfirmed = IsIdleSessionConfirmed(sessionProbe);
                    if (!idleConfirmed &&
                        string.Equals(sessionProbe.RemoteSessionStateSource, "uia", StringComparison.OrdinalIgnoreCase))
                    {
                        await Task.Delay(1250);
                        sessionProbe = await Task.Run(
                            () => StarDeskUiCapture.ReadPartial(allowCopy: false, allowOcr: false));
                        idleConfirmed = IsIdleSessionConfirmed(sessionProbe);
                    }

                    if (!idleConfirmed)
                    {
                        remoteSessionStateKnown = true;
                        remoteSessionActive = true;
                        SetPowerSessionObservation("ACTIVE");
                        manualSyncPending = true;
                        pendingSyncAfterIdle = true;
                        ScheduleAutoSyncRetry();
                        autoSyncLabel.Text = "Sync manual ditahan • sesi lama masih dijaga; END menunggu dua bukti UIA IDLE.";
                        return;
                    }

                    remoteSessionStateKnown = true;
                    remoteSessionActive = false;
                    SetPowerSessionObservation("IDLE");
                    await SendSessionEventOnceAsync("ended", CancellationToken.None);
                    if (previousSessionActive == true ||
                        Guid.TryParse(activeAuthorizedSessionId, out _))
                    {
                        manualSyncPending = true;
                        pendingSyncAfterIdle = true;
                        ScheduleAutoSyncRetry();
                        autoSyncLabel.Text = "Sync manual ditahan • DB belum menyelesaikan cleanup sesi lama.";
                        return;
                    }
                }
                else if (!IsCleanDatabaseSessionContext(sessionContext))
                {
                    // A DB reservation/session that was not positively authorized
                    // locally must not be ended by a generic manual Sync click.
                    remoteSessionStateKnown = true;
                    remoteSessionActive = false;
                    SetPowerSessionObservation("UNKNOWN");
                    manualSyncPending = true;
                    pendingSyncAfterIdle = true;
                    ScheduleAutoSyncRetry();
                    autoSyncLabel.Text = "Sync manual ditahan • DB masih memiliki sesi atau status host belum bersih; gunakan STOP bila perlu.";
                    return;
                }
                else
                {
                    // Already-clean standby is idempotent. Do not send an END event
                    // just because the Owner pressed Sync while no rental exists.
                    remoteSessionStateKnown = true;
                    remoteSessionActive = false;
                    ClearLocalSessionPresentation(
                        hidePanel: true,
                        statusMessage: "Standby • tidak ada rental aktif; Agent siap untuk sesi baru.");
                }
            }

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
                supportPage.WindowHiddenOrMinimized || !supportPage.StartSessionPageVerified)
            {
                manualSyncPending = true;
                pendingSyncAfterIdle = true;
                ScheduleAutoSyncRetry();
                autoSyncLabel.Text = "Sync manual ditahan • halaman Remote Support > Start Session belum terverifikasi UIA.";
                return;
            }

            syncButton.Text = "Memperbarui kode/link...";
            var capture = await Task.Run(
                () => StarDeskUiCapture.ReadPartial(
                    forceCopy: true, refreshInviteLink: true));
            if (!capture.RemoteSessionStateKnown || capture.RemoteSessionActive ||
                !string.Equals(capture.RemoteSessionStateSource, "uia", StringComparison.OrdinalIgnoreCase) ||
                !capture.StartSessionPageVerified || capture.WindowHiddenOrMinimized || !capture.CopyPairParsed ||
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
            nextInviteRetryUtc = DateTimeOffset.MinValue;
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
        standbyCountdownUiTimer.Stop();
        disconnectRecoveryTimer.Stop();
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
