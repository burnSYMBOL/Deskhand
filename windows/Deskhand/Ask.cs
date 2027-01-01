using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using System.Text.RegularExpressions;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>Which programs were here before.</summary>
public static class Newcomer
{
    public static string Key(string path) => Programs.Key(path);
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
    /// <summary>Until 1.11.1 all of Steam's games counted as one app, or went by their file. Those that were known stay known.</summary>
    internal static List<string> Games(List<string> known, Func<string, IEnumerable<string>> folders) => [.. known.SelectMany(k => k.EndsWith(@"\steamapps") ? folders(k + @"\common").Select(f => f.ToLowerInvariant()).Append(k) : Sys.Has(k, @"\steamapps\") ? [Key(k)] : [k]).Distinct()];
    internal static List<string> Running() => [.. Sys.Running().Select(p => p.Value)];
}

/// <summary>Who signed a program. Says who made it, not whether it is safe.</summary>
public static unsafe class Maker
{
    static readonly Dictionary<string, string?> Had = new(StringComparer.OrdinalIgnoreCase);
    public static string Text(string? name) => name == null ? "No known maker" : "Made by " + name;
    public static bool Seen(string path, out string? name) { lock (Had) return Had.TryGetValue(path, out name); }
    /// <summary>Null when nobody known signed it. Reads the whole file, so never on the window's thread.</summary>
    public static string? Of(string path, bool again = false)
    {
        if (Seen(path, out var n) && !again) return n; n = null;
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
    /// <summary>How much of the corner the question takes.</summary>
    internal static double Height => _w?.Bounds.Height ?? 0;
    public static void Want(string path)
    {
        var k = Newcomer.Key(path); if (!Prefs.Now.AskOn || Later.Contains(k) || Prefs.Now.AskKnown.Contains(k) || Wants.Any(w => Newcomer.Key(w) == k)) return;
        Wants.Add(path); Show(); if (!Maker.Seen(path, out _)) Task.Run(() => Maker.Of(path)).ContinueWith(_ => Dispatcher.UIThread.Post(Show));
    }
    /// <summary>A program that may go online isn't made by who made it before. It is cut off, and asked about again.</summary>
    public static async void Again(string path, string was)
    {
        if (!Prefs.Now.AskOn || !Prefs.Now.NetOn) return; var k = Newcomer.Key(path); if (!Prefs.Now.AskKnown.Contains(k)) return;
        Prefs.Set(p => p.AskKnown = [.. p.AskKnown.Where(x => x != k)]); Was[k] = was; Want(path);
        if (OperatingSystem.IsWindows() && await Task.Run(Net.Apply) is { } no) { Side.Trouble = no; Side.Tell(); }
    }
    static readonly Dictionary<string, string> Was = [];
    public enum Answer { Allow, Block, Later }
    public static async void Say(string path, Answer a)
    {
        var k = Newcomer.Key(path); Wants.Remove(path);
        if (a == Answer.Allow) { Makers.Accept(path); Was.Remove(k); }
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
    static List<AppRef> _open = [];
    /// <summary>These blocked apps got online again through an update, and Windows wants a yes before they can be blocked.</summary>
    internal static void Renew(List<AppRef> open) { if (open.Select(a => a.Id).SequenceEqual(_open.Select(a => a.Id))) return; _open = open; Show(); }
    static async void Renewed(bool yes) { _open = []; Show(); if (yes && await Task.Run(Net.Apply) is { } no) { Side.Trouble = no; Side.Tell(); } }
    internal static Control RenewCard(List<AppRef> l, Action<bool> say)
    {
        var name = l.Count == 1 ? l[0].Name : l[0].Name + " and " + (l.Count - 1) + " more"; var t = Ui.T(name + (l.Count == 1 ? " was" : " were") + " updated", 14, FontWeight.SemiBold); t.TextWrapping = TextWrapping.Wrap;
        var note = Ui.Note("The new version isn't blocked yet. Windows asks for permission to block it."); note.TextWrapping = TextWrapping.Wrap;
        var top = new Grid { ColumnDefinitions = new("Auto,*"), ColumnSpacing = 12 }; top.Children.Add(Ui.AppIcon(l[0].Path, 40)); var words = Ui.Col(3, t, note); Grid.SetColumn(words, 1); top.Children.Add(words);
        return new Border { Width = 370, Background = Ui.B(Ui.Card), BorderBrush = Ui.B(Ui.Line), BorderThickness = new(1), CornerRadius = new(8), Padding = new(16), Child = Ui.Col(14, top, Ui.Split(new Panel(), Ui.Row(8, Ui.Push("Not now", () => say(false)), Ui.Push("Block again", () => say(true), true)))) };
    }
    internal static void Show()
    {
        if (Program.Headless) return; _w?.Close(); _w = null; if (Wants.Count == 0 && _open.Count == 0 && StartNews.New.Count == 0) return;
        Ui.Dark = Application.Current?.ActualThemeVariant == Avalonia.Styling.ThemeVariant.Dark;
        var w = _w = new Floating(true) { Content = Wants.Count == 0 ? _open.Count > 0 ? RenewCard(_open, Renewed) : StartNews.Card() : View(Wants[0], Wants.Count - 1, Say, Was.GetValueOrDefault(Newcomer.Key(Wants[0]))), SizeToContent = SizeToContent.WidthAndHeight };
        w.Opened += (_, _) => { if (w.Screens.Primary is { } s) { var a = s.WorkingArea; w.Position = new(a.Right - (int)((w.Bounds.Width + 14) * s.Scaling), a.Bottom - (int)((w.Bounds.Height + 14) * s.Scaling)); } }; w.Show();
    }
    public static Control View(string path, int more, Action<string, Answer> say, string? was = null)
    {
        bool seen = Maker.Seen(path, out var maker); var a = Traffic.Name(path);
        var title = Ui.T(was != null ? a.Name + " is not from the same maker any more" : a.Name + " wants to go online", 14, FontWeight.SemiBold); title.TextWrapping = TextWrapping.Wrap; var where = Ui.T(path, 11, c: Ui.B(Ui.Soft)); where.TextTrimming = TextTrimming.PrefixCharacterEllipsis; ToolTip.SetTip(where, path);
        static string Low(string t) => char.ToLowerInvariant(t[0]) + t[1..];
        var words = Ui.Col(3, title, Ui.T(!seen ? " " : was != null ? "Now: " + Low(Maker.Text(maker)) : Maker.Text(maker), 12, c: Ui.B(seen && maker == null ? Ui.Warn : Ui.Soft)), where);
        if (was != null) words.Children.Insert(1, Ui.T("Before: " + Low(Maker.Text(was)), 12, c: Ui.B(Ui.Soft)));
        var x = Ui.Plain(Ui.Icon("x", 13, Ui.B(Ui.Soft), 2.4), "Decide later", () => say(path, Answer.Later)); x.Width = x.Height = 26; x.VerticalAlignment = VerticalAlignment.Top; ToolTip.SetTip(x, "Decide later. It stays offline until then");
        var top = new Grid { ColumnDefinitions = new("Auto,*,Auto"), ColumnSpacing = 12 }; top.Children.Add(Ui.AppIcon(path, 40)); Grid.SetColumn(words, 1); Grid.SetColumn(x, 2); top.Children.Add(words); top.Children.Add(x);
        var foot = Ui.Split(Ui.T(more > 0 ? more + " more" : "", 11.5, c: Ui.B(Ui.Soft)), Ui.Row(8, Ui.Push("Keep offline", () => say(path, Answer.Block)), Ui.Push("Allow", () => say(path, Answer.Allow), true)));
        return new Border { Width = 370, Background = Ui.B(Ui.Card), BorderBrush = Ui.B(Ui.Line), BorderThickness = new(1), CornerRadius = new(8), Padding = new(16), Child = Ui.Col(14, top, foot) };
    }
}
