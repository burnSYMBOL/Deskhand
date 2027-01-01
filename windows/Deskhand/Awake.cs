using System.Diagnostics;
using System.Runtime.InteropServices;

namespace Deskhand;

/// <summary>Keeps the PC awake for a while, or while certain apps are open. Windows does the work: Deskhand asks once and takes it back at the end.</summary>
public static class Awake
{
    public static readonly int[] Choices = [15, 30, 60, 120, 300, 480];
    /// <summary>What the user turned on.</summary>
    public static bool On { get; private set; }
    public static DateTime? Until { get; private set; }
    /// <summary>The open apps that keep it awake too.</summary>
    public static List<string> Apps { get; private set; } = [];
    public static bool Any => On || Apps.Count > 0;
    public static event Action? Changed;
    static readonly Lock Gate = new(); static readonly Timer End = new(_ => Check());
    static nint _screen, _system; static List<AppRef> _open = []; static readonly HashSet<string> Excused = []; // apps that may let it sleep until they are opened again

    /// <summary>Whether its time is up. The clock may have been put back, or the PC slept, which Windows' timers don't count: then it goes on for what is left.</summary>
    internal static void Check() { lock (Gate) { if (!On || Until is not { } u) return; if (u > DateTime.UtcNow) { Arm(); return; } Set(false, null, Apps); Remember(); } Changed?.Invoke(); }
    static void Arm() => End.Change(Until is { } u ? (int)Math.Clamp(Math.Ceiling((u - DateTime.UtcNow).TotalMilliseconds) + 20, 1, int.MaxValue) : Timeout.Infinite, Timeout.Infinite);

    public static string Label(int minutes)
    {
        if (minutes == 0) return "Until I turn it off";
        var (h, m) = (minutes / 60, minutes % 60);
        return string.Join(" ", new[] { h > 0 ? $"{h} hour{(h == 1 ? "" : "s")}" : "", m > 0 ? $"{m} minute{(m == 1 ? "" : "s")}" : "" }.Where(s => s != ""));
    }
    /// <summary>Why, in words. "Until 14:30", "Until you turn it off" or "While Blender is open".</summary>
    public static string Why(bool on, DateTime? until, IReadOnlyList<string> apps) => on ? until is { } u ? $"Until {u.ToLocalTime():t}" : "Until you turn it off" : apps.Count switch { 0 => "", 1 => $"While {apps[0]} is open", 2 => $"While {apps[0]} and {apps[1]} are open", 3 => $"While {apps[0]}, {apps[1]} and {apps[2]} are open", var n => $"While {n} apps are open" };
    /// <summary>0 minutes is until it is turned off.</summary>
    public static void Start(int minutes) { lock (Gate) { Set(true, minutes > 0 ? DateTime.UtcNow.AddMinutes(Math.Min(minutes, 1440)) : null, Apps); Remember(); } Changed?.Invoke(); }
    /// <summary>Also lets it sleep while the apps that hold it now stay open.</summary>
    public static void Stop() { lock (Gate) { if (!Any) return; foreach (var a in _open) Excused.Add(a.Id); Set(false, null, []); Remember(); } Changed?.Invoke(); }
    /// <summary>Whether the screen stays on too has changed.</summary>
    public static void Again() { lock (Gate) if (Any) Hold(); }
    /// <summary>These of the listed apps are open now.</summary>
    internal static void Open(List<AppRef> open)
    {
        lock (Gate)
        {
            _open = open; Excused.IntersectWith(open.Select(a => a.Id)); var apps = open.Where(a => !Excused.Contains(a.Id)).Select(a => a.Name).ToList();
            if (apps.SequenceEqual(Apps)) return; Set(On, Until, apps);
        }
        Changed?.Invoke();
    }
    static void Set(bool on, DateTime? until, List<string> apps)
    {
        bool held = Any; On = on; Until = until; Apps = apps;
        Arm();
        if (Any != held) Hold();
    }
    // What the user turned on outlasts Deskhand: an update or a restart of the PC must not end it unnoticed. Only turning it off or its end time does, and never an app that opens or closes.
    internal static string? Note => Prefs.File is { } f ? Path.Combine(Path.GetDirectoryName(f)!, "awake.txt") : null;
    static void Remember()
    {
        if (Note is not { } n) return;
        try { if (On) { Directory.CreateDirectory(Path.GetDirectoryName(n)!); File.WriteAllText(n, Until?.ToString("O", System.Globalization.CultureInfo.InvariantCulture) ?? "on"); } else if (File.Exists(n)) File.Delete(n); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Program.Log("Keep awake: " + e.Message); }
    }
    /// <summary>Once, when Deskhand starts.</summary>
    internal static void Resume()
    {
        string t; try { if (Note is not { } n || !File.Exists(n)) return; t = File.ReadAllText(n).Trim(); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Program.Log("Keep awake: " + e.Message); return; }
        DateTime? until = null; if (t != "on") until = DateTime.TryParseExact(t, "O", System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.RoundtripKind, out var u) ? u : DateTime.MinValue;
        lock (Gate) { bool go = until is not { } x || x > DateTime.UtcNow; Set(go, go ? until : null, Apps); Remember(); }
        Changed?.Invoke();
    }
    static void Hold()
    {
        foreach (var h in new[] { _screen, _system }) if (h != 0) Win.CloseHandle(h); _screen = _system = 0;
        if (Any && OperatingSystem.IsWindows()) { Ask(ref _system, 1); if (Prefs.Now.AwakeScreen) Ask(ref _screen, 0); }
    }

    static void Ask(ref nint h, int kind)
    {
        var r = new Reason { Version = 0, Flags = 1, Text = "Deskhand keeps this PC awake" };
        h = PowerCreateRequest(ref r); if (h is 0 or -1) { h = 0; Program.Log("Keep awake: " + Marshal.GetLastWin32Error()); return; }
        PowerSetRequest(h, kind);
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct Reason { public uint Version, Flags; [MarshalAs(UnmanagedType.LPWStr)] public string Text; nint _a, _b; }
    [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern nint PowerCreateRequest(ref Reason r);
    [DllImport("kernel32", SetLastError = true)] static extern bool PowerSetRequest(nint h, int kind);
}

/// <summary>Windows says when the PC is back from sleep. Timers stood still in the meantime, so what ends at a certain time is looked at once.</summary>
static unsafe class Woke
{
    [StructLayout(LayoutKind.Sequential)] struct Subscribe { public delegate* unmanaged[Stdcall]<nint, uint, nint, uint> Callback; public nint Context; }
    [DllImport("powrprof")] static extern uint PowerRegisterSuspendResumeNotification(uint flags, in Subscribe s, out nint handle);
    static nint _h;
    public static void Listen() { if (!OperatingSystem.IsWindows() || _h != 0) return; var s = new Subscribe { Callback = &Told }; uint no = PowerRegisterSuspendResumeNotification(2, s, out _h); if (no != 0) Program.Log("Waking up: " + no); }
    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvStdcall)])] static uint Told(nint c, uint kind, nint setting) { if (kind == 4) BatteryUse.Sleep(true); if (kind == 0x12) Task.Run(() => { BatteryUse.Sleep(false); Awake.Check(); Avalonia.Threading.Dispatcher.UIThread.Post(() => { Passes.Update(); Night.Update(); App.Look(); }); }); return 0; }
}

/// <summary>Knows which of the listed apps are open, without looking over and over: an app that comes to the front may be new, and Windows itself says when one ends.</summary>
static class AwakeApps
{
    static readonly Lock Gate = new(); static readonly Dictionary<int, (Process P, AppRef App)> Held = []; static List<AppRef> _list = []; static long _looked;
    internal static Func<int, string?> PathOf = pid => Win.PathOf((uint)pid);

    /// <summary>After any change of the settings.</summary>
    public static void Update()
    {
        var l = Prefs.Now.AwakeApps; lock (Gate) { if (l.SequenceEqual(_list)) return; _list = l; foreach (var k in Held.Where(h => !l.Any(a => a.Same(h.Value.App))).Select(h => h.Key).ToList()) { Held[k].P.Dispose(); Held.Remove(k); } }
        Task.Run(Look);
    }
    /// <summary>Another window came to the front. Only then can an app have been opened by the user, so nothing has to be watched in between.</summary>
    public static void Front() { if (_list.Count == 0) return; long t = Environment.TickCount64; if (t - _looked < 2000) { if (_soon) return; _soon = true; Task.Delay(2000).ContinueWith(_ => { _soon = false; Look(); }); return; } Task.Run(Look); }
    static volatile bool _soon;
    internal static void Look()
    {
        lock (Gate)
        {
            _looked = Environment.TickCount64;
            foreach (var a in _list)
                foreach (var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(a.Path)))
                {
                    if (Held.ContainsKey(p.Id) || !a.Is(PathOf(p.Id))) { p.Dispose(); continue; }
                    int id = p.Id; Held[id] = (p, a);
                    // Windows doesn't let us wait for apps that run as administrator: those are looked at again when the window in front changes.
                    try { p.Exited += (_, _) => Task.Run(() => Gone(id)); p.EnableRaisingEvents = true; } catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { }
                }
            foreach (var k in Held.Keys.ToList()) if (PathOf(k) == null) { Held[k].P.Dispose(); Held.Remove(k); }
            Tell();
        }
    }
    static void Gone(int id) { lock (Gate) { if (!Held.Remove(id, out var h)) return; h.P.Dispose(); Tell(); } }
    static void Tell() => Awake.Open([.. _list.Where(a => Held.Values.Any(h => h.App.Same(a)))]);
}
