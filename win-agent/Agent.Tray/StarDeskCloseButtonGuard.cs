using System.Drawing;
using System.Runtime.InteropServices;

namespace AniGamesReady.Agent.Tray;

/// <summary>
/// Converts only a positively identified StarDesk title-bar Close-button click
/// into a normal taskbar minimize. The low-level hook is system-wide, but it
/// consumes input only while StarDesk owns the foreground and the click is
/// inside the current UIA-reported Close button rectangle.
/// </summary>
internal sealed class StarDeskCloseButtonGuard : IDisposable
{
    private const int WhMouseLl = 14;
    private const int WmLButtonDown = 0x0201;
    private const int WmLButtonUp = 0x0202;
    private const int SwMinimize = 6;
    private const uint GaRoot = 2;

    private readonly object gate = new();
    private readonly LowLevelMouseProc callback;
    private IntPtr hookHandle;
    private IntPtr targetWindow;
    private Rectangle closeBounds;
    private int swallowNextMouseUp;
    private bool disposed;

    public bool IsArmed
    {
        get
        {
            lock (gate)
                return hookHandle != IntPtr.Zero &&
                    targetWindow != IntPtr.Zero &&
                    !closeBounds.IsEmpty;
        }
    }

    public StarDeskCloseButtonGuard()
    {
        callback = HookCallback;
        hookHandle = SetWindowsHookEx(WhMouseLl, callback, IntPtr.Zero, 0);
    }

    public bool Refresh()
    {
        if (disposed || hookHandle == IntPtr.Zero)
            return false;

        var hwnd = StarDeskUiCapture.FindBestMainWindowHandle();
        if (hwnd == IntPtr.Zero ||
            !IsWindow(hwnd) ||
            !StarDeskUiCapture.TryGetCloseButtonBounds(hwnd, out var bounds))
        {
            lock (gate)
            {
                targetWindow = IntPtr.Zero;
                closeBounds = Rectangle.Empty;
            }
            return false;
        }

        lock (gate)
        {
            targetWindow = hwnd;
            closeBounds = bounds;
        }

        return true;
    }

    private IntPtr HookCallback(int code, IntPtr message, IntPtr dataPointer)
    {
        if (code >= 0)
        {
            var messageId = unchecked((int)message.ToInt64());

            if (messageId == WmLButtonUp &&
                Volatile.Read(ref swallowNextMouseUp) == 1)
            {
                try
                {
                    var upData = Marshal.PtrToStructure<MouseLowLevelHookData>(dataPointer);
                    var upPoint = new Point(upData.Point.X, upData.Point.Y);
                    IntPtr upTarget;
                    Rectangle upBounds;
                    lock (gate)
                    {
                        upTarget = targetWindow;
                        upBounds = closeBounds;
                    }

                    // StarDesk was minimized on mouse-down, so Windows may already
                    // have transferred foreground ownership before this paired release.
                    // Match the release to the guarded X rectangle instead of requiring
                    // StarDesk to remain foreground; otherwise the mouse-up leaks through
                    // to the unrelated window now underneath the panel.
                    if (upTarget != IntPtr.Zero &&
                        !upBounds.IsEmpty &&
                        upBounds.Contains(upPoint) &&
                        IsWindow(upTarget))
                    {
                        Interlocked.Exchange(ref swallowNextMouseUp, 0);
                        return new IntPtr(1);
                    }
                }
                catch { }

                // If the release did not occur over the guarded X button, do not
                // swallow an unrelated application's next mouse-up.
                Interlocked.Exchange(ref swallowNextMouseUp, 0);
            }

            if (messageId == WmLButtonDown)
            {
                try
                {
                    var data = Marshal.PtrToStructure<MouseLowLevelHookData>(dataPointer);
                    IntPtr target;
                    Rectangle bounds;
                    lock (gate)
                    {
                        target = targetWindow;
                        bounds = closeBounds;
                    }

                    var point = new Point(data.Point.X, data.Point.Y);
                    if (target != IntPtr.Zero &&
                        !bounds.IsEmpty &&
                        bounds.Contains(point) &&
                        IsWindow(target) &&
                        IsWindowVisible(target) &&
                        !IsIconic(target) &&
                        IsStarDeskForeground(target) &&
                        IsPointStillInWindowCloseArea(target, point))
                    {
                        Interlocked.Exchange(ref swallowNextMouseUp, 1);
                        // The StarDesk window remains running. Windows puts the same
                        // instance on the taskbar; Agent never terminates/relaunches it.
                        ShowWindowAsync(target, SwMinimize);
                        return new IntPtr(1);
                    }
                }
                catch
                {
                    // Never block input when a native/UIA read fails.
                }
            }
        }

        return CallNextHookEx(hookHandle, code, message, dataPointer);
    }

    private static bool IsStarDeskForeground(IntPtr target)
    {
        var foreground = GetForegroundWindow();
        if (foreground == IntPtr.Zero)
            return false;

        var foregroundRoot = GetAncestor(foreground, GaRoot);
        if (foregroundRoot == IntPtr.Zero)
            foregroundRoot = foreground;

        GetWindowThreadProcessId(target, out var targetPid);
        GetWindowThreadProcessId(foregroundRoot, out var foregroundPid);
        return targetPid != 0 && targetPid == foregroundPid;
    }

    private static bool IsPointStillInWindowCloseArea(IntPtr hwnd, Point point)
    {
        if (!GetWindowRect(hwnd, out var rect))
            return false;

        // This second guard prevents a stale cached UIA rectangle from consuming
        // an unrelated click after the StarDesk window was moved or resized.
        var width = rect.Right - rect.Left;
        var height = rect.Bottom - rect.Top;
        return width >= 320 && height >= 220 &&
            point.X >= rect.Right - 110 &&
            point.X <= rect.Right + 6 &&
            point.Y >= rect.Top - 4 &&
            point.Y <= rect.Top + 92;
    }

    public void Dispose()
    {
        if (disposed)
            return;
        disposed = true;

        var current = hookHandle;
        hookHandle = IntPtr.Zero;
        if (current != IntPtr.Zero)
            UnhookWindowsHookEx(current);

        lock (gate)
        {
            targetWindow = IntPtr.Zero;
            closeBounds = Rectangle.Empty;
        }

        GC.KeepAlive(callback);
    }

    private delegate IntPtr LowLevelMouseProc(int code, IntPtr message, IntPtr data);

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X;
        public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MouseLowLevelHookData
    {
        public NativePoint Point;
        public uint MouseData;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr SetWindowsHookEx(
        int hookType, LowLevelMouseProc callback, IntPtr module, uint threadId);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool UnhookWindowsHookEx(IntPtr hook);

    [DllImport("user32.dll")]
    private static extern IntPtr CallNextHookEx(
        IntPtr hook, int code, IntPtr message, IntPtr data);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsWindow(IntPtr hwnd);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsWindowVisible(IntPtr hwnd);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsIconic(IntPtr hwnd);

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern IntPtr GetAncestor(IntPtr hwnd, uint flags);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetWindowRect(IntPtr hwnd, out NativeRect rectangle);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool ShowWindowAsync(IntPtr hwnd, int command);
}
