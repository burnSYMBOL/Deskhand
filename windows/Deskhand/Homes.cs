namespace Deskhand;

/// <summary>An app that always opens in the same place.</summary>
public sealed record Home(AppRef App, Spot Spot)
{
    public static readonly Spot[] Spots = [.. Enum.GetValues<Spot>().Where(s => s.Part() != null || s == Spot.Center)];
    public bool Sound => App is { Path.Length: > 0, Name: not null } && Spots.Contains(Spot);
}

/// <summary>Puts the first window of a listed app in its place. Windows says when another window comes to the front, so nothing is looked at in between.</summary>
static class Homes
{
    static readonly Lock Gate = new(); static readonly Dictionary<uint, nint> Had = []; static List<Home> _list = [];
    internal static Func<nint, uint> PidOf = Win.Pid; internal static Func<uint, string?> PathOf = Win.PathOf; internal static Func<nint, bool> Lives = Win.IsWindow, Fits = Real; internal static Func<List<nint>> Open = () => Mover.Open(); internal static Action<nint, Spot> Put = Mover.Settle;

    /// <summary>After any change of the settings. Apps that are open already stay where they are.</summary>
    public static void Update()
    {
        var l = Prefs.Now.SnapOn ? Prefs.Now.Homes : []; if (l.SequenceEqual(_list)) return;
        lock (Gate)
        {
            var more = l.Where(h => !_list.Any(o => o.App.Same(h.App))).ToList(); _list = l; if (l.Count == 0) { Had.Clear(); return; } if (more.Count == 0) return;
            foreach (var h in Open()) { var pid = PidOf(h); if (PathOf(pid) is { } p && more.Any(m => Sys.Same(m.App.Path, p))) Had.TryAdd(pid, h); }
        }
    }
    /// <summary>Another window came to the front. Only the first one of an app goes to its place: a second one opens where the app wants it.</summary>
    public static void Front(nint h)
    {
        if (_list.Count == 0 || h == 0) return;
        lock (Gate)
        {
            var pid = PidOf(h); if (Had.TryGetValue(pid, out var had) && (had == h || Lives(had))) return;
            if (PathOf(pid) is not { } path || _list.FirstOrDefault(x => Sys.Same(x.App.Path, path)) is not { } home || !Fits(h)) return;
            if (Had.Count > 200) foreach (var gone in Had.Where(x => !Lives(x.Value)).Select(x => x.Key).ToList()) Had.Remove(gone);
            Had[pid] = h; Put(h, home.Spot);
        }
    }
    /// <summary>A window of its own that can be minimized: not a message, and not the picture an app shows while it opens.</summary>
    static bool Real(nint h) => Mover.Movable(h) && Win.GetWindow(h, 4) == 0 && (Win.GetWindowLong(h, -16) & 0x20000) != 0 && (Win.GetWindowLong(h, -20) & 0x80) == 0;
}
