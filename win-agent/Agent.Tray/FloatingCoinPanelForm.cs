using System.Drawing;
using System.IO;
using System.Globalization;
using System.Text.Json;
using Microsoft.Win32;

namespace AniGamesReady.Agent.Tray;

/// <summary>
/// Customer-facing overlay rendered on the Windows desktop that StarDesk shares.
/// Its destructive actions are intentionally available to the remote renter:
/// STOP ends only the current PC's active rental, while Shutdown is gated by
/// the same positive host-disconnect and DB confirmation performed by AgentTrayForm.
/// </summary>
internal sealed class FloatingCoinPanelForm : Form
{
    private const int FullWidth = 360;
    private const int FullHeight = 246;
    private const int CompactWidth = 236;
    private const int CompactHeight = 72;
    private readonly Label brandLabel = new();
    private readonly Label coinLabel = new();
    private readonly Label compactCoinLabel = new();
    private readonly Label coinCaptionLabel = new();
    private readonly Label userIdLabel = new();
    private readonly Label statusLabel = new();
    private readonly Label syncLabel = new();
    private readonly Button collapseButton = new();
    private readonly Button restoreButton = new();
    private readonly Button stopButton = new();
    private readonly Button shutdownButton = new();
    private readonly Button cancelShutdownButton = new();
    private readonly Button compactCancelButton = new();
    private readonly TableLayoutPanel normalActionLayout = new();
    private readonly TableLayoutPanel cancelActionLayout = new();
    private readonly Font compactSmallFont = new("Segoe UI", 8F, FontStyle.Bold);
    private readonly Font compactMediumFont = new("Segoe UI", 10F, FontStyle.Bold);
    private readonly Font compactLargeFont = new("Segoe UI", 13F, FontStyle.Bold);
    private readonly System.Windows.Forms.Timer countdownTimer = new();
    private readonly string layoutPath;
    private bool compact;
    private bool dragging;
    private bool clamping;
    private bool isBusy;
    private bool shutdownCountdown;
    private int remainingShutdownSeconds;
    private bool sessionDisplayRequested;
    private bool standbyCountdownActive;
    private int remainingStandbySeconds;
    private bool hiddenByFullscreen;
    private int fullscreenExitSamples;
    private const int FullscreenExitSamplesRequired = 2;
    private Point dragOffset;
    private Panel? headerPanel;

    public event EventHandler? StopRequested;
    public event EventHandler? ShutdownRequested;
    public event EventHandler? CancelShutdownRequested;

    public bool IsShutdownCountdownActive => shutdownCountdown;
    public bool IsStandbyCountdownActive => standbyCountdownActive;
    public bool IsSessionDisplayRequested => sessionDisplayRequested;

    public FloatingCoinPanelForm()
    {
        Text = "Ani Games Ready Coin Meter";
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        TopMost = false;
        BackColor = Color.FromArgb(12, 22, 42);
        ForeColor = Color.FromArgb(241, 247, 255);
        Font = new Font("Segoe UI", 9F, FontStyle.Regular);
        // A tiny work area or remote-resolution change must not force the window off-screen.
        // CompactMode applies its own bounds and can shrink below the nominal design size.
        MinimumSize = Size.Empty;
        Size = new Size(FullWidth, FullHeight);
        DoubleBuffered = true;

        layoutPath = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "AniGamesReady", "StarDeskAgent", "coin-panel-layout.json");

        BuildFullLayout();
        BuildCompactLayout();

        stopButton.Click += (_, _) => StopRequested?.Invoke(this, EventArgs.Empty);
        shutdownButton.Click += (_, _) => ShutdownRequested?.Invoke(this, EventArgs.Empty);
        cancelShutdownButton.Click += (_, _) => CancelShutdownRequested?.Invoke(this, EventArgs.Empty);
        compactCancelButton.Click += (_, _) => CancelShutdownRequested?.Invoke(this, EventArgs.Empty);
        collapseButton.Click += (_, _) => SetCompact(true);
        restoreButton.Click += (_, _) => SetCompact(false);

        countdownTimer.Interval = 1000;
        countdownTimer.Tick += (_, _) => UpdateShutdownCountdown();

        Shown += (_, _) =>
        {
            LoadLayout();
            ApplyModeSize();
            ClampToWorkArea();
            TopMost = false;
        };

        LocationChanged += (_, _) =>
        {
            if (!clamping && IsHandleCreated)
                ClampToWorkArea();
        };

        SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
        DpiChanged += (_, _) =>
        {
            ApplyModeSize();
            ClampToWorkArea();
            SaveLayout();
        };
        FormClosed += (_, _) =>
        {
            SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged;
            countdownTimer.Stop();
            countdownTimer.Dispose();
            compactSmallFont.Dispose();
            compactMediumFont.Dispose();
            compactLargeFont.Dispose();
        };
    }

    protected override bool ShowWithoutActivation => true;

    protected override CreateParams CreateParams
    {
        get
        {
            const int WsExToolWindow = 0x00000080;
            const int WsExNoActivate = 0x08000000;
            var cp = base.CreateParams;
            cp.ExStyle |= WsExToolWindow | WsExNoActivate;
            return cp;
        }
    }

    protected override void WndProc(ref Message message)
    {
        const int WmMouseActivate = 0x0021;
        const int MaNoActivate = 3;
        if (message.Msg == WmMouseActivate)
        {
            message.Result = new IntPtr(MaNoActivate);
            return;
        }
        base.WndProc(ref message);
    }

    public void ShowForSession()
    {
        if (IsDisposed)
            return;

        var wasStandby = standbyCountdownActive ||
            brandLabel.Text.Contains("STANDBY", StringComparison.OrdinalIgnoreCase);
        sessionDisplayRequested = true;
        standbyCountdownActive = false;
        hiddenByFullscreen = false;
        if (wasStandby)
            RestoreSessionPresentationDefaults();
        if (FullscreenWindowDetector.IsForegroundWindowFullscreen())
        {
            HideForFullscreen();
            return;
        }
        if (hiddenByFullscreen && fullscreenExitSamples < FullscreenExitSamplesRequired)
            return;

        EnsureDesiredDisplayVisible();
    }

    public void UpdateStandbyCountdown(int? secondsRemaining)
    {
        if (IsDisposed || shutdownCountdown)
            return;

        if (sessionDisplayRequested)
            return;

        if (!secondsRemaining.HasValue)
        {
            var wasStandby = standbyCountdownActive;
            standbyCountdownActive = false;
            if (wasStandby)
                RestoreSessionPresentationDefaults();
            if (Visible)
            {
                TopMost = false;
                Hide();
            }
            hiddenByFullscreen = false;
            return;
        }

        standbyCountdownActive = true;
        remainingStandbySeconds = Math.Clamp(secondsRemaining.Value, 0, 600);
        ApplyStandbyPresentation();
        if (FullscreenWindowDetector.IsForegroundWindowFullscreen())
        {
            HideForFullscreen();
            return;
        }
        if (hiddenByFullscreen && fullscreenExitSamples < FullscreenExitSamplesRequired)
            return;

        EnsureDesiredDisplayVisible();
    }

    private void ApplyStandbyPresentation()
    {
        if (!standbyCountdownActive)
            return;

        ApplyStandbyPresentationTextOnly();
        isBusy = false;
        UpdateButtons();
    }

    private static string FormatStandbyCountdown(int seconds)
    {
        var remaining = Math.Clamp(seconds, 0, 600);
        return $"{remaining / 60:00}:{remaining % 60:00}";
    }

    private void RestoreSessionPresentationDefaults()
    {
        SetTextIfChanged(brandLabel, "ANI GAMES READY  •  COIN METER");
        SetTextIfChanged(coinCaptionLabel, "SISA COIN");
        SetTextIfChanged(coinLabel, "Menunggu data Coin");
        SetTextIfChanged(compactCoinLabel, "Menunggu Coin");
        SetTextIfChanged(userIdLabel, "User ID: belum tersedia dari data sesi Agent");
        SetTextIfChanged(statusLabel, "Menunggu sesi remote terverifikasi.");
        SetTextIfChanged(syncLabel, "Coin disinkronkan melalui pulse database.");
    }


    private void EnsureDesiredDisplayVisible()
    {
        if (IsDisposed || !(sessionDisplayRequested || standbyCountdownActive || shutdownCountdown))
            return;

        if (FullscreenWindowDetector.IsForegroundWindowFullscreen())
        {
            HideForFullscreen();
            return;
        }

        var wasHidden = !Visible || hiddenByFullscreen;
        hiddenByFullscreen = false;
        if (WindowState == FormWindowState.Minimized)
            WindowState = FormWindowState.Normal;

        if (!Visible)
        {
            TopMost = true;
            Show();
        }
        else if (!TopMost)
        {
            TopMost = true;
        }

        if (wasHidden)
        {
            ApplyModeSize();
            ClampToWorkArea();
        }
    }

    public void HideForFullscreen()
    {
        if (IsDisposed)
            return;

        hiddenByFullscreen = true;
        fullscreenExitSamples = 0;
        if (Visible)
            Hide();
        if (TopMost)
            TopMost = false;
    }

    public void GuardFullscreen()
    {
        if (IsDisposed)
            return;

        if (FullscreenWindowDetector.IsForegroundWindowFullscreen())
        {
            fullscreenExitSamples = 0;
            if (Visible || TopMost || !hiddenByFullscreen)
                HideForFullscreen();
            return;
        }

        // Require two consecutive clear samples (the guard runs every 500 ms)
        // before restoring the popup. This filters transient foreground-window gaps.
        if (hiddenByFullscreen)
        {
            fullscreenExitSamples = Math.Min(
                FullscreenExitSamplesRequired,
                fullscreenExitSamples + 1);
            if (fullscreenExitSamples < FullscreenExitSamplesRequired)
                return;
        }

        // Restore the same session/standby popup after fullscreen ends. The desired
        // state is retained while hidden, so the renter's STOP control is not lost.
        if (hiddenByFullscreen || (!Visible &&
            (sessionDisplayRequested || standbyCountdownActive || shutdownCountdown)))
            EnsureDesiredDisplayVisible();
    }

    public void ClearSessionData(string statusMessage = "Menunggu sesi remote terverifikasi.")
    {
        if (IsDisposed)
            return;

        // Never carry a prior renter's data into the next session. Standby countdown
        // has a separate safe presentation and never exposes renter action buttons.
        if (standbyCountdownActive && !sessionDisplayRequested)
        {
            ApplyStandbyPresentation();
            return;
        }

        SetTextIfChanged(coinLabel, "Menunggu data Coin");
        SetTextIfChanged(compactCoinLabel, "Menunggu Coin");
        SetTextIfChanged(userIdLabel, "User ID: belum tersedia dari data sesi Agent");
        SetTextIfChanged(syncLabel, "Menunggu pulse database.");
        SetTextIfChanged(statusLabel, statusMessage);
        if (!shutdownCountdown)
        {
            isBusy = false;
            UpdateButtons();
        }
    }

    public void HideForSession(string statusMessage = "Menunggu sesi remote terverifikasi.")
    {
        if (IsDisposed)
            return;

        sessionDisplayRequested = false;
        countdownTimer.Stop();
        shutdownCountdown = false;
        remainingShutdownSeconds = 0;
        isBusy = false;
        ClearSessionData(statusMessage);

        if (standbyCountdownActive)
        {
            ApplyStandbyPresentation();
            EnsureDesiredDisplayVisible();
            return;
        }

        TopMost = false;
        Hide();
        hiddenByFullscreen = false;
    }

    public void UpdateSession(
        decimal? balance,
        DateTimeOffset? balanceUpdatedUtc,
        string status,
        string? userId)
    {
        if (IsDisposed)
            return;

        sessionDisplayRequested = true;
        standbyCountdownActive = false;
        hiddenByFullscreen = false;
        SetTextIfChanged(brandLabel, "ANI GAMES READY  •  COIN METER");
        SetTextIfChanged(coinCaptionLabel, "SISA COIN");

        // The DB pulse is authoritative. Tray shows the most recent server balance
        // only (max 2 decimals, no padded trailing zeros); it never settles or
        // decrements Coin locally between database pulses.
        var balanceText = balance.HasValue
            ? balance.Value.ToString("#,##0.##", CultureInfo.GetCultureInfo("id-ID")) + " Coin"
            : "Menunggu data Coin";

        SetTextIfChanged(coinLabel, balanceText);
        SetTextIfChanged(compactCoinLabel, balanceText);
        SetTextIfChanged(
            userIdLabel,
            string.IsNullOrWhiteSpace(userId)
                ? "User ID: belum tersedia dari data sesi Agent"
                : "User ID: " + userId.Trim());
        SetTextIfChanged(statusLabel, status);

        var syncText = !balanceUpdatedUtc.HasValue
            ? "Menunggu pulse database."
            : DateTimeOffset.UtcNow - balanceUpdatedUtc.Value <= TimeSpan.FromSeconds(35)
                ? "Estimasi • acuan saldo DB terbaru"
                : "Data DB tertunda • menampilkan saldo terakhir";
        SetTextIfChanged(syncLabel, syncText);
    }

    private static void SetTextIfChanged(Control control, string value)
    {
        if (!string.Equals(control.Text, value, StringComparison.Ordinal))
            control.Text = value;
    }

    public void SetBusy(bool busy, string message)
    {
        if (IsDisposed)
            return;

        isBusy = busy;
        statusLabel.Text = message;
        UpdateButtons();
    }

    public void BeginShutdownCountdown(int seconds)
    {
        if (IsDisposed)
            return;

        sessionDisplayRequested = false;
        standbyCountdownActive = false;
        hiddenByFullscreen = false;
        shutdownCountdown = true;
        remainingShutdownSeconds = Math.Clamp(seconds, 1, 60);
        if (compact)
        {
            compact = false;
            ApplyModeSize();
            ClampToWorkArea();
        }
        isBusy = true;
        UpdateButtons();
        statusLabel.Text = "PC akan mati dalam " + remainingShutdownSeconds + " detik.";
        countdownTimer.Start();
    }

    public void CancelShutdownCountdownDisplay(string message = "Sesi telah berakhir.")
    {
        if (IsDisposed)
            return;

        countdownTimer.Stop();
        shutdownCountdown = false;
        remainingShutdownSeconds = 0;
        isBusy = false;
        statusLabel.Text = message;
        UpdateButtons();
        if (standbyCountdownActive)
        {
            ApplyStandbyPresentation();
            EnsureDesiredDisplayVisible();
        }
    }

    private void BuildFullLayout()
    {
        headerPanel = new Panel
        {
            BackColor = Color.FromArgb(25, 43, 70),
            Location = new Point(0, 0),
            Size = new Size(FullWidth, 36)
        };
        brandLabel.SetBounds(12, 8, 270, 22);
        brandLabel.Text = "ANI GAMES READY  •  COIN METER";
        brandLabel.ForeColor = Color.FromArgb(111, 211, 255);
        brandLabel.Font = new Font("Segoe UI", 9F, FontStyle.Bold);
        headerPanel.Controls.Add(brandLabel);

        collapseButton.Text = "−";
        collapseButton.FlatStyle = FlatStyle.Flat;
        collapseButton.FlatAppearance.BorderSize = 0;
        collapseButton.BackColor = Color.FromArgb(42, 65, 97);
        collapseButton.ForeColor = Color.White;
        collapseButton.Font = new Font("Segoe UI", 15F, FontStyle.Bold);
        collapseButton.SetBounds(320, 3, 32, 29);
        headerPanel.Controls.Add(collapseButton);
        Controls.Add(headerPanel);

        foreach (Control control in new Control[] { headerPanel, brandLabel })
        {
            control.MouseDown += BeginDrag;
            control.MouseMove += ContinueDrag;
            control.MouseUp += EndDrag;
        }
        compactCoinLabel.MouseDown += BeginDrag;
        compactCoinLabel.MouseMove += ContinueDrag;
        compactCoinLabel.MouseUp += EndDrag;

        coinCaptionLabel.Text = "SISA COIN";
        coinCaptionLabel.ForeColor = Color.FromArgb(158, 184, 212);
        coinCaptionLabel.Font = new Font("Segoe UI", 8.5F, FontStyle.Bold);
        coinCaptionLabel.SetBounds(16, 48, 300, 18);
        Controls.Add(coinCaptionLabel);

        coinLabel.Text = "Menunggu data Coin";
        coinLabel.ForeColor = Color.FromArgb(99, 240, 185);
        coinLabel.Font = new Font("Segoe UI", 24F, FontStyle.Bold);
        coinLabel.SetBounds(14, 66, 330, 40);
        coinLabel.AutoEllipsis = true;
        Controls.Add(coinLabel);

        userIdLabel.Text = "User ID: belum tersedia dari data sesi Agent";
        userIdLabel.ForeColor = Color.FromArgb(218, 229, 243);
        userIdLabel.Font = new Font("Segoe UI", 9F, FontStyle.Bold);
        userIdLabel.SetBounds(16, 111, 330, 21);
        userIdLabel.AutoEllipsis = true;
        Controls.Add(userIdLabel);

        statusLabel.Text = "Menunggu sesi remote terverifikasi.";
        statusLabel.ForeColor = Color.FromArgb(255, 210, 122);
        statusLabel.SetBounds(16, 137, 330, 22);
        statusLabel.AutoEllipsis = true;
        Controls.Add(statusLabel);

        syncLabel.Text = "Coin disinkronkan melalui pulse database.";
        syncLabel.ForeColor = Color.FromArgb(144, 166, 191);
        syncLabel.Font = new Font("Segoe UI", 7.8F);
        syncLabel.SetBounds(16, 160, 330, 18);
        syncLabel.AutoEllipsis = true;
        Controls.Add(syncLabel);

        // Separate mutually-exclusive action rows prevent STOP, SHUTDOWN and
        // BATALKAN from occupying the same pixels after DPI/resolution changes.
        normalActionLayout.SetBounds(16, 190, FullWidth - 32, 42);
        normalActionLayout.Anchor = AnchorStyles.Left | AnchorStyles.Right | AnchorStyles.Bottom;
        normalActionLayout.ColumnCount = 2;
        normalActionLayout.RowCount = 1;
        normalActionLayout.Margin = Padding.Empty;
        normalActionLayout.Padding = Padding.Empty;
        normalActionLayout.GrowStyle = TableLayoutPanelGrowStyle.FixedSize;
        normalActionLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50F));
        normalActionLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50F));
        normalActionLayout.RowStyles.Add(new RowStyle(SizeType.Percent, 100F));

        stopButton.Text = "STOP SESI";
        stopButton.Dock = DockStyle.Fill;
        stopButton.Margin = new Padding(0, 0, 4, 0);
        StyleActionButton(stopButton, Color.FromArgb(172, 59, 72));
        normalActionLayout.Controls.Add(stopButton, 0, 0);

        shutdownButton.Text = "SHUTDOWN";
        shutdownButton.Dock = DockStyle.Fill;
        shutdownButton.Margin = new Padding(4, 0, 0, 0);
        StyleActionButton(shutdownButton, Color.FromArgb(42, 89, 139));
        normalActionLayout.Controls.Add(shutdownButton, 1, 0);
        Controls.Add(normalActionLayout);

        cancelActionLayout.SetBounds(16, 190, FullWidth - 32, 42);
        cancelActionLayout.Anchor = AnchorStyles.Left | AnchorStyles.Right | AnchorStyles.Bottom;
        cancelActionLayout.ColumnCount = 1;
        cancelActionLayout.RowCount = 1;
        cancelActionLayout.Margin = Padding.Empty;
        cancelActionLayout.Padding = Padding.Empty;
        cancelActionLayout.GrowStyle = TableLayoutPanelGrowStyle.FixedSize;
        cancelActionLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100F));
        cancelActionLayout.RowStyles.Add(new RowStyle(SizeType.Percent, 100F));

        cancelShutdownButton.Text = "BATALKAN SHUTDOWN";
        cancelShutdownButton.Dock = DockStyle.Fill;
        cancelShutdownButton.Margin = Padding.Empty;
        StyleActionButton(cancelShutdownButton, Color.FromArgb(104, 84, 39));
        cancelActionLayout.Controls.Add(cancelShutdownButton, 0, 0);
        cancelActionLayout.Visible = false;
        Controls.Add(cancelActionLayout);
    }

    private void BuildCompactLayout()
    {
        compactCoinLabel.Text = "Menunggu Coin";
        compactCoinLabel.ForeColor = Color.FromArgb(99, 240, 185);
        compactCoinLabel.Font = new Font("Segoe UI", 15F, FontStyle.Bold);
        compactCoinLabel.SetBounds(12, 18, 164, 34);
        compactCoinLabel.AutoEllipsis = true;
        compactCoinLabel.Visible = false;
        Controls.Add(compactCoinLabel);

        restoreButton.Text = "↗";
        restoreButton.FlatStyle = FlatStyle.Flat;
        restoreButton.FlatAppearance.BorderSize = 0;
        restoreButton.BackColor = Color.FromArgb(42, 65, 97);
        restoreButton.ForeColor = Color.White;
        restoreButton.Font = new Font("Segoe UI", 13F, FontStyle.Bold);
        restoreButton.SetBounds(190, 17, 34, 36);
        restoreButton.Visible = false;
        Controls.Add(restoreButton);

        compactCancelButton.Text = "BATAL";
        compactCancelButton.FlatStyle = FlatStyle.Flat;
        compactCancelButton.FlatAppearance.BorderSize = 0;
        compactCancelButton.BackColor = Color.FromArgb(104, 84, 39);
        compactCancelButton.ForeColor = Color.White;
        compactCancelButton.Font = new Font("Segoe UI", 8F, FontStyle.Bold);
        compactCancelButton.Visible = false;
        Controls.Add(compactCancelButton);
    }

    private static void StyleActionButton(Button button, Color background)
    {
        button.FlatStyle = FlatStyle.Flat;
        button.FlatAppearance.BorderSize = 0;
        button.BackColor = background;
        button.ForeColor = Color.White;
        button.Font = new Font("Segoe UI", 9F, FontStyle.Bold);
        button.Cursor = Cursors.Hand;
    }

    private void SetCompact(bool value)
    {
        if (compact == value || IsDisposed)
            return;

        compact = value;
        ApplyModeSize();
        ClampToWorkArea();
        UpdateButtons();
        SaveLayout();
    }

    private void ApplyModeSize()
    {
        Size = compact
            ? new Size(CompactWidth, CompactHeight)
            : new Size(FullWidth, FullHeight);

        if (headerPanel is not null)
            headerPanel.Visible = !compact;

        foreach (var control in new Control[]
        {
            coinCaptionLabel, coinLabel, userIdLabel, statusLabel, syncLabel
        })
            control.Visible = !compact;

        normalActionLayout.Visible = !compact && !shutdownCountdown && !standbyCountdownActive;
        cancelActionLayout.Visible = !compact && shutdownCountdown;
        compactCoinLabel.Visible = compact;
        restoreButton.Visible = compact && !shutdownCountdown && !standbyCountdownActive;
        compactCancelButton.Visible = compact && shutdownCountdown;
        collapseButton.Visible = !compact && !standbyCountdownActive;

        if (compact)
            LayoutCompactForBounds(Width, Height);
    }

    private void UpdateButtons()
    {
        stopButton.Enabled = !isBusy && sessionDisplayRequested;
        shutdownButton.Enabled = !isBusy && sessionDisplayRequested;
        normalActionLayout.Visible = !compact && !shutdownCountdown && !standbyCountdownActive;
        cancelActionLayout.Visible = !compact && shutdownCountdown;
        compactCancelButton.Visible = compact && shutdownCountdown;
        restoreButton.Visible = compact && !shutdownCountdown && !standbyCountdownActive;
        collapseButton.Visible = !compact && !standbyCountdownActive;

        if (standbyCountdownActive && !sessionDisplayRequested)
        {
            ApplyStandbyPresentationTextOnly();
        }

        if (shutdownCountdown)
        {
            statusLabel.Text = "PC akan mati dalam " + remainingShutdownSeconds + " detik.";
            if (compact)
                compactCoinLabel.Text = coinLabel.Text + " • " + remainingShutdownSeconds + "s";
        }

        if (compact)
            LayoutCompactForBounds(Width, Height);
    }

    private void LayoutCompactForBounds(int width, int height)
    {
        width = Math.Max(1, width);
        height = Math.Max(1, height);
        var horizontalPadding = Math.Min(8, width / 20);
        var verticalPadding = Math.Min(8, height / 10);
        var availableButtonWidth = Math.Max(1, width - horizontalPadding * 2);

        if (standbyCountdownActive && !sessionDisplayRequested && !shutdownCountdown)
        {
            restoreButton.Visible = false;
            compactCancelButton.Visible = false;
            compactCoinLabel.SetBounds(
                horizontalPadding,
                verticalPadding,
                availableButtonWidth,
                Math.Max(1, height - verticalPadding * 2));
        }
        else if (shutdownCountdown)
        {
            var cancelWidth = Math.Min(availableButtonWidth, Math.Clamp(width / 3, 1, 92));
            var cancelHeight = Math.Max(1, Math.Min(34, height - verticalPadding * 2));
            var cancelLeft = Math.Max(0, width - horizontalPadding - cancelWidth);
            compactCancelButton.Text = width < 150 ? "BATAL" : "BATALKAN";
            compactCancelButton.Font = width < 150 ? compactSmallFont : compactMediumFont;
            compactCancelButton.SetBounds(
                cancelLeft,
                Math.Max(0, (height - cancelHeight) / 2),
                cancelWidth,
                cancelHeight);
            compactCancelButton.Visible = true;
            restoreButton.Visible = false;
            var gap = Math.Min(8, Math.Max(0, width / 20));
            var labelWidth = Math.Max(1, cancelLeft - gap - horizontalPadding);
            compactCoinLabel.SetBounds(
                horizontalPadding,
                verticalPadding,
                labelWidth,
                Math.Max(1, height - verticalPadding * 2));
        }
        else
        {
            var buttonSize = Math.Min(availableButtonWidth, Math.Max(1, Math.Min(34, height - verticalPadding * 2)));
            var buttonLeft = Math.Max(0, width - horizontalPadding - buttonSize);
            restoreButton.SetBounds(
                buttonLeft,
                Math.Max(0, (height - buttonSize) / 2),
                buttonSize,
                buttonSize);
            restoreButton.Visible = true;
            compactCancelButton.Visible = false;
            var gap = Math.Min(8, Math.Max(0, width / 20));
            var labelWidth = Math.Max(1, buttonLeft - gap - horizontalPadding);
            compactCoinLabel.SetBounds(
                horizontalPadding,
                verticalPadding,
                labelWidth,
                Math.Max(1, height - verticalPadding * 2));
        }

        compactCoinLabel.Font = width < 150
            ? compactSmallFont
            : width < 190
                ? compactMediumFont
                : compactLargeFont;
        compactCoinLabel.AutoEllipsis = true;
    }

    private void ApplyStandbyPresentationTextOnly()
    {
        SetTextIfChanged(brandLabel, "ANI GAMES READY  •  PC STANDBY");
        SetTextIfChanged(coinCaptionLabel, "AUTO SLEEP DALAM");
        SetTextIfChanged(coinLabel, FormatStandbyCountdown(remainingStandbySeconds));
        SetTextIfChanged(compactCoinLabel, "SLEEP " + FormatStandbyCountdown(remainingStandbySeconds));
        SetTextIfChanged(userIdLabel, "Tidak ada sesi rental aktif");
        SetTextIfChanged(statusLabel, "PC standby • belum ada sesi masuk atau persiapan rental");
        SetTextIfChanged(syncLabel, "Hitung mundur dikelola Windows Agent • 10 menit");
    }

    private void UpdateShutdownCountdown()
    {
        if (!shutdownCountdown)
        {
            countdownTimer.Stop();
            return;
        }

        remainingShutdownSeconds = Math.Max(0, remainingShutdownSeconds - 1);
        statusLabel.Text = remainingShutdownSeconds > 0
            ? "PC akan mati dalam " + remainingShutdownSeconds + " detik."
            : "Shutdown sedang dijalankan.";
        UpdateButtons();
        if (remainingShutdownSeconds == 0)
            countdownTimer.Stop();
    }

    private void BeginDrag(object? sender, MouseEventArgs e)
    {
        if (e.Button != MouseButtons.Left)
            return;
        if (compact && sender is not Label)
            return;
        dragging = true;
        dragOffset = new Point(Cursor.Position.X - Left, Cursor.Position.Y - Top);
    }

    private void ContinueDrag(object? sender, MouseEventArgs e)
    {
        if (!dragging)
            return;
        var cursor = Cursor.Position;
        Location = new Point(cursor.X - dragOffset.X, cursor.Y - dragOffset.Y);
        ClampToWorkArea();
    }

    private void EndDrag(object? sender, MouseEventArgs e)
    {
        if (!dragging)
            return;
        dragging = false;
        SaveLayout();
    }

    private void OnDisplaySettingsChanged(object? sender, EventArgs e)
    {
        if (IsDisposed || !IsHandleCreated)
            return;
        try
        {
            BeginInvoke(new Action(() =>
            {
                ApplyModeSize();
                ClampToWorkArea();
                SaveLayout();
            }));
        }
        catch { }
    }

    private void ClampToWorkArea()
    {
        if (clamping || IsDisposed)
            return;

        clamping = true;
        try
        {
            var screen = Screen.FromRectangle(Bounds);
            var area = screen.WorkingArea;
            var availableWidth = Math.Max(1, area.Width - 12);
            var availableHeight = Math.Max(1, area.Height - 12);

            // Full layout is used only when every control fits. Otherwise switch to
            // compact meter mode, including after resolution/DPI/taskbar changes.
            if (!compact && (availableWidth < FullWidth || availableHeight < FullHeight))
            {
                compact = true;
                // Apply visibility/layout changes as well as the compact flag; without
                // this, a live resolution change leaves hidden-mode controls visible.
                ApplyModeSize();
            }

            var targetWidth = Math.Min(compact ? CompactWidth : FullWidth, availableWidth);
            var targetHeight = Math.Min(compact ? CompactHeight : FullHeight, availableHeight);
            Size = new Size(Math.Max(1, targetWidth), Math.Max(1, targetHeight));
            if (compact)
                LayoutCompactForBounds(Width, Height);

            var maxX = Math.Max(area.Left, area.Right - Width);
            var maxY = Math.Max(area.Top, area.Bottom - Height);
            var x = Math.Clamp(Left, area.Left, maxX);
            var y = Math.Clamp(Top, area.Top, maxY);
            if (x != Left || y != Top)
                Location = new Point(x, y);
        }
        finally
        {
            clamping = false;
        }
    }

    private void LoadLayout()
    {
        try
        {
            if (!File.Exists(layoutPath))
            {
                var work = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1280, 720);
                Location = new Point(
                    Math.Max(work.Left + 8, work.Right - Width - 24),
                    Math.Max(work.Top + 8, work.Bottom - Height - 24));
                return;
            }

            var json = File.ReadAllText(layoutPath);
            var state = JsonSerializer.Deserialize<PanelLayout>(json);
            if (state is null)
                return;

            compact = state.Compact;
            ApplyModeSize();

            var screen = Screen.AllScreens.FirstOrDefault(x =>
                string.Equals(x.DeviceName, state.ScreenDeviceName, StringComparison.OrdinalIgnoreCase))
                ?? Screen.PrimaryScreen
                ?? Screen.AllScreens[0];
            var area = screen.WorkingArea;
            var xRange = Math.Max(0, area.Width - Width);
            var yRange = Math.Max(0, area.Height - Height);
            Location = new Point(
                area.Left + (int)Math.Round(Math.Clamp(state.XRatio, 0d, 1d) * xRange),
                area.Top + (int)Math.Round(Math.Clamp(state.YRatio, 0d, 1d) * yRange));
        }
        catch
        {
            // A corrupt/stale layout never prevents the Agent or session panel from opening.
        }
    }

    private void SaveLayout()
    {
        if (IsDisposed || !IsHandleCreated)
            return;

        try
        {
            var screen = Screen.FromRectangle(Bounds);
            var area = screen.WorkingArea;
            var xRange = Math.Max(1, area.Width - Width);
            var yRange = Math.Max(1, area.Height - Height);
            var state = new PanelLayout(
                screen.DeviceName,
                Math.Clamp((double)(Left - area.Left) / xRange, 0d, 1d),
                Math.Clamp((double)(Top - area.Top) / yRange, 0d, 1d),
                compact);

            var directory = Path.GetDirectoryName(layoutPath)!;
            Directory.CreateDirectory(directory);
            var temporary = layoutPath + ".tmp";
            File.WriteAllText(temporary, JsonSerializer.Serialize(state));
            File.Move(temporary, layoutPath, true);
        }
        catch
        {
            // Layout persistence is optional and must not affect session controls.
        }
    }

    private sealed record PanelLayout(
        string ScreenDeviceName,
        double XRatio,
        double YRatio,
        bool Compact);
}
