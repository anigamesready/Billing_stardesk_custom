using System.Diagnostics;
using System.Runtime.InteropServices;

namespace AniGamesReady.Agent.Tray;

public sealed class StarDeskWindowEventArgs : EventArgs
{
    public bool MainWindowDestroyed { get; init; }
    public uint ProcessId { get; init; }
    public uint EventId { get; init; }
}

/// <summary>
/// Watches only StarDesk.exe PIDs. A global WinEvent hook used to receive
/// window events from every game/launcher/overlay and then open a Process
/// object for each unrelated event just to reject it. Process-scoped hooks
/// keep the same StarDesk recovery events without observing the gaming desktop.
/// </summary>
public sealed class StarDeskWindowEventWatcher : IDisposable
{
    private const uint WineventOutOfContext = 0x0000;
    private const uint EventSystemForeground = 0x0003;
    private const uint EventObjectCreate = 0x8000;
    private const uint EventObjectDestroy = 0x8001;
    private const uint EventObjectShow = 0x8002;
    private const uint EventObjectHide = 0x8003;
    private const uint EventObjectLocationChange = 0x800B;
    private const uint EventObjectValueChange = 0x800E;
    private const int ObjidWindow = 0;
    private const int ChildidSelf = 0;

    private delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);

    private delegate void WinEventProc(
        IntPtr hook, uint eventType, IntPtr hwnd, int idObject, int idChild,
        uint eventThread, uint eventTime);

    private readonly object gate = new();
    private readonly WinEventProc callback;
    private readonly Dictionary<uint, List<IntPtr>> hooksByProcess = new();
    private readonly HashSet<uint> knownStarDeskProcesses = new();
    private bool disposed;

    public event EventHandler<StarDeskWindowEventArgs>? StarDeskChanged;

    public StarDeskWindowEventWatcher()
    {
        callback = OnWinEvent;
        RefreshProcessHooks();
    }

    /// <summary>
    /// Reconcile the small set of hooks against exact StarDesk.exe processes.
    /// Called by the local watchdog (not on every Windows event).
    /// </summary>
    public void RefreshProcessHooks()
    {
        if (disposed)
            return;

        var activeProcesses = new HashSet<uint>();
        var processes = Process.GetProcessesByName("StarDesk");
        try
        {
            foreach (var process in processes)
                activeProcesses.Add(unchecked((uint)process.Id));
        }
        finally
        {
            foreach (var process in processes)
                process.Dispose();
        }

        lock (gate)
        {
            if (disposed)
                return;

            foreach (var stalePid in hooksByProcess.Keys.Where(pid => !activeProcesses.Contains(pid)).ToArray())
            {
                foreach (var hook in hooksByProcess[stalePid])
                {
                    try { UnhookWinEvent(hook); } catch { }
                }

                hooksByProcess.Remove(stalePid);
                knownStarDeskProcesses.Remove(stalePid);
            }

            foreach (var processId in activeProcesses)
            {
                if (hooksByProcess.ContainsKey(processId))
                    continue;

                var processHooks = new List<IntPtr>(3);
                try
                {
                    AddHook(EventObjectCreate, EventObjectHide, processId, processHooks);
                    AddHook(EventObjectLocationChange, EventObjectValueChange, processId, processHooks);
                    AddHook(EventSystemForeground, EventSystemForeground, processId, processHooks);
                    hooksByProcess.Add(processId, processHooks);
                    knownStarDeskProcesses.Add(processId);
                }
                catch
                {
                    foreach (var hook in processHooks)
                    {
                        try { UnhookWinEvent(hook); } catch { }
                    }

                    // Keep the other Agent safeguards running if Windows refuses
                    // one event hook. The periodic StarDesk watchdog remains active.
                }
            }
        }
    }

    private void AddHook(uint min, uint max, uint processId, List<IntPtr> destination)
    {
        var handle = SetWinEventHook(
            min, max, IntPtr.Zero, callback, processId, 0, WineventOutOfContext);
        if (handle == IntPtr.Zero)
            throw new InvalidOperationException("STARDESK_EVENT_HOOK_FAILED");
        destination.Add(handle);
    }

    private void OnWinEvent(
        IntPtr hook, uint eventType, IntPtr hwnd, int idObject, int idChild,
        uint eventThread, uint eventTime)
    {
        if (disposed || hwnd == IntPtr.Zero)
            return;

        try
        {
            GetWindowThreadProcessId(hwnd, out var processId);
            if (processId == 0)
                return;

            // The hook is already scoped to a StarDesk PID. Do not perform
            // Process.GetProcessById for unrelated game/overlay window events.
            lock (gate)
            {
                if (disposed || !knownStarDeskProcesses.Contains(processId))
                    return;
            }

            var destroyedTopLevel = eventType == EventObjectDestroy &&
                idObject == ObjidWindow && idChild == ChildidSelf;
            var lastVisibleWindowDestroyed = destroyedTopLevel &&
                CountVisibleTopLevelWindows(processId) == 0;

            StarDeskChanged?.Invoke(this, new StarDeskWindowEventArgs
            {
                MainWindowDestroyed = lastVisibleWindowDestroyed,
                ProcessId = processId,
                EventId = eventType
            });
        }
        catch
        {
            // A disappearing StarDesk window is an expected WinEvent race.
        }
    }

    private static int CountVisibleTopLevelWindows(uint targetProcessId)
    {
        var count = 0;
        EnumWindows((hwnd, _) =>
        {
            GetWindowThreadProcessId(hwnd, out var processId);
            if (processId == targetProcessId && IsWindowVisible(hwnd))
                count++;
            return true;
        }, IntPtr.Zero);
        return count;
    }

    public void Dispose()
    {
        List<IntPtr> hooks;
        lock (gate)
        {
            if (disposed)
                return;
            disposed = true;
            hooks = hooksByProcess.Values.SelectMany(x => x).ToList();
            hooksByProcess.Clear();
            knownStarDeskProcesses.Clear();
        }

        foreach (var hook in hooks)
        {
            try { UnhookWinEvent(hook); } catch { }
        }

        GC.KeepAlive(callback);
    }

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr hwnd);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr SetWinEventHook(
        uint eventMin, uint eventMax, IntPtr eventHookModule,
        WinEventProc callback, uint processId, uint threadId, uint flags);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool UnhookWinEvent(IntPtr eventHook);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);
}
