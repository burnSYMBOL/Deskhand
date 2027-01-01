using System.Runtime.InteropServices;

namespace Deskhand;

/// <summary>The volume of each app and the outputs, as in Windows' own mixer. Windows keeps both by itself, for each output, so Deskhand only looks while a page or a menu shows them.</summary>
static class Sound
{
    public sealed record App(AppRef Ref, double Volume); public sealed record Out(string Id, string Name, bool On, double? Volume);
    internal static (List<App> Apps, List<Out> Outs)? Fake;
    const int All = 23; static readonly Guid Nobody = Guid.Empty;
    static IDevices Devices() => (IDevices)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E"))!)!;
    static IEnumerable<IDevice> Active(IDevices d) { if (d.EnumAudioEndpoints(0, 1, out var l) != 0 || l.GetCount(out int n) != 0) yield break; for (int i = 0; i < n; i++) if (l.Item(i, out var x) == 0) yield return x; }
    static T? Of<T>(IDevice d) where T : class => d.Activate(typeof(T).GUID, All, 0, out var o) == 0 ? o as T : null;
    static X? Try<X>(Func<X> f) { try { return f(); } catch (Exception e) when (e is COMException or InvalidCastException or UnauthorizedAccessException) { Program.Log("Sound: " + e.Message); return default; } }

    public static List<Out> Outs() => Fake?.Outs ?? (!OperatingSystem.IsWindows() ? [] : Try(() =>
    {
        var d = Devices(); string now = ""; if (d.GetDefaultAudioEndpoint(0, 1, out var x) == 0) x.GetId(out now); var l = new List<Out>();
        foreach (var o in Active(d)) { o.GetId(out var id); double? v = Of<IVolume>(o) is { } e && e.GetMasterVolumeLevelScalar(out float f) == 0 ? f : null; l.Add(new(id, Name(o), id == now, v)); }
        return l.OrderBy(o => o.Name).ToList();
    }) ?? []);
    static string Name(IDevice d)
    {
        if (d.OpenPropertyStore(0, out var s) != 0) return "Output"; var k = new PropKey { Group = new("A45C254E-DF1C-4EFD-8020-67D146A850E0"), Id = 14 }; if (s.GetValue(k, out var v) != 0) return "Output";
        try { return v.Type == 31 ? Marshal.PtrToStringUni(v.A) ?? "Output" : "Output"; } finally { PropVariantClear(ref v); }
    }
    public static void Choose(string id) { if (Fake != null) { Fake = (Fake.Value.Apps, [.. Fake.Value.Outs.Select(o => o with { On = o.Id == id })]); return; } Try(() => { var p = (IPolicy)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9"))!)!; for (int role = 0; role < 3; role++) { int no = p.SetDefaultEndpoint(id, role); if (no != 0) Program.Log($"Output: {no:x}"); } return 0; }); }
    public static void Level(string id, double v) { if (Fake == null) Try(() => { if (Devices().GetDevice(id, out var d) == 0) { var e = Of<IVolume>(d); e?.SetMasterVolumeLevelScalar((float)Math.Clamp(v, 0, 1), Nobody); } return 0; }); }

    /// <summary>Every sound an app has open, on every output.</summary>
    static IEnumerable<(AppRef App, ISimple Volume)> Sessions()
    {
        foreach (var d in Active(Devices()))
        {
            if (Of<ISessions>(d) is not { } m || m.GetSessionEnumerator(out var l) != 0 || l.GetCount(out int n) != 0) continue;
            for (int i = 0; i < n; i++)
                if (l.GetSession(i, out var c) == 0 && c.GetState(out int state) == 0 && state != 2 && c is ISimple v) // 2: over
                { if (c.IsSystemSoundsSession() == 0) yield return (Windows, v); else if (c.GetProcessId(out uint pid) >= 0 && pid != 0 && Win.PathOf(pid) is { } p) yield return (Traffic.Name(p), v); }
        }
    }
    public static readonly AppRef Windows = new("Windows sounds", "");
    public static List<App> Apps() => Fake?.Apps ?? (!OperatingSystem.IsWindows() ? [] : Try(() => Sessions().Select(s => { s.Volume.GetMasterVolume(out float f); s.Volume.GetMute(out bool quiet); return new App(s.App, quiet ? 0 : f); }).GroupBy(a => a.Ref.Id).Select(g => g.First()).OrderBy(a => a.Ref.Path == "").ThenBy(a => a.Ref.Name).ToList()) ?? []);
    public static void Set(AppRef a, double v) { if (Fake == null) Try(() => { foreach (var s in Sessions()) if (s.App.Same(a)) { s.Volume.SetMasterVolume((float)Math.Clamp(v, 0, 1), Nobody); s.Volume.SetMute(false, Nobody); } return 0; }); }

    // As in Windows' mmdeviceapi.h, audiopolicy.h, audioclient.h and endpointvolume.h. Functions after the last one used are left out.
    [StructLayout(LayoutKind.Sequential)] struct PropKey { public Guid Group; public int Id; }
    [StructLayout(LayoutKind.Sequential)] struct PropValue { public ushort Type, _1, _2, _3; public nint A, B; }
    [DllImport("ole32")] static extern int PropVariantClear(ref PropValue v);
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevices { [PreserveSig] int EnumAudioEndpoints(int flow, int states, out IDeviceList l); [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IDevice d); [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IDevice d); }
    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDeviceList { [PreserveSig] int GetCount(out int n); [PreserveSig] int Item(int i, out IDevice d); }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevice { [PreserveSig] int Activate(in Guid iid, int context, nint p, [MarshalAs(UnmanagedType.IUnknown)] out object o); [PreserveSig] int OpenPropertyStore(int access, out IStore s); [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id); }
    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IStore { [PreserveSig] int GetCount(out int n); [PreserveSig] int GetAt(int i, out PropKey k); [PreserveSig] int GetValue(in PropKey k, out PropValue v); }
    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISessions { void _1(); void _2(); [PreserveSig] int GetSessionEnumerator(out ISessionList l); }
    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISessionList { [PreserveSig] int GetCount(out int n); [PreserveSig] int GetSession(int i, out ISession s); }
    [ComImport, Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISession { [PreserveSig] int GetState(out int s); void _2(); void _3(); void _4(); void _5(); void _6(); void _7(); void _8(); void _9(); void _10(); void _11(); [PreserveSig] int GetProcessId(out uint pid); [PreserveSig] int IsSystemSoundsSession(); }
    [ComImport, Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISimple { [PreserveSig] int SetMasterVolume(float v, in Guid by); [PreserveSig] int GetMasterVolume(out float v); [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool on, in Guid by); [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool on); }
    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IVolume { void _1(); void _2(); void _3(); void _4(); [PreserveSig] int SetMasterVolumeLevelScalar(float v, in Guid by); void _6(); [PreserveSig] int GetMasterVolumeLevelScalar(out float v); }
    /// <summary>Not in Microsoft's documents, but what every program that switches outputs uses.</summary>
    [ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPolicy { void _1(); void _2(); void _3(); void _4(); void _5(); void _6(); void _7(); void _8(); void _9(); void _10(); [PreserveSig] int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string id, int role); }
}
