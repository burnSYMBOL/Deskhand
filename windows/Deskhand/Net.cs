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
    static NamedPipeServerStream? _pipe; static StreamWriter? _out; static TaskCompletionSource<string?>? _answer; static volatile bool _watching;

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

    public static List<Rule> Wanted(Prefs p, bool all = false) => !p.NetOn ? [] : p.Blocked.Where(a => all || p.PassOf(a) == null).SelectMany(Rules).DistinctBy(r => r.Path.ToLowerInvariant()).ToList();
    static List<Rule> Rules(AppRef a) => [.. Programs(a.Path).Select(x => new Rule($"Deskhand: {a.Name} ({System.IO.Path.GetFileName(x)}) {Mark(x)}", x))];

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
            if (!o.Listens && !_watching && !_left && Active() is { } have && have.SetEquals(o.Now.Select(w => w.Path))) return null;
            if (_pipe is not { IsConnected: true } && await StartHelper() is { } no) return no;
            var answer = await Tell(JsonSerializer.Serialize(o));
            if (answer == "ok") (_watching, _left) = (o.Listens, false); return answer == "ok" ? null : answer ?? "The firewall helper stopped.";
        }
        catch (Exception e) { Program.Log("Firewall: " + e); _pipe?.Dispose(); _pipe = null; return "Windows Firewall could not be changed: " + e.Message; }
        finally { Gate.Release(); }
    }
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
            var answer = await Tell(Deskhand.Once.Order(on)); if (!_watching) { _pipe?.Dispose(); _pipe = null; } // nobody needs it now
            return answer == "ok" ? null : answer ?? "The firewall helper stopped.";
        }
        catch (Exception e) { Program.Log("Asking once: " + e); _pipe?.Dispose(); _pipe = null; return "That didn't work: " + e.Message; }
        finally { Gate.Release(); }
    }
    internal static Order Make(Prefs p)
    {
        bool ask = p.AskOn && p.NetOn; var links = new List<Counted>(); var opens = new List<Opened>(); var used = Passes.Used;
        if (p.NetOn) foreach (var x in p.Passes) if (p.Blocked.FirstOrDefault(a => a.Id == x.App) is { } a) { if (x.Links is { } n) links.Add(new(x.Id, n - used.GetValueOrDefault(x.Id), Rules(a))); else if (x.Opens != null) opens.Add(new(x.Id, a.Path)); }
        return new(Wanted(p), p.Passes.Count > 0 || ask ? Wanted(p, true) : null, ask ? [.. p.AskKnown, .. Environment.ProcessPath is { } me ? new[] { Newcomer.Key(me) } : []] : null, links, opens, p.LogOn);
    }
    /// <summary>What the helper has to block now, and what once Deskhand has closed (null when that is the same); the programs that are known; and what it has to count and note.</summary>
    internal sealed record Order(List<Rule> Now, List<Rule>? After, List<string>? Known, List<Counted>? Links = null, List<Opened>? Opens = null, bool Log = false)
    {
        [System.Text.Json.Serialization.JsonIgnore] public bool Listens => Known != null || Links is { Count: > 0 } || Opens is { Count: > 0 } || Log;
    }
    internal sealed record Counted(string Id, int Left, List<Rule> Rules);
    internal sealed record Opened(string Id, string Path);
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
            catch (Exception e) when (e is IOException or ObjectDisposedException or JsonException) { Program.Log("Firewall helper: " + e.Message); }
            if (mine != _pipe) return; // a later helper has taken over
            if (_watching) Avalonia.Threading.Dispatcher.UIThread.Post(() => { if (Prefs.Now.AskOn) Blind("The firewall helper stopped."); else if (Prefs.Now.LogOn) { Side.Trouble = "The log has stopped. Turn it off and on again."; Side.Tell(); } Passes.Lost(); }); _watching = false; _answer?.TrySetResult(null);
        });
        if (!quiet && Deskhand.Once.On && await Tell(Deskhand.Once.Order(true)) is not "ok" and var late) Program.Log("Renewing the helper: " + late); // Deskhand was updated, and this one yes is enough for both
        return null;
    }
    /// <summary>What the helper says: the answer to an order, or one word and what belongs to it.</summary>
    static void Heard(string l)
    {
        int s = l.IndexOf(' '); var (word, rest) = s < 0 ? (l, "") : (l[..s], l[(s + 1)..]); void Do(Action a) => Avalonia.Threading.Dispatcher.UIThread.Post(a);
        switch (word)
        {
            case "new": var path = JsonSerializer.Deserialize<string>(rest)!; Do(() => Ask.Want(path)); break; // tried to go online and was held back
            case "blind": Blind(rest); break;
            case "visit": Journal.Heard(JsonSerializer.Deserialize<Visit>(rest)!); break;
            case "link": Do(() => Passes.Linked(rest)); break;
            case "over": Do(() => Passes.Over(rest)); break;
            case "pids": var r = JsonSerializer.Deserialize<Ran>(rest)!; Do(() => Passes.Ran(r.Id, r.Pids)); break;
            case "flows": NoFlows = rest != "1"; if (NoFlows) Program.Log("No reports about connections, so looking instead. " + rest); Do(() => { Passes.Update(); Journal.Update(); }); Deaf(); break;
            case "starts": NoStarts = rest != "1"; if (NoStarts) Program.Log("No reports about programs, so looking instead. " + rest); Do(Passes.Update); Deaf(); break;
            default: _answer?.TrySetResult(l); break;
        }
    }
    /// <summary>One kind of report is enough to notice new programs: at their start, or at their first connection.</summary>
    static void Deaf() { if (NoFlows && NoStarts && Prefs.Now.AskOn) Blind("Windows reports neither programs nor connections."); }
    internal sealed record Ran(string Id, List<int> Pids);

    /// <summary>New programs aren't noticed any more. Nobody may believe they are.</summary>
    static void Blind(string why) { Program.Log("Not watching: " + why); Avalonia.Threading.Dispatcher.UIThread.Post(() => { Side.Trouble = "Nobody is watching for new apps. Turn asking off and on again. " + why; Side.Tell(); }); }

    // ---- The helper, running as administrator ----

    /// <summary>Decides what the firewall has to hold: what the user blocked, and new programs that wait for an answer. Counts connections and opens where the user set a number.
    /// Everything here happens because Windows reported something or Deskhand sent an order.</summary>
    internal sealed class Doorman(Action<List<Rule>> write, Action<string> tell, string windows, string? me, Action<string, string>? say = null, Action<Rule>? quick = null)
    {
        sealed class Count { public int Left; public required List<Rule> Rules; public required HashSet<string> Paths; }
        readonly Lock _gate = new(); HashSet<string>? _known; readonly Dictionary<string, Rule> _held = new(StringComparer.OrdinalIgnoreCase); readonly HashSet<string> _told = []; List<Rule> _blocked = []; List<Rule>? _after;
        readonly Dictionary<string, Count> _counts = []; readonly HashSet<string> _spent = []; List<Opened> _opens = []; readonly Dictionary<uint, string> _running = []; readonly Dictionary<string, long> _seen = []; bool _log;
        /// <summary>Whether Windows reports connections. Null while that is being found out. If it doesn't, the question has to come when the program starts.</summary>
        public bool? Flows { get => _flows; set { lock (_gate) { if (_flows == value) return; _flows = value; if (value == false) foreach (var h in _held.Keys.ToList()) Question(h); } } }
        bool? _flows = false;
        public bool Wants(string id) { lock (_gate) return _counts.ContainsKey(id); }

        public void Obey(Order o, Action done)
        {
            lock (_gate)
            {
                _after = o.After; _blocked = [.. o.Now]; _known = o.Known == null ? null : [.. o.Known]; _log = o.Log;
                foreach (var h in _held.Keys.ToList()) if (_known == null || _known.Contains(Newcomer.Key(h))) _held.Remove(h);
                _told.IntersectWith(_held.Keys.Select(Newcomer.Key));
                foreach (var gone in _counts.Keys.Where(k => o.Links?.Any(l => l.Id == k) != true).ToList()) _counts.Remove(gone);
                _spent.IntersectWith((o.Links ?? []).Select(l => l.Id)); foreach (var l in (o.Links ?? []).Where(l => _spent.Contains(l.Id))) _blocked.AddRange(l.Rules); // this order was on its way when the limit was reached
                foreach (var l in o.Links ?? []) if (!_spent.Contains(l.Id) && !_counts.ContainsKey(l.Id)) _counts[l.Id] = new() { Left = l.Left, Rules = l.Rules, Paths = new(l.Rules.Select(r => r.Path), StringComparer.OrdinalIgnoreCase) }; // one that is being counted goes on here
                _opens = o.Opens ?? [];
                write([.. _blocked, .. _held.Values]); done();
            }
        }
        /// <summary>A program started. If it is new, it is blocked before anything else. The question comes when it tries to connect.</summary>
        public void Started(string? path)
        {
            lock (_gate)
            {
                if (_known == null || !Newcomer.IsNew(path, _known, windows, me) || _held.ContainsKey(path!) || _blocked.Any(b => b.Path.Equals(path, StringComparison.OrdinalIgnoreCase))) return;
                var rule = _held[path!] = new($"{Held}{path!.Split('\\')[^1]} {Mark(path)}", path);
                try { if (quick != null) quick(rule); else write([.. _blocked, .. _held.Values]); } catch { _held.Remove(path); throw; } // not blocked, so not held
                if (_flows == false) Question(path);
            }
        }
        void Question(string path) { if (_told.Add(Newcomer.Key(path))) tell(_held.TryGetValue(path, out var r) ? r.Path : path); }
        /// <summary>Windows allowed or stopped a connection.</summary>
        public void Connected(Flow f, string? path, long now)
        {
            if (path == null || f.Again || f.Inside) return;
            lock (_gate)
            {
                if (_known != null && !f.Incoming && path != "") { Started(path); if (_held.ContainsKey(path)) Question(path); }
                if (f.Stopped || !f.Real || _counts.Count == 0 && !_log) return;
                // Windows checks one connection in several places, and may report each.
                if (_seen.Count > 4000) foreach (var k in _seen.Where(x => now - x.Value > 60_000).Select(x => x.Key).ToList()) _seen.Remove(k);
                var key = $"{f.Protocol} {f.LocalPort} {f.Address} {f.Port} {path.ToLowerInvariant()}"; bool again = _seen.TryGetValue(key, out long at) && now - at < 60_000; _seen[key] = now; if (again) return;
                foreach (var (id, c) in _counts.Where(c => c.Value.Paths.Contains(path)).ToList())
                {
                    say?.Invoke("link", id); if (--c.Left >= 0) continue;
                    _counts.Remove(id); _spent.Add(id); // the first one too many: blocked right here, which ends the others as well
                    try { foreach (var r in c.Rules) if (!_blocked.Any(b => b.Path.Equals(r.Path, StringComparison.OrdinalIgnoreCase))) { _blocked.Add(r); quick?.Invoke(r); } if (quick == null) write([.. _blocked, .. _held.Values]); }
                    finally { say?.Invoke("over", id); }
                }
                if (_log) say?.Invoke("visit", JsonSerializer.Serialize(new Visit { At = Journal.Clock, Path = path, Host = f.Address.ToString(), Port = f.Port, Incoming = f.Incoming }));
            }
        }
        /// <summary>For limits on opens: which of the app's programs run. Windows says when one starts and when it ends.</summary>
        public void Ran(uint pid, string? path) { lock (_gate) { if (path != null && _opens.Where(o => o.Path.Equals(path, StringComparison.OrdinalIgnoreCase)).ToList() is { Count: > 0 } mine) { _running[pid] = path; mine.ForEach(Say); } } Started(path); }
        public void Ended(uint pid) { lock (_gate) if (_running.Remove(pid, out var path)) foreach (var o in _opens) if (o.Path.Equals(path, StringComparison.OrdinalIgnoreCase)) Say(o); }
        /// <summary>Takes what runs already, once Windows has begun to report the rest.</summary>
        public void Present(Func<List<(uint Pid, string Path)>> all)
        {
            lock (_gate)
            {
                if (_opens.Count == 0 && _known == null) return; var now = all(); _running.Clear();
                foreach (var (pid, path) in now) if (_opens.Any(o => o.Path.Equals(path, StringComparison.OrdinalIgnoreCase))) _running[pid] = path;
                _opens.ForEach(Say); foreach (var x in now.Select(n => n.Path).Distinct(StringComparer.OrdinalIgnoreCase)) Started(x);
            }
        }
        void Say(Opened o) => say?.Invoke("pids", JsonSerializer.Serialize(new Ran(o.Id, [.. _running.Where(r => r.Value.Equals(o.Path, StringComparison.OrdinalIgnoreCase)).Select(r => (int)r.Key).Order()])));
        /// <summary>Deskhand has closed. Nobody is left to ask, or to end an app's time online, so only the lasting blocks stay.</summary>
        public void Leave() { lock (_gate) { _known = null; _counts.Clear(); _opens = []; _log = false; if (_after != null) write(_after); } }
    }

    static readonly CancellationTokenSource Stopping = new();
    /// <summary>Windows is shutting down, or the service is being replaced.</summary>
    public static void StopHelper() => Stopping.Cancel();
    public static int Helper(string pipe)
    {
        if (!Deskhand.Once.GoodPipe(pipe)) return 87;
        Deskhand.Once.Hold();
        using var p = new NamedPipeClientStream(".", pipe, PipeDirection.InOut, PipeOptions.Asynchronous, System.Security.Principal.TokenImpersonationLevel.Identification); // whoever is at the other end may not borrow these rights
        // Without "asynchronous", Windows holds back every message while the helper waits for an order
        p.Connect(20000);
        using var r = new StreamReader(p); using var raw = new StreamWriter(p) { AutoFlush = true }; var w = TextWriter.Synchronized(raw); // several threads write
        void Say(string word, string rest) { try { w.WriteLine(word + " " + rest.ReplaceLineEndings(" ")); } catch (Exception e) when (e is IOException or ObjectDisposedException) { } } // Deskhand has closed
        var door = new Doorman(Write, x => Say("new", JsonSerializer.Serialize(x)), Environment.GetFolderPath(Environment.SpecialFolder.Windows), Environment.ProcessPath, Say, Add); bool watching = false, ready = false, listening = false;
        void Heard(Flow f) { try { if (!f.Stopped && !f.Inside && door.Flows == false) { door.Flows = true; Say("flows", "1"); } door.Connected(f, Disks.Path(f.App), Environment.TickCount64); } catch (Exception e) { Say("blind", "A program could not be held back: " + e.Message); } }
        void Proved(bool yes, string no) { if (door.Flows == true) return; door.Flows = yes; Say("flows", yes ? "1" : no); }
        try
        {
            while (r.ReadLineAsync(Stopping.Token).AsTask().GetAwaiter().GetResult() is { } line) // ends when Deskhand closes
                try
                {
                    if (line.StartsWith("once ")) { w.WriteLine((Deskhand.Once.Obey(line[5..]) ?? "ok").ReplaceLineEndings(" ")); continue; }
                    var o = JsonSerializer.Deserialize<Order>(line)!; bool flows = o.Known != null || o.Links is { Count: > 0 } || o.Log;
                    if (flows && !listening) { listening = true; door.Flows = null; try { Reports.Start(Heard, Proved); } catch (Exception e) { listening = false; Proved(false, e.Message); } }
                    door.Obey(o, () => w.WriteLine("ok"));
                    if (!flows && listening) { listening = false; Reports.Stop(); }
                    if (o.Known == null && o.Opens is not { Count: > 0 }) continue;
                    if (ready) door.Present(Newcomer.Pids);
                    else if (!watching)
                    {
                        watching = true;
                        new Thread(() => { Watch(door, () => { ready = true; Say("starts", "1"); door.Present(Newcomer.Pids); }, no => Say("starts", no), no => Say("blind", no)); watching = ready = false; }) { IsBackground = true, Name = "programs" }.Start();
                    }
                }
                catch (Exception e) when (e is not (IOException or OperationCanceledException)) { w.WriteLine("Windows Firewall could not be changed: " + e.Message.ReplaceLineEndings(" ")); }
        }
        catch (Exception e) when (e is IOException or OperationCanceledException) { } // Deskhand was stopped in the middle of something
        try { Reports.Stop(); } finally { door.Leave(); }
        return 0;
    }
    /// <summary>Windows tells about every program that starts or ends. Nothing is looked at in between.</summary>
    static void Watch(Doorman door, Action ready, Action<string> over, Action<string> failed)
    {
        try
        {
            dynamic wmi = ((dynamic)Activator.CreateInstance(Type.GetTypeFromProgID("WbemScripting.SWbemLocator")!)!).ConnectServer(".", @"root\cimv2");
            dynamic news = wmi.ExecNotificationQuery("SELECT * FROM Win32_ProcessTrace"); ready();
            while (true)
            {
                dynamic e = news.NextEvent(-1); uint pid = Convert.ToUInt32(e.Properties_.Item("ProcessID").Value); var kind = (string)e.Path_.Class; string? path = null;
                try { if (kind == "Win32_ProcessStopTrace") door.Ended(pid); else door.Ran(pid, path = Win.PathOf(pid)); } catch (Exception x) when (x is not IOException) { failed($"{path} could not be held back: {x.Message}"); } // the next one may work
            }
        }
        catch (Exception e) { over(e.Message); }
    }
    /// <summary>The helper may have started without a question, so it does nothing it wasn't made for: only rules with Deskhand's name, never against what keeps the PC running and safe.</summary>
    internal static bool May(Rule x) => x.Name.StartsWith("Deskhand") && !x.Path.Contains(@"\Windows Defender\", StringComparison.OrdinalIgnoreCase) && System.IO.Path.GetFileName(x.Path.Replace('\\', '/')).ToLowerInvariant() is not ("svchost.exe" or "lsass.exe" or "services.exe" or "msmpeng.exe");
    static void Add(Rule x) { dynamic fw = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FwPolicy2")!)!; Add(fw, x); }
    static void Add(dynamic fw, Rule x)
    {
        if (!May(x) || !System.IO.Path.IsPathFullyQualified(x.Path) || !x.Path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) return;
        dynamic n = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FWRule")!)!;
        n.Name = x.Name; n.Description = "Made by Deskhand. Turn the app back on in Deskhand to remove it."; n.Grouping = Group; n.ApplicationName = x.Path;
        n.Direction = 2; n.Action = 0; n.Profiles = int.MaxValue; n.Enabled = true; // outgoing, block, on every network
        fw.Rules.Add(n);
    }
    static void Write(List<Rule> want)
    {
        dynamic fw = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FwPolicy2")!)!;
        var old = new List<string>(); var have = new HashSet<string>(StringComparer.OrdinalIgnoreCase); var names = want.Select(x => x.Name).ToHashSet(); // by name: a program that was only waiting gets a lasting rule once the answer is no
        // Only ever touches rules in Deskhand's own group.
        foreach (dynamic r in fw.Rules)
            if ((string?)r.Grouping == Group) { if ((bool)r.Enabled && (string?)r.ApplicationName is { } a && names.Contains((string)r.Name) && have.Add(a)) continue; old.Add((string)r.Name); }
        foreach (var n in old) fw.Rules.Remove(n);
        foreach (var x in want) if (!have.Contains(x.Path) || old.Contains(x.Name)) Add(fw, x);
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
