using System.Runtime.InteropServices;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>A warm color over every screen in the evening. Windows itself lays it over the picture, so nothing runs while it is on, and it is gone should Deskhand ever stop.</summary>
static unsafe class Night
{
    public static readonly double[] None = [1, 1, 1]; static double[] _now = None; static Timer? _timer; static bool _ready, _told;
    [DllImport("Magnification", SetLastError = true)] static extern bool MagInitialize();
    [DllImport("Magnification")] static extern bool MagUninitialize();
    [DllImport("Magnification", SetLastError = true)] static extern bool MagSetFullscreenColorEffect(float* matrix);

    /// <summary>What red, green and blue are multiplied with. The color goes from yellow over orange to red.</summary>
    public static double[] Tint(double strong, double color)
    {
        double s = Math.Clamp(strong, 0, 1), c = Math.Clamp(color, 0, 1); double[] yellow = [1, .86, .3], orange = [1, .56, .1], red = [1, .14, .04];
        return [.. Enumerable.Range(0, 3).Select(i => c < .5 ? yellow[i] + (orange[i] - yellow[i]) * c * 2 : orange[i] + (red[i] - orange[i]) * (c - .5) * 2).Select(x => 1 + (x - 1) * s)];
    }
    /// <summary>Whether it is that time, also over midnight. The same time twice means always.</summary>
    public static bool Due(int minute, int from, int to) => from == to || (from < to ? minute >= from && minute < to : minute >= from || minute < to);
    /// <summary>When that changes next.</summary>
    public static DateTime? Next(DateTime now, int from, int to) => from == to ? null : new[] { from, to }.Select(m => now.Date.AddMinutes(m)).Select(t => t <= now ? t.AddDays(1) : t).Min();
    public static bool Wanted(Prefs p, DateTime now) => p.NightOn && (!p.NightTimed || Due(now.Hour * 60 + now.Minute, p.NightFrom, p.NightTo));
    internal static float[] Matrix(double[] t) { var m = new float[25]; for (int i = 0; i < 5; i++) m[i * 6] = i < 3 ? (float)t[i] : 1; return m; }

    /// <summary>On the main thread. With set hours there is one timer, for the next change.</summary>
    public static void Update()
    {
        var p = Prefs.Now; _timer?.Dispose(); _timer = null; var now = DateTime.Now; Show(Wanted(p, now) ? Tint(p.NightStrong, p.NightColor) : None);
        if (p is { NightOn: true, NightTimed: true } && Next(now, p.NightFrom, p.NightTo) is { } at) _timer = new(_ => Dispatcher.UIThread.Post(Update), null, (long)Math.Max(500, (at.ToUniversalTime() - now.ToUniversalTime()).TotalMilliseconds + 500), Timeout.Infinite);
    }
    internal static bool Waiting => _timer != null;
    public static void Flip() => Prefs.Set(p => p.NightOn = !p.NightOn);
    static void Show(double[] t)
    {
        if (!OperatingSystem.IsWindows() || t.SequenceEqual(_now)) return;
        try
        {
            if (!_ready && !(_ready = MagInitialize())) { Say("" + Marshal.GetLastPInvokeError()); return; }
            bool ok; fixed (float* m = Matrix(t)) ok = MagSetFullscreenColorEffect(m); if (!ok) { Say("" + Marshal.GetLastPInvokeError()); return; }
            _now = t; if (t.SequenceEqual(None)) { MagUninitialize(); _ready = false; }
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException) { Say(e.Message); }
    }
    static void Say(string no) { if (!_told) Program.Log("Night light: " + no); _told = true; }
    public static void Finish() => Show(None);
}
