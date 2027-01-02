using System.Diagnostics;
using System.Text.Json;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>What the main program tells the settings window.</summary>
public sealed class Facts
{
    public List<Owner> Taken { get; set; } = [];
    /// <summary>How many opens or connections each pass has used.</summary>
    public Dictionary<string, int> Used { get; set; } = [];
    public string? Trouble { get; set; }
    public bool Awake { get; set; }
    public DateTime? AwakeUntil { get; set; }
    public List<string> AwakeApps { get; set; } = [];
    public bool AnyAwake => Awake || AwakeApps.Count > 0;
    public string? LayoutNote { get; set; }
    public string? SaverTrouble { get; set; }
}

/// <summary>
/// The settings window is a program of its own: this same one, started with --window. When the window closes it ends, and Windows has all its memory back.
/// The two talk through the pipes a program is started with, one line at a time: a word, a space and JSON. Nobody else can listen or join in.
/// </summary>
public static class Side
{
    static Process? _p; static StreamWriter? _to; static string _told = ""; static bool _hearing, _telling; static TaskCompletionSource<bool>? _asked;
    /// <summary>How to start this program again. The checks run it another way.</summary>
    internal static Func<ProcessStartInfo> Again = () => new(Environment.ProcessPath!);
    public static bool Open => _p != null;
    public static uint Pid => (uint)(_p?.Id ?? 0);
    internal static string? Trouble;
    static bool _set;

    public static void Show(string page = "")
    {
        if (!_set) { _set = true; Prefs.Changed += () => { if (!_hearing) Send("prefs", Prefs.Now.Text()); }; Input.TakenChanged += Tell; Awake.Changed += () => Dispatcher.UIThread.Post(Tell); }
        if (_p is { HasExited: false }) { if (OperatingSystem.IsWindows()) Win.AllowSetForegroundWindow(Pid); Send("show", page); return; }
        try
        {
            var i = Again(); i.ArgumentList.Add("--window"); i.UseShellExecute = false; i.RedirectStandardInput = i.RedirectStandardOutput = true; i.StandardInputEncoding = i.StandardOutputEncoding = new System.Text.UTF8Encoding(false);
            var p = Process.Start(i)!; _p = p; _to = p.StandardInput; _told = "";
            new Thread(() => { try { while (p.StandardOutput.ReadLine() is { } l) { var line = l; Dispatcher.UIThread.Post(() => Got(line)); } } catch (Exception e) { Program.Log("Window: " + e.Message); } p.WaitForExit(); Dispatcher.UIThread.Post(() => Closed(p)); }) { IsBackground = true, Name = "window" }.Start();
            Send("prefs", Prefs.Now.Text()); if (page != "") Send("show", page); Tell();
        }
        catch (Exception e) { Program.Log("The window did not open: " + e.Message); }
    }
    static void Closed(Process p) { if (_p != p) return; _p = null; _to = null; Input.Paused = false; _asked?.TrySetResult(false); bool fine = false; try { fine = p.ExitCode == 0; } catch { } p.Dispose(); App.Closed(fine); }
    static void Send(string word, string json) { try { _to?.WriteLine(word + " " + json); _to?.Flush(); } catch (Exception e) when (e is IOException or ObjectDisposedException or InvalidOperationException) { } }

    static async void Got(string line)
    {
        int s = line.IndexOf(' '); var (word, rest) = s < 0 ? (line, "") : (line[..s], line[(s + 1)..]);
        try
        {
            switch (word)
            {
                case "prefs": _hearing = true; try { Prefs.Take(Prefs.Parse(rest)); } finally { _hearing = false; } break;
                case "paused": Input.Paused = rest == "1"; break;
                case "apply": Send("applied", JsonSerializer.Serialize(await Task.Run(Net.Apply))); Trouble = null; Tell(); break;
                case "once": Send("onced", JsonSerializer.Serialize(await Task.Run(() => Net.AskOnce(rest == "1")))); break;
                case "raised": _asked?.TrySetResult(rest == "1"); break;
                case "quit": App.Quit(); break;
                case "clearlog": Journal.Clear(); break;
                case "clearuse": BatteryUse.Clear(); break;
                case "layout": Layouts.Put(rest); break;
                case "savelayout": Layouts.Save(rest == "" ? null : rest); break;
                case "installed": Installed.Open(); App.Quit(); break;
                case "restart": Updater.StartAgain(); App.Quit(); break;
                case "awake": if (int.TryParse(rest, out int n) && n >= 0) Awake.Start(n); else Awake.Stop(); break;
            }
        }
        catch (Exception e) { Program.Log("From the window: " + e.Message); }
    }
    /// <summary>Something the window shows may have changed. Several changes at once go out together.</summary>
    public static void Tell()
    {
        if (!Dispatcher.UIThread.CheckAccess()) { Dispatcher.UIThread.Post(Tell); return; } // a timer made on another thread would never run
        if (_p == null || _telling) return;
        _telling = true;
        DispatcherTimer.RunOnce(() => { _telling = false; var f = JsonSerializer.Serialize(new Facts { Taken = [.. Input.Taken], Used = Passes.Used, Trouble = Trouble, Awake = Awake.On, AwakeUntil = Awake.Until, AwakeApps = Awake.Apps, LayoutNote = Layouts.Note, SaverTrouble = Saver.Trouble }); if (f != _told) { _told = f; Send("facts", f); } }, TimeSpan.FromMilliseconds(50));
    }
    /// <summary>Has the window ask for administrator rights. Windows only shows that question right away for the program in front.</summary>
    public static async Task<bool> Raise(string args)
    {
        var t = _asked = new(TaskCreationOptions.RunContinuationsAsynchronously);
        Dispatcher.UIThread.Post(() => Send("raise", args));
        return await t.Task;
    }
}

/// <summary>The window's end.</summary>
public static class WindowSide
{
    static readonly Lock Gate = new(); static StreamWriter _out = null!; static TaskCompletionSource<string?>? _applied, _onced; static bool _hearing;
    public static Facts Facts { get; internal set; } = new();

    public static void Start(Action ready, Action<string> show, Action changed, Action<Facts> facts)
    {
        _out = new StreamWriter(Console.OpenStandardOutput(), new System.Text.UTF8Encoding(false)) { AutoFlush = true };
        var from = new StreamReader(Console.OpenStandardInput(), new System.Text.UTF8Encoding(false)); Console.SetOut(TextWriter.Null); // anything else that prints would spoil the lines
        Prefs.File = null; Prefs.Changed += () => { if (!_hearing) Send("prefs", Prefs.Now.Text()); };
        bool first = true;
        new Thread(() =>
        {
            try { while (from.ReadLine() is { } l) { var line = l; Dispatcher.UIThread.Post(() => Got(line)); } } catch (Exception e) { Program.Log("Main program: " + e.Message); }
            Environment.Exit(0); // the main program has ended
        }) { IsBackground = true }.Start();
        void Got(string line)
        {
            int s = line.IndexOf(' '); var (word, rest) = (line[..s], line[(s + 1)..]);
            switch (word)
            {
                case "prefs": _hearing = true; try { Prefs.Take(Prefs.Parse(rest)); } finally { _hearing = false; } if (first) { first = false; ready(); } else changed(); break;
                case "facts": Facts = JsonSerializer.Deserialize<Facts>(rest)!; Input.HeardTaken([.. Facts.Taken]); facts(Facts); break;
                case "show": show(rest); break;
                case "applied": _applied?.TrySetResult(JsonSerializer.Deserialize<string?>(rest)); break;
                case "onced": _onced?.TrySetResult(JsonSerializer.Deserialize<string?>(rest)); break;
                case "raise": Send("raised", Net.Raise(rest) ? "1" : "0"); break;
            }
        }
    }
    public static void Send(string word, string rest = "") { lock (Gate) try { _out.WriteLine(word + " " + rest); } catch (IOException) { } }
    public static Task<string?> Once(bool on) { _onced = new(TaskCreationOptions.RunContinuationsAsynchronously); Send("once", on ? "1" : "0"); return _onced.Task; }
    public static Task<string?> Apply() { _applied = new(TaskCreationOptions.RunContinuationsAsynchronously); Send("apply"); return _applied.Task; }
}
