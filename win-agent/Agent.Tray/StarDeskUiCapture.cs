using System.Diagnostics;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Automation;
using System.Windows.Forms;

namespace AniGamesReady.Agent.Tray;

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
    bool CopyPairParsed = false);

public static class StarDeskUiCapture
{
    private const int SwMinimize = 6;
    private const int SwRestore = 9;
    private static readonly IntPtr HwndTop = new(-1); // HWND_TOPMOST while StarDesk is under Agent standby/monitor control.
    private static readonly IntPtr HwndNotTopmost = new(-2); // HWND_NOTOPMOST while a renter session is active.
    private const uint SwpNoSize = 0x0001, SwpNoMove = 0x0002, SwpNoActivate = 0x0010, SwpShowWindow = 0x0040;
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

    private sealed record AccessibleText(string Text, Rectangle Bounds);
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
                var knownIdleForNavigation = session.Known && !session.Active;
                var guardedUnknownBootstrap = allowNavigationWhenStateUnknown && !session.Known;
                if (explicitIdleNavigation && !wasHiddenOrMinimized &&
                    (knownIdleForNavigation || guardedUnknownBootstrap) &&
                    !IsRemoteSupportPage(nodes))
                {
                    // StarDesk 2.0 may start on another tab whose UI exposes no session
                    // state. The caller may permit navigation from UNKNOWN only after
                    // confirming a fresh, empty DB session context. Navigation itself
                    // never copies credentials or starts/ends a remote connection.
                    var navigation = TryNavigateRemoteSupport(root);
                    recovery += ";" + navigation;
                    if (navigation.Contains("-invoked", StringComparison.Ordinal) ||
                        navigation.Contains("-selected", StringComparison.Ordinal) ||
                        navigation.Contains("-expanded", StringComparison.Ordinal))
                    {
                        nodes = WaitForRemoteSupportPage(root);
                        session = DetectRemoteSession(nodes);
                    }
                }
                var deviceId = FindDeviceId(nodes);
                var verificationCode = FindVerificationCode(nodes);
                var inviteUrl = FindInviteUrl(nodes);
                CopyCaptureResult copy = new("", false, false, false, false, "not-needed");
                if (allowCopy && !wasHiddenOrMinimized && session.Known && !session.Active &&
                    IsRemoteSupportPage(nodes) &&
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
                            session = (true, ocr.RemoteSessionActive);
                    }
                    else
                    {
                        ocr = new StarDeskOcrResult("", "", false, false, false,
                            wasHiddenOrMinimized ? "hidden/minimized; OCR skipped" : "cooldown");
                    }
                }

                var diagnostics = BuildDiagnostics(
                    windows.Count, window, nodes.Count, deviceId, verificationCode, copy, ocr, recovery);
                var candidate = new StarDeskCaptureSnapshot(
                    deviceId, verificationCode, window.Title,
                    session.Known, session.Active, diagnostics, inviteUrl, wasHiddenOrMinimized, window.Handle,
                    copy.PairParsed);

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

    private static List<WindowInfo> FindStarDeskWindows(out int helperProcessesIgnored)
    {
        helperProcessesIgnored = 0;
        var mainProcesses = new Dictionary<int, (string Name, IntPtr MainHandle)>();

        foreach (var process in Process.GetProcesses())
        {
            try
            {
                var name = process.ProcessName;
                if (name.StartsWith("StarDesk", StringComparison.OrdinalIgnoreCase) &&
                    !IsStarDeskMainProcess(name))
                {
                    // Explicitly ignore StarDeskServer, StarDeskService and StarDesk Health Monitor.
                    helperProcessesIgnored++;
                    continue;
                }

                if (!IsStarDeskMainProcess(name))
                    continue;

                mainProcesses[process.Id] = (name, process.MainWindowHandle);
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
        // Verified StarDesk 2.0 Start Session page signature from the actual UI:
        // Remote Support > Start Session > This Device + Verification Method +
        // Control Partner's Device. A left-menu label alone is never sufficient.
        var startSessionArea =
            normalized.Contains("remotesupport", StringComparison.Ordinal) ||
            normalized.Contains("startsession", StringComparison.Ordinal);
        return startSessionArea &&
               normalized.Contains("thisdevice", StringComparison.Ordinal) &&
               normalized.Contains("deviceid", StringComparison.Ordinal) &&
               normalized.Contains("verificationmethod", StringComparison.Ordinal) &&
               normalized.Contains("controlpartnersdevice", StringComparison.Ordinal) &&
               (normalized.Contains("partnersdeviceid", StringComparison.Ordinal) ||
                normalized.Contains("partnerdeviceid", StringComparison.Ordinal));
    }

    private static string? TryActivateNavigationElement(
        AutomationElement root, string exactName, string resultPrefix)
    {
        AutomationElementCollection descendants;
        try { descendants = root.FindAll(TreeScope.Descendants, Condition.TrueCondition); }
        catch { return null; }

        for (var i = 0; i < Math.Min(descendants.Count, 6000); i++)
        {
            try
            {
                var element = descendants[i];
                var current = element.Current;
                if (!string.Equals((current.Name ?? "").Trim(),
                    exactName, StringComparison.OrdinalIgnoreCase) ||
                    !current.IsEnabled || current.IsOffscreen)
                    continue;

                if (element.TryGetCurrentPattern(
                    SelectionItemPattern.Pattern, out var selectionPattern) &&
                    selectionPattern is SelectionItemPattern selection)
                {
                    selection.Select();
                    return resultPrefix + "-selected";
                }

                if (element.TryGetCurrentPattern(
                    InvokePattern.Pattern, out var invokePattern) &&
                    invokePattern is InvokePattern invoke)
                {
                    invoke.Invoke();
                    return resultPrefix + "-invoked";
                }
            }
            catch
            {
                // Continue searching for the actionable navigation element.
            }
        }

        return null;
    }

    private static bool HasVisibleNavigationElement(AutomationElement root, string exactName)
    {
        try
        {
            var descendants = root.FindAll(TreeScope.Descendants, Condition.TrueCondition);
            for (var i = 0; i < Math.Min(descendants.Count, 6000); i++)
            {
                try
                {
                    var current = descendants[i].Current;
                    if (string.Equals((current.Name ?? "").Trim(),
                        exactName, StringComparison.OrdinalIgnoreCase) &&
                        current.IsEnabled && !current.IsOffscreen)
                        return true;
                }
                catch { }
            }
        }
        catch { }
        return false;
    }

    private static bool HasExactNavigationElement(AutomationElement root, string exactName)
    {
        try
        {
            var descendants = root.FindAll(TreeScope.Descendants, Condition.TrueCondition);
            for (var i = 0; i < Math.Min(descendants.Count, 6000); i++)
            {
                try
                {
                    if (string.Equals((descendants[i].Current.Name ?? "").Trim(),
                        exactName, StringComparison.OrdinalIgnoreCase))
                        return true;
                }
                catch { }
            }
        }
        catch { }
        return false;
    }

    private static string? TryExpandNavigationGroup(
        AutomationElement root, string exactName, string resultPrefix)
    {
        AutomationElementCollection descendants;
        try { descendants = root.FindAll(TreeScope.Descendants, Condition.TrueCondition); }
        catch { return null; }

        for (var i = 0; i < Math.Min(descendants.Count, 6000); i++)
        {
            try
            {
                var element = descendants[i];
                var current = element.Current;
                if (!string.Equals((current.Name ?? "").Trim(),
                    exactName, StringComparison.OrdinalIgnoreCase) ||
                    !current.IsEnabled || current.IsOffscreen)
                    continue;

                if (!element.TryGetCurrentPattern(
                    ExpandCollapsePattern.Pattern, out var pattern) ||
                    pattern is not ExpandCollapsePattern expandCollapse)
                    continue;

                if (expandCollapse.Current.ExpandCollapseState ==
                    ExpandCollapseState.Collapsed)
                {
                    expandCollapse.Expand();
                    return resultPrefix + "-expanded";
                }

                if (expandCollapse.Current.ExpandCollapseState ==
                    ExpandCollapseState.Expanded)
                    return resultPrefix + "-already-expanded";
            }
            catch
            {
                // Continue to another exact-name group element.
            }
        }

        return null;
    }

    private static string TryNavigateRemoteSupport(AutomationElement root)
    {
        var currentNodes = CollectAccessibleText(root);
        if (IsRemoteSupportPage(currentNodes))
            return "start-session-already-selected";

        // StarDesk Desktop 2.0 structure is Remote Support (expandable group)
        // > Start Session (actual page). Expand the group first, then re-query
        // the UIA tree because the child navigation item may not exist beforehand.
        var expanded = TryExpandNavigationGroup(root, "Remote Support", "remote-support-group");
        var groupActionAttempted = expanded is not null;
        if (expanded is not null)
            Thread.Sleep(250);

        currentNodes = CollectAccessibleText(root);
        if (IsRemoteSupportPage(currentNodes))
            return expanded ?? "start-session-already-selected";

        var startSession = TryActivateNavigationElement(root, "Start Session", "start-session");
        if (startSession is null && expanded is null &&
            !HasVisibleNavigationElement(root, "Start Session"))
        {
            // Some StarDesk builds expose the expandable group as a regular
            // selectable/invokable navigation row rather than ExpandCollapsePattern.
            // Only try this fallback when the child is absent; never toggle a group
            // that is already expanded.
            var groupAction = TryActivateNavigationElement(root, "Remote Support", "remote-support-group");
            if (groupAction is not null)
            {
                groupActionAttempted = true;
                Thread.Sleep(250);
                currentNodes = CollectAccessibleText(root);
                if (IsRemoteSupportPage(currentNodes))
                    return groupAction + "-page-verified";
                startSession = TryActivateNavigationElement(root, "Start Session", "start-session");
            }
        }

        if (startSession is not null)
        {
            var verifiedNodes = WaitForRemoteSupportPage(root);
            return IsRemoteSupportPage(verifiedNodes)
                ? startSession + "-page-verified"
                : startSession + "-page-unverified";
        }

        // Do not toggle the group again when the Start Session child exists but is
        // inaccessible/disabled; that would only collapse the menu.
        if (HasVisibleNavigationElement(root, "Start Session") ||
            HasExactNavigationElement(root, "Start Session"))
            return "start-session-found-not-actionable";

        // If this Remote Support group was already expanded/invoked, do not click
        // it again as a legacy tab: the same action could collapse the menu.
        if (groupActionAttempted)
            return "start-session-not-actionable-after-group-open";

        // Compatibility fallback for older layouts that had a direct tab, and only
        // when there is no StarDesk 2.0 Start Session child in the UI Automation tree.
        var legacyDirect = TryActivateNavigationElement(root, "Remote Support", "legacy-remote-support");
        if (legacyDirect is null)
            return expanded ?? "start-session-navigation-not-found";

        var legacyNodes = WaitForRemoteSupportPage(root);
        return IsRemoteSupportPage(legacyNodes)
            ? legacyDirect + "-page-verified"
            : legacyDirect + "-page-unverified";
    }

    private static List<AccessibleText> WaitForRemoteSupportPage(AutomationElement root)
    {
        var nodes = CollectAccessibleText(root);
        for (var attempt = 0; attempt < 10; attempt++)
        {
            if (IsRemoteSupportPage(nodes))
                return nodes;

            Thread.Sleep(200);
            nodes = CollectAccessibleText(root);
        }

        return nodes;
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
            .Select(x => new AccessibleText(x.Text.Trim(), x.Bounds))
            .GroupBy(x => (x.Text, x.Bounds))
            .Select(x => x.First())
            .ToList();
    }

    private static void AddElementText(AutomationElement element, List<AccessibleText> values)
    {
        Rectangle bounds;
        try
        {
            var rect = element.Current.BoundingRectangle;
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

        try
        {
            var name = element.Current.Name;
            if (!string.IsNullOrWhiteSpace(name))
                values.Add(new AccessibleText(name, bounds));
        }
        catch { }

        try
        {
            if (element.TryGetCurrentPattern(ValuePattern.Pattern, out var pattern) &&
                pattern is ValuePattern value)
            {
                var text = value.Current.Value;
                if (!string.IsNullOrWhiteSpace(text))
                    values.Add(new AccessibleText(text, bounds));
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
                    values.Add(new AccessibleText(text, bounds));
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

    private static IReadOnlyList<AccessibleText> GetThisDeviceSection(
        IReadOnlyList<AccessibleText> nodes)
    {
        var start = -1;
        for (var i = 0; i < nodes.Count; i++)
        {
            if (Normalize(nodes[i].Text).Contains("thisdevice", StringComparison.Ordinal))
            {
                start = i;
                break;
            }
        }

        // Older layouts may not expose a separate This Device heading; retain
        // the existing full-page parser as a compatibility fallback.
        if (start < 0)
            return nodes;

        var end = nodes.Count;
        for (var i = start + 1; i < nodes.Count; i++)
        {
            var normalized = Normalize(nodes[i].Text);
            if (normalized.Contains("controlpartnersdevice", StringComparison.Ordinal) ||
                normalized.Contains("partnersdeviceid", StringComparison.Ordinal) ||
                normalized.Contains("partnerdeviceid", StringComparison.Ordinal))
            {
                end = i;
                break;
            }
        }

        return nodes.Skip(start).Take(Math.Max(0, end - start)).ToList();
    }

    private static string FindDeviceId(IReadOnlyList<AccessibleText> nodes)
    {
        nodes = GetThisDeviceSection(nodes);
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
        nodes = GetThisDeviceSection(nodes);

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

        // StarDesk Desktop 2.0 exposes the idle Remote Support panel under Start Session:
        // Remote Support + This Device + Device ID + Verification Method + partner control.
        // Treat only this complete page signature as IDLE; any other unrecognized screen stays UNKNOWN.
        var remoteSupportIdlePage =
            (normalized.Contains("remotesupport", StringComparison.Ordinal) ||
             normalized.Contains("startsession", StringComparison.Ordinal)) &&
            normalized.Contains("thisdevice", StringComparison.Ordinal) &&
            normalized.Contains("deviceid", StringComparison.Ordinal) &&
            normalized.Contains("verificationmethod", StringComparison.Ordinal) &&
            normalized.Contains("controlpartnersdevice", StringComparison.Ordinal) &&
            (normalized.Contains("partnersdeviceid", StringComparison.Ordinal) ||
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
            "hentikankoneksi"
        };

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
                        if (!disconnectNames.Contains(name))
                            continue;

                        if (element.TryGetCurrentPattern(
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
                        // Ignore stale/inaccessible controls and keep scanning.
                    }
                }
            }
            catch
            {
                // Another StarDesk window may still expose the interactive control.
            }
        }

        detail = "disconnect-control-not-found";
        return false;
    }

    // Enforce HWND_TOPMOST without stealing keyboard focus.
    // Used only in standby/IDLE; never while a renter session is ACTIVE.
    public static bool RestoreAndKeepWindowTopmostWithoutActivation(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero)
            return false;
        try
        {
            if (IsIconic(hwnd))
                ShowWindowAsync(hwnd, SwRestore);
            SetWindowPos(hwnd, HwndTop, 0, 0, 0, 0,
                SwpNoSize | SwpNoMove | SwpShowWindow | SwpNoActivate);
            for (var attempt = 0; attempt < 15; attempt++)
            {
                if (IsWindowVisible(hwnd) && !IsIconic(hwnd))
                    return true;
                Thread.Sleep(80);
            }
        }
        catch { }
        return false;
    }

    public static bool KeepWindowTopmost(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero || !IsWindowVisible(hwnd) || IsIconic(hwnd))
            return false;
        try
        {
            return SetWindowPos(hwnd, HwndTop, 0, 0, 0, 0,
                SwpNoSize | SwpNoMove | SwpShowWindow | SwpNoActivate);
        }
        catch
        {
            return false;
        }
    }

    // Restore an already-running StarDesk main window even when it was hidden
    // to the notification area before Agent Desktop started. This method never
    // launches another process; it searches the exact StarDesk.exe windows first,
    // then falls back to Process.MainWindowHandle for tray-hidden builds.
    public static bool TryRestoreExistingMainWindowForStandby(out IntPtr restoredHandle)
    {
        restoredHandle = IntPtr.Zero;

        var windows = FindStarDeskWindows(out _);
        foreach (var window in windows.OrderByDescending(x => x.IsMainWindow))
        {
            if (!RestoreWindowForStandby(window.Handle))
                continue;

            restoredHandle = window.Handle;
            return true;
        }

        var processes = Process.GetProcessesByName("StarDesk");
        try
        {
            foreach (var process in processes)
            {
                try
                {
                    var hwnd = process.MainWindowHandle;
                    if (hwnd == IntPtr.Zero || !RestoreWindowForStandby(hwnd))
                        continue;

                    restoredHandle = hwnd;
                    return true;
                }
                catch
                {
                    // The host may be restarting or its HWND may be changing.
                }
            }
        }
        finally
        {
            foreach (var process in processes)
                process.Dispose();
        }

        return false;
    }

    // Restore and foreground StarDesk only after a positive IDLE/session-ended reading.
    public static bool RestoreWindowForSessionEnd(IntPtr hwnd) =>
        RestoreWindowForStandby(hwnd);

    public static bool RestoreWindowForStandby(IntPtr hwnd)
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

    // Minimize StarDesk during a remote renter session and explicitly remove
    // HWND_TOPMOST first. Otherwise a window made topmost during IDLE could
    // remain above the renter's desktop even after being minimized.
    public static bool MinimizeForRemoteSession(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero)
            return false;
        try
        {
            SetWindowPos(hwnd, HwndNotTopmost, 0, 0, 0, 0,
                SwpNoSize | SwpNoMove | SwpNoActivate);
            ShowWindowAsync(hwnd, SwMinimize);
            SetWindowPos(hwnd, HwndNotTopmost, 0, 0, 0, 0,
                SwpNoSize | SwpNoMove | SwpNoActivate);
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
