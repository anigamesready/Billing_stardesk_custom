using System.Runtime.InteropServices;

namespace AniGamesReady.Agent.Tray;

// The Agent's own mouse click must not look like renter/operator activity to the
// idle counter, otherwise it would re-arm Auto Sleep after every navigation.
internal static class SyntheticInput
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

    private static readonly object Gate = new();
    private static uint realInputTick;
    private static uint syntheticInputTick;
    private static bool hasSynthetic;

    private static uint ReadLastInputTick()
    {
        var info = new LastInputInfo { cbSize = (uint)Marshal.SizeOf<LastInputInfo>() };
        return GetLastInputInfo(ref info) ? info.dwTime : GetTickCount();
    }

    public static void Begin()
    {
        lock (Gate)
        {
            var last = ReadLastInputTick();
            if (!hasSynthetic || last != syntheticInputTick)
                realInputTick = last;
        }
    }

    public static void End()
    {
        lock (Gate)
        {
            syntheticInputTick = ReadLastInputTick();
            hasSynthetic = true;
        }
    }

    // Returns the tick of the latest genuine input.
    public static uint Filter(uint lastInputTick)
    {
        lock (Gate)
            return hasSynthetic && lastInputTick == syntheticInputTick ? realInputTick : lastInputTick;
    }
}
