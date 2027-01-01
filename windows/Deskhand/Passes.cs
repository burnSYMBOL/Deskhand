using System.Diagnostics;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>Lets a blocked app online for a while: until a moment, for a number of times it is opened, or for a number of connections.</summary>
public sealed record Pass(string App, DateTime? Until = null, int? Opens = null, int? Links = null)
{
    public string Id { get; init; } = Guid.NewGuid().ToString("N");
    public enum Kind { Minutes, Opens, Connections }
    public static Pass Make(string app, Kind k, int n, DateTime? now = null)
    {
        n = Math.Clamp(n, 1, 9999);
        return k switch { Kind.Minutes => new(app, Until: (now ?? DateTime.UtcNow).AddMinutes(n)), Kind.Opens => new(app, Opens: n), _ => new(app, Links: n) };
    }
    /// <summary>What is left of it, in words.</summary>
    public string Text(int used, DateTime? now = null)
    {
        static string N(int k, string one) => k == 1 ? "1 " + one : k + " " + one + "s";
        if (Opens is { } o) return o <= used ? "Until it closes" : N(o - used, "open") + " left";
        if (Links is { } l) return l <= used ? "No connections left" : N(l - used, "connection") + " left";
        double s = Math.Max(0, (Until!.Value - (now ?? DateTime.UtcNow)).TotalSeconds);
        if (s < 60) return "Online for " + N((int)Math.Ceiling(s), "second");
        int m = (int)Math.Ceiling(s / 60); return "Online for " + (m < 120 ? N(m, "minute") : N((int)Math.Round(s / 3600), "hour"));
    }
}

/// <summary>Counts what each pass has used and blocks the app again when it is over. Sleeps until the time is up, or until the helper passes on that Windows reported a connection or a program.</summary>
public static class Passes
{
    public readonly record struct Use(int N, int Pid);
    static readonly System.Collections.Concurrent.ConcurrentDictionary<string, Use> _uses = []; static readonly Dictionary<string, HashSet<string>> _seen = []; static DispatcherTimer? _t; static bool _busy;
    public static Dictionary<string, int> Used => _uses.ToDictionary(u => u.Key, u => u.Value.N);

    /// <summary>After any change of the settings. The only thing with a clock is the end of a time. Should Windows' reports not work on this PC, connections and opens have to be looked up instead.</summary>
    public static void Update()
    {
        _t?.Stop(); _t = null; var all = Prefs.Now.Passes;
        foreach (var k in _uses.Keys.Where(k => !all.Any(p => p.Id == k)).ToList()) { _uses.TryRemove(k, out _); _seen.Remove(k); }
        if (all.Count == 0) return;
        var looked = all.Where(p => p.Until != null || Looks(p)).ToList(); if (looked.Count == 0) return;
        var next = looked.Any(p => p.Links != null) ? TimeSpan.FromMilliseconds(150) : looked.Any(p => p.Opens != null) ? TimeSpan.FromSeconds(1) : looked.Min(p => p.Until!.Value) - DateTime.UtcNow;
        _t = new() { Interval = TimeSpan.FromMilliseconds(Math.Clamp(next.TotalMilliseconds, 50, 3_600_000)) }; _t.Tick += (_, _) => _ = Look(); _t.Start();
    }
    static bool Looks(Pass p) => p.Links != null ? Net.NoFlows : p.Opens != null && Net.NoStarts;
    internal static bool Ticking => _t != null;
    /// <summary>One connection was used.</summary>
    internal static void Linked(string id) { if (Net.NoFlows || !Prefs.Now.Passes.Any(p => p.Id == id)) return; var u = _uses.GetValueOrDefault(id); _uses[id] = u with { N = u.N + 1 }; Side.Tell(); }
    /// <summary>The helper has blocked the app again, because there were too many.</summary>
    internal static void Over(string id) { if (Prefs.Now.Passes.FirstOrDefault(p => p.Id == id) is { } p) _ = End([p]); }
    /// <summary>These of the app's programs run now.</summary>
    internal static void Ran(string id, List<int> pids)
    {
        if (Net.NoStarts || Prefs.Now.Passes.FirstOrDefault(p => p.Id == id) is not { Opens: { } o } p) return;
        var had = _uses.GetValueOrDefault(id); var use = _uses[id] = Step(had, pids); if (use.Pid == 0 && use.N >= o) _ = End([p]); else if (use.N != had.N) Side.Tell();
    }
    /// <summary>Nobody counts any more, so what is counted ends.</summary>
    internal static void Lost() { var l = Prefs.Now.Passes.Where(p => p.Until == null).ToList(); if (l.Count > 0) _ = End(l); }
    static async Task Look()
    {
        if (_busy) return;
        _busy = true;
        try
        {
            var passes = Prefs.Now.Passes.ToList(); var apps = Prefs.Now.Blocked.ToList();
            var found = await Task.Run(() => passes.Where(Looks).ToDictionary(p => p.Id, p => apps.FirstOrDefault(a => a.Id == p.App) is not { } a ? ([], []) : p.Opens != null ? (Running(a.Path), new List<string>()) : (new List<int>(), Connections(a.Path))));
            var over = new List<Pass>(); var before = Used;
            foreach (var p in passes)
            {
                if (p.Until is { } u) { if (u <= DateTime.UtcNow) over.Add(p); continue; }
                if (!found.ContainsKey(p.Id)) continue;
                var use = _uses.GetValueOrDefault(p.Id); var (pids, links) = found[p.Id];
                if (p.Opens is { } o) { use = Step(use, pids); if (use.Pid == 0 && use.N >= o) over.Add(p); }
                else { if (!_seen.TryGetValue(p.Id, out var seen)) _seen[p.Id] = seen = []; use = use with { N = use.N + links.Count(seen.Add) }; if (use.N > p.Links) over.Add(p); }
                _uses[p.Id] = use;
            }
            if (over.Count > 0) await End(over); else { if (!before.OrderBy(x => x.Key).SequenceEqual(Used.OrderBy(x => x.Key))) Side.Tell(); if (!passes.Any(Looks)) Update(); }
        }
        catch (Exception e) { Program.Log("Counting: " + e.Message); }
        finally { _busy = false; }
    }
    static async Task End(List<Pass> over)
    {
        Prefs.Set(p => p.Passes = [.. p.Passes.Where(x => !over.Any(o => o.Id == x.Id))]);
        if (OperatingSystem.IsWindows() && await Task.Run(Net.Apply) is { } no) { Side.Trouble = no; Side.Tell(); }
    }
    /// <summary>One open lasts until the app has closed, so the last one isn't cut short.</summary>
    public static Use Step(Use u, List<int> pids) => u.Pid != 0 && pids.Contains(u.Pid) ? u : pids.Count == 0 ? u with { Pid = 0 } : new(u.N + 1, pids[0]);
    static List<int> Running(string exe)
    {
        var l = new List<int>();
        foreach (var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(exe))) { using (p) if (new AppRef("", exe).Is(Win.PathOf((uint)p.Id))) l.Add(p.Id); }
        l.Sort(); return l;
    }
    /// <summary>Every connection the app's programs have open right now, each with a name of its own.</summary>
    static unsafe List<string> Connections(string exe)
    {
        var mine = Net.Programs(exe).ToHashSet(StringComparer.OrdinalIgnoreCase); var paths = new Dictionary<uint, bool>(); var l = new List<string>();
        void Add(uint pid, ReadOnlySpan<byte> ends) { if (!paths.TryGetValue(pid, out var y)) paths[pid] = y = pid > 4 && Win.PathOf(pid) is { } p && mine.Contains(p); if (y) l.Add(pid + " " + Convert.ToHexString(ends)); }
        // State 2 is a program waiting for others to connect; 127 and ::1 stay inside this PC.
        Traffic.Table(2, 24, r => { if (*(uint*)r != 2 && r[12] != 127) Add(*(uint*)(r + 20), new(r + 4, 16)); });
        Traffic.Table(23, 56, r => { bool local = true; for (int i = 24; i < 39; i++) local &= r[i] == 0; if (*(uint*)(r + 48) != 2 && !(local && r[39] <= 1)) Add(*(uint*)(r + 52), new(r, 48)); });
        return l;
    }
}

/// <summary>Every setting in one file, to keep safe or to take to another PC.</summary>
public static class Backup
{
    sealed class Doc { public string App { get; set; } = "Deskhand"; public string System { get; set; } = "Windows"; public string Version { get; set; } = ""; public bool Login { get; set; } public System.Text.Json.JsonElement Settings { get; set; } }
    static readonly System.Text.Json.JsonSerializerOptions Json = new() { WriteIndented = true, PropertyNameCaseInsensitive = true, PropertyNamingPolicy = System.Text.Json.JsonNamingPolicy.CamelCase };
    public static string Write(Prefs p, bool login)
    {
        var copy = Prefs.Parse(p.Text()); copy.Passes = []; copy.AskKnown = []; copy.SaverForce = 0; copy.SaverOwn = -1; copy.Portable = copy.TrayTold = false; // those belong to this moment and this PC
        return System.Text.Json.JsonSerializer.Serialize(new Doc { Version = Program.Version, Login = login, Settings = System.Text.Json.JsonDocument.Parse(copy.Text()).RootElement }, Json);
    }
    /// <summary>The settings in a file, or why they can't be used.</summary>
    public static (Prefs? Settings, bool Login, string? Problem) Read(string text)
    {
        Doc? d; try { d = text.TrimStart().StartsWith('{') ? System.Text.Json.JsonSerializer.Deserialize<Doc>(text, Json) : null; if (d != null) using (var raw = System.Text.Json.JsonDocument.Parse(text)) if (!raw.RootElement.TryGetProperty("app", out var a) || a.GetString() != "Deskhand") d = null; } catch (Exception e) when (e is System.Text.Json.JsonException or InvalidOperationException) { d = null; }
        if (d == null) return (null, false, "That file doesn't hold Deskhand settings.");
        if (d.System == "Mac") return (null, false, "Those settings are from Deskhand for Mac. Its lists point to Mac apps, so they can't be used on Windows.");
        try { if (d.Settings.ValueKind != System.Text.Json.JsonValueKind.Object) throw new System.Text.Json.JsonException(); return (Tidy(Prefs.Parse(d.Settings.GetRawText())), d.Login, null); }
        catch (System.Text.Json.JsonException) { return (null, false, "That file is damaged, so nothing was changed."); }
    }
    /// <summary>Someone may have edited the file, so nothing in it may leave Deskhand unusable.</summary>
    static Prefs Tidy(Prefs p)
    {
        p.Gap = double.IsFinite(p.Gap) ? Math.Clamp(p.Gap, 0, 24) : 6; p.Passes = []; p.AskKnown = []; p.Welcomed = true; p.AwakeMinutes = Math.Clamp(p.AwakeMinutes, 0, 1440);
        p.SaverForce = 0; p.SaverOwn = Prefs.Now.SaverOwn; p.Portable = Prefs.Now.Portable; p.TrayTold = Prefs.Now.TrayTold; p.LowAt = Math.Clamp(p.LowAt / 5 * 5, 5, 95); p.NightFrom = Math.Clamp(p.NightFrom, 0, 1439); p.NightTo = Math.Clamp(p.NightTo, 0, 1439); p.NightStrong = Part(p.NightStrong, .5); p.NightColor = Part(p.NightColor, .3); if (!DataUse.Spans.Any(s => s.Days == p.DataDays)) p.DataDays = 1;
        static double Part(double v, double or) => double.IsFinite(v) ? Math.Clamp(v, 0, 1) : or;
        p.Layouts = [.. (p.Layouts ?? []).Where(l => l is { Sound: true })]; p.AwakeApps ??= []; p.Homes = [.. (p.Homes ?? []).Where(h => h is { Sound: true }).DistinctBy(h => h.App.Id)];
        if (!Shortcuts.GoodLead(p.Lead)) p.Lead = Shortcuts.FirstLead; if (Accent.Read(p.Accent) == null) p.Accent = Accent.First;
        p.Buttons = [.. p.Buttons.DistinctBy(b => b.Id)];
        foreach (var l in new[] { p.Blocked, p.SnapSkips, p.BarSkips }) l.RemoveAll(a => a is not { Path.Length: > 0, Name: not null });
        return p;
    }
}
