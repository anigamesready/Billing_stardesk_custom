using System.Drawing;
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
    private readonly System.Windows.Forms.Timer countdownTimer = new();
    private readonly string layoutPath;
    private bool compact;
    private bool dragging;
    private bool clamping;
    private bool isBusy;
    private bool shutdownCountdown;
    private int remainingShutdownSeconds;
    private Point dragOffset;
    private Panel? headerPanel;

    public event EventHandler? StopRequested;
    public event EventHandler? ShutdownRequested;
    public event EventHandler? CancelShutdownRequested;

    public bool IsShutdownCountdownActive => shutdownCountdown;

    public FloatingCoinPanelForm()
    {
        Text = "Ani Games Ready Coin Meter";
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        TopMost = true;
        BackColor = Color.FromArgb(12, 22, 42);
        ForeColor = Color.FromArgb(241, 247, 255);
        Font = new Font("Segoe UI", 9F, FontStyle.Regular);
        MinimumSize = new Size(CompactWidth, CompactHeight);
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
        collapseButton.Click += (_, _) => SetCompact(true);
        restoreButton.Click += (_, _) => SetCompact(false);

        countdownTimer.Interval = 1000;
        countdownTimer.Tick += (_, _) => UpdateShutdownCountdown();

        Shown += (_, _) =>
        {
            LoadLayout();
            ApplyModeSize();
            ClampToWorkArea();
            TopMost = true;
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
        };
    }

    protected override bool ShowWithoutActivation => true;

    protected override CreateParams CreateParams
    {
        get
        {
            const int WsExToolWindow = 0x00000080;
            const int WsExTopMost = 0x00000008;
            const int WsExNoActivate = 0x08000000;
            var cp = base.CreateParams;
            cp.ExStyle |= WsExToolWindow | WsExTopMost | WsExNoActivate;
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

        if (!Visible)
            Show();
        if (WindowState == FormWindowState.Minimized)
            WindowState = FormWindowState.Normal;

        TopMost = true;
        ApplyModeSize();
        ClampToWorkArea();
        BringToFront();
    }

    public void HideForSession()
    {
        if (IsDisposed)
            return;
        countdownTimer.Stop();
        shutdownCountdown = false;
        Hide();
    }

    public void UpdateSession(
        decimal? balance,
        DateTimeOffset? balanceUpdatedUtc,
        string status,
        string? userId)
    {
        if (IsDisposed)
            return;

        var balanceText = balance.HasValue
            ? balance.Value.ToString("N2", CultureInfo.GetCultureInfo("id-ID")) + " Coin"
            : "Menunggu data Coin";

        coinLabel.Text = balanceText;
        compactCoinLabel.Text = balanceText;
        userIdLabel.Text = string.IsNullOrWhiteSpace(userId)
            ? "User ID: belum tersedia dari data sesi Agent"
            : "User ID: " + userId.Trim();
        statusLabel.Text = status;

        if (!balanceUpdatedUtc.HasValue)
        {
            syncLabel.Text = "Menunggu pulse database.";
        }
        else
        {
            var age = DateTimeOffset.UtcNow - balanceUpdatedUtc.Value;
            syncLabel.Text = age <= TimeSpan.FromSeconds(35)
                ? "Coin tersinkron • data DB terbaru"
                : "Koneksi tertunda • meter menampilkan data terakhir";
        }

        if (compact)
            compactCoinLabel.Text = balanceText;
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

        if (compact)
        {
            compact = false;
            ApplyModeSize();
            ClampToWorkArea();
        }
        shutdownCountdown = true;
        remainingShutdownSeconds = Math.Clamp(seconds, 1, 60);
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

        stopButton.Text = "STOP SESI";
        stopButton.SetBounds(16, 190, 155, 42);
        StyleActionButton(stopButton, Color.FromArgb(172, 59, 72));
        Controls.Add(stopButton);

        shutdownButton.Text = "SHUTDOWN";
        shutdownButton.SetBounds(185, 190, 159, 42);
        StyleActionButton(shutdownButton, Color.FromArgb(42, 89, 139));
        Controls.Add(shutdownButton);

        cancelShutdownButton.Text = "BATALKAN SHUTDOWN";
        cancelShutdownButton.SetBounds(16, 190, 328, 42);
        StyleActionButton(cancelShutdownButton, Color.FromArgb(104, 84, 39));
        cancelShutdownButton.Visible = false;
        Controls.Add(cancelShutdownButton);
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
            coinCaptionLabel, coinLabel, userIdLabel, statusLabel, syncLabel,
            stopButton, shutdownButton, cancelShutdownButton
        })
            control.Visible = !compact;

        compactCoinLabel.Visible = compact;
        restoreButton.Visible = compact;
        collapseButton.Visible = !compact;
    }

    private void UpdateButtons()
    {
        stopButton.Enabled = !isBusy;
        shutdownButton.Enabled = !isBusy;
        cancelShutdownButton.Visible = shutdownCountdown && !compact;
        shutdownButton.Visible = !shutdownCountdown && !compact;
        stopButton.Visible = !shutdownCountdown && !compact;

        if (shutdownCountdown)
        {
            statusLabel.Text = "PC akan mati dalam " + remainingShutdownSeconds + " detik.";
            cancelShutdownButton.Visible = !compact;
            if (compact)
                compactCoinLabel.Text = compactCoinLabel.Text + " • " + remainingShutdownSeconds + "s";
        }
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
            var width = Math.Min(Width, Math.Max(180, area.Width - 12));
            var height = Math.Min(Height, Math.Max(60, area.Height - 12));
            if (width != Width || height != Height)
                Size = new Size(width, height);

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
