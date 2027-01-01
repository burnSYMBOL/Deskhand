using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>Windows tells when the percentage, the charger or the energy saver changes. Only while something needs to know.</summary>
static unsafe class PowerNews
{
    public static event Action? Changed;
    [StructLayout(LayoutKind.Sequential)] struct Subscribe { public delegate* unmanaged[Stdcall]<nint, uint, nint, uint> Callback; public nint Context; }
    [DllImport("powrprof")] static extern uint PowerSettingRegisterNotification(in Guid setting, uint flags, in Subscribe s, out nint handle);
    [DllImport("powrprof")] static extern uint PowerSettingUnregisterNotification(nint handle);
    static readonly List<nint> Held = []; static int _soon;
    internal static bool On => Held.Count > 0;
    internal static bool Wanted(Prefs p) => p.FaceBattery || p.SaverForce != 0;
    public static void Update()
    {
        bool want = OperatingSystem.IsWindows() && Wanted(Prefs.Now) && Battery.Read() != null; if (want == On) return;
        if (!want) { foreach (var h in Held) PowerSettingUnregisterNotification(h); Held.Clear(); return; }
        var s = new Subscribe { Callback = &Told };
        foreach (var g in new[] { "A7AD8041-B45A-4CAE-87A3-EECBB468A9E1", "5D3E9A59-E9D5-4B00-A6BD-FF34FF516548", "E00958C0-C213-4ACE-AC77-FECCED2EEEA5" }) if (PowerSettingRegisterNotification(new Guid(g), 2, s, out var h) is 0) Held.Add(h); else Program.Log("Power news: " + g);
    }
    // Several at once count as one.
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])] static uint Told(nint c, uint kind, nint setting) { if (Interlocked.Exchange(ref _soon, 1) == 0) Task.Delay(300).ContinueWith(_ => { _soon = 0; Dispatcher.UIThread.Post(() => Changed?.Invoke()); }); return 0; }
}

/// <summary>Windows' energy saver (battery saver before Windows 11 24H2). Windows turns it on below a percentage of its own. Deskhand sets that one number, so there is nothing to watch:
/// 100 means on right away. The user's own number is kept, and comes back when it is no longer needed.</summary>
static unsafe class Saver
{
    static readonly Guid Group = new("DE830923-A562-41AF-A086-E3A2C6BAD2DA"), At = new("E69653CA-CF7F-4F05-AA73-CB833FA90AD4");
    [DllImport("powrprof")] static extern uint PowerGetActiveScheme(nint root, out Guid* scheme);
    [DllImport("powrprof")] static extern uint PowerSetActiveScheme(nint root, Guid* scheme);
    [DllImport("powrprof")] static extern uint PowerReadDCValueIndex(nint root, Guid* scheme, in Guid group, in Guid setting, out uint value);
    [DllImport("powrprof")] static extern uint PowerWriteDCValueIndex(nint root, Guid* scheme, in Guid group, in Guid setting, uint value);
    [DllImport("kernel32")] static extern nint LocalFree(nint p);
    [StructLayout(LayoutKind.Sequential)] struct Status { public byte Line, Flag, Percent, Saver; public int Left, Full; }
    [DllImport("kernel32")] static extern bool GetSystemPowerStatus(out Status s);
    public static string? Trouble { get; private set; }
    internal static (bool On, int At)? Fake;
    public static bool On => Fake?.On ?? (OperatingSystem.IsWindows() && GetSystemPowerStatus(out var s) && s.Saver == 1);
    /// <summary>The percentage below which Windows turns it on, or null when it can't be read.</summary>
    static int? Get()
    {
        if (Fake is { } f) return f.At; if (!OperatingSystem.IsWindows() || PowerGetActiveScheme(0, out var s) != 0) return null;
        try { return PowerReadDCValueIndex(0, s, Group, At, out uint v) == 0 ? (int)v : null; } finally { LocalFree((nint)s); }
    }
    static bool Put(int v)
    {
        if (Fake != null) { Fake = (v >= (Battery.Read()?.Percent ?? 100), v); return true; } if (!OperatingSystem.IsWindows() || PowerGetActiveScheme(0, out var s) != 0) return false;
        try { uint no = PowerWriteDCValueIndex(0, s, Group, At, (uint)v); if (no == 0) no = PowerSetActiveScheme(0, s); if (no != 0) Program.Log("Energy saver: " + no); return no == 0; } finally { LocalFree((nint)s); }
    }
    /// <summary>The number Windows needs. Force 1 is on now, 2 is off now.</summary>
    internal static int Need(int own, bool low, int at, int force, int percent) { int v = low ? at : own; return force == 1 ? 100 : force == 2 && percent <= v ? 0 : v; }
    /// <summary>On the main program's thread, after any change of the settings and when the charger comes or goes.</summary>
    public static void Update()
    {
        var p = Prefs.Now; if (Battery.Read() is not { } b) return;
        if (p.SaverForce != 0 && b.Plugged) { Prefs.Set(x => x.SaverForce = 0); return; } // comes back here by itself
        bool need = p.LowOn || p.SaverForce != 0; if (!need && p.SaverOwn < 0) return;
        if (Get() is not { } now) { if (need) Trouble = "Windows doesn't let this PC's energy saver be changed."; return; }
        if (p.SaverOwn < 0) { Prefs.Set(x => x.SaverOwn = now is >= 0 and < 100 ? now : 30); return; }
        int v = need ? Need(p.SaverOwn, p.LowOn, p.LowAt, p.SaverForce, b.Percent) : p.SaverOwn; Trouble = v == now || Put(v) ? null : "Windows didn't allow changing the energy saver.";
        if (!need && Trouble == null) Prefs.Set(x => x.SaverOwn = -1);
    }
    public static void Flip(bool on) { if (Battery.Read() is { Plugged: false }) Prefs.Set(p => p.SaverForce = on ? 1 : 2); }
}

/// <summary>A Bluetooth device and how full its battery is, as far as it tells Windows.</summary>
public sealed record Gadget(string Name, int Percent, string Icon)
{
    internal static string Look(string name) { bool Has(params string[] w) => w.Any(x => Sys.Has(name, x)); return Has("mouse", "mx master", "mx any") ? "mouse" : Has("keyboard", "keys") ? "keyboard" : Has("pods", "buds", "head", "ear", "wh-", "wf-", "beats", "bose") ? "headphones" : Has("controller", "xbox", "dualse", "dualshock") ? "pad" : "bluetooth"; }
}

/// <summary>Reads what Windows already knows about connected Bluetooth devices. Only when a menu or a page shows it.</summary>
static unsafe class Gadgets
{
    [StructLayout(LayoutKind.Sequential)] struct Key { public Guid Group; public uint Id; public Key(string g, uint i) { Group = new(g); Id = i; } }
    static readonly Key Name = new("A45C254E-DF1C-4EFD-8020-67D146A850E0", 14), About = new("A45C254E-DF1C-4EFD-8020-67D146A850E0", 2), Level = new("104EA319-6EE2-4701-BD47-8DDBF425BBE5", 2), Linked = new("83DA6326-97A6-4088-9453-A1923F573B29", 15);
    [DllImport("cfgmgr32", CharSet = CharSet.Unicode)] static extern int CM_Get_Device_ID_List_SizeW(out int n, string filter, uint flags);
    [DllImport("cfgmgr32", CharSet = CharSet.Unicode)] static extern int CM_Get_Device_ID_ListW(string filter, char* to, int n, uint flags);
    [DllImport("cfgmgr32", CharSet = CharSet.Unicode)] static extern int CM_Locate_DevNodeW(out uint node, string id, uint flags);
    [DllImport("cfgmgr32")] static extern int CM_Get_DevNode_PropertyW(uint node, in Key key, out uint type, byte* to, ref int size, uint flags);
    internal static List<Gadget>? Fake;
    /// <summary>One entry of Windows' list: every device has several, all with the same address in their name.</summary>
    internal readonly record struct Entry(string Id, string Name, int? Level, bool? Linked);

    public static List<Gadget> Read()
    {
        if (Fake != null) return Fake; if (!OperatingSystem.IsWindows()) return []; var l = new List<Entry>();
        try
        {
            foreach (var kind in new[] { "BTHLE", "BTHENUM" })
            {
                if (CM_Get_Device_ID_List_SizeW(out int n, kind, 0x101) != 0 || n is < 2 or > 1 << 20) continue; // of this kind, and present
                var b = new char[n]; fixed (char* p = b) if (CM_Get_Device_ID_ListW(kind, p, n, 0x101) != 0) continue;
                foreach (var id in new string(b).Split('\0', StringSplitOptions.RemoveEmptyEntries))
                    if (CM_Locate_DevNodeW(out uint d, id, 0) == 0) { var v = Value(d, Level); var on = Value(d, Linked); l.Add(new(id, Text(d, Name) is { Length: > 0 } t ? t : Text(d, About), v.Length > 0 ? v[0] : null, on.Length > 0 ? on[0] != 0 : null)); }
            }
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException) { Program.Log("Bluetooth: " + e.Message); }
        return Sort(l);
    }
    static byte[] Value(uint d, in Key k) { int n = 512; var b = stackalloc byte[n]; return CM_Get_DevNode_PropertyW(d, k, out _, b, ref n, 0) == 0 && n > 0 ? new Span<byte>(b, n).ToArray() : []; }
    static string Text(uint d, in Key k) => System.Text.Encoding.Unicode.GetString(Value(d, k)).TrimEnd('\0');
    /// <summary>The address in a name such as BTHLE\DEV_A1B2C3D4E5F6\7&amp;1.</summary>
    internal static string Address(string id) => System.Text.RegularExpressions.Regex.Matches(id, "(?<![0-9A-Fa-f])[0-9A-Fa-f]{12}(?![0-9A-Fa-f])").LastOrDefault()?.Value.ToUpperInvariant() ?? "";
    /// <summary>Those that are connected and tell, once each. The name people know is on the entry for the device itself.</summary>
    internal static List<Gadget> Sort(List<Entry> all) => [.. all.Where(e => Address(e.Id) is { Length: > 0 } a && a != "000000000000").GroupBy(e => Address(e.Id)).Select(g =>
    {
        if (g.Where(e => e.Level is >= 0 and <= 100).Select(e => e.Level).FirstOrDefault() is not { } level || g.Any(e => e.Linked == false) && !g.Any(e => e.Linked == true)) return null;
        var self = g.FirstOrDefault(e => Sys.Has(e.Id, @"\DEV_") && e.Name != ""); var name = self.Name ?? g.Select(e => e.Name).FirstOrDefault(n => n != "") ?? "Bluetooth device"; return new Gadget(name, level, Gadget.Look(name));
    }).OfType<Gadget>().OrderBy(g => g.Name)];
}
