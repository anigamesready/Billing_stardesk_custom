using System.Drawing;
using System.IO;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using TesseractOCR;
using TesseractOCR.Enums;
using TesseractImage = TesseractOCR.Pix.Image;

namespace AniGamesReady.Agent.Tray;

internal sealed record StarDeskOcrResult(
    string DeviceId, string VerificationCode,
    bool PageRecognized,
    bool RemoteSessionStateKnown,
    bool RemoteSessionActive, string Detail);

internal static class StarDeskScreenOcr
{
    private const uint PwRenderFullContent = 2;
    private static readonly object EngineLock = new();
    private static Engine? engine;

    private static readonly Regex DeviceIdRegex = new(
        @"(?<!\d)(\d{3}(?:[\s-]+\d{3}){2}|\d{9})(?!\d)",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex CodeRegex = new(
        @"(?<![A-Z0-9])[A-Z0-9]{8}(?![A-Z0-9])",
        RegexOptions.Compiled | RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    private static readonly HashSet<string> NonCodes = new(StringComparer.OrdinalIgnoreCase)
    {
        "STARDESK", "KARAKTER", "COPY", "COPIED", "REFRESH", "DEVICE", "DEVICEID",
        "VERIFICATION", "VERIFICATIONCODE", "METHOD", "REMOTESUPPORT", "THISDEVICE",
        "USEBOTH", "USEBOTHCODES", "TEMPORARY", "CUSTOMCODE", "CUSTOMCODEONLY",
        "ALLOWREMOTE", "SUPPORT"
    };

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left, Top, Right, Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint { public int X, Y; }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeWindowPlacement
    {
        public int Length, Flags, ShowCommand;
        public NativePoint MinPosition, MaxPosition;
        public NativeRect NormalPosition;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool GetWindowRect(IntPtr hwnd, out NativeRect rect);
    [DllImport("user32.dll")]
    private static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool GetWindowPlacement(IntPtr hwnd, ref NativeWindowPlacement placement);
    [DllImport("user32.dll")]
    private static extern bool PrintWindow(IntPtr hwnd, IntPtr hdcBlt, uint flags);
    internal static StarDeskOcrResult Read(IntPtr hwnd)
    {
        try
        {
            var bytes = CaptureWindow(hwnd);
            if (bytes.Length == 0)
                return Empty("gambar jendela utama tidak bisa ditangkap di background");

            lock (EngineLock)
            {
                engine ??= CreateEngine();
                using var image = TesseractImage.LoadFromMemory(bytes);
                using var page = engine.Process(image, PageSegMode.Auto);
                return ParseRemoteSupportPage(page.Text ?? "", page.MeanConfidence);
            }
        }
        catch (DllNotFoundException)
        {
            return Empty("OCR native runtime tidak ada; perlu Microsoft Visual C++ 2015-2022 x64");
        }
        catch (FileNotFoundException ex) when (
            ex.Message.Contains("eng.traineddata", StringComparison.OrdinalIgnoreCase) ||
            ex.FileName?.Contains("eng.traineddata", StringComparison.OrdinalIgnoreCase) == true)
        {
            return Empty("model tessdata/eng.traineddata tidak ditemukan");
        }
        catch (Exception ex)
        {
            // Never log OCR text or captured credentials.
            return Empty("OCR gagal: " + ex.GetType().Name);
        }
    }

    private static Engine CreateEngine()
    {
        var dataPath = Path.Combine(AppContext.BaseDirectory, "tessdata");
        var modelPath = Path.Combine(dataPath, "eng.traineddata");
        if (!File.Exists(modelPath))
            throw new FileNotFoundException("eng.traineddata missing", modelPath);

        return new Engine(dataPath, Language.English, EngineMode.Default);
    }

    private const double SidebarOcrWidthRatio = 0.24;

    internal static Point? FindSidebarLabelCenter(IntPtr hwnd, string targetPhrase)
    {
        if (hwnd == IntPtr.Zero || string.IsNullOrWhiteSpace(targetPhrase))
            return null;

        try
        {
            using var captured = CaptureWindowBitmap(hwnd, out var windowBounds);
            if (captured is null || windowBounds.IsEmpty)
                return null;

            var cropWidth = Math.Max(120, (int)(captured.Width * SidebarOcrWidthRatio));
            var cropRect = new Rectangle(0, 0, Math.Min(cropWidth, captured.Width), captured.Height);
            if (cropRect.Width <= 0 || cropRect.Height <= 0)
                return null;

            using var cropped = captured.Clone(cropRect, PixelFormat.Format32bppArgb);
            using var stream = new MemoryStream();
            cropped.Save(stream, System.Drawing.Imaging.ImageFormat.Png);
            var bytes = stream.ToArray();

            var needleWords = targetPhrase
                .Split(' ', StringSplitOptions.RemoveEmptyEntries)
                .Select(Normalize)
                .Where(x => !string.IsNullOrEmpty(x))
                .ToArray();
            if (needleWords.Length == 0)
                return null;

            lock (EngineLock)
            {
                engine ??= CreateEngine();
                using var pix = TesseractImage.LoadFromMemory(bytes);
                using var page = engine.Process(pix, PageSegMode.SparseText);
                var found = new List<(string Text, Rectangle Bounds)>();

                foreach (var word in page.Layout.SelectMany(b => b.Paragraphs).SelectMany(p => p.TextLines).SelectMany(l => l.Words))
                {
                    if (word.BoundingBox is not { } box)
                        continue;
                    var normalizedWord = Normalize(word.Text ?? "");
                    if (!string.IsNullOrEmpty(normalizedWord))
                        found.Add((normalizedWord, new Rectangle(box.X1, box.Y1, box.Width, box.Height)));
                }

                for (var i = 0; i <= found.Count - needleWords.Length; i++)
                {
                    var matched = true;
                    var union = found[i].Bounds;
                    for (var j = 0; j < needleWords.Length; j++)
                    {
                        if (!found[i + j].Text.Contains(needleWords[j], StringComparison.Ordinal))
                        {
                            matched = false;
                            break;
                        }
                        union = Rectangle.Union(union, found[i + j].Bounds);
                    }

                    if (matched)
                    {
                        return new Point(
                            windowBounds.Left + union.Left + union.Width / 2,
                            windowBounds.Top + union.Top + union.Height / 2);
                    }
                }
            }
        }
        catch
        {
            // Missing OCR runtime/tessdata or transient window capture errors must not crash the tray.
        }

        return null;
    }

    private static Bitmap? CaptureWindowBitmap(IntPtr hwnd, out Rectangle windowBounds)
    {
        windowBounds = Rectangle.Empty;
        if (!GetWindowRect(hwnd, out var rect))
            return null;

        if (IsIconic(hwnd))
        {
            var placement = new NativeWindowPlacement { Length = Marshal.SizeOf<NativeWindowPlacement>() };
            if (!GetWindowPlacement(hwnd, ref placement))
                return null;
            var normal = placement.NormalPosition;
            if (normal.Right - normal.Left < 320 || normal.Bottom - normal.Top < 220)
                return null;
            rect = normal;
        }

        var width = rect.Right - rect.Left;
        var height = rect.Bottom - rect.Top;
        if (width is < 320 or > 8192 || height is < 220 or > 8192)
            return null;

        var bitmap = new Bitmap(width, height, PixelFormat.Format32bppArgb);
        bool rendered;
        using (var graphics = Graphics.FromImage(bitmap))
        {
            var hdc = graphics.GetHdc();
            try
            {
                rendered = PrintWindow(hwnd, hdc, PwRenderFullContent);
                if (!rendered)
                    rendered = PrintWindow(hwnd, hdc, 0);
            }
            finally { graphics.ReleaseHdc(hdc); }
        }

        if (!rendered || IsMostlyBlank(bitmap))
        {
            bitmap.Dispose();
            return null;
        }

        windowBounds = new Rectangle(rect.Left, rect.Top, width, height);
        return bitmap;
    }

    private static byte[] CaptureWindow(IntPtr hwnd)
    {
        using var bitmap = CaptureWindowBitmap(hwnd, out _);
        if (bitmap is null)
            return [];

        using var stream = new MemoryStream();
        bitmap.Save(stream, System.Drawing.Imaging.ImageFormat.Png);
        return stream.ToArray();
    }

    private static bool IsMostlyBlank(Bitmap bitmap)
    {
        var sampled = 0;
        var lit = 0;
        var stepX = Math.Max(4, bitmap.Width / 80);
        var stepY = Math.Max(4, bitmap.Height / 50);
        for (var y = stepY / 2; y < bitmap.Height; y += stepY)
        for (var x = stepX / 2; x < bitmap.Width; x += stepX)
        {
            var pixel = bitmap.GetPixel(x, y);
            sampled++;
            if (pixel.R + pixel.G + pixel.B > 95)
                lit++;
        }
        return sampled == 0 || lit < Math.Max(8, sampled / 500);
    }

    internal static StarDeskOcrResult ParseRemoteSupportPage(string text, float meanConfidence)
    {
        if (string.IsNullOrWhiteSpace(text) || meanConfidence < 35)
            return Empty("OCR kosong atau confidence terlalu rendah");

        var normalized = Normalize(text);
        var pageRecognized =
            normalized.Contains("remotesupport", StringComparison.Ordinal) &&
            normalized.Contains("thisdev", StringComparison.Ordinal) &&
            normalized.Contains("verificationmethod", StringComparison.Ordinal);
        if (!pageRecognized)
            return Empty("jendela utama terbaca, tetapi halaman Remote Support tidak terverifikasi");

        var session = DetectRemoteSession(normalized);
        var lines = text.Replace("\r\n", "\n", StringComparison.Ordinal)
            .Replace('\r', '\n').Split('\n')
            .Select(x => x.Trim()).ToArray();

        var deviceIds = lines
            .Select(line => DeviceIdRegex.Match(line))
            .Where(match => match.Success)
            .Select(match => Regex.Replace(match.Groups[1].Value, @"[\s-]+", ""))
            .Distinct(StringComparer.Ordinal)
            .ToArray();

        var codeCandidates = new List<string>();
        for (var i = 0; i < lines.Length; i++)
        {
            var normalizedLine = Normalize(lines[i]);
            var labelAt = normalizedLine.IndexOf("verificationmethod", StringComparison.Ordinal);
            if (labelAt < 0 && normalizedLine.IndexOf("verificationcode", StringComparison.Ordinal) < 0)
                continue;

            // Accept a code adjacent to the label on this line, or the immediately following
            // value line. Do not scan arbitrary OCR tokens elsewhere on the screen.
            for (var offset = 0; offset <= 1 && i + offset < lines.Length; offset++)
            {
                var candidateText = lines[i + offset];
                if (offset == 0 && labelAt >= 0)
                {
                    var originalLabel = Regex.Match(candidateText,
                        @"(?i)verification\s*method|verification\s*code");
                    if (originalLabel.Success)
                        candidateText = candidateText[(originalLabel.Index + originalLabel.Length)..];
                }
                var candidates = CodeRegex.Matches(candidateText)
                    .Select(x => x.Value.ToUpperInvariant())
                    .Where(x => !NonCodes.Contains(x))
                    .Distinct(StringComparer.OrdinalIgnoreCase);
                codeCandidates.AddRange(candidates);
            }
        }

        var uniqueCodes = codeCandidates.Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        if (deviceIds.Length != 1 || uniqueCodes.Length != 1)
            return new StarDeskOcrResult(
                "", "", true, session.Known, session.Active,
                deviceIds.Length == 0 || uniqueCodes.Length == 0
                    ? "halaman Remote Support terbaca, tetapi Device ID atau kode dekat Verification Method tidak ditemukan"
                    : "Device ID atau kode lebih dari satu; hasil ditolak");

        return new StarDeskOcrResult(
            deviceIds[0], uniqueCodes[0],
            true, session.Known, session.Active,
            "Device ID dan kode Verification Method terbaca melalui OCR lokal");
    }

    private static (bool Known, bool Active) DetectRemoteSession(string normalized)
    {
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

        var idleRemoteSupportPage =
            normalized.Contains("remotesupport", StringComparison.Ordinal) &&
            normalized.Contains("thisdev", StringComparison.Ordinal) &&
            normalized.Contains("deviceid", StringComparison.Ordinal) &&
            normalized.Contains("verificationmethod", StringComparison.Ordinal) &&
            (normalized.Contains("controlpartnersdevice", StringComparison.Ordinal) ||
             normalized.Contains("partnerdeviceid", StringComparison.Ordinal));
        return idleRemoteSupportPage ? (true, false) : (false, false);
    }

    private static string Normalize(string value) =>
        Regex.Replace(value ?? "", "[^A-Za-z0-9]", "").ToLowerInvariant();

    private static StarDeskOcrResult Empty(string detail) =>
        new("", "", false, false, false, detail);
}
