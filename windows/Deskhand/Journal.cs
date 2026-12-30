using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>One line of the log: a program, a place, and when. The same again within a minute is counted, not repeated.</summary>
public sealed class Visit
{
    [JsonPropertyName("t")] public long At { get; set; } // seconds since 1970
    [JsonPropertyName("a")] public string Name { get; set; } = "";
    [JsonPropertyName("p")] public string Path { get; set; } = "";
    [JsonPropertyName("h")] public string Host { get; set; } = "";
    [JsonPropertyName("o")] public int Port { get; set; }
    [JsonPropertyName("c"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public bool Incoming { get; set; }
    [JsonPropertyName("n")] public int N { get; set; } = 1;
    [JsonIgnore] public string Id => Path == "" ? Name : Path.ToLowerInvariant();
    public bool Same(Visit o) => Id == o.Id && Place(o) && Math.Abs(At - o.At) < 60;
    public bool Place(Visit o) => Host == o.Host && Port == o.Port && Incoming == o.Incoming;
    public Visit Copy() => (Visit)MemberwiseClone();
}

/// <summary>Writes down which program connected where, if the user wants that. While it is on, the helper with administrator rights
/// passes on what Windows reports, and nothing happens in between. Should those reports not work on this PC, it reads Windows' own list once a second instead. Off, it does nothing at all. The file stays on this PC.</summary>
public static unsafe class Journal
{
    public const long Keep = 30L * 86400; const int Most = 20_000_000;
    public static string File = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Deskhand", "connections.log");
    static readonly Lock Gate = new(); static Timer? _look; static HashSet<string> _open = []; static readonly List<Visit> Batch = []; static long _wrote; static Timer? _soon;
    public static long Clock => DateTimeOffset.UtcNow.ToUnixTimeSeconds();

    public static void Update()
    {
        lock (Gate)
        {
            bool on = Prefs.Now.LogOn && OperatingSystem.IsWindows(), want = on && Net.NoFlows; if (on != _on) { _on = on; if (on) Trim(); else Write(); }
            if (want == (_look != null)) return;
            if (want) { _open = []; _look = new(_ => { if (!Monitor()) return; }, null, 0, 1000); } else { _look!.Dispose(); _look = null; Write(); }
        }
    }
    static bool _on;
    internal static bool Ticking => _look != null;
    /// <summary>Windows reported a connection. Several in a row are written together, three seconds after the first.</summary>
    internal static void Heard(Visit v)
    {
        v.Name = v.Path == "" ? "Windows" : Traffic.Name(v.Path).Name;
        lock (Gate) { if (!Prefs.Now.LogOn || _look != null) return; Add(v); if (_soon == null) _soon = new(_ => { lock (Gate) { _soon?.Dispose(); _soon = null; Write(); } }, null, 3000, Timeout.Infinite); }
    }
    static bool Monitor()
    {
        if (!Gate.TryEnter()) return false; // the last look is still going
        try
        {
            if (_look == null) return false; long tick = Environment.TickCount64; var rows = new List<Link>(); var doors = new HashSet<int>();
            void Add(Link l) { if (l.State == LinkState.Waiting) doors.Add(l.Port); else if (l.Pid != 0 && l.State is LinkState.Open or LinkState.Connecting) rows.Add(l); }
            Traffic.Table(2, 24, r => Add(Links.Tcp4(r, tick))); Traffic.Table(23, 56, r => Add(Links.Tcp6(r, tick)));
            Look(rows, doors, Clock); if (Batch.Count > 0 && Clock - _wrote >= 3) Write();
        }
        catch (Exception e) { Program.Log("Log: " + e.Message); }
        finally { Gate.Exit(); }
        return true;
    }
    /// <summary>Notes every connection that wasn't there at the last look. One is incoming when a program was waiting on the very port it arrived at.</summary>
    internal static void Look(List<Link> rows, HashSet<int> doors, long now)
    {
        foreach (var l in rows) if (!_open.Contains(l.Id) && !System.Net.IPAddress.IsLoopback(l.Address) && !l.Address.IsIPv6LinkLocal) Add(new() { At = now, Name = l.App.Name, Path = l.App.Path, Host = l.Address.ToString(), Port = l.Port, Incoming = doors.Contains(LocalPort(l.Local)) });
        _open = [.. rows.Select(r => r.Id)];
    }
    static int LocalPort(string s) => int.TryParse(s.AsSpan(s.LastIndexOf(':') + 1), out int p) ? p : 0;
    static void Add(Visit v) { if (Batch.FindLast(b => b.Same(v)) is { } b) { b.N += v.N; b.At = v.At; } else Batch.Add(v); }
    internal static List<Visit> Taken() { var l = Batch.ToList(); Batch.Clear(); return l; }

    // ---- The file ----
    static void Write()
    {
        _wrote = Clock; if (Batch.Count == 0) return; var s = new StringBuilder(); foreach (var v in Batch) s.Append(JsonSerializer.Serialize(v)).Append('\n'); Batch.Clear();
        try { Directory.CreateDirectory(System.IO.Path.GetDirectoryName(File)!); using (var f = new FileStream(File, FileMode.Append, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete)) f.Write(Encoding.UTF8.GetBytes(s.ToString())); if (new FileInfo(File).Length > Most) Trim(); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Program.Log("Log: " + e.Message); }
    }
    static void Trim()
    {
        try { if (!System.IO.File.Exists(File)) return; var old = System.IO.File.ReadAllText(File); var now = Trimmed(old, Clock); if (now.Length == old.Length) return; System.IO.File.WriteAllText(File + ".new", now); System.IO.File.Move(File + ".new", File, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Program.Log("Log: " + e.Message); }
    }
    /// <summary>Lets go of what is older than 30 days, and of the older half when it still is too big.</summary>
    public static string Trimmed(string s, long now, int most = Most)
    {
        var l = s.Split('\n').Where(x => Read(x) is { } v && now - v.At < Keep).ToList(); if (l.Sum(x => x.Length + 1) > most) l = l[(l.Count / 2)..];
        return string.Concat(l.Select(x => x + "\n"));
    }
    static Visit? Read(string line) { if (line.Length < 2) return null; try { return JsonSerializer.Deserialize<Visit>(line); } catch (JsonException) { return null; } }
    public static void Clear() { lock (Gate) { Batch.Clear(); try { System.IO.File.Delete(File); } catch (IOException e) { Program.Log("Log: " + e.Message); } } }
    public static void Finish() { lock (Gate) Write(); }
    public static List<Visit> Load()
    {
        try { if (!System.IO.File.Exists(File)) return []; using var f = new FileStream(File, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete); using var r = new StreamReader(f); return [.. r.ReadToEnd().Split('\n').Select(Read).OfType<Visit>()]; } catch (IOException) { return []; }
    }

    // ---- For the page ----
    public static readonly (string Name, long Seconds)[] Spans = [("Past 5 minutes", 300), ("Past hour", 3600), ("Past day", 86400), ("Past 7 days", 7 * 86400), ("Past 30 days", 30 * 86400)];
    public sealed record Group(string Id, AppRef App, List<Visit> Visits, int N, long Last, bool New, bool Incoming);
    /// <summary>One entry per program, the latest first. New means: never seen before this stretch, in a log that goes back further.</summary>
    public static List<Group> Groups(List<Visit> all, long since, long now)
    {
        long from = now - since; bool further = all.Any(v => v.At < from); var before = all.Where(v => v.At < from).Select(v => v.Id).ToHashSet();
        return [.. all.Where(v => v.At >= from).GroupBy(v => v.Id).Select(g =>
        {
            var l = new List<Visit>(); foreach (var v in g) if (l.Find(x => x.Place(v)) is { } h) { h.N += v.N; h.At = Math.Max(h.At, v.At); } else l.Add(v.Copy());
            var a = g.First(); return new Group(g.Key, new(a.Name, a.Path), [.. l.OrderByDescending(x => x.At)], l.Sum(x => x.N), l.Max(x => x.At), further && !before.Contains(g.Key), l.Any(x => x.Incoming));
        }).OrderByDescending(g => g.Last)];
    }
    /// <summary>For a spreadsheet, or for somebody who knows about these things.</summary>
    public static string Table(IEnumerable<Visit> all)
    {
        static string Q(string s) => "\"" + (s is ['=' or '+' or '-' or '@', ..] ? "'" + s : s).Replace("\"", "\"\"") + "\""; // a name must not become a formula
        return "Time,App,Address,Port,Direction,Count,Program\r\n" + string.Concat(all.Select(v => $"{DateTimeOffset.FromUnixTimeSeconds(v.At):yyyy-MM-ddTHH:mm:ssZ},{Q(v.Name)},{Q(v.Host)},{v.Port},{(v.Incoming ? "in" : "out")},{v.N},{Q(v.Path)}\r\n"));
    }
}

/// <summary>The log on the page "Internet": programs on the left, where the chosen one connected on the right.</summary>
public sealed partial class MainWindow
{
    internal List<Visit>? Visits; long _logSize = -1; int _span = 1; string? _logApp; StackPanel? _logLeft; Border? _logRight; string _logShown = "";
    /// <summary>Reads the file again when it has grown.</summary>
    internal async Task ReadLog()
    {
        long n = File.Exists(Journal.File) ? new FileInfo(Journal.File).Length : 0; if (n == _logSize) return; _logSize = n;
        var l = await Task.Run(Journal.Load); Visits = l; FillLog();
        await Task.Run(() => { foreach (var p in l.Select(v => v.Path).Where(p => p != "" && !IsWindows(p)).Distinct()) if (!Maker.Seen(p, out _)) Maker.Of(p); }); FillLog();
    }
    static bool IsWindows(string p) => p == "" || p.Contains(@"\Windows\", StringComparison.OrdinalIgnoreCase);
    Control LogView(Control top)
    {
        _logShown = ""; _logSize = -1; var P = Prefs.Now;
        var find = new TextBox { Text = _find, PlaceholderText = "Find an app, address or port", BorderThickness = new(0), Background = Brushes.Transparent, FontSize = 13 }; AutomationProperties.SetName(find, "Find in the log"); find.TextChanged += (_, _) => { _find = find.Text ?? ""; FillLog(); };
        Button more = null!; more = Ui.Plain(Ui.Icon("more", 16, Ui.B(Ui.Soft), 3), "Options for the log", () =>
        {
            var m = new MenuFlyout(); void Add(string t, Action a) { var i = new MenuItem { Header = t, IsEnabled = Visits?.Count > 0 }; i.Click += (_, _) => a(); m.Items.Add(i); }
            Add("Save as a spreadsheet…", () => _ = SaveLog()); Add("Clear the log…", () => ClearLog()); m.ShowAt(more);
        }); more.Width = more.Height = 30;
        var keep = Ui.Switch("Keep a log", P.LogOn, v => _ = ApplyNet(p => p.LogOn = v), .85);
        var bar = new Grid { ColumnDefinitions = new("Auto,Auto,Auto,*,Auto"), ColumnSpacing = 12, Margin = new(14, 5) }; Control[] cells = [Ui.Row(9, Ui.T("Keep a log", 12.5), keep), Ui.Pick("Time", [.. Journal.Spans.Select(s => s.Name)], _span, i => { _span = i; FillLog(); }), Ui.Icon("search", 14, Ui.B(Ui.Soft)), find, more];
        for (int i = 0; i < cells.Length; i++) { Grid.SetColumn(cells[i], i); bar.Children.Add(cells[i]); }
        _logLeft = new StackPanel { Margin = new(6), Spacing = 2 }; _logRight = new Border { BorderBrush = Ui.B(Ui.Line), BorderThickness = new(1, 0, 0, 0) };
        var body = new Grid { ColumnDefinitions = new("290,*") }; body.Children.Add(new ScrollViewer { Content = _logLeft }); Grid.SetColumn(_logRight, 1); body.Children.Add(_logRight);
        var foot = Ui.Note("Unknown isn't the same as harmful, and this list can't spot a virus by itself. If something looks wrong, cut it off here, then check the program."); foot.Margin = new(14, 8);
        var box = new DockPanel(); var strip = new Border { Child = bar, BorderBrush = Ui.B(Ui.Line), BorderThickness = new(0, 0, 0, 1) }; var low = new Border { Child = foot, BorderBrush = Ui.B(Ui.Line), BorderThickness = new(0, 1, 0, 0) }; DockPanel.SetDock(strip, Dock.Top); DockPanel.SetDock(low, Dock.Bottom); box.Children.AddRange([strip, low, body]);
        var card = Ui.Box(box); card.Margin = new(0, 14, 0, 0); Grid.SetRow(card, 1); var all = new Grid { RowDefinitions = new("Auto,*"), Margin = new(24, 24, 24, 20) }; all.Children.Add(top); all.Children.Add(card);
        FillLog(); if (!Program.Headless) _ = ReadLog(); return all;
    }
    internal void FillLog()
    {
        if (_logLeft == null || _logRight == null) return; var f = _find.Trim(); const StringComparison C = StringComparison.CurrentCultureIgnoreCase;
        var g = Journal.Groups(Visits ?? [], Journal.Spans[_span].Seconds, Journal.Clock).Where(x => f == "" || x.App.Name.Contains(f, C) || x.Visits.Any(v => v.Host.Contains(f, C) || v.Port.ToString() == f)).ToList(); var now = g.Find(x => x.Id == _logApp) ?? g.FirstOrDefault();
        var key = now?.Id + "|" + Prefs.Now.LogOn + Ui.Dark + (now != null && Off(now.App)) + string.Join("|", g.Select(x => x.Id + x.N + x.New + x.Last + (Maker.Seen(x.App.Path, out var s) ? s ?? "-" : "?"))); if (key == _logShown) return; _logShown = key; // nothing changed: leave the list alone
        _logLeft.Children.Clear();
        if (now == null)
        {
            _logRight.Child = Ui.Col(6, Ui.T((Visits?.Count ?? 0) == 0 ? Prefs.Now.LogOn ? "Nothing has connected yet." : "The log is off." : f == "" ? "Nothing connected in this time." : $"Nothing matches “{f}”.", 14, FontWeight.Medium).Mid(), Ui.T("The log notes which app connected where and when, up to 30 days back.", 12.5, c: Ui.B(Ui.Soft)).Mid(), Ui.T("It never leaves this PC.", 12.5, c: Ui.B(Ui.Soft)).Mid()).Mid(); return;
        }
        foreach (var x in g)
        {
            var chips = Ui.Row(4); void Chip(string t, Color c) => chips.Children.Add(new Border { Background = Ui.B(c, .14), CornerRadius = new(8), Padding = new(6, 1), Child = Ui.T(t, 10, FontWeight.SemiBold, Ui.B(c)) });
            if (x.New) Chip("New", Ui.Brand); if (x.Incoming) Chip("Came in", Ui.Warn); if (!IsWindows(x.App.Path) && Maker.Seen(x.App.Path, out var mk) && mk == null) Chip("No known maker", Ui.Warn);
            var name = Ui.T(x.App.Name, 12.5, FontWeight.Medium); name.TextTrimming = TextTrimming.CharacterEllipsis; var words = Ui.Col(3, name); if (chips.Children.Count > 0) words.Children.Add(chips);
            var left = new Grid { ColumnDefinitions = new("Auto,*"), ColumnSpacing = 10 }; left.Children.Add(Ui.AppIcon(x.App.Path == "" ? null : x.App.Path, 26)); words.VerticalAlignment = VerticalAlignment.Center; Grid.SetColumn(words, 1); left.Children.Add(words);
            var count = Ui.T(x.N.ToString("N0"), 12); var at = Ui.T(Time(x.Last), 11, c: Ui.B(Ui.Soft)); count.HorizontalAlignment = at.HorizontalAlignment = HorizontalAlignment.Right;
            var b = Ui.Plain(Ui.Split(left, Ui.Col(2, count, at), 6), $"Log: {x.App.Name}", () => { _logApp = x.Id; _logShown = ""; FillLog(); }); b.HorizontalAlignment = b.HorizontalContentAlignment = HorizontalAlignment.Stretch; b.Height = 46; b.Padding = new(8, 0); b.CornerRadius = new(6); if (x == now) b.Background = Ui.B(Ui.Brand, .14); _logLeft.Children.Add(b);
        }
        bool own = IsWindows(now.App.Path), off = Off(now.App); var path = Ui.T(now.App.Path, 11, c: Ui.B(Ui.Soft)); path.TextTrimming = TextTrimming.PrefixCharacterEllipsis; ToolTip.SetTip(path, now.App.Path);
        var acts = Ui.Row(8); if (now.App.Path != "") acts.Children.Add(Ui.Push("Show file", () => System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", $"/select,\"{now.App.Path}\"")))); if (!own) acts.Children.Add(Ui.Push(off ? "Let back on" : "Cut off", () => Flip(now.App)));
        var head = new Border { Height = 54, Padding = new(14, 0), BorderBrush = Ui.B(Ui.Line), BorderThickness = new(0, 0, 0, 1), Child = Ui.Split(Ui.Col(2, Ui.T(own ? "Part of Windows" : Maker.Seen(now.App.Path, out var who) ? Maker.Text(who) : " ", 12.5, FontWeight.Medium), path), acts) };
        var rows = new StackPanel(); int n = 0;
        foreach (var v in now.Visits.Take(300))
        {
            var r = new Grid { ColumnDefinitions = new("Auto,*,130,44,76"), ColumnSpacing = 8 }; var host = Ui.T(v.Host, 12); host.TextTrimming = TextTrimming.CharacterEllipsis; ToolTip.SetTip(host, v.Incoming ? "Came in from outside" : "Went out");
            Control[] c = [Ui.Icon(v.Incoming ? "arrow-down" : "arrow-corner", 11, Ui.B(v.Incoming ? Ui.Warn : Ui.Brand), 2.8), host, Ui.T(Link.PortName(v.Port), 12, c: Ui.B(Ui.Soft)), Ui.T(v.N > 1 ? "×" + v.N : "", 12, c: Ui.B(Ui.Soft)), Ui.T(Time(v.At), 12, c: Ui.B(Ui.Soft))];
            for (int i = 0; i < c.Length; i++) { c[i].VerticalAlignment = VerticalAlignment.Center; if (i > 2) c[i].HorizontalAlignment = HorizontalAlignment.Right; Grid.SetColumn(c[i], i); r.Children.Add(c[i]); }
            rows.Children.Add(new Border { Height = 28, Padding = new(14, 0), Background = n++ % 2 == 1 ? Ui.B(Ui.Line, .35) : Brushes.Transparent, Child = r });
        }
        var right = new DockPanel(); DockPanel.SetDock(head, Dock.Top); right.Children.Add(head); right.Children.Add(new ScrollViewer { Content = rows }); _logRight.Child = right;
    }
    static string Time(long at) { var d = DateTimeOffset.FromUnixTimeSeconds(at).LocalDateTime; return d.Date == DateTime.Today ? d.ToString("t") : d.ToString("MMM d, HH:mm"); }
    async Task SaveLog()
    {
        try { long from = Journal.Clock - Journal.Spans[_span].Seconds; if (await StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions { SuggestedFileName = "Connections.csv", DefaultExtension = "csv" }) is { } f) { await using var s = await f.OpenWriteAsync(); s.SetLength(0); await using var t = new StreamWriter(s, new UTF8Encoding(true)); await t.WriteAsync(Journal.Table((Visits ?? []).Where(v => v.At >= from))); } }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { _netTrouble = "The log could not be saved: " + e.Message; Refresh(); }
    }
    internal Window ClearLog()
    {
        var w = new Window { Title = "Clear the log", Width = 380, SizeToContent = SizeToContent.Height, CanResize = false, WindowStartupLocation = WindowStartupLocation.CenterOwner, Background = Ui.B(Ui.Page), Icon = Icon, ShowInTaskbar = false };
        var cancel = Ui.Push("Cancel", w.Close); cancel.IsCancel = true; w.Content = new Border { Padding = new(22), Child = Ui.Col(18, Ui.Col(5, Ui.T("Clear the whole log?", 15, FontWeight.SemiBold), Ui.Note("This can't be undone.")), Ui.Split(new Panel(), Ui.Row(8, cancel, Ui.Push("Clear", () => { w.Close(); if (!Program.Headless) WindowSide.Send("clearlog"); Visits = []; _logSize = -1; FillLog(); }, true)))) };
        if (Program.Headless) w.Show(); else w.ShowDialog(this); return w;
    }
    /// <summary>The switch beside the views. What is on the PC now counts as answered for, so only later programs are asked about.</summary>
    Control AskSwitch()
    {
        var P = Prefs.Now; bool busy = false;
        async void Turn(bool on, bool all) { if (busy || _netBusy) return; busy = true; var known = on && !all ? await Task.Run(Newcomer.Present) : []; await ApplyNet(p => { p.AskOn = on; p.AskKnown = known; }); if (_netTrouble != null && on) { Set(p => p.AskOn = false); Refresh(); } }
        var s = Ui.Switch("Ask before a new app goes online", P.AskOn, v => Turn(v, false), .85); s.IsEnabled = P.NetOn && !_netBusy; ToolTip.SetTip(s, "You are asked when a new app first tries to connect. Until you answer it stays offline"); var r = Ui.Row(9, Ui.T("Ask before a new app goes online", 12.5), s); if (!P.AskOn) return r;
        Button more = null!; more = Ui.Plain(Ui.Icon("more", 16, Ui.B(Ui.Soft), 3), "Options for asking", () => { var m = new MenuFlyout(); void Add(string t, bool all) { var i = new MenuItem { Header = t }; i.Click += (_, _) => Turn(true, all); m.Items.Add(i); } Add("Ask about the apps I already have too", true); Add("Only ask about apps that are new from now on", false); m.ShowAt(more); }); more.Width = more.Height = 28; more.VerticalAlignment = VerticalAlignment.Center; r.Children.Add(more); return r;
    }
}
