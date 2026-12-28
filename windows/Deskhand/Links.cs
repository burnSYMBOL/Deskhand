using System.Collections.Concurrent;
using System.Diagnostics;
using System.Net;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;

namespace Deskhand;

public enum LinkState { Open, Connecting, Closing, Waiting, Closed }

/// <summary>One connection: which program, to where, and in what state.</summary>
public sealed record Link(AppRef App, uint Pid, string Type, string Local, IPAddress Address, int Port, LinkState State, long Seen, string? Name = null)
{
    public string Id => $"{Pid} {Type} {Local} {Address} {Port}";
    /// <summary>Part of Windows, or a program Windows won't name. Blocking those would take the whole PC offline.</summary>
    public bool System => App.Path == "" || App.Path.Contains(@"\Windows\", StringComparison.OrdinalIgnoreCase);
    public string Where => State == LinkState.Waiting ? "Anyone" : Name ?? Address.ToString();
    static readonly Dictionary<int, string> Known = new() { [20] = "FTP", [21] = "FTP", [22] = "SSH", [25] = "Mail", [53] = "DNS", [80] = "HTTP", [123] = "Time", [135] = "RPC", [137] = "NetBIOS", [138] = "NetBIOS", [139] = "Files", [143] = "Mail", [443] = "HTTPS", [445] = "Files", [465] = "Mail", [587] = "Mail", [853] = "DNS", [993] = "Mail", [995] = "Mail", [1900] = "Discovery", [3389] = "Remote desktop", [3478] = "Calls", [5222] = "Chat", [5228] = "Google push", [5353] = "Discovery", [8080] = "HTTP", [8443] = "HTTPS" };
    public string PortText => Port == 0 ? "" : PortName(Port);
    public static string PortName(int port) => Known.TryGetValue(port, out var n) ? $"{port} {n}" : port.ToString();
}

/// <summary>Every connection on this PC, straight from Windows' own tables.</summary>
static unsafe class Links
{
    static Dictionary<string, Link> _all = []; static readonly ConcurrentDictionary<IPAddress, string?> Names = new();
    public static IReadOnlyCollection<Link> All => _all.Values;

    static int Port(byte* p) => p[0] << 8 | p[1];
    static LinkState State(uint s) => s switch { 2 => LinkState.Waiting, 3 or 4 => LinkState.Connecting, 5 => LinkState.Open, _ => LinkState.Closing };
    static IPAddress Ip(byte* p, int n) => new(new ReadOnlySpan<byte>(p, n));

    // The four kinds of rows Windows hands out. Pointers in, one connection out.
    public static Link Tcp4(byte* r, long now) { var s = State(*(uint*)r); return new(Program(*(uint*)(r + 20)), *(uint*)(r + 20), "TCP", $"{Ip(r + 4, 4)}:{Port(r + 8)}", Ip(r + 12, 4), s == LinkState.Waiting ? Port(r + 8) : Port(r + 16), s, now); }
    public static Link Tcp6(byte* r, long now) { var s = State(*(uint*)(r + 48)); return new(Program(*(uint*)(r + 52)), *(uint*)(r + 52), "TCP", $"[{Ip(r, 16)}]:{Port(r + 20)}", Ip(r + 24, 16), s == LinkState.Waiting ? Port(r + 20) : Port(r + 44), s, now); }
    public static Link Udp4(byte* r, long now) => new(Program(*(uint*)(r + 8)), *(uint*)(r + 8), "UDP", $"{Ip(r, 4)}:{Port(r + 4)}", IPAddress.Any, Port(r + 4), LinkState.Waiting, now);
    public static Link Udp6(byte* r, long now) => new(Program(*(uint*)(r + 24)), *(uint*)(r + 24), "UDP", $"[{Ip(r, 16)}]:{Port(r + 20)}", IPAddress.IPv6Any, Port(r + 20), LinkState.Waiting, now);

    static readonly Dictionary<uint, (AppRef App, long At)> Programs = [];
    static AppRef Program(uint pid)
    {
        long now = Environment.TickCount64;
        if (Programs.TryGetValue(pid, out var had) && now - had.At < 30000) return had.App; // numbers are reused, so ask again now and then
        AppRef? a = null;
        if (OperatingSystem.IsWindows())
        {
            if (pid > 4 && Win.PathOf(pid) is { } path) a = Traffic.Name(path);
            else try { using var p = Process.GetProcessById((int)pid); a = new(pid == 4 ? "Windows" : p.ProcessName, ""); } catch { }
        }
        a ??= new("Program " + pid, ""); Programs[pid] = (a, now);
        return a;
    }

    /// <summary>Takes one look. Call about once a second, off the main thread.</summary>
    public static void Look()
    {
        long now = Environment.TickCount64; var next = new Dictionary<string, Link>();
        void Add(Link l) { if (l.Pid != 0 && !(l.State != LinkState.Waiting && IPAddress.IsLoopback(l.Address)) && !l.Local.StartsWith("127.") && !l.Local.StartsWith("[::1]")) next[l.Id] = l; }
        Traffic.Table(2, 24, r => Add(Tcp4(r, now))); Traffic.Table(23, 56, r => Add(Tcp6(r, now)));
        Traffic.Table(2, 12, r => Add(Udp4(r, now)), udp: true); Traffic.Table(23, 28, r => Add(Udp6(r, now)), udp: true);
        // Ones that just ended stay on the list for a few seconds, so short ones can be seen at all.
        foreach (var (id, l) in _all) if (!next.ContainsKey(id) && now - l.Seen < 8000 && l.State != LinkState.Waiting) next[id] = l with { State = LinkState.Closed };
        if (Prefs.Now.NetNames) foreach (var (id, l) in next.ToList()) if (l.State != LinkState.Waiting && Name(l.Address) is { } n) next[id] = l with { Name = n };
        _all = next;
    }
    /// <summary>The name for an address, from this PC's own name server. Each one is asked once.</summary>
    static string? Name(IPAddress a)
    {
        if (Names.TryGetValue(a, out var n)) return n;
        if (a.IsIPv6LinkLocal || a.IsIPv6Multicast) return null;
        if (Names.Count > 3000) Names.Clear();
        Names[a] = null;
        _ = HostName.Ask(a, h => Names[a] = h);
        return null;
    }
    public static void Fake(IEnumerable<Link> l) => _all = l.ToDictionary(x => x.Id);

    public static readonly string[] Columns = ["App", "Connected to", "Port", "Type", "State"];
    public static List<Link> Pick(IEnumerable<Link> all, string find, bool waiting, int by, bool down)
    {
        find = find.Trim(); const StringComparison C = StringComparison.CurrentCultureIgnoreCase;
        var l = all.Where(x => (waiting || x.State != LinkState.Waiting) && (find == "" || x.App.Name.Contains(find, C) || x.Where.Contains(find, C) || x.Address.ToString().Contains(find, C) || x.PortText.Contains(find, C) || x.Type.Contains(find, C) || x.State.ToString().Contains(find, C)));
        IOrderedEnumerable<Link> By<K>(Func<Link, K> k, IComparer<K>? c = null) => down ? l.OrderByDescending(k, c) : l.OrderBy(k, c);
        var s = StringComparer.CurrentCultureIgnoreCase;
        return [.. (by switch { 1 => By(x => x.Where, s), 2 => By(x => x.Port), 3 => By(x => x.Type), 4 => By(x => x.State), _ => By(x => x.App.Name, s) }).ThenBy(x => x.App.Name, s).ThenBy(x => x.Where, s).ThenBy(x => x.Id)];
    }
}

static class HostName
{
    static readonly SemaphoreSlim Asking = new(4);
    public static async Task Ask(IPAddress a, Action<string> found)
    {
        await Asking.WaitAsync().ConfigureAwait(false);
        try { var h = (await Dns.GetHostEntryAsync(a.ToString()).WaitAsync(TimeSpan.FromSeconds(8)).ConfigureAwait(false)).HostName; if (h != a.ToString()) found(h); } catch { } finally { Asking.Release(); }
    }
}

/// <summary>The list of connections. Rows are kept and changed in place, so nothing moves under the cursor unless the order really changed.</summary>
sealed class LinkList : DockPanel
{
    const string Widths = "5*,7*,120,56,104,92";
    sealed class Row { public required Border Box; public required TextBlock Where, State; public required Border Dot; public required Button Cut; public required Control Dim; public Link? Was; public bool? Off; }
    readonly StackPanel _rows = new(); readonly Dictionary<string, Row> _have = []; readonly Action<AppRef> _flip; readonly TextBlock _none; readonly Grid _head = new() { ColumnDefinitions = new(Widths), Margin = new(14, 0, 24, 0), Height = 32 };
    int _by; bool _down; List<string> _order = [];
    public string Find = ""; public int Count { get; private set; }
    public event Action? Filled;

    public LinkList(Action<AppRef> flip)
    {
        _flip = flip; _none = Ui.Note(""); _none.Mid(); Head();
        var top = new Border { Child = _head, BorderBrush = Ui.B(Ui.Line), BorderThickness = new(0, 0, 0, 1) }; SetDock(top, Dock.Top); Children.Add(top);
        Children.Add(new Panel { Children = { new ScrollViewer { Content = _rows }, _none } });
    }
    void Head()
    {
        _head.Children.Clear();
        for (int i = 0; i < Links.Columns.Length; i++)
        {
            int n = i; var t = Ui.Row(5, Ui.T(Links.Columns[i], 12, FontWeight.SemiBold)); if (i == _by) t.Children.Add(Ui.Icon(_down ? "down" : "up", 11, Ui.B(Ui.Soft), 2.6));
            var b = Ui.Plain(t, "Sort by " + Links.Columns[i], () => { if (_by == n) _down = !_down; else (_by, _down) = (n, false); Head(); Fill(); }); b.HorizontalAlignment = HorizontalAlignment.Left; Grid.SetColumn(b, i); _head.Children.Add(b);
        }
    }
    static IBrush Tint(LinkState s) => Ui.B(s switch { LinkState.Open => Ui.Brand, LinkState.Connecting or LinkState.Closing => Ui.Warn, _ => Ui.Soft }, s is LinkState.Closed or LinkState.Waiting ? .6 : 1);
    static TextBlock Cell(string s, IBrush? c = null) { var t = Ui.T(s, 12.5, c: c); t.TextTrimming = TextTrimming.CharacterEllipsis; t.Margin = new(0, 0, 10, 0); return t; }

    Row Make(Link l)
    {
        var name = Cell(l.App.Name); name.Margin = new(9, 0, 10, 0); var app = new Grid { ColumnDefinitions = new("Auto,*") }; app.Children.Add(Ui.AppIcon(l.App.Path == "" ? null : l.App.Path, 18)); Grid.SetColumn(name, 1); app.Children.Add(name);
        ToolTip.SetTip(app, l.App.Path == "" ? $"{l.App.Name}, process {l.Pid}" : l.App.Path);
        var where = Cell(""); var state = Ui.T("", 12.5); var dot = new Border { Width = 7, Height = 7, CornerRadius = new(4) }; var cut = Ui.Plain(Ui.T(""), "", () => _flip(l.App)); cut.HorizontalAlignment = HorizontalAlignment.Left;
        var g = new Grid { ColumnDefinitions = new(Widths) }; Control[] cells = [app, where, Cell(l.PortText, Ui.B(Ui.Soft)), Cell(l.Type, Ui.B(Ui.Soft)), Ui.Row(7, dot, state), l.System ? Ui.T("Windows", 12, c: Ui.B(Ui.Soft)) : cut];
        for (int i = 0; i < cells.Length; i++) { cells[i].VerticalAlignment = VerticalAlignment.Center; Grid.SetColumn(cells[i], i); g.Children.Add(cells[i]); }
        return new() { Box = new Border { Height = 32, Padding = new(14, 0, 24, 0), Child = g }, Where = where, State = state, Dot = dot, Cut = cut, Dim = app };
    }
    public void Fill()
    {
        var want = Links.Pick(Links.All, Find, Prefs.Now.NetWaiting, _by, _down); Count = want.Count; var ids = want.Select(l => l.Id).ToList();
        foreach (var gone in _have.Keys.Except(ids).ToList()) _have.Remove(gone);
        foreach (var l in want)
        {
            if (!_have.TryGetValue(l.Id, out var r)) _have[l.Id] = r = Make(l);
            if (r.Was == null || r.Was.Where != l.Where) { r.Where.Text = l.Where; ToolTip.SetTip(r.Where, l.State == LinkState.Waiting ? $"Waiting on {l.Local}" : $"{l.Address}, from {l.Local}"); }
            if (r.Was?.State != l.State) { r.State.Text = l.State.ToString(); r.Dot.Background = Tint(l.State); r.Dim.Opacity = r.Where.Opacity = l.State == LinkState.Closed ? .5 : 1; }
            bool off = Prefs.Now.IsCut(l.App);
            if (r.Off != off) { r.Off = off; r.Cut.Content = Ui.T(off ? "Let back on" : "Cut off", 12, FontWeight.Medium, Ui.B(off ? Ui.Brand : Ui.Stop)); AutomationProperties.SetName(r.Cut, (off ? "Connection: let back on " : "Connection: cut off ") + l.App.Name); }
            r.Was = l;
        }
        if (!ids.SequenceEqual(_order))
        {
            _order = ids; _rows.Children.Clear(); int i = 0;
            foreach (var id in ids) { var b = _have[id].Box; b.Background = i++ % 2 == 1 ? Ui.B(Ui.Line, .35) : Brushes.Transparent; _rows.Children.Add(b); }
        }
        _none.Text = Count > 0 ? "" : Find.Trim() == "" ? "Connections appear here as soon as there are any." : $"Nothing matches “{Find.Trim()}”.";
        Filled?.Invoke();
    }
}
