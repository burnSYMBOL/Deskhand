using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Headless;
using Avalonia.Input;
using Avalonia.Styling;
using Avalonia.Threading;
using Avalonia.VisualTree;
using Deskhand;

int bad = 0, n = 0; var dir = args.Length > 0 ? args[0] : "shots"; Directory.CreateDirectory(dir);
void Ok(bool c, string w) { n++; if (!c) { bad++; Console.WriteLine("FAILED: " + w); } }

// ---- Logic ----
var area = new Box(0, 0, 1920, 1032); Box l = Spot.Left.In(area, 6)!.Value, r = Spot.Right.In(area, 6)!.Value;
Ok(r.Left - l.Right == 6 && l.Left == 6 && r.Right == 1914, $"halves share one gap: {l} {r}"); Ok(Spot.Full.In(area, 0) == area, "no gap fills exactly");
foreach (var s in Enum.GetValues<Spot>()) if (s.In(area, 0) is { } b) Ok(b.Left >= 0 && b.Top >= 0 && b.Right <= 1920 && b.Bottom <= 1032, s + " is on screen");
Ok(Places.Swipe(0, .2, false) == Spot.Full && Places.Swipe(0, -.2, false) == Spot.Restore && Places.Swipe(0, -.2, true) == Spot.Minimize && Places.Swipe(-.2, .02, false) == Spot.Left && Places.Swipe(.2, -.02, false) == Spot.Right, "straight swipes");
Ok(Places.Swipe(.1, .1, false) == Spot.TopRight && Places.Swipe(-.1, .1, false) == Spot.TopLeft && Places.Swipe(.1, -.1, false) == Spot.BottomRight && Places.Swipe(-.1, -.1, false) == Spot.BottomLeft && Places.Swipe(.02, .02, false) == null, "corners and tiny swipes");

{
    Spot? got = null; bool bar = true; int cancelled = 0, asked = 0;
    var t = new SwipeTracker(() => { asked++; return bar; }, (_, _) => { }, (x, y) => got = Places.Swipe(x, y, false), () => cancelled++);
    (int, double, double) F(int id, double x, double y) => (id, x, y);
    void Move(double dx, double dy) { for (int i = 0; i <= 5; i++) t.Frame([F(0, .4 + dx * i / 5, .4 + dy * i / 5), F(1, .5 + dx * i / 5, .4 + dy * i / 5)]); }
    Move(0, -.2); t.Frame([]); Ok(got == Spot.Full, "fingers up maximizes: " + got); got = null;
    t.Frame([F(0, .4, .4)]); Move(-.2, 0); t.Frame([F(0, .2, .4)]); t.Frame([]); Ok(got == Spot.Left, "one finger lands and lifts first: " + got); got = null;
    bar = false; Move(0, -.2); t.Frame([]); Ok(got == null, "not on a title bar: nothing"); bar = true;
    Move(0, -.2); t.Frame([F(0, .4, .2), F(1, .5, .2), F(2, .6, .2)]); t.Frame([]); Ok(got == null && cancelled == 1, "a third finger cancels");
    t.Frame([F(0, .4, .4), F(1, .5, .4)]); t.Cancel(); Move(0, -.2); t.Frame([]); Ok(got == null && cancelled == 2 && !t.Active, "a mouse button cancels");
    Move(0, 0); t.Frame([]); Ok(got == null, "resting fingers do nothing"); Ok(asked == 6, "the title bar is looked up once per swipe: " + asked);
}
Selected S(string x, bool e = false) => new(x, default, e); string Ids(Selected s, bool paste) => string.Join(",", Bar.For(s, BarButton.BuiltIn(), paste).Select(b => b.Id));
Ok(Ids(S("hi"), true) == "copy,search,translate", "read-only text: " + Ids(S("hi"), true)); Ok(Ids(S("hi", true), false) == "cut,copy,search,translate", "empty clipboard: no paste"); Ok(Ids(S("hi", true), true).StartsWith("cut,copy,paste,"), "editable: all three"); Ok(Ids(S("example.com"), true) == "copy,link,search,translate", "a link gets Open link");
Ok(S("https://a.com/b?c=1").Link != null && S("www.a.com").Link != null && S("hello").Link == null && S("e.g.").Link == null && S("file:///c:/x").Link == null && S("a b.com").Link == null, "links");
Ok(Bar.Address("https://x.com/?q={text}", " a&b c#é ")?.AbsoluteUri == "https://x.com/?q=a%26b%20c%23%C3%A9", "text is escaped"); Ok(Bar.Address("x.com/{text}", "a")?.Scheme == "https" && Bar.Address("file:///c:/windows/{text}", "a") == null && Bar.Address("calc://{text}", "a") == null && Bar.Address("", "a") == null, "only web pages");
Ok(Bar.Recase("heLLo world", Act.Title) == "Hello World" && Bar.Recase("ab", Act.Upper) == "AB", "case");
foreach (var (exe, want) in new (string, string?)[] {
    (@"C:\Program Files\Google\Chrome\Application\chrome.exe", @"C:\Program Files\Google\Chrome"), (@"C:\Program Files\Spotify\Spotify.exe", @"C:\Program Files\Spotify"),
    (@"C:\Users\me\AppData\Local\Programs\App\app.exe", @"C:\Users\me\AppData\Local\Programs\App"), (@"C:\Users\me\AppData\Local\Discord\app-1.0.9\Discord.exe", @"C:\Users\me\AppData\Local\Discord"),
    (@"C:\Windows\System32\curl.exe", null), (@"C:\Users\me\Downloads\tool.exe", null), (@"C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE", null), (@"C:\Program Files\tool.exe", null), (@"C:\Program Files\WindowsApps\Maker.App_1\App.exe", @"C:\Program Files\WindowsApps\Maker.App_1") })
    Ok(Net.Folder(exe) == want, $"folder of {exe}: {Net.Folder(exe)}");
var old = Prefs.Parse("""{"Gap":12,"NetOn":false,"Buttons":[{"Id":"copy","Kind":"Copy","Name":"Copy","On":false}]}"""); Ok(old is { Gap: 12, NetOn: false, BarOn: true } && old.Buttons.Count == BarButton.BuiltIn().Count && !old.Buttons[0].On, "old settings keep working");
Ok(System.Runtime.InteropServices.Marshal.SizeOf<Win.Input>() == 40, "key input is the size Windows expects");

// ---- The window ----
Prefs.File = Path.Combine(dir, "settings.json"); File.Delete(Prefs.File); Deskhand.Program.Headless = true;
AppBuilder.Configure<App>().UseSkia().UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false }).WithInterFont().SetupWithoutStarting();
AppRef A(string name, string p) => new(name, p);
var chrome = A("Google Chrome", @"C:\Program Files\Google\Chrome\Application\chrome.exe"); var ps = A("Adobe Photoshop", @"C:\Program Files\Adobe\Photoshop\Photoshop.exe"); var note = A("Notepad", @"C:\Windows\notepad.exe");
Traffic.Fake(new[] { (chrome, 14), (A("Spotify", @"C:\P\Spotify.exe"), 5), (A("Discord", @"C:\P\Discord.exe"), 3), (A("Steam", @"C:\P\steam.exe"), 8), (A("OneDrive", @"C:\P\OneDrive.exe"), 2), (A("Outlook", @"C:\P\olk.exe"), 1), (A("Unity Hub", @"C:\P\Unity Hub.exe"), 0) }.Select((x, i) => new Traffic.Entry(x.Item1, x.Item2, Environment.TickCount64, 100 - i)));
var stop = new CancellationTokenSource();
Dispatcher.UIThread.Post(async () =>
{
    try
    {
        var w = new MainWindow { RequestedThemeVariant = ThemeVariant.Light }; w.Show();
        async Task Pump(int ms = 120) { var end = DateTime.UtcNow.AddMilliseconds(ms); do { AvaloniaHeadlessPlatform.ForceRenderTimerTick(); await Task.Delay(12); } while (DateTime.UtcNow < end); }
        async Task Shot(string name, TopLevel? t = null) { await Pump(); (t ?? w).CaptureRenderedFrame()?.Save(Path.Combine(dir, name + ".png")); }
        async Task Press(string name, bool off = false)
        {
            await Pump(60);
            var b = w.GetVisualDescendants().OfType<Button>().LastOrDefault(x => x.IsEffectivelyVisible && AutomationProperties.GetName(x) == name) ?? throw new Exception("no button: " + name);
            b.BringIntoView(); await Pump(60); var p = b.TranslatePoint(new(b.Bounds.Width / 2, b.Bounds.Height / 2), w)!.Value; w.MouseMove(p); w.MouseDown(p, MouseButton.Left); w.MouseUp(p, MouseButton.Left); w.MouseMove(new(5, 700)); await Pump(80);
        }
        await Shot("0-welcome"); await Press("Start using Deskhand"); Ok(Prefs.Now.Welcomed, "welcome can be finished");
        await Press("Internet"); // the switch on the overview comes last: turns blocking off, then on again
        await Press("Overview"); if (!Prefs.Now.NetOn) await Press("Internet");
        Prefs.Set(p => { p.NetOn = true; p.Blocked = [ps, note]; }); w.Go("Overview"); await Shot("1-overview");
        foreach (var (pg, i) in new[] { "Windows", "Mouse wheel", "Text bar", "Internet", "General" }.Select((x, i) => (x, i + 2)))
        { w.RequestedThemeVariant = i % 2 == 0 ? ThemeVariant.Dark : ThemeVariant.Light; w.Go(pg); await Shot($"{i}-{pg.ToLower().Replace(' ', '-')}"); }
        w.RequestedThemeVariant = ThemeVariant.Light; w.Go("Internet"); await Pump();
        await Press("Google Chrome. Cut off"); Ok(Prefs.Now.Blocked.Any(b => b.Name == "Google Chrome"), "clicking an app on the map blocks it"); await Shot("7-blocked");
        await Press("Google Chrome, blocked. Let back on"); Ok(!Prefs.Now.Blocked.Any(b => b.Name == "Google Chrome"), "clicking again lets it back on");
        await Press("Google Chrome may use the internet"); Ok(Prefs.Now.Blocked.Any(b => b.Name == "Google Chrome"), "the switch in the list blocks too");
        w.Go("Text bar"); await Pump(); await Press("Move Copy up"); Ok(Prefs.Now.Buttons[0].Id == "copy", "buttons can be moved"); await Press("Read aloud"); Ok(Prefs.Now.Buttons.First(b => b.Id == "speak").On, "buttons can be switched on");
        var ed = w.Edit(new BarButton { Custom = true }); await Pump(); var boxes = ed.GetVisualDescendants().OfType<TextBox>().ToList(); var save = ed.GetVisualDescendants().OfType<Button>().Last(); Ok(!save.IsEnabled, "an empty button can't be added");
        boxes[0].Text = "YouTube"; boxes[1].Text = "youtube.com/results?search_query={text}"; await Shot("8-editor", ed); Ok(save.IsEnabled, "a full one can"); save.RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(Button.ClickEvent)); await Pump(); Ok(Prefs.Now.Buttons.Any(b => b.Name == "YouTube"), "own button added");
        w.Go("Windows"); await Pump(); await Press("Swipe on title bars"); Ok(!Prefs.Now.SwipeOn, "swipe can be switched off"); var again = Prefs.Parse(File.ReadAllText(Prefs.File!)); Ok(!again.SwipeOn && again.Buttons.Any(b => b.Name == "YouTube"), "settings are saved");
        var fl = new Window { Width = 760, Height = 620, Content = new StackPanel { Background = Avalonia.Media.Brushes.Gray, Children = { TextBar.View(BarButton.BuiltIn().Where(b => b.Id != "link").ToList(), _ => { }, true, out _), new Panel { Height = 420, Width = 700, Children = { OtherHalf.View([new(1, "Inbox - Outlook", chrome.Path), new(2, "Quarterly plan and everything about it.docx - Word", ps.Path), new(3, "Notepad", note.Path)], _ => { }) } } } } }; fl.Show(); await Shot("9-floating", fl);
    }
    catch (Exception e) { bad++; Console.WriteLine("FAILED: " + e); }
    stop.Cancel();
});
Dispatcher.UIThread.MainLoop(stop.Token);
Console.WriteLine(bad == 0 ? $"All {n} checks passed" : $"{bad} of {n} failed"); return bad == 0 ? 0 : 1;
