using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Platform;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using Avalonia.Threading;

namespace Deskhand;

public static class Program
{
    /// <summary>Set by the checks: no moving pictures, no Windows features.</summary>
    public static bool Headless { get; set; }
    /// <summary>This copy only shows the settings window.</summary>
    public static bool Window { get; set; }
    static readonly string LogFile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Deskhand", "log.txt");
    internal static EventWaitHandle? ShowSignal;

    [STAThread]
    public static int Main(string[] args)
    {
        Sys.Log = Log;
        if (args is ["--firewall", var pipe]) return Keeper.Run(pipe, Once.Obey);
        if (args is ["--change", var change]) return Startup.Perform(change);
        if (args is ["--fix-wheel"]) return Wheel.Fix();
        if (args is ["--after", var before]) Updater.After(before); // an update: the one before has to end first
        AppDomain.CurrentDomain.UnhandledException += (_, e) => Log("Stopped: " + e.ExceptionObject);
        TaskScheduler.UnobservedTaskException += (_, e) => { Log("Task: " + e.Exception); e.SetObserved(); };
        if (args is ["--window", ..])
        {
            Window = true;
            try { return BuildAvaloniaApp().StartWithClassicDesktopLifetime(args, ShutdownMode.OnExplicitShutdown); } catch (Exception e) { Log("The window could not start: " + e); return 1; }
        }
        using var one = new Mutex(true, "Deskhand.One", out bool first);
        ShowSignal = new EventWaitHandle(false, EventResetMode.AutoReset, "Deskhand.Show");
        if (!first) { Win.AllowSetForegroundWindow(uint.MaxValue); ShowSignal.Set(); return 0; } // already running: ask that one to show its window
        try { Log("Started " + Version); return BuildAvaloniaApp().StartWithClassicDesktopLifetime(args, ShutdownMode.OnExplicitShutdown); }
        catch (Exception e) { Log("Could not start: " + e); return 1; }
    }
    public static string Version => typeof(Program).Assembly.GetName().Version?.ToString(3) ?? "";
    public static AppBuilder BuildAvaloniaApp() => AppBuilder.Configure<App>().UsePlatformDetect().WithInterFont();

    internal static Action<MainWindow>? WindowReady; // for the checks
    static readonly Lock Gate = new();
    public static void Log(string line)
    {
        if (Headless) { Console.WriteLine("log: " + line); return; }
        lock (Gate)
            try { Directory.CreateDirectory(Path.GetDirectoryName(LogFile)!); if (File.Exists(LogFile) && new FileInfo(LogFile).Length > 500_000) File.Delete(LogFile); File.AppendAllText(LogFile, $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] {line}{Environment.NewLine}"); } catch { }
    }
}

/// <summary>Opening with Windows.</summary>
static class StartUp
{
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Run";
    public static bool On { get { if (!OperatingSystem.IsWindows()) return true; using var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(Key); return k?.GetValue("Deskhand") is string; } }
    public static void Set(bool on)
    {
        if (!OperatingSystem.IsWindows()) return;
        try { using var k = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(Key); if (on) k.SetValue("Deskhand", $"\"{Environment.ProcessPath}\" --quiet"); else k.DeleteValue("Deskhand", false); } catch (Exception e) { Program.Log("Start with Windows: " + e.Message); }
    }
}

public sealed class App : Application
{
    MainWindow? _w; TrayIcon? _tray;
    readonly ColorPaletteResources _dark = new() { RegionColor = Avalonia.Media.Color.Parse("#15171C") }, _light = new() { RegionColor = Avalonia.Media.Color.Parse("#F4F5F7") };
    /// <summary>Sliders, lists and text boxes follow the accent color too.</summary>
    void Paint() { var a = Accent.Now; if (_dark.Accent != a.FillDark) _dark.Accent = a.FillDark; if (_light.Accent != a.Fill) _light.Accent = a.Fill; }
    public override void Initialize()
    {
        Name = "Deskhand"; RequestedThemeVariant = ThemeVariant.Default;
        Styles.Add(new FluentTheme { Palettes = { [ThemeVariant.Dark] = _dark, [ThemeVariant.Light] = _light } });
        Paint(); Prefs.Changed += Paint;
    }
    public override void OnFrameworkInitializationCompleted()
    {
        base.OnFrameworkInitializationCompleted();
        if (ApplicationLifetime is not IClassicDesktopStyleApplicationLifetime life) return;
        Dispatcher.UIThread.UnhandledException += (_, e) => { Program.Log("Window: " + e.Exception); e.Handled = true; };
        if (Program.Window)
        {
            void Front(string page = "") { if (_w == null) return; if (page != "") _w.Go(page); _w.Show(); if (_w.WindowState == WindowState.Minimized) _w.WindowState = WindowState.Normal; _w.Activate(); }
            // With the window goes the whole program, and with that every bit of memory it used.
            WindowSide.Start(() => { Paint(); _w = new MainWindow(); _w.Closed += (_, _) => life.Shutdown(); Front(); Program.WindowReady?.Invoke(_w); }, Front, () => _w?.Refresh(), f => _w?.Heard(f));
            return;
        }
        Prefs.Load(); Paint();
        if (OperatingSystem.IsWindows() && Prefs.Now.AskKnown.Any(k => Sys.Has(k, @"\steamapps"))) { var games = Newcomer.Games(Prefs.Now.AskKnown, d => { try { return Directory.GetDirectories(d); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return []; } }); if (games.Count != Prefs.Now.AskKnown.Count || !games.SequenceEqual(Prefs.Now.AskKnown)) Prefs.Set(p => p.AskKnown = games); }
        bool left = Prefs.Now.Passes.Count > 0; if (left) Prefs.Set(p => p.Passes = []);
        Prefs.Changed += Passes.Update; Prefs.Changed += SeamDrag.Changed;
        Prefs.Changed += Ask.Update; Prefs.Changed += Journal.Update; Journal.Update(); Prefs.Changed += BatteryUse.Update; BatteryUse.Update(); life.Exit += (_, _) => { Journal.Finish(); BatteryUse.Finish(); };
        // Deskhand was stopped before it could block these again, or programs were left waiting for an answer, or it has to watch for new ones.
        Task.Run(async () => { if ((left || Prefs.Now.AskOn || Prefs.Now.LogOn || Net.Left()) && await Net.Apply() is { } no) { Program.Log(no); Side.Trouble = Prefs.Now.AskOn ? "Nobody is watching for new apps. " + no : Prefs.Now.LogOn ? "The log isn't running. " + no : no; Side.Tell(); }
            if (Prefs.Now is var had && Prefs.Parse(had.Text()).Follow(Net.Current)) await Dispatcher.UIThread.InvokeAsync(() => Prefs.Set(p => p.Follow(Net.Current)));
            await Net.Renew(); });
        Prefs.Changed += Net.Watch; Net.Watch(); Woke.Listen();
        if (StartUp.On) StartUp.Set(true); // the program may have been moved since
        Updater.Clean(); Prefs.Changed += Homes.Update; Homes.Update(); Prefs.Changed += StartNews.Update; StartNews.Update(); Prefs.Changed += AwakeApps.Update; Awake.Resume(); AwakeApps.Update();
        Input.Start(); SeamDrag.Changed(); Tray(); Prefs.Changed += Tray; Awake.Changed += () => Dispatcher.UIThread.Post(Tray);
        bool screen = Prefs.Now.AwakeScreen; Prefs.Changed += () => { if (screen != Prefs.Now.AwakeScreen) { screen = Prefs.Now.AwakeScreen; Awake.Again(); } };
        new Thread(() => { while (Program.ShowSignal!.WaitOne()) Dispatcher.UIThread.Post(() => Open()); }) { IsBackground = true }.Start();
        if (!Prefs.Now.Welcomed || life.Args?.Contains("--quiet") != true) Open(life.Args?.Contains("--after") == true ? "General" : "");
    }
    static void Open(string page = "") => Side.Show(page);
    /// <summary>Ends all of Deskhand, also when asked in the window.</summary>
    internal static void Quit() { if (Program.Window) { WindowSide.Send("quit"); return; } (Current?.ApplicationLifetime as IClassicDesktopStyleApplicationLifetime)?.Shutdown(); }
    void Tray()
    {
        if (!Prefs.Now.Tray) { _tray?.Dispose(); _tray = null; return; }
        _tray ??= new TrayIcon { Icon = new WindowIcon(AssetLoader.Open(new Uri("avares://Deskhand/app.ico"))), ToolTipText = "Deskhand", IsVisible = true };
        _tray.Clicked -= Clicked; _tray.Clicked += Clicked;
        var m = new NativeMenu();
        void Add(string t, Action a, bool? on = null) { var i = new NativeMenuItem(t); if (on is { } v) { i.ToggleType = MenuItemToggleType.CheckBox; i.IsChecked = v; } i.Click += (_, _) => a(); m.Items.Add(i); }
        Add("Last two side by side", () => FromMenu(Spot.Pair));
        var layouts = new NativeMenu(); void Lay(string t, Action a) { var i = new NativeMenuItem(t); i.Click += (_, _) => a(); layouts.Items.Add(i); }
        foreach (var l in Prefs.Now.Layouts) Lay(l.Name, () => Layouts.Put(l.Id)); if (layouts.Items.Count > 0) layouts.Items.Add(new NativeMenuItemSeparator());
        Lay("Save the windows as they are now", () => Layouts.Save(null, () => Open("Windows"))); m.Items.Add(new NativeMenuItem("Layouts") { Menu = layouts });
        m.Items.Add(new NativeMenuItemSeparator());
        foreach (var (name, get, set) in MainWindow.Features) Add(name, () => { bool v = !get(Prefs.Now); if (name == "Internet") { Block(v); return; } Prefs.Set(p => set(p, v)); }, get(Prefs.Now));
        m.Items.Add(new NativeMenuItemSeparator());
        var awake = new NativeMenu(); void Hours(string t, Action a) { var i = new NativeMenuItem(t); i.Click += (_, _) => a(); awake.Items.Add(i); }
        if (Awake.Any) { var why = Awake.Why(Awake.On, Awake.Until, Awake.Apps); Hours($"Turn off (awake {char.ToLower(why[0])}{why[1..]})", Awake.Stop); awake.Items.Add(new NativeMenuItemSeparator()); }
        Hours(Awake.Label(0), () => Awake.Start(0)); foreach (var n in Awake.Choices) Hours("For " + Awake.Label(n), () => Awake.Start(n));
        m.Items.Add(new NativeMenuItem(Awake.Any ? "Keep awake (on)" : "Keep awake") { Menu = awake }); _tray.ToolTipText = Awake.Any ? "Deskhand. Keeping this PC awake" : "Deskhand";
        m.Items.Add(new NativeMenuItemSeparator());
        Add("Open Deskhand", () => Open()); Add("Quit Deskhand", Quit);
        _tray.Menu = m;
    }
    /// <summary>Turns blocking on or off. If Windows says no, the switch goes back, so it never claims something that isn't so.</summary>
    async void Block(bool on)
    {
        Prefs.Set(p => p.NetOn = on);
        if (await Task.Run(Net.Apply) is { } no) { Program.Log(no); Prefs.Set(p => p.NetOn = !on); }
    }
    void Clicked(object? s, EventArgs e) => Open();
    /// <summary>Opening the menu took the keyboard away from the window that was in front, so bring that one back first.</summary>
    static async void FromMenu(Spot s) { await Task.Delay(150); var h = Mover.Open().FirstOrDefault(); if (h != 0) { Win.SetForegroundWindow(h); await Task.Delay(80); Mover.Do(s); } }
}
