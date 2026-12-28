using System.ComponentModel;
using System.Diagnostics;
using System.IO.Pipes;
using System.Net.NetworkInformation;
using System.Text.Json;

namespace Deskhand;

/// <summary>
/// Blocks apps with Windows' own firewall. Changing the firewall needs administrator rights, so the first change asks once and
/// starts a small helper (this same program) that stays until Deskhand closes. The rules stay in place even when Deskhand is closed.
/// </summary>
static class Net
{
    const string Group = "Deskhand";
    public sealed record Rule(string Name, string Path);
    static readonly SemaphoreSlim Gate = new(1, 1);
    static NamedPipeServerStream? _pipe; static StreamWriter? _out; static TaskCompletionSource<string?>? _answer; static bool _asking;

    /// <summary>Every program that belongs to a blocked app: the one chosen, and the others in its folder.</summary>
    public static List<string> Programs(string exe)
    {
        var all = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { exe };
        if (Folder(exe) is { } dir)
            try { foreach (var f in Directory.EnumerateFiles(dir, "*.exe", new EnumerationOptions { RecurseSubdirectories = true, MaxRecursionDepth = 6, IgnoreInaccessible = true }).Take(300)) all.Add(f); } catch (IOException) { }
        return [.. all];
    }
    /// <summary>The app's own folder. Null when it shares its folder with other apps, such as in Windows or Downloads.</summary>
    public static string? Folder(string exe)
    {
        // Office apps share one folder, and blocking Word must not block Excel.
        if (exe.Contains(@"\Microsoft Office\", StringComparison.OrdinalIgnoreCase) || exe.Contains(@"\Common Files\", StringComparison.OrdinalIgnoreCase)) return null;
        var parts = exe.Split('\\');
        for (int i = 0; i < parts.Length - 2; i++)
        {
            bool root = parts[i].Equals("Program Files", StringComparison.OrdinalIgnoreCase) || parts[i].Equals("Program Files (x86)", StringComparison.OrdinalIgnoreCase)
                || parts[i].Equals("Programs", StringComparison.OrdinalIgnoreCase) && i > 1 && parts[i - 1].Equals("Local", StringComparison.OrdinalIgnoreCase);
            // Apps like Discord live in a new folder after every update: ...\Local\Discord\app-1.0.9\Discord.exe
            if (i > 1 && parts[i].Equals("Local", StringComparison.OrdinalIgnoreCase) && parts[i - 1].Equals("AppData", StringComparison.OrdinalIgnoreCase) && parts.Length - 2 - i >= 2 && parts[i + 2].StartsWith("app-", StringComparison.OrdinalIgnoreCase))
                return string.Join('\\', parts[..(i + 2)]);
            // Makers such as Google or Microsoft keep several apps in one folder, so go one deeper when there is one.
            if (root) return string.Join('\\', parts[..Math.Min(parts.Length - 1, i + (parts.Length - 2 - i >= 2 ? 3 : 2))]);
        }
        return null;
    }

    public static List<Rule> Wanted(Prefs p, bool all = false) => !p.NetOn ? [] : p.Blocked.Where(a => all || p.PassOf(a) == null).SelectMany(a => Programs(a.Path).Select(x => new Rule($"Deskhand: {a.Name} ({System.IO.Path.GetFileName(x)}) {Mark(x)}", x))).DistinctBy(r => r.Path.ToLowerInvariant()).ToList();

    /// <summary>Two programs can share a file name, and rules are removed by name, so each name must be different.</summary>
    static string Mark(string path) => Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(path.ToLowerInvariant())))[..6];

    /// <summary>What Windows Firewall has now. Reading needs no special rights. Null when it can't be read.</summary>
    public static HashSet<string>? Active()
    {
        try
        {
            dynamic fw = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FwPolicy2")!)!; var s = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (dynamic r in fw.Rules) if ((string?)r.Grouping == Group && (bool)r.Enabled && (string?)r.ApplicationName is { } a && !((string)r.Name).StartsWith(Held)) s.Add(a);
            return s;
        }
        catch (Exception e) { Program.Log("Reading the firewall: " + e.Message); return null; }
    }
    /// <summary>The names of rules that hold a new program back until there is an answer.</summary>
    const string Held = "Deskhand waits: ";
    /// <summary>Whether a Deskhand that was stopped left programs waiting. They would stay offline without anybody asking.</summary>
    public static bool Left()
    {
        if (!OperatingSystem.IsWindows()) return false;
        try { dynamic fw = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FwPolicy2")!)!; foreach (dynamic r in fw.Rules) if ((string?)r.Grouping == Group && ((string)r.Name).StartsWith(Held)) return _left = true; } catch (Exception e) { Program.Log("Reading the firewall: " + e.Message); }
        return false;
    }
    static bool _left;
    public static bool FirewallOn
    {
        get { try { dynamic fw = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FwPolicy2")!)!; int now = fw.CurrentProfileTypes; foreach (int k in new[] { 1, 2, 4 }) if ((now & k) != 0 && !(bool)fw.FirewallEnabled[k]) return false; } catch { } return true; }
    }

    /// <summary>Makes the firewall match the list. Returns what went wrong, or null.</summary>
    public static async Task<string?> Apply()
    {
        if (Program.Window) return await WindowSide.Apply(); // the main program keeps the helper
        await Gate.WaitAsync();
        try
        {
            var want = Wanted(Prefs.Now);
            bool ask = Prefs.Now.AskOn && Prefs.Now.NetOn; if (!ask && !_asking && !_left && Active() is { } have && have.SetEquals(want.Select(w => w.Path))) return null;
            if (_pipe is not { IsConnected: true } && await StartHelper() is { } no) return no;
            var said = _answer = new(TaskCreationOptions.RunContinuationsAsynchronously);
            await _out!.WriteLineAsync(JsonSerializer.Serialize(new Order(want, Prefs.Now.Passes.Count > 0 || ask ? Wanted(Prefs.Now, true) : null, ask ? Prefs.Now.AskKnown : null))); await _out.FlushAsync();
            var answer = await said.Task.WaitAsync(TimeSpan.FromSeconds(60));
            if (answer == "ok") (_asking, _left) = (ask, false); return answer == "ok" ? null : answer ?? "The firewall helper stopped.";
        }
        catch (Exception e) { Program.Log("Firewall: " + e); _pipe?.Dispose(); _pipe = null; return "Windows Firewall could not be changed: " + e.Message; }
        finally { Gate.Release(); }
    }
    /// <summary>What the helper has to block now, and what once Deskhand has closed. Null when that is the same.</summary>
    internal sealed record Order(List<Rule> Now, List<Rule>? After, List<string>? Known);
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
        if (!(Side.Open ? await Side.Raise(name) : Raise(name))) { _pipe.Dispose(); _pipe = null; return "Nothing was changed, because Windows was not given permission."; }
        await _pipe.WaitForConnectionAsync(new CancellationTokenSource(TimeSpan.FromSeconds(60)).Token);
        var mine = _pipe; var from = new StreamReader(mine); _out = new StreamWriter(_pipe);
        // Two kinds of lines come back: the answer to an order, and "new" with the path of a program that was held back.
        _ = Task.Run(async () =>
        {
            try { while (await from.ReadLineAsync() is { } l) if (l.StartsWith("new ")) { var path = JsonSerializer.Deserialize<string>(l[4..])!; Avalonia.Threading.Dispatcher.UIThread.Post(() => Ask.Want(path)); } else if (l.StartsWith("blind ")) Blind(l[6..]); else _answer?.TrySetResult(l); }
            catch (Exception e) when (e is IOException or ObjectDisposedException or JsonException) { Program.Log("Firewall helper: " + e.Message); }
            if (mine != _pipe) return; // a later helper has taken over
            if (_asking && Prefs.Now.AskOn) Blind("The firewall helper stopped."); _asking = false; _answer?.TrySetResult(null);
        });
        return null;
    }

    /// <summary>New programs aren't noticed any more. Nobody may believe they are.</summary>
    static void Blind(string why) { Program.Log("Not watching: " + why); Avalonia.Threading.Dispatcher.UIThread.Post(() => { Side.Trouble = "Nobody is watching for new apps. Turn asking off and on again. " + why; Side.Tell(); }); }

    // ---- The helper, running as administrator ----

    /// <summary>Decides what the firewall has to hold: what the user blocked, and new programs that wait for an answer.</summary>
    internal sealed class Doorman(Action<List<Rule>> write, Action<string> tell, string windows, string? me)
    {
        readonly Lock _gate = new(); HashSet<string>? _known; readonly Dictionary<string, Rule> _held = new(StringComparer.OrdinalIgnoreCase); List<Rule> _blocked = []; List<Rule>? _after;
        public void Obey(Order o, Action done)
        {
            lock (_gate)
            {
                _after = o.After; _blocked = o.Now; _known = o.Known == null ? null : [.. o.Known];
                foreach (var h in _held.Keys.ToList()) if (_known == null || _known.Contains(Newcomer.Key(h))) _held.Remove(h);
                write([.. _blocked, .. _held.Values]); done();
            }
        }
        /// <summary>A program started. If it is new, it is blocked before anything else, and then Deskhand hears of it and asks the user.</summary>
        public void Started(string? path)
        {
            lock (_gate)
            {
                if (_known == null || !Newcomer.IsNew(path, _known, windows, me) || _held.ContainsKey(path!) || _blocked.Any(b => b.Path.Equals(path, StringComparison.OrdinalIgnoreCase))) return;
                bool told = _held.Keys.Any(h => Newcomer.Key(h) == Newcomer.Key(path!)); _held[path!] = new($"{Held}{path!.Split('\\')[^1]} {Mark(path)}", path);
                try { write([.. _blocked, .. _held.Values]); } catch { _held.Remove(path); throw; } // not blocked, so not held
                if (!told) tell(path);
            }
        }
        /// <summary>Deskhand has closed. Nobody is left to ask, or to end an app's time online, so only the lasting blocks stay.</summary>
        public void Leave() { lock (_gate) { _known = null; if (_after != null) write(_after); } }
    }

    public static int Helper(string pipe)
    {
        using var p = new NamedPipeClientStream(".", pipe, PipeDirection.InOut, PipeOptions.Asynchronous); // without this, Windows holds back every message while the helper waits for an order
        p.Connect(20000);
        using var r = new StreamReader(p); using var raw = new StreamWriter(p) { AutoFlush = true }; var w = TextWriter.Synchronized(raw); // two threads write
        var door = new Doorman(Write, x => w.WriteLine("new " + JsonSerializer.Serialize(x)), Environment.GetFolderPath(Environment.SpecialFolder.Windows), Environment.ProcessPath); bool watching = false;
        try
        {
            while (r.ReadLine() is { } line) // ends when Deskhand closes
                try
                {
                    var o = JsonSerializer.Deserialize<Order>(line)!; door.Obey(o, () => w.WriteLine("ok"));
                    if (o.Known != null) { if (!watching) { watching = true; new Thread(() => { Watch(door.Started, no => w.WriteLine("blind " + no.ReplaceLineEndings(" "))); watching = false; }) { IsBackground = true }.Start(); } foreach (var x in Newcomer.Running().Distinct(StringComparer.OrdinalIgnoreCase)) door.Started(x); }
                }
                catch (Exception e) when (e is not IOException) { w.WriteLine("Windows Firewall could not be changed: " + e.Message.ReplaceLineEndings(" ")); }
        }
        catch (IOException) { } // Deskhand was stopped in the middle of something
        door.Leave();
        return 0;
    }
    /// <summary>Windows tells about every program that starts. Nothing is looked at in between.</summary>
    static void Watch(Action<string?> started, Action<string> blind)
    {
        try
        {
            dynamic wmi = ((dynamic)Activator.CreateInstance(Type.GetTypeFromProgID("WbemScripting.SWbemLocator")!)!).ConnectServer(".", @"root\cimv2");
            dynamic news = wmi.ExecNotificationQuery("SELECT * FROM Win32_ProcessStartTrace");
            while (true)
            {
                dynamic e = news.NextEvent(-1); string? path = Win.PathOf(Convert.ToUInt32(e.Properties_.Item("ProcessID").Value));
                try { started(path); } catch (Exception x) when (x is not IOException) { blind($"{path} could not be held back: {x.Message}"); } // the next one may work
            }
        }
        catch (IOException) { } // Deskhand has closed
        catch (Exception e) { try { blind(e.Message); } catch (IOException) { } }
    }
    static void Write(List<Rule> want)
    {
        dynamic fw = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FwPolicy2")!)!;
        var old = new List<string>(); var have = new HashSet<string>(StringComparer.OrdinalIgnoreCase); var names = want.Select(x => x.Name).ToHashSet(); // by name: a program that was only waiting gets a lasting rule once the answer is no
        // Only ever touches rules in Deskhand's own group.
        foreach (dynamic r in fw.Rules)
            if ((string?)r.Grouping == Group) { if ((bool)r.Enabled && (string?)r.ApplicationName is { } a && names.Contains((string)r.Name) && have.Add(a)) continue; old.Add((string)r.Name); }
        foreach (var n in old) fw.Rules.Remove(n);
        foreach (var x in want)
        {
            if (have.Contains(x.Path) && !old.Contains(x.Name) || !System.IO.Path.IsPathFullyQualified(x.Path) || !x.Path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) continue;
            dynamic n = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FWRule")!)!;
            n.Name = x.Name; n.Description = "Made by Deskhand. Turn the app back on in Deskhand to remove it."; n.Grouping = Group; n.ApplicationName = x.Path;
            n.Direction = 2; n.Action = 0; n.Profiles = int.MaxValue; n.Enabled = true; // outgoing, block, on every network
            fw.Rules.Add(n);
        }
    }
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
