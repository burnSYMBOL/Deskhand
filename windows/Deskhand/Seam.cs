using System.Runtime.InteropServices;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>The line between windows that sit side by side, or one above the other. Everything on the line moves together. Knows nothing about Windows, so it can be tested anywhere.</summary>
public sealed record Seam(bool Upright, List<Seam.Win> First, List<Seam.Win> Second, Box Strip)
{
    /// <param name="Covers">Hides what is behind it but can't be sized itself, like the taskbar.</param>
    public readonly record struct Win(nint Id, Box Frame, bool Covers = false);

    /// <summary><paramref name="list"/> comes front to back.</summary>
    public static Seam? Find(int x, int y, List<Win> list, double gap, double scale = 1) => Look(x, y, list, gap, scale, true) ?? Look(y, x, list, gap, scale, false);
    /// <summary>Whether there is any line at all that a cursor could find.</summary>
    public static bool Any(List<Win> list, double gap, double k = 1)
    {
        int wide = (int)Math.Ceiling(gap + 6 * k), slack = (int)(4 * k), corner = (int)(15 * k);
        for (int i = 0; i < list.Count; i++) for (int j = 0; j < list.Count; j++)
        {
            if (i == j || list[i].Covers || list[j].Covers) continue;
            foreach (bool upright in new[] { true, false })
            {
                Box l = upright ? list[i].Frame : Turn(list[i].Frame), r = upright ? list[j].Frame : Turn(list[j].Frame); int space = r.Left - l.Right;
                if (space < -2 || space > wide || Math.Abs(l.Top - r.Top) > slack && Math.Abs(l.Bottom - r.Bottom) > slack) continue;
                int x = (l.Right + r.Left) / 2, low = Math.Max(l.Top, r.Top) + corner, high = Math.Min(l.Bottom, r.Bottom) - corner;
                for (int y = low; y < high + 24; y += 24) if (high > low && Look(x, Math.Min(y, high), list, gap, k, upright) != null) return true; // part of the line may lie under another window
            }
        }
        return false;
    }
    static Box Turn(Box b) => new(b.Top, b.Left, b.Bottom, b.Right);

    static Seam? Look(int x, int y, List<Win> list, double gap, double k, bool upright)
    {
        // For a line that runs sideways, x and y are swapped and the same thing is looked for.
        var f = list.Select(w => upright ? w.Frame : Turn(w.Frame)).ToList();
        int slack = (int)(4 * k), wide = (int)Math.Ceiling(gap + 6 * k), inside = (int)(8 * k), corner = (int)(14 * k);
        bool Shows(int i, int px, int py) { for (int j = 0; j < i; j++) if (f[j].Has(px, py)) return false; return true; }
        bool Along(Box r) => y > r.Top + corner && y < r.Bottom - corner; // the corners stay with the window
        int a = -1, b = -1;
        for (int i = 0; i < f.Count && a < 0; i++) if (!list[i].Covers && Along(f[i]) && x >= f[i].Right - slack && x <= f[i].Right + wide + slack && Shows(i, f[i].Right - inside, y)) a = i;
        for (int i = 0; i < f.Count && b < 0; i++) if (i != a && !list[i].Covers && Along(f[i]) && x <= f[i].Left + slack && x >= f[i].Left - wide - slack && Shows(i, f[i].Left + inside, y)) b = i;
        if (a < 0 || b < 0) return null;
        Box l = f[a], r = f[b]; int space = r.Left - l.Right;
        if (space < -2 || space > wide || Math.Abs(l.Top - r.Top) > slack && Math.Abs(l.Bottom - r.Bottom) > slack) return null;
        for (int j = 0; j < Math.Max(a, b); j++) if (j != a && j != b && f[j].Has(x, y)) return null; // something lying over the line has the click
        int top = Math.Min(l.Top, r.Top) - slack, bottom = Math.Max(l.Bottom, r.Bottom) + slack;
        bool Fits(int i) => !list[i].Covers && f[i].Top >= top && f[i].Bottom <= bottom;
        var left = Enumerable.Range(0, f.Count).Where(i => i == a || Fits(i) && Math.Abs(f[i].Right - l.Right) <= 3 && Shows(i, f[i].Right - inside, (f[i].Top + f[i].Bottom) / 2)).Select(i => list[i]).ToList();
        var right = Enumerable.Range(0, f.Count).Where(i => i == b || Fits(i) && Math.Abs(f[i].Left - r.Left) <= 3 && Shows(i, f[i].Left + inside, (f[i].Top + f[i].Bottom) / 2)).Select(i => list[i]).ToList();
        var s = new Box(l.Right, Math.Max(l.Top, r.Top), Math.Max(l.Right, r.Left), Math.Min(l.Bottom, r.Bottom));
        return new(upright, left, right, upright ? s : Turn(s));
    }
    /// <summary>Keeps the move from making any window smaller than it can be.</summary>
    public static int Limit(int d, IEnumerable<(int Size, int Least)> first, IEnumerable<(int Size, int Least)> second) =>
        Math.Min(Math.Max(d, first.Select(p => Math.Min(0, p.Least - p.Size)).DefaultIfEmpty(0).Max()), second.Select(p => Math.Max(0, p.Size - p.Least)).DefaultIfEmpty(0).Min());
    /// <summary>Where a window goes when the line moves by d.</summary>
    public Box Moved(Box r, bool first, int d) => (Upright, first) switch
    {
        (true, true) => r with { Right = r.Right + d }, (true, false) => r with { Left = r.Left + d }, (false, true) => r with { Bottom = r.Bottom + d }, _ => r with { Top = r.Top + d },
    };
}

/// <summary>Drags the line between windows. Mouse events come in on the input thread; windows are moved on the window thread.</summary>
static class SeamDrag
{
    sealed class Part { public nint Id; public Box From, Now; public bool First; public int Least; }
    static readonly Lock Gate = new();
    static Seam? _seam; static int _start, _goal, _done; static bool _busy, _ended, _hover; static long _looked, _taken = -9999, _change; static List<Seam.Win> _known = []; static List<Part> _parts = [];

    static List<Seam.Win> Windows()
    {
        var l = new List<Seam.Win>(); var left = new Dictionary<uint, bool>(); // asked once for each app
        bool Skips(nint h) { if (Prefs.Now.SnapSkips.Count == 0) return false; var pid = Win.Pid(h); return left.TryGetValue(pid, out var s) ? s : left[pid] = Mover.Skips(h); }
        Win.EnumWindows((h, _) =>
        {
            if (!Win.IsWindowVisible(h) || Win.IsIconic(h) || Win.DwmGetWindowAttribute(h, 14, out int hidden, 4) == 0 && hidden != 0) return true;
            long ex = Win.GetWindowLong(h, -20), style = Win.GetWindowLong(h, -16);
            if ((ex & 0x20) != 0) return true; // clicks fall through it
            var f = Win.Frame(h);
            if (f.Width < 2 || f.Height < 2) return true;
            bool sizes = Mover.Movable(h) && (style & 0x00040000) != 0 && !Win.IsZoomed(h) && !Skips(h);
            // Some programs keep an invisible window as big as the screen above everything: look through those.
            if (!sizes && !Mover.Movable(h)) { var m = Win.Monitor(Win.MonitorFromWindow(h, 2)).Monitor; if (f.Width >= m.Width * .95 && f.Height >= m.Height * .9) return true; }
            l.Add(new(h, f, !sizes));
            return true;
        }, 0);
        return l;
    }
    /// <summary>Something happened that may have moved a window: a click, another app in front, a window put away.</summary>
    /// <remarks>Once things have settled it looks whether any windows are side by side. Only then does the cursor matter.</remarks>
    public static void Changed() { Volatile.Write(ref _change, Environment.TickCount64); _again = 1; Settle.Change(700, Timeout.Infinite); }
    static readonly Timer Settle = new(_ => Check()); static volatile bool _any; static volatile int _again;
    /// <summary>Whether movements of the mouse are looked at now.</summary>
    internal static bool Following => _any;
    static void Check()
    {
        if (!OperatingSystem.IsWindows()) return;
        try
        {
            bool any = false;
            if (On)
            {
                double k = 1; foreach (var m in Mover.Screens()) { Win.GetDpiForMonitor(m, 0, out var d, out _); k = Math.Max(k, d / 96.0); }
                any = Seam.Any(Windows(), Prefs.Now.Gap * k, k);
            }
            _any = any; bool hide; lock (Gate) { hide = !any && _hover && _seam == null; if (hide) _hover = false; }
            if (hide) SeamLine.Hide();
            if (_again-- > 0) Settle.Change(1600, Timeout.Infinite); // some windows take their time
        }
        catch (Exception e) { Program.Log("Side by side: " + e.Message); }
    }
    /// <summary>Whether to ask Windows for every window again, which is slow. Windows also change by themselves, so what is remembered never gets old.</summary>
    internal static bool Stale(long now, long taken, long change) => taken < change + 600 || now - taken > 4000;
    static Seam? Near(Win.Point p)
    {
        long now = Environment.TickCount64;
        if (Stale(now, _taken, Volatile.Read(ref _change))) (_known, _taken) = (Windows(), now);
        var s = At(p, _known);
        if (s != null && now - _taken > 400) { (_known, _taken) = (Windows(), now); s = At(p, _known); } // be sure before showing it
        return s;
    }
    static Seam? At(Win.Point p, List<Seam.Win>? known = null)
    {
        Win.GetDpiForMonitor(Win.MonitorFromPoint(p, 2), 0, out var dpi, out _); double k = Math.Max(96, dpi) / 96.0;
        return Seam.Find(p.X, p.Y, known ?? Windows(), Prefs.Now.Gap * k, k);
    }
    static int _asking;
    static bool On => Prefs.Now is { SnapOn: true, SeamOn: true };

    /// <summary>True keeps the click from the app. Hold a key (Alt, unless changed) to size just the one window.</summary>
    public static bool Down(Win.Point p)
    {
        if (!On || Win.GetAsyncKeyState(Prefs.Now.SeamKey switch { HeldKey.Ctrl => 0x11, HeldKey.Shift => 0x10, _ => 0x12 }) < 0) return false;
        if (At(p) is not { } s) return false;
        lock (Gate)
        {
            if (_seam != null) return true; // the last drag is still being finished
            (_seam, _start, _goal, _done, _ended, _busy) = (s, s.Upright ? p.X : p.Y, 0, 0, false, true);
        }
        Mover.Later(() => { Begin(s); Work(); }); SeamLine.Show(s, 0);
        return true;
    }
    /// <summary>The cursor moved. Never kept from the apps, or the cursor would stand still.</summary>
    public static void Move(Win.Point p)
    {
        // Windows hands every movement to anyone who listens for clicks, so all that can be done is to be finished with it at once.
        if (!_any && Volatile.Read(ref _seam) == null) return;
        lock (Gate)
            if (_seam is { } s)
            {
                if (_ended) return;
                _goal = (s.Upright ? p.X : p.Y) - _start;
                if (!_busy) { _busy = true; Mover.Later(Work); }
                return;
            }
        long t = Environment.TickCount64;
        if (t - _looked < (_hover ? 50 : 150) || !On || Win.GetAsyncKeyState(1) < 0) return;
        _looked = t;
        if (Interlocked.Exchange(ref _asking, 1) != 0) return; // one look at a time
        Task.Run(() => { Seam? s; try { s = Near(p); } finally { Volatile.Write(ref _asking, 0); } lock (Gate) { _hover = s != null; if (_seam != null) return; } if (s != null) SeamLine.Show(s, 0); else SeamLine.Hide(); });
    }
    public static bool Up()
    {
        lock (Gate)
        {
            if (_seam == null || _ended) return false;
            _ended = true; if (!_busy) { _busy = true; Mover.Later(Work); }
            return true;
        }
    }

    static void Begin(Seam s) => _parts = [.. s.First.Select(w => (w, true)).Concat(s.Second.Select(w => (w, false))).Select(x => new Part { Id = x.w.Id, From = x.w.Frame, Now = x.w.Frame, First = x.Item2, Least = Math.Min(120, s.Upright ? x.w.Frame.Width : x.w.Frame.Height) })];
    static void Work()
    {
        while (true)
        {
            Seam s; int want; bool over;
            lock (Gate) { if (_seam == null) { _busy = false; return; } (s, want, over) = (_seam, _goal, _ended); }
            try { Apply(s, want); } catch (Exception e) { Program.Log("Sizing neighbors: " + e.Message); }
            lock (Gate)
            {
                if (_goal != want || _ended != over) continue;
                _busy = false; if (!over) return;
                _seam = null; _hover = false;
            }
            foreach (var p in _parts) Mover.Sized(p.Id);
            _parts = []; SeamLine.Hide(); return;
        }
    }
    static int Bound(Seam s, int d) { IEnumerable<(int, int)> Of(bool first) => _parts.Where(p => p.First == first).Select(p => (s.Upright ? p.From.Width : p.From.Height, p.Least)); return Seam.Limit(d, Of(true), Of(false)); }
    static void Apply(Seam s, int want)
    {
        int d = Bound(s, want);
        if (d == _done) return;
        // The side that gets smaller goes first, so nothing overlaps. If a window refuses to get that small, the line stops there.
        bool firstShrinks = d < _done;
        foreach (var p in _parts.Where(p => p.First == firstShrinks))
        {
            Size(s, p, d); var got = Win.Frame(p.Id); var asked = s.Moved(p.From, p.First, d); int size = s.Upright ? got.Width : got.Height;
            if (size > (s.Upright ? asked.Width : asked.Height) + 2) { p.Least = size; d = Bound(s, d); }
        }
        foreach (var p in _parts) Size(s, p, d);
        _done = d; SeamLine.Show(s, d);
    }
    static void Size(Seam s, Part p, int d) { var to = s.Moved(p.From, p.First, d); if (to == p.Now) return; Mover.Put(p.Id, to); p.Now = to; }
}

/// <summary>The grip that shows the line can be dragged.</summary>
static class SeamLine
{
    static Floating? _w; static int _turn;
    public static void Show(Seam s, int d)
    {
        int turn = ++_turn; var h = s.First[0].Id; double k = Win.GetDpiForWindow(h) / 96.0; var t = s.Strip;
        int x = (t.Left + t.Right) / 2 + (s.Upright ? d : 0), y = (t.Top + t.Bottom) / 2 + (s.Upright ? 0 : d), half = (int)Math.Min(36 * k, (s.Upright ? t.Height : t.Width) * .25), thin = (int)(4 * k);
        var b = s.Upright ? new Box(x - thin, y - half, x + thin, y + half) : new Box(x - half, y - thin, x + half, y + thin);
        Dispatcher.UIThread.Post(() => { if (turn != _turn) return; _w ??= new Floating(false) { MinWidth = 1, MinHeight = 1, Content = View() }; _w.At(b, k); if (!_w.IsVisible) _w.Show(); _w.Pin(b); });
    }
    public static void Hide() { ++_turn; Dispatcher.UIThread.Post(() => _w?.Hide()); }
    public static Control View() => new Border { CornerRadius = new(4), Background = Ui.B(Ui.Brand), BorderBrush = Ui.B(Colors.White, .9), BorderThickness = new(1.5) };
}

/// <summary>How far is left to scroll, and how much of it to do now. Starts at once and slows down gently.</summary>
public struct Glide
{
    double _owed;
    public double Left { get; private set; }
    public readonly bool Moving => Left != 0;
    public void Add(double d) { if (d * Left < 0) Left = _owed = 0; Left += d; } // turning back stops the old direction at once
    public int Step(double dt)
    {
        double part = Math.Abs(Left) < 1 ? Left : Left * (1 - Math.Exp(-dt / .085));
        Left -= part; _owed += part;
        if (Math.Abs(Left) < .01) Left = 0;
        double whole = Left == 0 ? Math.Round(_owed) : Math.Truncate(_owed); _owed = Left == 0 ? 0 : _owed - whole;
        return (int)whole;
    }
}

/// <summary>Turns the steps of a mouse wheel into one smooth movement.</summary>
static class Smooth
{
    public const uint Mark = 0x4448534D;
    static readonly Lock Gate = new(); static Glide _y, _x; static bool _running; static Win.Point _at;
    /// <summary>True when the step was taken over and must not reach the app.</summary>
    public static bool Scroll(int delta, bool sideways, bool injected, Win.Point p)
    {
        // Touchpads and wheels that already move smoothly send parts of a step; those are left alone.
        if (!Prefs.Now.MouseOn || !Prefs.Now.SmoothOn || injected || delta == 0 || delta % 120 != 0) return false;
        if (Win.GetAsyncKeyState(0x11) < 0 || Win.GetAsyncKeyState(0x10) < 0 || Win.GetAsyncKeyState(0x12) < 0) return false; // with a key held a step means zooming or going sideways
        lock (Gate) { if (sideways) _x.Add(delta); else _y.Add(delta); _at = p; if (_running) return true; _running = true; }
        new Thread(Run) { IsBackground = true, Name = "smooth", Priority = ThreadPriority.AboveNormal }.Start();
        return true;
    }
    public static void Stop() { lock (Gate) _x = _y = default; }
    static void Run()
    {
        Win.timeBeginPeriod(1);
        try
        {
            var clock = System.Diagnostics.Stopwatch.StartNew(); double last = -.008;
            while (true)
            {
                double t = clock.Elapsed.TotalSeconds, dt = Math.Min(.05, t - last); last = t; int dy, dx;
                Win.GetCursorPos(out var c);
                lock (Gate)
                {
                    // What is left belongs to the window it was meant for: stop when the cursor has gone somewhere else.
                    if (Math.Abs(c.X - _at.X) + Math.Abs(c.Y - _at.Y) > 90) _x = _y = default;
                    if (!_x.Moving && !_y.Moving) { _running = false; return; }
                    dy = _y.Step(dt); dx = _x.Step(dt);
                }
                if (dy != 0) Win.Wheel(dy, 0x0800); if (dx != 0) Win.Wheel(dx, 0x1000);
                Thread.Sleep(8);
            }
        }
        finally { Win.timeEndPeriod(1); }
    }
}

/// <summary>Windows' own pointer speed, 1 to 20, where 10 is normal. The same setting as in Windows Settings.</summary>
static class Pointer
{
    public static int Speed
    {
        get => OperatingSystem.IsWindows() && Win.SystemParametersInfoW(0x70, 0, out int v, 0) ? Math.Clamp(v, 1, 20) : 10;
        set { if (OperatingSystem.IsWindows() && !Win.SystemParametersInfoW(0x71, 0, (nint)Math.Clamp(value, 1, 20), 3)) Program.Log("Pointer speed was not changed: " + Marshal.GetLastWin32Error()); }
    }
}
