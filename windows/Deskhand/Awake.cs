using System.Runtime.InteropServices;

namespace Deskhand;

/// <summary>Keeps the PC awake for a while. Windows does the work: Deskhand asks once and takes it back at the end. Always off when Deskhand starts.</summary>
public static class Awake
{
    public static readonly int[] Choices = [15, 30, 60, 120, 300, 480];
    public static bool On { get; private set; }
    public static DateTime? Until { get; private set; }
    public static event Action? Changed;
    static readonly Lock Gate = new(); static readonly Timer End = new(_ => { bool over; lock (Gate) over = On && Until is { } u && u <= DateTime.UtcNow; if (over) Stop(); });
    static nint _screen, _system;

    public static string Label(int minutes)
    {
        if (minutes == 0) return "Until I turn it off";
        var (h, m) = (minutes / 60, minutes % 60);
        return string.Join(" ", new[] { h > 0 ? $"{h} hour{(h == 1 ? "" : "s")}" : "", m > 0 ? $"{m} minute{(m == 1 ? "" : "s")}" : "" }.Where(s => s != ""));
    }
    /// <summary>0 minutes is until it is turned off.</summary>
    public static void Start(int minutes) => Hold(minutes > 0 ? DateTime.UtcNow.AddMinutes(Math.Min(minutes, 1440)) : null);
    static void Hold(DateTime? until)
    {
        lock (Gate)
        {
            Let(); On = true; Until = until;
            if (OperatingSystem.IsWindows()) { Ask(ref _system, 1); if (Prefs.Now.AwakeScreen) Ask(ref _screen, 0); }
            End.Change(until is { } u ? Math.Max(1, (int)Math.Ceiling((u - DateTime.UtcNow).TotalMilliseconds) + 20) : Timeout.Infinite, Timeout.Infinite);
        }
        Changed?.Invoke();
    }
    public static void Stop() { lock (Gate) { if (!On) return; Let(); End.Change(Timeout.Infinite, Timeout.Infinite); On = false; Until = null; } Changed?.Invoke(); }
    /// <summary>Whether the screen stays on too has changed.</summary>
    public static void Again() { if (On) Hold(Until); }

    static void Ask(ref nint h, int kind)
    {
        var r = new Reason { Version = 0, Flags = 1, Text = "Deskhand keeps this PC awake" };
        h = PowerCreateRequest(ref r); if (h is 0 or -1) { h = 0; Program.Log("Keep awake: " + Marshal.GetLastWin32Error()); return; }
        PowerSetRequest(h, kind);
    }
    static void Let() { foreach (var h in new[] { _screen, _system }) if (h != 0) Win.CloseHandle(h); _screen = _system = 0; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct Reason { public uint Version, Flags; [MarshalAs(UnmanagedType.LPWStr)] public string Text; nint _a, _b; }
    [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern nint PowerCreateRequest(ref Reason r);
    [DllImport("kernel32", SetLastError = true)] static extern bool PowerSetRequest(nint h, int kind);
}
