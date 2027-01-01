using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Presenters;
using Avalonia.Controls.Primitives;
using Avalonia.Controls.Shapes;
using Avalonia.Controls.Templates;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform;

namespace Deskhand;

/// <summary>Colors, icons and small building blocks. Colors follow Windows' light or dark setting; the window is rebuilt when it changes.</summary>
static class Ui
{
    public static bool Dark;
    static Color C(uint light, uint dark) => Color.FromUInt32(0xFF000000 | (Dark ? dark : light));
    public static Color Brand => Dark ? Accent.Now.Dark : Accent.Now.Light;
    public static Color Deep => Dark ? Accent.Now.FillDark : Accent.Now.Fill;
    public static Color Stop => C(0xC93B28, 0xFF6B57);
    public static Color Warn => C(0x935800, 0xF2B14A);
    public static Color Ink => Color.FromUInt32(0xFF171A21);
    public static Color Page => C(0xF4F5F7, 0x15171C);
    public static Color Side => C(0xEAECEF, 0x1A1D23);
    public static Color Card => C(0xFFFFFF, 0x1E2128);
    public static Color Line => C(0xDEE1E6, 0x2E323B);
    public static Color Scene => Dark ? Accent.Now.SceneDark : Accent.Now.SceneLight;
    public static Color Text => C(0x171A21, 0xECEEF2);
    public static Color Soft => C(0x565C69, 0x9CA3B0);

    public static IBrush B(Color c, double a = 1) => new SolidColorBrush(c, a).ToImmutable();

    public static TextBlock T(string s, double size = 13, FontWeight w = FontWeight.Normal, IBrush? c = null) => new() { Text = s, FontSize = size, FontWeight = w, Foreground = c ?? B(Text), VerticalAlignment = VerticalAlignment.Center };
    public static TextBlock Note(string s) { var t = T(s, 12, c: B(Soft)); t.TextWrapping = TextWrapping.Wrap; return t; }
    public static X Mid<X>(this X c) where X : Control { c.HorizontalAlignment = HorizontalAlignment.Center; c.VerticalAlignment = VerticalAlignment.Center; return c; }
    public static StackPanel Col(double gap, params Control[] c) { var p = new StackPanel { Spacing = gap }; p.Children.AddRange(c); return p; }
    public static StackPanel Row(double gap, params Control[] c) { var p = new StackPanel { Spacing = gap, Orientation = Orientation.Horizontal }; foreach (var x in c) { x.VerticalAlignment = VerticalAlignment.Center; p.Children.Add(x); } return p; }
    /// <summary>Something on the left that fills, something on the right that doesn't.</summary>
    public static Grid Split(Control left, Control? right, double gap = 16)
    {
        var g = new Grid { ColumnDefinitions = new("*,Auto") }; left.VerticalAlignment = VerticalAlignment.Center; g.Children.Add(left);
        if (right != null) { Grid.SetColumn(right, 1); right.Margin = new(gap, 0, 0, 0); right.VerticalAlignment = VerticalAlignment.Center; g.Children.Add(right); }
        return g;
    }

    static readonly Dictionary<string, string> Paths = new()
    {
        ["scissors"] = "M6,3 A3,3 0 1 0 6,9 A3,3 0 1 0 6,3 M6,15 A3,3 0 1 0 6,21 A3,3 0 1 0 6,15 M20,4 L8.1,15.9 M14.5,14.5 L20,20 M8.1,8.1 L12,12",
        ["copy"] = "M10,8 H20 A2,2 0 0 1 22,10 V20 A2,2 0 0 1 20,22 H10 A2,2 0 0 1 8,20 V10 A2,2 0 0 1 10,8 M4,16 A2,2 0 0 1 2,14 V4 A2,2 0 0 1 4,2 H14 A2,2 0 0 1 16,4",
        ["clipboard"] = "M9,2 H15 V6 H9 Z M15,4 H18 A2,2 0 0 1 20,6 V20 A2,2 0 0 1 18,22 H6 A2,2 0 0 1 4,20 V6 A2,2 0 0 1 6,4 H9",
        ["link"] = "M10,13 A5,5 0 0 0 17.5,13.5 L20.5,10.5 A5,5 0 0 0 13.5,3.5 L11.8,5.2 M14,11 A5,5 0 0 0 6.5,10.5 L3.5,13.5 A5,5 0 0 0 10.5,20.5 L12.2,18.8",
        ["search"] = "M11,3 A8,8 0 1 0 11,19 A8,8 0 1 0 11,3 M21,21 L16.7,16.7",
        ["translate"] = "M2,5 H14 M7,2 H8 M5,8 L11,14 M4,14 L10,8 L12,5 M22,22 L17,12 L12,22 M14,18 H20",
        ["speaker"] = "M11,5 L6,9 H2 V15 H6 L11,19 Z M15.5,8.5 A5,5 0 0 1 15.5,15.5 M19,5 A10,10 0 0 1 19,19",
        ["map"] = "M12,22 C12,22 20,16 20,10 A8,8 0 0 0 4,10 C4,16 12,22 12,22 M12,7 A3,3 0 1 0 12,13 A3,3 0 1 0 12,7",
        ["book"] = "M12,7 V21 M3,4 H8 A4,4 0 0 1 12,8 A4,4 0 0 1 16,4 H21 V18 H15 A3,3 0 0 0 12,21 A3,3 0 0 0 9,18 H3 Z",
        ["globe"] = "M12,2 A10,10 0 1 0 12,22 A10,10 0 1 0 12,2 M2,12 H22 M12,2 C16.5,7 16.5,17 12,22 C7.5,17 7.5,7 12,2",
        ["upper"] = "M2,19 L7,5 L12,19 M3.8,14 H10.2 M13,19 L17.5,7 L22,19 M14.8,15 H20.2",
        ["lower"] = "M7,10 A4,4.5 0 1 0 7,19 A4,4.5 0 1 0 7,10 M11,10 V19 M17,10 A4,4.5 0 1 0 17,19 A4,4.5 0 1 0 17,10 M21,10 V19",
        ["title"] = "M2,19 L7.5,5 L13,19 M4,14 H11 M18,10 A3.5,4.5 0 1 0 18,19 A3.5,4.5 0 1 0 18,10 M21.5,10 V19",
        ["star"] = "M12,2.5 L15,8.8 L22,9.7 L16.9,14.5 L18.2,21.4 L12,18 L5.8,21.4 L7.1,14.5 L2,9.7 L9,8.8 Z",
        ["cart"] = "M2,3 H5 L8,15 H19 L21.5,6.5 H6 M9,19 A1,1 0 1 0 9,21 A1,1 0 1 0 9,19 M18,19 A1,1 0 1 0 18,21 A1,1 0 1 0 18,19",
        ["play"] = "M4,4 H20 A2,2 0 0 1 22,6 V18 A2,2 0 0 1 20,20 H4 A2,2 0 0 1 2,18 V6 A2,2 0 0 1 4,4 M10,8.5 V15.5 L16,12 Z",
        ["mail"] = "M4,4 H20 A2,2 0 0 1 22,6 V18 A2,2 0 0 1 20,20 H4 A2,2 0 0 1 2,18 V6 A2,2 0 0 1 4,4 M22,7 L12,13.5 L2,7",
        ["chat"] = "M21,15 A2,2 0 0 1 19,17 H7 L3,21 V5 A2,2 0 0 1 5,3 H19 A2,2 0 0 1 21,5 Z",
        ["music"] = "M9,18 V5 L21,3 V16 M6,15 A3,3 0 1 0 6,21 A3,3 0 1 0 6,15 M18,13 A3,3 0 1 0 18,19 A3,3 0 1 0 18,13",
        ["list"] = "M3,6 L4.5,7.5 L7,4.5 M3,12 L4.5,13.5 L7,10.5 M3,18 L4.5,19.5 L7,16.5 M11,6 H21 M11,12 H21 M11,18 H21",
        ["grid"] = "M3,3 H10 V10 H3 Z M14,3 H21 V10 H14 Z M3,14 H10 V21 H3 Z M14,14 H21 V21 H14 Z",
        ["columns"] = "M5,3 H19 A2,2 0 0 1 21,5 V19 A2,2 0 0 1 19,21 H5 A2,2 0 0 1 3,19 V5 A2,2 0 0 1 5,3 M12,3 V21",
        ["mouse"] = "M12,2 A7,7 0 0 1 19,9 V15 A7,7 0 0 1 5,15 V9 A7,7 0 0 1 12,2 M12,6 V10",
        ["cursor"] = "M16,3 C13.5,3 12,4 12,6 V18 C12,20 13.5,21 16,21 M8,3 C10.5,3 12,4 12,6 M8,21 C10.5,21 12,20 12,18 M10,12 H14",
        ["gear"] = "M12,9 A3,3 0 1 0 12,15 A3,3 0 1 0 12,9 M10.5,2.5 H13.5 L14.2,5.4 L16.6,6.8 L19.5,6 L21,8.6 L18.9,10.7 V13.3 L21,15.4 L19.5,18 L16.6,17.2 L14.2,18.6 L13.5,21.5 H10.5 L9.8,18.6 L7.4,17.2 L4.5,18 L3,15.4 L5.1,13.3 V10.7 L3,8.6 L4.5,6 L7.4,6.8 L9.8,5.4 Z",
        ["x"] = "M6,6 L18,18 M18,6 L6,18", ["check"] = "M5,12.5 L10,17.5 L19,7.5", ["plus"] = "M12,5 V19 M5,12 H19", ["up"] = "M6,15 L12,9 L18,15", ["down"] = "M6,9 L12,15 L18,9",
        ["arrow-up"] = "M12,20 V4 M5,11 L12,4 L19,11", ["arrow-down"] = "M12,4 V20 M5,13 L12,20 L19,13", ["arrow-left"] = "M20,12 H4 M11,5 L4,12 L11,19", ["arrow-right"] = "M4,12 H20 M13,5 L20,12 L13,19", ["arrow-corner"] = "M6,18 L18,6 M8,6 H18 V16",
        ["clock"] = "M12,3 A9,9 0 1 1 11.99,3 M12,7 V12 L15.5,14",
        ["battery"] = "M4,7 H17 A2,2 0 0 1 19,9 V15 A2,2 0 0 1 17,17 H4 A2,2 0 0 1 2,15 V9 A2,2 0 0 1 4,7 M22,10.5 V13.5 M6,10.5 V13.5 M10,10.5 V13.5",
        ["cup"] = "M4,8 H17 V13 A5,5 0 0 1 12,18 H9 A5,5 0 0 1 4,13 Z M17,9.5 H18.5 A2.5,2.5 0 0 1 18.5,14.5 H16.8 M3,21 H18 M8,2.5 V5 M13,2.5 V5",
        ["moon"] = "M20,14.5 A8.5,8.5 0 1 1 9.5,4 A7,7 0 0 0 20,14.5 Z", ["speaker"] = "M4,9.5 H7.5 L12.5,5 V19 L7.5,14.5 H4 Z M15.5,9 A4.5,4.5 0 0 1 15.5,15 M18,6 A8.5,8.5 0 0 1 18,18",
        ["camera"] = "M4,6.5 H14 A2,2 0 0 1 16,8.5 V15.5 A2,2 0 0 1 14,17.5 H4 A2,2 0 0 1 2,15.5 V8.5 A2,2 0 0 1 4,6.5 M16,11 L22,7.5 V16.5 L16,13", ["mic"] = "M12,3 A3,3 0 0 1 15,6 V11 A3,3 0 0 1 9,11 V6 A3,3 0 0 1 12,3 M5.5,11 A6.5,6.5 0 0 0 18.5,11 M12,17.5 V21 M8.5,21 H15.5",
        ["keyboard"] = "M4,6 H20 A2,2 0 0 1 22,8 V16 A2,2 0 0 1 20,18 H4 A2,2 0 0 1 2,16 V8 A2,2 0 0 1 4,6 M6,10 H6.01 M10,10 H10.01 M14,10 H14.01 M18,10 H18.01 M8,14 H16", ["headphones"] = "M4,18 V12 A8,8 0 0 1 20,12 V18 M4,14 H7 V20 H5 A1,1 0 0 1 4,19 Z M20,14 H17 V20 H19 A1,1 0 0 0 20,19 Z",
        ["pad"] = "M7,7 H17 A5,5 0 0 1 22,12 L21,17 A2.2,2.2 0 0 1 17,18 L15,15 H9 L7,18 A2.2,2.2 0 0 1 3,17 L2,12 A5,5 0 0 1 7,7 M8,9.5 V12.5 M6.5,11 H9.5 M16,11 H16.01", ["bluetooth"] = "M7,7.5 L17,16.5 L12,21 V3 L17,7.5 L7,16.5",
        ["bolt"] = "M13,2 L4,14 H11 L10,22 L20,9.5 H13 Z",
        ["more"] = "M5,12 L5.01,12 M12,12 L12.01,12 M19,12 L19.01,12",
        ["back"] = "M4,9 H15 A5,5 0 0 1 15,19 H9 M8,5 L4,9 L8,13",
        ["wifi"] = "M2,8.5 A15,15 0 0 1 22,8.5 M5.5,12.5 A10,10 0 0 1 18.5,12.5 M9,16.3 A5,5 0 0 1 15,16.3 M12,20 L12.01,20",
        ["wifi-off"] = "M3,3 L21,21 M9,16.3 A5,5 0 0 1 15,16.3 M5.5,12.5 A10,10 0 0 1 10,10 M15,10.4 A10,10 0 0 1 18.5,12.5 M2,8.5 A15,15 0 0 1 6,6 M11,5 A15,15 0 0 1 22,8.5 M12,20 L12.01,20",
        ["alert"] = "M12,3 L22,20 H2 Z M12,10 V14 M12,17 L12.01,17", ["info"] = "M12,2 A10,10 0 1 0 12,22 A10,10 0 1 0 12,2 M12,11 V16.5 M12,7.5 L12.01,7.5",
        ["touchpad"] = "M4,4 H20 A2,2 0 0 1 22,6 V18 A2,2 0 0 1 20,20 H4 A2,2 0 0 1 2,18 V6 A2,2 0 0 1 4,4 M2,15.5 H22 M12,15.5 V20", ["app"] = "M4,4 H20 A2,2 0 0 1 22,6 V18 A2,2 0 0 1 20,20 H4 A2,2 0 0 1 2,18 V6 A2,2 0 0 1 4,4 M2,9 H22",
    };
    public static readonly string[] ButtonIcons = ["star", "search", "globe", "cart", "play", "map", "book", "translate", "mail", "chat", "music", "list"];
    public static Control Icon(string name, double size, IBrush? c = null, double line = 2) => new Viewbox
    {
        Width = size, Height = size,
        Child = new Canvas { Width = 24, Height = 24, Children = { new Avalonia.Controls.Shapes.Path { Data = Geometry.Parse(Paths.GetValueOrDefault(name, Paths["star"])), Stroke = c ?? B(Text), StrokeThickness = line, StrokeLineCap = PenLineCap.Round, StrokeJoin = PenLineJoin.Round } } },
    };

    /// <summary>A button with no look of its own.</summary>
    public static Button Plain(Control content, string name, Action click)
    {
        var b = new Button { Content = content, Background = Brushes.Transparent, BorderThickness = new(0), Padding = new(0), Cursor = new(StandardCursorType.Hand), HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center };
        b.Template = new FuncControlTemplate<Button>((x, _) => new Border { [!Border.BackgroundProperty] = x[!Button.BackgroundProperty], [!Border.CornerRadiusProperty] = x[!Button.CornerRadiusProperty], [!Border.BorderBrushProperty] = x[!Button.BorderBrushProperty], [!Border.BorderThicknessProperty] = x[!Button.BorderThicknessProperty], Child = new ContentPresenter { [!ContentPresenter.ContentProperty] = x[!Button.ContentProperty], [!ContentPresenter.PaddingProperty] = x[!Button.PaddingProperty], [!ContentPresenter.HorizontalContentAlignmentProperty] = x[!Button.HorizontalContentAlignmentProperty], [!ContentPresenter.VerticalContentAlignmentProperty] = x[!Button.VerticalContentAlignmentProperty] } });
        AutomationProperties.SetName(b, name); b.Click += (_, _) => click();
        return b;
    }
    public static Button Push(string text, Action click, bool main = false, string? icon = null)
    {
        var fg = main ? Brushes.White : B(Text); var b = Plain(icon == null ? T(text, 13, FontWeight.Medium, fg) : Row(7, Icon(icon, 13, fg, 2.4), T(text, 13, FontWeight.Medium, fg)), text, click);
        b.Padding = new(14, 0); b.Height = 32; b.CornerRadius = new(6); b.BorderThickness = new(1);
        void Look(bool over) { b.Background = main ? B(over ? Accent.Mix(Deep, Colors.Black, .14) : Deep) : B(over ? Line : Card); b.BorderBrush = main ? B(Deep) : B(Line); }
        Look(false); b.PointerEntered += (_, _) => Look(true); b.PointerExited += (_, _) => Look(false);
        return b;
    }
    public static ToggleButton Switch(string name, bool on, Action<bool> set, double k = 1)
    {
        var dot = new Ellipse { Width = 12 * k, Height = 12 * k, HorizontalAlignment = HorizontalAlignment.Left, Margin = new(4 * k, 0) };
        var body = new Border { Width = 40 * k, Height = 20 * k, CornerRadius = new(10 * k), BorderThickness = new(1), Child = dot };
        var t = new ToggleButton { IsChecked = on, Cursor = new(StandardCursorType.Hand), Template = new FuncControlTemplate<ToggleButton>((_, _) => body) };
        void Look() { bool v = t.IsChecked == true; body.Background = v ? B(Deep) : Brushes.Transparent; body.BorderBrush = v ? B(Deep) : B(Soft); dot.Fill = v ? Brushes.White : B(Soft); dot.HorizontalAlignment = v ? HorizontalAlignment.Right : HorizontalAlignment.Left; }
        Look(); t.IsCheckedChanged += (_, _) => { Look(); set(t.IsChecked == true); };
        AutomationProperties.SetName(t, name);
        return t;
    }

    public static Border CardOf(params Control[] rows)
    {
        var p = new StackPanel();
        foreach (var r in rows) { if (p.Children.Count > 0) p.Children.Add(new Border { Height = 1, Background = B(Line), Margin = new(16, 0, 0, 0) }); p.Children.Add(r); }
        return Box(p);
    }
    public static Border Box(Control c) => new() { Background = B(Card), BorderBrush = B(Line), BorderThickness = new(1), CornerRadius = new(8), ClipToBounds = true, Child = c };
    public static Border Stage(Control c, double h) => new() { Background = B(Scene), CornerRadius = new(8), Height = h, ClipToBounds = true, Child = c };
    public static Control Line2(string title, string? note, Control? right) { var l = Col(2, T(title, 13, FontWeight.Medium)); if (note != null) l.Children.Add(Note(note)); return new Border { Padding = new(16, 11), Child = Split(l, right) }; }
    public static Control Option(string title, string? note, bool on, Action<bool> set) => Line2(title, note, Switch(title, on, set));
    public static Border Notice(string icon, string text, Color tint, string? button = null, Action? act = null) => new()
    {
        Background = B(tint, .12), CornerRadius = new(8), Padding = new(14, 10),
        Child = Split(new Grid { ColumnDefinitions = new("Auto,*"), Children = { Icon(icon, 16, B(tint)), At(1, Wrap(text)) } }, button == null ? null : Push(button, act!)),
    };
    static Control Wrap(string s) { var t = T(s, 12.5); t.TextWrapping = TextWrapping.Wrap; t.Margin = new(12, 0, 0, 0); return t; }
    static Control At(int c, Control x) { Grid.SetColumn(x, c); return x; }
    public static ComboBox Pick(string name, string[] items, int now, Action<int> set)
    {
        var c = new ComboBox { ItemsSource = items, SelectedIndex = now, FontSize = 13, MinHeight = 32 }; AutomationProperties.SetName(c, name);
        c.SelectionChanged += (_, _) => { if (c.SelectedIndex >= 0) set(c.SelectedIndex); };
        return c;
    }

    // ---- App icons ----
    static readonly Dictionary<string, IImage?> Icons = [];
    public static Control AppIcon(string? exe, double size)
    {
        var i = exe == null ? null : Get(exe);
        if (i != null) { var m = new Image { Source = i, Width = size, Height = size }; RenderOptions.SetBitmapInterpolationMode(m, BitmapInterpolationMode.HighQuality); return m; }
        // No icon to read: the first letter on a tile.
        var n = System.IO.Path.GetFileNameWithoutExtension((exe ?? "?").Replace('\\', '/')); uint[] tones = [0xFF2B7A6D, 0xFFB5652A, 0xFF44679C, 0xFF8A4E77, 0xFF66752F];
        return new Border { Width = size, Height = size, CornerRadius = new(size * .22), Background = new SolidColorBrush(tones[n.Sum(c => c) % tones.Length]), Child = T(n[..1].ToUpper(), size * .5, FontWeight.SemiBold, Brushes.White).Mid() };
    }
    static unsafe IImage? Get(string exe)
    {
        if (Icons.TryGetValue(exe, out var had)) return had;
        IImage? made = null;
        if (OperatingSystem.IsWindows())
            try
            {
                if (Win.PrivateExtractIconsW(exe, 0, 64, 64, out var icon, out _, 1, 0) is > 0 and < uint.MaxValue && icon != 0)
                {
                    if (Win.GetIconInfo(icon, out var info))
                    {
                        var h = new Win.BitmapHeader { Size = 40, Width = 64, Height = -64, Planes = 1, Bits = 32 }; var px = new byte[64 * 64 * 4]; var dc = Win.GetDC(0); int got;
                        fixed (byte* p = px) got = Win.GetDIBits(dc, info.Color, 0, 64, p, ref h, 0);
                        Win.ReleaseDC(0, dc); Win.DeleteObject(info.Color); Win.DeleteObject(info.Mask);
                        bool clear = true; for (int i = 3; i < px.Length && clear; i += 4) clear = px[i] == 0;
                        if (clear) for (int i = 3; i < px.Length; i += 4) px[i] = 255; // very old icons have no see-through information
                        if (got > 0) fixed (byte* p = px) made = new Bitmap(PixelFormat.Bgra8888, AlphaFormat.Unpremul, (nint)p, new(64, 64), new(96, 96), 256);
                    }
                    Win.DestroyIcon(icon);
                }
            }
            catch (Exception e) { Program.Log("Icon of " + exe + ": " + e.Message); }
        return Icons[exe] = made;
    }
}
