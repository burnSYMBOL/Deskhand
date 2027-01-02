using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform;
using Avalonia.Platform.Storage;
using Avalonia.Styling;
using Avalonia.Threading;

namespace Deskhand;

public sealed partial class MainWindow : Window
{
    internal static readonly (string Name, Func<Prefs, bool> Get, Action<Prefs, bool> Set)[] Features =
        [("Windows", p => p.SnapOn, (p, v) => p.SnapOn = v), ("Mouse", p => p.MouseOn, (p, v) => p.MouseOn = v), ("Text bar", p => p.BarOn, (p, v) => p.BarOn = v), ("Internet", p => p.NetOn, (p, v) => p.NetOn = v)];
    static readonly (string Name, string Icon)[] Pages = [("Overview", "grid"), ("Windows", "columns"), ("Mouse", "mouse"), ("Text bar", "cursor"), ("Internet", "globe"), ("Night light", "moon"), ("Sound", "speaker"), ("Camera & mic", "camera"), ("Keep awake", "cup"), ("Battery", "battery"), ("Startup", "bolt"), ("General", "gear")];
    string _page = "Overview"; double _scroll; string? _netTrouble; bool _netBusy; readonly DispatcherTimer _tick;
    NetMap? _map; LinkList? _links; TextBlock? _linkCount; SpeedChart? _speed; TextBlock? _downText, _upText; StackPanel? _netList; string _find = ""; int _reversed; bool _stale, _looking; bool _fwOff;

    public MainWindow()
    {
        Title = "Deskhand"; Width = 1000; Height = 720; MinWidth = 860; MinHeight = 580; WindowStartupLocation = WindowStartupLocation.CenterScreen;
        try { Icon = new WindowIcon(AssetLoader.Open(new Uri("avares://Deskhand/app.ico"))); } catch { }
        _tick = new() { Interval = TimeSpan.FromSeconds(1) }; _tick.Tick += async (_, _) => { if (!_looking && _page == "Internet" && WindowState != WindowState.Minimized && OperatingSystem.IsWindows()) { if (Prefs.Now.NetData) { if (++_dataTicks % 60 == 0) LoadData(); return; } if (Prefs.Now.NetLog) { await ReadLog(); return; } _looking = true; try { await Task.Run(() => { if (Prefs.Now.NetList) Links.Look(); else Traffic.Look(); }); } catch (Exception e) { Program.Log("Connections: " + e.Message); _tick.Stop(); } finally { _looking = false; } FillNet(); } };
        ActualThemeVariantChanged += (_, _) => Refresh();
        Opened += (_, _) => { Refresh(); GadgetLook(); }; Closed += (_, _) => { _tick.Stop(); _watch.Stop(); }; _watch.Tick += (_, _) => { if (WindowState != WindowState.Minimized) { if (_page == "Battery") BatteryLook(); else if (_page == "Sound") SoundLook(); else if (_page == "Camera & mic") SpyLook(); else Look(); } };
        Activated += (_, _) => { if (_page == "Mouse") Refresh(); }; // back from Windows' settings
        AddHandler(KeyDownEvent, KeyPressed, RoutingStrategies.Tunnel); AddHandler(KeyUpEvent, KeyLetGo, RoutingStrategies.Tunnel);
        Deactivated += (_, _) => { if (_rec != null) { StopRecording(); Refresh(); } }; Closed += (_, _) => { StopRecording(); Input.TakenChanged -= KeysMoved; }; Input.TakenChanged += KeysMoved; Updater.Changed += Updated; Closed += (_, _) => Updater.Changed -= Updated;
        Refresh();
    }
    /// <summary>News from the main program.</summary>
    internal void Heard(Facts f) { if (f.Trouble != null) _netTrouble = f.Trouble; if (_page == "Keep awake" || _page == "Windows" && _note != f.LayoutNote || _page == "Battery" && _saverNo != f.SaverTrouble) Refresh(); _saverNo = f.SaverTrouble; _note = f.LayoutNote; if (_page != "Internet" || _netBusy) return; if (f.Trouble != null) Refresh(); else FillNet(); }
    string? _note, _saverNo;
    void KeysMoved() => Dispatcher.UIThread.Post(() => { if (_page is "Windows" or "Night light" && _rec == null) Refresh(); });
    public void Go(string page) { if (page == "Startup") { _items = null; _startTrouble = null; } StopRecording(); _recTrouble = null; _swap = null; _gone = null; _page = page; _scroll = 0; Refresh(); }

    public void Refresh()
    {
        Ui.Dark = ActualThemeVariant == ThemeVariant.Dark; Background = Ui.B(Ui.Page);
        _map = null; _links = null; _speed = null; _netList = null; _logLeft = null; _useRows = null; _batPercent = null; _soundBox = null; _spyBox = null; _dataRows = null; _gadgetRows = null;
        _tick.IsEnabled = _page == "Internet" && Prefs.Now.Welcomed && !Program.Headless; // the only page with something to follow
        if (Installed.Offer(Prefs.Now)) { Content = InstallPage(); return; }
        if (!Prefs.Now.Welcomed) { Content = Welcome(); return; }
        Control body = _page switch { "Windows" => WindowsPage(), "Mouse" => MousePage(), "Text bar" => TextPage(), "Internet" => NetPage(), "Keep awake" => AwakePage(), "Battery" => BatteryPage(), "Night light" => NightPage(), "Sound" => SoundPage(), "Camera & mic" => SpyPage(), "Startup" => StartupPage(), "General" => GeneralPage(), _ => Overview() };
        _watch.IsEnabled = (_page == "Startup" && _tab == 1 || _page is "Battery" or "Sound" or "Camera & mic") && !Program.Headless;
        if (_page is not ("Internet" or "Startup"))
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
            if (name == "Battery" && Battery.Read() == null && _gadgets.Count == 0) continue; bool on = name == _page; var fg = on ? Brushes.White : Ui.B(Ui.Text); var f = Features.FirstOrDefault(x => x.Name == name);
            var right = f.Get != null && !f.Get(Prefs.Now) ? Ui.T("Off", 11, c: on ? Ui.B(Colors.White, .85) : Ui.B(Ui.Soft)) : null;
            var b = Ui.Plain(Ui.Split(Ui.Row(11, Ui.Icon(icon, 16, fg, 1.8), Ui.T(name, 13, on ? FontWeight.SemiBold : FontWeight.Normal, fg)), right), name, () => Go(name));
            b.HorizontalContentAlignment = HorizontalAlignment.Stretch; b.HorizontalAlignment = HorizontalAlignment.Stretch; b.Height = 34; b.Padding = new(11, 0); b.CornerRadius = new(6); b.Background = on ? Ui.B(Ui.Deep) : Brushes.Transparent;
            if (!on) { b.PointerEntered += (_, _) => b.Background = Ui.B(Ui.Line, .8); b.PointerExited += (_, _) => b.Background = Brushes.Transparent; }
            if (name is "Windows" or "Night light" or "Startup") b.Margin = new(0, 10, 0, 0);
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
        var bar = TextBar.View(Prefs.Now.Buttons.Where(b => b.On && b.Kind != Act.Link).ToList(), _ => { }, true, out _, Prefs.Now.BarSpell ? ["harbor", "harbour"] : null); bar.IsHitTestVisible = false; bar.Margin = new(12, 12, 12, 2);
        var words = Ui.Row(0, Ui.T("Meet at the old ", 16), new Border { Background = Ui.B(Ui.Brand, .35), Child = Ui.T("harbur", 16) }, Ui.T(" market at noon.", 16)); words.HorizontalAlignment = HorizontalAlignment.Center;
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
        var all = Ui.Col(16, Head("Windows", "Swipe a title bar with two fingers, or use the keyboard."), top,
            Ui.CardOf(Ui.Option("Swipe on title bars", null, P.SwipeOn, v => Set(p => p.SwipeOn = v)),
                Ui.Line2("Swiping down", null, Ui.Pick("Swiping down", ["Puts it back", "Minimizes it"], P.DownMinimizes ? 1 : 0, n => Set(p => p.DownMinimizes = n == 1, true))),
                Ui.Option("The mouse wheel works on title bars too", "Up maximizes, down puts it back", P.WheelOnBar, v => Set(p => p.WheelOnBar = v)),
                Ui.Option("Resize neighbors together", "Drag the line between two windows", P.SeamOn, v => Set(p => p.SeamOn = v)),
                Ui.Line2("Hold this to size just one of them", null, Ui.Pick("Hold this to size just one of them", Enum.GetNames<HeldKey>(), (int)P.SeamKey, n => Set(p => p.SeamKey = (HeldKey)n))),
                Ui.Option("Offer a window for the other half", "After one window takes a half, pick what goes beside it", P.PickerOn, v => Set(p => p.PickerOn = v)),
                Ui.Line2("Space around windows", null, Ui.Row(8, gap, gapText))),
            Ui.T("Saved layouts", 13, FontWeight.SemiBold), LayoutsCard(),
            Ui.T("Always open in the same place", 13, FontWeight.SemiBold), HomesCard(),
            KeysCard(desk),
            Ui.T("Never use it in", 13, FontWeight.SemiBold), AppList(P.SnapSkips, (p, l) => p.SnapSkips = l, "It works in every app. Add one to turn off swipes, shared lines and shortcuts there."),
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
            Ui.CardOf(Ui.Option("Suggest spellings", "Select one misspelled word to see better ones, then click to swap it in. Works offline, and nothing you select leaves this PC.", P.BarSpell, v => Set(p => p.BarSpell = v, true))),
            Ui.T("Never show it in", 13, FontWeight.SemiBold), AppList(P.BarSkips, (p, l) => p.BarSkips = l, "It shows in every app. Password fields are always skipped."));
    }
    Control HomesCard()
    {
        var list = Prefs.Now.Homes; var rows = new List<Control>();
        if (list.Count == 0) rows.Add(new Border { Padding = new(16), Child = Ui.Note("Add an app and pick its place. Its first window goes there whenever you open the app. After that you can move it as you like.") });
        foreach (var h in list)
        {
            var x = Ui.Plain(Ui.Icon("x", 14, Ui.B(Ui.Soft), 2.4), "Open " + h.App.Name + " anywhere", () => Set(p => p.Homes = [.. p.Homes.Where(o => !o.App.Same(h.App))], true)); x.Width = x.Height = 28;
            var where = Ui.Pick("Place for " + h.App.Name, [.. Home.Spots.Select(s => s.Label())], Array.IndexOf(Home.Spots, h.Spot), n => Set(p => p.Homes = [.. p.Homes.Select(o => o.App.Same(h.App) ? o with { Spot = Home.Spots[n] } : o)]));
            rows.Add(new Border { Padding = new(14, 7), Child = Ui.Split(Ui.Row(11, Ui.AppIcon(h.App.Path, 26), Ui.T(h.App.Name)), Ui.Row(8, where, x)) });
        }
        var add = AddApp("Add app", a => Set(p => { if (!p.Homes.Any(o => o.App.Same(a))) p.Homes = [.. p.Homes, new(a, Spot.Left)]; }, true)); AutomationProperties.SetName(add, "Add an app with a place"); add.HorizontalAlignment = HorizontalAlignment.Left; add.Margin = new(12); rows.Add(add);
        return Ui.CardOf([.. rows]);
    }
    Control AppList(List<AppRef> list, Action<Prefs, List<AppRef>> set, string empty)
    {
        var rows = new List<Control>();
        if (list.Count == 0) rows.Add(new Border { Padding = new(16), Child = Ui.Note(empty) });
        foreach (var a in list) { var x = Ui.Plain(Ui.Icon("x", 14, Ui.B(Ui.Soft), 2.4), "Remove " + a.Name, () => Set(p => set(p, [.. list.Where(o => !o.Same(a))]), true)); x.Width = x.Height = 28; rows.Add(new Border { Padding = new(14, 7), Child = Ui.Split(Ui.Row(11, Ui.AppIcon(a.Path, 26), Ui.T(a.Name)), x) }); }
        var add = AddApp("Add app", a => Set(p => { if (!list.Any(o => o.Same(a))) set(p, [.. list, a]); }, true)); add.HorizontalAlignment = HorizontalAlignment.Left; add.Margin = new(12); rows.Add(add);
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
    static bool Off(AppRef a) => Prefs.Now.IsCut(a) || Prefs.Now.Waits(a);
    void Flip(AppRef a) { bool off = Off(a); _ = ApplyNet(p => { if (off) p.Free(a); else p.Block(a); }); }
    /// <summary>Changes the list, then the firewall. If Windows says no, the list goes back, so the page never claims a block that isn't there.</summary>
    async Task ApplyNet(Action<Prefs>? change)
    {
        if (_netBusy) return;
        _netBusy = true; var (before, passes, ask, known, log) = (Prefs.Now.Blocked.ToList(), Prefs.Now.Passes, Prefs.Now.AskOn, Prefs.Now.AskKnown, Prefs.Now.LogOn); bool on = Prefs.Now.NetOn;
        if (change != null) Set(change);
        _netTrouble = null; FillNet();
        if (OperatingSystem.IsWindows())
        {
            _netTrouble = await Task.Run(Net.Apply);
            if (_netTrouble != null) Set(p => { p.Blocked = before; p.Passes = passes; p.AskOn = ask; p.AskKnown = known; p.LogOn = log; if (change == null) p.NetOn = !on; });
            else _stale = false;
        }
        _offerOnce |= _netTrouble == null && (Prefs.Now.AskOn && !ask || Prefs.Now.LogOn && !log); // the moment it matters
        _netBusy = false; if (_page is "Internet" or "Overview") Refresh();
    }
    Control NetPage()
    {
        var P = Prefs.Now; var top = Ui.Col(12, Head("Internet", "See what's online. Cut an app off, or let it back on."));
        if (_netTrouble != null) top.Children.Add(Ui.Notice("alert", _netTrouble, Ui.Warn));
        else if (_fwOff && P.NetOn && P.Blocked.Count > 0) top.Children.Add(Ui.Notice("alert", "Windows Firewall is off, so nothing is really blocked.", Ui.Warn, "Open settings", () => Launch("windowsdefender://network/")));
        else if (_stale) top.Children.Add(Ui.Notice("info", "A blocked app was updated, so its block needs renewing.", Ui.Warn, "Renew", () => _ = ApplyNet(_ => { })));
        else if (_offerOnce && !Once.On && (P.AskOn || P.LogOn)) top.Children.Add(Ui.Notice("info", _onceBusy ? "One moment…" : "Windows will ask for permission each time Deskhand opens.", Ui.Brand, "Ask only once", () => _ = TurnOnce(true)));
        else if (!P.NetOn) top.Children.Add(Ui.Notice("globe", "Blocking is off. Every app can use the internet.", Ui.Warn));
        else if (P.Blocked.Count == 0) top.Children.Add(Ui.Notice("info", "Windows asks for permission the first time you block an app. Blocks stay in place even when Deskhand is closed.", Ui.Brand));
        if (!Program.Headless && OperatingSystem.IsWindows()) Task.Run(() => (!Net.FirewallOn, Net.Active() is { } have && !have.SetEquals(Net.Wanted(Prefs.Now).Select(r => r.Path)))).ContinueWith(t => Dispatcher.UIThread.Post(() => { if (t.IsCompletedSuccessfully && !_netBusy && (_fwOff, _stale) != t.Result) { (_fwOff, _stale) = t.Result; if (_page == "Internet") Refresh(); } }));
        var views = Ui.Row(0); foreach (var (t, asList, asLog, asData) in new[] { ("Map", false, false, false), ("Connections", true, false, false), ("Log", false, true, false), ("Data", false, false, true) })
        { bool at = P.NetList == asList && P.NetLog == asLog && P.NetData == asData; var v = Ui.Plain(Ui.T(t, 12.5, at ? FontWeight.SemiBold : FontWeight.Normal, at ? Brushes.White : Ui.B(Ui.Text)), "Show " + t.ToLower(), () => Set(p => (p.NetList, p.NetLog, p.NetData) = (asList, asLog, asData), true)); v.Height = 30; v.Padding = new(16, 0); v.CornerRadius = new(6); v.Background = at ? Ui.B(Ui.Deep) : Brushes.Transparent; views.Children.Add(v); }
        top.Children.Add(Ui.Split(new Border { Background = Ui.B(Ui.Line, .6), CornerRadius = new(6), HorizontalAlignment = HorizontalAlignment.Left, Child = views }, AskSwitch()));
        if (P.NetData) return DataView(top);
        if (P.NetLog) return LogView(top);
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
        var map = P.Blocked.Concat(seen.Values.Where(e => !P.Blocked.Any(b => b.Same(e.App))).OrderByDescending(e => e.Total).Select(e => e.App)).Take(18).OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase);
        _map.Set(map.Select(a => (a, P.NetOn && Off(a), seen.TryGetValue(a.Id, out var e) ? e.Links : 0)).ToList());
        (double Down, double Up) last; lock (Traffic.History) last = Traffic.History[^1];
        _downText!.Text = $"↓ {Traffic.Rate(last.Down)} down"; _upText!.Text = $"↑ {Traffic.Rate(last.Up)} up"; _speed!.InvalidateVisual();
        if (Environment.TickCount64 - _ranAt > 5000) { _ranAt = Environment.TickCount64; _running = Traffic.Running(); }
        var apps = P.Blocked.Concat(seen.Values.Select(e => e.App)).Concat(_running).DistinctBy(a => a.Id).Where(a => a.Name.Contains(_find.Trim(), StringComparison.CurrentCultureIgnoreCase)).OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
        string N(AppRef a) => P.Waits(a) ? "Waits for your answer" : Off(a) ? "Blocked" : P.PassOf(a) is { } ps ? ps.Text(WindowSide.Facts.Used.GetValueOrDefault(ps.Id)) : seen.TryGetValue(a.Id, out var e) && e.Links > 0 ? e.Links == 1 ? "1 connection" : e.Links + " connections" : "";
        var key = string.Join("|", apps.Select(a => a.Id + N(a))) + _netBusy + Ui.Dark;
        if (key == _shown && _netList.Children.Count > 0) return; // nothing changed: don't pull the list out from under the cursor
        _shown = key; _netList.Children.Clear();
        foreach (var a in apps)
        {
            bool off = Off(a); var n = N(a); var name = Ui.T(a.Name, 12.5, FontWeight.Medium); name.TextTrimming = TextTrimming.CharacterEllipsis; var words = Ui.Col(1, name); if (n != "") words.Children.Add(Ui.T(n, 11, c: Ui.B(off ? Ui.Stop : P.PassOf(a) != null ? Ui.Warn : Ui.Soft)));
            var l = new Grid { ColumnDefinitions = new("Auto,*") }; l.Children.Add(Ui.AppIcon(a.Path, 26)); words.Margin = new(10, 0, 0, 0); words.VerticalAlignment = VerticalAlignment.Center; Grid.SetColumn(words, 1); l.Children.Add(words);
            var s = Ui.Switch(a.Name + " may use the internet", !off, _ => Flip(a), .85); s.IsEnabled = !_netBusy;
            _netList.Children.Add(new Border { Height = 44, Padding = new(12, 0), Child = Ui.Split(l, Clock(a) is { } clock ? Ui.Row(4, clock, s) : s, 8) });
        }
    }

    /// <summary>The menu with ways to let a blocked app online for a while. Null for an app that isn't blocked.</summary>
    Button? Clock(AppRef a)
    {
        var pass = Prefs.Now.PassOf(a); if (!Prefs.Now.IsCut(a) && pass == null) return null;
        Button b = null!;
        b = Ui.Plain(Ui.Icon("clock", 15, Ui.B(pass != null ? Ui.Warn : Ui.Soft), 2), $"Let {a.Name} online for a while", () =>
        {
            var m = new MenuFlyout(); void Add(string t, Action go) { var i = new MenuItem { Header = t }; i.Click += (_, _) => go(); m.Items.Add(i); }
            void Give(Pass.Kind k, int n) => _ = ApplyNet(p => p.Let(Pass.Make(a.Id, k, n)));
            if (pass != null) { Add("Block again now", () => _ = ApplyNet(p => p.Block(a))); m.Items.Add(new Separator()); }
            Add("Online for 15 minutes", () => Give(Pass.Kind.Minutes, 15)); Add("Online for 1 hour", () => Give(Pass.Kind.Minutes, 60)); Add("Online the next time it's open", () => Give(Pass.Kind.Opens, 1)); Add("Online for 10 connections", () => Give(Pass.Kind.Connections, 10));
            Add("Choose how much…", () => HowMuch(a)); m.Items.Add(new Separator()); Add("Always let it online", () => _ = ApplyNet(p => p.Free(a))); m.ShowAt(b);
        });
        b.Width = b.Height = 28; b.IsEnabled = !_netBusy; ToolTip.SetTip(b, "Let it online for a while"); return b;
    }
    internal Window HowMuch(AppRef a, Pass.Kind kind = Pass.Kind.Minutes)
    {
        var w = new Window { Title = "Let " + a.Name + " online", Width = 420, SizeToContent = SizeToContent.Height, CanResize = false, WindowStartupLocation = WindowStartupLocation.CenterOwner, Background = Ui.B(Ui.Page), Icon = Icon, ShowInTaskbar = false };
        var number = new NumericUpDown { Minimum = 1, Maximum = 9999, Increment = 1, FormatString = "0", Width = 150, Value = 30 }; AutomationProperties.SetName(number, "How many"); var note = Ui.Note(""); note.TextWrapping = TextWrapping.Wrap; note.MinHeight = 50;
        void Pick(int n)
        {
            kind = (Pass.Kind)n; number.Value = kind switch { Pass.Kind.Minutes => 30, Pass.Kind.Opens => 3, _ => 25 };
            note.Text = kind switch { Pass.Kind.Minutes => "Blocked again when the time is up, or when you close Deskhand.", Pass.Kind.Opens => "Counts each time you open the app. If it's open now, that's the first. Blocked again when it closes after the last one.", _ => "One page or download can use several, and very short ones may be missed. The first one over the limit ends them all." };
        }
        Pick((int)kind);
        var go = Ui.Push("Let it online", () => { int n = (int)(number.Value ?? 1); w.Close(); _ = ApplyNet(p => p.Let(Pass.Make(a.Id, kind, n))); }, true); go.IsDefault = true; var cancel = Ui.Push("Cancel", w.Close); cancel.IsCancel = true;
        w.Content = new Border { Padding = new(22), Child = Ui.Col(16, Ui.Row(11, Ui.AppIcon(a.Path, 30), Ui.T($"Let {a.Name} online for", 15, FontWeight.SemiBold)), Ui.Row(10, number, Ui.Pick("What to count", ["minutes", "opens", "connections"], (int)kind, Pick)), note, Ui.Split(new Panel(), Ui.Row(8, cancel, go))) };
        if (Program.Headless) w.Show(); else w.ShowDialog(this);
        return w;
    }

    // ---- One file with every setting ----
    (Prefs Settings, bool Login)? _before; string? _fileTrouble;
    async Task SaveFile()
    {
        try { if (await StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions { SuggestedFileName = "Deskhand settings.json", DefaultExtension = "json" }) is { } f) { await using var s = await f.OpenWriteAsync(); s.SetLength(0); await using var t = new StreamWriter(s); await t.WriteAsync(Backup.Write(Prefs.Now, StartUp.On)); } _fileTrouble = null; }
        catch (Exception e) { _fileTrouble = "The settings could not be saved: " + e.Message; }
        Refresh();
    }
    async Task RestoreFile()
    {
        try
        {
            if ((await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions { FileTypeFilter = [new("Deskhand settings") { Patterns = ["*.json"] }] })).FirstOrDefault() is not { } f) return;
            string text; await using (var s = await f.OpenReadAsync()) { if (s.Length > 5_000_000) { _fileTrouble = "That file doesn't hold Deskhand settings."; Refresh(); return; } using var r = new StreamReader(s); text = await r.ReadToEndAsync(); }
            await Restore(text);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { _fileTrouble = "The file could not be read: " + e.Message; Refresh(); }
    }
    internal async Task Restore(string text)
    {
        var (p, login, no) = Backup.Read(text); _fileTrouble = no;
        if (p != null) { _before = (Prefs.Parse(Prefs.Now.Text()), StartUp.On); await Put(p, login); }
        Refresh();
    }
    async Task Put(Prefs p, bool login)
    {
        var (blocked, on, ask, known) = (Prefs.Now.Blocked, Prefs.Now.NetOn, Prefs.Now.AskOn, Prefs.Now.AskKnown);
        if (p.AskOn && p.AskKnown.Count == 0) p.AskKnown = await Task.Run(Newcomer.Present); // the programs on this PC, not on the one the file came from
        Prefs.Take(p); if (login != StartUp.On) StartUp.Set(login);
        if (OperatingSystem.IsWindows()) { _netBusy = true; var no = await Task.Run(Net.Apply); _netBusy = false; if (no != null) { _fileTrouble = "Everything was restored except which apps are blocked, asking about new apps and the log. " + no; Set(x => { x.Blocked = blocked; x.AskOn = ask; x.AskKnown = known; x.NetOn = on; x.LogOn = false; }); } }
    }

    Control GeneralPage()
    {
        var P = Prefs.Now; var quit = Ui.Push("Quit Deskhand", App.Quit);
        var file = Ui.Col(0, Ui.Line2("Your settings", "Lists, shortcuts, buttons and everything else, in one file", Ui.Row(8, Ui.Push("Save…", () => _ = SaveFile()), Ui.Push("Restore…", () => _ = RestoreFile()))));
        if (_fileTrouble != null) file.Children.Add(In(Ui.Notice("alert", _fileTrouble, Ui.Warn)));
        if (_before is { } b) file.Children.Add(In(Ui.Notice("info", "Your settings were restored.", Ui.Brand, "Undo", async () => { _before = null; _fileTrouble = null; await Put(b.Settings, b.Login); Refresh(); })));
        static Control In(Control c) { c.Margin = new(12, 0, 12, 12); return c; }
        return Ui.Col(16, [Head("General", null), Ui.CardOf([Ui.Option("Open when I sign in", null, StartUp.On, StartUp.Set), FacesCard(), CloseRow(), .. InstallRow(), .. OnceSwitch()]),
            .. OnceTrouble(),
            UpdateCard(),
            Ui.CardOf(Ui.Line2("Accent color", "Also the button you point at in the text bar", AccentPicker())),
            Ui.CardOf(file),
            Ui.Split(Ui.Row(14, Ui.Note("Deskhand " + Program.Version), Credit()), quit)]);
    }
    string? _onceTrouble; bool _onceBusy, _offerOnce;
    Control[] OnceSwitch()
    {
        if (!OperatingSystem.IsWindows() && !Program.Headless) return [];
        var o = Ui.Option("Ask for permission only once", _onceBusy ? "One moment…" : "One yes for blocking, asking and the log. Windows only asks again if an update changes Deskhand's helper", Once.On, v => _ = TurnOnce(v)); o.IsEnabled = !_onceBusy; return [o];
    }
    Control[] OnceTrouble() => _onceTrouble == null ? [] : [Ui.Notice("alert", _onceTrouble, Ui.Warn)];
    internal async Task TurnOnce(bool on)
    {
        if (_onceBusy || _netBusy) return; _onceBusy = true; _onceTrouble = null; Refresh();
        if (Program.Headless) Once.Fake = on; else _onceTrouble = await Task.Run(() => Net.AskOnce(on));
        _onceBusy = false; _offerOnce &= _onceTrouble != null; if (_page == "Internet") _netTrouble = _onceTrouble; Refresh();
    }
    static Control Credit() => Ui.Row(4, Ui.Note("Created by"), Ui.Plain(Ui.T("burnSYMBOL.com", 12, FontWeight.Medium, Ui.B(Ui.Brand)), "burnSYMBOL.com", () => Launch("https://burnsymbol.com")));
    Control AccentPicker()
    {
        var row = Ui.Row(7); var now = Prefs.Now.Accent;
        foreach (var (name, hex) in Accent.Choices)
        {
            bool on = hex == now;
            var dot = Ui.Plain(new Border { Width = 22, Height = 22, CornerRadius = new(11), Background = Ui.B(Accent.Read(hex)!.Value), BorderBrush = Ui.B(Ui.Text, .15), BorderThickness = new(1), Child = on ? Ui.Icon("check", 12, Brushes.White, 3.2).Mid() : null }, name, () => Set(p => p.Accent = hex, true));
            dot.Padding = new(2); dot.CornerRadius = new(15); dot.BorderThickness = new(2); dot.BorderBrush = on ? Ui.B(Ui.Brand) : Brushes.Transparent; ToolTip.SetTip(dot, name); row.Children.Add(dot);
        }
        bool own = !Accent.Choices.Any(c => c.Hex == now);
        if (own) row.Children.Add(new Border { Width = 22, Height = 22, CornerRadius = new(11), Background = Ui.B(Accent.Read(now) ?? Ui.Deep), BorderBrush = Ui.B(Ui.Text, .25), BorderThickness = new(1), Margin = new(4, 0, 0, 0) });
        var any = Ui.Push("Any color", () => PickColor()); any.Height = 28; any.Padding = new(11, 0); any.Margin = new(5, 0, 0, 0); row.Children.Add(any);
        if (own) { var back = Ui.Push("Reset", () => Set(p => p.Accent = Accent.First, true)); back.Height = 28; back.Padding = new(11, 0); row.Children.Add(back); }
        return row;
    }
    internal Window PickColor()
    {
        var c = Accent.Read(Prefs.Now.Accent) ?? Ui.Deep;
        var w = new Window { Title = "Accent color", Width = 400, SizeToContent = SizeToContent.Height, CanResize = false, WindowStartupLocation = WindowStartupLocation.CenterOwner, Background = Ui.B(Ui.Page), Icon = Icon, ShowInTaskbar = false };
        var field = new ColorField(c); var code = new TextBox { Text = Accent.Text(c), MaxLength = 7, Width = 110 }; AutomationProperties.SetName(code, "Color code");
        var look = new Border { CornerRadius = new(8), Height = 34, Padding = new(16, 0), Child = Ui.T("Cut   Copy   Paste", 13, FontWeight.Medium, Brushes.White).Mid() };
        void Look() => look.Background = Ui.B(new Accent(Accent.Text(c)).Fill); Look();
        field.Picked += x => { c = x; code.Text = Accent.Text(x); Look(); };
        var use = Ui.Push("Use this color", () => { c = Accent.Read(code.Text) ?? c; w.Close(); Set(p => p.Accent = Accent.Text(c), true); }, true); use.IsDefault = true; var cancel = Ui.Push("Cancel", w.Close); cancel.IsCancel = true;
        code.TextChanged += (_, _) => { var x = Accent.Read(code.Text); use.IsEnabled = x != null; use.Opacity = x != null ? 1 : .45; if (x is { } v && v != c) { c = v; field.Show(v); Look(); } };
        w.Content = new Border { Padding = new(22), Child = Ui.Col(16, field, Ui.Split(code, look), Ui.Split(new Panel(), Ui.Row(8, cancel, use))) };
        if (Program.Headless) w.Show(); else w.ShowDialog(this);
        return w;
    }

    // ---- Shortcuts ----
    Owner? _rec; string? _recTrouble; (Owner To, Owner From, Combo Keys)? _swap; TextBlock? _recText;
    void Record(Owner? s) { _rec = s; _recTrouble = null; _swap = null; Input.Paused = s != null; Refresh(); }
    void StopRecording() { _rec = null; Input.Paused = false; }
    void KeyPressed(object? sender, KeyEventArgs e)
    {
        if (_rec is not { } s) return;
        e.Handled = true; uint held = Combo.Held(e.KeyModifiers), code = Combo.Code(e.Key);
        held |= e.Key switch { Key.LeftAlt or Key.RightAlt => 1u, Key.LeftCtrl or Key.RightCtrl => 2u, Key.LeftShift or Key.RightShift => 4u, Key.LWin or Key.RWin => 8u, _ => 0 };
        if (code == 0) { if (_recText != null && held != 0) _recText.Text = Combo.Signs(held); return; }
        var c = new Combo(code, held);
        if (c == new Combo(0x1B, 0)) { StopRecording(); _recTrouble = null; Refresh(); }
        else if (c.Mods == 0 && c.Key is 0x08 or 0x2E) { StopRecording(); _recTrouble = null; Set(p => p.Own(s, Combo.Cleared), true); }
        else if (Shortcuts.Problem(c) is { } no) { _recTrouble = no; Refresh(); } // keeps listening
        else if (Shortcuts.Twin(s, c, Prefs.Now) is { } other) { StopRecording(); _recTrouble = null; _swap = (s, other, c); Refresh(); }
        else { StopRecording(); _recTrouble = null; Set(p => p.Own(s, c), true); }
    }
    void KeyLetGo(object? sender, KeyEventArgs e) { if (_rec == null) return; e.Handled = true; if (_recText != null) _recText.Text = Combo.Held(e.KeyModifiers) is > 0 and var m ? Combo.Signs(m) : "Press keys"; }

    /// <summary>The keys of one action or layout: shows them, and listens for new ones after a click.</summary>
    Button KeyButton(Owner s)
    {
        var P = Prefs.Now; bool on = _rec == s; var c = Shortcuts.For(s, P); var twin = c is { } x ? Shortcuts.Twin(s, x, P) : null; bool taken = c != null && Input.Taken.Contains(s);
        var text = Ui.T(on ? "Press keys" : c?.Label ?? "None", 12, FontWeight.Medium, on ? Brushes.White : Ui.B(twin != null || taken ? Ui.Stop : c == null ? Ui.Soft : Ui.Text)); if (on) _recText = text;
        var b = Ui.Plain(text, "Keys for " + Shortcuts.Name(s, P), () => Record(on ? null : s)); b.Height = 25; b.MinWidth = 46; b.Padding = new(9, 0); b.CornerRadius = new(6); b.Background = on ? Ui.B(Ui.Deep) : Ui.B(Ui.Text, .08);
        ToolTip.SetTip(b, twin is { } t ? $"“{Shortcuts.Name(t, P)}” has the same keys" : taken ? "Windows or another app has these keys" : "Click to change"); return b;
    }
    /// <summary>What there is to say about the keys being chosen, on the card they belong to.</summary>
    Control? KeyNotice(bool layouts)
    {
        var P = Prefs.Now;
        if (_swap is { } w && w.To.Spot == null == layouts) return Ui.Notice("alert", $"{w.Keys.Label} already belongs to “{Shortcuts.Name(w.From, P)}”.", Ui.Warn, $"Use it for “{Shortcuts.Name(w.To, P)}”", () => { _swap = null; Set(p => { p.Own(w.From, Combo.Cleared); p.Own(w.To, w.Keys); }, true); });
        return _recTrouble != null && _rec is { } r && r.Spot == null == layouts ? Ui.Notice("alert", _recTrouble, Ui.Warn) : null;
    }
    (Layout Layout, int At)? _gone;
    Control LayoutsCard()
    {
        var P = Prefs.Now; var rows = new List<Control>(); static Control Pad(Control c) { c.Margin = new(12, 10); return c; }
        if (P.Layouts.Count == 0) rows.Add(new Border { Padding = new(16), Child = Ui.Note("Arrange your windows the way you like them, then save them here. One click or shortcut puts them all back.") });
        if (KeyNotice(true) is { } n) rows.Add(Pad(n));
        foreach (var l in P.Layouts)
        {
            var name = new TextBox { Text = l.Name, MaxLength = 60, FontSize = 13, Width = 250, HorizontalAlignment = HorizontalAlignment.Left }; AutomationProperties.SetName(name, "Name of the layout"); name.TextChanged += (_, _) => { var t = name.Text ?? ""; Set(p => p.Layouts = [.. p.Layouts.Select(x => x.Id == l.Id ? x with { Name = t } : x)]); };
            var apps = Ui.Note(string.Join(", ", l.Places.Select(p => p.App.Name).Distinct())); apps.TextWrapping = TextWrapping.NoWrap; apps.TextTrimming = TextTrimming.CharacterEllipsis; apps.MaxWidth = 250; apps.HorizontalAlignment = HorizontalAlignment.Left;
            Button more = null!; more = Ui.Push("More", () =>
            {
                var m = new MenuFlyout(); var again = new MenuItem { Header = "Save again with the windows as they are now" }; again.Click += (_, _) => WindowSide.Send("savelayout", l.Id); var x = new MenuItem { Header = "Remove" }; x.Click += (_, _) => Remove(l); m.Items.Add(again); m.Items.Add(x); m.ShowAt(more);
            }); AutomationProperties.SetName(more, "More for " + l.Name);
            var use = Ui.Push("Use", () => WindowSide.Send("layout", l.Id)); AutomationProperties.SetName(use, "Use " + l.Name);
            rows.Add(new Border { Padding = new(12, 9), Child = Ui.Split(Ui.Row(12, LayoutArt(l), Ui.Col(4, name, apps)), Ui.Row(8, KeyButton(new(null, l.Id)), use, more)) });
        }
        if (_gone is { } g) rows.Add(Pad(Ui.Notice("info", $"“{g.Layout.Name}” was removed.", Ui.Brand, "Undo", () => { _gone = null; Set(p => { var a = p.Layouts.ToList(); a.Insert(Math.Min(g.At, a.Count), g.Layout); p.Layouts = a; }, true); })));
        if (WindowSide.Facts.LayoutNote is { } no) rows.Add(Pad(Ui.Notice("alert", no, Ui.Warn)));
        rows.Add(Ui.Option("Open apps that are closed", "When a layout needs them", P.LayoutsOpen, v => Set(p => p.LayoutsOpen = v)));
        rows.Add(new Border { Padding = new(12), Child = Ui.Split(Ui.Push("Save the windows as they are now", () => WindowSide.Send("savelayout"), icon: "plus"), Ui.Note("On this desktop, without this window")) });
        return Ui.CardOf([.. rows]);
    }
    internal void Remove(Layout l) { _gone = (l, Prefs.Now.Layouts.FindIndex(x => x.Id == l.Id)); Set(p => p.Layouts = [.. p.Layouts.Where(x => x.Id != l.Id)], true); }
    /// <summary>A small picture of the screen with the windows of a layout.</summary>
    static Control LayoutArt(Layout l)
    {
        const double w = 84, h = 52; var c = new Canvas { Width = w, Height = h, Background = Ui.B(Ui.Scene), ClipToBounds = true };
        foreach (var p in l.Places.Where(p => p.Screen == l.Places[0].Screen).Reverse())
        {
            var (x, y, pw, ph) = p.Max ? (0, 0, 1, 1) : (p.X, p.Y, p.W, p.H); var b = new Border { Width = Math.Max(10, pw * w - 2), Height = Math.Max(10, ph * h - 2), CornerRadius = new(3), Background = Ui.B(Ui.Card), BorderBrush = Ui.B(Ui.Brand, .75), BorderThickness = new(1), Child = Ui.AppIcon(p.App.Path, 16).Mid() };
            Canvas.SetLeft(b, x * w + 1); Canvas.SetTop(b, y * h + 1); c.Children.Add(b);
        }
        return new Border { CornerRadius = new(6), ClipToBounds = true, Child = c };
    }
    /// <summary>Looks for a new version, only when asked.</summary>
    Control UpdateCard()
    {
        var r = Updater.New; ProgressBar Bar(bool known) => new() { Width = 180, IsIndeterminate = !known && !Program.Headless, Value = Updater.Part, Maximum = 1, Foreground = Ui.B(Ui.Brand) }; string size = r == null ? "" : $"{r.Size / 1e6:0} MB";
        return Ui.CardOf(Updater.Now switch
        {
            Updater.Step.Looking => Ui.Line2("Looking for a new version…", null, Bar(false)),
            Updater.Step.Newest => Ui.Line2("You have the newest version", "Deskhand " + Program.Version, Ui.Push("Check again", () => _ = Updater.Look())),
            Updater.Step.Found => Ui.Line2($"Deskhand {r!.Version} is ready", $"You have {Program.Version}. The download is {size}", Ui.Row(10, Ui.Push("What's new", () => Launch(r.Page)), Ui.Push("Update now", () => _ = Updater.Get(), true))),
            Updater.Step.Loading => Ui.Line2($"Downloading Deskhand {r!.Version}…", null, _part = Bar(true)),
            Updater.Step.Placing => Ui.Line2($"Installing Deskhand {r!.Version}…", "Deskhand closes and opens again by itself", Bar(false)),
            Updater.Step.Failed => Ui.Line2("That didn't work", Updater.Trouble, r == null ? Ui.Push("Try again", () => _ = Updater.Look()) : Ui.Row(10, Ui.Push("Open the download page", () => Launch(r.Page)), Ui.Push("Try again", () => _ = Updater.Get()))),
            _ => Ui.Line2("Updates", "Deskhand only looks when you click", Ui.Push("Check for updates", () => _ = Updater.Look())),
        });
    }
    ProgressBar? _part;
    void Updated() => Dispatcher.UIThread.Post(() => { if (_page != "General") return; if (Updater.Now == Updater.Step.Loading && _part != null && TopLevel.GetTopLevel(_part) != null) _part.Value = Updater.Part; else Refresh(); });

    Control KeysCard(DeskScene desk)
    {
        var P = Prefs.Now; var keys = new Grid { ColumnDefinitions = new("*,8,*"), Margin = new(8, 0, 8, 10) }; int i = 0; _recText = null;
        foreach (var k in Shortcuts.All)
        {
            if (i % 2 == 0) keys.RowDefinitions.Add(new(GridLength.Auto));
            var s = k.Spot; bool on = _rec == s; var b = KeyButton(s);
            var right = Ui.Row(4);
            if (P.Keys.ContainsKey(s) && !on) { var back = Ui.Plain(Ui.Icon("back", 13, Ui.B(Ui.Soft), 2.4), "Reset " + s.Label(), () => { Record(null); Set(p => p.Own(s, null), true); }); back.Width = back.Height = 24; ToolTip.SetTip(back, "Back to the original keys"); right.Children.Add(back); }
            right.Children.Add(b);
            var row = new Border { CornerRadius = new(6), Padding = new(9, 4, 5, 4), Background = Brushes.Transparent, Child = Ui.Split(Ui.Row(10, new SpotIcon(s), Ui.T(s.Label(), 12.5)), right) };
            row.PointerEntered += (_, _) => { row.Background = Ui.B(Ui.Brand, .14); desk.Hold = s; }; row.PointerExited += (_, _) => { row.Background = Brushes.Transparent; desk.Hold = null; };
            Grid.SetColumn(row, i % 2 * 2); Grid.SetRow(row, i / 2); keys.Children.Add(row); i++;
        }
        var lead = Ui.Row(5);
        foreach (var (mask, name) in Combo.Order)
        {
            bool on = (P.Lead & mask) != 0; uint next = P.Lead ^ mask; bool ok = Shortcuts.GoodLead(next);
            var b = Ui.Plain(Ui.T(name, 12, FontWeight.Medium, on ? Brushes.White : null), "Start with " + name, () => { if (ok) { Record(null); Set(p => p.Lead = next, true); } });
            b.Height = 27; b.Padding = new(10, 0); b.CornerRadius = new(6); b.Background = on ? Ui.B(Ui.Deep) : Ui.B(Ui.Text, .08); if (!ok) ToolTip.SetTip(b, on ? "At least two keys are needed: add another one first" : "Three keys at most"); lead.Children.Add(b);
        }
        var reset = Ui.Push("Reset all shortcuts", () => { Record(null); Set(p => { p.Keys = []; p.Lead = Shortcuts.FirstLead; }, true); }); reset.Height = 28; reset.IsEnabled = P.Keys.Count > 0 || P.Lead != Shortcuts.FirstLead; reset.Opacity = reset.IsEnabled ? 1 : .45;
        var top = Ui.Col(0, Ui.Option("Keyboard shortcuts", "Click the keys of an action, then press new ones", P.HotkeysOn, v => Set(p => p.HotkeysOn = v)));
        if (KeyNotice(false) is { } n) top.Children.Add(Pad(n));
        top.Children.Add(keys);
        return Ui.CardOf(top, Ui.Line2("Start every shortcut with", "Two or three keys. Shortcuts you changed yourself stay as they are", lead), new Border { Padding = new(16, 9), Child = Ui.Split(Ui.Note("While choosing: Backspace removes the keys, Esc keeps the old ones"), reset) });
        static Control Pad(Control c) { c.Margin = new(8, 0, 8, 10); return c; }
    }
}
