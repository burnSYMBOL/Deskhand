using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;

namespace Deskhand;

/// <summary>What Windows says about the battery.</summary>
public readonly record struct Battery(int Percent, bool Plugged, bool Charging, int Seconds)
{
    [StructLayout(LayoutKind.Sequential)] struct Status { public byte Line, Flag, Percent, Saver; public int Left, Full; }
    [DllImport("kernel32")] static extern bool GetSystemPowerStatus(out Status s);
    public static Battery? Fake;
    /// <summary>Null on a PC without one.</summary>
    public static Battery? Read() => Fake ?? (OperatingSystem.IsWindows() && GetSystemPowerStatus(out var s) ? From(s.Line, s.Flag, s.Percent, s.Left) : null);
    public static Battery? From(byte line, byte flag, byte percent, int left) => flag is 255 || (flag & 128) != 0 || percent > 100 ? null : new Battery(percent, line == 1, (flag & 8) != 0, left);
    public string Words => Charging ? "Charging" : !Plugged ? "On battery" : Percent >= 100 ? "Full" : "Plugged in, not charging";
    public static string Time(int minutes) => minutes < 60 ? $"{minutes} min" : $"{minutes / 60} h {minutes % 60} min";
}

/// <summary>What a program did on battery. Without a name it is the whole PC: how much of the battery went, all the processor time, and for how long.</summary>
public sealed class Drain
{
    [JsonPropertyName("t")] public long At { get; set; }
    [JsonPropertyName("a"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public string? Name { get; set; }
    [JsonPropertyName("p"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public string? Path { get; set; }
    [JsonPropertyName("c")] public double Cpu { get; set; } // seconds
    [JsonPropertyName("g"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public double Gone { get; set; } // percent of the battery
    [JsonPropertyName("s"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public double Seconds { get; set; }
    [JsonPropertyName("u"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public bool Fresh { get; set; } // the charger was pulled out just before
    [JsonIgnore] public string Id => (Path is { Length: > 0 } ? Path : Name ?? "").ToLowerInvariant();
    public Drain Copy() => (Drain)MemberwiseClone();
}

/// <summary>Keeps track of what works while the PC runs on its battery. Windows doesn't tell ordinary programs how much energy each one takes, so this goes by
/// processor time, which Windows counts anyway. It is read when Windows says that the percentage changed or the charger came or went, and not in between.</summary>
public static unsafe class BatteryUse
{
    public const long Keep = 30L * 86400; public const string Own = "Windows";
    public static string File = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Deskhand", "battery-use.log");
    public readonly record struct Count(double Cpu, long Started, string Image);
    static readonly Lock Gate = new(); static nint _percent, _line; static bool _on, _fresh; static (long At, int Percent, Dictionary<uint, Count> Counts, long Clock)? _last;

    public static void Update()
    {
        lock (Gate)
        {
            bool want = Prefs.Now.BatteryUse && OperatingSystem.IsWindows() && Battery.Read() != null; if (want == _on) return; _on = want;
            if (!want) { foreach (var h in new[] { _percent, _line }) if (h != 0) PowerSettingUnregisterNotification(h); _percent = _line = 0; _last = null; return; }
            var ask = new Subscribe { Callback = &Told }; Guid percent = new("A7AD8041-B45A-4CAE-87A3-EECBB468A9E1"), line = new("5D3E9A59-E9D5-4B00-A6BD-FF34FF516548");
            uint a = PowerSettingRegisterNotification(percent, 2, ask, out _percent), b = PowerSettingRegisterNotification(line, 2, ask, out _line); if (a != 0 || b != 0) Program.Log($"Battery news: {a}, {b}");
        }
        Task.Run(() => { Trim(); Look(); });
    }
    [StructLayout(LayoutKind.Sequential)] struct Subscribe { public delegate* unmanaged[Stdcall]<nint, uint, nint, uint> Callback; public nint Context; }
    [DllImport("powrprof")] static extern uint PowerSettingRegisterNotification(in Guid setting, uint flags, in Subscribe s, out nint handle);
    [DllImport("powrprof")] static extern uint PowerSettingUnregisterNotification(nint handle);
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])] static uint Told(nint c, uint kind, nint setting) { Task.Run(() => Look()); return 0; }

    /// <summary>The percentage at the last look, also from before a restart. More than that at the next start means it was charged in between.</summary>
    internal static int Left
    {
        get { try { return int.TryParse(System.IO.File.ReadAllText(File + ".left"), out int n) ? n : 100; } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return 100; } }
        set { try { System.IO.File.WriteAllText(File + ".left", value.ToString(System.Globalization.CultureInfo.InvariantCulture)); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } }
    }
    static void Look(bool end = false)
    {
        lock (Gate)
            try
            {
                if (!_on || Battery.Read() is not { } b) return;
                if (_last is not { } was) { if (b.Plugged) _fresh = true; else { if (b.Percent > Left) _fresh = true; Left = b.Percent; _last = (Journal.Clock, b.Percent, Counts(), DateTime.UtcNow.ToFileTimeUtc()); } return; }
                if (b.Percent == was.Percent && !b.Plugged && !end) return;
                var now = Counts(); Write(Drains(was.Counts, now, was.Clock, Math.Max(0, was.Percent - b.Percent), Journal.Clock - was.At, Journal.Clock, _fresh, Owner));
                _fresh = b.Plugged; Left = b.Percent; _last = b.Plugged || end ? null : (Journal.Clock, b.Percent, now, DateTime.UtcNow.ToFileTimeUtc());
            }
            catch (Exception e) { Program.Log("Battery use: " + e.Message); }
    }
    public static void Finish() => Look(true);
    public static void Clear() { lock (Gate) { _last = null; try { System.IO.File.Delete(File); } catch (IOException e) { Program.Log("Battery use: " + e.Message); } } Look(); }

    // ---- Processor time of every program ----
    [DllImport("ntdll")] static extern int NtQuerySystemInformation(int what, byte* to, uint size, out uint need);
    /// <summary>In one go, also for programs that may not be opened. Only on 64-bit Windows, the only kind Deskhand is made for.</summary>
    public static Dictionary<uint, Count> Counts()
    {
        if (!OperatingSystem.IsWindows()) return []; uint size = 1 << 20;
        for (int i = 0; i < 6; i++, size *= 2)
        {
            var b = new byte[size]; fixed (byte* p = b) { int r = NtQuerySystemInformation(5, p, size, out _); if (r == unchecked((int)0xC0000004)) continue; if (r != 0) return []; return Parse(p); }
        }
        return [];
    }
    static Dictionary<uint, Count> Parse(byte* p)
    {
        var l = new Dictionary<uint, Count>();
        while (true)
        {
            uint next = *(uint*)p, pid = (uint)*(nint*)(p + 80); int len = *(ushort*)(p + 56); var name = *(char**)(p + 64);
            if (pid != 0) l[pid] = new((*(long*)(p + 40) + *(long*)(p + 48)) / 1e7, *(long*)(p + 32), name == null ? "System" : new string(name, 0, len / 2)); // 0 is the time nothing was done
            if (next == 0) return l; p += next;
        }
    }
    /// <summary>How long each program kept the processor busy between two readings, in seconds. One that started in between counts from its start.</summary>
    public static Dictionary<uint, double> Between(Dictionary<uint, Count> a, Dictionary<uint, Count> b, long since)
    {
        var o = new Dictionary<uint, double>();
        foreach (var (pid, n) in b) if (a.TryGetValue(pid, out var w) && w.Started == n.Started) { if (n.Cpu > w.Cpu) o[pid] = n.Cpu - w.Cpu; } else if (n.Started >= since && n.Cpu > 0) o[pid] = n.Cpu;
        return o;
    }
    /// <summary>Parts of Windows count as one.</summary>
    public static AppRef Owner(uint pid, string image)
    {
        var path = pid > 4 ? Win.PathOf(pid) : null; var windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        return path == null || windows != "" && path.StartsWith(windows + "\\", StringComparison.OrdinalIgnoreCase) ? new(Own, "") : Traffic.Name(path);
    }
    public static List<Drain> Drains(Dictionary<uint, Count> a, Dictionary<uint, Count> b, long since, double gone, double seconds, long at, bool fresh, Func<uint, string, AppRef> owner)
    {
        var apps = new Dictionary<string, Drain>(); var use = Between(a, b, since); double all = use.Values.Sum(), least = Math.Max(.02, all / 1000); // not worth asking for a name
        foreach (var (pid, s) in use) { if (s < least) continue; var o = owner(pid, b[pid].Image); var id = (o.Path != "" ? o.Path : o.Name).ToLowerInvariant(); if (!apps.TryGetValue(id, out var d)) apps[id] = d = new() { At = at, Name = o.Name, Path = o.Path }; d.Cpu += s; }
        return [new() { At = at, Cpu = all, Gone = gone, Seconds = seconds, Fresh = fresh }, .. apps.Values.Where(d => d.Cpu >= all / 100).OrderByDescending(d => d.Cpu)];
    }

    // ---- The file ----
    static string Text(IEnumerable<Drain> l) => string.Concat(l.Select(d => JsonSerializer.Serialize(d) + "\n"));
    static void Write(List<Drain> l) { Directory.CreateDirectory(System.IO.Path.GetDirectoryName(File)!); using var f = new FileStream(File, FileMode.Append, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete); f.Write(Encoding.UTF8.GetBytes(Text(l))); }
    static void Trim() { lock (Gate) try { var old = Load(); var now = Trimmed(old, Journal.Clock); if (now.Count == old.Count) return; System.IO.File.WriteAllText(File + ".new", Text(now)); System.IO.File.Move(File + ".new", File, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Program.Log("Battery use: " + e.Message); } }
    /// <summary>Forgets after 30 days, and keeps one line per program and hour of what is older than two.</summary>
    public static List<Drain> Trimmed(List<Drain> l, long now)
    {
        var o = new List<Drain>(); var place = new Dictionary<string, Drain>();
        foreach (var d in l) { if (now - d.At >= Keep) continue; if (now - d.At <= 2 * 86400) { o.Add(d); continue; } var k = d.At / 3600 + " " + d.Id; if (place.TryGetValue(k, out var x)) { x.Cpu += d.Cpu; x.Gone += d.Gone; x.Seconds += d.Seconds; x.Fresh |= d.Fresh; } else { place[k] = x = d.Copy(); o.Add(x); } }
        return o;
    }
    public static List<Drain> Load()
    {
        try { if (!System.IO.File.Exists(File)) return []; using var f = new FileStream(File, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete); using var r = new StreamReader(f); return [.. r.ReadToEnd().Split('\n').Select(Read).OfType<Drain>()]; } catch (IOException) { return []; }
        static Drain? Read(string s) { if (s.Length < 2) return null; try { return JsonSerializer.Deserialize<Drain>(s); } catch (JsonException) { return null; } }
    }

    // ---- For the page ----
    public static readonly (string Name, long Seconds)[] Spans = [("Since unplugged", 0), ("Past day", 86400), ("Past 7 days", 7 * 86400), ("Past 30 days", 30 * 86400)];
    public sealed record Share(AppRef App, double Percent);
    /// <summary>How much of the battery went, how long the PC ran on it, and each program's part of the processor's work.</summary>
    public static (double Gone, double Seconds, List<Share> Apps) Shares(List<Drain> all, int span, long now)
    {
        long from = span == 0 ? all.FindLast(d => d.Fresh)?.At ?? 0 : now - Spans[span].Seconds; var l = all.Where(d => d.At >= from).ToList(); var whole = l.Where(d => d.Id == "").ToList(); double work = whole.Sum(d => d.Cpu);
        return (whole.Sum(d => d.Gone), whole.Sum(d => d.Seconds), work <= 0 ? [] : [.. l.Where(d => d.Id != "").GroupBy(d => d.Id).Select(g => new Share(new(g.First().Name!, g.First().Path ?? ""), g.Sum(d => d.Cpu) / work * 100)).OrderByDescending(s => s.Percent)]);
    }
    public static string Percent(double p) => p < .95 ? "under 1%" : $"{Math.Round(p)}%";
}

/// <summary>The page "Battery", for PCs that have one.</summary>
public sealed partial class MainWindow
{
    int _use = 1; StackPanel? _useRows; string _useShown = ""; (long At, Dictionary<uint, BatteryUse.Count> Counts)? _useBefore; List<BatteryUse.Share>? _nowUse; bool _reads; internal List<Drain>? Drains; TextBlock? _batPercent, _batWords; Border? _batFill; Grid? _batBar;
    Control BatteryPage()
    {
        var b = Battery.Read() ?? default; _useShown = "";
        _batPercent = Ui.T("", 40, FontWeight.SemiBold); _batWords = Ui.T("", 13.5, c: Ui.B(Ui.Soft)); _batWords.VerticalAlignment = VerticalAlignment.Bottom; _batWords.Margin = new(0, 0, 0, 8);
        _batFill = new Border { Background = Ui.B(Ui.Deep), CornerRadius = new(7) }; _batBar = new Grid { Height = 18, Children = { new Border { Background = Ui.B(Ui.Line), CornerRadius = new(7), [Grid.ColumnSpanProperty] = 2 }, _batFill } };
        _useRows = new StackPanel { Margin = new(0, 4, 0, 8) };
        var pick = Ui.Pick("Time", ["Right now", .. BatteryUse.Spans.Select(s => s.Name)], _use, i => { _use = i; _useBefore = null; _nowUse = null; _useShown = ""; FillUse(); BatteryLook(); });
        Button more = null!; more = Ui.Plain(Ui.Icon("more", 16, Ui.B(Ui.Soft), 3), "Options for battery use", () => { var m = new MenuFlyout(); void Add(string t, bool on, Action a) { var i = new MenuItem { Header = t, IsEnabled = on }; i.Click += (_, _) => a(); m.Items.Add(i); } Add("Clear what was recorded", Drains?.Count > 0, () => { if (!Program.Headless) WindowSide.Send("clearuse"); Drains = []; _useShown = ""; FillUse(); }); Add("Battery in Windows' settings", true, () => Launch("ms-settings:batterysaver")); m.ShowAt(more); }); more.Width = more.Height = 30;
        var head = new Border { Padding = new(16, 9), Child = Ui.Split(Ui.T("What worked while on battery", 13.5, FontWeight.Medium), Ui.Row(8, pick, more)) };
        FillBattery(b); FillUse(); if (!Program.Headless) Avalonia.Threading.Dispatcher.UIThread.Post(BatteryLook);
        return Ui.Col(16, Head("Battery", "See how full it is, and what has been using it."),
            Ui.Box(new Border { Padding = new(20, 16), Child = Ui.Col(12, Ui.Row(12, _batPercent, _batWords), _batBar) }),
            Ui.CardOf(head, _useRows, Ui.Option("Keep track of battery use", "Off by default. Kept only on this PC, for 30 days", Prefs.Now.BatteryUse, v => { Set(p => p.BatteryUse = v); _useShown = ""; FillUse(); })),
            Ui.Note("Windows doesn't tell apps how much energy each program takes, so this goes by how much work each gave the processor. The screen isn't counted, and it often takes the most."));
    }
    void FillBattery(Battery b)
    {
        if (_batPercent == null) return; _batPercent.Text = b.Percent + "%"; _batWords!.Text = b.Words + (!b.Plugged && b.Seconds > 0 ? $", about {Battery.Time(b.Seconds / 60)} left" : "");
        _batBar!.ColumnDefinitions = new($"{Math.Max(2, b.Percent)}*,{100 - Math.Max(2, b.Percent)}*"); Avalonia.Automation.AutomationProperties.SetName(_batBar, $"Battery {b.Percent} percent");
    }
    /// <summary>Every 3 seconds, only while the page is open.</summary>
    async void BatteryLook()
    {
        if (_reads || Program.Headless || _page != "Battery") return; _reads = true;
        try
        {
            if (Battery.Read() is { } b) FillBattery(b); int use = _use;
            if (use > 0) { var l = await Task.Run(BatteryUse.Load); if (l.Count != Drains?.Count) { Drains = l; _useShown = ""; } }
            else
            {
                var (counts, at) = await Task.Run(() => (BatteryUse.Counts(), DateTime.UtcNow.ToFileTimeUtc()));
                if (_useBefore is { } was && use == _use) { double s = (at - was.At) / 1e7 * Environment.ProcessorCount; var d = await Task.Run(() => BatteryUse.Drains(was.Counts, counts, was.At, 0, 0, 0, false, BatteryUse.Owner)); _nowUse = [.. d.Skip(1).Select(x => new BatteryUse.Share(new(x.Name!, x.Path ?? ""), x.Cpu / s * 100)).Where(x => x.Percent >= .1)]; _useShown = ""; }
                _useBefore = (at, counts);
            }
            FillUse();
        }
        catch (Exception e) { Program.Log("Battery page: " + e.Message); }
        finally { _reads = false; }
    }
    internal void FillUse()
    {
        if (_useRows == null) return; var P = Prefs.Now; var (gone, seconds, apps) = _use > 0 ? BatteryUse.Shares(Drains ?? [], _use - 1, Journal.Clock) : (0, 0, _nowUse ?? []); var key = _use + "|" + P.BatteryUse + Ui.Dark + apps.Count + gone; if (key == _useShown) return; _useShown = key; _useRows.Children.Clear();
        void Quiet(string t) { var x = Ui.T(t, 13, c: Ui.B(Ui.Soft)); x.HorizontalAlignment = HorizontalAlignment.Center; x.Margin = new(16, 22); _useRows.Children.Add(x); }
        if (_use == 0 && _nowUse == null) { Quiet("Measuring…"); return; } if (_use == 0 && apps.Count == 0) { Quiet("Nothing is working much right now."); return; }
        if (_use > 0 && !P.BatteryUse) { Quiet("Off. Once you turn it on, it shows what works from then on."); return; } if (_use > 0 && apps.Count == 0) { Quiet("Nothing recorded yet. Deskhand notes it while the PC runs on its battery."); return; }
        if (_use > 0) _useRows.Children.Add(new Border { Padding = new(16, 6, 16, 4), Child = Ui.Split(Ui.T($"{BatteryUse.Percent(gone)} of the battery went", 12.5, c: Ui.B(Ui.Soft)), Ui.T(Battery.Time((int)(seconds / 60)) + " on battery", 12.5, c: Ui.B(Ui.Soft))) });
        double top = Math.Max(apps[0].Percent, .1);
        foreach (var a in apps.Take(10))
        {
            var name = Ui.T(a.App.Name, 13); name.TextTrimming = TextTrimming.CharacterEllipsis; double k = Math.Clamp(a.Percent / top, .02, 1); var value = Ui.T(_use == 0 ? $"{a.Percent:0.0}%" : BatteryUse.Percent(a.Percent), 12.5, FontWeight.Medium); value.HorizontalAlignment = HorizontalAlignment.Right;
            var bar = new Grid { Height = 6, ColumnDefinitions = new(FormattableString.Invariant($"{k:0.###}*,{1 - k:0.###}*")), Children = { new Border { Background = Ui.B(Ui.Line, .6), CornerRadius = new(3), [Grid.ColumnSpanProperty] = 2 }, new Border { Background = Ui.B(a.App.Path == "" ? Ui.Soft : Ui.Brand), CornerRadius = new(3) } } };
            var r = new Grid { ColumnDefinitions = new("Auto,200,*,70"), ColumnSpacing = 11, Margin = new(16, 5) }; Control[] c = [a.App.Path == "" ? new Border { Width = 24, Height = 24, Child = Ui.Icon("grid", 17, Ui.B(Ui.Soft)) } : Ui.AppIcon(a.App.Path, 24), name, bar, value];
            for (int i = 0; i < c.Length; i++) { c[i].VerticalAlignment = VerticalAlignment.Center; Grid.SetColumn(c[i], i); r.Children.Add(c[i]); }
            if (a.App.Path != "") ToolTip.SetTip(r, a.App.Path); _useRows.Children.Add(r);
        }
    }
}
