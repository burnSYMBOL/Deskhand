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

// The settings window as a program of its own, without a screen: does what a person would, then closes.
if (args is ["--window", ..])
{
    Deskhand.Program.Headless = Deskhand.Program.Window = true; int step = 0;
    Deskhand.Program.WindowReady = w =>
    {
        void Press(string name) { var b = w.GetVisualDescendants().OfType<ToggleButton>().First(c => AutomationProperties.GetName(c) == name); b.IsChecked = b.IsChecked != true; }
        var t = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(100) };
        t.Tick += (_, _) =>
        {
            try
            {
                if (step == 0) { Press("Mouse"); step = 1; }
                else if (step == 1 && !Prefs.Now.BarOn) { Prefs.Set(p => p.Gap = 20); step = 2; } // the main program switched the text bar off
                else if (step == 2 && WindowSide.Facts.Trouble == "a test") { WindowSide.Send("awake", "30"); Input.Paused = true; Prefs.Set(p => p.Gap = 22); w.Close(); t.Stop(); }
            }
            catch (Exception e) { Console.Error.WriteLine(e); Environment.Exit(9); }
        }; t.Start();
    };
    return AppBuilder.Configure<App>().UseSkia().UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false }).StartWithClassicDesktopLifetime(args, Avalonia.Controls.ShutdownMode.OnExplicitShutdown);
}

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
{
    int slept = 0, reads = 0; Selected a = new("old", default, false), b = new("new", default, true);
    Selected? Try(params Selected?[] says) { slept = reads = 0; return TextBar.Settle(_ => says[Math.Min(reads++, says.Length - 1)], () => false, ms => slept += ms); }
    Ok(Try(b) == b && slept == 32, "text that is ready shows after two looks: " + slept); Ok(Try(a, b, b) == b && slept == 48, "never the text that was selected before: " + slept);
    Ok(Try(null, null, b, b) == b && slept == 64, "an app that is a little slow: " + slept); Ok(Try((Selected?)null) == null && slept == 128, "gives up after 130 ms: " + slept);
    Ok(TextBar.Settle(_ => b, () => true, _ => { }) == null, "a new click drops the old one");
    // Passes and files
    var t0 = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc); var one = new AppRef("One", @"C:\One\One.exe"); var two = new AppRef("Two", @"C:\Two\Two.exe"); var q = new Prefs(); q.Block(one); q.Block(one); q.Block(two);
    Ok(q.Blocked.Count == 2 && Net.Wanted(q).Count == 2, "each app is blocked once"); q.Let(Pass.Make(one.Id, Pass.Kind.Opens, 2)); q.Let(Pass.Make(one.Id, Pass.Kind.Connections, 10)); Ok(q.Passes.Count == 1 && !q.IsCut(one) && q.IsCut(two), "a new pass replaces the old one");
    Ok(Net.Wanted(q).Single().Path == two.Path && Net.Wanted(q, true).Count == 2, "only the other app stays in the firewall"); var qq = Prefs.Parse(q.Text()); Ok(qq.Passes.Single() == q.Passes.Single() && !q.Text().Contains('\n'), "passes travel to the window on one line"); q.Free(one); Ok(q.Passes.Count == 0 && q.Blocked.Count == 1, "always online ends it");
    var u = new Passes.Use(); u = Passes.Step(u, []); Ok(u.N == 0, "not opened yet"); u = Passes.Step(Passes.Step(u, [40]), [40, 41]); Ok(u is { N: 1, Pid: 40 }, "one open counts once"); u = Passes.Step(u, []); Ok(u is { N: 1, Pid: 0 }, "closed"); u = Passes.Step(u, [50]); u = Passes.Step(u, [51]); Ok(u.N == 3, "opened again, and once more between two looks");
    Ok(Pass.Make("x", Pass.Kind.Minutes, 15, t0).Text(0, t0) == "Online for 15 minutes" && Pass.Make("x", Pass.Kind.Minutes, 1, t0).Text(0, t0.AddSeconds(59)) == "Online for 1 second" && Pass.Make("x", Pass.Kind.Connections, 10).Text(9) == "1 connection left" && Pass.Make("x", Pass.Kind.Opens, 3).Text(1) == "2 opens left" && Pass.Make("x", Pass.Kind.Opens, 1).Text(1) == "Until it closes" && Pass.Make("x", Pass.Kind.Opens, 0).Opens == 1, "what is left, in words");
    string Why(string x) => Backup.Read(x).Problem ?? "fine";
    Ok(Why("hello").Contains("doesn't hold") && Why("{}").Contains("doesn't hold") && Why("[1]").Contains("doesn't hold") && Why("""{"app":"Deskhand","system":"Mac","settings":{}}""").Contains("Mac") && Why("""{"app":"Deskhand"}""").Contains("damaged") && Why("""{"app":"Deskhand","settings":{"Gap":"x"}}""").Contains("damaged"), "other files are turned down");
    var nonsense = Backup.Read("""{"app":"Deskhand","settings":{"Gap":900,"Lead":0,"Accent":"blue","Buttons":[]}}""").Settings; Ok(nonsense is { Gap: 24, Welcomed: true } && nonsense.Lead == Shortcuts.FirstLead && nonsense.Accent == Accent.First && nonsense.Buttons.Count == BarButton.BuiltIn().Count, "nonsense in a file is put right");
    // Keep awake while apps are open
    var bl = new AppRef("Blender", @"C:\B\blender.exe"); var un = new AppRef("Unity", @"C:\U\Unity.exe"); Awake.Open([]); Ok(!Awake.Any, "listed apps that are closed change nothing"); Awake.Open([bl]); Ok(Awake.Any && !Awake.On && Awake.Why(false, null, Awake.Apps) == "While Blender is open", "one of them open keeps it awake");
    Awake.Open([bl, un]); Awake.Start(5); Ok(Awake.On && Awake.Apps.Count == 2, "a time of the user's own goes with it"); Awake.Stop(); Awake.Open([bl, un]); Ok(!Awake.Any, "turning it off counts for the open apps too"); Awake.Open([bl]); Awake.Open([bl, un]); Ok(Awake.Apps.SequenceEqual(["Unity"]), "until one is opened again");
    Awake.Open([]); Awake.Start(0); Awake.Open([bl]); Awake.Open([]); Ok(Awake.On && Awake.Any, "what the user turned on stays"); Awake.Stop();
    { // a real program, started and stopped
        var sl = new AppRef("Nap", Path.Combine(Path.GetTempPath(), "deskhandnap")); var was = AwakeApps.PathOf; AwakeApps.PathOf = id => { try { using var p = System.Diagnostics.Process.GetProcessById(id); return p.HasExited ? null : p.ProcessName == "deskhandnap" ? Path.Combine(Path.GetTempPath(), "deskhandnap") : "/" + p.ProcessName; } catch { return null; } };
        bool Soon(Func<bool> f) { for (int i = 0; i < 100 && !f(); i++) Thread.Sleep(50); return f(); }
        File.Copy("/bin/sleep", sl.Path, true); using (var sign = System.Diagnostics.Process.Start("/usr/bin/codesign", ["-fs", "-", sl.Path])) sign.WaitForExit(); /* macOS ends copies of its own programs */ var file0 = Prefs.File; Prefs.File = null; Prefs.Set(p => p.AwakeApps = [sl]); AwakeApps.Update(); Thread.Sleep(300); bool none = !Awake.Any; using var z = System.Diagnostics.Process.Start(sl.Path, "30"); AwakeApps.Front(); Ok(none && Soon(() => Awake.Any), "an app that comes to the front is noticed");
        z.Kill(); Ok(Soon(() => !Awake.Any), "and so is its end, without looking"); Prefs.Set(p => p.AwakeApps = []); AwakeApps.Update(); AwakeApps.PathOf = was; File.Delete(sl.Path); Prefs.File = file0;
    }
    // Layouts
    var lu = new Box(0, 0, 1920, 1040); Spotted Sp(Box b, string t = "") { var (x, y, w, h) = Layout.Part(b, lu); return new(bl, t, x, y, w, h); } var lf = new Box(301, 77, 1002, 583); Ok(Layout.Frame(Sp(lf), lu) == lf && Layout.Frame(Sp(new(-7, 0, 960, 1040)), lu) == new Box(-7, 0, 960, 1040), "a saved window comes back to the same pixel");
    Ok(Layout.Frame(new(bl, "", .5, 0, .5, 1), new(-1280, 200, 0, 900)) == new Box(-640, 200, 0, 900), "a half is a half on another screen"); Ok(new Spotted[] { new(bl, "", 40, 40, 1, 1), new(bl, "", -40, -9, 30, 30), new(bl, "", 0, 0, 0, 0) }.All(p => { var b = Layout.Frame(p, lu); return Math.Min(b.Right, 1920) - Math.Max(b.Left, 0) >= 30 && b.Top is >= 0 and < 1040; }), "nothing ends up out of reach");
    Ok(Layout.Match(["b", "a", "x"], ["a", "q", "b"]).SequenceEqual([2, 0, 1]) && Layout.Match(["a", "b"], ["b"]).SequenceEqual([-1, 0]) && Layout.Match(["a", "a", ""], ["a", "a", "a", "c"]).SequenceEqual([0, 1, 2]) && Layout.Match(["a"], []).SequenceEqual([-1]), "windows find their place by title, then by order");
    var lp = new Prefs { Layouts = [new("1", "Layout 1", [Sp(lf, "t")])] }; Ok(Layout.FreeName(lp.Layouts) == "Layout 2", "new ones get a name"); var lo = new Owner(null, "1"); lp.Own(lo, new(0x20, 3)); Ok(Shortcuts.For(lo, lp)?.Label == "Ctrl Alt Space" && Shortcuts.Twin(Spot.Left, new(0x20, 3), lp) == lo && Shortcuts.Twin(lo, Shortcuts.For(Spot.Left, lp)!.Value, lp) == Spot.Left && Shortcuts.Name(lo, lp) == "Layout 1", "layouts share the shortcuts fairly");
    var lq = Prefs.Parse(lp.Text()); Ok(lq.Layouts.Single() is { Keys: { Key: 0x20 }, Places.Count: 1 } && lq.Layouts[0].Places[0] == lp.Layouts[0].Places[0], "layouts are saved"); lp.Own(lo, Combo.Cleared); Ok(Shortcuts.For(lo, lp) == null, "their keys can be removed"); lp.Layouts[0].Places[0] = lp.Layouts[0].Places[0] with { W = 1e9 }; Ok(Backup.Read(Backup.Write(lp, false)).Settings!.Layouts.Count == 0, "a broken one in a file is left out");
    // Updates
    Ok(Release.Newer("1.10.0", "1.9.2") && Release.Newer("2.0", "1.9.9") && !Release.Newer("1.9.0", "1.9.0") && !Release.Newer("1.9", "1.9.0") && !Release.Newer("1.8.2", "1.9.0"), "which version is newer");
    string Gh(string tag, string url, string sha) => "{\"tag_name\":\"" + tag + "\",\"assets\":[{\"name\":\"x.dmg\"},{\"name\":\"Deskhand-2.0.0-windows-x64.exe\",\"size\":9,\"digest\":\"" + sha + "\",\"browser_download_url\":\"" + url + "\"}]}"; string gu = Release.Home + "download/v2.0.0/Deskhand-2.0.0-windows-x64.exe", gsha = "sha256:" + new string('a', 64), ge = "-windows-x64.exe";
    Ok(Release.Read(Gh("v2.0.0", gu, gsha), ge)?.Version == "2.0.0" && Release.Read(Gh("v2.0.0", "https://example.com/a.exe", gsha), ge) == null && Release.Read(Gh("v2.0.0", gu, ""), ge) == null && Release.Read(Gh("latest", gu, gsha), ge) == null && Release.Read(Gh("v2.0.0", gu, gsha), "-windows-arm64.exe") == null && Release.Read("{}", ge) == null && Release.Read("no", ge) == null, "only takes Deskhand's own files, with a fingerprint");
    {
        var updir = Directory.CreateTempSubdirectory().FullName; var me = Path.Combine(updir, "Deskhand.exe"); File.WriteAllText(me, "old"); byte[] body = [.. Enumerable.Range(0, 400_000).Select(i => (byte)i)]; var good = new Release("2.0.0", "", "", body.Length, Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(body)).ToLowerInvariant());
        string Fetched(Release r) { try { Updater.Fetch(new MemoryStream(body), r, me + ".new", _ => { }).Wait(); return ""; } catch (AggregateException e) { return e.InnerException!.Message; } }
        Ok(Fetched(good with { Sha = new string('0', 64) }).Contains("damaged") && Fetched(good with { Size = 9 }).Contains("damaged") && Fetched(good with { Size = 999_999 }).Contains("damaged") && !File.Exists(me + ".new"), "a damaged or cut off download is refused"); Ok(Fetched(good) == "" && File.ReadAllBytes(me + ".new").SequenceEqual(body), "a good one is kept");
        Updater.Swap(me); Ok(File.ReadAllBytes(me).SequenceEqual(body) && File.ReadAllText(me + ".old") == "old", "the new one takes the old one's place"); bool threw = false; try { Updater.Swap(me); } catch (IOException) { threw = true; } Ok(threw && File.Exists(me), "without a new one, the old one stays"); Directory.Delete(updir, true);
        using var brief = System.Diagnostics.Process.Start("/bin/sleep", "1"); var t1 = DateTime.UtcNow; Updater.After(brief.Id.ToString()); Ok((DateTime.UtcNow - t1).TotalSeconds > .7, "the new one waits for the old one to end"); Updater.After("999999"); Updater.After("x");
        Updater.Look().GetAwaiter().GetResult(); Ok(Updater.Now is Updater.Step.Newest or Updater.Step.Found && Updater.New?.File.EndsWith(".exe") == true, "GitHub answers: " + Updater.Now + " " + Updater.New?.Version + Updater.Trouble); Updater.Now = Updater.Step.Idle;
    }
    // Keep awake, startup, services, processes
    Ok(Awake.Label(90) == "1 hour 30 minutes" && Awake.Label(0) == "Until I turn it off" && Awake.Label(120) == "2 hours" && !Awake.On, "times in words, and off at first"); Awake.Start(60); Ok(Awake.On && Awake.Until > DateTime.UtcNow.AddMinutes(59), "awake for an hour"); Awake.Start(0); Ok(Awake.On && Awake.Until == null, "awake without an end"); Awake.Stop(); Ok(!Awake.On, "and off");
    Ok(Startup.IsOn(null) && Startup.IsOn([2, 0, 0]) && Startup.IsOn([6]) && !Startup.IsOn([3, 0]) && !Startup.IsOn([7]) && Startup.IsOn(Startup.Note(true, t0)) && !Startup.IsOn(Startup.Note(false, t0)) && Startup.Note(false, t0).Length == 12 && DateTime.FromFileTimeUtc(BitConverter.ToInt64(Startup.Note(false, t0), 4)) == t0, "the same marks as Task Manager");
    bool There(string x) => x is @"C:\Program Files\Foo Bar\foo.exe" or @"C:\a b\c.exe"; Ok(Startup.ProgramOf("\"C:\\X Y\\z.exe\" -q", There) == @"C:\X Y\z.exe" && Startup.ProgramOf(@"C:\Program Files\Foo Bar\foo.exe /start x", There) == @"C:\Program Files\Foo Bar\foo.exe" && Startup.ProgramOf(@"C:\a b\c -x", There) == @"C:\a b\c.exe" && Startup.ProgramOf(@"C:\n o\p.exe -k", There) == @"C:\n o\p.exe", "finds the program in a command");
    const string W = @"C:\Windows"; Ok(Startup.IsOwn(@"%SystemRoot%\system32\svchost.exe -k x", W) && Startup.IsOwn(@"\SystemRoot\System32\drivers\a.sys", W) && Startup.IsOwn("system32\\x.exe", W) && Startup.IsOwn("", W) && Startup.IsOwn(@"C:\WINDOWS\x.exe", W) && !Startup.IsOwn("\"C:\\Program Files\\V\\v.exe\" -s", W) && !Startup.IsOwn(@"C:\Windows Tools\v.exe", W), "tells Windows' services from others");
    string[] ask = ["service", "Näme & \"x\"", "4"]; Ok(Startup.Unpack(Startup.Pack(ask))!.SequenceEqual(ask) && Startup.Pack(ask).All(char.IsAsciiHexDigit) && Startup.Unpack("zz") == null, "requests survive the trip whatever the name"); Ok(Startup.Change(new("wuauserv", "Update", "", 3, true, true), "4")!.Contains("can't be changed"), "services of Windows stay as they are");
    var gs = Startup.Groups([("a", @"C:\P\a.exe", 1, 2, 10), ("a", @"C:\p\A.exe", 2, 3, 5), ("lsass", null, 3, 0, 1), ("svchost", @"C:\Windows\System32\svchost.exe", 4, 0, 1), ("Deskhand", @"C:\D\Deskhand.exe", 5, 0, 1)], W, @"C:\D\Deskhand.exe");
    Ok(gs.Count == 4 && gs[0] is { Cpu: 5, Memory: 15, MayQuit: true } && gs[0].Pids.Count == 2 && gs.Skip(1).All(g => !g.MayQuit), "copies count together; Windows and Deskhand itself can't be ended");
    // New programs and who made them
    Ok(Newcomer.Key(@"C:\Program Files\WindowsApps\Maker.App_1.2.0.0_x64__abc123\app.exe") == Newcomer.Key(@"C:\Program Files\WindowsApps\Maker.App_2.0.0.0_x64__abc123\sub\other.exe") && Newcomer.Key(@"C:\Users\a\AppData\Local\Discord\app-1.0.9\Discord.exe") == Newcomer.Key(@"C:\Users\a\AppData\Local\Discord\app-1.1.0\Discord.exe") && Newcomer.Key(@"C:\Users\a\Downloads\x.exe") != Newcomer.Key(@"C:\Users\a\Downloads\y.exe"), "an update stays the same program, two downloads don't");
    HashSet<string> kn = [Newcomer.Key(@"C:\Program Files\Foo\foo.exe")]; bool New(string? x) => Newcomer.IsNew(x, kn, W, @"C:\D\Deskhand.exe");
    Ok(!New(@"C:\Program Files\Foo\helper.exe") && !New(@"C:\WINDOWS\System32\svchost.exe") && !New(@"C:\ProgramData\Microsoft\Windows Defender\Platform\4.18\MsMpEng.exe") && !New(@"C:\D\deskhand.exe") && !New(null) && New(@"C:\Users\a\Downloads\x.exe") && New(@"C:\Windows.old\x.exe"), "never holds back Windows, its virus scanner or Deskhand, but does a download");
    Ok(Maker.Name("CN=\"Discord, Inc.\", O=\"Discord, Inc.\", C=US") == "Discord, Inc." && Maker.Name("CN=Foo") == "Foo" && Maker.Name("E=a@b.c, CN=a@b.c") == null && Maker.Text(null) == "No known maker", "who made it, and never an email");
    var wrote = new List<Net.Rule>(); var told = new List<string>(); var door = new Net.Doorman(l => wrote = l, told.Add, W, null); Net.Rule foo = new("Deskhand: Foo", @"C:\F\foo.exe"); string dl = @"C:\Users\a\Downloads\New.exe", dl2 = @"C:\Program Files\Two\a.exe", dl3 = @"C:\Program Files\Two\b.exe";
    door.Started(dl); Ok(wrote.Count == 0 && told.Count == 0, "nothing is held while the mode is off"); door.Obey(new([foo], [foo], []), () => told.Add("ok")); door.Started(dl); door.Started(dl.ToUpper()); door.Started(foo.Path); Ok(wrote.Count == 2 && wrote[1].Path == dl && wrote[1].Name.StartsWith("Deskhand waits: New.exe") && told.SequenceEqual(["ok", dl]), "a new program is blocked first and asked about once");
    door.Started(dl2); door.Started(dl3); Ok(wrote.Count == 4 && told.Count == 3, "two programs of one app: both held, one question"); door.Obey(new([foo], [foo], [Newcomer.Key(dl2)]), () => { }); Ok(wrote.Count == 2 && wrote.Any(x => x.Path == dl), "Allow frees the whole app, and only that");
    Net.Rule lasting = new("Deskhand: New", dl); door.Obey(new([foo, lasting], [foo, lasting], [Newcomer.Key(dl2), Newcomer.Key(dl)]), () => { }); Ok(wrote.SequenceEqual([foo, lasting]), "Keep offline becomes a lasting block"); door.Started(@"C:\Users\a\Downloads\Z.exe"); Ok(wrote.Count == 3, "the next one waits"); door.Leave(); Ok(wrote.SequenceEqual([foo, lasting]), "and is free again when Deskhand closes"); door.Started(dl2); Ok(wrote.Count == 2, "after that nothing is held");
    bool stuck = true; var d2 = new Net.Doorman(l => { if (stuck && l.Count > 0) throw new InvalidOperationException(); wrote = l; }, told.Add, W, null); d2.Obey(new([], [], []), () => { }); told.Clear(); try { d2.Started(dl); } catch (InvalidOperationException) { } Ok(told.Count == 0, "never says a program is held when the firewall refused"); stuck = false; d2.Started(dl); Ok(told.Count == 1 && wrote.Count == 1, "and tries again at its next start");
    // Battery
    Ok(Battery.From(0, 128, 255, -1) == null && Battery.From(255, 255, 255, -1) == null && Battery.From(0, 1, 64, 5400) is { Percent: 64, Plugged: false, Words: "On battery" } && Battery.From(1, 9, 64, -1)!.Value.Words == "Charging" && Battery.From(1, 1, 100, -1)!.Value.Words == "Full" && Battery.Time(125) == "2 h 5 min", "reads the battery, and knows a PC without one");
    Dictionary<uint, BatteryUse.Count> u0 = new() { [1] = new(1, 5, "a"), [2] = new(5, 6, "b"), [3] = new(9, 7, "c") }, u1 = new() { [1] = new(71, 5, "a"), [2] = new(10, 60, "b"), [4] = new(20, 70, "d"), [5] = new(70, 8, "e") };
    var ub = BatteryUse.Between(u0, u1, 50); Ok(ub.Count == 3 && ub[1] == 70 && ub[2] == 10 && ub[4] == 20, "work between two readings: a reused number and a new program count from their start");
    var ud = BatteryUse.Drains(u0, u1, 50, 3, 600, 1_000_000, true, (p, _) => p == 2 ? new("Windows", "") : new("A", @"C:\a.exe")); Ok(ud.Count == 3 && ud[0].Cpu == 100 && ud[0].Gone == 3 && ud[1].Cpu == 90 && ud[2].Name == "Windows", "helpers count for their program, the whole PC comes first");
    List<Drain> Ago(long s) => [.. ud.Select(d => { var x = d.Copy(); x.At -= s; return x; })]; List<Drain> ua = [.. Ago(5 * 86400), .. Ago(5 * 86400 - 60), .. ud]; var us = BatteryUse.Shares(ua, 0, 1_000_000); var uw = BatteryUse.Shares(ua, 2, 1_000_000);
    Ok(us.Gone == 3 && us.Seconds == 600 && us.Apps.Count == 2 && us.Apps[0].Percent == 90 && uw.Gone == 9 && uw.Apps[0].Percent == 90, "since unplugged, or in a week"); var ut = BatteryUse.Trimmed(ua, 1_000_000); Ok(ut.Count == 6 && BatteryUse.Shares(ut, 2, 1_000_000).Gone == 9 && BatteryUse.Trimmed(ud, 1_000_000 + BatteryUse.Keep).Count == 0, "older days are packed by the hour, and gone after 30 days");
    // The log
    Visit V(long at, string a, string h = "1.2.3.4") => new() { At = at, Name = a, Path = @"C:\" + a + ".exe", Host = h, Port = 443 }; var log = new List<Visit> { V(1000, "a"), V(5000, "a"), V(5100, "a", "5.6.7.8"), V(5150, "b"), V(5200, "a") }; var lg = Journal.Groups(log, 300, 5250);
    Ok(lg.Count == 2 && lg[0].App.Name == "a" && lg[0].N == 3 && lg[0].Visits.Count == 2 && lg[0].Visits[0].N == 2 && !lg[0].New && lg[1].New && log[1].N == 1 && !Journal.Groups(log, 9000, 5250)[1].New, "the log groups by program and place; new only when it goes back further");
    string Lines(params Visit[] v) => string.Concat(v.Select(x => System.Text.Json.JsonSerializer.Serialize(x) + "\n")); var text = "broken\n" + Lines([V(10, "old"), .. log]); Ok(Journal.Trimmed(text, 10 + Journal.Keep).Split('\n').Length == 6 && Journal.Trimmed(text, 6000, 300).Split('\n').Length == 4, "forgets after 30 days, drops broken lines, and stays small");
    Ok(Journal.Table([V(0, "=x\"y")]).Contains("\"'=x\"\"y\""), "a name can't become a formula");
    Link L(uint pid, string ip, int port, string local) => new(new("p" + pid, @"C:\p.exe"), pid, "TCP", local, System.Net.IPAddress.Parse(ip), port, LinkState.Open, 0); List<Link> now1 = [L(1, "9.9.9.9", 443, "10.0.0.2:5000"), L(2, "8.8.8.8", 6000, "10.0.0.2:3389"), L(3, "127.0.0.1", 1, "127.0.0.1:2")];
    Journal.Look(now1, [3389], 100); Journal.Look(now1, [3389], 101); var tk = Journal.Taken(); Ok(tk.Count == 2 && !tk[0].Incoming && tk[1].Incoming, "each connection is noted once, and what came in from outside is marked"); Journal.Look([], [], 102); Journal.Look(now1, [], 103); Ok(Journal.Taken().Count == 2, "and again when it is made again");
    var bq = new Prefs { AskOn = true, AskKnown = ["x"] }; Ok(!new Prefs().AskOn && !new Prefs().LogOn && !Backup.Write(bq, false).Contains("\"x\"") && Backup.Read(Backup.Write(bq, false)).Item1!.AskOn, "both are off at first; saved settings don't tell which programs are here");
    // Whether the cursor matters at all
    List<Seam.Win> pair = [new(1, new(6, 6, 957, 1026)), new(2, new(963, 6, 1914, 1026))];
    Ok(Seam.Any(pair, 6) && !Seam.Any([new(1, new(6, 6, 957, 1026)), new(2, new(1100, 6, 1914, 1026))], 6) && !Seam.Any([pair[0]], 6) && !Seam.Any([], 6), "knows whether windows are side by side"); Ok(!Seam.Any([new(9, new(0, 0, 1920, 1032)), .. pair], 6) && Seam.Any([new(9, new(800, 0, 1200, 500)), .. pair], 6), "a line under another window only counts where it can be seen");
    Ok(Seam.Any([new(2, new(963, 6, 1914, 513)), new(3, new(963, 519, 1914, 1026))], 6), "one above the other counts too"); Ok(!SeamDrag.Following, "mouse movement is not followed when nothing is side by side");
    Ok(!SeamDrag.Stale(5000, 4000, 3000) && SeamDrag.Stale(5000, 4000, 3500) && SeamDrag.Stale(9001, 5000, 0), "windows are remembered until something happens");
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

// ---- The line between two windows ----
{
    Seam.Win W(int id, int x, int y, int w, int h, bool covers = false) => new(id, new(x, y, x + w, y + h), covers);
    string Ids2(List<Seam.Win> l) => string.Join(",", l.Select(x => x.Id)); Seam.Win left = W(1, 6, 6, 951, 1020), right = W(2, 963, 6, 951, 1020);
    var s = Seam.Find(960, 500, [left, right], 6); Ok(s is { Upright: true } && Ids2(s.First) == "1" && Ids2(s.Second) == "2", "the line between two halves is found");
    Ok(Seam.Find(700, 500, [left, right], 6) == null && Seam.Find(960, 9, [left, right], 6) == null, "not inside a window or at a corner"); Ok(Seam.Find(960, 500, [W(9, 700, 300, 400, 400), left, right], 6) == null && Seam.Find(960, 500, [W(9, 900, 490, 100, 40, true), left, right], 6) == null, "something lying over the line keeps the click");
    Ok(Seam.Find(960, 500, [left, W(2, 963, 300, 600, 300)], 6) == null && Seam.Find(960, 500, [left, W(2, 1000, 6, 900, 1020)], 6) == null, "windows that only happen to be close are not neighbors");
    List<Seam.Win> three = [left, W(2, 963, 6, 951, 507), W(3, 963, 519, 951, 507)]; Ok(Seam.Find(960, 200, three, 6) is { } t && Ids2(t.Second) == "2,3", "two stacked windows move together"); Ok(Seam.Find(1400, 516, three, 6) is { Upright: false } u && Ids2(u.First) == "2" && Ids2(u.Second) == "3" && u.Moved(three[2].Frame, false, -40).Top == 479, "a line that runs sideways");
    Ok(s!.Moved(left.Frame, true, 100) == new Box(6, 6, 1057, 1026) && s.Moved(right.Frame, false, 100) == new Box(1063, 6, 1914, 1026), "the space between stays the same"); Ok(Seam.Limit(-900, [(951, 300)], [(951, 120)]) == -651 && Seam.Limit(900, [(951, 300)], [(951, 120), (951, 400)]) == 551 && Seam.Limit(30, [(951, 300)], [(951, 120)]) == 30, "no window gets smaller than it can");
    Ok(Spot.Almost.In(area, 0) is { } al && al.Left == 96 && al.Right == 1824 && Math.Abs(al.Top - 52) <= 1, "almost maximize is centered"); 
    var g = new Glide(); int sum = 0, steps = 0; g.Add(240); while (g.Moving && steps < 500) { sum += g.Step(.008); steps++; } Ok(sum == 240 && steps is > 20 and < 120, $"a glide covers the whole distance: {sum} in {steps}"); g = new(); g.Add(120); g.Step(.008); g.Add(-120); sum = 0; while (g.Moving) sum += g.Step(.008); Ok(sum == -120, "turning back takes over at once: " + sum);
}
// ---- Shortcuts, colors and apps left alone ----
{
    var p = new Prefs(); string L(Spot s) => Shortcuts.For(s, p)?.Label ?? "-"; bool Alone() => Shortcuts.All.All(k => Shortcuts.For(k.Spot, p) is not { } c || Shortcuts.Twin(k.Spot, c, p) == null);
    Ok(Alone() && Shortcuts.All.Length == Enum.GetValues<Spot>().Length, "every action has its own keys"); Ok(L(Spot.Almost) == "Ctrl Alt A" && L(Spot.Full) == "Ctrl Alt Enter" && L(Spot.NextScreen) == "Ctrl Alt Shift →" && L(Spot.Minimize) == "-", "the keys it comes with: " + L(Spot.NextScreen));
    for (uint m = 0; m < 16; m++) if (Shortcuts.GoodLead(m)) { p.Lead = m; Ok(Alone(), "no doubles starting with " + Combo.Signs(m)); } Ok(!Shortcuts.GoodLead(4) && !Shortcuts.GoodLead(8) && !Shortcuts.GoodLead(15), "one key or all four can't start shortcuts");
    p.Lead = 10; p.Own(Spot.Left, new(0x20, 3)); p.Own(Spot.Right, Combo.Cleared); Ok(L(Spot.Left) == "Ctrl Alt Space" && L(Spot.Right) == "-" && L(Spot.Top) == "Ctrl Win ↑", "own keys stay, cleared ones stay cleared"); Ok(Shortcuts.Twin(Spot.Full, new(0x20, 3), p) == Spot.Left, "finds who has the keys");
    p.Own(Spot.Left, null); Ok(L(Spot.Left) == "Ctrl Win ←", "one can go back");
    Ok(Shortcuts.Problem(new('C', 0)) != null && Shortcuts.Problem(new('C', 4)) != null && Shortcuts.Problem(new('C', 2)) != null && Shortcuts.Problem(new(0x73, 1)) != null && Shortcuts.Problem(new('C', 3)) == null && Shortcuts.Problem(new(0x74, 0)) == null && Shortcuts.Problem(new(0x25, 8)) == null, "keys that would break typing or copying are refused");
    foreach (var h in Accent.Choices.Select(c => c.Hex).Concat(["#FFFFFF", "#000000", "#FFE600", "#00FF66", "#FF0000", "#808080", "#FFC0CB"])) { var a = new Accent(h); var w = Avalonia.Media.Colors.White; Ok(Accent.Contrast(a.Fill, w) >= 4.5 && Accent.Contrast(a.FillDark, w) >= 4.5 && Accent.Contrast(a.Dark, Accent.DarkCard) >= 5.9 && Accent.Contrast(a.FillDark, Accent.DarkPage) >= 1.5, h + " stays readable"); }
    Ok(Accent.Text(new Accent(new Prefs().Accent).Fill) == "#0B5CFF", "Electric is used exactly as picked"); Ok(Accent.Read("0b5cff") != null && Accent.Read("#12") == null && Accent.Read("zzzzzz") == null && Accent.Read(null) == null, "reading a color");
    var app = new AppRef("A", @"C:\X\App.exe"); Ok(Prefs.Lists([app], @"c:\x\APP.EXE") && !Prefs.Lists([app], @"C:\X\Other.exe") && !Prefs.Lists([app], null) && !Prefs.Lists([], @"C:\X\App.exe"), "finds an app on a list");
}
// ---- Connections, from rows laid out the way Windows does ----
unsafe
{
    byte* t4 = stackalloc byte[24]; new Span<byte>(t4, 24).Clear(); *(uint*)t4 = 5; t4[4] = 10; t4[7] = 2; t4[8] = 0xC8; t4[12] = 8; t4[13] = 8; t4[14] = 4; t4[15] = 4; t4[16] = 1; t4[17] = 187; *(uint*)(t4 + 20) = 77; var a = Links.Tcp4(t4, 0); Ok(a.Address.ToString() == "8.8.4.4" && a.Port == 443 && a.PortText == "443 HTTPS" && a.Local == "10.0.0.2:51200" && a.Pid == 77 && a.State == LinkState.Open, "a version 4 row: " + a);
    byte* t6 = stackalloc byte[56]; new Span<byte>(t6, 56).Clear(); t6[24] = 0x20; t6[25] = 1; t6[39] = 9; t6[45] = 80; *(uint*)(t6 + 48) = 3; *(uint*)(t6 + 52) = 78; a = Links.Tcp6(t6, 0); Ok(a.Address.ToString() == "2001::9" && a.Port == 80 && a.State == LinkState.Connecting && a.Pid == 78, "a version 6 row: " + a);
    byte* u4 = stackalloc byte[12]; new Span<byte>(u4, 12).Clear(); u4[4] = 0x14; u4[5] = 0xE9; *(uint*)(u4 + 8) = 79; a = Links.Udp4(u4, 0); Ok(a.Port == 5353 && a.State == LinkState.Waiting && a.Where == "Anyone" && a.Pid == 79, "a waiting port: " + a);
}

// ---- The window ----
Prefs.File = Path.Combine(dir, "settings.json"); File.Delete(Prefs.File); Deskhand.Program.Headless = true;
AppBuilder.Configure<App>().UseSkia().UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false }).WithInterFont().SetupWithoutStarting();
AppRef A(string name, string p) => new(name, p);
var chrome = A("Google Chrome", @"C:\Program Files\Google\Chrome\Application\chrome.exe"); var ps = A("Adobe Photoshop", @"C:\Program Files\Adobe\Photoshop\Photoshop.exe"); var note = A("Notepad", @"C:\Windows\notepad.exe");
Traffic.Fake(new[] { (chrome, 14), (A("Spotify", @"C:\P\Spotify.exe"), 5), (A("Discord", @"C:\P\Discord.exe"), 3), (A("Steam", @"C:\P\steam.exe"), 8), (A("OneDrive", @"C:\P\OneDrive.exe"), 2), (A("Outlook", @"C:\P\olk.exe"), 1), (A("Unity Hub", @"C:\P\Unity Hub.exe"), 0) }.Select((x, i) => new Traffic.Entry(x.Item1, x.Item2, Environment.TickCount64, 100 - i)));
Link K(AppRef a, uint pid, string ip, int port, LinkState s, string? name = null, string type = "TCP") => new(a, pid, type, "192.0.2.10:" + (51000 + pid), System.Net.IPAddress.Parse(ip), port, s, 0, name);
Links.Fake([K(chrome, 1, "203.0.113.20", 443, LinkState.Open, "edge-star.example.net"), K(chrome, 2, "198.51.100.7", 443, LinkState.Open, "cdn.example.org"), K(chrome, 3, "2001:db8::8a2e:370:7334", 443, LinkState.Closing), K(A("Spotify", @"C:\P\Spotify.exe"), 4, "203.0.113.31", 4070, LinkState.Open), K(A("Discord", @"C:\P\Discord.exe"), 5, "203.0.113.90", 443, LinkState.Connecting, "gateway.example.com"),
    K(A("Outlook", @"C:\P\olk.exe"), 6, "192.0.2.44", 993, LinkState.Open, "imap.example.com"), K(A("Steam", @"C:\P\steam.exe"), 7, "198.51.100.61", 443, LinkState.Closed, "store.example.net"), K(A("Host Process for Windows Services", @"C:\Windows\System32\svchost.exe"), 8, "198.51.100.3", 443, LinkState.Open), K(A("Windows", ""), 9, "0.0.0.0", 445, LinkState.Waiting)]);
Ok(Links.Pick(Links.All, "", false, 0, false).Count == 8 && Links.Pick(Links.All, "", true, 0, false).Count == 9, "waiting ports are extra"); Ok(Links.Pick(Links.All, "chrome", true, 0, false).Count == 3 && Links.Pick(Links.All, "993", false, 0, false).Single().App.Name == "Outlook" && Links.Pick(Links.All, "example.org", false, 0, false).Count == 1, "finding by app, port and name"); Ok(Links.Pick(Links.All, "", false, 2, true)[0].Port == 4070, "sorting by port");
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
        foreach (var (pg, i) in new[] { "Windows", "Mouse", "Text bar", "Internet", "General" }.Select((x, i) => (x, i + 2)))
        { w.RequestedThemeVariant = i % 2 == 0 ? ThemeVariant.Dark : ThemeVariant.Light; w.Go(pg); await Shot($"{i}-{pg.ToLower().Replace(' ', '-')}"); }
        w.RequestedThemeVariant = ThemeVariant.Light; w.Go("Internet"); await Pump();
        await Press("Google Chrome. Cut off"); Ok(Prefs.Now.Blocked.Any(b => b.Name == "Google Chrome"), "clicking an app on the map blocks it"); await Shot("7-blocked");
        await Press("Google Chrome, blocked. Let back on"); Ok(!Prefs.Now.Blocked.Any(b => b.Name == "Google Chrome"), "clicking again lets it back on");
        await Press("Google Chrome may use the internet"); Ok(Prefs.Now.Blocked.Any(b => b.Name == "Google Chrome"), "the switch in the list blocks too");
        await Press("Google Chrome, blocked. Let back on"); await Press("Show connections"); Ok(Prefs.Now.NetList, "the list can be opened"); await Shot("10-connections"); w.RequestedThemeVariant = ThemeVariant.Dark; await Shot("11-connections-dark"); w.RequestedThemeVariant = ThemeVariant.Light; await Pump();
        await Press("Connection: cut off Spotify"); Ok(Prefs.Now.Blocked.Any(b => b.Name == "Spotify"), "a connection's app can be cut off"); await Press("Connection: let back on Spotify"); Ok(!Prefs.Now.Blocked.Any(b => b.Name == "Spotify"), "and let back on"); await Press("Waiting ports"); Ok(Prefs.Now.NetWaiting, "waiting ports can be shown"); await Press("Sort by Port"); await Shot("12-connections-sorted"); await Press("Show map"); Ok(!Prefs.Now.NetList, "back to the map");
        w.Go("Mouse"); await Pump(); await Press("Smooth scrolling"); Ok(Prefs.Now.SmoothOn, "smooth scrolling can be switched on"); w.Go("Windows"); await Pump(); await Press("Resize neighbors together"); Ok(!Prefs.Now.SeamOn, "resizing neighbors can be switched off");
        w.Go("Text bar"); await Pump(); await Press("Move Copy up"); Ok(Prefs.Now.Buttons[0].Id == "copy", "buttons can be moved"); await Press("Read aloud"); Ok(Prefs.Now.Buttons.First(b => b.Id == "speak").On, "buttons can be switched on");
        // Keys, colors and apps, the way a person does it
        async Task Keys(Key k, RawInputModifiers m) { w.KeyPress(k, m, PhysicalKey.None, null); w.KeyRelease(k, m, PhysicalKey.None, null); await Pump(60); }
        w.Go("Windows"); await Pump(); await Press("Keys for Left half"); await Keys(Key.C, RawInputModifiers.Control); Ok(!Prefs.Now.Keys.ContainsKey(Spot.Left), "Ctrl C is refused"); await Shot("13-keys-refused");
        await Keys(Key.L, RawInputModifiers.Control | RawInputModifiers.Shift); Ok(Shortcuts.For(Spot.Left, Prefs.Now) == new Combo('L', 6), "new keys are taken over: " + Shortcuts.For(Spot.Left, Prefs.Now)?.Label);
        await Press("Keys for Center"); await Keys(Key.Back, 0); Ok(Shortcuts.For(Spot.Center, Prefs.Now) == null, "Backspace removes the keys"); await Press("Keys for Top half"); await Keys(Key.Escape, 0); Ok(!Prefs.Now.Keys.ContainsKey(Spot.Top) && !Input.Paused, "Esc keeps the old ones");
        await Press("Keys for Top half"); await Keys(Key.A, RawInputModifiers.Control | RawInputModifiers.Alt); Ok(!Prefs.Now.Keys.ContainsKey(Spot.Top), "keys in use are not taken without asking"); await Shot("14-keys-swap"); await Press("Use it for “Top half”"); Ok(Shortcuts.For(Spot.Top, Prefs.Now)?.Label == "Ctrl Alt A" && Shortcuts.For(Spot.Almost, Prefs.Now) == null, "and moved when asked");
        await Press("Start with Shift"); await Press("Start with Alt"); Ok(Prefs.Now.Lead == 6 && Shortcuts.For(Spot.Full, Prefs.Now)?.Label == "Ctrl Shift Enter", "the starting keys can be changed: " + Shortcuts.For(Spot.Full, Prefs.Now)?.Label);
        var kept = Prefs.Parse(File.ReadAllText(Prefs.File!)); Ok(kept.Lead == 6 && kept.Keys[Spot.Left] == new Combo('L', 6) && kept.Keys[Spot.Center].Empty, "shortcuts are saved"); await Press("Reset Left half"); Ok(!Prefs.Now.Keys.ContainsKey(Spot.Left), "one can be reset"); await Press("Reset all shortcuts"); Ok(Prefs.Now.Keys.Count == 0 && Prefs.Now.Lead == 3, "all can be reset");
        Prefs.Set(p => p.SnapSkips = [ps, note]); w.Go("Windows"); await Pump(); await Press("Remove Notepad"); Ok(Prefs.Now.SnapSkips.Single().Same(ps) && Prefs.Parse(File.ReadAllText(Prefs.File!)).SnapSkips.Count == 1, "apps can be taken off the list"); await Pump(); w.GetVisualDescendants().OfType<ScrollViewer>().First(x => x.Extent.Height > 900).ScrollToEnd(); await Shot("15-apps");
        Spotted Sq(AppRef r, double x, double y, double ww, double h) => new(r, "", x, y, ww, h, "1"); Prefs.Set(p => p.Layouts = [new("a", "Work", [Sq(ps, 0, 0, .5, 1), Sq(note, .5, 0, .5, .5), Sq(ps, .5, .5, .5, .5)], new('1', 3)), new("b", "Evening", [Sq(note, .2, .1, .6, .8)])]); w.Go("Windows"); await Pump();
        await Press("Keys for Evening"); await Keys(Key.D1, RawInputModifiers.Control | RawInputModifiers.Alt); await Press("Use it for “Evening”"); Ok(Prefs.Now.Layouts[1].Keys?.Label == "Ctrl Alt 1" && Prefs.Now.Layouts[0].Keys == null, "keys move from one layout to another");
        var ln = w.GetVisualDescendants().OfType<TextBox>().First(t => t.Text == "Evening"); ln.Text = "Movie night"; await Pump(); Ok(Prefs.Now.Layouts[1].Name == "Movie night" && Prefs.Now.Layouts[1].Keys != null, "a layout can be renamed"); ln.BringIntoView(); await Pump(); await Shot("36-layouts");
        w.Remove(Prefs.Now.Layouts[0]); await Pump(); Ok(Prefs.Now.Layouts.Count == 1, "and removed"); await Press("Undo"); Ok(Prefs.Now.Layouts.Count == 2 && Prefs.Now.Layouts[0].Name == "Work", "which can be undone"); Prefs.Set(p => p.Layouts = []);
        foreach (var (step, k) in new[] { (Updater.Step.Found, "found"), (Updater.Step.Loading, "loading"), (Updater.Step.Failed, "failed") }) { Updater.New = new("2.0.0", Release.Home, "", 150_792_160, ""); Updater.Part = .6; Updater.Trouble = "GitHub can't be reached. Is this PC online?"; Updater.Now = step; w.Go("General"); await Shot("37-update-" + k); } Updater.Now = Updater.Step.Idle; Updater.New = null;
        WindowSide.Facts = new() { AwakeApps = ["Notepad"] }; Prefs.Set(p => p.AwakeApps = [note]); w.Go("Keep awake"); await Shot("38-awake-apps"); WindowSide.Facts = new(); Prefs.Set(p => p.AwakeApps = []);
        w.Go("General"); await Pump(); await Press("Cobalt"); Ok(Prefs.Now.Accent == "#2449C9" && Ui.Deep == Accent.Read("#2449C9"), "a color can be picked"); var pc = w.PickColor(); await Pump(); await Shot("16-color", pc); var code = pc.GetVisualDescendants().OfType<TextBox>().First(); var use = pc.GetVisualDescendants().OfType<Button>().Last();
        code.Text = "#12"; await Pump(40); Ok(!use.IsEnabled, "half a code can't be used"); pc.MouseDown(new(300, 60), MouseButton.Left); pc.MouseUp(new(300, 60), MouseButton.Left); await Pump(40); Ok(Accent.Read(code.Text) != null && code.Text != "#2449C9" && use.IsEnabled, "clicking the square picks: " + code.Text); code.Text = "ff7a00"; use.RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(Button.ClickEvent)); await Pump(); Ok(Prefs.Now.Accent == "#FF7A00", "any color works: " + Prefs.Now.Accent);
        await Shot("17-general-orange"); w.RequestedThemeVariant = ThemeVariant.Dark; w.Go("Windows"); await Shot("18-windows-orange"); w.Go("Text bar"); await Shot("19-text-orange"); w.RequestedThemeVariant = ThemeVariant.Light; w.Go("General"); await Pump(); await Press("Reset"); Ok(Prefs.Now.Accent == Accent.First, "and the first color comes back");
        var ed = w.Edit(new BarButton { Custom = true }); await Pump(); var boxes = ed.GetVisualDescendants().OfType<TextBox>().ToList(); var save = ed.GetVisualDescendants().OfType<Button>().Last(); Ok(!save.IsEnabled, "an empty button can't be added");
        boxes[0].Text = "YouTube"; boxes[1].Text = "youtube.com/results?search_query={text}"; await Shot("8-editor", ed); Ok(save.IsEnabled, "a full one can"); save.RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(Button.ClickEvent)); await Pump(); Ok(Prefs.Now.Buttons.Any(b => b.Name == "YouTube"), "own button added");
        w.Go("Windows"); await Pump(); await Press("Swipe on title bars"); Ok(!Prefs.Now.SwipeOn, "swipe can be switched off"); var again = Prefs.Parse(File.ReadAllText(Prefs.File!)); Ok(!again.SwipeOn && again.Buttons.Any(b => b.Name == "YouTube"), "settings are saved");
        var fl = new Window { Width = 760, Height = 620, Content = new StackPanel { Background = Avalonia.Media.Brushes.Gray, Children = { TextBar.View(BarButton.BuiltIn().Where(b => b.Id != "link").ToList(), _ => { }, true, out _), new Panel { Height = 420, Width = 700, Children = { OtherHalf.View([new(1, "Inbox - Outlook", chrome.Path), new(2, "Quarterly plan and everything about it.docx - Word", ps.Path), new(3, "Notepad", note.Path)], _ => { }) } } } } }; fl.Show(); await Shot("9-floating", fl);
        var cp = fl.GetVisualDescendants().OfType<Button>().First(b => AutomationProperties.GetName(b) == "Copy"); Ok(cp.Background is not Avalonia.Media.IGradientBrush, "no accent color without the cursor"); var at = cp.TranslatePoint(new(10, 10), fl)!.Value; fl.MouseMove(at); await Pump();
        Ok(cp.Background is Avalonia.Media.IGradientBrush { GradientStops: var st } && st[1].Color == Accent.Now.Fill, "the accent color under the cursor"); await Shot("9-hover", fl); fl.MouseMove(new(5, 600)); await Pump(); Ok(cp.Background is not Avalonia.Media.IGradientBrush, "and gone again");
        // Online for a while
        w.Go("Internet"); await Pump();
        Prefs.Set(p => { p.NetList = false; p.Block(chrome); }); w.Refresh(); await Pump(); Ok(Prefs.Now.IsCut(chrome), "blocked");
        var hm = w.HowMuch(chrome, Pass.Kind.Connections); await Pump(); await Shot("20-how-much", hm); hm.GetVisualDescendants().OfType<Button>().First(b => b.IsDefault).RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(Button.ClickEvent)); await Pump();
        Ok(Prefs.Now.PassOf(chrome)?.Links == 25 && !Prefs.Now.IsCut(chrome) && Net.Wanted(Prefs.Now).All(x => x.Path != chrome.Path) && Net.Wanted(Prefs.Now, true).Any(x => x.Path == chrome.Path), "let online for 25 connections, and blocked again if Deskhand closes");
        await Shot("21-online-for-a-while"); await Press("Google Chrome may use the internet"); Ok(Prefs.Now.IsCut(chrome) && Prefs.Now.Passes.Count == 0, "the switch ends it");
        // Saving and restoring
        var saved = Backup.Write(Prefs.Now, false); double had = Prefs.Now.Gap; Prefs.Set(p => { p.Gap = 2; p.Blocked = []; }); await w.Restore(saved); w.Go("General"); await Pump(); Ok(Prefs.Now.Gap == had && Prefs.Now.IsCut(chrome), "a saved file brings everything back"); await Shot("22-restored");
        await Press("Undo"); Ok(Prefs.Now.Gap == 2 && Prefs.Now.Blocked.Count == 0, "and that can be undone"); await w.Restore("nonsense"); Ok(Prefs.Now.Gap == 2, "a wrong file changes nothing");
        // Keep awake and startup
        WindowSide.Facts = new() { Awake = true, AwakeUntil = DateTime.UtcNow.AddHours(1) }; w.Go("Keep awake"); await Pump(); await Press("Keep the screen on too"); Ok(!Prefs.Now.AwakeScreen, "the screen may go dark"); await Shot("23-awake"); WindowSide.Facts = new();
        Startup.Fake = ([new("Discord", @"C:\P\Discord.exe", "Run", false, true), new("Steam", @"C:\P\Steam.exe", "Run32", true, false)], [new("VendorSync", "Vendor Sync", @"C:\P\V\sync.exe", 2, true, false), new("Old", "Old Updater", @"C:\P\V\old.exe", 4, false, false), new("Dnscache", "DNS Client", @"C:\Windows\System32\svchost.exe", 2, true, true)],
            [new("Google Chrome", @"C:\P\chrome.exe", [1, 2, 3, 4], 61.4, 2_600_000_000, false, true), new("Spotify", @"C:\P\Spotify.exe", [9], .3, 310_000_000, false, true), new("svchost", @"C:\Windows\System32\svchost.exe", [5], 0, 9_000_000, true, false)]);
        IEnumerable<string?> Named() => w.GetVisualDescendants().OfType<TextBlock>().Select(t => t.Text); w.Go("Startup"); await Pump(); Ok(Named().Contains("Steam") && Named().Contains("Discord"), "shows what opens with Windows"); await Shot("24-startup");
        await Press("Processes"); Ok(Named().Contains("4 processes") && Named().Contains("2.4 GB") && !Named().Contains("svchost"), "shows what runs, without Windows' own"); w.RequestedThemeVariant = ThemeVariant.Dark; await Shot("25-processes"); w.RequestedThemeVariant = ThemeVariant.Light;
        await Press("Services"); Ok(Named().Contains("Vendor Sync") && !Named().Contains("DNS Client"), "shows services of others"); w.GetVisualDescendants().OfType<CheckBox>().First().IsChecked = true; await Pump(); Ok(Named().Contains("DNS Client"), "and Windows' own when asked"); await Shot("26-services");
        // The log and the question
        w.Go("Internet"); await Press("Show log"); Ok(Prefs.Now.NetLog && Named().Contains("The log is off."), "the log is off at first"); await Shot("27-log-off"); long t9 = Journal.Clock; Visit At(long ago, string a, string p, string h, int port, int n, bool inn = false) => new() { At = t9 - ago, Name = a, Path = p, Host = h, Port = port, N = n, Incoming = inn };
        w.Visits = [At(9000, "Google Chrome", chrome.Path, "203.0.113.20", 443, 3), At(60, "updater", @"C:\Users\Public\cache\updater.exe", "198.51.100.23", 4444, 31), At(500, "updater", @"C:\Users\Public\cache\updater.exe", "203.0.113.77", 8080, 2), At(200, "Google Chrome", chrome.Path, "203.0.113.20", 443, 212), At(700, "Remote Desktop Services", @"C:\Windows\System32\svchost.exe", "192.0.2.9", 3389, 1, true)];
        Maker.Of(@"C:\Users\Public\cache\updater.exe"); w.FillLog(); await Press("Keep a log"); Ok(Prefs.Now.LogOn && Named().Contains("4444") && Named().Contains("No known maker") && Named().Contains("Came in"), "the log shows who went where"); await Shot("28-log");
        await Press("Log: Remote Desktop Services"); Ok(Named().Contains("Part of Windows"), "a part of Windows can't be cut off"); w.RequestedThemeVariant = ThemeVariant.Dark; await Shot("29-log-dark"); w.RequestedThemeVariant = ThemeVariant.Light; await Press("Log: updater"); await Press("Cut off"); Ok(Prefs.Now.Blocked.Any(b => b.Name == "updater"), "a program can be cut off from the log");
        await Press("Ask before a new app goes online"); Ok(Prefs.Now.AskOn, "asking can be switched on"); w.Go("General"); await Pump(); Ok(Named().Contains("burnSYMBOL.com"), "the credit is there"); await Shot("30-general");
        var said = Ask.Answer.Later; var qw = new Window { Width = 420, Height = 190, Content = new Panel { Background = Avalonia.Media.Brushes.SteelBlue, Children = { Ui.Mid(Ask.View(@"C:\Users\Public\cache\updater.exe", 1, (_, a) => said = a)) } } }; qw.Show(); await Pump(); await Shot("31-ask", qw); qw.GetVisualDescendants().OfType<Button>().First(b => AutomationProperties.GetName(b) == "Allow").RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(Button.ClickEvent)); Ok(said == Ask.Answer.Allow, "the question can be answered");
        // Battery
        w.Refresh(); await Pump(); Ok(!Named().Contains("Battery"), "no battery page on a PC without one"); Ok(!new Prefs().BatteryUse, "battery use is off unless wanted"); Prefs.Set(p => p.BatteryUse = true); Battery.Fake = new(64, false, false, 9000); long tb = Journal.Clock; Drain D(string? a, string? p, double c, double g = 0) => new() { At = tb, Name = a, Path = p, Cpu = c, Gone = g, Seconds = a == null ? 11_000 : 0, Fresh = a == null };
        w.Drains = [D(null, null, 1000, 36), D("Google Chrome", chrome.Path, 420), D("Windows", "", 260), D("Discord", @"C:\P\Discord.exe", 140), D("Spotify", @"C:\P\Spotify.exe", 60), D("Steam", @"C:\P\steam.exe", 8)]; w.Refresh(); await Press("Battery"); Ok(Named().Contains("36% of the battery went") && Named().Contains("42%") && Named().Contains("under 1%") && Named().Contains("On battery, about 2 h 30 min left"), "the battery page shows what used it"); await Shot("32-battery"); w.RequestedThemeVariant = ThemeVariant.Dark; await Shot("33-battery-dark"); w.RequestedThemeVariant = ThemeVariant.Light; await Press("Keep track of battery use"); Ok(!Prefs.Now.BatteryUse && Named().Any(t => t?.StartsWith("Off. Once you turn it on") == true), "and can be switched off");
        // The window as a program of its own
        Prefs.Set(p => { p.MouseOn = false; p.BarOn = true; p.Gap = 4; }); async Task<bool> Until(Func<bool> f) { for (int i = 0; i < 200 && !f(); i++) await Pump(50); return f(); }
        Side.Again = () => new(Environment.ProcessPath!) { ArgumentList = { typeof(Program).Assembly.Location } }; Side.Show(); Ok(Side.Open, "the window starts"); var kid = System.Diagnostics.Process.GetProcessById((int)Side.Pid);
        Ok(await Until(() => Prefs.Now.MouseOn), "a switch in the window reaches the main program"); Prefs.Set(p => p.BarOn = false); Ok(await Until(() => Prefs.Now.Gap == 20), "a change in the main program reaches the window");
        Ok(Prefs.Parse(File.ReadAllText(Prefs.File!)).Gap == 20, "the main program saves it"); Side.Show(); Ok(Side.Pid == kid.Id, "asked for again, there is still one window"); Side.Trouble = "a test"; Side.Tell();
        Ok(await Until(() => !Side.Open) && kid.HasExited, "closing the window ends its program"); Ok(Prefs.Now.Gap == 22 && Prefs.Now is { MouseOn: true, BarOn: false }, "the last change just before closing isn't lost"); Ok(!Input.Paused, "the shortcuts work again"); Ok(Awake.On && Awake.Until != null, "keep awake goes on after the window closes"); Awake.Stop();
    }
    catch (Exception e) { bad++; Console.WriteLine("FAILED: " + e); }
    stop.Cancel();
});
Dispatcher.UIThread.MainLoop(stop.Token);
Console.WriteLine(bad == 0 ? $"All {n} checks passed" : $"{bad} of {n} failed"); return bad == 0 ? 0 : 1;
