using System.ComponentModel;
using System.Diagnostics;
using System.IO.Pipes;
using System.Net.NetworkInformation;

namespace Deskhand;

/// <summary>
/// Blocks apps with Windows' own firewall. Changing the firewall needs administrator rights, so the first change asks once and
/// starts a small helper (this same program) that stays until Deskhand closes. The rules stay in place even when Deskhand is closed.
/// </summary>
static class Net
{
    const string Group = "Deskhand";
    static readonly SemaphoreSlim Gate = new(1, 1);
    static NamedPipeServerStream? _pipe; static StreamWriter? _out; static TaskCompletionSource<string?>? _answer; static volatile bool _watching;

    /// <summary>Every program that belongs to a blocked app: the one chosen, and the others in its folder.</summary>
    public static List<string> Programs(string exe)
    {
        var all = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { exe };
        bool game = Sys.Has(exe, @"\steamapps\");
        foreach (var dir in Folders(exe))
            try { foreach (var f in Directory.EnumerateFiles(dir, "*.exe", new EnumerationOptions { RecurseSubdirectories = true, MaxRecursionDepth = 6, IgnoreInaccessible = true }).Where(f => game || !Sys.Has(f, @"\steamapps\")).Take(300)) all.Add(f); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } // blocking Steam doesn't block its games
        return [.. all];
    }
    /// <summary>Where an app's programs are. One from the Store gets a new folder with every update, and only Windows knows which.</summary>
    static List<string> Folders(string exe)
    {
        var l = new List<string>(); if (Deskhand.Programs.Folder(exe) is { } dir) l.Add(dir);
        if (OperatingSystem.IsWindows() && Deskhand.Programs.Key(exe) is var k && k.StartsWith("store:")) try { l.AddRange(Win.StoreFolders(k[6..])); } catch (Exception e) { Program.Log("Store app: " + e.Message); }
        return [.. l.Distinct(StringComparer.OrdinalIgnoreCase)];
    }
    /// <summary>Where a program is now, if an update has moved it. The same path when nothing better is known.</summary>
    public static string Current(string exe) => File.Exists(exe) ? exe : Programs(exe).Where(f => Sys.Same(Sys.FileOf(f), Sys.FileOf(exe)) && File.Exists(f)).OrderByDescending(f => File.GetLastWriteTimeUtc(f)).FirstOrDefault() ?? exe;

    // ---- Blocked apps that were updated ----
    static readonly Dictionary<string, FileSystemWatcher> Watched = new(StringComparer.OrdinalIgnoreCase); static HashSet<string> _store = []; static readonly HashSet<string> StoreSeen = new(StringComparer.OrdinalIgnoreCase);
    static readonly Timer Soon = new(_ => _ = Renew());
    /// <summary>After any change of the settings. Windows says when a program appears in the folder of a blocked app, so nothing is looked at in between.</summary>
    public static void Watch()
    {
        if (!OperatingSystem.IsWindows()) return;
        var l = Prefs.Now.NetOn ? Prefs.Now.Blocked : []; _store = [.. l.Select(a => Deskhand.Programs.Key(a.Path)).Where(k => k.StartsWith("store:"))];
        var want = l.Where(a => !Deskhand.Programs.Key(a.Path).StartsWith("store:")).Select(a => Deskhand.Programs.Folder(a.Path)).OfType<string>().ToHashSet(StringComparer.OrdinalIgnoreCase);
        lock (Watched)
        {
            foreach (var k in Watched.Keys.Where(k => !want.Contains(k)).ToList()) { Watched[k].Dispose(); Watched.Remove(k); }
            foreach (var d in want.Where(d => !Watched.ContainsKey(d) && Directory.Exists(d)))
                try
                {
                    var f = new FileSystemWatcher(d) { NotifyFilter = NotifyFilters.FileName | NotifyFilters.DirectoryName, IncludeSubdirectories = true }; f.Filters.Add("*.exe"); f.Filters.Add("app-*");
                    void Hit() => Soon.Change(5000, Timeout.Infinite); // once the update is done
                    f.Created += (_, _) => Hit(); f.Renamed += (_, _) => Hit(); f.Error += (_, _) => Hit(); f.EnableRaisingEvents = true; Watched[d] = f;
                }
                catch (Exception e) when (e is IOException or ArgumentException or UnauthorizedAccessException) { Program.Log("Watching " + d + ": " + e.Message); }
        }
    }
    /// <summary>Another window came to the front. The folder of Store apps can't be watched, so their updates show here.</summary>
    public static void Front(nint h) { if (_store.Count == 0 || Win.PathOf(Win.Pid(h)) is not { } p || !_store.Contains(Deskhand.Programs.Key(p))) return; lock (StoreSeen) if (!StoreSeen.Add(p)) return; Soon.Change(0, Timeout.Infinite); }
    /// <summary>Blocked apps with a program that Windows Firewall doesn't stop.</summary>
    internal static List<AppRef> Open(Prefs p, HashSet<string> have) => !p.NetOn ? [] : [.. p.Blocked.Where(a => p.PassOf(a) == null && Rules(a).Any(r => !have.Contains(r.Path)))];
    /// <summary>Blocks the new programs of updated apps as well. Without a question where that is possible, and otherwise the user is told first.</summary>
    public static async Task Renew()
    {
        if (!OperatingSystem.IsWindows() || Active() is not { } have) return;
        var open = Open(Prefs.Now, have); if (open.Count == 0) { Avalonia.Threading.Dispatcher.UIThread.Post(() => Ask.Renew([])); return; }
        if (_pipe is { IsConnected: true } || Deskhand.Once.On && Deskhand.Once.Current(HelperService.Copy)) { if (await Apply() is { } no) { Side.Trouble = no; Side.Tell(); } }
        else Avalonia.Threading.Dispatcher.UIThread.Post(() => Ask.Renew(open));
    }
    /// <summary>The mark of the person who uses this Deskhand, at the end of each rule.</summary>
    static readonly string Me = "u-" + Deskhand.Programs.Mark(OperatingSystem.IsWindows() ? System.Security.Principal.WindowsIdentity.GetCurrent().User?.Value ?? Environment.UserName : Environment.UserName);

    public static List<Rule> Wanted(Prefs p, bool all = false) => !p.NetOn ? [] : p.Blocked.Where(a => all || p.PassOf(a) == null).SelectMany(Rules).DistinctBy(r => r.Path.ToLowerInvariant()).ToList();
    static List<Rule> Rules(AppRef a) => [.. Programs(a.Path).Select(x => new Rule($"Deskhand: {a.Name} ({System.IO.Path.GetFileName(x)}) {Deskhand.Programs.Mark(x)} {Me}", x))];

    /// <summary>What Windows Firewall has now. Reading needs no special rights. Null when it can't be read.</summary>
    public static HashSet<string>? Active()
    {
        try
        {
            dynamic fw = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FwPolicy2")!)!; var s = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (dynamic r in fw.Rules) if ((string?)r.Grouping == Group && (bool)r.Enabled && (string?)r.ApplicationName is { } a && !((string)r.Name).StartsWith(Keeper.Held) && Keeper.Mine((string)r.Name, Me)) s.Add(a);
            return s;
        }
        catch (Exception e) { Program.Log("Reading the firewall: " + e.Message); return null; }
    }
    /// <summary>Whether a Deskhand that was stopped left programs waiting. They would stay offline without anybody asking.</summary>
    public static bool Left()
    {
        if (!OperatingSystem.IsWindows()) return false;
        try { dynamic fw = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FwPolicy2")!)!; foreach (dynamic r in fw.Rules) if ((string?)r.Grouping == Group && ((string)r.Name).StartsWith(Keeper.Held) && Keeper.Mine((string)r.Name, Me)) return _left = true; } catch (Exception e) { Program.Log("Reading the firewall: " + e.Message); }
        return false;
    }
    static bool _left;
    static volatile bool _after; // the helper blocks something again once Deskhand has closed, so it has to hear when that changes
    public static bool FirewallOn
    {
        get { try { dynamic fw = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FwPolicy2")!)!; int now = fw.CurrentProfileTypes; foreach (int k in new[] { 1, 2, 4 }) if ((now & k) != 0 && !(bool)fw.FirewallEnabled[k]) return false; } catch { } return true; }
    }

    /// <summary>Whether Windows' reports about connections, or about programs that start and end, turned out not to work here. Only then Deskhand has to look by itself.</summary>
    public static bool NoFlows, NoStarts;
    /// <summary>Makes the firewall match the list, and the helper listen for what is wanted. Returns what went wrong, or null.</summary>
    public static async Task<string?> Apply()
    {
        if (Program.Window) return await WindowSide.Apply(); // the main program keeps the helper
        await Gate.WaitAsync();
        try
        {
            var p = Prefs.Now; var o = Make(p);
            if (Quiet(o, _watching || _left || _after) && Active() is { } have && have.SetEquals(o.Now.Select(w => w.Path))) return null;
            if (_pipe is not { IsConnected: true } && await StartHelper() is { } no) return no;
            var answer = await Tell(o.Text());
            if (answer == "ok") (_watching, _left, _after) = (o.Listens, false, o.After != null); return answer == "ok" ? null : answer ?? "The firewall helper stopped.";
        }
        catch (Exception e) { Program.Log("Firewall: " + e); _pipe?.Dispose(); _pipe = null; return "Windows Firewall could not be changed: " + e.Message; }
        finally { Gate.Release(); }
    }
    /// <summary>Whether an order can be left out when the firewall already is as it should be.</summary>
    internal static bool Quiet(Order o, bool busy) => !o.Listens && !busy;
    static async Task<string?> Tell(string line)
    {
        var said = _answer = new(TaskCreationOptions.RunContinuationsAsynchronously);
        await _out!.WriteLineAsync(line); await _out.FlushAsync(); return await said.Task.WaitAsync(TimeSpan.FromSeconds(60));
    }
    /// <summary>Whether Windows asks for permission only once, or each time. A helper that already has the rights sets it up without another question.</summary>
    public static async Task<string?> AskOnce(bool on)
    {
        if (Program.Window) return await WindowSide.Once(on);
        await Gate.WaitAsync();
        try
        {
            if (_pipe is not { IsConnected: true } && await StartHelper() is { } no) return no;
            var answer = await Tell(Deskhand.Once.Order(on)); if (!_watching && !_after) { _pipe?.Dispose(); _pipe = null; } // nobody needs it now
            return answer == "ok" ? null : answer ?? "The firewall helper stopped.";
        }
        catch (Exception e) { Program.Log("Asking once: " + e); _pipe?.Dispose(); _pipe = null; return "That didn't work: " + e.Message; }
        finally { Gate.Release(); }
    }
    internal static Order Make(Prefs p)
    {
        bool ask = p.AskOn && p.NetOn; var links = new List<Counted>(); var opens = new List<Opened>(); var used = Passes.Used;
        if (p.NetOn) foreach (var x in p.Passes) if (p.Blocked.FirstOrDefault(a => a.Id == x.App) is { } a) { if (x.Links is { } n) links.Add(new(x.Id, n - used.GetValueOrDefault(x.Id), Rules(a))); else if (x.Opens != null) opens.Add(new(x.Id, Current(a.Path))); }
        return new(Wanted(p), p.Passes.Count > 0 || ask ? Wanted(p, true) : null, ask ? [.. p.AskKnown, .. Environment.ProcessPath is { } me ? new[] { Deskhand.Programs.Key(me) } : []] : null, links, opens, p.LogOn, Me);
    }
    /// <summary>Asks for administrator rights. False when the answer is no.</summary>
    internal static bool Raise(string name)
    {
        try { Process.Start(new ProcessStartInfo(Environment.ProcessPath!, $"--firewall {name}") { UseShellExecute = true, Verb = "runas" }); return true; }
        catch (Win32Exception e) { if (e.NativeErrorCode != 1223) Program.Log("Firewall helper: " + e.Message); return false; }
    }
    static async Task<string?> StartHelper()
    {
        _pipe?.Dispose();
        var name = "Deskhand-" + Guid.NewGuid().ToString("N");
        // This side owns the pipe and only the person signed in may open it (administrators always can).
        _pipe = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous);
        bool quiet = Deskhand.Once.Start(name);
        if (!quiet && !(Side.Open ? await Side.Raise(name) : Raise(name))) { _pipe.Dispose(); _pipe = null; return "Nothing was changed, because Windows was not given permission."; }
        try { await _pipe.WaitForConnectionAsync(new CancellationTokenSource(TimeSpan.FromSeconds(quiet ? 15 : 60)).Token); }
        catch (OperationCanceledException) when (quiet)
        {
            Program.Log("The helper service didn't answer, so asking instead."); quiet = false; // never stuck because of it
            _pipe.Dispose(); name = "Deskhand-" + Guid.NewGuid().ToString("N"); _pipe = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous);
            if (!(Side.Open ? await Side.Raise(name) : Raise(name))) { _pipe.Dispose(); _pipe = null; return "Nothing was changed, because Windows was not given permission."; }
            await _pipe.WaitForConnectionAsync(new CancellationTokenSource(TimeSpan.FromSeconds(60)).Token);
        }
        var mine = _pipe; var from = new StreamReader(mine); _out = new StreamWriter(_pipe);
        NoFlows = NoStarts = false;
        _ = Task.Run(async () =>
        {
            try { while (await from.ReadLineAsync() is { } l) Heard(l); }
            catch (Exception e) when (e is IOException or ObjectDisposedException or FormatException) { Program.Log("Firewall helper: " + e.Message); }
            if (mine != _pipe) return; // a later helper has taken over
            if (_watching) Avalonia.Threading.Dispatcher.UIThread.Post(() => { if (Prefs.Now.AskOn) Blind("The firewall helper stopped."); else if (Prefs.Now.LogOn) { Side.Trouble = "The log has stopped. Turn it off and on again."; Side.Tell(); } Passes.Lost(); }); _watching = _after = false; _answer?.TrySetResult(null);
        });
        if (!quiet && Deskhand.Once.On && !Deskhand.Once.Current(HelperService.Copy) && await Tell(Deskhand.Once.Order(true)) is not "ok" and var late) Program.Log("Renewing the helper: " + late); // Deskhand was updated, and this one yes is enough for both
        return null;
    }
    /// <summary>What the helper says: the answer to an order, or one word and what belongs to it.</summary>
    static void Heard(string l)
    {
        int s = l.IndexOf(' '); var (word, rest) = s < 0 ? (l, "") : (l[..s], l[(s + 1)..]); void Do(Action a) => Avalonia.Threading.Dispatcher.UIThread.Post(a);
        switch (word)
        {
            case "new": Do(() => Ask.Want(rest)); break; // tried to go online and was held back
            case "blind": Blind(rest); break;
            case "visit": var v = new Pack(rest); Journal.Heard(new Visit { At = Journal.Clock, Path = v.Text(), Host = v.Text(), Port = v.Number(), Incoming = v.Number() == 1 }); break;
            case "ran": Makers.Ran(rest); break; // a known program whose file has changed
            case "link": Do(() => Passes.Linked(rest)); break;
            case "over": Do(() => Passes.Over(rest)); break;
            case "pids": var r = new Pack(rest); var id = r.Text(); var pids = r.List(p => p.Number()) ?? []; Do(() => Passes.Ran(id, pids)); break;
            case "flows": NoFlows = rest != "1"; if (NoFlows) Program.Log("No reports about connections, so looking instead. " + rest); Do(() => { Passes.Update(); Journal.Update(); }); Deaf(); break;
            case "starts": NoStarts = rest != "1"; if (NoStarts) Program.Log("No reports about programs, so looking instead. " + rest); Do(Passes.Update); Deaf(); break;
            default: _answer?.TrySetResult(l); break;
        }
    }
    /// <summary>One kind of report is enough to notice new programs: at their start, or at their first connection.</summary>
    static void Deaf() { if (NoFlows && NoStarts && Prefs.Now.AskOn) Blind("Windows reports neither programs nor connections."); }

    /// <summary>New programs aren't noticed any more. Nobody may believe they are.</summary>
    static void Blind(string why) { Program.Log("Not watching: " + why); Avalonia.Threading.Dispatcher.UIThread.Post(() => { Side.Trouble = "Nobody is watching for new apps. Turn asking off and on again. " + why; Side.Tell(); }); }
}

/// <summary>Which apps are talking to the internet right now, and how fast everything together is.</summary>
static unsafe class Traffic
{
    public sealed record Entry(AppRef App, int Links, long Seen, int Total);
    static readonly Dictionary<string, AppRef> Names = new(StringComparer.OrdinalIgnoreCase);
    static Dictionary<string, Entry> _apps = [];
    public static IReadOnlyDictionary<string, Entry> Apps => _apps;
    public static List<(double Down, double Up)> History { get; } = [.. Enumerable.Repeat((0.0, 0.0), 60)];
    static long _down = -1, _up, _at;

    /// <summary>Takes one look. Call about once a second, off the main thread.</summary>
    public static void Look()
    {
        var links = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase); var paths = new Dictionary<uint, string?>();
        void Add(uint pid) { if (!paths.TryGetValue(pid, out var p)) paths[pid] = p = pid > 4 ? Win.PathOf(pid) : null; if (p != null) links[p] = links.GetValueOrDefault(p) + 1; }
        Table(2, 24, (r) => { if (*(uint*)r == 5 && r[12] != 127) Add(*(uint*)(r + 20)); });
        Table(23, 56, (r) => { bool local = true; for (int i = 24; i < 39; i++) local &= r[i] == 0; if (*(uint*)(r + 48) == 5 && !(local && r[39] == 1)) Add(*(uint*)(r + 52)); });
        long now = Environment.TickCount64; var next = new Dictionary<string, Entry>(_apps.Where(a => now - a.Value.Seen < 60000));
        foreach (var k in next.Keys.ToList()) next[k] = next[k] with { Links = 0 };
        foreach (var (path, n) in links) { var a = Name(path); next[a.Id] = new(a, n, now, next.TryGetValue(a.Id, out var o) ? o.Total + n : n); }
        long d = 0, u = 0;
        foreach (var i in NetworkInterface.GetAllNetworkInterfaces())
            // Virtual adapters repeat what the real one carries, so take the busiest instead of adding them up.
            if (i.OperationalStatus == OperationalStatus.Up && i.NetworkInterfaceType != NetworkInterfaceType.Loopback) { var s = i.GetIPStatistics(); if (s.BytesReceived + s.BytesSent > d + u) (d, u) = (s.BytesReceived, s.BytesSent); }
        double t = Math.Max(.2, (now - _at) / 1000.0); bool first = _down < 0 || t > 5;
        var speed = first ? (0, 0) : (Math.Max(0, d - _down) / t, Math.Max(0, u - _up) / t); (_down, _up, _at) = (d, u, now);
        lock (History) { History.RemoveAt(0); History.Add(speed); }
        _apps = next;
    }
    internal delegate void Row(byte* r);
    internal static void Table(uint family, int size, Row each, bool udp = false)
    {
        uint Ask(byte* p, ref uint n) => udp ? Win.GetExtendedUdpTable(p, ref n, false, family, 1, 0) : Win.GetExtendedTcpTable(p, ref n, false, family, 5, 0);
        uint n = 0; Ask(null, ref n);
        if (n == 0) return;
        var b = new byte[n += 4096];
        fixed (byte* p = b) { if (Ask(p, ref n) != 0) return; int k = *(int*)p; for (int i = 0; i < k && 4 + (i + 1) * size <= b.Length; i++) each(p + 4 + i * size); }
    }
    public static AppRef Name(string path)
    {
        lock (Names)
        {
            if (Names.TryGetValue(path, out var a)) return a;
            string? n = null;
            try { n = FileVersionInfo.GetVersionInfo(path).FileDescription?.Trim(); } catch { }
            return Names[path] = new(string.IsNullOrEmpty(n) || n.Length > 40 ? Path.GetFileNameWithoutExtension(path) : n, path);
        }
    }
    public static void Fake(IEnumerable<Entry> e) { _apps = e.ToDictionary(x => x.App.Id); for (int i = 0; i < 60; i++) History[i] = (700e3 + 600e3 * Math.Sin(i / 6.0) * Math.Cos(i / 13.0), 160e3 + 120e3 * Math.Cos(i / 4.0)); }
    public static List<AppRef> Running()
    {
        var l = new List<AppRef>();
        if (OperatingSystem.IsWindows()) foreach (var h in Mover.Open()) if (Win.PathOf(Win.Pid(h)) is { } p && !p.EndsWith("ApplicationFrameHost.exe", StringComparison.OrdinalIgnoreCase) && !p.Equals(Environment.ProcessPath, StringComparison.OrdinalIgnoreCase)) l.Add(Name(p));
        return l.DistinctBy(a => a.Id).ToList();
    }
    public static string Rate(double b) => b < 1 ? "0 KB/s" : b < 1e6 ? $"{b / 1000:0.#} KB/s" : $"{b / 1e6:0.0} MB/s";
}

/// <summary>Mouse wheels: finds any that Windows was told to turn the wrong way.</summary>
static class Wheel
{
    const string Root = @"SYSTEM\CurrentControlSet\Enum\HID";
    static IEnumerable<string> Keys()
    {
        using var hid = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(Root);
        foreach (var dev in hid?.GetSubKeyNames() ?? [])
        {
            using var d = hid!.OpenSubKey(dev);
            foreach (var inst in d?.GetSubKeyNames() ?? []) yield return $@"{Root}\{dev}\{inst}\Device Parameters";
        }
    }
    public static int Reversed()
    {
        if (!OperatingSystem.IsWindows()) return 0;
        int n = 0;
        try { foreach (var k in Keys()) { using var p = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(k); if (p?.GetValue("FlipFlopWheel") is int and not 0) n++; } } catch (Exception e) { Program.Log("Reading mice: " + e.Message); }
        return n;
    }
    /// <summary>Windows 11's own switch for all mice, under Settings, Mouse, Scrolling direction.</summary>
    public static bool AllReversed { get { if (!OperatingSystem.IsWindows()) return false; try { using var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Control Panel\Mouse"); return k?.GetValue("ReverseMouseWheelDirection") is { } v && v.ToString() is not ("0" or ""); } catch { return false; } } }
    /// <summary>Runs as administrator.</summary>
    public static int Fix() { foreach (var k in Keys()) { using var p = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(k); if (p?.GetValue("FlipFlopWheel") is int and not 0) { using var w = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(k, true); w?.SetValue("FlipFlopWheel", 0, Microsoft.Win32.RegistryValueKind.DWord); } } return 0; }
    public static async Task<bool> AskFix()
    {
        try { var p = Process.Start(new ProcessStartInfo(Environment.ProcessPath!, "--fix-wheel") { UseShellExecute = true, Verb = "runas" }); if (p != null) await p.WaitForExitAsync(); return Reversed() == 0; }
        catch (Win32Exception) { return false; }
    }
}
