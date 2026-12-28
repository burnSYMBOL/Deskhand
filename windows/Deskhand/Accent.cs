using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;

namespace Deskhand;

/// <summary>Every shade that follows the color the user picked. A very pale or very dark pick is moved just far enough to stay readable.</summary>
public sealed class Accent
{
    public static readonly (string Name, string Hex)[] Choices = [("Electric", "#0B5CFF"), ("Azure", "#0A6EBD"), ("Cobalt", "#2449C9"), ("Ocean", "#1F5FBF"), ("Steel", "#3D6389"), ("Midnight", "#1E3A6E")];
    public static string First => Choices[0].Hex;
    public static readonly Color DarkPage = Color.FromUInt32(0xFF15171C), DarkCard = Color.FromUInt32(0xFF1E2128);

    /// <summary>Light and Dark: icons and colored text on each kind of page. Fill: shapes with white text on them, like the text bar.</summary>
    public readonly Color Light, Dark, Fill, FillDark, SceneLight, SceneDark, DeskTop, DeskBottom, Window;
    public Accent(string hex)
    {
        var c = Read(hex) ?? Read(First)!.Value;
        Light = Fill = Until(c, Colors.Black, x => Contrast(x, Colors.White) >= 4.5);
        FillDark = Until(Fill, Colors.White, x => Contrast(x, DarkPage) >= 1.6);
        Dark = Until(c, Colors.White, x => Contrast(x, DarkCard) >= 6);
        SceneLight = Mix(c, Colors.White, .87); SceneDark = Mix(Mix(DarkPage, Colors.Black, .3), c, .05);
        DeskTop = Mix(c, Colors.Black, .45); DeskBottom = Mix(c, Colors.Black, .75); Window = Mix(c, Colors.White, .42);
    }
    static (string Hex, Accent Value)? _last;
    public static Accent Now { get { var h = Prefs.Now.Accent; if (_last is { } l && l.Hex == h) return l.Value; var a = new Accent(h); _last = (h, a); return a; } }

    /// <summary>"#0B5CFF" or "0B5CFF".</summary>
    public static Color? Read(string? s)
    {
        s = s?.Trim().TrimStart('#');
        return s?.Length == 6 && uint.TryParse(s, System.Globalization.NumberStyles.AllowHexSpecifier, null, out var v) ? Color.FromUInt32(0xFF000000 | v) : null;
    }
    public static string Text(Color c) => $"#{c.R:X2}{c.G:X2}{c.B:X2}";
    public static Color Mix(Color a, Color b, double t) { byte M(byte x, byte y) => (byte)Math.Round(x + (y - x) * t); return Color.FromRgb(M(a.R, b.R), M(a.G, b.G), M(a.B, b.B)); }
    static double Bright(Color c) { double L(byte v) { double x = v / 255.0; return x <= .04045 ? x / 12.92 : Math.Pow((x + .055) / 1.055, 2.4); } return .2126 * L(c.R) + .7152 * L(c.G) + .0722 * L(c.B); }
    /// <summary>1 is no difference, 21 is black on white. Small text needs 4.5.</summary>
    public static double Contrast(Color a, Color b) { double x = Bright(a), y = Bright(b); return (Math.Max(x, y) + .05) / (Math.Min(x, y) + .05); }
    static Color Until(Color c, Color end, Func<Color, bool> good) { for (int i = 0; i <= 50; i++) if (Mix(c, end, i / 50.0) is var x && good(x)) return x; return end; }
}

/// <summary>A square to pick how strong and how bright, and a strip below it for the color itself.</summary>
sealed class ColorField : Control
{
    const double Strip = 18, Gap = 14; double _h, _s, _v; bool _strip;
    public event Action<Color>? Picked;
    public ColorField(Color c) { Height = 230; Cursor = new(StandardCursorType.Cross); AutomationProperties.SetName(this, "Color"); Show(c); }
    public void Show(Color c) { var h = c.ToHsv(); if (h.S > 0) _h = h.H; (_s, _v) = (h.S, h.V); InvalidateVisual(); }
    double Tall => Bounds.Height - Strip - Gap;
    void Take(Point p)
    {
        if (_strip) _h = Math.Clamp(p.X / Bounds.Width, 0, .9999) * 360; else (_s, _v) = (Math.Clamp(p.X / Bounds.Width, 0, 1), 1 - Math.Clamp(p.Y / Tall, 0, 1));
        InvalidateVisual(); Picked?.Invoke(new HsvColor(1, _h, _s, _v).ToRgb());
    }
    protected override void OnPointerPressed(PointerPressedEventArgs e) { var p = e.GetPosition(this); _strip = p.Y > Tall + Gap / 2; e.Pointer.Capture(this); Take(p); }
    protected override void OnPointerMoved(PointerEventArgs e) { if (e.Pointer.Captured == this) Take(e.GetPosition(this)); }
    protected override void OnPointerReleased(PointerReleasedEventArgs e) => e.Pointer.Capture(null);
    static LinearGradientBrush Fade(bool down, params Color[] c)
    {
        var b = new LinearGradientBrush { StartPoint = RelativePoint.TopLeft, EndPoint = down ? new(0, 1, RelativeUnit.Relative) : new(1, 0, RelativeUnit.Relative) };
        for (int i = 0; i < c.Length; i++) b.GradientStops.Add(new(c[i], i / (c.Length - 1.0)));
        return b;
    }
    public override void Render(DrawingContext c)
    {
        var box = new Rect(0, 0, Bounds.Width, Tall); var strip = new Rect(0, Tall + Gap, Bounds.Width, Strip);
        using (c.PushClip(new RoundedRect(box, 8)))
        {
            c.FillRectangle(new SolidColorBrush(new HsvColor(1, _h, 1, 1).ToRgb()), box);
            c.FillRectangle(Fade(false, Colors.White, Color.FromArgb(0, 255, 255, 255)), box); c.FillRectangle(Fade(true, Color.FromArgb(0, 0, 0, 0), Colors.Black), box);
        }
        c.DrawRectangle(Fade(false, [.. Enumerable.Range(0, 7).Select(i => new HsvColor(1, i % 6 * 60, 1, 1).ToRgb())]), null, new RoundedRect(strip, Strip / 2));
        void Dot(double x, double y, Color f) { c.DrawEllipse(new SolidColorBrush(f), new Pen(Brushes.White, 3), new(x, y), 8, 8); c.DrawEllipse(null, new Pen(new SolidColorBrush(Colors.Black, .35), 1), new(x, y), 10, 10); }
        Dot(Math.Clamp(_s * box.Width, 10, box.Width - 10), Math.Clamp((1 - _v) * box.Height, 10, box.Height - 10), new HsvColor(1, _h, _s, _v).ToRgb());
        Dot(Math.Clamp(_h / 360 * strip.Width, 10, strip.Width - 10), strip.Center.Y, new HsvColor(1, _h, 1, 1).ToRgb());
    }
}
