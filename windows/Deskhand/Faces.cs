using System.Buffers.Binary;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Shapes;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>What Deskhand shows by the clock: its own icon, today's date, the battery, or any of them together. Windows gives every picture a small square, too small for more than one, so each has its own; all lead to the same menu. A cup joins them while the PC is kept awake.</summary>
static class Faces
{
    public const string Hand = "Deskhand", Day = "Date", Bat = "Battery", Cup = "Awake";
    /// <summary>Never empty: this is where Deskhand goes when its window closes.</summary>
    public static List<string> Of(Prefs p, bool battery, bool awake)
    {
        var l = new List<string>(); if (p.FaceBattery && battery) l.Add(Bat); if (p.FaceDay) l.Add(Day); if (p.FaceHand || l.Count == 0) l.Insert(0, Hand); if (awake) l.Add(Cup); return l;
    }
    static bool LightBar() { if (!OperatingSystem.IsWindows()) return false; try { using var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"); return k?.GetValue("SystemUsesLightTheme") is 1; } catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException) { return false; } }
    /// <summary>What a picture depends on. Only drawn again when that changes.</summary>
    public static string State(string face, Battery? b, DateTime now) => face switch { Day => now.Day + "", Bat => $"{b?.Percent} {b?.Plugged}", _ => "" } + (face == Hand ? "" : LightBar() ? " light" : " dark");
    public static string Tip(string face, Battery? b, DateTime now) => face switch { Day => now.ToString("D"), Bat when b is { } x => $"Battery {x.Percent}%. {x.Words}", Cup => "Keeping this PC awake. " + Awake.Why(Awake.On, Awake.Until, Awake.Apps), _ => "Deskhand" };

    internal static Control Draw(string face, double s, Battery? b, DateTime now, bool light)
    {
        IBrush ink = light ? Brushes.Black : Brushes.White, paper = light ? Brushes.White : Brushes.Black;
        if (face == Day)
        {
            var t = Ui.T(now.Day + "", s * .6, FontWeight.Bold, paper).Mid(); t.Margin = new(0, s * .17, 0, 0);
            return new Border { Width = s, Height = s, Padding = new(s * .03), Child = new Border { Background = ink, CornerRadius = new(s * .17), ClipToBounds = true, Child = new Panel { Children = { new Border { Height = s * .22, VerticalAlignment = VerticalAlignment.Top, Background = new SolidColorBrush(0xFFE5484D) }, t } } } };
        }
        if (face == Bat)
        {
            int n = b?.Percent ?? 100; IBrush full = b is { Plugged: true } ? new SolidColorBrush(0xFF30B85B) : n <= 20 ? new SolidColorBrush(0xFFFF5A4D) : ink;
            var t = Ui.T(n + "", s * (n > 99 ? .5 : .66), FontWeight.Bold, ink); t.HorizontalAlignment = HorizontalAlignment.Center; t.VerticalAlignment = VerticalAlignment.Top; t.Margin = new(-s * .2, -s * (n > 99 ? .02 : .12), -s * .2, 0);
            double h = s * .26, w = s * .94; var bar = new Border { Width = w, Height = h, CornerRadius = new(h * .35), BorderBrush = ink, BorderThickness = new(Math.Max(1, s * .055)), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Bottom, Child = new Border { Background = full, HorizontalAlignment = HorizontalAlignment.Left, Width = Math.Max(1, (w - s * .11) * n / 100) } };
            return new Panel { Width = s, Height = s, Children = { t, bar } };
        }
        if (face == Cup) return Ui.Icon("cup", s, ink, 2.3);
        return new Image { Width = s, Height = s, Source = new Bitmap(AssetLoader.Open(new Uri("avares://Deskhand/app.ico"))) };
    }
    /// <summary>An icon with the sizes Windows uses by the clock, so none of them is blurred.</summary>
    public static byte[] Ico(string face, Battery? b, DateTime now, bool light)
    {
        int[] sizes = [16, 20, 24, 32]; var pics = sizes.Select(s => { var c = Draw(face, s, b, now, light); c.Measure(new(s, s)); c.Arrange(new(0, 0, s, s)); using var r = new RenderTargetBitmap(new PixelSize(s, s)); r.Render(c); var m = new MemoryStream(); r.Save(m, new PngBitmapEncoderOptions()); return m.ToArray(); }).ToArray();
        var o = new byte[6 + 16 * sizes.Length + pics.Sum(p => p.Length)]; var w = o.AsSpan(); w[2] = 1; w[4] = (byte)sizes.Length; int at = 6 + 16 * sizes.Length;
        for (int i = 0; i < sizes.Length; i++) { var e = w.Slice(6 + 16 * i, 16); e[0] = e[1] = (byte)sizes[i]; e[4] = 1; e[6] = 32; BinaryPrimitives.WriteInt32LittleEndian(e[8..], pics[i].Length); BinaryPrimitives.WriteInt32LittleEndian(e[12..], at); pics[i].CopyTo(w[at..]); at += pics[i].Length; }
        return o;
    }
    static WindowIcon Plain() => new(AssetLoader.Open(new Uri("avares://Deskhand/app.ico")));
    /// <summary>If one can't be drawn, Deskhand's own stands in: without any icon nobody could find Deskhand again.</summary>
    public static WindowIcon Icon(string face, Battery? b, DateTime now)
    {
        if (face == Hand) return Plain();
        try { return new(new MemoryStream(Ico(face, b, now, LightBar()))); } catch (Exception e) { Program.Log("Drawing the icon: " + e.Message); return Plain(); }
    }

    // ---- The month ----
    static Window? _month; static long _closed;
    public static void Month()
    {
        if (Environment.TickCount64 - _closed < 300) return; // the click that closed it
        Ui.Dark = Application.Current?.ActualThemeVariant == Avalonia.Styling.ThemeVariant.Dark;
        var w = _month = new Window { WindowDecorations = WindowDecorations.None, Topmost = true, ShowInTaskbar = false, CanResize = false, SizeToContent = SizeToContent.WidthAndHeight, Background = Brushes.Transparent, TransparencyLevelHint = [WindowTransparencyLevel.Transparent], WindowStartupLocation = WindowStartupLocation.Manual, Title = "Calendar", Content = Month(DateTime.Today) };
        w.Deactivated += (_, _) => w.Close(); w.Closed += (_, _) => { _closed = Environment.TickCount64; _month = null; }; w.KeyDown += (_, e) => { if (e.Key == Avalonia.Input.Key.Escape) w.Close(); };
        w.Opened += (_, _) => { if (w.Screens.Primary is { } s) { var a = s.WorkingArea; w.Position = new(a.Right - (int)((w.Bounds.Width + 12) * s.Scaling), a.Bottom - (int)((w.Bounds.Height + 12) * s.Scaling)); } w.Activate(); }; w.Show();
    }
    internal static Control Month(DateTime day) => new Border { Background = Ui.B(Ui.Card), BorderBrush = Ui.B(Ui.Line), BorderThickness = new(1), CornerRadius = new(8), Padding = new(14), Child = Ui.Col(10, Ui.T(day.ToString("D"), 14, FontWeight.SemiBold), new Calendar { DisplayDate = day, SelectedDate = day, Background = Brushes.Transparent, BorderThickness = new(0) }) };
}
