using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>A small note in the corner that goes away by itself.</summary>
public sealed record Note(string Id, string Title, string Text, string Icon = "info", string Path = "", string? Button = null, Action? Act = null);

/// <summary>Shows notes above the clock. They never take the keyboard. Only for the main thread.</summary>
static class Notes
{
    static List<Note> _list = []; static Floating? _w;
    internal static IReadOnlyList<Note> List => _list;
    /// <summary>One with the same id takes the place of the one before.</summary>
    public static void Show(Note n, int seconds = 8)
    {
        _list = Next(_list, n); Draw(); if (!Program.Headless) DispatcherTimer.RunOnce(() => { if (_list.Any(x => ReferenceEquals(x, n))) Close(n.Id); }, TimeSpan.FromSeconds(seconds));
    }
    internal static List<Note> Next(List<Note> l, Note n) => [.. l.Where(x => x.Id != n.Id).Prepend(n).Take(3)];
    public static void Close(string id) { _list = [.. _list.Where(n => n.Id != id)]; Draw(); }
    static void Draw()
    {
        if (Program.Headless) return; _w?.Close(); _w = null; if (_list.Count == 0) return;
        Ui.Dark = Application.Current?.ActualThemeVariant == Avalonia.Styling.ThemeVariant.Dark;
        var w = _w = new Floating(true) { Content = View(_list), SizeToContent = SizeToContent.WidthAndHeight };
        w.Opened += (_, _) => { if (w.Screens.Primary is { } s) { var a = s.WorkingArea; double up = Ask.Height; w.Position = new(a.Right - (int)((w.Bounds.Width + 14) * s.Scaling), a.Bottom - (int)((w.Bounds.Height + 14 + (up > 0 ? up + 10 : 0)) * s.Scaling)); } }; w.Show();
    }
    internal static Control View(IEnumerable<Note> l)
    {
        var all = Ui.Col(8);
        foreach (var n in l)
        {
            var title = Ui.T(n.Title, 13.5, FontWeight.SemiBold); title.TextWrapping = TextWrapping.Wrap; var words = Ui.Col(3, title); if (n.Text != "") words.Children.Add(Ui.Note(n.Text));
            if (n.Button is { } b) { var go = Ui.Push(b, () => { n.Act?.Invoke(); Close(n.Id); }); go.HorizontalAlignment = HorizontalAlignment.Left; go.Margin = new(0, 7, 0, 0); words.Children.Add(go); }
            var x = Ui.Plain(Ui.Icon("x", 12, Ui.B(Ui.Soft), 2.4), "Close the note", () => Close(n.Id)); x.Width = x.Height = 24; x.VerticalAlignment = VerticalAlignment.Top;
            var g = new Grid { ColumnDefinitions = new("Auto,*,Auto"), ColumnSpacing = 12 }; Control pic = n.Path != "" ? Ui.AppIcon(n.Path, 34) : new Border { Width = 34, Child = Ui.Icon(n.Icon, 24, Ui.B(Ui.Brand), 1.7) }; pic.VerticalAlignment = VerticalAlignment.Top;
            Grid.SetColumn(words, 1); Grid.SetColumn(x, 2); g.Children.AddRange([pic, words, x]);
            all.Children.Add(new Border { Width = 350, Background = Ui.B(Ui.Card), BorderBrush = Ui.B(Ui.Line), BorderThickness = new(1), CornerRadius = new(8), Padding = new(14), Child = g });
        }
        return all;
    }
}
