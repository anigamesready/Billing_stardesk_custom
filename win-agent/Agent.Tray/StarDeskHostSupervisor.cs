using System.Diagnostics;
using System.IO;
using Microsoft.Win32;

namespace AniGamesReady.Agent.Tray;

internal static class StarDeskHostSupervisor
{
    private static readonly string ExecutablePathFile = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "AniGamesReady", "StarDeskAgent", "stardesk-executable.path");
    private static DateTimeOffset lastActivationNudgeUtc = DateTimeOffset.MinValue;
    private static DateTimeOffset lastRememberedCheckUtc = DateTimeOffset.MinValue;
    private static string lastRememberedExecutable = "";
    private static readonly TimeSpan ActivationNudgeCooldown = TimeSpan.FromSeconds(2);

    public static bool IsRunning()
    {
        var processes = Process.GetProcessesByName("StarDesk");
        try { return processes.Length > 0; }
        finally
        {
            foreach (var process in processes)
                process.Dispose();
        }
    }

    public static void RememberRunningExecutable()
    {
        var now = DateTimeOffset.UtcNow;
        if (!string.IsNullOrWhiteSpace(lastRememberedExecutable) &&
            File.Exists(lastRememberedExecutable) &&
            now - lastRememberedCheckUtc < TimeSpan.FromMinutes(1))
            return;

        lastRememberedCheckUtc = now;
        var processes = Process.GetProcessesByName("StarDesk");
        try
        {
            foreach (var process in processes)
            {
                try
                {
                    var executable = process.MainModule?.FileName;
                    if (!IsStarDeskExecutable(executable))
                        continue;

                    if (string.Equals(lastRememberedExecutable, executable,
                        StringComparison.OrdinalIgnoreCase))
                        return;

                    // Avoid rewriting/renaming the same path file every watchdog
                    // cycle. The file is written only when the StarDesk install path
                    // is first learned or actually changes.
                    var directory = Path.GetDirectoryName(ExecutablePathFile);
                    if (string.IsNullOrWhiteSpace(directory))
                        return;
                    Directory.CreateDirectory(directory);

                    var alreadyStored = false;
                    try
                    {
                        alreadyStored = File.Exists(ExecutablePathFile) &&
                            string.Equals(
                                File.ReadAllText(ExecutablePathFile).Trim(),
                                executable,
                                StringComparison.OrdinalIgnoreCase);
                    }
                    catch { }

                    if (!alreadyStored)
                    {
                        var temporary = ExecutablePathFile + ".tmp";
                        File.WriteAllText(temporary, executable!);
                        File.Move(temporary, ExecutablePathFile, true);
                    }

                    lastRememberedExecutable = executable!;
                    return;
                }
                catch
                {
                    // Process.MainModule can be denied by Windows in protected contexts.
                }
            }
        }
        finally
        {
            foreach (var process in processes)
                process.Dispose();
        }
    }

    public static bool TryLaunchIfMissing(out string reason)
    {
        if (IsRunning())
        {
            RememberRunningExecutable();
            reason = "Proses StarDesk masih berjalan.";
            return false;
        }

        var executable = ResolveExecutablePath();
        if (string.IsNullOrWhiteSpace(executable))
        {
            reason = "Lokasi StarDesk.exe belum terdeteksi. Buka StarDesk sekali agar Agent dapat mengingat lokasi instalasinya.";
            return false;
        }

        try
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = executable,
                WorkingDirectory = Path.GetDirectoryName(executable)!,
                UseShellExecute = true
            });
            reason = "StarDesk dibuka ulang.";
            return true;
        }
        catch (Exception ex)
        {
            reason = "Windows menolak membuka StarDesk (" + ex.GetType().Name + ").";
            return false;
        }
    }

    // Start the host if closed. If StarDesk is resident in the notification area
    // without a main HWND, launch its executable once to invoke its single-instance
    // restore path. A live/minimized main window is left alone for the UI guard.
    public static bool TryLaunchOrActivate(out string reason)
    {
        var processes = Process.GetProcessesByName("StarDesk");
        var processIsRunning = processes.Length > 0;
        var hasMainWindow = false;
        try
        {
            foreach (var process in processes)
            {
                try
                {
                    if (process.MainWindowHandle != IntPtr.Zero)
                    {
                        hasMainWindow = true;
                        break;
                    }
                }
                catch { }
            }
        }
        finally
        {
            foreach (var process in processes)
                process.Dispose();
        }

        if (processIsRunning && hasMainWindow)
        {
            RememberRunningExecutable();
            reason = "Jendela utama StarDesk sudah ada; menunggu penjagaan jendela lokal.";
            return false;
        }

        var now = DateTimeOffset.UtcNow;
        if (now - lastActivationNudgeUtc < ActivationNudgeCooldown)
        {
            reason = "Permintaan pemulihan StarDesk masih dalam jeda aman.";
            return false;
        }

        var executable = ResolveExecutablePath();
        if (string.IsNullOrWhiteSpace(executable))
        {
            reason = "Lokasi StarDesk.exe belum terdeteksi. Jalankan StarDesk sekali agar Agent dapat menyimpan lokasi instalasinya.";
            return false;
        }

        try
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = executable,
                WorkingDirectory = Path.GetDirectoryName(executable)!,
                UseShellExecute = true
            });
            lastActivationNudgeUtc = now;
            reason = processIsRunning
                ? "Meminta instance StarDesk yang berada di tray untuk menampilkan kembali jendelanya."
                : "StarDesk dibuka ulang.";
            return true;
        }
        catch (Exception ex)
        {
            reason = "Windows menolak membuka StarDesk (" + ex.GetType().Name + ").";
            return false;
        }
    }

    private static string? ResolveExecutablePath()
    {
        try
        {
            if (File.Exists(ExecutablePathFile))
            {
                var remembered = File.ReadAllText(ExecutablePathFile).Trim();
                if (IsStarDeskExecutable(remembered))
                    return remembered;
            }
        }
        catch { }

        foreach (var root in new[]
        {
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData)
        })
        {
            if (string.IsNullOrWhiteSpace(root))
                continue;

            foreach (var relative in new[]
            {
                Path.Combine("StarDesk", "StarDesk.exe"),
                Path.Combine("Programs", "StarDesk", "StarDesk.exe"),
                Path.Combine("Ani Games Ready", "StarDesk", "StarDesk.exe")
            })
            {
                var candidate = Path.Combine(root, relative);
                if (IsStarDeskExecutable(candidate))
                    return candidate;
            }
        }

        foreach (var location in new[]
        {
            (Registry.CurrentUser, @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"),
            (Registry.LocalMachine, @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"),
            (Registry.LocalMachine, @"SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall")
        })
        {
            try
            {
                using var uninstallRoot = location.Item1.OpenSubKey(location.Item2);
                if (uninstallRoot is null)
                    continue;

                foreach (var subKeyName in uninstallRoot.GetSubKeyNames())
                {
                    try
                    {
                        using var app = uninstallRoot.OpenSubKey(subKeyName);
                        if (app is null)
                            continue;
                        var displayName = app.GetValue("DisplayName") as string ?? "";
                        if (!displayName.Contains("StarDesk", StringComparison.OrdinalIgnoreCase))
                            continue;

                        var installLocation = app.GetValue("InstallLocation") as string ?? "";
                        var candidate = Path.Combine(installLocation, "StarDesk.exe");
                        if (IsStarDeskExecutable(candidate))
                            return candidate;

                        var displayIcon = app.GetValue("DisplayIcon") as string ?? "";
                        var iconPath = ExtractExecutablePath(displayIcon);
                        if (IsStarDeskExecutable(iconPath))
                            return iconPath;

                        var uninstall = app.GetValue("UninstallString") as string ?? "";
                        var uninstallPath = ExtractExecutablePath(uninstall);
                        var parent = string.IsNullOrWhiteSpace(uninstallPath)
                            ? ""
                            : Path.GetDirectoryName(uninstallPath);
                        candidate = Path.Combine(parent ?? "", "StarDesk.exe");
                        if (IsStarDeskExecutable(candidate))
                            return candidate;
                    }
                    catch { }
                }
            }
            catch { }
        }

        return null;
    }

    private static string? ExtractExecutablePath(string value)
    {
        if (string.IsNullOrWhiteSpace(value))
            return null;
        var text = value.Trim();
        if (text.StartsWith('"'))
        {
            var end = text.IndexOf('"', 1);
            if (end > 1)
                return text[1..end];
        }

        var match = System.Text.RegularExpressions.Regex.Match(
            text, @"(?i)^(.+?\.exe)(?:\s*,\s*\d+)?(?:\s|$)");
        return match.Success ? match.Groups[1].Value.Trim('"') : null;
    }

    private static bool IsStarDeskExecutable(string? path)
    {
        if (string.IsNullOrWhiteSpace(path))
            return false;
        try
        {
            return File.Exists(path) &&
                string.Equals(Path.GetFileName(path), "StarDesk.exe",
                    StringComparison.OrdinalIgnoreCase);
        }
        catch
        {
            return false;
        }
    }
}
