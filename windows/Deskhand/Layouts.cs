using System.Diagnostics;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>Where one window was: in fractions of the screen beside the taskbar, so it still fits after that changes. The title is only kept when the app has several windows, to tell them apart.</summary>
public sealed record Spotted(AppRef App, string Title, double X, double Y, double W, double H, string Screen = "", bool Max = false);

/// <summary>Where windows were, under a name of the user's own.</summary>
public sealed record Layout(string Id, string Name, List<Spotted> Places, Combo? Keys = null)
{
    public static (double X, double Y, double W, double H) Part(Box f, Box u) => ((double)(f.Left - u.Left) / u.Width, (double)(f.Top - u.Top) / u.Height, (double)f.Width / u.Width, (double)f.Height / u.Height);
    public static Box Frame(Spotted p, Box u)
    {
        double w = Math.Clamp(p.W, .02, 1) * u.Width, h = Math.Clamp(p.H, .02, 1) * u.Height;
        // A bit may hang off the screen, as it did when it was saved, but never so much that the window can't be reached.
        double x = Math.Clamp(u.Left + p.X * u.Width, u.Left - w * .8, u.Right - w * .2), y = Math.Clamp(u.Top + p.Y * u.Height, u.Top, u.Bottom - 30);
        int l = (int)Math.Round(x), t = (int)Math.Round(y); return new(l, t, l + (int)Math.Round(w), t + (int)Math.Round(h));
    }
    /// <summary>Which window goes to which place: first the ones with the same title, then the rest from front to back. -1 for none.</summary>
    public static int[] Match(IReadOnlyList<string> wanted, IReadOnlyList<string> have)
    {
        var free = Enumerable.Range(0, have.Count).ToList(); var r = Enumerable.Repeat(-1, wanted.Count).ToArray();
        for (int i = 0; i < r.Length; i++) if (wanted[i] != "") { int k = free.FindIndex(j => have[j] == wanted[i]); if (k >= 0) { r[i] = free[k]; free.RemoveAt(k); } }
        for (int i = 0; i < r.Length; i++) if (r[i] < 0 && free.Count > 0) { r[i] = free[0]; free.RemoveAt(0); }
        return r;
    }
    public static string FreeName(List<Layout> all) { for (int n = 1; ; n++) if (!all.Any(l => l.Name == "Layout " + n)) return "Layout " + n; }
    public bool Sound => Id != null && Name != null && Places?.All(p => p?.App?.Path != null && p.Title != null && new[] { p.X, p.Y, p.W, p.H }.All(v => double.IsFinite(v) && Math.Abs(v) < 50)) == true;
}

/// <summary>Saves where windows are and puts them back. Does nothing at all in between.</summary>
static class Layouts
{
    static readonly Lock Gate = new();
    public static string? Note { get; private set; } // what went wrong last time, shown on the page
    static void Tell(string? t) => Dispatcher.UIThread.Post(() => { if (Note != t) { Note = t; Side.Tell(); } });

    /// <summary>The windows of this desktop, front to back, without Deskhand's own and those of apps that are left alone.</summary>
    static List<Spotted> Look()
    {
        var l = new List<Spotted>();
        foreach (var h in Mover.Open())
        {
            if (Mover.Skips(h) || Win.PathOf(Win.Pid(h)) is not { } exe || string.Equals(exe, Environment.ProcessPath, StringComparison.OrdinalIgnoreCase)) continue;
            var m = Win.MonitorFromWindow(h, 2); var u = Win.Monitor(m).Work; if (u.Width <= 0 || u.Height <= 0) continue;
            var (x, y, w, t) = Layout.Part(Win.Frame(h), u); l.Add(new(Traffic.Name(exe), Win.Title(h), x, y, w, t, Win.ScreenName(m), Win.IsZoomed(h)));
        }
        return [.. l.Select(p => l.Count(o => o.App.Same(p.App)) < 2 && !Hosted(p.App) ? p with { Title = "" } : p)];
    }
    /// <summary>Many small apps from the Store share one program for their windows, so only the title tells them apart.</summary>
    static bool Hosted(AppRef a) => a.Id.EndsWith(@"\applicationframehost.exe", StringComparison.Ordinal);

    /// <summary>Saves the windows as they are now, as a new layout or in place of an old one.</summary>
    public static void Save(string? over, Action? done = null) => Task.Run(() =>
    {
        var now = Look();
        Dispatcher.UIThread.Post(() =>
        {
            if (now.Count == 0) { Tell("No windows to save on this desktop."); done?.Invoke(); return; }
            Tell(null);
            Prefs.Set(p => p.Layouts = over == null ? [.. p.Layouts, new Layout(Guid.NewGuid().ToString("N"), Layout.FreeName(p.Layouts), now)] : [.. p.Layouts.Select(l => l.Id == over ? l with { Places = now } : l)]);
            done?.Invoke();
        });
    });

    public static void Put(string id) { if (Prefs.Now.Layouts.FirstOrDefault(l => l.Id == id) is { } l) Task.Run(() => { lock (Gate) try { Put(l.Places, Prefs.Now.LayoutsOpen); } catch (Exception e) { Program.Log("Layout: " + e.Message); } }); }
    static void Put(List<Spotted> places, bool open)
    {
        var placed = new Dictionary<Spotted, nint>(ReferenceEqualityComparer.Instance);
        var left = places.GroupBy(p => p.App.Id).Select(g => g.ToList()).Where(g => Arrange(g, placed) == 0).ToList();
        if (open && left.Count > 0)
        {
            foreach (var g in left) if (!Hosted(g[0].App)) try { using var _ = Process.Start(new ProcessStartInfo(g[0].App.Path) { UseShellExecute = true, WorkingDirectory = Path.GetDirectoryName(g[0].App.Path) ?? "" }); } catch (Exception e) { Program.Log(g[0].App.Name + ": " + e.Message); }
            // Only while the apps that were just opened get ready, and never longer than this.
            long end = Environment.TickCount64 + 20_000; var settling = new List<(List<Spotted> G, long Until)>();
            while (Environment.TickCount64 < end && (left.Count > 0 || settling.Count > 0))
            {
                Thread.Sleep(250);
                left.RemoveAll(g => { if (Arrange(g, placed) == 0) return false; settling.Add((g, Environment.TickCount64 + 1500)); return true; });
                // Apps often put their windows where they were themselves, or open a second one, a moment after the first shows.
                settling.RemoveAll(s => { if (Environment.TickCount64 < s.Until) return false; foreach (var p in s.G) placed.Remove(p); Arrange(s.G, placed); return true; });
            }
        }
        // From back to front, so that what was on top is on top again.
        foreach (var p in places.AsEnumerable().Reverse()) if (placed.TryGetValue(p, out var h)) Win.SetWindowPos(h, 0, 0, 0, 0, 0, 0x13);
        if (places.FirstOrDefault(placed.ContainsKey) is { } top) Win.SetForegroundWindow(placed[top]);
        SeamDrag.Changed(); Tell(left.Count > 0 && open ? "No window to place for " + string.Join(", ", left.Select(g => g[0].App.Name)) + "." : null);
    }
    /// <summary>Returns how many windows it placed.</summary>
    static int Arrange(List<Spotted> g, Dictionary<Spotted, nint> placed)
    {
        var all = Mover.Open(true).Where(h => Win.PathOf(Win.Pid(h))?.ToLowerInvariant() == g[0].App.Id).ToList(); if (Hosted(g[0].App)) all.RemoveAll(h => !g.Any(p => p.Title == Win.Title(h)));
        var to = Layout.Match([.. g.Select(p => p.Title)], [.. all.Select(Win.Title)]); var screens = Mover.Screens(); int n = 0;
        for (int i = 0; i < g.Count; i++)
        {
            if (to[i] < 0 || screens.Count == 0) continue;
            var m = screens.FirstOrDefault(s => Win.ScreenName(s) == g[i].Screen); if (m == 0) m = Win.MonitorFromPoint(default, 1); // that screen is gone: the main one
            Mover.Fit(all[to[i]], Layout.Frame(g[i], Win.Monitor(m).Work), g[i].Max); placed[g[i]] = all[to[i]]; n++;
        }
        return n;
    }
}
