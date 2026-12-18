using System;
using System.Runtime.InteropServices;

namespace AniGamesReady.Agent.Tray;

/// <summary>
/// Detects a foreground window covering its monitor. Used only to keep the
/// non-activating Coin overlay out of fullscreen games.
/// </summary>
internal static class FullscreenWindowDetector
{
    private const uint MonitorDefaultToNearest = 2;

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
    private static extern bool GetWindowRect(IntPtr hwnd, out NativeRect rectangle);

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint flags);

    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);

    public static bool IsForegroundWindowFullscreen()
    {
        try
        {
            var hwnd = GetForegroundWindow();
            if (hwnd == IntPtr.Zero || !GetWindowRect(hwnd, out var window))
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
}
