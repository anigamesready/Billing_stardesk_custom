using System.Diagnostics;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Automation;
using System.Windows.Forms;

namespace AniGamesReady.Agent.Tray;

public enum StarDeskPageKind
{
    LoadingOrUnknown,
    RemoteAccessWrongPage,
    RemoteSupportCollapsed,
    StartSessionReady
}

public sealed record StarDeskCaptureSnapshot(
    string DeviceId,
    string VerificationCode,
    string WindowTitle,
    bool RemoteSessionStateKnown = false,
    bool RemoteSessionActive = false,
    string Diagnostics = "",
    string InviteUrl = "",
    bool WindowHiddenOrMinimized = false,
    IntPtr WindowHandle = default,
    bool CopyPairParsed = false,
    bool ExternalControlPresent = false,
    string RemoteSessionStateSource = "",
    bool StartSessionPageVerified = false,
    bool WindowMinimized = false,
    StarDeskPageKind PageKind = StarDeskPageKind.LoadingOrUnknown);

public static class StarDeskUiCapture
{
    private const int SwMinimize = 6;
    private const int SwRestore = 9;
    private const int SwShowNoActivate = 4;
    private static readonly IntPtr HwndTop = new(-1); // HWND_TOPMOST while StarDesk is under Agent standby/monitor control.
    private const uint SwpNoSize = 0x0001, SwpNoMove = 0x0002, SwpShowWindow = 0x0040, SwpNoActivate = 0x0010;
    private const double SidebarMaxLeftRatio = 0.28;
    private static readonly Regex DeviceValueRegex = new(
        @"(?<!\d)(\d{3}(?:[\s-]+\d{3}){2,3}|\d{9})(?!\d)",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex DeviceLabelRegex = new(
        @"(?im)^\s*Device\s*ID\s*:\s*([0-9][0-9\s-]{7,19})\s*$",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex InviteUrlLabelRegex = new(
        @"(?im)^\s*Click the link to initiate directly\s*:\s*(https://app\.stardesk\.net/invite/[A-Za-z0-9_-]{20,256}(?:\?lang=[A-Za-z]{2}(?:-[A-Za-z]{2})?)?)\s*$",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex CodeValueRegex = new(
        @"(?<![A-Z0-9])[A-Z0-9]{8}(?![A-Z0-9])",
        RegexOptions.Compiled | RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    private static readonly Regex LabelledCodeRegex = new(
        @"(?i)\b(?:verification|verify|security)\s*code\b[\s:=：-]*([A-Z0-9]{8})",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex LocalizedLabelledCodeRegex = new(
        @"(?i)\bkode\s*verifikasi\b[\s:=：-]*([A-Z0-9]{8})",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex ExactCodeLineRegex = new(
        @"^\s*([A-Z0-9]{8})\s*$",
        RegexOptions.Compiled | RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    private sealed record AccessibleText(string Text, Rectangle Bounds, bool IsButton = false, bool IsEnabled = false);
    private sealed record WindowInfo(
        IntPtr Handle, int ProcessId, string ProcessName, string Title,
        bool WasVisible, bool WasMinimized, long Area, bool IsMainWindow);
    private sealed record CopyCaptureResult(
        string Text, bool ButtonFound, bool ActionInvoked,
        bool ClipboardChanged, bool PairParsed, string Action);
    private delegate bool EnumWindowsCallback(IntPtr hwnd, IntPtr lParam);

    private static readonly object CopyAttemptLock = new();
    private static DateTime lastCopyAttemptUtc = DateTime.MinValue;
    private static readonly TimeSpan AutoCopyCooldown = TimeSpan.FromSeconds(25);
    private static readonly object OcrAttemptLock = new();
    private static DateTime lastOcrAttemptUtc = DateTime.MinValue;
    private static readonly TimeSpan AutoOcrCooldown = TimeSpan.FromSeconds(6);
    private static readonly object NavBackoffLock = new();
    private static DateTime lastNavFailedCycleUtc = DateTime.MinValue;
    private static int consecutiveNavFailedCycles;

    private static readonly HashSet<string> NonCodes = new(StringComparer.OrdinalIgnoreCase)
    {
        "STARDESK", "KARAKTER", "COPY", "COPIED", "REFRESH", "DEVICE", "DEVICEID",
        "STARDESKDEVICEID", "VERIFICATION", "VERIFICATIONCODE", "VERIFYCODE",
        "CODE", "SECURITYCODE", "REMOTE", "ASSIST", "SUPPORT", "START", "STOP",
        "CLOSE", "OPEN", "SHARE", "CUSTOM", "CUSTOMCODE", "CUSTOMCODEONLY",
        "ONLY", "SET", "USEBOTH", "USEBOTHCODES", "TEMPORARY"
    };

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X;
        public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeWindowPlacement
    {
        public int Length;
        public int Flags;
        public int ShowCommand;
        public NativePoint MinPosition;
        public NativePoint MaxPosition;
        public NativeRect NormalPosition;
    }

    private const uint WmMouseMove = 0x0200, WmLButtonDown = 0x0201, WmLButtonUp = 0x0202;
    private const uint MouseLeftDown = 0x0002, MouseLeftUp = 0x0004;

    [DllImport("user32.dll")]
    private static extern bool ScreenToClient(IntPtr hwnd, ref NativePoint point);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool PostMessage(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")]
    private static extern IntPtr WindowFromPoint(NativePoint point);
    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out NativePoint point);
    [DllImport("user32.dll")]
    private static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")]
    private static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extraInfo);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsCallback callback, IntPtr lParam);
    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int maxCount);
    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")]
    private static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")]
    private static extern bool ShowWindowAsync(IntPtr hwnd, int command);
    [DllImport("user32.dll")]
    private static extern bool BringWindowToTop(IntPtr hwnd);
    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowPos(IntPtr hwnd, IntPtr insertAfter,
        int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(IntPtr hwnd, out NativeRect rect);
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool GetWindowPlacement(
        IntPtr hwnd, ref NativeWindowPlacement placement);
    [DllImport("user32.dll")]
    private static extern uint GetClipboardSequenceNumber();

    public static StarDeskCaptureSnapshot Read() => ReadPartial(forceCopy: true);

    public static StarDeskCaptureSnapshot ReadPartial(
        bool forceCopy = false,
        bool allowCopy = true,
        bool refreshInviteLink = false,
        bool ensureRemoteSupportPage = false,
        bool allowOcr = true,
        bool allowNavigationWhenStateUnknown = false)
    {
        var windows = FindStarDeskWindows(out var helperProcessesIgnored);
        if (windows.Count == 0)
            return new StarDeskCaptureSnapshot(
                "", "", "StarDesk",
                Diagnostics: "Proses utama StarDesk tidak ditemukan; helper USB/Monitor diabaikan=" +
                    helperProcessesIgnored + ". Pastikan StarDesk Desktop masih berjalan.");

        StarDeskCaptureSnapshot? best = null;
        var bestScore = long.MinValue;
        var windowFailures = 0;

        // Inspect each top-level StarDesk window. Never stop at the first partial
        // text node: the first handle may be a helper/dialog window, not the main app.
        foreach (var window in windows)
        {
            try
            {
                // Restore only the exact StarDesk desktop UI in the background.
                // Never foreground it or interact with the separate Server/Service process.
                var recovery = "not-needed";
                var wasHiddenOrMinimized = !window.WasVisible || window.WasMinimized;
                var explicitIdleNavigation = ensureRemoteSupportPage;

                // Never show, restore, move, or activate StarDesk from the Agent.
                // Passive UI Automation reads are read-only; clipboard/OCR/navigation
                // are skipped for hidden or minimized windows.
                if (wasHiddenOrMinimized)
                    recovery = "hidden-or-minimized; passive-read-only";

                var root = AutomationElement.FromHandle(window.Handle);
                var nodes = CollectAccessibleText(root);
                var session = DetectRemoteSession(nodes);
                var sessionStateSource = session.Known ? "uia" : "";
                var startSessionPageVerified = false;
                // A row-level Disconnect control is evidence of a possible external
                // controller even when StarDesk's status sentence is unavailable to UIA.
                // The DB must authorize this before the Agent treats it as a valid session.
                var externalControlPresent = HasExternalControlButton(nodes);
                var pageKind = ClassifyPage(nodes);
                var guardedUnknownBootstrap = allowNavigationWhenStateUnknown && !session.Known;
                var staleRemoteAccessBannerBypass = allowNavigationWhenStateUnknown &&
                    pageKind == StarDeskPageKind.RemoteAccessWrongPage &&
                    !externalControlPresent;
                var navigationAuthorizedByUi = session.Known && !session.Active;
                var canNavigateToStartSession =
                    (navigationAuthorizedByUi || guardedUnknownBootstrap) ||
                    staleRemoteAccessBannerBypass;
                if (explicitIdleNavigation && !wasHiddenOrMinimized &&
                    canNavigateToStartSession)
                {
                    // The UNKNOWN path is navigation-only and is enabled by the caller
                    // only after a fresh Service cache proves DB host_state=idle,
                    // no active Coin session and no pending STOP. ACTIVE always wins.
                    // StarDesk may start on any page (for example the Remote Access
                    // device list). Expanding "Remote Support" only reveals the menu;
                    // it does not change the page, so "Start Session" must be clicked
                    // even while the Remote Support page is not visible yet.
                    if (!IsStartSessionPage(root, nodes))
                    {
                        nodes = NavigateToStartSession(window.Handle, root, nodes, out var navigation, staleRemoteAccessBannerBypass);
                        recovery += ";" + navigation;
                        var pageSession = DetectRemoteSession(nodes);
                        session = pageSession;
                        sessionStateSource = pageSession.Known ? "uia" : "";
                        externalControlPresent = HasExternalControlButton(nodes);
                        pageKind = ClassifyPage(nodes);
                    }

                    startSessionPageVerified = !wasHiddenOrMinimized &&
                        IsStartSessionPage(root, nodes);
                }
                else
                {
                    startSessionPageVerified = !wasHiddenOrMinimized &&
                        IsStartSessionPage(root, nodes);
                }
                var deviceId = FindDeviceId(nodes);
                var verificationCode = FindVerificationCode(nodes);
                var inviteUrl = FindInviteUrl(nodes);
                CopyCaptureResult copy = new("", false, false, false, false, "not-needed");
                if (allowCopy && !wasHiddenOrMinimized && session.Known && !session.Active &&
                    startSessionPageVerified &&
                    (forceCopy || refreshInviteLink || string.IsNullOrWhiteSpace(deviceId) ||
                    string.IsNullOrWhiteSpace(verificationCode) ||
                    string.IsNullOrWhiteSpace(inviteUrl)))
                {
                    if (ShouldAttemptCopy(forceCopy || refreshInviteLink))
                    {
                        copy = TryInvokeCopyAndReadClipboard(root);
                        if (copy.PairParsed &&
                            TryParseCopiedCredentials(copy.Text, out var copiedId, out var copiedCode, out var copiedInviteUrl))
                        {
                            // The StarDesk Copy & Share result is an authoritative pair.
                            deviceId = copiedId;
                            verificationCode = copiedCode;
                            inviteUrl = copiedInviteUrl;
                        }
                    }
                    else
                    {
                        copy = new CopyCaptureResult("", false, false, false, false, "cooldown");
                    }
                }

                var ocr = new StarDeskOcrResult("", "", false, false, false, "not-needed");
                if (allowOcr &&
                    (string.IsNullOrWhiteSpace(deviceId) ||
                     string.IsNullOrWhiteSpace(verificationCode) ||
                     !session.Known))
                {
                    if (ShouldAttemptOcr(forceCopy))
                    {
                        // PrintWindow reads the saved normal bounds of a minimized window;
                        // it does not restore, foreground, or interact with StarDesk.
                        ocr = StarDeskScreenOcr.Read(window.Handle);

                        if ((string.IsNullOrWhiteSpace(deviceId) ||
                             string.IsNullOrWhiteSpace(verificationCode)) &&
                            !string.IsNullOrWhiteSpace(ocr.DeviceId) &&
                            !string.IsNullOrWhiteSpace(ocr.VerificationCode))
                        {
                            deviceId = ocr.DeviceId;
                            verificationCode = ocr.VerificationCode;
                        }

                        // A recognized page is not proof that the session is idle.
                        // Only explicit OCR status text may resolve an unknown state.
                        if (!session.Known && ocr.RemoteSessionStateKnown)
                        {
                            session = (true, ocr.RemoteSessionActive);
                            sessionStateSource = "ocr";
                        }
                    }
                    else
                    {
                        ocr = new StarDeskOcrResult("", "", false, false, false,
                            wasHiddenOrMinimized ? "hidden/minimized; OCR skipped" : "cooldown");
                    }
                }

                recovery += ";page=" + pageKind + ";start-session-page-verified=" +
                    (startSessionPageVerified ? "true" : "false");
                var diagnostics = BuildDiagnostics(
                    windows.Count, window, nodes.Count, deviceId, verificationCode, copy, ocr, recovery);
                var candidate = new StarDeskCaptureSnapshot(
                    deviceId, verificationCode, window.Title,
                    session.Known, session.Active, diagnostics, inviteUrl, wasHiddenOrMinimized, window.Handle,
                    copy.PairParsed, externalControlPresent, sessionStateSource,
                    startSessionPageVerified, window.WasMinimized, pageKind);

                if (!string.IsNullOrWhiteSpace(deviceId) &&
                    !string.IsNullOrWhiteSpace(verificationCode) &&
                    !string.IsNullOrWhiteSpace(inviteUrl))
                    return candidate;

                var score = (string.IsNullOrWhiteSpace(deviceId) ? 0 : 100_000_000L) +
                            (string.IsNullOrWhiteSpace(verificationCode) ? 0 : 10_000_000L) +
                            window.Area;
                if (score > bestScore)
                {
                    best = candidate;
                    bestScore = score;
                }
            }
            catch (Exception ex)
            {
                windowFailures++;
                var diagnostics = $"Jendela ditemukan={windows.Count}; UI Automation gagal={ex.GetType().Name}.";
                var failed = new StarDeskCaptureSnapshot(
                    "", "", window.Title, Diagnostics: diagnostics);
                if (best is null)
                    best = failed;
            }
        }

        if (best is not null)
        {
            var suffix = windowFailures > 0
                ? $" Sebagian jendela gagal dibaca={windowFailures}."
                : "";
            return best with { Diagnostics = best.Diagnostics + suffix };
        }

        return new StarDeskCaptureSnapshot(
            "", "", "StarDesk",
            Diagnostics: "Jendela StarDesk ada, tetapi pohon aksesibilitas tidak mengembalikan elemen yang bisa dibaca.");
    }

    public static IntPtr FindBestMainWindowHandle()
    {
        var windows = FindStarDeskWindows(out _);
        return windows.FirstOrDefault(x => x.IsMainWindow)?.Handle
            ?? windows.FirstOrDefault()?.Handle
            ?? IntPtr.Zero;
    }

    public static bool TryGetCloseButtonBounds(IntPtr hwnd, out Rectangle bounds)
    {
        bounds = Rectangle.Empty;
        if (hwnd == IntPtr.Zero)
            return false;

        try
        {
            var root = AutomationElement.FromHandle(hwnd);
            var descendants = root.FindAll(
                TreeScope.Descendants,
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button));
            if (!GetWindowRect(hwnd, out var windowRect))
                return false;

            var right = windowRect.Right;
            var top = windowRect.Top;
            var closeNames = new HashSet<string>(StringComparer.Ordinal)
            {
                "close", "closewindow", "closeapplication", "tutup"
            };

            for (var i = 0; i < Math.Min(descendants.Count, 6000); i++)
            {
                try
                {
                    var element = descendants[i];
                    var name = Normalize(element.Current.Name ?? "");
                    if (!closeNames.Contains(name))
                        continue;

                    var rect = element.Current.BoundingRectangle;
                    if (double.IsNaN(rect.Left) || double.IsNaN(rect.Top) ||
                        double.IsNaN(rect.Right) || double.IsNaN(rect.Bottom) ||
                        double.IsInfinity(rect.Left) || double.IsInfinity(rect.Top) ||
                        double.IsInfinity(rect.Right) || double.IsInfinity(rect.Bottom))
                        continue;

                    var candidate = Rectangle.FromLTRB(
                        (int)Math.Round(rect.Left), (int)Math.Round(rect.Top),
                        (int)Math.Round(rect.Right), (int)Math.Round(rect.Bottom));
                    if (candidate.Width is < 12 or > 90 ||
                        candidate.Height is < 12 or > 80 ||
                        candidate.Right < right - 110 ||
                        candidate.Right > right + 8 ||
                        candidate.Top < top - 8 ||
                        candidate.Top > top + 90)
                        continue;

                    bounds = candidate;
                    return true;
                }
                catch { }
            }

            // Some StarDesk builds render the top-right close glyph without a
            // UIA AccessibleName. Use a tiny, fixed titlebar region only after
            // verifying this HWND belongs to the actual StarDesk process.
            GetWindowThreadProcessId(hwnd, out var processId);
            using (var process = Process.GetProcessById((int)processId))
            {
                if (processId > 0 &&
                    string.Equals(process.ProcessName, "StarDesk", StringComparison.OrdinalIgnoreCase))
                {
                    var width = windowRect.Right - windowRect.Left;
                    var height = windowRect.Bottom - windowRect.Top;
                    if (width >= 420 && height >= 280)
                    {
                        bounds = new Rectangle(windowRect.Right - 48, windowRect.Top + 2, 44, 46);
                        return true;
                    }
                }
            }
        }
        catch { }

        return false;
    }

    private static List<WindowInfo> FindStarDeskWindows(out int helperProcessesIgnored)
    {
        helperProcessesIgnored = 0;
        var mainProcesses = new Dictionary<int, (string Name, IntPtr MainHandle)>();

        // Query only the exact host process. Process.GetProcesses() used to walk
        // every game, launcher, anti-cheat and overlay process on the PC on each
        // UIA probe; this is unnecessary because the host window is StarDesk.exe.
        foreach (var process in Process.GetProcessesByName("StarDesk"))
        {
            try
            {
                mainProcesses[process.Id] = ("StarDesk", process.MainWindowHandle);
            }
            catch { }
            finally { process.Dispose(); }
        }

        var windows = new Dictionary<IntPtr, WindowInfo>();
        foreach (var process in mainProcesses)
        {
            if (process.Value.MainHandle != IntPtr.Zero)
                AddMainWindowCandidate(
                    process.Value.MainHandle, process.Key, process.Value.Name,
                    true, windows);
        }

        EnumWindows((hwnd, _) =>
        {
            try
            {
                GetWindowThreadProcessId(hwnd, out var rawPid);
                var pid = unchecked((int)rawPid);
                if (!mainProcesses.TryGetValue(pid, out var info))
                    return true;

                AddMainWindowCandidate(
                    hwnd, pid, info.Name, hwnd == info.MainHandle, windows);
            }
            catch { }
            return true;
        }, IntPtr.Zero);

        return windows.Values
            .OrderByDescending(x => x.IsMainWindow)
            .ThenByDescending(x => x.Title.Equals("StarDesk", StringComparison.OrdinalIgnoreCase))
            .ThenByDescending(x => x.WasVisible)
            .ThenByDescending(x => x.Area)
            .ToList();
    }

    private static bool IsStarDeskMainProcess(string processName) =>
        string.Equals((processName ?? "").Trim(), "StarDesk",
            StringComparison.OrdinalIgnoreCase);

    private static bool IsStarDeskUiWindowTitle(string title)
    {
        var normalized = Normalize(title ?? "");
        return normalized.Contains("stardesk", StringComparison.Ordinal) &&
               !normalized.Equals("hiddenwindow", StringComparison.Ordinal);
    }

    private static void AddMainWindowCandidate(
        IntPtr hwnd, int processId, string processName,
        bool isMainWindow, IDictionary<IntPtr, WindowInfo> windows)
    {
        if (hwnd == IntPtr.Zero)
            return;

        var title = GetWindowTitle(hwnd);
        if (Normalize(title).Equals("hiddenwindow", StringComparison.Ordinal))
            return;

        // When the app is tray-hidden and MainWindowHandle is unavailable,
        // accept only a StarDesk-titled window from the exact StarDesk process.
        // The process is already restricted to the exact StarDesk.exe PID. Some
        // StarDesk builds expose a blank-title main HWND after minimizing/restore.
        // Reject unrelated titled windows, but do not reject a blank-title HWND merely
        // because Windows currently reports it as visible or minimized.
        if (!isMainWindow && !IsStarDeskUiWindowTitle(title) &&
            !string.IsNullOrWhiteSpace(title))
            return;

        var hasBounds = GetWindowRect(hwnd, out var rect);

        // A minimized window may expose only its small taskbar/icon rectangle.
        // For hidden or minimized StarDesk UI, prefer the restored rectangle kept
        // by Windows so the main app is not rejected by the minimum-size filter.
        if (!IsWindowVisible(hwnd) || IsIconic(hwnd))
        {
            var placement = new NativeWindowPlacement
            {
                Length = Marshal.SizeOf<NativeWindowPlacement>()
            };
            if (GetWindowPlacement(hwnd, ref placement))
            {
                var normalWidth = placement.NormalPosition.Right - placement.NormalPosition.Left;
                var normalHeight = placement.NormalPosition.Bottom - placement.NormalPosition.Top;
                if (normalWidth >= 320 && normalHeight >= 220)
                {
                    rect = placement.NormalPosition;
                    hasBounds = true;
                }
            }
        }

        if (!hasBounds)
            return;

        var width = Math.Max(0, rect.Right - rect.Left);
        var height = Math.Max(0, rect.Bottom - rect.Top);
        if (width < 320 || height < 220)
            return;

        windows[hwnd] = new WindowInfo(
            hwnd, processId, processName, title,
            IsWindowVisible(hwnd), IsIconic(hwnd),
            (long)width * height, isMainWindow);
    }

    private static string GetWindowTitle(IntPtr hwnd)
    {
        var builder = new StringBuilder(512);
        var length = GetWindowText(hwnd, builder, builder.Capacity);
        return length > 0 ? builder.ToString(0, length) : "";
    }

    private static bool IsRemoteSupportPage(IReadOnlyList<AccessibleText> nodes)
    {
        var normalized = Normalize(string.Join("\n", nodes.Select(x => x.Text)));
        return normalized.Contains("remotesupport", StringComparison.Ordinal) &&
               normalized.Contains("thisdevice", StringComparison.Ordinal) &&
               normalized.Contains("verificationmethod", StringComparison.Ordinal);
    }

    private static StarDeskPageKind ClassifyPage(IReadOnlyList<AccessibleText> nodes)
    {
        var normalized = Normalize(string.Join("\n", nodes.Select(x => x.Text)));
        if (string.IsNullOrEmpty(normalized))
            return StarDeskPageKind.LoadingOrUnknown;

        var hasRemoteSupport = normalized.Contains("remotesupport", StringComparison.Ordinal);
        var hasThisDevice = normalized.Contains("thisdevice", StringComparison.Ordinal);
        var hasDeviceId = normalized.Contains("deviceid", StringComparison.Ordinal);
        var hasVerification = normalized.Contains("verificationmethod", StringComparison.Ordinal);
        var hasPartnerPanel = normalized.Contains("controlpartnersdevice", StringComparison.Ordinal) ||
                              normalized.Contains("partnerdeviceid", StringComparison.Ordinal);
        var hasStartSession = normalized.Contains("startsession", StringComparison.Ordinal);

        if (hasRemoteSupport && hasThisDevice && (hasVerification || hasDeviceId) &&
            (hasPartnerPanel || hasStartSession))
            return StarDeskPageKind.StartSessionReady;

        var looksLikeRemoteAccess =
            normalized.Contains("connectdesktop", StringComparison.Ordinal) ||
            normalized.Contains("quicklaunch", StringComparison.Ordinal) ||
            normalized.Contains("wakeonlan", StringComparison.Ordinal) ||
            normalized.Contains("alldevices", StringComparison.Ordinal) ||
            normalized.Contains("favoritedevice", StringComparison.Ordinal);
        if (looksLikeRemoteAccess)
            return StarDeskPageKind.RemoteAccessWrongPage;

        if (hasRemoteSupport && !hasStartSession)
            return StarDeskPageKind.RemoteSupportCollapsed;

        return StarDeskPageKind.LoadingOrUnknown;
    }

    private static bool IsNavigationInBackoff()
    {
        lock (NavBackoffLock)
        {
            if (consecutiveNavFailedCycles <= 0)
                return false;
            var waitSeconds = Math.Min(120, 10 * (1 << Math.Min(consecutiveNavFailedCycles - 1, 3)));
            return DateTime.UtcNow - lastNavFailedCycleUtc < TimeSpan.FromSeconds(waitSeconds);
        }
    }

    private static void ResetNavigationBackoff()
    {
        lock (NavBackoffLock)
        {
            consecutiveNavFailedCycles = 0;
            lastNavFailedCycleUtc = DateTime.MinValue;
        }
    }

    private static int RecordNavigationFailureCycle()
    {
        lock (NavBackoffLock)
        {
            consecutiveNavFailedCycles++;
            lastNavFailedCycleUtc = DateTime.UtcNow;
            return consecutiveNavFailedCycles;
        }
    }

    // Clicks Remote Support > Start Session from whatever page StarDesk shows and
    // verifies the page body afterwards. The caller has already proven from the DB
    // that no rental/STOP is pending.
    private static List<AccessibleText> NavigateToStartSession(
        IntPtr hwnd,
        AutomationElement root,
        List<AccessibleText> nodes,
        out string result,
        bool allowStaleBannerNavigation = false)
    {
        var initialKind = ClassifyPage(nodes);
        if (IsStartSessionPage(root, nodes))
        {
            ResetNavigationBackoff();
            result = "navigation=already-start-session";
            return nodes;
        }

        if (IsNavigationInBackoff())
        {
            result = "navigation=backoff-from-" + initialKind;
            return nodes;
        }

        var steps = new List<string>(8) { "from=" + initialKind };
        var verified = false;
        for (var attempt = 1; attempt <= 3; attempt++)
        {
            // A renter who connects on the actual Remote Support screen always wins.
            // A stale banner on the Remote Access page is bypassed only when the DB
            // has already confirmed idle and no Disconnect button is present.
            var current = DetectRemoteSession(nodes);
            var currentKind = ClassifyPage(nodes);
            var allowBypassCurrent = allowStaleBannerNavigation &&
                currentKind == StarDeskPageKind.RemoteAccessWrongPage &&
                !HasExternalControlButton(nodes);
            if (current.Known && current.Active && !allowBypassCurrent)
                break;

            // Tier 1-2 use non-intrusive UIA/window messages; Tier 3 uses left-sidebar OCR;
            // Tier 4 moves the real cursor only on the final attempt and only over StarDesk.
            var step = TryActivateMenuItem(hwnd, root, "Start Session", attempt);
            if (step == "not-found")
            {
                steps.Add("remote-support:" + TryActivateMenuItem(hwnd, root, "Remote Support", attempt));
                Thread.Sleep(400);
                step = TryActivateMenuItem(hwnd, root, "Start Session", attempt);
            }
            steps.Add("start-session:" + step);

            nodes = WaitForStartSessionPage(root);
            if (IsStartSessionPage(root, nodes))
            {
                verified = true;
                steps.Add("verified");
                break;
            }
        }

        if (verified)
        {
            ResetNavigationBackoff();
        }
        else
        {
            var failures = RecordNavigationFailureCycle();
            steps.Add("failed-cycles=" + failures);
        }

        result = "navigation=" + string.Join(",", steps);
        return nodes;
    }

    private static string TryActivateMenuItem(
        IntPtr hwnd, AutomationElement root, string label, int attempt)
    {
        var hasWindowRect = GetWindowRect(hwnd, out var winRect);
        var maxSidebarX = hasWindowRect
            ? winRect.Left + (winRect.Right - winRect.Left) * SidebarMaxLeftRatio
            : double.MaxValue;

        AutomationElement? element = null;
        var leftMost = double.MaxValue;
        try
        {
            var matches = root.FindAll(
                TreeScope.Descendants,
                new PropertyCondition(
                    AutomationElement.NameProperty, label, PropertyConditionFlags.IgnoreCase));
            for (var i = 0; i < matches.Count; i++)
            {
                try
                {
                    var info = matches[i].Current;
                    if (!info.IsEnabled || info.IsOffscreen || info.BoundingRectangle.IsEmpty)
                        continue;
                    // Restrict to the left sidebar (<= 28% width) so page headers are never clicked.
                    if (info.BoundingRectangle.Left > maxSidebarX)
                        continue;
                    if (info.BoundingRectangle.Left < leftMost)
                    {
                        leftMost = info.BoundingRectangle.Left;
                        element = matches[i];
                    }
                }
                catch { }
            }
        }
        catch { return "uia-query-failed"; }

        if (element is null)
        {
            // Tier 3 fallback: left-sidebar OCR (0..24% width) when UIA does not expose sidebar items.
            var ocrPoint = StarDeskScreenOcr.FindSidebarLabelCenter(hwnd, label);
            if (!ocrPoint.HasValue)
                return "not-found";

            var ocrNativePoint = new NativePoint { X = ocrPoint.Value.X, Y = ocrPoint.Value.Y };
            return attempt < 3
                ? "ocr-" + PostClick(hwnd, ocrNativePoint)
                : "ocr-" + RealClick(hwnd, ocrNativePoint);
        }

        try
        {
            if (attempt == 1)
            {
                // Some builds expose only a text label; the clickable row is a parent.
                var node = element;
                for (var depth = 0; node is not null && depth < 3; depth++)
                {
                    if (node.Current.ControlType == ControlType.Window)
                        break;
                    if (node.TryGetCurrentPattern(ExpandCollapsePattern.Pattern, out var expandObject) &&
                        expandObject is ExpandCollapsePattern expand &&
                        label.Equals("Remote Support", StringComparison.OrdinalIgnoreCase))
                    {
                        if (expand.Current.ExpandCollapseState == ExpandCollapseState.Collapsed)
                            expand.Expand();
                        return "expanded";
                    }
                    if (node.TryGetCurrentPattern(SelectionItemPattern.Pattern, out var selectObject) &&
                        selectObject is SelectionItemPattern selection)
                    {
                        selection.Select();
                        return "selected";
                    }
                    if (node.TryGetCurrentPattern(InvokePattern.Pattern, out var invokeObject) &&
                        invokeObject is InvokePattern invoke)
                    {
                        invoke.Invoke();
                        return "invoked";
                    }
                    if (node.TryGetCurrentPattern(TogglePattern.Pattern, out var toggleObject) &&
                        toggleObject is TogglePattern toggle)
                    {
                        if (toggle.Current.ToggleState != ToggleState.On)
                            toggle.Toggle();
                        return "toggled";
                    }
                    node = TreeWalker.ControlViewWalker.GetParent(node);
                }
            }

            var bounds = element.Current.BoundingRectangle;
            var point = new NativePoint
            {
                X = (int)(bounds.Left + bounds.Width / 2),
                Y = (int)(bounds.Top + bounds.Height / 2)
            };
            return attempt < 3
                ? PostClick(hwnd, point)
                : RealClick(hwnd, point);
        }
        catch (Exception ex)
        {
            return "failed-" + ex.GetType().Name;
        }
    }

    // Window-message click: no pointer movement and no Windows "user input".
    private static string PostClick(IntPtr hwnd, NativePoint point)
    {
        var client = point;
        if (!ScreenToClient(hwnd, ref client))
            return "message-click-unavailable";
        var position = (IntPtr)((client.Y << 16) | (client.X & 0xFFFF));
        PostMessage(hwnd, WmMouseMove, IntPtr.Zero, position);
        PostMessage(hwnd, WmLButtonDown, (IntPtr)1, position);
        PostMessage(hwnd, WmLButtonUp, IntPtr.Zero, position);
        return "message-click";
    }

    private static DateTime lastRealClickUtc = DateTime.MinValue;
    private static readonly TimeSpan RealClickCooldown = TimeSpan.FromSeconds(25);

    private static string RealClick(IntPtr hwnd, NativePoint point)
    {
        // Do not keep grabbing the pointer from an operator if clicks are not landing.
        if (DateTime.UtcNow - lastRealClickUtc < RealClickCooldown)
            return "mouse-click-cooldown";
        if (FullscreenWindowDetector.IsForegroundWindowFullscreen())
            return "mouse-click-skipped-fullscreen";

        // Never click through: the pixel must belong to the StarDesk process.
        GetWindowThreadProcessId(hwnd, out var expected);
        GetWindowThreadProcessId(WindowFromPoint(point), out var actual);
        if (expected == 0 || expected != actual)
            return "mouse-click-skipped-covered";
        if (!GetCursorPos(out var previous) || !SetCursorPos(point.X, point.Y))
            return "mouse-click-unavailable";

        lastRealClickUtc = DateTime.UtcNow;
        SyntheticInput.Begin();
        try
        {
            mouse_event(MouseLeftDown, 0, 0, 0, UIntPtr.Zero);
            mouse_event(MouseLeftUp, 0, 0, 0, UIntPtr.Zero);
            Thread.Sleep(60);
            SetCursorPos(previous.X, previous.Y);
        }
        finally
        {
            SyntheticInput.End();
        }
        return "mouse-click";
    }

    private static List<AccessibleText> WaitForStartSessionPage(AutomationElement root)
    {
        var nodes = CollectAccessibleText(root);
        for (var attempt = 0; attempt < 8; attempt++)
        {
            if (IsStartSessionPage(root, nodes))
                return nodes;

            Thread.Sleep(200);
            nodes = CollectAccessibleText(root);
        }

        return nodes;
    }

    private static bool IsStartSessionPage(
        AutomationElement root,
        IReadOnlyList<AccessibleText> nodes)
    {
        // A selected menu row by itself is not enough: the page may still be loading
        // or the parent group may merely expose its child. Require the actual Start
        // Session page body together with the Remote Support device/verification panel.
        // The selected-state probe remains useful for diagnostics and navigation, but
        // it cannot independently authorize credential capture.
        var text = string.Join(" ", nodes.Select(x => x.Text))
            .Replace('\u2019', '\'')
            .Replace('\u2018', '\'');
        return IsRemoteSupportPage(nodes) &&
            text.Contains("Control Partner's Device", StringComparison.OrdinalIgnoreCase) &&
            text.Contains("Partner's Device ID", StringComparison.OrdinalIgnoreCase) &&
            text.Contains("Start Session", StringComparison.OrdinalIgnoreCase);
    }

    private static List<AccessibleText> CollectAccessibleText(AutomationElement root)
    {
        var values = new List<AccessibleText>(128);
        AddElementText(root, values);

        AutomationElementCollection descendants;
        try { descendants = root.FindAll(TreeScope.Descendants, Condition.TrueCondition); }
        catch { return values; }

        for (var i = 0; i < Math.Min(descendants.Count, 6000); i++)
            AddElementText(descendants[i], values);

        return values
            .Where(x => !string.IsNullOrWhiteSpace(x.Text))
            .Select(x => new AccessibleText(x.Text.Trim(), x.Bounds, x.IsButton, x.IsEnabled))
            .GroupBy(x => (x.Text, x.Bounds, x.IsButton, x.IsEnabled))
            .Select(x => x.First())
            .ToList();
    }

    private static void AddElementText(AutomationElement element, List<AccessibleText> values)
    {
        AutomationElement.AutomationElementInformation current;
        try { current = element.Current; }
        catch { return; }

        Rectangle bounds;
        try
        {
            var rect = current.BoundingRectangle;
            bounds = double.IsNaN(rect.Left) || double.IsNaN(rect.Top) ||
                     double.IsInfinity(rect.Left) || double.IsInfinity(rect.Top)
                ? Rectangle.Empty
                : Rectangle.FromLTRB(
                    (int)Math.Clamp(Math.Round(rect.Left), int.MinValue, int.MaxValue),
                    (int)Math.Clamp(Math.Round(rect.Top), int.MinValue, int.MaxValue),
                    (int)Math.Clamp(Math.Round(rect.Right), int.MinValue, int.MaxValue),
                    (int)Math.Clamp(Math.Round(rect.Bottom), int.MinValue, int.MaxValue));
        }
        catch { bounds = Rectangle.Empty; }

        var isButton = current.ControlType == ControlType.Button;
        var isEnabled = isButton && current.IsEnabled;
        if (!string.IsNullOrWhiteSpace(current.Name))
            values.Add(new AccessibleText(current.Name, bounds, isButton, isEnabled));

        try
        {
            if (element.TryGetCurrentPattern(ValuePattern.Pattern, out var pattern) &&
                pattern is ValuePattern value)
            {
                var text = value.Current.Value;
                if (!string.IsNullOrWhiteSpace(text))
                    values.Add(new AccessibleText(text, bounds, isButton, isEnabled));
            }
        }
        catch { }

        try
        {
            if (element.TryGetCurrentPattern(TextPattern.Pattern, out var pattern) &&
                pattern is TextPattern content)
            {
                var text = content.DocumentRange.GetText(2048);
                if (!string.IsNullOrWhiteSpace(text))
                    values.Add(new AccessibleText(text, bounds, isButton, isEnabled));
            }
        }
        catch { }
    }

    private static string FindInviteUrl(IReadOnlyList<AccessibleText> nodes)
    {
        var text = string.Join("\n", nodes.Select(x => x.Text));
        var match = InviteUrlLabelRegex.Match(text);
        if (!match.Success)
            return "";

        var candidate = match.Groups[1].Value.Trim();
        if (!Uri.TryCreate(candidate, UriKind.Absolute, out var uri) ||
            uri.Scheme != Uri.UriSchemeHttps ||
            !string.Equals(uri.Host, "app.stardesk.net", StringComparison.OrdinalIgnoreCase) ||
            !Regex.IsMatch(uri.AbsolutePath, "^/invite/[A-Za-z0-9_-]{20,256}$", RegexOptions.CultureInvariant) ||
            uri.Port != 443 || !string.IsNullOrEmpty(uri.UserInfo) || !string.IsNullOrEmpty(uri.Fragment))
            return "";

        return uri.ToString();
    }

    private static string FindDeviceId(IReadOnlyList<AccessibleText> nodes)
    {
        foreach (var node in nodes)
        {
            var labelled = Regex.Match(node.Text,
                @"(?i)\bdevice\s*id\b\s*[:：]?\s*(\d{3}(?:[\s-]+\d{3}){2,3}|\d{9})");
            if (labelled.Success)
                return NormalizeDeviceId(labelled.Groups[1].Value);
        }

        var labelIndex = -1;
        for (var i = 0; i < nodes.Count; i++)
        {
            if (Normalize(nodes[i].Text).Contains("deviceid", StringComparison.Ordinal))
            {
                labelIndex = i;
                break;
            }
        }
        if (labelIndex < 0)
            return "";

        var label = nodes[labelIndex];
        var candidate = nodes
            .Select((node, index) => new { node, index })
            .Where(x => x.index != labelIndex && TryDeviceToken(x.node.Text, out _))
            .Select(x => new
            {
                x.node,
                score = ScoreNearLabel(label.Bounds, x.node.Bounds,
                    x.index - labelIndex, minY: 8, maxY: 105, maxX: 360)
            })
            .Where(x => x.score < double.MaxValue)
            .OrderBy(x => x.score)
            .FirstOrDefault();

        return candidate is not null && TryDeviceToken(candidate.node.Text, out var id)
            ? NormalizeDeviceId(id)
            : "";
    }

    private static string FindVerificationCode(IReadOnlyList<AccessibleText> nodes)
    {
        // Accept an explicit, labelled code only.
        foreach (var node in nodes)
        {
            var labelled = LabelledCodeRegex.Match(node.Text);
            if (labelled.Success && IsCode(labelled.Groups[1].Value))
                return labelled.Groups[1].Value.ToUpperInvariant();

            var localized = LocalizedLabelledCodeRegex.Match(node.Text);
            if (localized.Success && IsCode(localized.Groups[1].Value))
                return localized.Groups[1].Value.ToUpperInvariant();
        }

        // StarDesk 1.6.x places the temporary code on the row below
        // "Verification Method". No descendant-order fallback is allowed:
        // unrelated text such as "KARAKTER" must never be treated as a code.
        var methodLabel = nodes.FirstOrDefault(x =>
            Normalize(x.Text).Contains("verificationmethod", StringComparison.Ordinal));
        if (methodLabel is null)
            return "";

        var candidate = nodes
            .Where(x => TryCodeToken(x.Text, out _))
            .Select(x => new
            {
                Node = x,
                Score = ScoreBesideOrBelowLabel(methodLabel.Bounds, x.Bounds)
            })
            .Where(x => x.Score < double.MaxValue)
            .OrderBy(x => x.Score)
            .FirstOrDefault();

        return candidate is not null && TryCodeToken(candidate.Node.Text, out var code)
            ? code
            : "";
    }

    private static CopyCaptureResult TryInvokeCopyAndReadClipboard(AutomationElement root)
    {
        return RunOnSta(() =>
        {
            IDataObject? previous = null;
            try { previous = Clipboard.GetDataObject(); }
            catch { }

            var buttonFound = false;
            var actionInvoked = false;
            var clipboardChanged = false;
            var pairParsed = false;
            var actionName = "none";
            var sequenceAfterCopy = 0u;

            try
            {
                AutomationElementCollection descendants;
                try { descendants = root.FindAll(TreeScope.Descendants, Condition.TrueCondition); }
                catch
                {
                    return new CopyCaptureResult("", false, false, false, false, "uia-query-failed");
                }

                for (var i = 0; i < Math.Min(descendants.Count, 6000); i++)
                {
                    try
                    {
                        var element = descendants[i];
                        if (element.Current.ControlType != ControlType.Button)
                            continue;

                        var name = Normalize(element.Current.Name ?? "");
                        var automationId = Normalize(element.Current.AutomationId ?? "");
                        if (name is not ("copy" or "copyshare" or "copyandshare" or "copydeviceid") &&
                            !automationId.Contains("copy", StringComparison.Ordinal))
                            continue;

                        buttonFound = true;
                        var sequenceBefore = GetClipboardSequenceNumber();

                        if (element.TryGetCurrentPattern(InvokePattern.Pattern, out var pattern) &&
                            pattern is InvokePattern invoke)
                        {
                            invoke.Invoke();
                            actionInvoked = true;
                            actionName = "InvokePattern";
                        }
                        else
                        {
                            // This target does not expose another supported action pattern;
                            // report the unsupported action
                            // rather than attempting an unverified mouse click.
                            actionName = "button-found-no-InvokePattern";
                            continue;
                        }

                        for (var attempt = 0; attempt < 20; attempt++)
                        {
                            Thread.Sleep(75);
                            var currentSequence = GetClipboardSequenceNumber();
                            if (currentSequence == sequenceBefore)
                                continue;

                            clipboardChanged = true;
                            sequenceAfterCopy = currentSequence;
                            var copied = Clipboard.ContainsText(TextDataFormat.UnicodeText)
                                ? Clipboard.GetText(TextDataFormat.UnicodeText)
                                : Clipboard.ContainsText()
                                    ? Clipboard.GetText()
                                    : "";

                            if (TryParseCopiedCredentials(copied, out _, out _, out _))
                            {
                                pairParsed = true;
                                return new CopyCaptureResult(
                                    copied, true, true, true, true, actionName);
                            }

                            // A plain "Copy" control may copy only the verification code.
                            // Continue within this single capture pass so a separate, explicit
                            // "Copy & Share" control can provide the official invite URL.
                            // Never accept the partial clipboard as a full credential snapshot.
                            actionName = actionName + "-unrecognized-format";
                            break;
                        }
                    }
                    catch
                    {
                        // Continue to another exact Copy control; never log element text.
                    }
                }

                return new CopyCaptureResult(
                    "", buttonFound, actionInvoked, clipboardChanged,
                    pairParsed, actionName);
            }
            finally
            {
                // Restore the clipboard only if it still contains our StarDesk copy.
                // If the user copied something else meanwhile, do not overwrite it.
                try
                {
                    if (clipboardChanged &&
                        GetClipboardSequenceNumber() == sequenceAfterCopy)
                    {
                        if (previous is not null)
                            Clipboard.SetDataObject(previous, true);
                        else
                            Clipboard.Clear();
                    }
                }
                catch { }
            }
        });
    }

    private static bool ShouldAttemptOcr(bool force)
    {
        lock (OcrAttemptLock)
        {
            var now = DateTime.UtcNow;
            if (!force && now - lastOcrAttemptUtc < AutoOcrCooldown)
                return false;

            lastOcrAttemptUtc = now;
            return true;
        }
    }

    private static bool ShouldAttemptCopy(bool force)
    {
        lock (CopyAttemptLock)
        {
            var now = DateTime.UtcNow;
            if (!force && now - lastCopyAttemptUtc < AutoCopyCooldown)
                return false;
            lastCopyAttemptUtc = now;
            return true;
        }
    }

    private static T RunOnSta<T>(Func<T> action)
    {
        T result = default!;
        Exception? error = null;
        using var done = new ManualResetEventSlim(false);

        var thread = new Thread(() =>
        {
            try { result = action(); }
            catch (Exception ex) { error = ex; }
            finally { done.Set(); }
        })
        {
            IsBackground = true,
            Name = "AniGamesReady-StarDesk-Clipboard"
        };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();

        if (!done.Wait(TimeSpan.FromSeconds(6)))
            throw new TimeoutException("STAR_DESK_COPY_TIMEOUT");
        if (error is not null)
            throw new InvalidOperationException("STAR_DESK_COPY_FAILED", error);
        return result;
    }

    internal static bool TryParseCopiedCredentials(
        string text, out string deviceId, out string verificationCode) =>
        TryParseCopiedCredentials(text, out deviceId, out verificationCode, out _);

    internal static bool TryParseCopiedCredentials(
        string text, out string deviceId, out string verificationCode, out string inviteUrl)
    {
        deviceId = "";
        verificationCode = "";
        inviteUrl = "";
        if (string.IsNullOrWhiteSpace(text) || text.Length > 4096)
            return false;

        var deviceMatch = DeviceLabelRegex.Match(text);
        var labelled = LabelledCodeRegex.Match(text);
        if (!labelled.Success)
            labelled = LocalizedLabelledCodeRegex.Match(text);
        var inviteMatch = InviteUrlLabelRegex.Match(text);
        if (!deviceMatch.Success || !labelled.Success || !inviteMatch.Success ||
            !IsCode(labelled.Groups[1].Value))
            return false;

        var parsedDeviceId = NormalizeDeviceId(deviceMatch.Groups[1].Value);
        if (parsedDeviceId.Length is < 9 or > 16 ||
            !Regex.IsMatch(parsedDeviceId, "^[0-9]{9,16}$", RegexOptions.CultureInvariant))
            return false;

        var parsedInviteUrl = inviteMatch.Groups[1].Value;
        if (!Uri.TryCreate(parsedInviteUrl, UriKind.Absolute, out var parsedUri) ||
            parsedUri.Scheme != Uri.UriSchemeHttps ||
            !string.Equals(parsedUri.Host, "app.stardesk.net", StringComparison.OrdinalIgnoreCase) ||
            !string.IsNullOrEmpty(parsedUri.UserInfo) || !string.IsNullOrEmpty(parsedUri.Fragment) ||
            !Regex.IsMatch(parsedUri.AbsolutePath, "^/invite/[A-Za-z0-9_-]{20,256}$", RegexOptions.CultureInvariant))
            return false;

        var query = parsedUri.Query;
        if (!string.IsNullOrEmpty(query) &&
            !Regex.IsMatch(query, "^\\?lang=[A-Za-z]{2}(?:-[A-Za-z]{2})?$", RegexOptions.CultureInvariant))
            return false;

        deviceId = parsedDeviceId;
        verificationCode = labelled.Groups[1].Value.ToUpperInvariant();
        inviteUrl = parsedInviteUrl;
        return true;
    }

    private static bool HasExternalControlButton(IReadOnlyList<AccessibleText> nodes)
    {
        // Reuse the already-collected StarDesk UIA snapshot. A second
        // TreeScope.Descendants scan doubled cross-process UIA traversal on
        // every watchdog probe.
        return nodes.Any(node =>
            node.IsButton &&
            node.IsEnabled &&
            IsExternalDisconnectLabel(node.Text));
    }

    private static bool IsExternalDisconnectLabel(string text)
    {
        var normalized = Normalize(text);
        return normalized is
            "disconnect" or
            "disconnectsession" or
            "endremotesession" or
            "stopremotesession" or
            "stopsharing" or
            "endconnection" or
            "putuskan" or
            "putuskankoneksi" or
            "akhirisesi" or
            "hentikankoneksi";
    }

    private static (bool Known, bool Active) DetectRemoteSession(IReadOnlyList<AccessibleText> nodes)
    {
        var text = string.Join("\n", nodes.Select(x => x.Text)).ToLowerInvariant();
        var normalized = Normalize(text);

        // Active markers take precedence even when the Remote Support navigation remains visible.
        if (normalized.Contains("deviceisbeingcontrolled", StringComparison.Ordinal) ||
            normalized.Contains("thisdeviceisbeingcontrolled", StringComparison.Ordinal) ||
            normalized.Contains("beingcontrolledby", StringComparison.Ordinal) ||
            normalized.Contains("remotesessionactive", StringComparison.Ordinal))
            return (true, true);

        var match = Regex.Match(normalized, @"(\d+)devices?controllingthispc");
        if (match.Success && int.TryParse(match.Groups[1].Value, out var count))
            return (true, count > 0);

        if (normalized.Contains("nodevicescontrollingthispc", StringComparison.Ordinal) ||
            normalized.Contains("notbeingcontrolled", StringComparison.Ordinal) ||
            normalized.Contains("0devicescontrollingthispc", StringComparison.Ordinal))
            return (true, false);

        // StarDesk 1.6.x idle Remote Support page has a stable structural signature:
        // Remote Support + This Device + Device ID + Verification Method + partner control.
        // Treat only this complete page signature as IDLE; any other unrecognized screen stays UNKNOWN.
        var remoteSupportIdlePage =
            normalized.Contains("remotesupport", StringComparison.Ordinal) &&
            normalized.Contains("thisdevice", StringComparison.Ordinal) &&
            normalized.Contains("deviceid", StringComparison.Ordinal) &&
            normalized.Contains("verificationmethod", StringComparison.Ordinal) &&
            (normalized.Contains("controlpartnersdevice", StringComparison.Ordinal) ||
             normalized.Contains("partnerdeviceid", StringComparison.Ordinal));
        if (remoteSupportIdlePage)
            return (true, false);

        return (false, false);
    }

    // Disconnect is invoked only for a durable DB Stop command. The command is
    // bound to the Agent's one active StarDesk host; the UI action is accepted only
    // from a real StarDesk main-process window and an exact, conservative button label.
    public static bool TryDisconnectRemoteSession(out string detail)
    {
        var windows = FindStarDeskWindows(out _);
        if (windows.Count == 0)
        {
            detail = "stardesk-window-not-found";
            return false;
        }

        // Every STOP path, including a durable DB-requested STOP, must surface
        // the same main StarDesk instance as HWND_TOPMOST before inspecting UIA.
        // Auxiliary windows are restored only when hidden/minimized.
        foreach (var window in windows.OrderByDescending(x => x.IsMainWindow))
        {
            if ((window.IsMainWindow || window.WasMinimized || !window.WasVisible) &&
                !RestoreWindowForSessionEnd(window.Handle))
            {
                continue;
            }
        }
        Thread.Sleep(250);

        // Only a row-level Disconnect button is permitted. "Disconnect All Sessions"
        // is intentionally excluded because it would interrupt unrelated users.
        var disconnectNames = new HashSet<string>(StringComparer.Ordinal)
        {
            "disconnect",
            "disconnectsession",
            "endremotesession",
            "stopremotesession",
            "stopsharing",
            "endconnection",
            "putuskan",
            "putuskankoneksi",
            "akhirisesi",
            "hentikoneksi"
        };

        var candidates = new List<AutomationElement>();
        foreach (var window in windows.OrderByDescending(x => x.IsMainWindow))
        {
            try
            {
                var root = AutomationElement.FromHandle(window.Handle);
                var descendants = root.FindAll(TreeScope.Descendants, Condition.TrueCondition);
                for (var i = 0; i < Math.Min(descendants.Count, 6000); i++)
                {
                    try
                    {
                        var element = descendants[i];
                        var current = element.Current;
                        if (current.ControlType != ControlType.Button ||
                            !current.IsEnabled ||
                            current.IsOffscreen)
                            continue;

                        var name = Normalize(current.Name ?? "");
                        if (disconnectNames.Contains(name))
                            candidates.Add(element);
                    }
                    catch
                    {
                        // Ignore stale/inaccessible controls and keep scanning.
                    }
                }
            }
            catch
            {
                // Another StarDesk window may still expose the interactive control.
            }
        }

        // Never guess which external-device row belongs to this rental. If multiple
        // row-level Disconnect buttons are visible, leave the durable STOP pending.
        if (candidates.Count == 0)
        {
            detail = "disconnect-control-not-found";
            return false;
        }
        if (candidates.Count != 1)
        {
            detail = "disconnect-control-ambiguous";
            return false;
        }

        try
        {
            if (candidates[0].TryGetCurrentPattern(
                InvokePattern.Pattern, out var pattern) &&
                pattern is InvokePattern invoke)
            {
                invoke.Invoke();
                detail = "disconnect-button-invoked";
                return true;
            }
        }
        catch
        {
            // A row may disappear between enumeration and invocation.
        }

        detail = "disconnect-control-not-invokable";
        return false;
    }

    // STOP is an explicit renter action. It may foreground the same StarDesk
    // instance so a targeted row-level Disconnect control can be operated.
    public static bool RestoreWindowForSessionEnd(IntPtr hwnd) =>
        RestoreWindowAndActivateForStop(hwnd);

    private static bool RestoreWindowAndActivateForStop(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero)
            return false;
        try
        {
            ShowWindowAsync(hwnd, SwRestore);
            SetWindowPos(hwnd, HwndTop, 0, 0, 0, 0,
                SwpNoSize | SwpNoMove | SwpShowWindow);
            BringWindowToTop(hwnd);
            SetForegroundWindow(hwnd);
            for (var attempt = 0; attempt < 20; attempt++)
            {
                if (IsWindowVisible(hwnd) && !IsIconic(hwnd))
                    return true;
                Thread.Sleep(100);
            }
        }
        catch { }
        return false;
    }

    // Passive standby recovery must never steal focus from a fullscreen game.
    // It restores StarDesk as topmost/no-activate only outside fullscreen.
    public static bool RestoreWindowForStandby(IntPtr hwnd)
    {
        if (FullscreenWindowDetector.IsForegroundWindowFullscreen())
            return false;
        return EnsureStandbyTopmostNoActivate(hwnd);
    }

    // Standby policy: when there is no rental, keep StarDesk visible and
    // HWND_TOPMOST without stealing focus. This is deliberately separate from
    // RestoreWindowForStandby, which is allowed to activate StarDesk after STOP.
    public static bool EnsureStandbyTopmostNoActivate(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero)
            return false;
        try
        {
            GetWindowThreadProcessId(hwnd, out var processId);
            if (processId == 0)
                return false;

            if (!IsWindowVisible(hwnd) || IsIconic(hwnd))
                ShowWindowAsync(hwnd, SwShowNoActivate);

            if (!SetWindowPos(hwnd, HwndTop, 0, 0, 0, 0,
                SwpNoSize | SwpNoMove | SwpShowWindow | SwpNoActivate))
                return false;

            return IsWindowVisible(hwnd) && !IsIconic(hwnd);
        }
        catch
        {
            return false;
        }
    }

    // Minimize StarDesk only after the remote session is confirmed ACTIVE.
    // Keep the HWND/UI Automation tree available so session monitoring can continue.
    public static bool MinimizeForRemoteSession(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero)
            return false;
        try
        {
            ShowWindowAsync(hwnd, SwMinimize);
            for (var attempt = 0; attempt < 15; attempt++)
            {
                if (IsIconic(hwnd))
                    return true;
                Thread.Sleep(80);
            }
        }
        catch { }
        return false;
    }

    public static bool HideForRemoteSession(IntPtr hwnd) =>
        MinimizeForRemoteSession(hwnd);

    private static string BuildDiagnostics(
        int windowCount,
        WindowInfo window,
        int nodeCount,
        string deviceId,
        string verificationCode,
        CopyCaptureResult copy,
        StarDeskOcrResult ocr,
        string recovery)
    {
        var idState = string.IsNullOrWhiteSpace(deviceId) ? "tidak" : "terbaca";
        var codeState = string.IsNullOrWhiteSpace(verificationCode) ? "tidak" : "terbaca";
        var buttonState = copy.Action == "cooldown"
            ? "belum diuji (cooldown)"
            : copy.ButtonFound ? "ditemukan" : "tidak ditemukan";

        return $"proses={window.ProcessName}; jendela={window.Title}; HWND utama={window.IsMainWindow}; " +
               $"terlihat={window.WasVisible}; minimized={window.WasMinimized}; luas={window.Area}; " +
               $"kandidat={windowCount}; UIA={nodeCount}; pemulihan={recovery}; ID={idState}; kode={codeState}; " +
               $"Copy={buttonState}; aksi={copy.Action}; clipboard berubah={copy.ClipboardChanged}; " +
               $"pasangan Copy={copy.PairParsed}; OCR={ocr.Detail}.";
    }

    private static double ScoreBesideOrBelowLabel(Rectangle label, Rectangle candidate)
    {
        if (label.IsEmpty || candidate.IsEmpty)
            return double.MaxValue;

        var dx = candidate.Left - label.Left;
        var dy = candidate.Top - label.Top;
        if (dx < -12 || dx > 460 || dy < -12 || dy > 112)
            return double.MaxValue;

        // Same-row values are expected to the right of "Verification Method".
        // Below-row values are allowed only when reasonably aligned with the label.
        if (Math.Abs(dy) <= 12 && candidate.Left < label.Right - 4)
            return double.MaxValue;
        if (dy > 12 && Math.Abs(dx) > 360)
            return double.MaxValue;

        return Math.Abs(dy) * 2d + Math.Max(0, dx) + (dy < -4 ? 120d : 0d);
    }

    private static double ScoreNearLabel(
        Rectangle label, Rectangle candidate, int indexDelta,
        int minY, int maxY, int maxX)
    {
        if (label.IsEmpty || candidate.IsEmpty)
            return double.MaxValue;

        var dx = Math.Abs(candidate.Left - label.Left);
        var dy = candidate.Top - label.Top;
        if (dy < minY || dy > maxY || dx > maxX)
            return double.MaxValue;

        return dy * 2d + dx + Math.Max(0, indexDelta) * 0.01d;
    }

    private static bool TryDeviceToken(string text, out string value)
    {
        var match = DeviceValueRegex.Match(text ?? "");
        value = match.Success ? match.Groups[1].Value : "";
        return match.Success;
    }

    private static bool TryCodeToken(string text, out string value)
    {
        var match = CodeValueRegex.Match(text ?? "");
        value = match.Success ? match.Value.ToUpperInvariant() : "";
        return match.Success && IsCode(value);
    }

    private static bool IsCode(string value) =>
        value.Length == 8 &&
        !NonCodes.Contains(value) &&
        Regex.IsMatch(value, "^[A-Z0-9]{8}$", RegexOptions.CultureInvariant);

    internal static string NormalizeDeviceId(string value)
    {
        var cleaned = (value ?? "").Trim();
        return Regex.IsMatch(cleaned, @"^\d{3}(?:[\s-]+\d{3}){2,3}$")
            ? Regex.Replace(cleaned, @"[\s-]+", "")
            : cleaned;
    }

    private static string Normalize(string value) =>
        Regex.Replace(value ?? "", "[^A-Za-z0-9]", "").ToLowerInvariant();
}
