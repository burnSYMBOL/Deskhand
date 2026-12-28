using System.Diagnostics;
using Avalonia;
using Avalonia.Animation;
using Avalonia.Animation.Easings;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>A small screen that shows where windows go.</summary>
sealed class DeskScene : Control
{
    static readonly Spot[] Tour = [Spot.Left, Spot.Full, Spot.TopRight, Spot.RightTwoThirds];
    int _i; Spot? _hold; Rect _from, _to, _now; Stopwatch _t = Stopwatch.StartNew(); readonly DispatcherTimer _step, _frame; readonly bool _cycle;
    Spot Now => _hold ?? (_cycle ? Tour[_i % Tour.Length] : Spot.Left);
    public Spot? Hold { set { if (_hold == value) return; _hold = value; Go(); } }
    public DeskScene(bool cycle)
    {
        _cycle = cycle; _frame = new() { Interval = TimeSpan.FromMilliseconds(16) }; _step = new() { Interval = TimeSpan.FromSeconds(1.8) };
        _frame.Tick += (_, _) => { InvalidateVisual(); if (_t.ElapsedMilliseconds > 320) _frame.Stop(); };
        _step.Tick += (_, _) => { if (_hold == null) { _i++; Go(); } };
        AttachedToVisualTree += (_, _) => { if (cycle && !Program.Headless) _step.Start(); }; DetachedFromVisualTree += (_, _) => { _step.Stop(); _frame.Stop(); };
    }
    static Rect Unit(Spot s) { var p = s.Part() ?? (.22, .16, .56, .62); return new(p.Item1, p.Item2, p.Item3, p.Item4); }
    void Go() { _from = _now; _to = Unit(Now); _t.Restart(); _frame.Start(); }
    public override void Render(DrawingContext c)
    {
        double w = Math.Min(Bounds.Width, Bounds.Height * 1.58), h = w / 1.58, ox = (Bounds.Width - w) / 2, oy = (Bounds.Height - h) / 2, bar = h * .075;
        if (_to == default) _from = _to = Unit(Now);
        double k = Math.Min(1, _t.ElapsedMilliseconds / 300.0); k = 1 - Math.Pow(1 - k, 3);
        double L(double a, double b) => a + (b - a) * k;
        _now = new(L(_from.X, _to.X), L(_from.Y, _to.Y), L(_from.Width, _to.Width), L(_from.Height, _to.Height));
        var screen = new Rect(ox, oy, w, h);
        using (c.PushClip(new RoundedRect(screen, w * .02)))
        {
            c.FillRectangle(new LinearGradientBrush { StartPoint = RelativePoint.TopLeft, EndPoint = RelativePoint.BottomRight, GradientStops = { new(Accent.Now.DeskTop, 0), new(Accent.Now.DeskBottom, 1) } }, screen);
            Rect Place(Rect u, double gap) => new Rect(ox + u.X * w, oy + u.Y * (h - bar), u.Width * w, u.Height * (h - bar)).Deflate(gap);
            Spot? mate = Now switch { Spot.Left => Spot.Right, Spot.Right => Spot.Left, Spot.RightTwoThirds => Spot.LeftThird, Spot.LeftTwoThirds => Spot.RightThird, _ => null };
            double g = Math.Max(2, w * .009);
            if (mate is { } m) Mini(c, Place(Unit(m), g), Color.Parse("#F4C27A"), k);
            Mini(c, Place(_now, Now == Spot.Full ? g * (1 - k) : g), Accent.Now.Window, 1);
            c.FillRectangle(new SolidColorBrush(Colors.Black, .45), new(ox, oy + h - bar, w, bar));
            double s = bar * .5; for (int i = 0; i < 6; i++) c.DrawRectangle(new SolidColorBrush(i == 0 ? Accent.Now.Window : Colors.White, .45 + .08 * (i % 3)), null, new Rect(ox + w / 2 + (i - 3) * s * 1.6, oy + h - bar + (bar - s) / 2, s, s), s * .2, s * .2);
        }
    }
    public static void Mini(DrawingContext c, Rect r, Color tint, double a)
    {
        double u = Math.Min(r.Width, r.Height * 1.4) / 100;
        using var _ = c.PushOpacity(a); using var __ = c.PushClip(new RoundedRect(r, 3.5 * u));
        c.FillRectangle(new SolidColorBrush(Color.Parse("#F8F9FB")), r);
        c.FillRectangle(new SolidColorBrush(tint, .45), new(r.X, r.Y, r.Width, 12 * u));
        var pen = new Pen(new SolidColorBrush(Color.Parse("#343A46")), 1.1 * u); double y = r.Y + 6 * u, x = r.Right - 8 * u, q = 2.2 * u;
        c.DrawLine(pen, new(x - q, y - q), new(x + q, y + q)); c.DrawLine(pen, new(x + q, y - q), new(x - q, y + q));
        c.DrawRectangle(null, pen, new Rect(x - 12 * u - q, y - q, 2 * q, 2 * q)); c.DrawLine(pen, new(x - 24 * u - q, y), new(x - 24 * u + q, y));
        c.DrawRectangle(new SolidColorBrush(tint), null, new Rect(r.X + 8 * u, r.Y + 20 * u, r.Width * .5, 6 * u), 3 * u, 3 * u);
        for (int i = 0; i < 3; i++) c.DrawRectangle(new SolidColorBrush(Colors.Black, .13), null, new Rect(r.X + 8 * u, r.Y + (32 + i * 10) * u, r.Width * new[] { .78, .64, .72 }[i], 4 * u), 2 * u, 2 * u);
    }
}

/// <summary>A tiny picture of a place on the screen.</summary>
sealed class SpotIcon(Spot s) : Control
{
    protected override Size MeasureOverride(Size a) => new(24, 17);
    public override void Render(DrawingContext c)
    {
        c.DrawRectangle(null, new Pen(Ui.B(Ui.Soft)), new Rect(.5, .5, 23, 16), 2.5, 2.5);
        if (s.Part() is { } p) c.DrawRectangle(Ui.B(Ui.Brand), null, new Rect(2 + 20 * p.X, 2 + 13 * p.Y, 20 * p.W, 13 * p.H), 1.5, 1.5);
        else { var pen = new Pen(Ui.B(Ui.Brand), 1.8, lineCap: PenLineCap.Round); if (s == Spot.Pair) c.DrawLine(pen, new(12, 4), new(12, 13)); else if (s == Spot.Minimize) c.DrawLine(pen, new(8, 11.5), new(16, 11.5)); else if (s == Spot.Center) c.DrawEllipse(Ui.B(Ui.Brand), null, new Point(12, 8.5), 2.5, 2.5); else { bool r = s == Spot.NextScreen; double d = r ? 1 : -1; c.DrawLine(pen, new(12 - 4 * d, 8.5), new(12 + 4 * d, 8.5)); c.DrawLine(pen, new(12 + 4 * d, 8.5), new(12 + d, 5.5)); c.DrawLine(pen, new(12 + 4 * d, 8.5), new(12 + d, 11.5)); } }
    }
}

/// <summary>The internet in the middle, apps around it. Dots move while an app is connected; a blocked app's line is cut.</summary>
sealed class NetMap : Panel
{
    readonly Action<AppRef> _flip; List<(AppRef App, bool Off, int Links)> _apps = []; string? _over; readonly DispatcherTimer _t; readonly Stopwatch _clock = Stopwatch.StartNew(); readonly Lines _lines; readonly TextBlock _none;
    public NetMap(Action<AppRef> flip)
    {
        _flip = flip; _lines = new(this); MinHeight = 300; ClipToBounds = true;
        _none = Ui.T("Apps appear here as soon as they use the internet.", 12.5, c: Ui.B(Ui.Soft));
        _t = new() { Interval = TimeSpan.FromMilliseconds(33) }; _t.Tick += (_, _) => _lines.InvalidateVisual();
        AttachedToVisualTree += (_, _) => { if (!Program.Headless) _t.Start(); }; DetachedFromVisualTree += (_, _) => _t.Stop();
        Build();
    }
    public void Set(List<(AppRef, bool, int)> a)
    {
        bool same = a.Count == _apps.Count && a.Zip(_apps).All(z => z.First.Item1.Id == z.Second.App.Id && z.First.Item2 == z.Second.Off && z.First.Item3 == z.Second.Links);
        _apps = a; if (!same) Build();
    }
    void Build()
    {
        Children.Clear(); Children.Add(_lines);
        var hub = new Border { Width = 78, Height = 78, CornerRadius = new(39), Background = Ui.B(Ui.Deep), Child = Ui.Icon("globe", 36, Brushes.White, 1.3).Mid() }; Children.Add(hub);
        foreach (var (a, off, links) in _apps)
        {
            var icon = new Panel { Width = 50, Height = 44, Children = { Dim(Ui.AppIcon(a.Path, 40).Mid(), off) } };
            var badge = new Border { Width = 20, Height = 20, CornerRadius = new(10), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, IsVisible = off, Background = Ui.B(Color.Parse("#C93B28")), Child = Ui.Icon("wifi-off", 11, Brushes.White, 2.6).Mid() }; icon.Children.Add(badge);
            var name = Ui.T(a.Name, 11, FontWeight.Medium, off ? Ui.B(Ui.Stop) : null); name.TextTrimming = TextTrimming.CharacterEllipsis; name.HorizontalAlignment = HorizontalAlignment.Center;
            var under = Ui.T(links == 1 ? "1 connection" : $"{links} connections", 10, c: Ui.B(Ui.Soft)); under.HorizontalAlignment = HorizontalAlignment.Center; under.IsVisible = !off && links > 0;
            var b = Ui.Plain(Ui.Col(2, icon, name, under), off ? $"{a.Name}, blocked. Let back on" : $"{a.Name}. Cut off", () => _flip(a)); b.Width = 92; b.VerticalContentAlignment = VerticalAlignment.Top;
            b.PointerEntered += (_, _) => { _over = a.Id; name.Text = off ? "Let back on" : "Cut off"; badge.IsVisible = true; under.IsVisible = false; if (off) { badge.Background = Ui.B(Ui.Deep); badge.Child = Ui.Icon("wifi", 11, Brushes.White, 2.6).Mid(); } };
            b.PointerExited += (_, _) => { _over = null; name.Text = a.Name; badge.IsVisible = off; under.IsVisible = !off && links > 0; if (off) { badge.Background = Ui.B(Color.Parse("#C93B28")); badge.Child = Ui.Icon("wifi-off", 11, Brushes.White, 2.6).Mid(); } };
            Children.Add(b);
        }
        if (_apps.Count == 0) Children.Add(_none);
        InvalidateMeasure();
    }
    static Control Dim(Control c, bool off) { if (off) c.Opacity = .4; return c; }

    /// <summary>Spots on one oval, or two when there are many apps.</summary>
    public static Point[] Places(int n, Size s)
    {
        double cx = s.Width / 2, cy = s.Height / 2 - 4, rx = s.Width / 2 - 50, ry = s.Height / 2 - 58;
        return Enumerable.Range(0, n).Select(i => { double a = i / (double)Math.Max(1, n) * 2 * Math.PI - Math.PI / 2, k = n > 11 && i % 2 == 1 ? .64 : 1; return new Point(cx + rx * k * Math.Cos(a), cy + ry * k * Math.Sin(a)); }).ToArray();
    }
    protected override Size MeasureOverride(Size a) { foreach (var c in Children) c.Measure(a); return new(double.IsInfinity(a.Width) ? 400 : a.Width, double.IsInfinity(a.Height) ? 300 : a.Height); }
    protected override Size ArrangeOverride(Size s)
    {
        var p = Places(_apps.Count, s); _lines.Arrange(new(s)); Children[1].Arrange(new(s.Width / 2 - 39, s.Height / 2 - 43, 78, 78));
        for (int i = 0; i < _apps.Count; i++) Children[i + 2].Arrange(new(p[i].X - 46, p[i].Y - 22, 92, 80));
        if (_apps.Count == 0) Children[2].Arrange(new(s.Width / 2 - _none.DesiredSize.Width / 2, s.Height / 2 + 60, _none.DesiredSize.Width, 20));
        return s;
    }

    sealed class Lines(NetMap m) : Control
    {
        public override void Render(DrawingContext c)
        {
            var mid = new Point(Bounds.Width / 2, Bounds.Height / 2 - 4); double now = Program.Headless ? 1.37 : m._clock.Elapsed.TotalSeconds; var p = Places(m._apps.Count, Bounds.Size);
            foreach (var r in new[] { 62.0, 104, 150, 200 }) c.DrawEllipse(null, new Pen(Ui.B(Ui.Brand, .12)), mid, r * 1.18, r);
            for (int i = 0; i < m._apps.Count; i++)
            {
                var (a, off, links) = m._apps[i]; double dx = mid.X - p[i].X, dy = mid.Y - p[i].Y, d = Math.Sqrt(dx * dx + dy * dy);
                // Start where the line leaves the icon, or the name under it when the line goes down.
                double ux = Math.Abs(dx) / d, uy = dy / d, s0 = uy > .05 ? Math.Max(30, Math.Min(50 / Math.Max(ux, .01), 60 / uy)) : 30, len = d - 46 - s0;
                if (len < 10) continue;
                Point At(double s) => new(p[i].X + dx * s / d, p[i].Y + dy * s / d);
                if (off)
                {
                    var cut = At(s0 + len * .42); c.DrawLine(new Pen(Ui.B(Ui.Stop, .85), 2, new DashStyle([1, 3], 0), PenLineCap.Round), At(s0), cut);
                    double nx = -dy / d * 11, ny = dx / d * 11; c.DrawLine(new Pen(Ui.B(Ui.Stop), 4, lineCap: PenLineCap.Round), new(cut.X - nx, cut.Y - ny), new(cut.X + nx, cut.Y + ny));
                    continue;
                }
                double k = Math.Min(1, Math.Log2(1 + links) / 5); c.DrawLine(new Pen(Ui.B(Ui.Brand, .22 + .4 * k + (m._over == a.Id ? .3 : 0)), 1.2 + 2 * k), At(s0), At(d - 46));
                int n = links == 0 ? 0 : 1 + (int)(k * 4); double seed = a.Id.Sum(x => x) % 97 / 97.0, speed = .2 + .3 * k;
                for (int j = 0; j < n; j++)
                {
                    double f = (now * speed + j / (double)n + seed) % 1; c.DrawEllipse(Ui.B(Ui.Brand), null, At(s0 + len * (1 - f)), 2.6 + k, 2.6 + k);
                    if (j % 2 == 0) { f = (now * speed * .8 + j / (double)n + seed + .4) % 1; c.DrawEllipse(Ui.B(Ui.Warn), null, At(s0 + len * f), 2.4 + k * .8, 2.4 + k * .8); }
                }
            }
        }
    }
}

/// <summary>The last minute of everything coming in and going out.</summary>
sealed class SpeedChart : Control
{
    public override void Render(DrawingContext c)
    {
        (double Down, double Up)[] h; lock (Traffic.History) h = [.. Traffic.History];
        double top = Math.Max(50_000, h.Max(x => Math.Max(x.Down, x.Up))), w = Bounds.Width, t = Bounds.Height;
        void Draw(Func<(double Down, double Up), double> v, Color col, bool fill)
        {
            Point P(int i) => new(w * i / (h.Length - 1), t - 1 - (t - 8) * v(h[i]) / top);
            if (fill) { var g = new StreamGeometry(); using (var x = g.Open()) { x.BeginFigure(new(0, t), true); for (int i = 0; i < h.Length; i++) x.LineTo(P(i)); x.LineTo(new(w, t)); x.EndFigure(true); } c.DrawGeometry(Ui.B(col, .16), null, g); }
            var l = new StreamGeometry(); using (var x = l.Open()) { x.BeginFigure(P(0), false); for (int i = 1; i < h.Length; i++) x.LineTo(P(i)); x.EndFigure(false); } c.DrawGeometry(null, new Pen(Ui.B(col), 1.5), l);
        }
        Draw(x => x.Down, Ui.Brand, true); Draw(x => x.Up, Ui.Warn, false);
    }
}
