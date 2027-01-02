using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>The pages "Night light", "Sound" and "Camera &amp; mic", the view "Data", and what was added to "Battery" and "General".</summary>
public sealed partial class MainWindow
{
    static Slider Slide(string name, double now, double low, double high, Action<double> set, double width = 230) { var s = new Slider { Minimum = low, Maximum = high, Value = now, Width = width, SmallChange = (high - low) / 50, LargeChange = (high - low) / 10, VerticalAlignment = VerticalAlignment.Center }; AutomationProperties.SetName(s, name); s.ValueChanged += (_, e) => set(e.NewValue); return s; }
    static TextBlock Part(double v, double width = 44) { var t = Ui.T($"{Math.Round(v * 100)}%", 12.5, FontWeight.Medium); t.Width = width; t.TextAlignment = TextAlignment.Right; return t; }
    static TextBlock Empty(string s) { var t = Ui.T(s, 13, c: Ui.B(Ui.Soft)); t.HorizontalAlignment = HorizontalAlignment.Center; t.Margin = new(16, 22); t.TextWrapping = TextWrapping.Wrap; return t; }
    static TextBlock Title2(string s) => Ui.T(s, 13, FontWeight.SemiBold);

    // ---- Night light ----
    static Color Toned(uint c, double[] t) => Color.FromRgb((byte)((c >> 16 & 255) * t[0]), (byte)((c >> 8 & 255) * t[1]), (byte)((c & 255) * t[2]));
    static Control NightDesk(double[] t)
    {
        IBrush C(uint c) => new SolidColorBrush(Toned(c, t)); var lines = Ui.Col(9); foreach (var w in new[] { 150, 190, 120, 170 }) lines.Children.Add(new Border { Width = w, Height = 7, CornerRadius = new(4), Background = C(0xAEB8C6), HorizontalAlignment = HorizontalAlignment.Left });
        lines.VerticalAlignment = VerticalAlignment.Center; return new Border { Background = C(0xCFE0F4), Child = new Border { Background = C(0xFFFFFF), CornerRadius = new(8), Margin = new(60, 24), Padding = new(20, 0), Child = lines } };
    }
    Control NightPage()
    {
        var P = Prefs.Now; var right = new Border { Child = NightDesk(Night.Tint(P.NightStrong, P.NightColor)) }; var left = new Border { Child = NightDesk(Night.None) }; Grid.SetColumn(right, 1);
        var how = Part(P.NightStrong); var chip = new Border { Width = 44, Height = 22, CornerRadius = new(5), BorderBrush = Ui.B(Ui.Line), BorderThickness = new(1) };
        void Show() { var p = Prefs.Now; var t = Night.Tint(p.NightStrong, p.NightColor); right.Child = NightDesk(t); how.Text = $"{Math.Round(p.NightStrong * 100)}%"; chip.Background = new SolidColorBrush(Toned(0xFFFFFF, t)); } Show();
        var scale = new LinearGradientBrush { StartPoint = new(0, 0, RelativeUnit.Relative), EndPoint = new(1, 0, RelativeUnit.Relative) }; for (int i = 0; i < 5; i++) scale.GradientStops.Add(new(Toned(0xFFFFFF, Night.Tint(1, i / 4.0)), i / 4.0));
        var color = Ui.Col(0, Slide("Color", P.NightColor, 0, 1, v => { Set(p => p.NightColor = v); Show(); }), new Border { Height = 6, CornerRadius = new(3), Background = scale, Margin = new(6, -6, 6, 0) });
        Control Time(string name, int now, Action<Prefs, int> set) { var l = Enumerable.Range(0, 48).Select(i => i * 30).ToList(); if (!l.Contains(now)) { l.Add(now); l.Sort(); } return Ui.Pick(name, [.. l.Select(m => DateTime.Today.AddMinutes(m).ToString("t"))], l.IndexOf(now), i => Set(p => set(p, l[i]))); }
        var hours = new List<Control> { Ui.Option("Only at set hours", "Otherwise it stays on until you turn it off", P.NightTimed, v => Set(p => p.NightTimed = v, true)) };
        if (P.NightTimed) hours.Add(Ui.Line2("From", null, Ui.Row(10, Time("From", P.NightFrom, (p, m) => p.NightFrom = m), Ui.T("to"), Time("To", P.NightTo, (p, m) => p.NightTo = m))));
        hours.Add(Ui.Line2("Shortcut", "Turns it on or off from any app", KeyButton(Deskhand.Owner.Night))); if (KeyNotice(true) is { } n) { n.Margin = new(12); hours.Add(n); }
        return Ui.Col(16, Ui.Split(Head("Night light", "A warm color over the whole screen, easier on your eyes in the evening."), Ui.Switch("Night light", P.NightOn, v => Set(p => p.NightOn = v))),
            new Border { Height = 150, CornerRadius = new(8), ClipToBounds = true, BorderBrush = Ui.B(Ui.Line), BorderThickness = new(1), Child = new Grid { ColumnDefinitions = new("*,*"), Children = { left, right } } },
            Ui.CardOf(Ui.Line2("Strength", "How much of the color lies over the screen", Ui.Row(10, Slide("Strength", P.NightStrong, .05, 1, v => { Set(p => p.NightStrong = v); Show(); }), how)), Ui.Line2("Color", "From yellow to red", Ui.Row(10, color, chip))),
            Ui.CardOf([.. hours]), Ui.Note("It covers every screen. If Night light from Windows is on too, both colors add up. Windows' own color filters and Magnifier's inverted colors use the same place, so use one of them at a time."));
    }

    // ---- Sound ----
    (List<Sound.App> Apps, List<Sound.Out> Outs)? _sound; string _soundShown = ""; StackPanel? _soundBox; bool _soundBusy; readonly Dictionary<string, double> _soundTo = [];
    Control SoundPage()
    {
        _soundShown = ""; _soundBox = Ui.Col(16); if (Program.Headless) _sound = (Sound.Apps(), Sound.Outs()); FillSound(); SoundLook();
        return Ui.Col(16, Head("Sound", "How loud each app is, and where the sound comes out."), _soundBox, Ui.Note("These are Windows' own volumes, so they stay as you leave them, also without Deskhand. Windows keeps them for each output: headphones and speakers go back to their own volume when you connect them."));
    }
    /// <summary>Every 3 seconds, only while the page is open.</summary>
    async void SoundLook() { if (_soundBusy || Program.Headless) return; _soundBusy = true; try { _sound = await Task.Run(() => (Sound.Apps(), Sound.Outs())); if (_page == "Sound") FillSound(); } finally { _soundBusy = false; } }
    /// <summary>Moving a slider tells many times, and every time asks Windows. Only the last one counts.</summary>
    async void Later(string key, double v, Action<double> set) { bool going = _soundTo.ContainsKey(key); _soundTo[key] = v; if (going) return; double last; do { await Task.Delay(40); last = _soundTo[key]; await Task.Run(() => set(last)); } while (_soundTo[key] != last); _soundTo.Remove(key); }
    void FillSound()
    {
        if (_soundBox == null) return; var (apps, outs) = _sound ?? ([], []); var key = _sound == null ? "?" : string.Join("|", apps.Select(a => a.Ref.Name + a.Ref.Path)) + "/" + string.Join("|", outs.Select(o => o.Id + o.On)) + Ui.Dark; if (key == _soundShown) return; _soundShown = key; _soundBox.Children.Clear();
        Control Level(string name, double v, Action<double> set) { var t = Part(v); return Ui.Row(10, Slide("Volume of " + name, v, 0, 1, x => { t.Text = $"{Math.Round(x * 100)}%"; Later(name, x, set); }, 210), t); }
        Control App(Sound.App a) { var n = Ui.T(a.Ref.Name, 13, FontWeight.Medium); n.TextTrimming = TextTrimming.CharacterEllipsis; n.MaxWidth = 260; return new Border { Padding = new(16, 5), Child = Ui.Split(Ui.Row(12, a.Ref.Path == "" ? new Border { Width = 26, Child = Ui.Icon("speaker", 18, Ui.B(Ui.Soft)) } : Ui.AppIcon(a.Ref.Path, 26), n), Level(a.Ref.Name, a.Volume, v => Sound.Set(a.Ref, v))) }; }
        Control Output(Sound.Out o)
        {
            var b = Ui.Plain(Ui.Row(12, new Border { Width = 18, Height = 18, CornerRadius = new(9), BorderThickness = new(1.5), BorderBrush = Ui.B(o.On ? Ui.Deep : Ui.Soft), Background = o.On ? Ui.B(Ui.Deep) : Brushes.Transparent, Child = o.On ? Ui.Icon("check", 10, Brushes.White, 3.2).Mid() : null }, Ui.T(o.Name, 13)), "Use " + o.Name, async () => { await Task.Run(() => Sound.Choose(o.Id)); if (Program.Headless) { _sound = (Sound.Apps(), Sound.Outs()); FillSound(); } else SoundLook(); });
            return new Border { Padding = new(16, 5), MinHeight = 42, Child = Ui.Split(b, o.Volume is { } v ? Level(o.Name, v, x => Sound.Level(o.Id, x)) : null) };
        }
        _soundBox.Children.AddRange([Title2("Volume of each app"), Ui.CardOf(apps.Count == 0 ? [Empty(_sound == null ? "One moment…" : "Nothing is playing. Apps show up here once they make sound.")] : [.. apps.Select(App)]),
            Title2("Output"), Ui.CardOf(outs.Count == 0 ? [Empty(_sound == null ? "One moment…" : "No speakers or headphones are connected.")] : [.. outs.Select(Output)])]);
    }

    // ---- Camera and microphone ----
    (List<AppRef> Mic, List<AppRef> Camera)? _spies; Grid? _spyBox; bool _spyBusy;
    Control SpyPage()
    {
        _spyBox = new Grid { ColumnDefinitions = new("*,14,*") }; if (Program.Headless) _spies = Spy.Now(); FillSpy(); SpyLook();
        return Ui.Col(16, Head("Camera & mic", "Know when an app uses your camera or microphone."), _spyBox, Ui.CardOf(Ui.Option("Tell me when an app starts using them", "A small note in the corner with the app's name", Prefs.Now.SpyOn, v => Set(p => p.SpyOn = v))),
            Ui.CardOf(Ui.Line2("Who may use them", "Windows keeps the list", Ui.Row(8, Ui.Push("Microphone…", () => Launch("ms-settings:privacy-microphone")), Ui.Push("Camera…", () => Launch("ms-settings:privacy-webcam"))))), Ui.Note("Deskhand only hears from Windows that they were switched on. It never listens or looks itself."));
    }
    async void SpyLook() { if (_spyBusy || Program.Headless) return; _spyBusy = true; try { _spies = await Task.Run(Spy.Now); if (_page == "Camera & mic") FillSpy(); } finally { _spyBusy = false; } }
    void FillSpy()
    {
        if (_spyBox == null) return; var (mic, cam) = _spies ?? ([], []); _spyBox.Children.Clear();
        void Tile(int at, string icon, string name, List<AppRef> l) { var who = Ui.Note(l.Count == 0 ? "Not in use" : string.Join(", ", l.Select(a => a.Name))); var t = new Border { Padding = new(18), Child = Ui.Row(16, Ui.Icon(icon, 30, Ui.B(l.Count == 0 ? Ui.Soft : Ui.Stop), 1.6), Ui.Col(3, Ui.T(name, 14, FontWeight.SemiBold), who)) }; var b = Ui.Box(t); Grid.SetColumn(b, at); _spyBox!.Children.Add(b); who.MaxWidth = 240; }
        Tile(0, "mic", "Microphone", mic); Tile(2, "camera", "Camera", cam);
    }

    // ---- Data of each app ----
    List<DataUse.Row>? _data; bool _dataBusy, _dataRead; int _dataTicks; StackPanel? _dataRows; TextBlock? _dataSum;
    Control DataView(Control top)
    {
        _dataRows = new StackPanel { Margin = new(0, 6) }; _dataSum = Ui.T("", 12.5, c: Ui.B(Ui.Soft)); int span = Math.Max(0, Array.FindIndex(DataUse.Spans, s => s.Days == Prefs.Now.DataDays)); _dataTicks = 0;
        var head = new Border { Padding = new(14, 7), Child = Ui.Split(Ui.Pick("Time", [.. DataUse.Spans.Select(s => s.Name)], span, i => { Set(p => p.DataDays = DataUse.Spans[i].Days); _dataRead = false; FillData(); LoadData(); }), _dataSum) }; if (Program.Headless) { _data = DataUse.Read(1); _dataRead = true; } FillData(); LoadData();
        var foot = Ui.Note("Windows counts this by itself and can be up to an hour behind. With a VPN, the same data can count for the app and for the VPN."); foot.Margin = new(14, 9);
        var card = new Grid { RowDefinitions = new("Auto,Auto,*,Auto,Auto") }; Control[] rows = [head, new Border { Height = 1, Background = Ui.B(Ui.Line) }, new ScrollViewer { Content = _dataRows }, new Border { Height = 1, Background = Ui.B(Ui.Line) }, foot]; for (int i = 0; i < rows.Length; i++) { Grid.SetRow(rows[i], i); card.Children.Add(rows[i]); }
        var box = Ui.Box(card); box.Margin = new(0, 14, 0, 0); var all = new Grid { RowDefinitions = new("Auto,*"), Margin = new(24, 24, 24, 20) }; all.Children.Add(top); Grid.SetRow(box, 1); all.Children.Add(box); return all;
    }
    async void LoadData() { if (_dataBusy || Program.Headless) return; _dataBusy = true; int days; try { do { days = Prefs.Now.DataDays; int d = days; _data = await Task.Run(() => DataUse.Read(d)); } while (days != Prefs.Now.DataDays); _dataRead = true; FillData(); } finally { _dataBusy = false; } }
    void FillData()
    {
        if (_dataRows == null) return; _dataRows.Children.Clear(); var l = _data ?? []; _dataSum!.Text = !_dataRead || l.Count == 0 ? "" : $"↓ {DataUse.Text(l.Sum(r => r.Down))}   ↑ {DataUse.Text(l.Sum(r => r.Up))}";
        if (!_dataRead || l.Count == 0) { _dataRows.Children.Add(Empty(!_dataRead ? "Asking Windows…" : _data == null ? "Windows doesn't tell on this PC." : "Nothing counted yet.")); return; }
        double top = Math.Max(1, l[0].All); foreach (var r in l.Take(80))
        {
            var n = Ui.T(r.App.Name, 13); n.TextTrimming = TextTrimming.CharacterEllipsis; double k = Math.Clamp(r.All / top, .004, 1), d = r.All > 0 ? r.Down / r.All * k : 0, u = Math.Max(0, k - d);
            var bar = new Grid { Height = 6, ColumnDefinitions = new(FormattableString.Invariant($"{d:0.####}*,{u:0.####}*,{1 - k:0.####}*")) }; void Bit(int c, int w, Color x, double o = 1) { var b = new Border { Background = Ui.B(x, o), CornerRadius = new(3) }; Grid.SetColumn(b, c); Grid.SetColumnSpan(b, w); bar.Children.Add(b); } Bit(0, 3, Ui.Line, .6); Bit(0, 1, Ui.Brand); Bit(1, 1, Ui.Warn);
            TextBlock N(string s) { var t = Ui.T(s, 12.5); t.TextAlignment = TextAlignment.Right; return t; } var g = new Grid { ColumnDefinitions = new("Auto,200,*,86,86"), ColumnSpacing = 11, Margin = new(14, 5) };
            Control[] c = [r.App.Path == "" ? new Border { Width = 24, Height = 24, Child = Ui.Icon(r.App.Name == BatteryUse.Own ? "grid" : "app", 17, Ui.B(Ui.Soft)) } : Ui.AppIcon(r.App.Path, 24), n, bar, N("↓ " + DataUse.Text(r.Down)), N("↑ " + DataUse.Text(r.Up))]; for (int i = 0; i < c.Length; i++) { c[i].VerticalAlignment = VerticalAlignment.Center; Grid.SetColumn(c[i], i); g.Children.Add(c[i]); }
            if (r.App.Path != "") ToolTip.SetTip(g, r.App.Path); _dataRows.Children.Add(g);
        }
    }

    // ---- More on "Battery" ----
    List<Gadget> _gadgets = []; bool _gadgetsRead; StackPanel? _gadgetRows; long _gadgetsAt; bool _saverShown;
    /// <summary>Once when the window opens, and every 30 seconds while the page shows them.</summary>
    async void GadgetLook() { if (Program.Headless || Environment.TickCount64 - _gadgetsAt < 30000 && _gadgetsRead) return; _gadgetsAt = Environment.TickCount64; var l = await Task.Run(Gadgets.Read); bool first = !_gadgetsRead; _gadgetsRead = true; if (l.SequenceEqual(_gadgets)) { if (first) FillGadgets(); return; } bool had = _gadgets.Count > 0; _gadgets = l; if (!had && Battery.Read() == null) Refresh(); else FillGadgets(); }
    static bool SaverOn(Prefs p) => p.SaverForce == 1 || p.SaverForce == 0 && Saver.On;
    /// <summary>It was switched somewhere else.</summary>
    void SaverLook() { if (SaverOn(Prefs.Now) != _saverShown) Refresh(); }
    Control SaverCard(Battery b)
    {
        var P = Prefs.Now; _saverShown = SaverOn(P); var now = Ui.Option("Energy saver", b.Plugged ? "Works while the PC runs on its battery" : "Slower and a little darker, but the battery lasts longer. Also in the menu by the clock", _saverShown, v => { _saverShown = v; Saver.Flip(v); }); now.IsEnabled = !b.Plugged;
        int[] at = [.. Enumerable.Range(1, 19).Select(i => i * 5)]; Control right = Ui.Switch("Turn it on by itself", P.LowOn, v => Set(p => p.LowOn = v, true)); if (P.LowOn) right = Ui.Row(12, Ui.Pick("At this percentage", [.. at.Select(i => $"At {i}%")], Math.Max(0, Array.IndexOf(at, P.LowAt)), i => Set(p => p.LowAt = at[i])), right);
        var c = new List<Control> { now, Ui.Line2("Turn it on by itself", "Windows does it below this percentage, and turns it off again with the charger", right) }; if (WindowSide.Facts.SaverTrouble is { } no) { var x = Ui.Notice("alert", no, Ui.Warn, "Open settings", () => Launch("ms-settings:batterysaver")); x.Margin = new(12); c.Add(x); } return Ui.CardOf([.. c]);
    }
    Control GadgetCard() { _gadgetRows = new StackPanel { Margin = new(0, 4) }; if (Program.Headless) { _gadgets = Gadgets.Read(); _gadgetsRead = true; } FillGadgets(); GadgetLook(); return Ui.CardOf(new Border { Padding = new(16, 11), Child = Ui.T("Connected devices", 13.5, FontWeight.Medium) }, _gadgetRows); }
    void FillGadgets()
    {
        if (_gadgetRows == null) return; _gadgetRows.Children.Clear(); if (_gadgets.Count == 0) { _gadgetRows.Children.Add(Empty(_gadgetsRead ? "Nothing connected that tells its battery. Bluetooth mice, keyboards, headphones and controllers show up here if they tell Windows." : "One moment…")); return; }
        foreach (var g in _gadgets) _gadgetRows.Children.Add(new Border { Padding = new(16, 7), Child = Ui.Split(Ui.Row(14, Ui.Icon(g.Icon, 18, Ui.B(Ui.Soft), 1.8), Ui.T(g.Name)), Ui.T(g.Percent + "%", 13, FontWeight.Medium, Ui.B(g.Percent <= 20 ? Ui.Stop : Ui.Text))) });
    }

    // ---- What shows by the clock ----
    Control FacesCard()
    {
        var P = Prefs.Now; var b = Battery.Read(); var tiles = Ui.Row(10); var now = DateTime.Now;
        void Tile(string face, string name, bool on, Action<Prefs, bool> set)
        {
            var pic = new Border { Width = 52, Height = 40, CornerRadius = new(6), Background = new SolidColorBrush(0xFF1B1F27), Child = Faces.Draw(face, 24, b, now, false).Mid() };
            var t = Ui.Plain(Ui.Col(7, pic, Ui.T(name, 12, on ? FontWeight.SemiBold : FontWeight.Normal).Mid()), name + " by the clock", () => Set(p => { set(p, !on); if (!p.FaceHand && !p.FaceDay && !p.FaceBattery) p.FaceHand = true; }, true));
            t.Padding = new(9); t.CornerRadius = new(8); t.BorderThickness = new(2); t.BorderBrush = on ? Ui.B(Ui.Deep) : Ui.B(Ui.Line); AutomationProperties.SetHelpText(t, on ? "Shown" : "Not shown"); tiles.Children.Add(t);
        }
        Tile(Faces.Hand, "Deskhand", P.FaceHand, (p, v) => p.FaceHand = v); Tile(Faces.Day, "Calendar", P.FaceDay, (p, v) => p.FaceDay = v); if (b != null) Tile(Faces.Bat, "Battery", P.FaceBattery, (p, v) => p.FaceBattery = v);
        return Ui.Line2("By the clock", "Pick one or more. Deskhand stays there when you close this window, maybe behind the little arrow: drag it out to always see it. A cup joins while the PC is kept awake", tiles);
    }
    Control CloseRow() => Ui.Option("Quit when I close this window", Prefs.Now.CloseQuits ? "Deskhand ends with its window, and all it does stops until you open it again" : "Off: Deskhand goes on by the clock, and everything keeps working", Prefs.Now.CloseQuits, v => Set(p => p.CloseQuits = v, true));
}
