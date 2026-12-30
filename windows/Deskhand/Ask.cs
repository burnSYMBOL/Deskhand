using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using System.Text.RegularExpressions;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>Which programs are new. The helper with administrator rights hears from Windows whenever a program starts, and holds a new one back. The user is asked when it tries to connect.</summary>
public static partial class Newcomer
{
    [GeneratedRegex(@"\\WindowsApps\\([^\\_]+)_[^\\]*__([^\\]+)\\", RegexOptions.IgnoreCase)] private static partial Regex StoreApp();
    /// <summary>What a program counts as: its app's own folder, so its helpers and later versions belong to it, or else just the file.</summary>
    public static string Key(string path)
    {
        if (StoreApp().Match(path) is { Success: true } m) return $"store:{m.Groups[1].Value}_{m.Groups[2].Value}".ToLowerInvariant();
        return (Net.Folder(path) ?? path).ToLowerInvariant();
    }
    /// <summary>Parts of Windows. They are never held back: without them the whole PC would be offline, or unprotected.</summary>
    public static bool IsOwn(string path, string windows) => path.StartsWith(windows.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase)
        || path.Contains(@"\ProgramData\Microsoft\Windows Defender\", StringComparison.OrdinalIgnoreCase) || path.Contains(@"\Program Files\Windows Defender\", StringComparison.OrdinalIgnoreCase);
    public static bool IsNew(string? path, HashSet<string> known, string windows, string? me) =>
        path != null && path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && !IsOwn(path, windows) && !path.Equals(me, StringComparison.OrdinalIgnoreCase) && !known.Contains(Key(path));

    /// <summary>Everything that is on this PC now, so only what comes later is new. Takes a moment.</summary>
    public static List<string> Present()
    {
        var all = new HashSet<string>(); if (!OperatingSystem.IsWindows()) return [];
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        foreach (var (dir, deep) in new[] { (Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), 5), (Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), 5), (local, 4), (Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), 4), (Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), 4) })
            try { if (Directory.Exists(dir)) foreach (var f in Directory.EnumerateFiles(dir, "*.exe", new EnumerationOptions { RecurseSubdirectories = true, MaxRecursionDepth = deep, IgnoreInaccessible = true })) if (!f.Contains(@"\Temp\", StringComparison.OrdinalIgnoreCase)) all.Add(Key(f)); } catch (IOException) { }
        foreach (var p in Running()) all.Add(Key(p));
        return [.. all];
    }
    internal static List<string> Running() => [.. Pids().Select(p => p.Path)];
    internal static List<(uint Pid, string Path)> Pids() { var l = new List<(uint, string)>(); foreach (var p in System.Diagnostics.Process.GetProcesses()) using (p) if (p.Id > 4 && Win.PathOf((uint)p.Id) is { } x) l.Add(((uint)p.Id, x)); return l; }
}

/// <summary>Who signed a program. Says who made it, not whether it is safe.</summary>
public static unsafe class Maker
{
    static readonly Dictionary<string, string?> Had = new(StringComparer.OrdinalIgnoreCase);
    public static string Text(string? name) => name == null ? "No known maker" : "Made by " + name;
    public static bool Seen(string path, out string? name) { lock (Had) return Had.TryGetValue(path, out name); }
    /// <summary>Null when nobody known signed it. Reads the whole file, so never on the window's thread.</summary>
    public static string? Of(string path)
    {
        if (Seen(path, out var n)) return n;
        if (OperatingSystem.IsWindows()) try { if (Holds(path)) {
#pragma warning disable SYSLIB0057 // the only way to read the certificate out of a program
            using var c = new X509Certificate2(X509Certificate.CreateFromSignedFile(path)); n = Name(c.Subject);
#pragma warning restore SYSLIB0057
        } } catch (Exception e) when (e is System.Security.Cryptography.CryptographicException or IOException) { }
        lock (Had) Had[path] = n; return n;
    }
    /// <summary>The organization in CN=..., O="Discord, Inc.", C=US</summary>
    public static string? Name(string subject)
    {
        foreach (var part in new[] { "O", "CN" }) if (Regex.Match(subject, $@"(?:^|,\s*){part}=(?:""((?:[^""]|"""")*)""|([^,]*))") is { Success: true } m && (m.Groups[1].Value + m.Groups[2].Value).Trim() is { Length: > 0 } s) return s.Contains('@') ? null : s.Replace("\"\"", "\"");
        return null;
    }
    [StructLayout(LayoutKind.Sequential)] struct FileInfo { public uint Size; public char* Path; public nint Handle, Known; }
    [StructLayout(LayoutKind.Sequential)] struct TrustData { public uint Size; public nint Policy, Sip; public uint Ui, Revocation, Kind; public FileInfo* File; public uint State; public nint StateData, Url; public uint Flags, Context; public nint Settings; }
    [DllImport("wintrust")] static extern int WinVerifyTrust(nint w, ref Guid action, ref TrustData d);
    /// <summary>Whether the signature is whole and comes from somebody Windows knows. Doesn't go online for it.</summary>
    static bool Holds(string path)
    {
        fixed (char* p = path) { var f = new FileInfo { Size = (uint)sizeof(FileInfo), Path = p }; var d = new TrustData { Size = (uint)sizeof(TrustData), Ui = 2, Kind = 1, File = &f, Flags = 0x1000 }; var a = new Guid("00AAC56B-CD44-11d0-8CC2-00C04FC295EE"); return WinVerifyTrust(0, ref a, ref d) == 0; }
    }
}

/// <summary>The question, in the corner of the screen. It never takes the keyboard, so nobody says yes by typing.</summary>
static class Ask
{
    public static readonly List<string> Wants = []; static readonly HashSet<string> Later = []; static Floating? _w;
    public static void Want(string path)
    {
        var k = Newcomer.Key(path); if (!Prefs.Now.AskOn || Later.Contains(k) || Prefs.Now.AskKnown.Contains(k) || Wants.Any(w => Newcomer.Key(w) == k)) return;
        Wants.Add(path); Show(); if (!Maker.Seen(path, out _)) Task.Run(() => Maker.Of(path)).ContinueWith(_ => Dispatcher.UIThread.Post(Show));
    }
    public enum Answer { Allow, Block, Later }
    public static async void Say(string path, Answer a)
    {
        var k = Newcomer.Key(path); Wants.Remove(path);
        if (a == Answer.Later) Later.Add(k);
        else Prefs.Set(p => { p.AskKnown = [.. p.AskKnown.Append(k).Distinct()]; if (a == Answer.Block) p.Block(Traffic.Name(path)); });
        Show();
        if (a != Answer.Later && OperatingSystem.IsWindows() && await Task.Run(Net.Apply) is { } no) { Side.Trouble = no; Side.Tell(); }
    }
    /// <summary>The mode was switched off, or a program was answered for some other way.</summary>
    public static void Update()
    {
        var p = Prefs.Now; if (!p.AskOn || !p.NetOn) { Later.Clear(); if (Wants.Count == 0) return; Wants.Clear(); Show(); }
        else if (Wants.RemoveAll(w => p.AskKnown.Contains(Newcomer.Key(w))) > 0) Show();
    }
    static void Show()
    {
        if (Program.Headless) return; _w?.Close(); _w = null; if (Wants.Count == 0) return;
        Ui.Dark = Application.Current?.ActualThemeVariant == Avalonia.Styling.ThemeVariant.Dark;
        var w = _w = new Floating(true) { Content = View(Wants[0], Wants.Count - 1, Say), SizeToContent = SizeToContent.WidthAndHeight };
        w.Opened += (_, _) => { if (w.Screens.Primary is { } s) { var a = s.WorkingArea; w.Position = new(a.Right - (int)((w.Bounds.Width + 14) * s.Scaling), a.Bottom - (int)((w.Bounds.Height + 14) * s.Scaling)); } }; w.Show();
    }
    public static Control View(string path, int more, Action<string, Answer> say)
    {
        bool seen = Maker.Seen(path, out var maker); var a = Traffic.Name(path);
        var title = Ui.T(a.Name + " wants to go online", 14, FontWeight.SemiBold); title.TextWrapping = TextWrapping.Wrap; var where = Ui.T(path, 11, c: Ui.B(Ui.Soft)); where.TextTrimming = TextTrimming.PrefixCharacterEllipsis; ToolTip.SetTip(where, path);
        var words = Ui.Col(3, title, Ui.T(seen ? Maker.Text(maker) : " ", 12, c: Ui.B(seen && maker == null ? Ui.Warn : Ui.Soft)), where);
        var x = Ui.Plain(Ui.Icon("x", 13, Ui.B(Ui.Soft), 2.4), "Decide later", () => say(path, Answer.Later)); x.Width = x.Height = 26; x.VerticalAlignment = VerticalAlignment.Top; ToolTip.SetTip(x, "Decide later. It stays offline until then");
        var top = new Grid { ColumnDefinitions = new("Auto,*,Auto"), ColumnSpacing = 12 }; top.Children.Add(Ui.AppIcon(path, 40)); Grid.SetColumn(words, 1); Grid.SetColumn(x, 2); top.Children.Add(words); top.Children.Add(x);
        var foot = Ui.Split(Ui.T(more > 0 ? more + " more" : "", 11.5, c: Ui.B(Ui.Soft)), Ui.Row(8, Ui.Push("Keep offline", () => say(path, Answer.Block)), Ui.Push("Allow", () => say(path, Answer.Allow), true)));
        return new Border { Width = 370, Background = Ui.B(Ui.Card), BorderBrush = Ui.B(Ui.Line), BorderThickness = new(1), CornerRadius = new(8), Padding = new(16), Child = Ui.Col(14, top, foot) };
    }
}
