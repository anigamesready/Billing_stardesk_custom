using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

namespace AniGamesReady.Agent.Tray;

/// <summary>
/// Detects a foreground window covering its monitor. Used only to keep the
/// non-activating Coin overlay out of fullscreen games.
/// </summary>
internal static class FullscreenWindowDetector
{
    private const uint MonitorDefaultToNearest = 2;
    private const int GwlExStyle = -20;
    private const uint WsExToolWindow = 0x00000080;
    private static readonly int CurrentProcessId = Environment.ProcessId;

    private static readonly HashSet<string> ShellWindowClasses = new(StringComparer.OrdinalIgnoreCase)
    {
        "Progman",
        "WorkerW",
        "Shell_TrayWnd",
        "Shell_SecondaryTrayWnd",
        "NotifyIconOverflowWindow",
        "DV2ControlHost",
        "MultitaskingViewFrame",
        "ForegroundStaging",
        "#32768",
        "TaskListThumbnailWnd",
        "ControlCenterWindow",
        "Windows.UI.Core.CoreWindow"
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
    private struct MonitorInfo
    {
        public int Size;
        public NativeRect Monitor;
        public NativeRect Work;
        public uint Flags;
    }

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsWindowVisible(IntPtr hwnd);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsIconic(IntPtr hwnd);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetWindowRect(IntPtr hwnd, out NativeRect rectangle);

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint flags);

    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);

    [DllImport("user32.dll")]
    private static extern IntPtr GetShellWindow();

    [DllImport("user32.dll")]
    private static extern IntPtr GetDesktopWindow();

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint lpdwProcessId);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtr")]
    private static extern IntPtr GetWindowLongPtr64(IntPtr hwnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "GetWindowLong")]
    private static extern int GetWindowLong32(IntPtr hwnd, int nIndex);

    private static IntPtr GetWindowLongPtr(IntPtr hwnd, int nIndex)
    {
        return IntPtr.Size == 8 ? GetWindowLongPtr64(hwnd, nIndex) : new IntPtr(GetWindowLong32(hwnd, nIndex));
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern int GetClassName(IntPtr hwnd, StringBuilder lpClassName, int nMaxCount);

    public static bool IsForegroundWindowFullscreen()
    {
        try
        {
            var hwnd = GetForegroundWindow();
            if (hwnd == IntPtr.Zero)
                return false;

            if (hwnd == GetShellWindow() || hwnd == GetDesktopWindow())
                return false;
            if (!IsWindowVisible(hwnd) || IsIconic(hwnd))
                return false;

            if (GetWindowThreadProcessId(hwnd, out var processId) == 0 ||
                processId == 0 ||
                processId == (uint)CurrentProcessId)
                return false;

            var exStyle = GetWindowLongPtr(hwnd, GwlExStyle);
            if ((exStyle.ToInt64() & WsExToolWindow) != 0)
                return false;

            var className = ReadClassName(hwnd);
            if (!string.IsNullOrEmpty(className) && ShellWindowClasses.Contains(className))
                return false;

            if (IsExplorerDesktopProcess(processId, className))
                return false;

            if (!GetWindowRect(hwnd, out var window))
                return false;

            var monitor = MonitorFromWindow(hwnd, MonitorDefaultToNearest);
            if (monitor == IntPtr.Zero)
                return false;

            var info = new MonitorInfo { Size = Marshal.SizeOf<MonitorInfo>() };
            if (!GetMonitorInfo(monitor, ref info))
                return false;

            var monitorWidth = info.Monitor.Right - info.Monitor.Left;
            var monitorHeight = info.Monitor.Bottom - info.Monitor.Top;
            var windowWidth = window.Right - window.Left;
            var windowHeight = window.Bottom - window.Top;
            if (monitorWidth <= 0 || monitorHeight <= 0)
                return false;

            // A 2px tolerance accommodates DPI/border rounding while avoiding
            // hiding the panel for ordinary maximized windows with a visible taskbar.
            return window.Left <= info.Monitor.Left + 2 &&
                window.Top <= info.Monitor.Top + 2 &&
                window.Right >= info.Monitor.Right - 2 &&
                window.Bottom >= info.Monitor.Bottom - 2 &&
                windowWidth >= monitorWidth - 4 &&
                windowHeight >= monitorHeight - 4;
        }
        catch
        {
            // A failed window query must not alter the foreground application's state.
            return false;
        }
    }

    private static string ReadClassName(IntPtr hwnd)
    {
        var sb = new StringBuilder(256);
        var len = GetClassName(hwnd, sb, sb.Capacity);
        return len > 0 ? sb.ToString(0, len) : string.Empty;
    }

    private static bool IsExplorerDesktopProcess(uint pid, string className)
    {
        // Keep F11 fullscreen File Explorer (CabinetWClass) detectable as fullscreen,
        // while excluding shell/desktop XAML hosts inside explorer.exe.
        if (className.Equals("CabinetWClass", StringComparison.OrdinalIgnoreCase))
            return false;

        try
        {
            using var proc = Process.GetProcessById((int)pid);
            if (!proc.ProcessName.Equals("explorer", StringComparison.OrdinalIgnoreCase))
                return false;
            return className.StartsWith("Xaml", StringComparison.OrdinalIgnoreCase) ||
                className.Contains("Desktop", StringComparison.OrdinalIgnoreCase) ||
                string.IsNullOrWhiteSpace(className);
        }
        catch
        {
            return false;
        }
    }
}
