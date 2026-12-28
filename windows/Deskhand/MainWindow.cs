using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform;
using Avalonia.Platform.Storage;
using Avalonia.Styling;
using Avalonia.Threading;

namespace Deskhand;

public sealed class MainWindow : Window
{
    internal static readonly (string Name, Func<Prefs, bool> Get, Action<Prefs, bool> Set)[] Features =
        [("Windows", p => p.SnapOn, (p, v) => p.SnapOn = v), ("Mouse", p => p.MouseOn, (p, v) => p.MouseOn = v), ("Text bar", p => p.BarOn, (p, v) => p.BarOn = v), ("Internet", p => p.NetOn, (p, v) => p.NetOn = v)];
    static readonly (string Name, string Icon)[] Pages = [("Overview", "grid"), ("Windows", "columns"), ("Mouse", "mouse"), ("Text bar", "cursor"), ("Internet", "globe"), ("General", "gear")];
    string _page = "Overview"; double _scroll; string? _netTrouble; bool _netBusy; readonly DispatcherTimer _tick;
    NetMap? _map; LinkList? _links; TextBlock? _linkCount; SpeedChart? _speed; TextBlock? _downText, _upText; StackPanel? _netList; string _find = ""; int _reversed; bool _stale, _looking; bool _fwOff;

    public MainWindow()
    {
        Title = "Deskhand"; Width = 1000; Height = 720; MinWidth = 860; MinHeight = 580; WindowStartupLocation = WindowStartupLocation.CenterScreen;
        try { Icon = new WindowIcon(AssetLoader.Open(new Uri("avares://Deskhand/app.ico"))); } catch { }
        _tick = new() { Interval = TimeSpan.FromSeconds(1) }; _tick.Tick += async (_, _) => { if (!_looking && _page == "Internet" && WindowState != WindowState.Minimized && OperatingSystem.IsWindows()) { _looking = true; try { await Task.Run(() => { if (Prefs.Now.NetList) Links.Look(); else Traffic.Look(); }); } catch (Exception e) { Program.Log("Connections: " + e.Message); _tick.Stop(); } finally { _looking = false; } FillNet(); } };
        ActualThemeVariantChanged += (_, _) => Refresh();
        Opened += (_, _) => { Refresh(); if (!Program.Headless) _tick.Start(); }; Closed += (_, _) => _tick.Stop();
        Activated += (_, _) => { if (_page == "Mouse") Refresh(); }; // back from Windows' settings
        Refresh();
    }
    public void Go(string page) { _page = page; _scroll = 0; Refresh(); }

    public void Refresh()
    {
        Ui.Dark = ActualThemeVariant == ThemeVariant.Dark; Background = Ui.B(Ui.Page);
        _map = null; _links = null; _speed = null; _netList = null;
        if (!Prefs.Now.Welcomed) { Content = Welcome(); return; }
        Control body = _page switch { "Windows" => WindowsPage(), "Mouse" => MousePage(), "Text bar" => TextPage(), "Internet" => NetPage(), "General" => GeneralPage(), _ => Overview() };
        if (_page != "Internet")
        {
            var s = new ScrollViewer { Content = new Border { Child = body, MaxWidth = 820, Padding = new(28, 24, 28, 28) } };
            double at = _scroll; s.ScrollChanged += (_, _) => _scroll = s.Offset.Y; if (at > 0) Dispatcher.UIThread.Post(() => s.Offset = new(0, at), DispatcherPriority.Loaded);
            body = s;
        }
        var g = new Grid { ColumnDefinitions = new("200,*") }; g.Children.Add(Sidebar()); Grid.SetColumn(body, 1); g.Children.Add(body); Content = g;
    }
    void Set(Action<Prefs> a, bool redraw = false) { Prefs.Set(a); if (redraw) Refresh(); }

    Control Sidebar()
    {
        var p = new StackPanel { Spacing = 2, Margin = new(10, 20) };
        foreach (var (name, icon) in Pages)
        {
            bool on = name == _page; var fg = on ? Brushes.White : Ui.B(Ui.Text); var f = Features.FirstOrDefault(x => x.Name == name);
            var right = f.Get != null && !f.Get(Prefs.Now) ? Ui.T("Off", 11, c: on ? Ui.B(Colors.White, .85) : Ui.B(Ui.Soft)) : null;
            var b = Ui.Plain(Ui.Split(Ui.Row(11, Ui.Icon(icon, 16, fg, 1.8), Ui.T(name, 13, on ? FontWeight.SemiBold : FontWeight.Normal, fg)), right), name, () => Go(name));
            b.HorizontalContentAlignment = HorizontalAlignment.Stretch; b.HorizontalAlignment = HorizontalAlignment.Stretch; b.Height = 34; b.Padding = new(11, 0); b.CornerRadius = new(6); b.Background = on ? Ui.B(Ui.Deep) : Brushes.Transparent;
            if (!on) { b.PointerEntered += (_, _) => b.Background = Ui.B(Ui.Line, .8); b.PointerExited += (_, _) => b.Background = Brushes.Transparent; }
            if (name is "Windows" or "General") b.Margin = new(0, 10, 0, 0);
            p.Children.Add(b);
        }
        return new Border { Background = Ui.B(Ui.Side), BorderBrush = Ui.B(Ui.Line), BorderThickness = new(0, 0, 1, 0), Child = p };
    }
    Control Head(string name, string? blurb)
    {
        var l = Ui.Col(4, Ui.T(name, 24, FontWeight.Bold)); if (blurb != null) l.Children.Add(Ui.T(blurb, 13.5, c: Ui.B(Ui.Soft)));
        var f = Features.FirstOrDefault(x => x.Name == name);
        return Ui.Split(l, f.Get == null ? null : Ui.Switch(name, f.Get(Prefs.Now), v => Feature(f, v), 1.25));
    }
    void Feature((string Name, Func<Prefs, bool> Get, Action<Prefs, bool> Set) f, bool v) { if (f.Name == "Internet" && _netBusy) { Refresh(); return; } Set(p => f.Set(p, v), true); if (f.Name == "Internet") _ = ApplyNet(null); }

    Control Welcome()
    {
        bool login = true;
        var right = Ui.Col(18, Ui.T("Set up Deskhand", 28, FontWeight.Bold), Ui.CardOf(Ui.Option("Open when I sign in", "It waits quietly by the clock", true, v => login = v)));
        var b = Ui.Push("Start using Deskhand", () => { StartUp.Set(login); Set(p => p.Welcomed = true, true); }, true); b.HorizontalAlignment = HorizontalAlignment.Right; b.Height = 38; right.Children.Add(b);
        right.VerticalAlignment = VerticalAlignment.Center; right.Margin = new(40);
        var g = new Grid { ColumnDefinitions = new("9*,11*") }; g.Children.Add(new Border { Background = Ui.B(Ui.Scene), Child = new DeskScene(true) { Margin = new(36) } }); Grid.SetColumn(right, 1); g.Children.Add(right);
        return g;
    }

    Control Overview()
    {
        var g = new Grid { ColumnDefinitions = new("*,14,*"), RowDefinitions = new("Auto,14,Auto") }; int i = 0;
        foreach (var f in Features)
        {
            bool on = f.Get(Prefs.Now); var P = Prefs.Now;
            Control art = f.Name switch { "Windows" => new DeskScene(false) { Margin = new(16) }, "Mouse" => WheelArt(), "Text bar" => BarArt(), _ => P.Blocked.Count == 0 ? Ui.Icon("globe", 54, Ui.B(Ui.Brand), 1.2).Mid() : IconsArt(P.Blocked) };
            art.Opacity = on ? 1 : .35;
            string status = !on ? "Off" : f.Name switch { "Windows" => string.Join(", ", new[] { P.SwipeOn ? "Swipe" : null, P.HotkeysOn ? "keyboard" : null }.OfType<string>()), "Mouse" => "Wheel turns the usual way", "Text bar" => P.Buttons.Count(b => b.On) + " buttons", _ => P.Blocked.Count == 0 ? "Nothing blocked" : P.Blocked.Count + " blocked" };
            var pic = Ui.Plain(new Border { Background = Ui.B(Ui.Scene), Height = 170, Child = art }, "Open " + f.Name, () => Go(f.Name)); pic.HorizontalContentAlignment = HorizontalAlignment.Stretch; pic.HorizontalAlignment = HorizontalAlignment.Stretch;
            var tile = Ui.Box(Ui.Col(0, pic, new Border { Padding = new(16, 13), Child = Ui.Split(Ui.Col(2, Ui.T(f.Name, 14, FontWeight.SemiBold), Ui.Note(status)), Ui.Switch(f.Name, on, v => Feature(f, v))) }));
            Grid.SetColumn(tile, i % 2 * 2); Grid.SetRow(tile, i / 2 * 2); g.Children.Add(tile); i++;
        }
        return Ui.Col(18, Head("Overview", null), g);
    }
    static Control IconsArt(List<AppRef> apps)
    {
        var r = Ui.Row(14); foreach (var a in apps.Take(4)) { var p = new Panel { Width = 56, Height = 54 }; p.Children.Add(Ui.AppIcon(a.Path, 46).Mid()); p.Children.Add(new Border { Width = 20, Height = 20, CornerRadius = new(10), Background = Ui.B(Color.Parse("#C93B28")), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, Child = Ui.Icon("wifi-off", 11, Brushes.White, 2.6).Mid() }); r.Children.Add(p); }
        return r.Mid();
    }
    static Control WheelArt() => Ui.Row(38, Side("mouse", "arrow-down", "Wheel down, page down"), Side("touchpad", "arrow-up", "Fingers up, page down")).Mid();
    static Control Side(string a, string b, string t) => Ui.Col(9, Ui.Row(12, Ui.Icon(a, 40, null, 1.3), Ui.Icon(b, 20, Ui.B(Ui.Brand), 2.6)).Mid(), Ui.Note(t));
    static Control BarArt()
    {
        var bar = TextBar.View(Prefs.Now.Buttons.Where(b => b.On && b.Kind != Act.Link).ToList(), _ => { }, true, out _); bar.IsHitTestVisible = false; bar.Margin = new(12, 12, 12, 2);
        var words = Ui.Row(0, Ui.T("Meet at the ", 16), new Border { Background = Ui.B(Ui.Brand, .35), Child = Ui.T("old harbor market", 16) }, Ui.T(" at noon.", 16)); words.HorizontalAlignment = HorizontalAlignment.Center;
        return new Viewbox { StretchDirection = StretchDirection.DownOnly, Child = Ui.Col(0, bar, words) }.Mid();
    }

    Control WindowsPage()
    {
        var P = Prefs.Now; var desk = new DeskScene(true) { Margin = new(20) };
        Control Way(string icon, string t) => Ui.Row(11, new Border { Width = 28, Height = 28, CornerRadius = new(14), Background = Ui.B(Ui.Brand, .15), Child = Ui.Icon(icon, 14, Ui.B(Ui.Brand), 2.8).Mid() }, Ui.T(t));
        var ways = Ui.Box(new Border { Padding = new(16), Child = Ui.Col(10, Way("arrow-up", "Maximize"), Way("arrow-left", "Left half"), Way("arrow-right", "Right half"), Way("arrow-corner", "A corner"), Way("arrow-down", P.DownMinimizes ? "Minimize" : "Put back where it was"), Ui.Note("Two fingers, cursor on the title bar")) });
        var top = new Grid { ColumnDefinitions = new("*,16,250") }; top.Children.Add(Ui.Stage(desk, 250)); Grid.SetColumn(ways, 2); top.Children.Add(ways);
        var gapText = Ui.T($"{P.Gap:0} px", 12, c: Ui.B(Ui.Soft)); gapText.Width = 40; var gap = new Slider { Minimum = 0, Maximum = 24, TickFrequency = 2, IsSnapToTickEnabled = true, Value = P.Gap, Width = 160 }; AutomationProperties.SetName(gap, "Space around windows");
        gap.ValueChanged += (_, _) => { gapText.Text = $"{gap.Value:0} px"; Set(p => p.Gap = gap.Value); };
        var keys = new Grid { ColumnDefinitions = new("*,8,*"), Margin = new(8, 0, 8, 10) }; int i = 0;
        foreach (var k in Input.Shortcuts)
        {
            if (i % 2 == 0) keys.RowDefinitions.Add(new(GridLength.Auto));
            bool taken = Input.Taken.Contains(k.Spot);
            var c = new Border { CornerRadius = new(6), Padding = new(9, 7), Background = Brushes.Transparent, Child = Ui.Split(Ui.Row(10, new SpotIcon(k.Spot), Ui.T(k.Spot.Label(), 12.5)), Ui.T(taken ? "Not available" : Input.Keys(k.Spot), 12, FontWeight.Medium, Ui.B(Ui.Soft))) };
            c.PointerEntered += (_, _) => { c.Background = Ui.B(Ui.Brand, .14); desk.Hold = k.Spot; }; c.PointerExited += (_, _) => { c.Background = Brushes.Transparent; desk.Hold = null; };
            Grid.SetColumn(c, i % 2 * 2); Grid.SetRow(c, i / 2); keys.Children.Add(c); i++;
        }
        var all = Ui.Col(16, Head("Windows", "Swipe a title bar with two fingers, or use the keyboard."), top,
            Ui.CardOf(Ui.Option("Swipe on title bars", null, P.SwipeOn, v => Set(p => p.SwipeOn = v)),
                Ui.Line2("Swiping down", null, Ui.Pick("Swiping down", ["Puts it back", "Minimizes it"], P.DownMinimizes ? 1 : 0, n => Set(p => p.DownMinimizes = n == 1, true))),
                Ui.Option("The mouse wheel works on title bars too", "Up maximizes, down puts it back", P.WheelOnBar, v => Set(p => p.WheelOnBar = v)),
                Ui.Option("Resize neighbors together", "Drag the line between two windows. Hold Alt to size just one", P.SeamOn, v => Set(p => p.SeamOn = v)),
                Ui.Option("Offer a window for the other half", "After one window takes a half, pick what goes beside it", P.PickerOn, v => Set(p => p.PickerOn = v)),
                Ui.Line2("Space around windows", null, Ui.Row(8, gap, gapText))),
            Ui.Box(Ui.Col(0, Ui.Option("Keyboard shortcuts", null, P.HotkeysOn, v => Set(p => p.HotkeysOn = v)), keys)),
            Ui.Note("Dragging a window to a screen edge is built into Windows and keeps working. Apps running as administrator can't be moved."));
        return all;
    }

    Control MousePage()
    {
        var all = Ui.Col(16, Head("Mouse", "A mouse wheel turns the usual way, whatever your touchpad does."), Ui.Stage(WheelArt(), 180));
        if (!Program.Headless) Task.Run(Wheel.Reversed).ContinueWith(t => Dispatcher.UIThread.Post(() => { if (t.Result != _reversed) { _reversed = t.Result; if (_page == "Mouse") Refresh(); } }));
        if (Wheel.AllReversed && Prefs.Now.MouseOn) all.Children.Add(Ui.Notice("alert", "Windows is set to scroll every mouse backward. Under Scrolling direction, choose “Down motion scrolls down”.", Ui.Warn, "Open settings", () => Launch("ms-settings:mousetouchpad")));
        else if (_reversed > 0 && Prefs.Now.MouseOn) all.Children.Add(Ui.Notice("alert", _reversed == 1 ? "One mouse on this PC is set to scroll backward." : $"{_reversed} mice on this PC are set to scroll backward.", Ui.Warn, "Fix it", async () => { if (await Wheel.AskFix()) { _reversed = 0; Refresh(); } }));
        else all.Children.Add(Ui.Notice("info", "Every mouse on this PC already turns the usual way.", Ui.Brand));
        int now = Pointer.Speed; var fast = Ui.T(now == 10 ? "Normal" : now.ToString(), 12, c: Ui.B(Ui.Soft)); fast.Width = 52; var slide = new Slider { Minimum = 1, Maximum = 20, TickFrequency = 1, IsSnapToTickEnabled = true, Value = now, Width = 190 }; AutomationProperties.SetName(slide, "Pointer speed");
        slide.ValueChanged += (_, _) => { int v = (int)Math.Round(slide.Value); fast.Text = v == 10 ? "Normal" : v.ToString(); Pointer.Speed = v; };
        all.Children.Add(Ui.CardOf(Ui.Line2("Pointer speed", "The same setting as in Windows, so it stays when Deskhand is closed", Ui.Row(10, slide, fast)), Ui.Option("Smooth scrolling", "The page glides instead of jumping with each step of the wheel", Prefs.Now.SmoothOn, v => Set(p => p.SmoothOn = v))));
        all.Children.Add(Ui.CardOf(Ui.Line2("Touchpad direction", "Windows keeps this apart from the mouse, under Scroll & zoom", Ui.Push("Open touchpad settings", () => Launch("ms-settings:devices-touchpad")))));
        all.Children.Add(Ui.Note("After a fix, unplug the mouse and plug it back in, or turn its Bluetooth off and on."));
        return all;
    }
    static void Launch(string uri) { try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(uri) { UseShellExecute = true }); } catch (Exception e) { Program.Log(uri + ": " + e.Message); } }

    Control TextPage()
    {
        var P = Prefs.Now; var rows = new List<Control>();
        for (int i = 0; i < P.Buttons.Count; i++)
        {
            var b = P.Buttons[i]; int at = i;
            var note = b.Kind switch { Act.Link => "Only when the selection is a web address", Act.Cut or Act.Paste or Act.Upper or Act.Lower or Act.Title => "Only where you can type", Act.Url => b.Value, _ => null };
            var words = Ui.Col(1, Ui.T(b.Name)); if (note != null) { var n = Ui.T(note, 11.5, c: Ui.B(Ui.Soft)); n.TextTrimming = TextTrimming.CharacterEllipsis; words.Children.Add(n); }
            var left = new Grid { ColumnDefinitions = new("Auto,*") }; left.Children.Add(Ui.Icon(b.Icon, 16, Ui.B(b.On ? Ui.Brand : Ui.Soft))); words.Margin = new(14, 0, 0, 0); Grid.SetColumn(words, 1); left.Children.Add(words);
            Button Move(string icon, int by) { bool ok = at + by >= 0 && at + by < P.Buttons.Count; var m = Ui.Plain(Ui.Icon(icon, 14, Ui.B(Ui.Soft), 2.4), $"Move {b.Name} {icon}", () => Set(p => (p.Buttons[at], p.Buttons[at + by]) = (p.Buttons[at + by], p.Buttons[at]), true)); m.Width = m.Height = 26; m.IsEnabled = ok; m.Opacity = ok ? 1 : .25; return m; }
            var right = Ui.Row(4); if (b.Kind == Act.Url) { var e = Ui.Push("Edit", () => Edit(b)); e.Height = 26; e.Padding = new(10, 0); right.Children.Add(e); }
            right.Children.Add(Move("up", -1)); right.Children.Add(Move("down", 1)); right.Children.Add(Ui.Switch(b.Name, b.On, v => Set(_ => b.On = v, true)));
            rows.Add(new Border { Padding = new(16, 8), Child = Ui.Split(left, right) });
        }
        return Ui.Col(16, Head("Text bar", "Select text in any app and a small bar appears next to it."), Ui.Stage(BarArt(), 150),
            Ui.Split(Ui.T("Buttons", 13, FontWeight.SemiBold), Ui.Push("New button", () => Edit(new BarButton { Custom = true }), icon: "plus")), Ui.CardOf([.. rows]),
            Ui.T("Never show it in", 13, FontWeight.SemiBold), AppList(P.BarSkips, "It shows in every app. Password fields are always skipped."));
    }
    Control AppList(List<AppRef> list, string empty)
    {
        var rows = new List<Control>();
        if (list.Count == 0) rows.Add(new Border { Padding = new(16), Child = Ui.Note(empty) });
        foreach (var a in list) { var x = Ui.Plain(Ui.Icon("x", 14, Ui.B(Ui.Soft), 2.4), "Remove " + a.Name, () => Set(_ => list.Remove(a), true)); x.Width = x.Height = 28; rows.Add(new Border { Padding = new(14, 7), Child = Ui.Split(Ui.Row(11, Ui.AppIcon(a.Path, 26), Ui.T(a.Name)), x) }); }
        var add = AddApp("Add app", a => Set(_ => { if (!list.Any(o => o.Same(a))) list.Add(a); }, true)); add.HorizontalAlignment = HorizontalAlignment.Left; add.Margin = new(12); rows.Add(add);
        return Ui.CardOf([.. rows]);
    }
    Button AddApp(string text, Action<AppRef> add)
    {
        Button b = null!;
        b = Ui.Push(text, () =>
        {
            var m = new MenuFlyout();
            foreach (var a in Traffic.Running()) { var i = new MenuItem { Header = a.Name, Icon = Ui.AppIcon(a.Path, 16) }; i.Click += (_, _) => add(a); m.Items.Add(i); }
            if (m.Items.Count > 0) m.Items.Add(new Separator());
            var f = new MenuItem { Header = "Choose a program…" }; f.Click += async (_, _) => { foreach (var x in await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions { AllowMultiple = true, FileTypeFilter = [new("Programs") { Patterns = ["*.exe"] }] })) if (x.TryGetLocalPath() is { } p) add(Traffic.Name(p)); }; m.Items.Add(f);
            m.ShowAt(b);
        }, icon: "plus");
        return b;
    }

    internal Window Edit(BarButton b)
    {
        bool exists = Prefs.Now.Buttons.Contains(b); string icon = b.Icon;
        var name = new TextBox { Text = b.Name, PlaceholderText = "YouTube" }; var url = new TextBox { Text = b.Value, PlaceholderText = "https://www.youtube.com/results?search_query={text}" };
        AutomationProperties.SetName(name, "Name"); AutomationProperties.SetName(url, "Web address");
        var w = new Window { Title = exists ? "Edit button" : "New button", Width = 480, SizeToContent = SizeToContent.Height, CanResize = false, WindowStartupLocation = WindowStartupLocation.CenterOwner, Background = Ui.B(Ui.Page), Icon = Icon, ShowInTaskbar = false };
        var icons = new WrapPanel();
        void Icons() { icons.Children.Clear(); foreach (var n in Ui.ButtonIcons) { var k = Ui.Plain(Ui.Icon(n, 17, n == icon ? Brushes.White : null), "Icon " + n, () => { icon = n; Icons(); }); k.Width = 34; k.Height = 34; k.Margin = new(0, 0, 3, 3); k.CornerRadius = new(6); k.Background = n == icon ? Ui.B(Ui.Deep) : Ui.B(Ui.Line, .6); icons.Children.Add(k); } }
        Icons();
        var save = Ui.Push(exists ? "Save" : "Add button", () => { w.Close(); Set(p => { b.Name = name.Text!.Trim(); b.Value = url.Text!.Trim(); b.Icon = icon; if (!exists) p.Buttons.Add(b); }, true); }, true); save.IsDefault = true;
        void Check() { save.IsEnabled = !string.IsNullOrWhiteSpace(name.Text) && Bar.Address(url.Text ?? "", "test") != null; save.Opacity = save.IsEnabled ? 1 : .45; }
        name.TextChanged += (_, _) => Check(); url.TextChanged += (_, _) => Check(); Check();
        var cancel = Ui.Push("Cancel", w.Close); cancel.IsCancel = true; var buttons = Ui.Row(8, cancel, save); Control del = new Panel(); if (exists && b.Custom) { del = Ui.Push("Delete", () => { w.Close(); Set(p => p.Buttons.Remove(b), true); }); del.HorizontalAlignment = HorizontalAlignment.Left; }
        w.Content = new Border { Padding = new(22), Child = Ui.Col(16, Ui.Col(5, Ui.T("Name", 12, FontWeight.Medium), name), Ui.Col(5, Ui.T("Web address", 12, FontWeight.Medium), url, Ui.Note("{text} is replaced by what you selected.")), icons, Ui.Split(del, buttons)) };
        if (Program.Headless) w.Show(); else w.ShowDialog(this);
        return w;
    }

    // ---- Internet ----
    static bool Off(AppRef a) => Prefs.Now.Blocked.Any(b => b.Same(a));
    void Flip(AppRef a) { bool off = Off(a); _ = ApplyNet(p => { if (off) p.Blocked.RemoveAll(b => b.Same(a)); else p.Blocked.Add(a); }); }
    /// <summary>Changes the list, then the firewall. If Windows says no, the list goes back, so the page never claims a block that isn't there.</summary>
    async Task ApplyNet(Action<Prefs>? change)
    {
        if (_netBusy) return;
        _netBusy = true; var before = Prefs.Now.Blocked.ToList(); bool on = Prefs.Now.NetOn;
        if (change != null) Set(change);
        _netTrouble = null; FillNet();
        if (OperatingSystem.IsWindows())
        {
            _netTrouble = await Task.Run(Net.Apply);
            if (_netTrouble != null) Set(p => { p.Blocked = before; if (change == null) p.NetOn = !on; });
            else _stale = false;
        }
        _netBusy = false; if (_page is "Internet" or "Overview") Refresh();
    }
    Control NetPage()
    {
        var P = Prefs.Now; var top = Ui.Col(12, Head("Internet", "See what's online. Cut an app off, or let it back on."));
        if (_netTrouble != null) top.Children.Add(Ui.Notice("alert", _netTrouble, Ui.Warn));
        else if (_fwOff && P.NetOn && P.Blocked.Count > 0) top.Children.Add(Ui.Notice("alert", "Windows Firewall is off, so nothing is really blocked.", Ui.Warn, "Open settings", () => Launch("windowsdefender://network/")));
        else if (_stale) top.Children.Add(Ui.Notice("info", "A blocked app was updated, so its block needs renewing.", Ui.Warn, "Renew", () => _ = ApplyNet(null)));
        else if (!P.NetOn) top.Children.Add(Ui.Notice("globe", "Blocking is off. Every app can use the internet.", Ui.Warn));
        else if (P.Blocked.Count == 0) top.Children.Add(Ui.Notice("info", "Windows asks for permission the first time you block an app. Blocks stay in place even when Deskhand is closed.", Ui.Brand));
        if (!Program.Headless && OperatingSystem.IsWindows()) Task.Run(() => (!Net.FirewallOn, Net.Active() is { } have && !have.SetEquals(Net.Wanted(Prefs.Now).Select(r => r.Path)))).ContinueWith(t => Dispatcher.UIThread.Post(() => { if (t.IsCompletedSuccessfully && !_netBusy && (_fwOff, _stale) != t.Result) { (_fwOff, _stale) = t.Result; if (_page == "Internet") Refresh(); } }));
        var views = Ui.Row(0); foreach (var (t, asList) in new[] { ("Map", false), ("Connections", true) })
        { bool at = P.NetList == asList; var v = Ui.Plain(Ui.T(t, 12.5, at ? FontWeight.SemiBold : FontWeight.Normal, at ? Brushes.White : Ui.B(Ui.Text)), "Show " + t.ToLower(), () => Set(p => p.NetList = asList, true)); v.Height = 30; v.Padding = new(16, 0); v.CornerRadius = new(6); v.Background = at ? Ui.B(Ui.Deep) : Brushes.Transparent; views.Children.Add(v); }
        top.Children.Add(new Border { Background = Ui.B(Ui.Line, .6), CornerRadius = new(6), HorizontalAlignment = HorizontalAlignment.Left, Child = views });
        if (P.NetList) return LinksView(top);
        _map = new NetMap(Flip); _speed = new SpeedChart { Height = 48 }; _downText = Ui.T("", 11.5, FontWeight.Medium, Ui.B(Ui.Brand)); _upText = Ui.T("", 11.5, FontWeight.Medium, Ui.B(Ui.Warn));
        var labels = Ui.Row(14, _downText, _upText); labels.Margin = new(14, 0, 0, 2);
        var left = new Grid { RowDefinitions = new("*,Auto,Auto") }; left.Children.Add(_map); Grid.SetRow(labels, 1); left.Children.Add(labels); Grid.SetRow(_speed, 2); left.Children.Add(_speed);
        var find = new TextBox { Text = _find, PlaceholderText = "Find an app", BorderThickness = new(0), Background = Brushes.Transparent, FontSize = 13 }; AutomationProperties.SetName(find, "Find an app"); find.TextChanged += (_, _) => { _find = find.Text ?? ""; FillNet(); };
        var searchRow = new Grid { ColumnDefinitions = new("Auto,*"), Margin = new(12, 3, 4, 3) }; searchRow.Children.Add(Ui.Icon("search", 14, Ui.B(Ui.Soft))); Grid.SetColumn(find, 1); searchRow.Children.Add(find);
        _netList = new StackPanel(); var add = AddApp("Block an app", a => { if (!Off(a)) Flip(a); }); add.Margin = new(10); add.HorizontalAlignment = HorizontalAlignment.Left;
        var list = new DockPanel(); DockPanel.SetDock(searchRow, Dock.Top); DockPanel.SetDock(add, Dock.Bottom); list.Children.Add(searchRow); list.Children.Add(add); list.Children.Add(new Border { BorderBrush = Ui.B(Ui.Line), BorderThickness = new(0, 1), Child = new ScrollViewer { Content = _netList } });
        var g = new Grid { ColumnDefinitions = new("*,14,262") }; g.Children.Add(new Border { Background = Ui.B(Ui.Scene), CornerRadius = new(8), ClipToBounds = true, Child = left }); var card = Ui.Box(list); Grid.SetColumn(card, 2); g.Children.Add(card);
        var all = new Grid { RowDefinitions = new("Auto,*"), Margin = new(24, 24, 24, 20) }; g.Margin = new(0, 14, 0, 0); all.Children.Add(top); Grid.SetRow(g, 1); all.Children.Add(g);
        FillNet();
        return all;
    }
    Control LinksView(Control top)
    {
        _links = new LinkList(Flip) { Find = _find }; _linkCount = Ui.T("", 12, c: Ui.B(Ui.Soft)); _links.Filled += () => _linkCount.Text = _links.Count == 1 ? "1 connection" : _links.Count + " connections";
        var find = new TextBox { Text = _find, PlaceholderText = "Find an app, address or port", BorderThickness = new(0), Background = Brushes.Transparent, FontSize = 13 }; AutomationProperties.SetName(find, "Find a connection"); find.TextChanged += (_, _) => { _find = _links.Find = find.Text ?? ""; _links.Fill(); };
        Control Tick(string name, string tip, bool on, Action<Prefs, bool> set) { var s = Ui.Switch(name, on, v => { Set(p => set(p, v)); _links.Fill(); }, .8); var r = Ui.Row(7, Ui.T(name, 12.5), s); ToolTip.SetTip(r, tip); return r; }
        var bar = new Grid { ColumnDefinitions = new("Auto,*,Auto"), Margin = new(14, 4) }; bar.Children.Add(Ui.Icon("search", 14, Ui.B(Ui.Soft))); Grid.SetColumn(find, 1); bar.Children.Add(find);
        var right = Ui.Row(16, _linkCount, Tick("Names", "Asks your name server which name belongs to each address", Prefs.Now.NetNames, (p, v) => p.NetNames = v), Tick("Waiting ports", "Also shows ports that programs keep open for others to connect to", Prefs.Now.NetWaiting, (p, v) => p.NetWaiting = v)); Grid.SetColumn(right, 2); bar.Children.Add(right);
        var box = new DockPanel(); var strip = new Border { Child = bar, BorderBrush = Ui.B(Ui.Line), BorderThickness = new(0, 0, 0, 1) }; DockPanel.SetDock(strip, Dock.Top); box.Children.Add(strip); box.Children.Add(_links);
        var card = Ui.Box(box); card.Margin = new(0, 14, 0, 0); Grid.SetRow(card, 1);
        var all = new Grid { RowDefinitions = new("Auto,*"), Margin = new(24, 24, 24, 20) }; all.Children.Add(top); all.Children.Add(card);
        _links.Fill();
        return all;
    }
    List<AppRef> _running = []; long _ranAt = -99999; string _shown = "";
    void FillNet()
    {
        _links?.Fill();
        if (_map == null || _netList == null) return;
        var P = Prefs.Now; var seen = Traffic.Apps;
        var map = P.Blocked.Concat(seen.Values.Where(e => !Off(e.App)).OrderByDescending(e => e.Total).Select(e => e.App)).Take(18).OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase);
        _map.Set(map.Select(a => (a, P.NetOn && Off(a), seen.TryGetValue(a.Id, out var e) ? e.Links : 0)).ToList());
        (double Down, double Up) last; lock (Traffic.History) last = Traffic.History[^1];
        _downText!.Text = $"↓ {Traffic.Rate(last.Down)} down"; _upText!.Text = $"↑ {Traffic.Rate(last.Up)} up"; _speed!.InvalidateVisual();
        if (Environment.TickCount64 - _ranAt > 5000) { _ranAt = Environment.TickCount64; _running = Traffic.Running(); }
        var apps = P.Blocked.Concat(seen.Values.Select(e => e.App)).Concat(_running).DistinctBy(a => a.Id).Where(a => a.Name.Contains(_find.Trim(), StringComparison.CurrentCultureIgnoreCase)).OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
        string N(AppRef a) => Off(a) ? "Blocked" : seen.TryGetValue(a.Id, out var e) && e.Links > 0 ? e.Links == 1 ? "1 connection" : e.Links + " connections" : "";
        var key = string.Join("|", apps.Select(a => a.Id + N(a))) + _netBusy + Ui.Dark;
        if (key == _shown && _netList.Children.Count > 0) return; // nothing changed: don't pull the list out from under the cursor
        _shown = key; _netList.Children.Clear();
        foreach (var a in apps)
        {
            bool off = Off(a); var n = N(a); var name = Ui.T(a.Name, 12.5, FontWeight.Medium); name.TextTrimming = TextTrimming.CharacterEllipsis; var words = Ui.Col(1, name); if (n != "") words.Children.Add(Ui.T(n, 11, c: Ui.B(off ? Ui.Stop : Ui.Soft)));
            var l = new Grid { ColumnDefinitions = new("Auto,*") }; l.Children.Add(Ui.AppIcon(a.Path, 26)); words.Margin = new(10, 0, 0, 0); words.VerticalAlignment = VerticalAlignment.Center; Grid.SetColumn(words, 1); l.Children.Add(words);
            var s = Ui.Switch(a.Name + " may use the internet", !off, _ => Flip(a), .85); s.IsEnabled = !_netBusy;
            _netList.Children.Add(new Border { Height = 44, Padding = new(12, 0), Child = Ui.Split(l, s, 8) });
        }
    }

    Control GeneralPage()
    {
        var P = Prefs.Now; var quit = Ui.Push("Quit Deskhand", () => (Application.Current?.ApplicationLifetime as Avalonia.Controls.ApplicationLifetimes.IClassicDesktopStyleApplicationLifetime)?.Shutdown());
        return Ui.Col(16, Head("General", null), Ui.CardOf(Ui.Option("Open when I sign in", null, StartUp.On, StartUp.Set), Ui.Option("Show an icon by the clock", P.Tray ? null : "Open Deskhand again to see this window", P.Tray, v => Set(p => p.Tray = v, true))),
            Ui.Split(Ui.Note("Deskhand " + Program.Version), quit));
    }
}
