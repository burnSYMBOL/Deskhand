using System.Runtime.InteropServices;

namespace Deskhand;

/// <summary>How much each app downloaded and uploaded. Windows counts that anyway and keeps it for about a month; this only asks for it while the page is open.</summary>
static unsafe class DataUse
{
    public sealed record Row(AppRef App, double Down, double Up) { public double All => Down + Up; }
    public static readonly (string Name, int Days)[] Spans = [("Today", 1), ("7 days", 7), ("30 days", 30)];
    internal static List<Row>? Fake; static readonly Lock Gate = new();
    public static string Text(double b) => b < 1000 ? $"{b:0} B" : b < 1e6 ? $"{b / 1e3:0} KB" : b < 1e9 ? FormattableString.Invariant($"{b / 1e6:0.0} MB") : FormattableString.Invariant($"{b / 1e9:0.00} GB");

    /// <summary>Parts of Windows count as one, and so do several entries for the same program.</summary>
    internal static List<Row> Sum(IEnumerable<(string Id, string Name, double Down, double Up)> all, Func<string, string?> path, string windows) => [.. all.Select(x =>
    {
        var p = x.Id.Contains('\\') ? path(x.Id) : null; var file = Sys.FileOf(x.Id);
        var a = p is { Length: > 0 } ? windows != "" && p.StartsWith(windows + "\\", StringComparison.OrdinalIgnoreCase) ? new(BatteryUse.Own, "") : Traffic.Name(p) : p == "" || x.Id is "" or "System" ? new AppRef(BatteryUse.Own, "") : new AppRef(x.Name != "" ? x.Name : x.Id.Contains('\\') ? file : Spy.Store(x.Id), "");
        return new Row(a, x.Down, x.Up);
    }).GroupBy(r => r.App.Path != "" ? r.App.Id : r.App.Name).Select(g => new Row(g.First().App, g.Sum(r => r.Down), g.Sum(r => r.Up))).Where(r => r.All > 0).OrderByDescending(r => r.All)];

    /// <summary>Null when Windows doesn't say. Takes a moment, so never on the window's thread.</summary>
    public static List<Row>? Read(int days)
    {
        if (Fake != null) return Fake; if (!OperatingSystem.IsWindows()) return null;
        lock (Gate)
            try { var l = Ask(DateTime.Today.AddDays(1 - days).ToUniversalTime().ToFileTimeUtc(), DateTime.UtcNow.ToFileTimeUtc()); return l == null ? null : Sum(l, Disks.Path, Sys.Windows); }
            catch (Exception e) when (e is COMException or DllNotFoundException or EntryPointNotFoundException) { Program.Log("Data: " + e.Message); return null; }
    }

    // ---- Windows' network list. It is a Windows Runtime class, called here by the place of each function. The first six of every class are the same. ----
    [DllImport("combase", CharSet = CharSet.Unicode)] static extern int WindowsCreateString(string s, int n, out nint h);
    [DllImport("combase")] static extern int WindowsDeleteString(nint h);
    [DllImport("combase")] static extern char* WindowsGetStringRawBuffer(nint h, out int n);
    [DllImport("combase")] static extern int RoGetActivationFactory(nint name, in Guid iid, out nint f);
    static void* At(nint o, int i) => (*(void***)o)[i];
    static nint Out(nint o, int i) { nint r = 0; Must(((delegate* unmanaged[Stdcall]<nint, nint*, int>)At(o, i))(o, &r)); return r; }
    static nint Item(nint o, uint n) { nint r = 0; Must(((delegate* unmanaged[Stdcall]<nint, uint, nint*, int>)At(o, 6))(o, n, &r)); return r; }
    static uint Count(nint o) { uint n = 0; Must(((delegate* unmanaged[Stdcall]<nint, uint*, int>)At(o, 7))(o, &n)); return n; }
    static ulong Number(nint o, int i) { ulong n = 0; Must(((delegate* unmanaged[Stdcall]<nint, ulong*, int>)At(o, i))(o, &n)); return n; }
    static string Words(nint o, int i) { nint h = Out(o, i); try { var p = WindowsGetStringRawBuffer(h, out int n); return new string(p, 0, n); } finally { WindowsDeleteString(h); } }
    static void Must(int hr) { if (hr < 0) throw new COMException("Windows' network list", hr); }
    static void Free(nint o) { if (o != 0) Marshal.Release(o); }
    static nint As(nint o, string iid) { var g = new Guid(iid); Must(Marshal.QueryInterface(o, g, out nint r)); return r; }

    static List<(string, string, double, double)>? Ask(long from, long to)
    {
        const string name = "Windows.Networking.Connectivity.NetworkInformation"; Must(WindowsCreateString(name, name.Length, out nint s)); nint f; try { Must(RoGetActivationFactory(s, new Guid("5074F851-950D-4165-9C15-365619481EEA"), out f)); } finally { WindowsDeleteString(s); }
        nint all = 0; var l = new List<(string, string, double, double)>(); int asked = 0, told = 0; string no = "";
        try
        {
            all = Out(f, 6); uint n = Count(all); // every network this PC has known
            for (uint i = 0; i < n; i++)
            {
                nint one = Item(all, i), use = 0, job = 0; asked++;
                try
                {
                    use = As(one, "578C2528-4CD9-4161-8045-201CFD5B115C"); Must(((delegate* unmanaged[Stdcall]<nint, long, long, long, nint*, int>)At(use, 6))(use, from, to, 0, &job)); // times as in files; 0: no matter which kind of connection
                    if (Wait(job) is { } list) { told++; try { uint k = Count(list); for (uint j = 0; j < k; j++) { nint r = Item(list, j); try { l.Add((Words(r, 8), Words(r, 9), Number(r, 7), Number(r, 6))); } finally { Free(r); } } } finally { Free(list); } }
                }
                catch (COMException e) { no = $"{e.HResult:x}"; }
                finally { Free(job); Free(use); Free(one); }
            }
        }
        finally { Free(all); Free(f); }
        if (told == 0 && asked > 0) { Program.Log("Data: no answer. " + no); return null; } return l;
    }
    /// <summary>The list, once Windows has it.</summary>
    static nint? Wait(nint job)
    {
        nint info = As(job, "00000036-0000-0000-C000-000000000046");
        try { for (int i = 0; i < 600; i++) { int at = 0; Must(((delegate* unmanaged[Stdcall]<nint, int*, int>)At(info, 7))(info, &at)); if (at == 1) return Out(job, 8); if (at != 0) return null; Thread.Sleep(i < 20 ? 5 : 25); } return null; } finally { Free(info); }
    }
}
