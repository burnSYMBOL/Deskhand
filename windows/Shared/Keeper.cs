using System.IO.Pipes;
using System.Runtime.InteropServices;

namespace Deskhand;

/// <summary>A block in Windows' firewall.</summary>
sealed record Rule(string Name, string Path)
{
    public static void Put(Pack p, Rule r) => p.Add(r.Name).Add(r.Path);
    public static Rule Get(Pack p) => new(p.Text(), p.Text());
}
sealed record Counted(string Id, int Left, List<Rule> Rules);
sealed record Opened(string Id, string Path);
/// <summary>What the helper has to block now, and what once Deskhand has closed (null when that is the same); the programs that are known; and what it has to count and note.</summary>
sealed record Order(List<Rule> Now, List<Rule>? After, List<string>? Known, List<Counted>? Links = null, List<Opened>? Opens = null, bool Log = false, string Owner = "")
{
    public bool Listens => Known != null || Links is { Count: > 0 } || Opens is { Count: > 0 } || Log;
    public string Text() => new Pack().Add(Now, Rule.Put).Add(After, Rule.Put).Add(Known, (p, k) => p.Add(k)).Add(Links, (p, c) => p.Add(c.Id).Add(c.Left).Add(c.Rules, Rule.Put)).Add(Opens, (p, o) => p.Add(o.Id).Add(o.Path)).Add(Log ? 1 : 0).Add(Owner).ToString();
    public static Order Read(string line) { var p = new Pack(line); return new(p.List(Rule.Get) ?? [], p.List(Rule.Get), p.List(x => x.Text()), p.List(x => new Counted(x.Text(), x.Number(), x.List(Rule.Get) ?? [])), p.List(x => new Opened(x.Text(), x.Text())), p.Number() == 1, p.Text()); }
}

/// <summary>The helper, running as administrator. Changes the firewall, and has Windows report programs and connections.</summary>
static class Keeper
{
    /// <summary>The names of rules that hold a new program back until there is an answer.</summary>
    public const string Held = "Deskhand waits: ";
    /// <summary>The firewall is the same for everyone who uses this PC, so each rule ends with a mark of the person it belongs to, and nobody's Deskhand touches the others'. Rules from before 1.11.2 have no mark and belong to whoever comes first.</summary>
    internal static bool Mine(string name, string owner) { int i = name.LastIndexOf(" u-", StringComparison.Ordinal); return i < 0 || name.Length != i + 9 || name.Substring(i + 1) == owner; }

    /// <summary>Decides what the firewall has to hold: what the user blocked, and new programs that wait for an answer. Counts connections and opens where the user set a number.
    /// Everything here happens because Windows reported something or Deskhand sent an order.</summary>
    internal sealed class Doorman(Action<List<Rule>> write, Action<string> tell, string windows, string? me, Action<string, string>? say = null, Action<Rule>? quick = null, Func<string, string>? stamp = null)
    {
        sealed class Count(int left, List<Rule> rules) { public int Left = left; public readonly List<Rule> Rules = rules; public readonly HashSet<string> Paths = new(rules.Select(r => r.Path), StringComparer.OrdinalIgnoreCase); }
        readonly object _gate = new(); HashSet<string>? _known; readonly Dictionary<string, string> _stamps = new(StringComparer.OrdinalIgnoreCase); readonly Dictionary<string, Rule> _held = new(StringComparer.OrdinalIgnoreCase); readonly HashSet<string> _told = []; List<Rule> _blocked = []; List<Rule>? _after;
        readonly Dictionary<string, Count> _counts = []; readonly HashSet<string> _spent = []; List<Opened> _opens = []; readonly Dictionary<uint, string> _running = []; readonly Dictionary<string, long> _seen = []; bool _log; string _owner = "";
        /// <summary>Whether Windows reports connections. Null while that is being found out. If it doesn't, the question has to come when the program starts.</summary>
        public bool? Flows { get => _flows; set { lock (_gate) { if (_flows == value) return; _flows = value; if (value == false) foreach (var h in _held.Keys.ToList()) Question(h); } } }
        bool? _flows = false;
        public bool Wants(string id) { lock (_gate) return _counts.ContainsKey(id); }

        public void Obey(Order o, Action done)
        {
            lock (_gate)
            {
                _owner = o.Owner; _after = o.After; _blocked = [.. o.Now]; _known = o.Known == null ? null : [.. o.Known]; _log = o.Log;
                foreach (var h in _held.Keys.ToList()) if (_known == null || _known.Contains(Programs.Key(h))) _held.Remove(h);
                _told.IntersectWith(_held.Keys.Select(Programs.Key));
                foreach (var gone in _counts.Keys.Where(k => o.Links?.Any(l => l.Id == k) != true).ToList()) _counts.Remove(gone);
                _spent.IntersectWith((o.Links ?? []).Select(l => l.Id)); foreach (var l in (o.Links ?? []).Where(l => _spent.Contains(l.Id))) _blocked.AddRange(l.Rules); // this order was on its way when the limit was reached
                foreach (var l in o.Links ?? []) if (!_spent.Contains(l.Id) && !_counts.ContainsKey(l.Id)) _counts[l.Id] = new(l.Left, l.Rules); // one that is being counted goes on here
                _opens = o.Opens ?? [];
                write([.. _blocked, .. _held.Values]); done();
            }
        }
        /// <summary>A program started. If it is new, it is blocked before anything else. The question comes when it tries to connect.</summary>
        public void Started(string? path)
        {
            lock (_gate)
            {
                if (_known != null && stamp != null && path != null && Programs.Counts(path, windows, me) && _known.Contains(Programs.Key(path)))
                {
                    // Known, but its file has changed since the last look: Deskhand finds out whether it is still by the same maker.
                    var s = stamp(path); if (_stamps.TryGetValue(path, out var had) && had == s) return; if (_stamps.Count > 5000) _stamps.Clear(); _stamps[path] = s; say?.Invoke("ran", path); return;
                }
                if (_known == null || !Programs.IsNew(path, _known, windows, me) || _held.ContainsKey(path!) || _blocked.Any(b => b.Path.Equals(path, StringComparison.OrdinalIgnoreCase))) return;
                var rule = _held[path!] = new($"{Held}{Sys.FileOf(path!)} {Programs.Mark(path!)}{(_owner == "" ? "" : " " + _owner)}", path!);
                try { if (quick != null) quick(rule); else write([.. _blocked, .. _held.Values]); } catch { _held.Remove(path!); throw; } // not blocked, so not held
                if (_flows == false) Question(path!);
            }
        }
        void Question(string path) { if (_told.Add(Programs.Key(path))) tell(_held.TryGetValue(path, out var r) ? r.Path : path); }
        /// <summary>Windows allowed or stopped a connection.</summary>
        public void Connected(Flow f, string? path, long now)
        {
            if (path == null || f.Again || f.Inside) return;
            lock (_gate)
            {
                if (_known != null && !f.Incoming && path != "") { if (!_known.Contains(Programs.Key(path)) || !_stamps.ContainsKey(path)) Started(path); if (_held.ContainsKey(path)) Question(path); }
                if (f.Stopped || !f.Real || _counts.Count == 0 && !_log) return;
                // Windows checks one connection in several places, and may report each.
                if (_seen.Count > 4000) foreach (var k in _seen.Where(x => now - x.Value > 60_000).Select(x => x.Key).ToList()) _seen.Remove(k);
                var key = $"{f.Protocol} {f.LocalPort} {f.Address} {f.Port} {path.ToLowerInvariant()}"; bool again = _seen.TryGetValue(key, out long at) && now - at < 60_000; _seen[key] = now; if (again) return;
                foreach (var x in _counts.Where(c => c.Value.Paths.Contains(path)).ToList())
                {
                    var (id, c) = (x.Key, x.Value);
                    say?.Invoke("link", id); if (--c.Left >= 0) continue;
                    _counts.Remove(id); _spent.Add(id); // the first one too many: blocked right here, which ends the others as well
                    try { foreach (var r in c.Rules) if (!_blocked.Any(b => b.Path.Equals(r.Path, StringComparison.OrdinalIgnoreCase))) { _blocked.Add(r); quick?.Invoke(r); } if (quick == null) write([.. _blocked, .. _held.Values]); }
                    finally { say?.Invoke("over", id); }
                }
                if (_log) say?.Invoke("visit", new Pack().Add(path).Add(f.Address.ToString()).Add(f.Port).Add(f.Incoming ? 1 : 0).ToString());
            }
        }
        /// <summary>For limits on opens: which of the app's programs run. Windows says when one starts and when it ends.</summary>
        public void Ran(uint pid, string? path) { lock (_gate) { if (path != null && _opens.Where(o => o.Path.Equals(path, StringComparison.OrdinalIgnoreCase)).ToList() is { Count: > 0 } mine) { _running[pid] = path; mine.ForEach(Say); } } Started(path); }
        public void Ended(uint pid) { lock (_gate) if (_running.TryGetValue(pid, out var path) && _running.Remove(pid)) foreach (var o in _opens) if (o.Path.Equals(path, StringComparison.OrdinalIgnoreCase)) Say(o); }
        /// <summary>Takes what runs already, once Windows has begun to report the rest.</summary>
        public void Present(Func<List<KeyValuePair<uint, string>>> all)
        {
            lock (_gate)
            {
                if (_opens.Count == 0 && _known == null) return; var now = all(); _running.Clear();
                foreach (var n in now) if (_opens.Any(o => Sys.Same(o.Path, n.Value))) _running[n.Key] = n.Value;
                _opens.ForEach(Say); foreach (var x in now.Select(n => n.Value).Distinct(StringComparer.OrdinalIgnoreCase)) Started(x);
            }
        }
        void Say(Opened o) => say?.Invoke("pids", new Pack().Add(o.Id).Add([.. _running.Where(r => Sys.Same(r.Value, o.Path)).Select(r => (int)r.Key).OrderBy(n => n)], (p, n) => p.Add(n)).ToString());
        /// <summary>Deskhand has closed. Nobody is left to ask, or to end an app's time online, so only the lasting blocks stay.</summary>
        public void Leave() { lock (_gate) { _known = null; _counts.Clear(); _opens = []; _log = false; if (_after != null) write(_after); } }
    }

    static volatile bool _stopping; static NamedPipeClientStream? _line;
    [DllImport("kernel32")] static extern bool CancelIoEx(SafeHandle h, nint what);
    /// <summary>Windows is shutting down, or the service is being replaced. Ends the wait for the next order, so that the lasting blocks are put in place.</summary>
    public static void Stop() { _stopping = true; new Thread(() => { for (int i = 0; i < 50 && _line is { } p; i++) { try { CancelIoEx(p.SafePipeHandle, 0); } catch (Exception e) when (e is ObjectDisposedException or InvalidOperationException) { return; } Thread.Sleep(100); } }) { IsBackground = true }.Start(); }
    /// <param name="once">What to do when asked to set up, or remove, the helper that doesn't need a question.</param>
    public static int Run(string pipe, Func<string, string?> once)
    {
        if (!HelperService.GoodPipe(pipe)) return 87; if (IntPtr.Size != 8) throw new PlatformNotSupportedException("The helper needs a 64-bit Windows.");
        using var p = new NamedPipeClientStream(".", pipe, PipeDirection.InOut, PipeOptions.Asynchronous, System.Security.Principal.TokenImpersonationLevel.Identification); // whoever is at the other end may not borrow these rights
        // Without "asynchronous", Windows holds back every message while the helper waits for an order
        p.Connect(20000); _line = p;
        using var r = new StreamReader(p); using var raw = new StreamWriter(p) { AutoFlush = true }; var w = TextWriter.Synchronized(raw); // several threads write
        void Say(string word, string rest) { try { w.WriteLine(word + " " + Sys.Line(rest)); } catch (Exception e) when (e is IOException or ObjectDisposedException) { } } // Deskhand has closed
        var owner = ""; var door = new Doorman(l => Write(l, owner), x => Say("new", x), Sys.Windows, Sys.Me, Say, Add, Sys.Stamp); bool watching = false, ready = false, listening = false;
        void Heard(Flow f) { try { if (!f.Stopped && !f.Inside && door.Flows == false) { door.Flows = true; Say("flows", "1"); } door.Connected(f, Disks.Path(f.App), Sys.Now); } catch (Exception e) { Say("blind", "A program could not be held back: " + e.Message); } }
        void Proved(bool yes, string no) { if (door.Flows == true) return; door.Flows = yes; Say("flows", yes ? "1" : no); }
        try
        {
            while (!_stopping && r.ReadLine() is { } line) // ends when Deskhand closes
                try
                {
                    if (line.StartsWith("once ", StringComparison.Ordinal)) { w.WriteLine(Sys.Line(once(line.Substring(5)) ?? "ok")); continue; }
                    var o = Order.Read(line); owner = o.Owner; bool flows = o.Known != null || o.Links is { Count: > 0 } || o.Log;
                    if (flows && !listening) { listening = true; door.Flows = null; try { Reports.Start(Heard, Proved); } catch (Exception e) { listening = false; Proved(false, e.Message); } }
                    door.Obey(o, () => w.WriteLine("ok"));
                    if (!flows && listening) { listening = false; Reports.Stop(); }
                    if (o.Known == null && o.Opens is not { Count: > 0 }) continue;
                    if (ready) door.Present(Sys.Running);
                    else if (!watching)
                    {
                        watching = true;
                        new Thread(() => { Watch(door, () => { ready = true; Say("starts", "1"); door.Present(Sys.Running); }, no => Say("starts", no), no => Say("blind", no)); watching = ready = false; }) { IsBackground = true, Name = "programs" }.Start();
                    }
                }
                catch (Exception e) when (e is not (IOException or OperationCanceledException)) { w.WriteLine("Windows Firewall could not be changed: " + Sys.Line(e.Message)); }
        }
        catch (Exception e) when (e is IOException or OperationCanceledException or ObjectDisposedException) { } // Deskhand was stopped in the middle of something
        _line = null; try { Reports.Stop(); } finally { door.Leave(); }
        try { w.Flush(); } catch (Exception e) when (e is IOException or ObjectDisposedException) { }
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
                try { if (kind == "Win32_ProcessStopTrace") door.Ended(pid); else door.Ran(pid, path = Sys.PathOf(pid)); } catch (Exception x) when (x is not IOException) { failed($"{path} could not be held back: {x.Message}"); } // the next one may work
            }
        }
        catch (Exception e) { over(e.Message); }
    }
    /// <summary>The helper may have started without a question, so it does nothing it wasn't made for: only rules with Deskhand's name, never against what keeps the PC running and safe.</summary>
    internal static bool May(Rule x) => x.Name.StartsWith("Deskhand", StringComparison.Ordinal) && !Sys.Has(x.Path, @"\Windows Defender\") && Sys.FileOf(x.Path).ToLowerInvariant() is not ("svchost.exe" or "lsass.exe" or "services.exe" or "msmpeng.exe");
    static bool Full(string p) => p.Length > 3 && p[1] == ':' && p[2] == '\\' || p.StartsWith(@"\\", StringComparison.Ordinal);
    static void Add(Rule x) { dynamic fw = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FwPolicy2")!)!; Add(fw, x); }
    static void Add(dynamic fw, Rule x)
    {
        if (!May(x) || !Full(x.Path) || !x.Path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) return;
        dynamic n = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FWRule")!)!;
        n.Name = x.Name; n.Description = "Made by Deskhand. Turn the app back on in Deskhand to remove it."; n.Grouping = HelperService.Name; n.ApplicationName = x.Path;
        n.Direction = 2; n.Action = 0; n.Profiles = int.MaxValue; n.Enabled = true; // outgoing, block, on every network
        fw.Rules.Add(n);
    }
    static void Write(List<Rule> want, string owner)
    {
        dynamic fw = Activator.CreateInstance(Type.GetTypeFromProgID("HNetCfg.FwPolicy2")!)!;
        var old = new List<string>(); var have = new HashSet<string>(StringComparer.OrdinalIgnoreCase); var names = new HashSet<string>(want.Select(x => x.Name)); // by name: a program that was only waiting gets a lasting rule once the answer is no
        // Only ever touches rules in Deskhand's own group.
        foreach (dynamic r in fw.Rules)
            if ((string?)r.Grouping == HelperService.Name && Mine((string)r.Name, owner)) { if ((bool)r.Enabled && (string?)r.ApplicationName is { } a && names.Contains((string)r.Name) && have.Add(a)) continue; old.Add((string)r.Name); }
        foreach (var n in old) fw.Rules.Remove(n);
        foreach (var x in want) if (!have.Contains(x.Path) || old.Contains(x.Name)) Add(fw, x);
    }
}
