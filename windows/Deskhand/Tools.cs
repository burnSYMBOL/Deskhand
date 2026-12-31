using System.Diagnostics;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>The pages "Keep awake" and "Startup".</summary>
public sealed partial class MainWindow
{
    Control AwakePage()
    {
        var f = WindowSide.Facts; int now = Prefs.Now.AwakeMinutes; var list = Awake.Choices.Prepend(0).ToList(); if (!list.Contains(now)) list.Add(now);
        var state = Ui.Row(18, Ui.Icon("cup", 40, Ui.B(f.AnyAwake ? Ui.Brand : Ui.Soft), 1.4), Ui.Col(3, Ui.T(f.AnyAwake ? "Staying awake" : "Sleeping as usual", 17, FontWeight.SemiBold), Ui.T(!f.AnyAwake ? "Once on, it stays on until you turn it off or its time is up" : Awake.Why(f.Awake, f.AwakeUntil, f.AwakeApps), 13, c: Ui.B(Ui.Soft))));
        var go = f.AnyAwake ? Ui.Push("Turn off", () => WindowSide.Send("awake", "-1")) : Ui.Push("Keep awake", () => WindowSide.Send("awake", Prefs.Now.AwakeMinutes.ToString()), true);
        return Ui.Col(16, Head("Keep awake", "Stops the PC from falling asleep, for as long as you like."),
            Ui.Box(new Border { Padding = new(20, 18), Child = Ui.Split(state, go) }),
            Ui.CardOf(Ui.Line2("For how long", null, Ui.Pick("For how long", [.. list.Select(Awake.Label)], list.IndexOf(now), i => { Set(p => p.AwakeMinutes = list[i]); if (WindowSide.Facts.Awake) WindowSide.Send("awake", list[i].ToString()); })),
                Ui.Option("Keep the screen on too", null, Prefs.Now.AwakeScreen, v => Set(p => p.AwakeScreen = v))),
            Ui.T("Stay awake while these are open", 13, FontWeight.SemiBold), AppList(Prefs.Now.AwakeApps, (p, l) => p.AwakeApps = l, "Add an app such as Blender, HandBrake or Unity, and the PC stays awake until you close it."),
            Ui.Note("Also in the menu of Deskhand's icon by the clock. Closing the lid of a laptop still puts it to sleep. With the screen allowed to turn off, many newer laptops also fall asleep on battery, and no app can stop that."));
    }

    // ---- Startup items, processes, services ----
    int _tab, _by; bool _own; string _seek = ""; string? _startTrouble; List<StartItem>? _items; List<Service>? _services; List<Group>? _groups; StackPanel? _rows; bool _reading;
    readonly DispatcherTimer _watch = new() { Interval = TimeSpan.FromSeconds(3) };

    Control StartupPage()
    {
        var tabs = Ui.Row(8, [.. new[] { "Startup items", "Processes", "Services" }.Select((t, i) => (Control)Ui.Push(t, () => { _tab = i; _seek = ""; _startTrouble = null; Refresh(); }, _tab == i))]);
        var top = Ui.Col(16, Head("Startup", "What starts by itself, and what is running now."), tabs); if (_startTrouble != null) top.Children.Add(Ui.Notice("alert", _startTrouble, Ui.Warn));
        var find = new TextBox { PlaceholderText = "Find", Text = _seek, Width = 220, MinHeight = 32 }; AutomationProperties.SetName(find, "Find"); find.TextChanged += (_, _) => { _seek = find.Text ?? ""; Rows(); };
        if (_tab > 0)
        {
            var own = new CheckBox { Content = "Show Windows' own", IsChecked = _own, FontSize = 13 }; own.IsCheckedChanged += (_, _) => { _own = own.IsChecked == true; Rows(); };
            top.Children.Add(Ui.Split(Ui.Row(16, find, own), _tab == 1 ? Ui.Pick("Sort", ["Memory", "Processor", "Name"], _by, i => { _by = i; Rows(); }) : null));
        }
        if (_tab != 1) top.Children.Add(Ui.CardOf(Ui.Option("Tell me when something new starts by itself", "A small note with a button to turn it off", Prefs.Now.StartNews, v => Set(p => p.StartNews = v))));
        _rows = new StackPanel();
        var note = Ui.Note(_tab switch { 0 => "Turning one off works as in Task Manager: it stays on the list, so you can turn it on again at any time.", 1 => "Quit lets a program ask about unsaved work. Force quit does not.", _ => "Changing a service needs administrator rights. Those of Windows can be seen here, but not changed." });
        var g = new Grid { RowDefinitions = new("Auto,*,Auto"), Margin = new(28, 24, 28, 24), RowSpacing = 16 };
        var card = Ui.Box(new ScrollViewer { Content = _rows }); card.VerticalAlignment = Avalonia.Layout.VerticalAlignment.Top; Grid.SetRow(card, 1); Grid.SetRow(note, 2); g.Children.AddRange([top, card, note]);
        Rows(); Look(); return g;
    }
    /// <summary>Reads the list of the open tab again, away from the window so that never stutters.</summary>
    async void Look()
    {
        if (_reading || _page != "Startup") return; _reading = true; int t = _tab;
        try
        {
            if (Program.Headless) { _items = Startup.Items(); _services = Startup.Services(); _groups = Startup.Processes(); }
            else await Task.Run(() => { if (t == 0) _items = Startup.Items(); else if (t == 1) _groups = Startup.Processes(); else _services = Startup.Services(); });
        }
        catch (Exception e) { Program.Log("Startup page: " + e.Message); }
        finally { _reading = false; }
        if (_page == "Startup") { if (t == _tab) Rows(); else Look(); }
    }
    async void Change(Func<string?> a) { _startTrouble = await Task.Run(a); if (_page == "Startup") { _items = null; _services = null; Refresh(); } }
    void Rows()
    {
        if (_rows == null) return; bool Has(string s) => _seek == "" || s.Contains(_seek, StringComparison.CurrentCultureIgnoreCase);
        var l = new List<Control>(); string empty = "Reading…";
        if (_tab == 0 && _items != null) { empty = "Nothing opens with Windows."; foreach (var i in _items) l.Add(Entry(i.Path, System.IO.Path.GetFileNameWithoutExtension(i.Name) is { Length: > 0 } n && i.List == "StartupFolder" ? n : i.Name, i.Path, Ui.Row(12, Ui.T(i.On ? i.Everyone ? "For everyone" : "" : "Off", 12, c: Ui.B(Ui.Soft)), Ui.Switch(i.Name, i.On, v => Change(() => Startup.Set(i, v)))))); }
        if (_tab == 1 && _groups != null)
        {
            empty = "Nothing found."; var s = _groups.Where(g => (_own || !g.Own) && Has(g.Name));
            foreach (var g in _by == 0 ? s.OrderByDescending(g => g.Memory) : _by == 1 ? s.OrderByDescending(g => g.Cpu) : s.OrderBy(g => g.Name, StringComparer.CurrentCultureIgnoreCase))
            {
                TextBlock N(string t, double w, bool hot = false) { var b = Ui.T(t, 12.5, c: Ui.B(hot ? Ui.Warn : Ui.Soft)); b.Width = w; b.TextAlignment = TextAlignment.Right; return b; }
                Button more = null!; more = Ui.Plain(Ui.Icon("more", 16, Ui.B(Ui.Soft), 3), "Options for " + g.Name, () =>
                {
                    var m = new MenuFlyout(); void Add(string t, Action a) { var i = new MenuItem { Header = t }; i.Click += (_, _) => a(); m.Items.Add(i); }
                    Add("Quit", () => End(g, false)); Add("Force quit", () => End(g, true)); m.Items.Add(new Separator()); Add("Show in Explorer", () => Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{g.Path}\""))); m.ShowAt(more);
                });
                more.Width = more.Height = 28; more.IsEnabled = g.MayQuit; more.Opacity = g.MayQuit ? 1 : .25;
                l.Add(Entry(g.Path, g.Name, g.Pids.Count > 1 ? g.Pids.Count + " processes" : null, Ui.Row(10, N($"{g.Cpu:0.0}%", 60, g.Cpu > 50), N(Size(g.Memory), 80), more)));
            }
        }
        if (_tab == 2 && _services != null)
        {
            empty = "Nothing found."; string[] starts = ["Automatic", "When needed", "Off"];
            foreach (var s in _services.Where(s => (_own || !s.Own) && Has(s.Name + " " + s.Id)))
            {
                var run = Ui.T(s.Running ? "Running" : "Stopped", 12, c: Ui.B(s.Running ? Ui.Brand : Ui.Soft)); int at = Math.Clamp(s.Start - 2, 0, 2);
                l.Add(Entry(s.Path, s.Name, s.Id, s.Own ? Ui.Row(12, run, Ui.T(starts[at], 12, c: Ui.B(Ui.Soft))) : Ui.Row(12, run, Ui.Push(s.Running ? "Stop" : "Start", () => Change(() => Startup.Change(s, s.Running ? "stop" : "start"))), Ui.Pick("Start of " + s.Name, starts, at, i => Change(() => Startup.Change(s, (i + 2).ToString()))))));
            }
        }
        _rows.Children.Clear(); if (l.Count == 0) _rows.Children.Add(new Border { Padding = new(16), Child = Ui.T(empty, 12.5, c: Ui.B(Ui.Soft)) });
        foreach (var c in l) { if (_rows.Children.Count > 0) _rows.Children.Add(new Border { Height = 1, Background = Ui.B(Ui.Line), Margin = new(16, 0, 0, 0) }); _rows.Children.Add(c); }
    }
    void End(Group g, bool force) { _startTrouble = Startup.Quit(g, force); if (_startTrouble != null) Refresh(); DispatcherTimer.RunOnce(Look, TimeSpan.FromMilliseconds(700)); }
    static string Size(long n) => n >= 1L << 30 ? $"{n / (double)(1L << 30):0.0} GB" : $"{n / (double)(1L << 20):0} MB";
    static Control Entry(string? path, string name, string? note, Control right)
    {
        var t = Ui.T(name, 13, FontWeight.Medium); t.TextTrimming = TextTrimming.CharacterEllipsis; var c = Ui.Col(1, t); if (!string.IsNullOrEmpty(note)) { var n = Ui.T(note, 11.5, c: Ui.B(Ui.Soft)); n.TextTrimming = TextTrimming.CharacterEllipsis; c.Children.Add(n); }
        var left = new Grid { ColumnDefinitions = new("Auto,*"), ColumnSpacing = 12 }; left.Children.Add(Ui.AppIcon(path, 26)); Grid.SetColumn(c, 1); left.Children.Add(c);
        return new Border { Padding = new(14, 8), Child = Ui.Split(left, right) };
    }
}
