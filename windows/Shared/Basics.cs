using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

// This folder is built twice: into Deskhand, and into the small helper, which uses the .NET Framework that is part of Windows. So only what both know may be used here.
namespace Deskhand;

/// <summary>What the helper needs to know about programs.</summary>
static class Sys
{
    /// <summary>Where problems are written down.</summary>
    public static Action<string> Log = _ => { };
    public static readonly string Me = Process.GetCurrentProcess().MainModule?.FileName ?? "";
    public static string Windows => Environment.GetFolderPath(Environment.SpecialFolder.Windows);
    /// <summary>Milliseconds, for telling how long something is ago.</summary>
    public static long Now => Stopwatch.GetTimestamp() / (Stopwatch.Frequency / 1000);
    public static bool Has(string s, string part) => s.IndexOf(part, StringComparison.OrdinalIgnoreCase) >= 0;
    public static bool Same(string? a, string? b) => string.Equals(a, b, StringComparison.OrdinalIgnoreCase);
    public static string Line(string s) => s.Replace("\r", "").Replace('\n', ' ');
    public static string FileOf(string path) => path.Substring(path.LastIndexOf('\\') + 1);

    [DllImport("kernel32")] static extern nint OpenProcess(uint a, bool inherit, uint pid);
    [DllImport("kernel32")] static extern bool CloseHandle(nint h);
    [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageNameW(nint h, uint f, StringBuilder s, ref uint n);
    public static string? PathOf(uint pid)
    {
        var h = OpenProcess(0x1000, false, pid); if (h == 0) return null;
        try { var s = new StringBuilder(1024); uint n = 1024; return QueryFullProcessImageNameW(h, 0, s, ref n) ? s.ToString() : null; } finally { CloseHandle(h); }
    }
    public static List<KeyValuePair<uint, string>> Running()
    {
        var l = new List<KeyValuePair<uint, string>>(); foreach (var p in Process.GetProcesses()) using (p) if (p.Id > 4 && PathOf((uint)p.Id) is { } x) l.Add(new((uint)p.Id, x)); return l;
    }

    [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern nint CreateFileW(string name, uint access, uint share, nint safety, uint how, uint flags, nint like);
    [DllImport("kernel32")] static extern bool GetFileInformationByHandleEx(nint h, int kind, out Times t, int size);
    [StructLayout(LayoutKind.Sequential)] struct Times { public long Made, Read, Written, Changed; public uint Kind; }
    /// <summary>Changes whenever the file does. When a file was last written can be faked easily, but not when Windows noted a change. "" when it can't be read. Never looks at other computers.</summary>
    public static string Stamp(string path)
    {
        if (path.StartsWith(@"\\", StringComparison.Ordinal)) return "";
        try
        {
            var f = new FileInfo(path); if (!f.Exists) return ""; long changed = 0;
            if (Path.DirectorySeparatorChar == '\\') { var h = CreateFileW(path, 0x80, 7, 0, 3, 0, 0); if (h != -1) { if (GetFileInformationByHandleEx(h, 0, out var t, Marshal.SizeOf(typeof(Times)))) changed = t.Changed; CloseHandle(h); } }
            return FormattableString.Invariant($"{f.Length}.{f.LastWriteTimeUtc.Ticks}.{changed}");
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException) { return ""; }
    }
}

/// <summary>What a program counts as, and which belong to Windows.</summary>
static class Programs
{
    static readonly Regex StoreApp = new(@"\\WindowsApps\\([^\\_]+)_[^\\]*__([^\\]+)\\", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    /// <summary>What a program counts as: its app's own folder, so its helpers and later versions belong to it, or else just the file.</summary>
    public static string Key(string path)
    {
        var m = StoreApp.Match(path); if (m.Success) return $"store:{m.Groups[1].Value}_{m.Groups[2].Value}".ToLowerInvariant();
        return (Folder(path) ?? path).ToLowerInvariant();
    }
    /// <summary>Parts of Windows. They are never held back: without them the whole PC would be offline, or unprotected.</summary>
    public static bool IsOwn(string path, string windows) => path.StartsWith(windows.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase)
        || Sys.Has(path, @"\ProgramData\Microsoft\Windows Defender\") || Sys.Has(path, @"\Program Files\Windows Defender\");
    /// <summary>A program that could be asked about at all.</summary>
    public static bool Counts(string? path, string windows, string? me) => path != null && path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && !IsOwn(path, windows) && !Sys.Same(path, me);
    public static bool IsNew(string? path, HashSet<string> known, string windows, string? me) => Counts(path, windows, me) && !known.Contains(Key(path!));

    /// <summary>The app's own folder. Null when it shares its folder with other apps, such as in Windows or Downloads.</summary>
    public static string? Folder(string exe)
    {
        // Office apps share one folder, and blocking Word must not block Excel.
        if (Sys.Has(exe, @"\Microsoft Office\") || Sys.Has(exe, @"\Common Files\")) return null;
        var parts = exe.Split('\\'); string Up(int n) => string.Join("\\", parts.Take(n));
        // Steam keeps every game in one folder, on any drive, and blocking one game must not block the others.
        for (int i = 0; i < parts.Length; i++) if (Sys.Same(parts[i], "steamapps")) return i + 1 < parts.Length && Sys.Same(parts[i + 1], "common") && parts.Length - 1 >= i + 3 ? Up(i + 3) : null;
        for (int i = 0; i < parts.Length - 2; i++)
        {
            bool root = Sys.Same(parts[i], "Program Files") || Sys.Same(parts[i], "Program Files (x86)") || Sys.Same(parts[i], "Programs") && i > 1 && Sys.Same(parts[i - 1], "Local");
            // Apps like Discord live in a new folder after every update: ...\Local\Discord\app-1.0.9\Discord.exe
            if (i > 1 && Sys.Same(parts[i], "Local") && Sys.Same(parts[i - 1], "AppData") && parts.Length - 2 - i >= 2 && parts[i + 2].StartsWith("app-", StringComparison.OrdinalIgnoreCase)) return Up(i + 2);
            // Makers such as Google or Microsoft keep several apps in one folder, so go one deeper when there is one.
            if (root) return Up(Math.Min(parts.Length - 1, i + (parts.Length - 2 - i >= 2 ? 3 : 2)));
        }
        return null;
    }
    /// <summary>Two programs can share a file name, and rules are removed by name, so each name must be different.</summary>
    public static string Mark(string path) { using var h = SHA256.Create(); return BitConverter.ToString(h.ComputeHash(Encoding.UTF8.GetBytes(path.ToLowerInvariant()))).Replace("-", "").Substring(0, 6); }
}

/// <summary>Several values in one line, for the pipe between Deskhand and its helper.</summary>
sealed class Pack
{
    readonly List<string> _l; int _at;
    public Pack() => _l = []; public Pack(string line) => _l = [.. line.Split('\t')];
    public override string ToString() => string.Join("\t", _l);
    public Pack Add(string? s) { _l.Add(s == null ? "-" : "'" + s.Replace("\\", "\\\\").Replace("\t", "\\t").Replace("\n", "\\n").Replace("\r", "\\r")); return this; }
    public Pack Add(int n) { _l.Add(n.ToString(CultureInfo.InvariantCulture)); return this; }
    public Pack Add<T>(ICollection<T>? l, Action<Pack, T> each) { Add(l?.Count ?? -1); foreach (var x in l ?? []) each(this, x); return this; }
    string Next() => _at < _l.Count ? _l[_at++] : throw new FormatException("The order is too short.");
    public string? Maybe()
    {
        var s = Next(); if (s == "-") return null; if (s == "" || s[0] != '\'') throw new FormatException("Not a text: " + s); var b = new StringBuilder();
        for (int i = 1; i < s.Length; i++) b.Append(s[i] != '\\' || ++i >= s.Length ? s[Math.Min(i, s.Length - 1)] : s[i] switch { 't' => '\t', 'n' => '\n', 'r' => '\r', var c => c });
        return b.ToString();
    }
    public string Text() => Maybe() ?? throw new FormatException("A text is missing.");
    public int Number() => int.Parse(Next(), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture);
    public List<T>? List<T>(Func<Pack, T> each) { int n = Number(); if (n < 0) return null; if (n > 200_000) throw new FormatException("Too many."); var l = new List<T>(); while (n-- > 0) l.Add(each(this)); return l; }
}
