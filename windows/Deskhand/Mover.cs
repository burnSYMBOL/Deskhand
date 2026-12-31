using System.Collections.Concurrent;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>Moves windows into place and remembers where they were. Works on its own thread, since a busy app can be slow to answer.</summary>
static class Mover
{
    static readonly BlockingCollection<Action> Work = [];
    static readonly Dictionary<nint, Box> Before = [], Placed = [];
    static Mover() => new Thread(() => { foreach (var a in Work.GetConsumingEnumerable()) try { a(); } catch (Exception e) { Program.Log("Moving a window: " + e.Message); } }) { IsBackground = true, Name = "windows" }.Start();

    public static void Do(Spot s, nint window = 0, bool offer = true) => Work.Add(() =>
    {
        if (s == Spot.Pair) { Pair(); return; }
        var h = window != 0 ? window : Win.GetForegroundWindow();
        if (!Movable(h)) return;
        Place(h, s); SeamDrag.Changed();
        if (offer && Prefs.Now.PickerOn && s is Spot.Left or Spot.Right) Offer(h, s == Spot.Left ? Spot.Right : Spot.Left);
    });

    static readonly string[] Shell = ["Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "Windows.UI.Core.CoreWindow", "XamlExplorerHostIslandWindow"];
    internal static bool Movable(nint h) => h != 0 && Win.IsWindowVisible(h) && !Shell.Contains(Win.Class(h)) && (Win.GetWindowLong(h, -16) & 0x00C40000) != 0; // has a caption or a sizing border

    /// <summary>Whether the user wants this window's app left alone: no swipes, shortcuts or shared lines.</summary>
    internal static bool Skips(nint h) => Prefs.Now.SnapSkips is { Count: > 0 } l && h != 0 && Prefs.Lists(l, Win.PathOf(Win.Pid(h)));

    /// <summary>The window whose title bar is under the point, 0 if none.</summary>
    public static nint TitleBar(Win.Point p)
    {
        var h = Win.GetAncestor(Win.WindowFromPoint(p), 2);
        if (!Movable(h) || Skips(h)) return 0;
        Win.SendMessageTimeoutW(h, Win.WM_NCHITTEST, 0, (nint)(((long)(short)p.Y << 16) | (ushort)p.X), 2, 80, out var hit);
        if (hit is 2 or 3 or 8 or 9 or 20) return h;
        // Browsers and many new apps draw their own title bar and call it content, so go by the top strip.
        var f = Win.Frame(h); int top = Math.Max(f.Top, Win.Monitor(Win.MonitorFromWindow(h, 2)).Monitor.Top);
        return hit == 1 && p.Y >= top && p.Y - top <= 40 * Win.GetDpiForWindow(h) / 96 ? h : 0;
    }

    /// <summary>For an app that just opened. Many put their window where it was last time a moment after it shows, so look once more.</summary>
    public static void Settle(nint h, Spot s)
    {
        void Once() { if (!Movable(h) || Win.IsIconic(h)) return; if (s == Spot.Full ? !Win.IsZoomed(h) : s == Spot.Center || Win.IsZoomed(h) || !Win.Frame(h).Near(Slot(h, s, Prefs.Now.Gap))) Place(h, s); SeamDrag.Changed(); }
        Work.Add(Once); Task.Delay(600).ContinueWith(_ => Work.Add(Once));
    }

    public static Box Slot(nint h, Spot s, double gap)
    {
        var m = Win.Monitor(Win.MonitorFromWindow(h, 2)).Work;
        return s.In(m, gap * Win.GetDpiForWindow(h) / 96) ?? m;
    }

    public static void Place(nint h, Spot s)
    {
        if (s == Spot.Minimize) { Win.ShowWindow(h, 6); return; }
        if (s == Spot.Full) { if (!Win.IsZoomed(h)) { Remember(h); Win.ShowWindow(h, 3); } return; }
        if (s == Spot.Restore)
        {
            if (Win.IsZoomed(h))
            {
                Win.ShowWindow(h, 9); // Windows itself knows where it was; a half stays a half, and the next swipe down undoes that
                if (!Placed.ContainsKey(h)) Before.Remove(h);
                return;
            }
            if (Before.Remove(h, out var b)) Put(h, b);
            Placed.Remove(h);
            return;
        }
        bool full = s == Spot.NextScreen && Win.IsZoomed(h); if (full && Monitors().Count < 2) return;
        if (Win.IsZoomed(h) || Win.IsIconic(h)) { Win.ShowWindow(h, 9); Thread.Sleep(40); }
        if (s.Part() != null) Remember(h);
        var f = Win.Frame(h); var mon = Win.MonitorFromWindow(h, 2); var u = Win.Monitor(mon).Work;
        Box goal;
        if (s == Spot.Center) { int x = u.Left + (u.Width - f.Width) / 2, y = u.Top + Math.Max(0, (u.Height - f.Height) / 2); goal = new(x, y, x + f.Width, y + f.Height); }
        else if (s == Spot.NextScreen)
        {
            var all = Monitors(); int i = all.IndexOf(mon);
            if (all.Count < 2) return;
            var t = Win.Monitor(all[(i + 1) % all.Count]).Work; double kx = (double)t.Width / u.Width, ky = (double)t.Height / u.Height;
            int x = t.Left + (int)((f.Left - u.Left) * kx), y = t.Top + (int)((f.Top - u.Top) * ky);
            goal = new(x, y, x + Math.Min(t.Width, (int)(f.Width * kx)), y + Math.Min(t.Height, (int)(f.Height * ky)));
        }
        else goal = Slot(h, s, Prefs.Now.Gap);
        Put(h, goal); if (full) { Win.ShowWindow(h, 3); return; } // a full window stays full on the other display
        if (s.Part() is { } part)
        {
            // A window that refuses to get that small stays against its edge instead of hanging off the screen.
            var got = Win.Frame(h);
            int dx = part.X > 0.01 && part.X + part.W > 0.99 && got.Width > goal.Width + 2 ? goal.Width - got.Width : 0, dy = part.Y > 0.01 && part.Y + part.H > 0.99 && got.Height > goal.Height + 2 ? goal.Height - got.Height : 0;
            if (dx != 0 || dy != 0) Win.SetWindowPos(h, 0, Raw(h).Left + dx, Raw(h).Top + dy, 0, 0, 0x15);
            Placed[h] = Win.Frame(h);
        }
        if (Before.Count > 400) { Before.Clear(); Placed.Clear(); }
    }
    /// <summary>Puts a window exactly there, for a saved layout, and waits for it. "Put back" still knows where it was.</summary>
    internal static void Fit(nint h, Box goal, bool max)
    {
        using var done = new ManualResetEventSlim();
        Work.Add(() =>
        {
            try
            {
                if (Win.IsZoomed(h) && max && Win.Monitor(Win.MonitorFromWindow(h, 2)).Work.Has((goal.Left + goal.Right) / 2, (goal.Top + goal.Bottom) / 2)) return;
                if (Win.IsZoomed(h) || Win.IsIconic(h)) { Win.ShowWindow(h, 9); Thread.Sleep(40); if (Win.IsZoomed(h)) { Win.ShowWindow(h, 9); Thread.Sleep(40); } } // one put away while maximized comes back that way first
                Remember(h); if (max) { var u = Win.Monitor(Win.MonitorFromPoint(new() { X = (goal.Left + goal.Right) / 2, Y = (goal.Top + goal.Bottom) / 2 }, 2)).Work; Put(h, new(u.Left + u.Width / 8, u.Top + u.Height / 8, u.Right - u.Width / 8, u.Bottom - u.Height / 8)); Win.ShowWindow(h, 3); return; }
                Put(h, goal); Placed[h] = Win.Frame(h);
            }
            finally { try { done.Set(); } catch (ObjectDisposedException) { } }
        });
        done.Wait(3000);
    }
    static Box Raw(nint h) { Win.GetWindowRect(h, out var r); return r; }
    static void Remember(nint h)
    {
        if (Win.IsZoomed(h) || Win.IsIconic(h)) return;
        var f = Win.Frame(h);
        if (!Placed.TryGetValue(h, out var p) || !p.Near(f)) Before[h] = f; // going from one place to another keeps the original
    }
    internal static void Later(Action a) => Work.Add(a);
    /// <summary>The line beside a snapped window was dragged: it still counts as snapped, so "Put back" keeps working.</summary>
    internal static void Sized(nint h) { if (Placed.ContainsKey(h)) Placed[h] = Win.Frame(h); }
    internal static void Put(nint h, Box goal)
    {
        uint f = 0x14u | ((Win.GetWindowLong(h, -16) & 0x00040000) == 0 ? 1u : 0); // no z-order change, no activation; a fixed-size window is only moved
        for (int i = 0; i < 2; i++) // twice: on a display with another scale, Windows resizes the window after the first move
        {
            var raw = Raw(h); var seen = Win.Frame(h);
            if (!Win.SetWindowPos(h, 0, goal.Left - (seen.Left - raw.Left), goal.Top - (seen.Top - raw.Top), goal.Width + raw.Width - seen.Width, goal.Height + raw.Height - seen.Height, f))
            { Program.Log("Windows did not allow moving “" + Win.Class(h) + "”. Apps run as administrator can't be moved."); return; }
        }
    }
    internal static List<nint> Screens() => Monitors();
    static List<nint> Monitors() { var l = new List<nint>(); Win.EnumDisplayMonitors(0, 0, (m, _, _, _) => { l.Add(m); return true; }, 0); return l; }

    /// <summary>Windows you could switch to, front to back.</summary>
    public static List<nint> Open(bool small = false)
    {
        var l = new List<nint>();
        Win.EnumWindows((h, _) =>
        {
            if (Movable(h) && (small || !Win.IsIconic(h)) && Win.GetWindow(h, 4) == 0 && (Win.GetWindowLong(h, -20) & 0x80) == 0 && Win.Title(h) != "" && !(Win.DwmGetWindowAttribute(h, 14, out int hidden, 4) == 0 && hidden != 0) && Win.Pid(h) != Environment.ProcessId) l.Add(h);
            return true;
        }, 0);
        return l;
    }
    static void Pair()
    {
        var a = Win.GetForegroundWindow();
        if (!Movable(a)) return;
        var mon = Win.MonitorFromWindow(a, 2); var b = Open().FirstOrDefault(h => h != a && Win.MonitorFromWindow(h, 2) == mon && !Skips(h));
        Place(a, Spot.Left);
        if (b != 0) { Place(b, Spot.Right); Win.SetWindowPos(b, a, 0, 0, 0, 0, 0x13); } // right behind the first, so both show
    }

    public sealed record Choice(nint Window, string Title, string? Exe);
    static void Offer(nint first, Spot side)
    {
        var slot = Slot(first, side, Prefs.Now.Gap);
        var open = Open().Where(h => h != first).ToList();
        if (open.Count == 0 || Win.Frame(open[0]).Near(slot, 6)) return; // the other half is already taken
        open.RemoveAll(Skips); if (open.Count == 0) return;
        var list = open.Take(12).Select(h => new Choice(h, Win.Title(h), Win.PathOf(Win.Pid(h)))).ToList();
        double scale = Win.GetDpiForWindow(first) / 96.0;
        Dispatcher.UIThread.Post(() => OtherHalf.Show(list, slot, scale, c => Work.Add(() => { Place(c.Window, side); Win.SetForegroundWindow(c.Window); })));
    }
}

/// <summary>A window that floats above everything and never takes the keyboard.</summary>
class Floating : Window
{
    public Floating(bool clicks)
    {
        WindowDecorations = WindowDecorations.None; Topmost = true; ShowInTaskbar = false; ShowActivated = false; CanResize = false;
        Background = Brushes.Transparent; TransparencyLevelHint = [WindowTransparencyLevel.Transparent];
        WindowStartupLocation = WindowStartupLocation.Manual;
        Opened += (_, _) =>
        {
            if (!OperatingSystem.IsWindows() || TryGetPlatformHandle()?.Handle is not { } h) return;
            Win.SetWindowLong(h, -20, Win.GetWindowLong(h, -20) | 0x08000080 | (clicks ? 0 : 0x80020)); if (!clicks) Win.SetLayeredWindowAttributes(h, 0, 255, 2); // never active, not in Alt+Tab, clicks fall through
        };
    }
    /// <summary>Exact pixels, once open: on a display with another scale the size asked for beforehand can come out wrong.</summary>
    public void Pin(Box b) { if (OperatingSystem.IsWindows() && TryGetPlatformHandle()?.Handle is { } h) Win.SetWindowPos(h, -1, b.Left, b.Top, b.Width, b.Height, 0x10); }
    public void At(Box b, double scale) { Position = new PixelPoint(b.Left, b.Top); Width = b.Width / scale; Height = b.Height / scale; }
}

/// <summary>The see-through shape that shows where a window is about to land.</summary>
static class Ghost
{
    static Floating? _w; static Spot? _shown;
    public static void Show(Spot? s, nint target)
    {
        if (s == _shown) return;
        _shown = s;
        if (s is not { } spot) { Dispatcher.UIThread.Post(() => _w?.Hide()); return; }
        double scale = Win.GetDpiForWindow(target) / 96.0; Box b;
        if (spot.Part() != null) b = Mover.Slot(target, spot, spot == Spot.Full ? 0 : Prefs.Now.Gap);
        else { Win.GetCursorPos(out var p); b = new(p.X - (int)(70 * scale), p.Y + (int)(18 * scale), p.X + (int)(70 * scale), p.Y + (int)(58 * scale)); }
        Dispatcher.UIThread.Post(() =>
        {
            if (_shown != s) return;
            _w ??= new Floating(false); _w.Content = View(spot); _w.At(b, scale);
            if (!_w.IsVisible) _w.Show();
            _w.Pin(b);
        });
    }
    public static Control View(Spot s) => new Border
    {
        CornerRadius = new(8), BorderThickness = new(2), BorderBrush = Ui.B(Ui.Brand, .9), Background = Ui.B(Ui.Brand, .22),
        Child = s.Part() != null ? null : new Border { Background = Ui.B(Ui.Deep), CornerRadius = new(20), Margin = new(4), Child = Ui.T(s.Label(), 13, FontWeight.SemiBold, Brushes.White).Mid() },
    };
}

/// <summary>After one window takes half the screen, shows the other windows to pick from for the empty half.</summary>
static class OtherHalf
{
    static Floating? _w;
    public static void Show(List<Mover.Choice> list, Box slot, double scale, Action<Mover.Choice> pick)
    {
        _w?.Close();
        var w = _w = new Floating(true) { Content = View(list, c => { _w?.Close(); _w = null; if (c != null) pick(c); }) };
        w.At(slot, scale); w.Show(); w.Pin(slot);
        var began = Environment.TickCount64; var t = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(80) };
        t.Tick += (_, _) =>
        {
            if (_w != w) { t.Stop(); return; }
            Win.GetCursorPos(out var p);
            bool away = Win.LeftDown && !slot.Has(p.X, p.Y) || Win.GetAsyncKeyState(0x1B) < 0;
            if (away || Environment.TickCount64 - began > 9000) { t.Stop(); w.Close(); _w = null; }
        };
        t.Start();
    }
    public static Control View(List<Mover.Choice> list, Action<Mover.Choice?> done)
    {
        var grid = new WrapPanel { HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Center, MaxWidth = 560 };
        foreach (var c in list)
        {
            var b = Ui.Plain(Ui.Col(8, Ui.AppIcon(c.Exe, 40).Mid(), new TextBlock { Text = c.Title, FontSize = 12, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, MaxLines = 2, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = Brushes.White }), c.Title, () => done(c));
            b.Width = 160; b.Height = 104; b.Margin = new(6); b.Padding = new(10); b.Background = Ui.B(Colors.White, .07); b.CornerRadius = new(8);
            grid.Children.Add(b);
        }
        var body = Ui.Col(14, Ui.T("What goes on this side?", 16, FontWeight.SemiBold, Brushes.White).Mid(), grid).Mid();
        var back = new Border { CornerRadius = new(8), Background = Ui.B(Ui.Ink, .94), Child = body };
        back.PointerPressed += (_, e) => { if (e.Source == back) done(null); };
        return back;
    }
}
